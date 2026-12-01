Set-StrictMode -Version Latest

Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop

function Resolve-LocalPath {
    param([string]$Path)

    $provider = $null
    $drive = $null
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $Path, [ref]$provider, [ref]$drive
    )
    if ($provider.Name -ne 'FileSystem') {
        throw "Choose a filesystem folder: $Path"
    }
    return [IO.Path]::GetFullPath($resolved)
}

function Get-AvailablePath {
    param([string]$Path)

    $directory = [IO.Path]::GetDirectoryName($Path)
    $name = [IO.Path]::GetFileNameWithoutExtension($Path)
    $extension = [IO.Path]::GetExtension($Path)
    $candidate = $Path
    for ($number = 2; [IO.File]::Exists($candidate) -or [IO.Directory]::Exists($candidate); $number++) {
        $candidate = Join-Path $directory "$name ($number)$extension"
    }
    return $candidate
}

function Copy-ZipStls {
    param([IO.Stream]$Source, [string]$StagingPath)

    $archive = [IO.Compression.ZipArchive]::new($Source, [IO.Compression.ZipArchiveMode]::Read, $true)
    $count = 0
    try {
        foreach ($entry in $archive.Entries) {
            $parts = $entry.FullName -split '[\\/]'
            if (-not $parts[-1].EndsWith('.stl', [StringComparison]::OrdinalIgnoreCase)) {
                continue
            }
            foreach ($part in $parts) {
                if (-not $part -or $part.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0 -or
                    $part.EndsWith('.') -or $part.EndsWith(' ') -or
                    $part -match '^(CON|PRN|AUX|NUL|COM[1-9\u00B9\u00B2\u00B3]|LPT[1-9\u00B9\u00B2\u00B3]|CONIN\$|CONOUT\$)([ .]|$)') {
                    throw "ZIP contains an unsafe STL path: $($entry.FullName)"
                }
            }

            $path = Get-AvailablePath (Join-Path $StagingPath ($parts -join [IO.Path]::DirectorySeparatorChar))
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
            $entryStream = $entry.Open()
            try {
                $fileStream = [IO.File]::Open($path, [IO.FileMode]::CreateNew)
                try {
                    $entryStream.CopyTo($fileStream)
                    if ($fileStream.Length -ne $entry.Length) {
                        throw "ZIP contains an incomplete STL: $($entry.FullName)"
                    }
                }
                finally {
                    $fileStream.Dispose()
                }
            }
            finally {
                $entryStream.Dispose()
            }
            $count++
        }
    }
    finally {
        $archive.Dispose()
    }
    return $count
}

function Close-StlDownload {
    param([hashtable]$Work)

    if ($Work.Worker) {
        $Work.Worker.Dispose()
    }
    $Work.Source.Dispose()
    # The staging path is an app-generated child of the resolved library path.
    if ([IO.Directory]::Exists($Work.StagingPath)) {
        [IO.Directory]::Delete($Work.StagingPath, $true)
    }
}

function Complete-StlDownload {
    param([hashtable]$Work, [string]$Library, [hashtable]$Imported)

    $download = $Work.Download
    $source = $Work.Source
    $stagingPath = $Work.StagingPath
    try {
        if ($Work.Invocation) {
            $output = $Work.Worker.EndInvoke($Work.Invocation)
            if ($Work.Worker.Streams.Error.Count -gt 0) {
                throw $Work.Worker.Streams.Error[0]
            }
            $count = $output[0]
        }
        elseif ($download.Extension -ieq '.zip') {
            $count = Copy-ZipStls -Source $source -StagingPath $stagingPath
        }
        else {
            $fileStream = [IO.File]::Open((Join-Path $stagingPath $download.Name), 'CreateNew')
            try {
                $source.CopyTo($fileStream)
            }
            finally {
                $fileStream.Dispose()
            }
            $count = 1
        }
        if ($count -eq 0) {
            return @{ Status = 'No STL'; Detail = 'The ZIP has no STL files.' }
        }

        $hash = $Work.Hash
        $name = [IO.Path]::GetFileNameWithoutExtension($download.Name)
        $name = $name.Substring(0, [Math]::Min($name.Length, 80)).TrimEnd(' ', '.')
        if (-not $name) {
            $name = 'model'
        }
        $folder = Get-AvailablePath (Join-Path $Library "$name-$($hash.Substring(0, 12))")
        $manifest = @{
            sha256 = $hash
            sourceFile = $download.Name
            stlCount = $count
        } | ConvertTo-Json -Compress
        [IO.File]::WriteAllText((Join-Path $stagingPath '.stl-import.json'), $manifest)
        [IO.Directory]::Move($stagingPath, $folder)
        $Imported[$hash] = [IO.Path]::GetFileName($folder)
        return @{ Status = 'Imported'; Detail = "$count STL file(s) in $($Imported[$hash])" }
    }
    catch {
        return @{ Status = 'Failed'; Detail = $_.Exception.GetBaseException().Message }
    }
    finally {
        Close-StlDownload -Work $Work
    }
}

function Import-StlFolder {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$InputFolder,
        [Parameter(Mandatory)][string]$OutputFolder
    )

    $inputPath = Resolve-LocalPath $InputFolder
    $library = Resolve-LocalPath $OutputFolder
    if (-not [IO.Directory]::Exists($inputPath)) {
        throw "Download folder does not exist: $inputPath"
    }
    if ($inputPath.TrimEnd('\') -ieq $library.TrimEnd('\')) {
        throw 'Choose a different folder for the STL library.'
    }

    $downloads = @(Get-ChildItem -LiteralPath $inputPath -File -ErrorAction Stop | Sort-Object Name)
    if ($downloads.Count -eq 0) {
        return
    }
    [void][IO.Directory]::CreateDirectory($library)

    try {
        $lock = [IO.File]::Open((Join-Path $library '.stl-import.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    }
    catch {
        throw "Could not lock the library. Close any other import using it and check that it is writable. $($_.Exception.Message)"
    }
    $pending = $null
    $runspace = $null
    try {
        $imported = @{}
        foreach ($folder in Get-ChildItem -LiteralPath $library -Directory -ErrorAction Stop) {
            if ($folder.Name -match '^\.stl-import-[0-9a-f]{32}\.tmp$') {
                continue
            }
            $manifestPath = Join-Path $folder.FullName '.stl-import.json'
            if ([IO.File]::Exists($manifestPath)) {
                try {
                    $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                    $hash = $manifest.sha256
                    if ($hash -is [string] -and $hash -match '^[0-9a-f]{64}$') {
                        $imported[$hash] = $folder.Name
                    }
                }
                catch {
                    Write-Verbose "Could not read the import record for $($folder.Name)."
                }
            }
        }

        $results = [object[]]::new($downloads.Count)
        $hasMultipleZips = @($downloads | Where-Object Extension -eq '.zip').Count -gt 1
        for ($index = 0; $index -lt $downloads.Count; $index++) {
            $download = $downloads[$index]
            switch ($download.Extension.ToLowerInvariant()) {
                { $_ -in '.zip', '.stl' } {
                    $source = $null
                    try {
                        # Keep the file open read-only from hashing through extraction.
                        $source = [IO.File]::Open($download.FullName, 'Open', 'Read', 'Read')
                        $hash = (Get-FileHash -InputStream $source -Algorithm SHA256).Hash.ToLowerInvariant()
                        # Resolve an in-flight duplicate before deciding whether this file is new.
                        if ($pending -and ($pending.Invocation.IsCompleted -or $pending.Hash -eq $hash)) {
                            $completed = $pending
                            $pending = $null
                            $results[$completed.Index] = Complete-StlDownload -Work $completed -Library $library -Imported $imported
                        }
                        if ($imported.ContainsKey($hash)) {
                            $results[$index] = @{ Status = 'Already imported'; Detail = $imported[$hash] }
                            continue
                        }
                        $source.Position = 0
                        $stagingPath = Join-Path $library ('.stl-import-' + [Guid]::NewGuid().ToString('N') + '.tmp')
                        [void][IO.Directory]::CreateDirectory($stagingPath)
                        $work = @{
                            Index = $index
                            Download = $download
                            Source = $source
                            Hash = $hash
                            StagingPath = $stagingPath
                            Worker = $null
                            Invocation = $null
                        }
                        $source = $null
                        if ($hasMultipleZips -and -not $pending -and $download.Extension -ieq '.zip') {
                            try {
                                if (-not $runspace) {
                                    $session = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
                                    $session.ImportPSModule(@($PSCommandPath))
                                    $runspace = [RunspaceFactory]::CreateRunspace($Host, $session)
                                    $runspace.Open()
                                }
                                $work.Worker = [PowerShell]::Create()
                                $work.Worker.Runspace = $runspace
                                [void]$work.Worker.AddScript({
                                    param($archiveStream, $targetPath)
                                    $ErrorActionPreference = 'Stop'
                                    & (Get-Module StlImport) {
                                        param($stream, $path)
                                        Copy-ZipStls -Source $stream -StagingPath $path
                                    } $archiveStream $targetPath
                                }.ToString()).AddArgument($work.Source).AddArgument($stagingPath)
                                $work.Invocation = $work.Worker.BeginInvoke()
                                $pending = $work
                                continue
                            }
                            catch {
                                if ($work.Worker) {
                                    $work.Worker.Dispose()
                                    $work.Worker = $null
                                }
                                $hasMultipleZips = $false
                            }
                        }
                        $results[$index] = Complete-StlDownload -Work $work -Library $library -Imported $imported
                    }
                    catch {
                        $results[$index] = @{ Status = 'Failed'; Detail = $_.Exception.GetBaseException().Message }
                    }
                    finally {
                        if ($source) {
                            $source.Dispose()
                        }
                    }
                }
                { $_ -in '.crdownload', '.part', '.partial', '.download', '.tmp', '.opdownload' } {
                    $results[$index] = @{ Status = 'Incomplete'; Detail = 'Wait for the download to finish and import again.' }
                }
                default {
                    $results[$index] = @{ Status = 'Unsupported'; Detail = 'Supported downloads are ZIP and STL.' }
                }
            }
        }
        if ($pending) {
            $completed = $pending
            $pending = $null
            $results[$completed.Index] = Complete-StlDownload -Work $completed -Library $library -Imported $imported
        }
        for ($index = 0; $index -lt $downloads.Count; $index++) {
            [pscustomobject]@{
                Source = $downloads[$index].Name
                Status = $results[$index].Status
                Detail = $results[$index].Detail
            }
        }
    }
    finally {
        try {
            if ($pending) {
                Close-StlDownload -Work $pending
            }
        }
        finally {
            if ($runspace) {
                $runspace.Dispose()
            }
            $lock.Dispose()
        }
    }
}

Export-ModuleMember -Function Import-StlFolder

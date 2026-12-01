Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\StlImport.psm1') -Force

function Assert-Equal {
    param($Actual, $Expected, [string]$Description)

    if ($Actual -ne $Expected) {
        throw "$Description. Expected '$Expected', got '$Actual'."
    }
}

function Write-TestZip {
    param([string]$Path, [object[]]$Entries)

    $stream = [IO.File]::Open($Path, 'CreateNew')
    try {
        $archive = [IO.Compression.ZipArchive]::new($stream, 'Create', $true)
        try {
            foreach ($entry in $Entries) {
                $writer = [IO.StreamWriter]::new($archive.CreateEntry($entry.Name).Open())
                try {
                    $writer.Write($entry.Content)
                }
                finally {
                    $writer.Dispose()
                }
            }
        }
        finally {
            $archive.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

$tempParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$root = Join-Path $tempParent ('stl-import-test-' + [Guid]::NewGuid().ToString('N'))
$inputFolder = Join-Path $root 'downloads'
$library = Join-Path $root 'library'
[void][IO.Directory]::CreateDirectory($inputFolder)

try {
    Assert-Equal @(Import-StlFolder -InputFolder $inputFolder -OutputFolder $library).Count 0 'Report an empty batch'
    [IO.File]::WriteAllText((Join-Path $inputFolder '02-corrupt.zip'), 'invalid ZIP')
    [IO.File]::WriteAllText((Join-Path $inputFolder '03-part.STL'), 'solid single')
    [IO.File]::WriteAllText((Join-Path $inputFolder '04-still-downloading.zip.crdownload'), 'partial')
    [IO.File]::WriteAllText((Join-Path $inputFolder '05-other.rar'), 'unsupported')
    Write-TestZip (Join-Path $inputFolder '01-parts.zip') @(
        @{ Name = 'parts/body.stl'; Content = 'solid body' }
        @{ Name = 'parts/BODY.stl'; Content = 'solid second body' }
        @{ Name = 'parts/detail/cap.STL'; Content = 'solid cap' }
        @{ Name = 'notes.txt'; Content = 'assembly notes' }
    )
    [IO.File]::Copy((Join-Path $inputFolder '01-parts.zip'), (Join-Path $inputFolder '01-repeat.zip'))
    Write-TestZip (Join-Path $inputFolder '06-empty.zip') @(
        @{ Name = 'part.3mf'; Content = 'other format' }
    )
    Write-TestZip (Join-Path $inputFolder '07-unsafe.zip') @(
        @{ Name = 'valid.stl'; Content = 'solid first' }
        @{ Name = 'parts\..\..\escape.stl'; Content = 'solid escape' }
    )
    Write-TestZip (Join-Path $inputFolder '08-device.zip') @(
        @{ Name = 'nested/CON.stl'; Content = 'solid device path' }
    )

    $first = @(Import-StlFolder -InputFolder $inputFolder -OutputFolder $library)
    Assert-Equal $first.Count 9 'Report one result per download'
    Assert-Equal ($first.Status -join ',') 'Imported,Already imported,Failed,Imported,Incomplete,Unsupported,No STL,Failed,Failed' 'Report duplicates in the same batch and continue after a failed archive'
    $modelFolders = @(Get-ChildItem -LiteralPath $library -Directory -Force)
    Assert-Equal $modelFolders.Count 2 'Publish only successful imports and clean up staging'
    $zipFolder = ($modelFolders | Where-Object Name -like '01-parts-*').FullName
    Assert-Equal ([IO.File]::ReadAllText((Join-Path $zipFolder 'parts\body.stl'))) 'solid body' 'Preserve the first ZIP entry'
    Assert-Equal ([IO.File]::ReadAllText((Join-Path $zipFolder 'parts\BODY (2).stl'))) 'solid second body' 'Preserve the entry with a case-insensitive filename collision'
    Assert-Equal ([IO.File]::ReadAllText((Join-Path $zipFolder 'parts\detail\cap.STL'))) 'solid cap' 'Preserve ZIP subfolders and mixed-case extensions'
    Assert-Equal ([IO.File]::Exists((Join-Path $zipFolder 'notes.txt'))) $false 'Copy only STL files from ZIP'
    Assert-Equal ([IO.File]::Exists((Join-Path $library 'escape.stl'))) $false 'Reject archive entries which could escape staging'
    $singleFolder = ($modelFolders | Where-Object Name -like '03-part-*').FullName
    Assert-Equal ([IO.File]::ReadAllText((Join-Path $singleFolder '03-part.STL'))) 'solid single' 'Copy a standalone STL'
    Assert-Equal @(Get-ChildItem -LiteralPath $inputFolder -File).Count 9 'Keep the original downloads'

    [IO.File]::Copy((Join-Path $inputFolder '01-parts.zip'), (Join-Path $inputFolder '09-rename.zip'))
    $second = @(Import-StlFolder -InputFolder $inputFolder -OutputFolder $library)
    Assert-Equal @($second | Where-Object Status -eq 'Already imported').Count 4 'Skip identical downloads on reruns and after filename changes'
    Assert-Equal @(Get-ChildItem -LiteralPath $library -Directory).Count 2 'Reruns create no duplicate folders'

    [IO.File]::WriteAllText((Join-Path $inputFolder '03-part.STL'), 'solid updated')
    $third = @(Import-StlFolder -InputFolder $inputFolder -OutputFolder $library)
    Assert-Equal @($third | Where-Object Status -eq 'Imported').Count 1 'Import changed files using the same source name'
    Assert-Equal @(Get-ChildItem -LiteralPath $library -Directory).Count 3 'Keep the first import when the file changes'
    Write-Output 'STL importer checks passed.'
}
finally {
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($root)) -eq $tempParent.TrimEnd('\') -and
        [IO.Path]::GetFileName($root) -match '^stl-import-test-[0-9a-f]{32}$') {
        [IO.Directory]::Delete($root, $true)
    }
}

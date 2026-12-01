Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function New-StlImporterForm {
    $modulePath = Join-Path $PSScriptRoot 'StlImport.psm1'
    $downloads = Join-Path $env:USERPROFILE 'Downloads\Cults3D'
    $documents = [Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)
    if (-not $documents) {
        $documents = $env:USERPROFILE
    }
    $library = Join-Path $documents 'Cults3D STL'

    $form = [Windows.Forms.Form]::new()
    $form.Text = 'Cults3D STL Importer'
    $form.StartPosition = 'CenterScreen'
    $form.AutoScaleMode = 'Font'
    $form.Font = [Drawing.Font]::new('Segoe UI', 10)
    $form.BackColor = [Drawing.ColorTranslator]::FromHtml('#F7F7FB')
    $form.ForeColor = [Drawing.ColorTranslator]::FromHtml('#24213A')
    $form.ClientSize = [Drawing.Size]::new(840, 475)
    $form.MinimumSize = [Drawing.Size]::new(650, 340)
    $border = [Drawing.ColorTranslator]::FromHtml('#CBC7DD')
    $accent = [Drawing.ColorTranslator]::FromHtml('#5535B7')

    $layout = [Windows.Forms.TableLayoutPanel]::new()
    $layout.Dock = 'Fill'
    $layout.Padding = [Windows.Forms.Padding]::new(18)
    $layout.ColumnCount = 3
    $layout.RowCount = 4
    [void]$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute', 126))
    [void]$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent', 100))
    [void]$layout.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Absolute', 128))
    foreach ($height in 37, 37, 44) {
        [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Absolute', $height))
    }
    [void]$layout.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent', 100))
    $form.Controls.Add($layout)

    $folderBoxes = @{}
    $browseButtons = @()
    $row = 0
    foreach ($folder in @(
        @{ Name = 'Downloads'; Label = 'Download folder'; Path = $downloads }
        @{ Name = 'Library'; Label = 'STL library'; Path = $library }
    )) {
        $label = [Windows.Forms.Label]::new()
        $label.Text = $folder.Label
        $label.Dock = 'Fill'
        $label.TextAlign = 'MiddleLeft'
        $layout.Controls.Add($label, 0, $row)

        $box = [Windows.Forms.TextBox]::new()
        $box.Name = $folder.Name
        $box.AccessibleName = $folder.Label
        $box.Text = $folder.Path
        $box.Anchor = 'Left, Right'
        $layout.Controls.Add($box, 1, $row)
        $folderBoxes[$folder.Name] = $box

        $browse = [Windows.Forms.Button]::new()
        $browse.Text = 'Browse...'
        $browse.AccessibleName = "Browse for $($folder.Label.ToLowerInvariant())"
        $browse.Dock = 'Fill'
        $browse.FlatStyle = 'Flat'
        $browse.FlatAppearance.BorderColor = $border
        $browse.BackColor = [Drawing.Color]::White
        $browse.Add_Click({
            $dialog = [Windows.Forms.FolderBrowserDialog]::new()
            try {
                $dialog.Description = $box.AccessibleName
                if ([IO.Directory]::Exists($box.Text)) {
                    $dialog.SelectedPath = $box.Text
                }
                if ($dialog.ShowDialog($form) -eq 'OK') {
                    $box.Text = $dialog.SelectedPath
                }
            }
            finally {
                $dialog.Dispose()
            }
        }.GetNewClosure())
        $layout.Controls.Add($browse, 2, $row)
        $browseButtons += $browse
        $row++
    }

    $status = [Windows.Forms.Label]::new()
    $status.Name = 'Status'
    $status.Text = 'Choose the folder containing your completed Cults3D downloads.'
    $status.Dock = 'Fill'
    $status.TextAlign = 'MiddleLeft'
    $layout.Controls.Add($status, 0, 2)
    $layout.SetColumnSpan($status, 2)

    $importButton = [Windows.Forms.Button]::new()
    $importButton.Name = 'Import'
    $importButton.Text = 'Import folder'
    $importButton.Dock = 'Fill'
    $importButton.FlatStyle = 'Flat'
    $importButton.FlatAppearance.BorderColor = $accent
    $importButton.BackColor = $accent
    $importButton.ForeColor = [Drawing.Color]::White
    $layout.Controls.Add($importButton, 2, 2)
    $form.AcceptButton = $importButton

    $results = [Windows.Forms.ListView]::new()
    $results.Name = 'Results'
    $results.AccessibleName = 'Import results'
    $results.Dock = 'Fill'
    $results.View = 'Details'
    $results.FullRowSelect = $true
    $results.ShowItemToolTips = $true
    [void]$results.Columns.Add('Download', 215)
    [void]$results.Columns.Add('Status', 115)
    [void]$results.Columns.Add('Details', 455)
    $layout.Controls.Add($results, 0, 3)
    $layout.SetColumnSpan($results, 3)
    $results.Add_Resize({
        $results.Columns[2].Width = [Math]::Max(200, $results.ClientSize.Width - 350)
    }.GetNewClosure())

    $timer = [Windows.Forms.Timer]::new()
    $timer.Interval = 50
    $state = @{ Worker = $null; Invocation = $null }
    $importControls = @($importButton) + @($folderBoxes.Values) + $browseButtons

    $importButton.Add_Click({
        $inputFolder = $folderBoxes.Downloads.Text.Trim()
        $outputFolder = $folderBoxes.Library.Text.Trim()
        if (-not $inputFolder -or -not $outputFolder) {
            $status.Text = 'Choose both folders before importing.'
            return
        }

        $results.Items.Clear()
        try {
            $state.Worker = [PowerShell]::Create()
            [void]$state.Worker.AddCommand('Import-Module').AddParameter('Name', $modulePath).AddParameter('ErrorAction', 'Stop')
            [void]$state.Worker.AddStatement()
            [void]$state.Worker.AddCommand('Import-StlFolder').AddParameter('InputFolder', $inputFolder).
                AddParameter('OutputFolder', $outputFolder).AddParameter('ErrorAction', 'Stop')
            $state.Invocation = $state.Worker.BeginInvoke()
            foreach ($control in $importControls) {
                $control.Enabled = $false
            }
            $status.Text = 'Importing downloads...'
            $timer.Start()
        }
        catch {
            $status.Text = 'Could not start the import.'
            $item = $results.Items.Add('Import folder')
            [void]$item.SubItems.Add('Failed')
            [void]$item.SubItems.Add($_.Exception.GetBaseException().Message)
            if ($state.Worker) {
                $state.Worker.Dispose()
                $state.Worker = $null
            }
        }
    }.GetNewClosure())

    $timer.Add_Tick({
        if (-not $state.Invocation.IsCompleted) {
            return
        }
        $timer.Stop()
        try {
            $batch = $state.Worker.EndInvoke($state.Invocation)
            if ($state.Worker.HadErrors) {
                throw $state.Worker.Streams.Error[0]
            }
            $results.BeginUpdate()
            try {
                foreach ($record in $batch) {
                    $item = $results.Items.Add($record.Source)
                    $item.ToolTipText = "$($record.Source) - $($record.Detail)"
                    [void]$item.SubItems.Add($record.Status)
                    [void]$item.SubItems.Add($record.Detail)
                }
            }
            finally {
                $results.EndUpdate()
            }
            if ($batch.Count -eq 0) {
                $status.Text = 'The download folder is empty.'
            }
            else {
                $summary = $batch | Group-Object -Property Status | ForEach-Object { "$($_.Count) $($_.Name.ToLowerInvariant())" }
                $status.Text = $summary -join ', '
            }
        }
        catch {
            $status.Text = 'Import could not finish.'
            $item = $results.Items.Add('Import folder')
            [void]$item.SubItems.Add('Failed')
            [void]$item.SubItems.Add($_.Exception.GetBaseException().Message)
        }
        finally {
            $state.Worker.Dispose()
            $state.Worker = $null
            $state.Invocation = $null
            foreach ($control in $importControls) {
                $control.Enabled = $true
            }
        }
    }.GetNewClosure())

    $form.Add_FormClosing({
        param($sender, $event)
        if ($state.Worker) {
            $event.Cancel = $true
            $status.Text = 'You can close this window when the import finishes.'
        }
    }.GetNewClosure())
    $form.Add_Disposed({ $timer.Dispose() }.GetNewClosure())
    return $form
}

if ($MyInvocation.InvocationName -ne '.') {
    [Windows.Forms.Application]::EnableVisualStyles()
    $form = New-StlImporterForm
    try {
        [void]$form.ShowDialog()
    }
    finally {
        $form.Dispose()
    }
}

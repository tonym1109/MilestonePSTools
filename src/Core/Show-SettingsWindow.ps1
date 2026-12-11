<#
.SYNOPSIS
    Affiche la fenetre de parametres et retourne les parametres enregistres
    (ou $null si l'utilisateur annule).
.DESCRIPTION
    La fenetre travaille sur une COPIE des parametres : rien n'est modifie tant que
    l'utilisateur n'a pas clique sur "Enregistrer". L'enregistrement passe par
    Save-ToolkitSettings, qui valide chaque valeur.
#>

function Show-SettingsWindow {
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Settings,
        [System.Windows.Window]$Owner
    )

    $ui  = Import-ToolkitWindow -Name 'SettingsWindow'
    $win = $ui.Window
    $c   = $ui.Controls
    if ($Owner) { $win.Owner = $Owner }

    # ---------------- Textes traduits
    $win.Title = $script:T.ST_Title
    $c.LblSecGeneral.Text     = $script:T.ST_SecGeneral
    $c.LblLanguage.Text       = $script:T.ST_Language
    $c.LblCompany.Text        = $script:T.ST_Company
    $c.LblSecOutput.Text      = $script:T.ST_SecOutput
    $c.LblOutputDir.Text      = $script:T.ST_OutputDir
    $c.BtnBrowse.Content      = $script:T.ST_Browse
    $c.ChkTimestamp.Content   = $script:T.ST_Timestamp
    $c.ChkOpenAfter.Content   = $script:T.ST_OpenAfter
    $c.LblCsvDelimiter.Text   = $script:T.ST_CsvDelimiter
    $c.LblCsvEncoding.Text    = $script:T.ST_CsvEncoding
    $c.LblSecSafety.Text      = $script:T.ST_SecSafety
    $c.TxtSimulation.Text     = $script:T.ST_Simulation
    $c.LblSimulationHint.Text = $script:T.ST_SimulationHint
    $c.ChkAutoLogin.Content   = $script:T.ST_AutoLogin
    $c.LblSecDiagnostic.Text  = $script:T.ST_SecDiagnostic
    $c.ChkDebugLog.Content    = $script:T.ST_DebugLog
    $c.LblDebugLogHint.Text   = $script:T.ST_DebugLogHint
    $c.ChkBackgroundTasks.Content   = $script:T.ST_BackgroundTasks
    $c.LblBackgroundTasksHint.Text  = $script:T.ST_BackgroundTasksHint
    $c.BtnOpenLogs.Content    = $script:T.ST_OpenLogs
    $c.LblSecDashboard.Text   = $script:T.ST_SecDashboard
    $c.ChkDbRefresh.Content   = $script:T.ST_DbRefresh
    $c.ChkDbRetention.Content = $script:T.ST_DbRetention
    $c.LblDbLicDays.Text      = $script:T.ST_DbLicDays
    $c.LblDbRetDays.Text      = $script:T.ST_DbRetDays
    $c.LblSecUpdate.Text      = $script:T.ST_SecUpdate
    $c.ChkAutoUpdate.Content  = $script:T.ST_AutoUpdate
    $c.BtnDefaults.Content    = $script:T.ST_BtnDefaults
    $c.BtnCancel.Content      = $script:T.ST_BtnCancel
    $c.BtnSave.Content        = $script:T.ST_BtnSave

    # ---------------- Listes
    $delimiters = [ordered]@{ ';' = '; (point-virgule)'; ',' = ', (virgule)'; "`t" = $script:T.ST_DelimTab; '|' = '| (barre)' }
    foreach ($k in $delimiters.Keys) {
        $item = [System.Windows.Controls.ComboBoxItem]::new()
        $item.Content = $delimiters[$k]; $item.Tag = $k
        [void]$c.CboDelimiter.Items.Add($item)
    }
    foreach ($enc in $script:AllowedCsvEncodings) {
        $item = [System.Windows.Controls.ComboBoxItem]::new()
        $item.Content = $enc; $item.Tag = $enc
        [void]$c.CboEncoding.Items.Add($item)
    }

    $selectByTag = {
        param($Combo, $Tag)
        foreach ($it in $Combo.Items) { if ("$($it.Tag)" -ceq "$Tag") { $Combo.SelectedItem = $it; return } }
        $Combo.SelectedIndex = 0
    }

    # ---------------- Remplissage depuis un objet de parametres
    $fill = {
        param($s)
        & $selectByTag $c.CboLanguage ($(if ($s.language) { $s.language } else { $script:Lang }))
        $c.TxtCompany.Text         = $s.branding.companyName
        $c.TxtOutputDir.Text       = $s.outputDirectory
        $c.ChkTimestamp.IsChecked  = $s.timestampFiles
        $c.ChkOpenAfter.IsChecked  = $s.openOutputAfter
        $c.SldQuality.Value        = $s.snapshotQuality
        & $selectByTag $c.CboDelimiter $s.csvDelimiter
        & $selectByTag $c.CboEncoding  $s.csvEncoding
        $c.ChkSimulation.IsChecked = $s.simulationMode
        $c.ChkAutoLogin.IsChecked  = $s.autoConnect
        $c.ChkDebugLog.IsChecked   = $s.debugLogging
        $c.ChkBackgroundTasks.IsChecked = $s.backgroundTasks
        $c.ChkDbRefresh.IsChecked  = $s.dashboard.refreshOnStart
        $c.ChkDbRetention.IsChecked = $s.dashboard.includeRetention
        $c.TxtDbLicDays.Text       = "$($s.dashboard.licenseWarningDays)"
        $c.TxtDbRetDays.Text       = "$($s.dashboard.retentionWarningDays)"
        $c.ChkAutoUpdate.IsChecked = $s.autoUpdate.enabled
    }

    $updateQualityLabel = { $c.LblQuality.Text = $script:T.ST_Quality -f [int]$c.SldQuality.Value }
    $c.SldQuality.Add_ValueChanged($updateQualityLabel)

    & $fill $Settings
    & $updateQualityLabel

    # ---------------- Evenements
    $c.BtnBrowse.Add_Click({
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $dlg = [System.Windows.Forms.FolderBrowserDialog]::new()
        $dlg.Description = $script:T.App_ChooseDir
        $current = Resolve-OutputDirectory -AppRoot $AppRoot -Path $c.TxtOutputDir.Text
        if (Test-Path -LiteralPath $current) { $dlg.SelectedPath = $current }
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $c.TxtOutputDir.Text = $dlg.SelectedPath }
    })

    $c.BtnOpenLogs.Add_Click({
        $logDir = Join-Path $AppRoot 'Logs'
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -Path $logDir -ItemType Directory -Force | Out-Null }
        try { Open-ToolkitPath -Path $logDir | Out-Null }
        catch { Show-ToolkitMessage -Text ($script:T.App_OpenFailed -f $_) -Title $script:T.ST_Title -Icon Warning | Out-Null }
    })

    $c.BtnDefaults.Add_Click({
        $answer = Show-ToolkitMessage -Text $script:T.ST_DefaultsConfirm -Title $script:T.ST_Title -Buttons YesNo -Icon Question
        if ("$answer" -eq 'Yes') {
            $d = Get-DefaultSettings
            $d.language = $Settings.language      # la langue reste celle choisie
            & $fill $d
            & $updateQualityLabel
        }
    })

    $script:_ST_Result = $null
    $c.BtnSave.Add_Click({
        # Champs numeriques : on refuse une saisie non numerique plutot que de la corriger en silence
        $lic = 0; $ret = 0
        if (-not [int]::TryParse($c.TxtDbLicDays.Text, [ref]$lic)) {
            Show-ToolkitMessage -Text ($script:T.ST_InvalidNumber -f $script:T.ST_DbLicDays) -Icon Warning | Out-Null; return
        }
        if (-not [int]::TryParse($c.TxtDbRetDays.Text, [ref]$ret)) {
            Show-ToolkitMessage -Text ($script:T.ST_InvalidNumber -f $script:T.ST_DbRetDays) -Icon Warning | Out-Null; return
        }

        # Copie profonde des parametres actuels puis application des champs
        $new = Merge-Settings -Base (Get-DefaultSettings) -Override $Settings
        $new.language        = "$($c.CboLanguage.SelectedItem.Tag)"
        $new.branding.companyName = $c.TxtCompany.Text
        $new.outputDirectory = $c.TxtOutputDir.Text
        $new.timestampFiles  = [bool]$c.ChkTimestamp.IsChecked
        $new.openOutputAfter = [bool]$c.ChkOpenAfter.IsChecked
        $new.snapshotQuality = [int]$c.SldQuality.Value
        $new.csvDelimiter    = "$($c.CboDelimiter.SelectedItem.Tag)"
        $new.csvEncoding     = "$($c.CboEncoding.SelectedItem.Tag)"
        $new.simulationMode  = [bool]$c.ChkSimulation.IsChecked
        $new.autoConnect     = [bool]$c.ChkAutoLogin.IsChecked
        $new.debugLogging    = [bool]$c.ChkDebugLog.IsChecked
        $new.backgroundTasks = [bool]$c.ChkBackgroundTasks.IsChecked
        $new.dashboard.refreshOnStart       = [bool]$c.ChkDbRefresh.IsChecked
        $new.dashboard.includeRetention     = [bool]$c.ChkDbRetention.IsChecked
        $new.dashboard.licenseWarningDays   = $lic
        $new.dashboard.retentionWarningDays = $ret
        $new.autoUpdate.enabled = [bool]$c.ChkAutoUpdate.IsChecked

        try {
            $script:_ST_Result = Save-ToolkitSettings -AppRoot $AppRoot -Settings $new
        }
        catch {
            Show-ToolkitMessage -Text ($script:T.ST_SaveError -f $_.Exception.Message) -Icon Error | Out-Null
            return
        }
        if ($script:_ST_Result.language -ne $Settings.language) {
            Show-ToolkitMessage -Text $script:T.ST_LangChanged -Title $script:T.ST_Title | Out-Null
        }
        $win.DialogResult = $true
    })

    if ($win.ShowDialog() -eq $true) { return $script:_ST_Result }
    return $null
}

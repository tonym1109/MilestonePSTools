<#
.SYNOPSIS
    Affiche la fenetre de parametres et retourne les parametres enregistres
    (ou $null si l'utilisateur annule).
.DESCRIPTION
    La fenetre travaille sur une COPIE des parametres : rien n'est modifie tant que
    l'utilisateur n'a pas clique sur "Enregistrer". L'enregistrement passe par
    Save-ToolkitSettings, qui valide chaque valeur.
#>

# Page du projet (section A propos). Adresse fixe : jamais lue depuis le reseau.
$script:ToolkitProjectUrl = 'https://github.com/tonym1109/MilestoneXTool'

function Show-SettingsWindow {
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Settings,
        [System.Windows.Window]$Owner
    )

    $ui  = Import-ToolkitWindow -Name 'SettingsWindow'
    $win = $ui.Window
    $c   = $ui.Controls
    # Proprietaire + hauteur limitee a l'ecran (petits ecrans, zoom 125 %)
    Set-ToolkitDialogOwner -Window $win -Owner $Owner
    if ($win.Height -gt $win.MaxHeight) { $win.Height = $win.MaxHeight }

    # ---------------- Textes traduits
    $win.Title = $script:T.ST_Title
    $c.LblTitle.Text          = $script:T.ST_Title
    $c.LblHelp.Text           = $script:T.ST_Help
    $c.LblSecGeneral.Text     = $script:T.ST_SecGeneral
    $c.LblLanguage.Text       = $script:T.ST_Language
    $c.LblCompany.Text        = $script:T.ST_Company
    $c.LblSecOutput.Text      = $script:T.ST_SecOutput
    $c.LblOutputDir.Text      = $script:T.ST_OutputDir
    $c.BtnBrowse.Content      = $script:T.ST_Browse
    $c.ChkTimestamp.Content   = $script:T.ST_Timestamp
    $c.LblReportFormats.Text  = $script:T.ST_ReportFormats
    $c.LblReportFormatsHint.Text = $script:T.ST_ReportFormatsHint
    $c.ChkReportHtml.Content  = $script:T.ST_ReportHtml
    $c.ChkReportXlsx.Content  = $script:T.ST_ReportXlsx
    $c.ChkReportCsv.Content   = $script:T.ST_ReportCsv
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
    $c.LblTaskTimeout.Text    = $script:T.ST_TaskTimeout
    $c.LblTaskTimeoutHint.Text = $script:T.ST_TaskTimeoutHint
    $c.LblParallelism.Text     = $script:T.ST_Parallelism
    $c.LblParallelismHint.Text = $script:T.ST_ParallelismHint
    $c.LblSecDashboard.Text   = $script:T.ST_SecDashboard
    $c.ChkDbRefresh.Content   = $script:T.ST_DbRefresh
    $c.ChkDbRetention.Content = $script:T.ST_DbRetention
    $c.LblDbLicDays.Text      = $script:T.ST_DbLicDays
    $c.LblDbRetDays.Text      = $script:T.ST_DbRetDays
    $c.LblRetentionRequired.Text     = $script:T.ST_RetentionRequired
    $c.LblRetentionRequiredHint.Text = $script:T.ST_RetentionRequiredHint
    $c.LblSecUpdate.Text      = $script:T.ST_SecUpdate
    $c.ChkAutoUpdate.Content  = $script:T.ST_AutoUpdate
    $c.BtnDefaults.Content    = $script:T.ST_BtnDefaults
    $c.BtnCancel.Content      = $script:T.ST_BtnCancel
    $c.BtnSave.Content        = $script:T.ST_BtnSave

    # A propos : version, auteur, licence, liens utiles
    $c.LblSecAbout.Text       = $script:T.ST_SecAbout
    $c.LblAboutVersion.Text   = $script:T.AB_Version -f $script:AppVersion
    $c.LblAboutAuthor.Text    = $script:T.AB_Author
    $c.LblAboutLicense.Text   = $script:T.AB_License
    $c.BtnAboutLogs.Content   = $script:T.AB_BtnLogs
    $c.BtnGitHub.Content      = $script:T.AB_BtnGitHub
    $c.BtnDesktopShortcut.Content = $script:T.AB_BtnDesktopShortcut
    $c.BtnDesktopShortcut.ToolTip = $script:T.AB_DesktopShortcutTip
    if (-not ((Get-Command Test-ToolkitShortcutSupported -ErrorAction SilentlyContinue) -and (Test-ToolkitShortcutSupported))) {
        $c.BtnDesktopShortcut.Visibility = 'Collapsed'
    }
    $c.BtnGitHub.ToolTip      = $script:ToolkitProjectUrl
    $c.BtnAboutUpdate.Content = $script:T.AB_BtnUpdateCheck
    $c.BtnAboutNotes.Content  = $script:T.HM_UpdateNotes
    $c.LblAboutModules.Text   = $script:T.AB_Modules
    $c.BtnAboutCopy.Content   = $script:T.AB_BtnCopy

    # Modules PowerShell : version, origine, ecart avec la version embarquee
    $moduleLines = [System.Collections.Generic.List[string]]::new()
    $moduleLines.Add(($script:T.AB_ModPowerShell -f "$($PSVersionTable.PSVersion)", "$($PSVersionTable.PSEdition)"))
    $moduleItems = [System.Collections.Generic.List[object]]::new()
    # Couleur du texte : celle du theme, orange si le module merite attention
    $textBrush = $win.TryFindResource('LText')
    $warnBrush = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color]::FromRgb(0x9A, 0x5B, 0x00))
    $moduleItems.Add([pscustomobject]@{ Text = $moduleLines[0]; Brush = $textBrush })
    try {
        foreach ($row in @(Get-ToolkitModuleVersionRows)) {
            $line = Format-ToolkitModuleRow -Row $row -Strings $script:T
            $moduleLines.Add($line)
            # Un module non requis (MipSdkRedist) n'est jamais une alerte
            $warn = $row.Required -and ($row.Mismatch -or $row.State -ne 'Loaded')
            $moduleItems.Add([pscustomobject]@{ Text = $line; Brush = $(if ($warn) { $warnBrush } else { $textBrush }) })
        }
    }
    catch { Write-ActivityLog "A propos : lecture des modules impossible : $($_.Exception.Message)" -Level 'WARN' }
    $c.ListAboutModules.ItemsSource = $moduleItems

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
        # Cle ajoutee en v5.6 : repli sur HTML seul si un ancien objet de parametres ne l'a pas
        $rep = if ($s.Contains('reports')) { $s.reports } else { @{ html = $true; xlsx = $false; csv = $false } }
        $c.ChkReportHtml.IsChecked = [bool]$rep.html
        $c.ChkReportXlsx.IsChecked = [bool]$rep.xlsx
        $c.ChkReportCsv.IsChecked  = [bool]$rep.csv
        $c.ChkOpenAfter.IsChecked  = $s.openOutputAfter
        $c.SldQuality.Value        = $s.snapshotQuality
        & $selectByTag $c.CboDelimiter $s.csvDelimiter
        & $selectByTag $c.CboEncoding  $s.csvEncoding
        $c.ChkSimulation.IsChecked = $s.simulationMode
        $c.ChkAutoLogin.IsChecked  = $s.autoConnect
        $c.ChkDebugLog.IsChecked   = $s.debugLogging
        $c.ChkBackgroundTasks.IsChecked = $s.backgroundTasks
        # Cle ajoutee en v5.2 : repli a 60 min si un ancien objet de parametres ne l'a pas
        $c.TxtTaskTimeout.Text     = if ($s.Contains('taskTimeoutMinutes')) { "$($s.taskTimeoutMinutes)" } else { '60' }
        # Cle ajoutee apres la v5.2 : repli a 4 si un ancien objet de parametres ne l'a pas
        $c.TxtParallelism.Text     = if ($s.Contains('parallelism')) { "$($s.parallelism)" } else { '4' }
        $c.ChkDbRefresh.IsChecked  = $s.dashboard.refreshOnStart
        $c.ChkDbRetention.IsChecked = $s.dashboard.includeRetention
        $c.TxtDbLicDays.Text       = "$($s.dashboard.licenseWarningDays)"
        $c.TxtDbRetDays.Text       = "$($s.dashboard.retentionWarningDays)"
        # Cle ajoutee avec le controle de la retention : repli a 0 (retention configuree)
        $c.TxtRetentionRequired.Text = if ($s.Contains('retentionRequiredDays')) { "$($s.retentionRequiredDays)" } else { '0' }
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

    $openLogs = {
        $logDir = Join-Path $AppRoot 'Logs'
        if (-not (Test-Path -LiteralPath $logDir)) { New-Item -Path $logDir -ItemType Directory -Force | Out-Null }
        try { Open-ToolkitPath -Path $logDir | Out-Null }
        catch { Show-ToolkitMessage -Text ($script:T.App_OpenFailed -f $_) -Title $script:T.ST_Title -Icon Warning -Owner $win | Out-Null }
    }
    $c.BtnOpenLogs.Add_Click($openLogs)
    $c.BtnAboutLogs.Add_Click($openLogs)

    $c.BtnAboutCopy.Add_Click({
        $text = "Milestone XTool $script:AppVersion`r`n" + ($moduleLines -join "`r`n")
        try { [System.Windows.Clipboard]::SetText($text); $c.BtnAboutCopy.Content = $script:T.AB_Copied }
        catch { Write-ActivityLog "A propos : copie impossible : $($_.Exception.Message)" -Level 'WARN' }
    })

    # Mise a jour a la demande : verification sans bloquer la fenetre (minuterie qui
    # interroge le resultat), puis installation directe (confirmee) ou lien GitHub.
    $script:_ST_Update = @{ Check = $null; Found = $null }
    $updateTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $updateTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $updateTimer.Add_Tick({
        $st = $script:_ST_Update
        if (-not $st.Check) { $updateTimer.Stop(); return }
        $res = Get-UpdateCheckResult -Check $st.Check
        if (-not $res) { return }
        $updateTimer.Stop()
        $st.Check = $null
        $c.BtnAboutUpdate.IsEnabled = $true
        switch ($res.Status) {
            'Available' {
                $st.Found = $res.Update
                $script:PendingUpdate = $res.Update   # bandeau de l'accueil aussi
                $c.LblAboutUpdateStatus.Text = $script:T.AB_UpdateAvailable -f $res.Update.Version
                $c.BtnAboutUpdate.Content    = if (Test-ToolkitUpdateInstallable -Update $res.Update) {
                    $script:T.AB_BtnUpdateInstall -f $res.Update.Version } else { $script:T.AB_BtnUpdateDownload -f $res.Update.Version }
                $c.BtnAboutNotes.Visibility  = 'Visible'
            }
            'UpToDate' { $c.LblAboutUpdateStatus.Text = $script:T.AB_UpdateUpToDate -f $script:AppVersion }
            default    { $c.LblAboutUpdateStatus.Text = $script:T.AB_UpdateError }
        }
        Write-ActivityLog ("A propos : verification de mise a jour : {0}" -f $res.Status) -Level 'INFO'
    })
    $win.Add_Closed({ $updateTimer.Stop() })

    $openSafeLink = {
        param([string]$Url)
        $uri = $null
        $ok = $Url -and [System.Uri]::TryCreate($Url, [System.UriKind]::Absolute, [ref]$uri) -and
            $uri.Scheme -eq 'https' -and $uri.Host -match '(^|\.)github\.com$'
        if (-not $ok) { return }
        try { Start-Process -FilePath $Url | Out-Null; Write-ActivityLog "A propos : ouverture de $Url" -Level 'INFO' }
        catch { Show-ToolkitMessage -Text ($script:T.App_OpenFailed -f $Url) -Title $script:T.ST_Title -Icon Warning -Owner $win | Out-Null }
    }

    $c.BtnAboutUpdate.Add_Click({
        $st = $script:_ST_Update
        if ($st.Found) {
            # Installation directe : on ferme les parametres et la fenetre principale
            # prend le relais (confirmation, telechargement verifie, redemarrage)
            if ((Test-ToolkitUpdateInstallable -Update $st.Found) -and
                (Get-Command Install-PendingUpdate -ErrorAction SilentlyContinue) -and $script:Window) {
                $script:PendingUpdate = $st.Found
                $win.Close()
                $script:Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background,
                    [Action]{ Install-PendingUpdate }) | Out-Null
                return
            }
            & $openSafeLink "$($st.Found.DownloadUrl)"
            $c.LblAboutUpdateStatus.Text = $script:T.AB_UpdateHowTo
            return
        }
        $c.BtnAboutUpdate.IsEnabled = $false
        $c.LblAboutUpdateStatus.Text = $script:T.AB_UpdateChecking
        $c.LblAboutUpdateStatus.Visibility = 'Visible'
        try {
            $st.Check = Start-UpdateCheckAsync -CurrentVersion $script:AppVersion
            $updateTimer.Start()
        }
        catch {
            $c.BtnAboutUpdate.IsEnabled = $true
            $c.LblAboutUpdateStatus.Text = $script:T.AB_UpdateError
            Write-ActivityLog "A propos : verification impossible : $($_.Exception.Message)" -Level 'WARN'
        }
    })
    $c.BtnAboutNotes.Add_Click({
        $st = $script:_ST_Update
        if ($st.Found) { & $openSafeLink "$($st.Found.NotesUrl)" }
    })

    $c.BtnDesktopShortcut.Add_Click({
        try {
            $lnk = New-ToolkitDesktopShortcut -AppRoot $AppRoot
            Write-ActivityLog "Raccourci cree sur le Bureau : $lnk" -Level 'INFO'
            Show-ToolkitMessage -Text $script:T.AB_DesktopShortcutDone -Title $script:T.ST_Title -Icon Information -Owner $win | Out-Null
        }
        catch {
            Write-ActivityLog "Raccourci du Bureau non cree : $($_.Exception.Message)" -Level 'WARN'
            Show-ToolkitMessage -Text ($script:T.AB_DesktopShortcutFailed -f $_.Exception.Message) -Title $script:T.ST_Title -Icon Warning -Owner $win | Out-Null
        }
    })

    $c.BtnGitHub.Add_Click({
        try { Start-Process -FilePath $script:ToolkitProjectUrl | Out-Null }
        catch { Show-ToolkitMessage -Text ($script:T.App_OpenFailed -f $script:ToolkitProjectUrl) -Title $script:T.ST_Title -Icon Warning -Owner $win | Out-Null }
    })

    $c.BtnDefaults.Add_Click({
        $answer = Show-ToolkitMessage -Text $script:T.ST_DefaultsConfirm -Title $script:T.ST_Title -Buttons YesNo -Icon Question `
            -ConfirmLabel $script:T.ST_BtnResetConfirm -CancelLabel $script:T.UI_Cancel -Owner $win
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
        $lic = 0; $ret = 0; $timeout = 0; $parallel = 0; $retReq = 0
        if (-not [int]::TryParse($c.TxtTaskTimeout.Text, [ref]$timeout) -or $timeout -lt 0 -or $timeout -gt 1440) {
            Show-ToolkitMessage -Text ($script:T.ST_InvalidNumber -f $script:T.ST_TaskTimeout) -Icon Warning -Owner $win | Out-Null; return
        }
        if (-not [int]::TryParse($c.TxtParallelism.Text, [ref]$parallel) -or $parallel -lt 1 -or $parallel -gt 16) {
            Show-ToolkitMessage -Text ($script:T.ST_InvalidNumber -f $script:T.ST_Parallelism) -Icon Warning -Owner $win | Out-Null; return
        }
        if (-not [int]::TryParse($c.TxtRetentionRequired.Text, [ref]$retReq) -or $retReq -lt 0 -or $retReq -gt 3650) {
            Show-ToolkitMessage -Text ($script:T.ST_InvalidNumber -f $script:T.ST_RetentionRequired) -Icon Warning -Owner $win | Out-Null; return
        }
        if (-not [int]::TryParse($c.TxtDbLicDays.Text, [ref]$lic)) {
            Show-ToolkitMessage -Text ($script:T.ST_InvalidNumber -f $script:T.ST_DbLicDays) -Icon Warning -Owner $win | Out-Null; return
        }
        if (-not [int]::TryParse($c.TxtDbRetDays.Text, [ref]$ret)) {
            Show-ToolkitMessage -Text ($script:T.ST_InvalidNumber -f $script:T.ST_DbRetDays) -Icon Warning -Owner $win | Out-Null; return
        }

        # Copie profonde des parametres actuels puis application des champs
        $new = Merge-Settings -Base (Get-DefaultSettings) -Override $Settings
        $new.language        = "$($c.CboLanguage.SelectedItem.Tag)"
        $new.branding.companyName = $c.TxtCompany.Text
        $new.outputDirectory = ConvertTo-ToolkitRelativePath -AppRoot $AppRoot -Path $c.TxtOutputDir.Text
        $new.timestampFiles  = [bool]$c.ChkTimestamp.IsChecked
        $new.reports.html    = [bool]$c.ChkReportHtml.IsChecked
        $new.reports.xlsx    = [bool]$c.ChkReportXlsx.IsChecked
        $new.reports.csv     = [bool]$c.ChkReportCsv.IsChecked
        $new.openOutputAfter = [bool]$c.ChkOpenAfter.IsChecked
        $new.snapshotQuality = [int]$c.SldQuality.Value
        $new.csvDelimiter    = "$($c.CboDelimiter.SelectedItem.Tag)"
        $new.csvEncoding     = "$($c.CboEncoding.SelectedItem.Tag)"
        $new.simulationMode  = [bool]$c.ChkSimulation.IsChecked
        $new.autoConnect     = [bool]$c.ChkAutoLogin.IsChecked
        $new.debugLogging    = [bool]$c.ChkDebugLog.IsChecked
        $new.backgroundTasks = [bool]$c.ChkBackgroundTasks.IsChecked
        $new['taskTimeoutMinutes'] = $timeout
        $new['parallelism']        = $parallel
        $new['retentionRequiredDays'] = $retReq
        $new.dashboard.refreshOnStart       = [bool]$c.ChkDbRefresh.IsChecked
        $new.dashboard.includeRetention     = [bool]$c.ChkDbRetention.IsChecked
        $new.dashboard.licenseWarningDays   = $lic
        $new.dashboard.retentionWarningDays = $ret
        $new.autoUpdate.enabled = [bool]$c.ChkAutoUpdate.IsChecked

        try {
            $script:_ST_Result = Save-ToolkitSettings -AppRoot $AppRoot -Settings $new
        }
        catch {
            Write-ToolkitErrorLog $_ -Context 'Enregistrement des parametres'
            Show-ToolkitError -Message $script:T.ST_SaveErrorSimple -Details $_.Exception.Message -Title $script:T.ST_Title -Owner $win
            return
        }
        if ($script:_ST_Result.language -ne $Settings.language) {
            Show-ToolkitMessage -Text $script:T.ST_LangChanged -Title $script:T.ST_Title -Owner $win | Out-Null
        }
        $win.DialogResult = $true
    })

    if ($win.ShowDialog() -eq $true) { return $script:_ST_Result }
    return $null
}

<#
.SYNOPSIS
    Fenetre unique de demarrage : verifications automatiques puis connexion au serveur.
.DESCRIPTION
    Remplace l'ancienne chaine de fenetres (choix de langue, verification des dependances,
    dialogue de connexion Milestone). Deux etats dans la MEME fenetre :
      1. Verifications : modules (installes automatiquement si Internet), recherche de
         mise a jour en arriere-plan (jamais bloquante), options hors ligne.
      2. Connexion : serveur, mode d'authentification, connexion automatique.
    La langue se change dans le pied de fenetre ; au premier lancement elle est deduite
    de la langue de Windows.

    Toute la logique "pure" (adresse du serveur, liste des recents, parametres de
    connexion, comparaison de versions) est dans Settings.ps1, ServerConnection.ps1 et
    UpdateCheck.ps1 (testes). Ici : uniquement de l'interface.

    L'etat est dans $script:_LN et les fonctions sont au niveau du fichier : les
    gestionnaires WPF retrouvent ainsi tout par portee dynamique (pas de GetNewClosure).
.OUTPUTS
    @{ Result = 'connected' | 'closed'; Settings; Lang; PendingUpdate }
#>

function Get-LauncherText {
    param([string]$Key, $FormatArgs)
    $text = $script:T[$Key]
    if ($null -ne $FormatArgs) { return ($text -f @($FormatArgs)) }
    return $text
}

function Get-LauncherBrush {
    param([string]$Name)
    $script:_LN.Win.TryFindResource($Name)
}

function Set-LauncherStatus {
    # Memorise la cle (pas le texte) pour pouvoir retraduire si la langue change
    param([string]$Key, $FormatArgs)
    $script:_LN.Status = @{ Key = $Key; Args = $FormatArgs }
    $script:_LN.C.TxtCheckStatus.Text = if ($Key) { Get-LauncherText $Key $FormatArgs } else { '' }
    Update-UiNow
}

function Show-LauncherCheckError {
    param([string]$Key, $FormatArgs)
    $c = $script:_LN.C
    $script:_LN.Error = if ($Key) { @{ Key = $Key; Args = $FormatArgs } } else { $null }
    if ($Key) {
        $c.TxtCheckError.Text       = Get-LauncherText $Key $FormatArgs
        $c.BrdCheckError.Visibility = 'Visible'
    }
    else { $c.BrdCheckError.Visibility = 'Collapsed' }
}

function Set-LauncherRow {
    <#
    .SYNOPSIS
        Cree ou met a jour une ligne de la liste des verifications.
        State : pending | working | ok | error | info
    #>
    param(
        [Parameter(Mandatory)] [string]$Id,
        [string]$LabelKey,
        [string]$State = 'pending',
        [string]$RightKey,
        $RightArgs,
        [string]$RightText
    )
    $rows = $script:_LN.Rows
    if (-not $rows.ContainsKey($Id)) {
        $mark = [System.Windows.Controls.TextBlock]::new()
        $mark.Width = 22; $mark.FontSize = 15; $mark.FontWeight = 'Bold'; $mark.VerticalAlignment = 'Center'
        $label = [System.Windows.Controls.TextBlock]::new()
        $label.VerticalAlignment = 'Center'; $label.TextTrimming = 'CharacterEllipsis'
        $label.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'LText')
        $right = [System.Windows.Controls.TextBlock]::new()
        $right.VerticalAlignment = 'Center'; $right.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
        $right.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'LTextMuted')

        $grid = [System.Windows.Controls.Grid]::new()
        $grid.Margin = [System.Windows.Thickness]::new(0, 9, 0, 9)
        foreach ($w in @('Auto', '*', 'Auto')) {
            $cd = [System.Windows.Controls.ColumnDefinition]::new()
            $cd.Width = if ($w -eq '*') { [System.Windows.GridLength]::new(1, 'Star') } else { [System.Windows.GridLength]::Auto }
            [void]$grid.ColumnDefinitions.Add($cd)
        }
        [System.Windows.Controls.Grid]::SetColumn($label, 1)
        [System.Windows.Controls.Grid]::SetColumn($right, 2)
        [void]$grid.Children.Add($mark); [void]$grid.Children.Add($label); [void]$grid.Children.Add($right)
        [void]$script:_LN.C.ChecksList.Children.Add($grid)
        $rows[$Id] = @{ Mark = $mark; Label = $label; Right = $right }
    }
    $row = $rows[$Id]
    if ($LabelKey) { $row.LabelKey = $LabelKey }
    $row.RightKey = $RightKey; $row.RightArgs = $RightArgs; $row.RightText = $RightText
    $row.State = $State
    Update-LauncherRows
}

function Update-LauncherRows {
    # (Re)applique textes et couleurs : appele a chaque changement et au changement de langue
    foreach ($id in @($script:_LN.Rows.Keys)) {
        $row = $script:_LN.Rows[$id]
        if ($row.LabelKey) { $row.Label.Text = Get-LauncherText $row.LabelKey $row.LabelArgs }
        $row.Right.Text = if ($row.RightKey) { Get-LauncherText $row.RightKey $row.RightArgs } else { "$($row.RightText)" }
        switch ($row.State) {
            'ok'      { $row.Mark.Text = [string][char]0x2713; $row.Mark.Foreground = Get-LauncherBrush 'LOk' }
            'error'   { $row.Mark.Text = [string][char]0x2717; $row.Mark.Foreground = Get-LauncherBrush 'LError' }
            'working' { $row.Mark.Text = [string][char]0x25CF; $row.Mark.Foreground = Get-LauncherBrush 'LAccent' }
            'info'    { $row.Mark.Text = [string][char]0x2022; $row.Mark.Foreground = Get-LauncherBrush 'LTextMuted' }
            default   { $row.Mark.Text = [string][char]0x25CB; $row.Mark.Foreground = Get-LauncherBrush 'LTextMuted' }
        }
    }
}

function Update-LauncherTexts {
    $c = $script:_LN.C
    $win = $script:_LN.Win
    # Petits ecrans (1366 x 768 a 125 %) : la fenetre ne depasse jamais la zone utile,
    # le contenu defile (ScrollViewer de Launcher.xaml).
    try {
        $area = Get-ToolkitWorkArea
        $win.MaxHeight = $area.Height
        if ($win.Height -gt $area.Height) { $win.Height = $area.Height }
    }
    catch { Write-Verbose "Zone d'ecran illisible : $_" }
    # Boites de dialogue du Launcher : rattachees a cette fenetre (jamais derriere)
    $script:ToolkitDialogOwner = $win
    $win.Title            = 'Milestone Toolkit'
    $c.TxtVersion.Text    = Get-LauncherText 'LN_Version' $script:AppVersion
    $c.BtnRetry.Content   = $script:T.LN_BtnRetry
    $c.BtnPrepareCache.Content = if ($script:_LN.CacheReady) { $script:T.LN_BtnUpdateCache } else { $script:T.LN_BtnPrepareCache }
    $c.BtnRecheck.Content = $script:T.LN_BtnRecheck
    $c.BtnOptions.Content = if ($c.BrdOptions.Visibility -eq 'Visible') { $script:T.LN_BtnOptionsHide } else { $script:T.LN_BtnOptions }
    $c.LblLanguage.Text   = $script:T.LN_Language
    $c.TxtConnectTitle.Text = $script:T.LN_ConnectTitle
    $c.LblServer.Text     = $script:T.LN_Server
    $c.LblAuth.Text       = $script:T.LN_AuthLabel
    $c.RbWindows.Content      = $script:T.LN_AuthWindows
    $c.RbWindowsOther.Content = $script:T.LN_AuthWindowsOther
    $c.RbBasic.Content        = $script:T.LN_AuthBasic
    $c.LblUser.Text       = $script:T.LN_User
    $c.LblPassword.Text   = $script:T.LN_Password
    $c.ChkAutoConnect.Content = $script:T.LN_AutoConnect
    $c.BtnConnect.Content = $script:T.LN_BtnConnect
    $c.BtnMilestoneDialog.Content = $script:T.LN_MilestoneDialog
    $c.BtnAutoCancel.Content = $script:T.LN_BtnCancel
    $c.TxtInfoTitle.Text  = $script:T.LN_InfoTitle
    $c.TxtInfoBody.Text   = $script:T.LN_InfoBody
    $c.TxtSimTitle.Text   = $script:T.LN_SimTitle
    $c.TxtSimBody.Text    = $script:T.LN_SimBody

    # Textes memorises par cle : on les retraduit
    if ($script:_LN.Status) { $c.TxtCheckStatus.Text = if ($script:_LN.Status.Key) { Get-LauncherText $script:_LN.Status.Key $script:_LN.Status.Args } else { '' } }
    if ($script:_LN.Error)  { $c.TxtCheckError.Text  = Get-LauncherText $script:_LN.Error.Key $script:_LN.Error.Args }
    if ($script:_LN.ConnectError) { $c.TxtConnectError.Text = Get-LauncherText $script:_LN.ConnectError.Key $script:_LN.ConnectError.Args }
    if ($script:_LN.State -eq 'connect') { $c.TxtFooterStatus.Text = $script:T.LN_ChecksDone }
    if ($script:_LN.PendingUpdate) { $c.TxtChipUpdate.Text = Get-LauncherText 'LN_ChipUpdate' $script:_LN.PendingUpdate.Version }
    Update-LauncherOptionsInfo
    Update-LauncherRows
}

function Update-LauncherOptionsInfo {
    $cache = Get-OfflineCacheState -DependenciesPath $script:_LN.DepsPath
    $script:_LN.CacheReady = $cache.Exists
    $c = $script:_LN.C
    $c.TxtOptionsInfo.Text = if ($cache.IsComplete) { $script:T.LN_OptOffline }
        elseif ($cache.Exists) { Get-LauncherText 'LN_OptPartial' ($cache.Missing -join ', ') }
        else { $script:T.LN_OptOnline }
    $c.BtnPrepareCache.Content = if ($cache.Exists) { $script:T.LN_BtnUpdateCache } else { $script:T.LN_BtnPrepareCache }
}

function Set-LauncherBusy {
    param([bool]$Busy)
    $c = $script:_LN.C
    $c.ProgressChecks.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $c.BtnRetry.IsEnabled        = -not $Busy
    $c.BtnPrepareCache.IsEnabled = -not $Busy
    $c.BtnRecheck.IsEnabled      = -not $Busy
    $script:_LN.Busy = $Busy
}

function Invoke-LauncherChecks {
    <#
    .SYNOPSIS
        Etat 1 : verifie (et installe si besoin) les modules, puis les charge.
        Passe a l'etat "connexion" si tout est pret ; sinon affiche l'erreur et Reessayer.
    #>
    if ($script:_LN.Busy) { return }
    Set-LauncherBusy $true
    Show-LauncherCheckError $null
    $deps = $script:_LN.DepsPath
    $modules = @(Get-RequiredModules)
    try {
        Set-LauncherStatus 'LN_StChecking'
        foreach ($m in $modules) { Set-LauncherRow -Id $m.Name -LabelKey $m.DescriptionKey -State 'working' -RightKey 'LN_Checking' }

        $missing = [System.Collections.Generic.List[string]]::new()
        foreach ($m in $modules) {
            $st = Get-ModuleStatus -Name $m.Name -DependenciesPath $deps
            if ($st.Found -and -not $st.InRange) {
                # Version hors plage testee : avertissement seulement, le demarrage continue
                Write-ActivityLog "Module $($m.Name) $($st.Version) hors de la plage testee ($($st.Range))" -Level 'WARN'
                Set-LauncherRow -Id $m.Name -State 'info' -RightKey 'LN_ModuleOutOfRange' -RightArgs @($st.Version, $st.Range)
            }
            elseif ($st.Found -and $st.BelowRecommended) {
                # Dans la plage mais plus ancienne que conseille : information, le demarrage continue
                Write-ActivityLog "Module $($m.Name) $($st.Version) : version $($st.Recommended) recommandee (corrections utiles a l'outil)" -Level 'WARN'
                Set-LauncherRow -Id $m.Name -State 'info' -RightKey 'LN_ModuleBelowRecommended' -RightArgs @($st.Version, $st.Recommended)
            }
            elseif ($st.Found) {
                $right = if ($st.Source -eq 'cache') { @{ Key = 'LN_LocalCache' } } else { @{ Text = $st.Version } }
                Set-LauncherRow -Id $m.Name -State 'ok' -RightKey $right.Key -RightText $right.Text
            }
            else {
                Set-LauncherRow -Id $m.Name -State 'error' -RightKey 'LN_Missing'
                $missing.Add($m.Name)
            }
        }

        # Modules manquants : installation automatique si Internet est disponible
        if ($missing.Count -gt 0) {
            if (-not (Test-InternetForGallery)) {
                Write-ActivityLog "Demarrage : modules manquants sans Internet ($($missing -join ', '))" -Level 'WARN'
                Show-LauncherCheckError 'LN_ErrNoInternet' ($missing -join ', ')
                Set-LauncherStatus $null
                return
            }
            foreach ($name in @($missing)) {
                Set-LauncherStatus 'LN_StInstalling' $name
                Set-LauncherRow -Id $name -State 'working' -RightKey 'LN_Installing'
                try {
                    Install-ToolkitModule -Name $name
                    $st = Get-ModuleStatus -Name $name -DependenciesPath $deps
                    if (-not $st.Found) { throw "Module '$name' introuvable apres installation." }
                    Set-LauncherRow -Id $name -State 'ok' -RightText $st.Version
                    [void]$missing.Remove($name)
                }
                catch {
                    Write-ToolkitErrorLog $_ -Context "Installation du module $name"
                    Set-LauncherRow -Id $name -State 'error' -RightKey 'LN_Failed'
                    Show-LauncherCheckError 'LN_ErrInstall' @($name, $_.Exception.Message)
                    Set-LauncherStatus $null
                    return
                }
            }
        }

        # Chargement (Import-Module) : tout de suite, pour que la connexion puisse suivre
        Set-LauncherStatus 'LN_StLoading'
        try {
            $cache = Get-OfflineCacheState -DependenciesPath $deps
            $mode  = if ($cache.IsComplete) { 'Offline' } else { 'Online' }
            Write-ActivityLog "Modules : mode $mode (cache local complet : $($cache.IsComplete))" -Level 'DEBUG'
            Initialize-RequiredModules -InstallMode $mode -DependenciesPath $deps `
                -Log { param($Message) Write-ActivityLog "Modules : $Message" -Level 'DEBUG' }
        }
        catch {
            Write-ToolkitErrorLog $_ -Context 'Chargement des modules'
            Show-LauncherCheckError 'LN_ErrLoad' $_.Exception.Message
            Set-LauncherStatus $null
            return
        }

        $script:_LN.ModulesReady = $true
        Set-LauncherStatus 'LN_StReady'
        # Courte pause pour que l'utilisateur voie "Tout est pret", puis la connexion
        $script:_LN.ReadyTimer = [System.Windows.Threading.DispatcherTimer]::new()
        $script:_LN.ReadyTimer.Interval = [TimeSpan]::FromMilliseconds(500)
        $script:_LN.ReadyTimer.Add_Tick({
            $script:_LN.ReadyTimer.Stop()
            Set-LauncherState 'connect'
        })
        $script:_LN.ReadyTimer.Start()
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Verifications de demarrage'
        Show-LauncherCheckError 'LN_ErrLoad' $_.Exception.Message
    }
    finally { Set-LauncherBusy $false }
}

function Set-LauncherState {
    param([ValidateSet('checks', 'connect')] [string]$State)
    $c = $script:_LN.C
    $script:_LN.State = $State
    if ($State -eq 'checks') {
        $c.PanelChecks.Visibility  = 'Visible'
        $c.PanelConnect.Visibility = 'Collapsed'
        $c.BtnOptions.Visibility   = 'Visible'
        return
    }

    $c.PanelChecks.Visibility  = 'Collapsed'
    $c.PanelConnect.Visibility = 'Visible'
    $c.BtnOptions.Visibility   = 'Collapsed'
    $c.BrdOptions.Visibility   = 'Collapsed'
    $c.TxtFooterStatus.Text    = $script:T.LN_ChecksDone

    $s = $script:_LN.Settings
    $c.CboServer.ItemsSource = [string[]]@($s.recentServers)
    $c.CboServer.Text        = if ($s.lastServer) { $s.lastServer } elseif (@($s.recentServers).Count -gt 0) { @($s.recentServers)[0] } else { '' }
    switch ($s.authMode) {
        'windowsOther' { $c.RbWindowsOther.IsChecked = $true }
        'basic'        { $c.RbBasic.IsChecked = $true }
        default        { $c.RbWindows.IsChecked = $true }
    }
    $c.TxtUser.Text              = "$($s.lastUser)"
    $c.ChkAutoConnect.IsChecked  = [bool]$s.autoConnect
    $c.CardSimulation.Visibility = if ($s.simulationMode) { 'Visible' } else { 'Collapsed' }
    Update-LauncherAuthFields
    Update-LauncherTexts
    [void]$c.CboServer.Focus()

    # Connexion automatique : une seule fois, annulable, et seulement avec le compte Windows
    # courant (aucun mot de passe n'est memorise).
    if (-not $script:_LN.AutoTried -and $s.autoConnect -and $s.lastServer -and $s.authMode -eq 'windows') {
        $script:_LN.AutoTried = $true
        $script:_LN.AutoLeft  = 3
        $c.BrdAutoConnect.Visibility = 'Visible'
        $c.TxtAutoConnect.Text = Get-LauncherText 'LN_AutoIn' @($s.lastServer, $script:_LN.AutoLeft)
        $script:_LN.AutoTimer = [System.Windows.Threading.DispatcherTimer]::new()
        $script:_LN.AutoTimer.Interval = [TimeSpan]::FromSeconds(1)
        $script:_LN.AutoTimer.Add_Tick({
            $script:_LN.AutoLeft--
            if ($script:_LN.AutoLeft -gt 0) {
                $script:_LN.C.TxtAutoConnect.Text = Get-LauncherText 'LN_AutoIn' @($script:_LN.Settings.lastServer, $script:_LN.AutoLeft)
            }
            else {
                Stop-LauncherAutoConnect
                Invoke-LauncherConnect
            }
        })
        $script:_LN.AutoTimer.Start()
    }
}

function Stop-LauncherAutoConnect {
    if ($script:_LN.AutoTimer) { $script:_LN.AutoTimer.Stop() }
    $script:_LN.C.BrdAutoConnect.Visibility = 'Collapsed'
}

function Update-LauncherAuthFields {
    # Utilisateur et mot de passe : actifs seulement quand le mode les demande
    $c = $script:_LN.C
    $need = [bool]($c.RbWindowsOther.IsChecked -or $c.RbBasic.IsChecked)
    $c.TxtUser.IsEnabled     = $need
    $c.PwdPassword.IsEnabled = $need
}

function Show-LauncherConnectError {
    param([string]$Key, $FormatArgs)
    $c = $script:_LN.C
    $script:_LN.ConnectError = if ($Key) { @{ Key = $Key; Args = $FormatArgs } } else { $null }
    if ($Key) {
        $c.TxtConnectError.Text       = Get-LauncherText $Key $FormatArgs
        $c.BrdConnectError.Visibility = 'Visible'
    }
    else { $c.BrdConnectError.Visibility = 'Collapsed' }
}

function Set-LauncherConnectBusy {
    param([bool]$Busy)
    $c = $script:_LN.C
    foreach ($n in @('CboServer', 'RbWindows', 'RbWindowsOther', 'RbBasic', 'ChkAutoConnect', 'BtnConnect', 'BtnMilestoneDialog', 'CboLanguage')) {
        $c[$n].IsEnabled = -not $Busy
    }
    if ($Busy) { $c.TxtUser.IsEnabled = $false; $c.PwdPassword.IsEnabled = $false } else { Update-LauncherAuthFields }
    $c.ProgressConnect.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $script:_LN.Busy = $Busy
}

function Complete-LauncherConnection {
    # Succes : memorise le serveur et les choix (jamais le mot de passe), puis ferme la fenetre
    param([string]$Server, [hashtable]$Info, [bool]$FromMilestoneDialog)
    $c = $script:_LN.C
    $s = $script:_LN.Settings
    if (-not $FromMilestoneDialog -and $Server) {
        $s.recentServers = @(Add-RecentServer -Recent $s.recentServers -Server $Server)
        $s.lastServer    = $Server
        $s.authMode      = $script:_LN.AuthMode
        if ($script:_LN.AuthMode -ne 'windows') { $s.lastUser = $c.TxtUser.Text.Trim() }
    }
    $s.autoConnect = [bool]$c.ChkAutoConnect.IsChecked
    try { $script:_LN.Settings = Save-ToolkitSettings -AppRoot $script:_LN.AppRoot -Settings $s }
    catch { Write-ToolkitErrorLog $_ -Context 'Memorisation du serveur' -Level 'WARN' }
    Write-ActivityLog "Connecte au serveur Milestone '$($Info.ServerName)' (version $($Info.Version))" -Level 'INFO'
    $c.PwdPassword.Clear()
    $script:_LN.Result = 'connected'
    $script:_LN.Win.Close()
}

function Invoke-LauncherConnect {
    <#
    .SYNOPSIS
        Bouton "Se connecter" (et connexion automatique). Les erreurs restent affichees
        sous le bouton et sont journalisees ; l'utilisateur peut corriger et reessayer.
    #>
    if ($script:_LN.Busy) { return }
    Stop-LauncherAutoConnect
    Show-LauncherConnectError $null
    $c = $script:_LN.C

    $typed = "$($c.CboServer.Text)".Trim()
    if (-not $typed) { Show-LauncherConnectError 'LN_ErrServerEmpty'; return }
    $uri = ConvertTo-ServerUri -Address $typed
    if (-not $uri) { Show-LauncherConnectError 'LN_ErrServerInvalid'; return }

    $mode = if ($c.RbBasic.IsChecked) { 'basic' } elseif ($c.RbWindowsOther.IsChecked) { 'windowsOther' } else { 'windows' }
    $script:_LN.AuthMode = $mode
    $cred = $null
    if ($mode -ne 'windows') {
        if (-not $c.TxtUser.Text.Trim() -or $c.PwdPassword.SecurePassword.Length -eq 0) {
            Show-LauncherConnectError 'LN_ErrCredentials'; return
        }
        $cred = [System.Management.Automation.PSCredential]::new($c.TxtUser.Text.Trim(), $c.PwdPassword.SecurePassword)
    }

    Set-LauncherConnectBusy $true
    $c.TxtFooterStatus.Text = Get-LauncherText 'LN_Connecting' $typed
    Update-UiNow
    try {
        # Connect-ManagementServer bloque l'interface quelques secondes (la connexion
        # appartient a ce processus) : le bouton et les champs sont donc desactives.
        $info = Connect-ToolkitServer -ServerUri $uri -AuthMode $mode -Credential $cred
        Complete-LauncherConnection -Server $typed -Info $info -FromMilestoneDialog $false
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Connexion au serveur Milestone (fenetre de demarrage)'
        Show-LauncherConnectError 'LN_ConnectFailed' $_.Exception.Message
        $c.TxtFooterStatus.Text = $script:T.LN_ChecksDone
        Set-LauncherConnectBusy $false
    }
}

function Invoke-LauncherMilestoneDialog {
    # Ancien chemin : dialogue de connexion fourni par MilestonePSTools
    if ($script:_LN.Busy) { return }
    Stop-LauncherAutoConnect
    Show-LauncherConnectError $null
    Set-LauncherConnectBusy $true
    try {
        $params = @{ ShowDialog = $true; AcceptEula = $true; Force = $true; DisableAutoLogin = $true }
        Connect-ManagementServer @params -ErrorAction Stop
        $info = @{ ServerName = ''; Version = '' }
        try {
            $ms = Get-VmsManagementServer -ErrorAction Stop
            $info.ServerName = "$($ms.Name)"; $info.Version = "$($ms.Version)"
        }
        catch { Write-ToolkitErrorLog $_ -Context 'Lecture du serveur de gestion' -Level 'WARN' }
        Complete-LauncherConnection -Server '' -Info $info -FromMilestoneDialog $true
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Connexion au serveur Milestone (dialogue Milestone)'
        Show-LauncherConnectError 'LN_ConnectFailed' $_.Exception.Message
        Set-LauncherConnectBusy $false
    }
}

function Invoke-LauncherPrepareCache {
    # Option "Preparer le cache hors ligne" : telecharge les modules dans Dependencies/
    if ($script:_LN.Busy) { return }
    $answer = Show-ToolkitMessage -Text $script:T.SC_SaveConfirm -Title $script:T.SC_SaveTitle -Buttons YesNo -Icon Question `
        -ConfirmLabel $script:T.SC_BtnPrepareConfirm -CancelLabel $script:T.UI_Cancel
    if ("$answer" -ne 'Yes') { return }
    if (-not (Test-InternetForGallery)) { Show-LauncherCheckError 'LN_CacheNoInternet'; return }

    Set-LauncherBusy $true
    Show-LauncherCheckError $null
    try {
        foreach ($m in @(Get-RequiredModules)) {
            Set-LauncherStatus 'LN_CachePreparing' $m.Name
            Set-LauncherRow -Id $m.Name -State 'working' -RightKey 'LN_Installing'
            try { Save-ModuleToCache -Name $m.Name -DependenciesPath $script:_LN.DepsPath }
            catch {
                Write-ToolkitErrorLog $_ -Context "Cache hors ligne : $($m.Name)"
                Show-LauncherCheckError 'LN_CacheError' $_.Exception.Message
                Set-LauncherRow -Id $m.Name -State 'error' -RightKey 'LN_Failed'
                return
            }
            Set-LauncherRow -Id $m.Name -State 'ok' -RightKey 'LN_LocalCache'
        }
        Set-LauncherStatus 'LN_CacheDone'
        Update-LauncherOptionsInfo
    }
    finally { Set-LauncherBusy $false }
}

function Switch-LauncherLanguage {
    param([string]$Code)
    if ($Code -notin $script:AllowedLanguages -or $Code -eq $script:Lang) { return }
    $script:Lang = $Code
    . (Join-Path $script:_LN.AppRoot "src/Lang/$Code.ps1")
    $script:_LN.Settings.language = $Code
    try { $script:_LN.Settings = Save-ToolkitSettings -AppRoot $script:_LN.AppRoot -Settings $script:_LN.Settings }
    catch { Write-ToolkitErrorLog $_ -Context 'Memorisation de la langue' -Level 'WARN' }
    Update-LauncherTexts
}

function Show-Launcher {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Settings
    )

    $ui = Import-ToolkitWindow -Name 'Launcher'
    $script:_LN = @{
        AppRoot = $AppRoot; DepsPath = (Join-Path $AppRoot 'Dependencies')
        Win = $ui.Window; C = $ui.Controls; Settings = $Settings
        Rows = @{}; Busy = $false; State = 'checks'; Result = 'closed'
        Status = $null; Error = $null; ConnectError = $null; PendingUpdate = $null
        AutoTried = $false; ModulesReady = $false; CacheReady = $false; AuthMode = 'windows'
    }
    $c = $script:_LN.C
    $win = $script:_LN.Win
    # Petits ecrans (1366 x 768 a 125 %) : la fenetre ne depasse jamais la zone utile,
    # le contenu defile (ScrollViewer de Launcher.xaml).
    try {
        $area = Get-ToolkitWorkArea
        $win.MaxHeight = $area.Height
        if ($win.Height -gt $area.Height) { $win.Height = $area.Height }
    }
    catch { Write-Verbose "Zone d'ecran illisible : $_" }
    # Boites de dialogue du Launcher : rattachees a cette fenetre (jamais derriere)
    $script:ToolkitDialogOwner = $win

    # Selecteur de langue
    $c.CboLanguage.ItemsSource = @(
        [pscustomobject]@{ Code = 'fr'; Label = 'Français' }
        [pscustomobject]@{ Code = 'en'; Label = 'English' }
    )
    $c.CboLanguage.SelectedValue = $script:Lang
    $c.BtnConnect.IsDefault = $true

    Update-LauncherTexts
    Set-LauncherState 'checks'
    Set-LauncherBusy $false
    # Lignes creees dans l'ordre d'affichage : modules d'abord, mise a jour en dernier
    foreach ($m in @(Get-RequiredModules)) { Set-LauncherRow -Id $m.Name -LabelKey $m.DescriptionKey -State 'pending' -RightText '' }
    Set-LauncherRow -Id 'update' -LabelKey 'LN_UpdChecking' -State 'working' -RightKey 'LN_UpdBackground'

    # --- Evenements
    $c.CboLanguage.Add_SelectionChanged({ Switch-LauncherLanguage -Code "$($script:_LN.C.CboLanguage.SelectedValue)" })
    $c.BtnRetry.Add_Click({ Invoke-LauncherChecks })
    $c.BtnRecheck.Add_Click({ Invoke-LauncherChecks })
    $c.BtnPrepareCache.Add_Click({
        try { Invoke-LauncherPrepareCache }
        catch { Write-ToolkitErrorLog $_ -Context 'Cache hors ligne'; Show-LauncherCheckError 'LN_CacheError' $_.Exception.Message; Set-LauncherBusy $false }
    })
    $c.BtnOptions.Add_Click({
        $b = $script:_LN.C.BrdOptions
        $b.Visibility = if ($b.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }
        Update-LauncherOptionsInfo
        Update-LauncherTexts
    })
    foreach ($rb in @($c.RbWindows, $c.RbWindowsOther, $c.RbBasic)) { $rb.Add_Checked({ Update-LauncherAuthFields }) }
    $c.BtnConnect.Add_Click({ Invoke-LauncherConnect })
    $c.BtnMilestoneDialog.Add_Click({ Invoke-LauncherMilestoneDialog })
    $c.BtnAutoCancel.Add_Click({ Stop-LauncherAutoConnect })

    $win.Add_Loaded({
        # 1) Verification de mise a jour en arriere-plan (jamais bloquante)
        $upd = $script:_LN.Settings.autoUpdate
        if ($upd -and $upd.enabled -eq $false) {
            Set-LauncherRow -Id 'update' -LabelKey 'LN_UpdDisabled' -State 'info' -RightText ''
        }
        else {
            try {
                $script:_LN.UpdateCheck = Start-UpdateCheckAsync -CurrentVersion $script:AppVersion
                $script:_LN.UpdateTimer = [System.Windows.Threading.DispatcherTimer]::new()
                $script:_LN.UpdateTimer.Interval = [TimeSpan]::FromMilliseconds(500)
                $script:_LN.UpdateTimer.Add_Tick({
                    $res = Get-UpdateCheckResult -Check $script:_LN.UpdateCheck
                    if ($null -eq $res) { return }
                    $script:_LN.UpdateTimer.Stop()
                    switch ($res.Status) {
                        'Available' {
                            $script:_LN.PendingUpdate = $res.Update
                            $script:PendingUpdate     = $res.Update
                            Set-LauncherRow -Id 'update' -LabelKey 'LN_UpdAvailable' -State 'info' -RightText ''
                            $script:_LN.Rows['update'].LabelArgs = $res.Update.Version
                            $script:_LN.C.TxtChipUpdate.Text = Get-LauncherText 'LN_ChipUpdate' $res.Update.Version
                            $script:_LN.C.ChipUpdate.Visibility = 'Visible'
                            Write-ActivityLog "Mise a jour disponible : $($res.Update.Tag)" -Level 'INFO'
                        }
                        'UpToDate' { Set-LauncherRow -Id 'update' -LabelKey 'LN_UpdUpToDate' -State 'ok' -RightText '' }
                        default    { Set-LauncherRow -Id 'update' -LabelKey 'LN_UpdNetErr' -State 'info' -RightText '' }
                    }
                    Update-LauncherRows
                })
                $script:_LN.UpdateTimer.Start()
            }
            catch {
                Write-ToolkitErrorLog $_ -Context 'Verification de mise a jour' -Level 'WARN'
                Set-LauncherRow -Id 'update' -LabelKey 'LN_UpdNetErr' -State 'info' -RightText ''
            }
        }
        # 2) Verification des modules, une fois la fenetre affichee
        $script:_LN.Win.Dispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::ContextIdle,
            [Action]{ Invoke-LauncherChecks }) | Out-Null
    })
    $win.Add_Closed({
        foreach ($t in @('UpdateTimer', 'AutoTimer', 'ReadyTimer')) { if ($script:_LN[$t]) { $script:_LN[$t].Stop() } }
    })

    [void]$win.ShowDialog()

    return [pscustomobject]@{
        Result        = $script:_LN.Result
        Settings      = $script:_LN.Settings
        Lang          = $script:Lang
        PendingUpdate = $script:_LN.PendingUpdate
    }
}

<#
.SYNOPSIS
    Fenetre unique de demarrage : verifications automatiques puis connexion au serveur.
.DESCRIPTION
    Remplace l'ancienne chaine de fenetres (choix de langue, verification des dependances,
    dialogue de connexion Milestone). Deux etats dans la MEME fenetre :
      1. Verifications : modules embarques dans le projet (decompresses une seule fois,
         en arriere-plan), recherche de mise a jour en arriere-plan (jamais bloquante).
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
    # Versions embarquees dans le projet (manifeste des paquets)
    $list = @(Get-RequiredModules -DependenciesPath $script:_LN.DepsPath | ForEach-Object {
        if ($_.Version) { "$($_.Name) $($_.Version)" } else { "$($_.Name) (?)" } }) -join ', '
    $script:_LN.C.TxtOptionsInfo.Text = Get-LauncherText 'LN_OptBundled' $list
}

function Set-LauncherBusy {
    param([bool]$Busy)
    $c = $script:_LN.C
    $c.ProgressChecks.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $c.BtnRetry.IsEnabled        = -not $Busy
    $c.BtnRecheck.IsEnabled      = -not $Busy
    $script:_LN.Busy = $Busy
}

function ConvertTo-LauncherErrorText {
    <#
    .SYNOPSIS
        Pure : message d'erreur utile ('' si aucun). Ignore les valeurs vides ou faites
        d'espaces qu'une fonction peut renvoyer par megarde ($null ecrit dans la sortie).
    #>
    param([AllowNull()] [object[]]$Value)
    $texts = @($Value | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    if ($texts.Count -eq 0) { return '' }
    return $texts[-1]
}

function Invoke-LauncherExtraction {
    <#
    .SYNOPSIS
        Decompresse un paquet embarque dans un runspace (~260 Mo pour MilestonePSTools) :
        la fenetre reste reactive et la ligne du module affiche la progression.
        Retourne '' si tout va bien, sinon le message d'erreur (journalise).
    #>
    param([Parameter(Mandatory)] $Entry)
    $name = $Entry.Name
    $job = Start-BundledPackageInstallAsync -DependenciesPath $script:_LN.DepsPath -Name $name
    $script:_LN.Extraction = $job
    $extractClock = [System.Diagnostics.Stopwatch]::StartNew()
    $flush = {
        while ($job.Sync.Messages.Count -gt 0) {
            $m = $job.Sync.Messages[0]; $job.Sync.Messages.RemoveAt(0)
            Write-ActivityLog "Modules : $m" -Level 'INFO'
        }
    }
    try {
        while (-not $job.Handle.IsCompleted) {
            $key = switch ($job.Sync.Step) { 'Verify' { 'LN_PkgVerify' } 'Extract' { 'LN_PkgExtract' } 'Warm' { 'LN_PkgWarm' } default { 'LN_PkgJoin' } }
            # $null = : rien ne doit s'ajouter a la valeur de retour (message d'erreur)
            if (-not $script:_LN.Closed) { $null = Set-LauncherRow -Id $name -State 'working' -RightKey $key -RightArgs $job.Sync.Percent }
            $null = & $flush
            $null = Update-UiNow
            Start-Sleep -Milliseconds 100
        }
        $null = & $flush
        try {
            $null = $job.Ps.EndInvoke($job.Handle)
            if ($job.Ps.HadErrors -and $job.Ps.Streams.Error.Count -gt 0) { throw $job.Ps.Streams.Error[0].Exception }
            Write-ActivityLog ("Modules : {0} decompresse et prepare en {1:N1} s (premier lancement)" -f $name, $extractClock.Elapsed.TotalSeconds) -Level 'INFO'
            return ''
        }
        catch {
            $msg = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
            # Fenetre fermee : arret demande, pas une erreur (reprise au prochain demarrage)
            if ($script:_LN.Closed) { Write-ActivityLog "Modules : decompression de $name interrompue (fenetre fermee)" -Level 'INFO' }
            else { Write-ToolkitErrorLog $_ -Context "Decompression du module embarque $name" }
            return $msg
        }
    }
    finally {
        $job.Ps.Dispose()
        $script:_LN.Extraction = $null
    }
}

function Invoke-LauncherChecks {
    <#
    .SYNOPSIS
        Etat 1 : decompresse si besoin les modules embarques (une seule fois, en arriere-plan),
        puis les charge depuis le projet. Passe a l'etat "connexion" si tout est pret ;
        sinon affiche l'erreur et Reessayer.
    #>
    if ($script:_LN.Busy) { return }
    Set-LauncherBusy $true
    Show-LauncherCheckError $null
    $deps = $script:_LN.DepsPath
    $modules = @(Get-RequiredModules -DependenciesPath $deps)
    try {
        Set-LauncherStatus 'LN_StChecking'
        foreach ($m in $modules) { Set-LauncherRow -Id $m.Name -LabelKey $m.DescriptionKey -State 'working' -RightKey 'LN_Checking' }
        Add-BundledModulePath -DependenciesPath $deps

        # 1) Premier lancement (ou nouvelle version livree) : decompression en arriere-plan
        $packageErrors = @{}
        foreach ($entry in @(Get-BundledPackagesToExtract -DependenciesPath $deps -Names @($modules.Name))) {
            Set-LauncherStatus 'LN_StExtracting' $entry.Name
            $err = ConvertTo-LauncherErrorText @(Invoke-LauncherExtraction -Entry $entry)
            if ($script:_LN.Closed) { return }
            if ($err) { $packageErrors[$entry.Name] = $err }
        }

        # 2) Chargement par chemin complet (secours : version du PC, avec avertissement)
        Set-LauncherStatus 'LN_StLoading'
        $log = { param($Message, $Level) Write-ActivityLog "Modules : $Message" -Level $(if ($Level) { $Level } else { 'INFO' }) }
        $fallbacks = [System.Collections.Generic.List[object]]::new()
        foreach ($m in $modules) {
            Update-UiNow
            $importClock = [System.Diagnostics.Stopwatch]::StartNew()
            $r = Import-BundledModule -Name $m.Name -Version $m.Version -DependenciesPath $deps -Log $log `
                -NoExtract -KnownPackageError "$($packageErrors[$m.Name])"
            Write-ActivityLog ("Modules : import de {0} en {1:N1} s" -f $m.Name, $importClock.Elapsed.TotalSeconds) -Level 'INFO'
            switch ($r.Source) {
                'bundled' { Set-LauncherRow -Id $m.Name -State 'ok' -RightKey 'LN_ModuleBundled' -RightArgs $r.Version }
                'system'  {
                    Set-LauncherRow -Id $m.Name -State 'info' -RightKey 'LN_ModuleSystem' -RightArgs $r.Version
                    $fallbacks.Add($r)
                }
                default {
                    Set-LauncherRow -Id $m.Name -State 'error' -RightKey 'LN_Failed'
                    Show-LauncherCheckError 'LN_ErrModuleUnavailable' @($m.Name, $r.PackageError)
                    Set-LauncherStatus $null
                    return
                }
            }
        }
        # Avertissement bien visible : le paquet du projet est abime, une autre version tourne
        foreach ($f in $fallbacks) {
            $detail = if ("$($f.PackageError)".Trim()) { "$($f.PackageError)".Trim() } else { Get-LauncherText 'LN_WarnUnknownDetail' $script:ToolkitLogDirectory }
            Show-ToolkitMessage -Text (Get-LauncherText 'LN_WarnSystemFallback' @($f.Name, $f.Version, $f.Expected, $detail)) `
                -Title $script:T.LN_WarnSystemFallbackTitle -Icon Warning | Out-Null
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
    finally { if (-not $script:_LN.Closed) { Set-LauncherBusy $false } }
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
    # Serveurs de l'outil + historique du profil Windows, "localhost" a defaut
    $choice = Get-LauncherServerChoice -LastServer $s.lastServer -Recent $s.recentServers -Shared (Read-SharedServerHistory)
    $c.CboServer.ItemsSource = $choice.Items
    $c.CboServer.Text        = $choice.Text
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
        # Court : on peut toujours se deconnecter ensuite pour changer de serveur
        $script:_LN.AutoLeft  = 1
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
    if ($Server) {
        $s.recentServers = @(Add-RecentServer -Recent $s.recentServers -Server $Server)
        $s.lastServer    = $Server
        Save-SharedServerHistory -Server $Server
    }
    if (-not $FromMilestoneDialog -and $Server) {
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
        # Le dialogue Milestone garde son propre historique : on retient aussi le serveur choisi
        $server = ''
        try {
            $login = Get-LoginSettings -ErrorAction Stop | Select-Object -First 1
            if ($login) { $server = ConvertFrom-LoginUri -Uri $login.Uri }
        }
        catch { Write-ToolkitErrorLog $_ -Context 'Lecture du serveur choisi dans le dialogue Milestone' -Level 'WARN' }
        Complete-LauncherConnection -Server $server -Info $info -FromMilestoneDialog $true
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Connexion au serveur Milestone (dialogue Milestone)'
        Show-LauncherConnectError 'LN_ConnectFailed' $_.Exception.Message
        Set-LauncherConnectBusy $false
    }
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
        AutoTried = $false; ModulesReady = $false; AuthMode = 'windows'
        Closed = $false; Extraction = $null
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
    foreach ($m in @(Get-RequiredModules -DependenciesPath $script:_LN.DepsPath)) { Set-LauncherRow -Id $m.Name -LabelKey $m.DescriptionKey -State 'pending' -RightText '' }
    Set-LauncherRow -Id 'update' -LabelKey 'LN_UpdChecking' -State 'working' -RightKey 'LN_UpdBackground'

    # --- Evenements
    $c.CboLanguage.Add_SelectionChanged({ Switch-LauncherLanguage -Code "$($script:_LN.C.CboLanguage.SelectedValue)" })
    $c.BtnRetry.Add_Click({ Invoke-LauncherChecks })
    $c.BtnRecheck.Add_Click({ Invoke-LauncherChecks })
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
        # Decompression en cours : arret propre (le dossier ".partial" est supprime,
        # elle reprendra au prochain demarrage)
        $script:_LN.Closed = $true
        if ($script:_LN.Extraction) { $script:_LN.Extraction.Sync.Cancel = $true }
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

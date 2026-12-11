<#
.SYNOPSIS
    Point d'entree principal de l'application Milestone Toolkit (fenetre principale).
.DESCRIPTION
    Appele par Bootstrap.ps1 une fois la langue choisie et les dependances verifiees.

    Organisation du fichier :
      1. Chargement des scripts (Core = services, Actions = fonctionnalites)
      2. Parametres utilisateur  -> $script:Settings (persistants) / $script:Config (execution)
      3. Modules et connexion au serveur Milestone
      4. Fenetre : textes traduits, aide contextuelle
      5. Journal, file d'attente et execution des actions (Submit-ToolkitTask)
      6. Tableau de bord sante
      7. Evenements des boutons
#>

param(
    [Parameter()] [string]$RootPath,
    [Parameter()] [string]$Lang = 'fr',
    # Lance par Bootstrap apres Show-Launcher : modules deja charges et serveur deja connecte
    [Parameter()] [switch]$Preconnected,
    # Mise a jour detectee en arriere-plan par le Launcher (proposee apres la connexion)
    [Parameter()] $PendingUpdate
)

$script:AppRoot = $RootPath
$script:SrcPath = Join-Path $AppRoot 'src'
$script:Lang    = $Lang
$script:PendingUpdate = $PendingUpdate

# ============================================================
# 1. CHARGEMENT DES SCRIPTS
# ============================================================

. (Join-Path $script:SrcPath 'Version.ps1')
. (Join-Path $script:SrcPath "Lang/$Lang.ps1")

# Scripts Core necessaires aux actions : charges ici ET dans le runspace d'arriere-plan
$script:TaskCoreFiles = @(
    'RequiredModules', 'Initialize-Modules', 'Write-ActivityLog', 'Diagnostics', 'Invoke-PtzPreset',
    'Settings', 'ExportPresets', 'HealthSummary', 'UiHelpers', 'BackgroundTask'
)
$script:ActionFiles = @(
    'Get-SnapshotSelected', 'Get-SnapshotAll', 'Get-PtzPresetSnapshot', 'Export-HardwareReport',
    'Set-CameraGroupByModel', 'New-BulkAlarm', 'Get-RecordingStats', 'Get-LicenseInfo',
    'Get-CameraStatus', 'Get-PlaybackReport', 'Get-DashboardData'
)

# ServerConnection / UpdateCheck : utiles a la fenetre principale seulement (changer de serveur, mise a jour)
foreach ($core in @('ConsoleWindow') + $script:TaskCoreFiles + @('Show-SettingsWindow', 'ServerConnection', 'UpdateCheck')) {
    . (Join-Path $script:SrcPath "Core/$core.ps1")
}
foreach ($action in $script:ActionFiles) { . (Join-Path $script:SrcPath "Actions/$action.ps1") }

# ============================================================
# 2. PARAMETRES
# ============================================================

# Parametres persistants (UserData/settings.json), modifiables dans la fenetre Parametres
$script:Settings = Read-ToolkitSettings -AppRoot $script:AppRoot

# Journaux : dossier Logs/ (utilise par Write-ActivityLog et le pack diagnostic)
$script:ToolkitLogDirectory = Join-Path $script:AppRoot 'Logs'

function Set-DebugLogging {
    <#
    .SYNOPSIS
        Active ou desactive le journal detaille. Quand il est actif :
          - les lignes DEBUG (durees, etapes internes) sont ecrites dans le journal ;
          - une transcription PowerShell complete (Logs/Transcript_*.txt) enregistre
            aussi les messages "Verbose" des modules Milestone.
    #>
    param([bool]$Enabled)
    $script:LogDebugEnabled = $Enabled
    if ($Enabled -and -not $script:TranscriptActive) {
        $path = Join-Path $script:ToolkitLogDirectory ("Transcript_{0}_{1}.txt" -f (Get-Date -Format 'yyyy-MM-dd'), $script:LogSessionId)
        try {
            if (-not (Test-Path -LiteralPath $script:ToolkitLogDirectory)) {
                New-Item -Path $script:ToolkitLogDirectory -ItemType Directory -Force | Out-Null
            }
            Start-Transcript -Path $path -Append -ErrorAction Stop | Out-Null
            $script:TranscriptActive = $true
            $script:VerbosePreference = 'Continue'
            Write-ActivityLog "Journal detaille active (transcription : $(Split-Path -Leaf $path))" -Level 'INFO'
        }
        catch { Write-ToolkitErrorLog $_ -Context 'Demarrage de la transcription' -Level 'WARN' }
    }
    elseif (-not $Enabled -and $script:TranscriptActive) {
        try { Stop-Transcript -ErrorAction Stop | Out-Null } catch { Write-Verbose $_ }
        $script:TranscriptActive = $false
        $script:VerbosePreference = 'SilentlyContinue'
        Write-ActivityLog 'Journal detaille desactive' -Level 'INFO'
    }
}

# Configuration d'execution transmise aux actions (derivee des parametres)
function Update-RuntimeConfig {
    $s = $script:Settings
    $script:Config = @{
        appRoot          = $script:AppRoot
        outputDirectory  = Resolve-OutputDirectory -AppRoot $script:AppRoot -Path $s.outputDirectory
        snapshotQuality  = [int]$s.snapshotQuality
        csvDelimiter     = $s.csvDelimiter
        csvEncoding      = $s.csvEncoding
        timestampFiles   = [bool]$s.timestampFiles
        simulationMode   = [bool]$s.simulationMode
        lastExportPreset = $s.lastExportPreset
        logDirectory     = $script:ToolkitLogDirectory
        # Appele par l'export Hardware pour memoriser le prereglage utilise
        onPresetUsed     = {
            param([string]$PresetId)
            $script:Settings.lastExportPreset = $PresetId
            try { $script:Settings = Save-ToolkitSettings -AppRoot $script:AppRoot -Settings $script:Settings }
            catch { Write-Verbose "Prereglage non memorise : $_" }
            $script:Config.lastExportPreset = $PresetId
        }
    }
}
Update-RuntimeConfig

Remove-OldLogs -LogDirectory $script:Config.logDirectory -RetentionDays 30
Write-LogSessionHeader -Info (Get-ToolkitEnvironmentInfo -Lang $script:Lang) -Settings $script:Settings
Set-DebugLogging -Enabled ([bool]$script:Settings.debugLogging)

# ============================================================
# 3. MODULES ET CONNEXION
# ============================================================

$script:DependenciesPath = Join-Path $script:AppRoot 'Dependencies'
# Avec -Preconnected, le Launcher a deja verifie et charge les modules
if (-not $Preconnected) {
    $cache = Get-OfflineCacheState -DependenciesPath $script:DependenciesPath
    # Mode hors ligne uniquement si TOUS les modules sont dans le cache local
    $installMode = if ($cache.IsComplete) { 'Offline' } else { 'Online' }
    Write-ActivityLog "Modules : mode $installMode (cache local complet : $($cache.IsComplete))" -Level 'DEBUG'
    Initialize-RequiredModules -InstallMode $installMode -DependenciesPath $script:DependenciesPath `
        -Log { param($Message) Write-ActivityLog "Modules : $Message" -Level 'DEBUG' }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

$script:ServerName  = ''
$script:IsConnected = $false

function Connect-Toolkit {
    <#
    .SYNOPSIS
        Ouvre le dialogue de connexion Milestone. Retourne $true si connecte.
    #>
    $params = @{ ShowDialog = $true; AcceptEula = $true; Force = $true }
    # Auto-login desactive par defaut : un ancien serveur memorise et injoignable
    # bloquerait le demarrage sans laisser choisir un autre serveur.
    if (-not $script:Settings.autoConnect) { $params.DisableAutoLogin = $true }
    try {
        Connect-ManagementServer @params -ErrorAction Stop
        $script:IsConnected = $true
        $script:ServerName  = ''
        $version = ''
        try {
            $ms = Get-VmsManagementServer -ErrorAction Stop
            $script:ServerName = "$($ms.Name)"
            $version = "$($ms.Version)"
        }
        catch { Write-ToolkitErrorLog $_ -Context 'Lecture du serveur de gestion' -Level 'WARN' }
        Write-ActivityLog "Connecte au serveur Milestone '$($script:ServerName)' (version $version)" -Level 'INFO'
        return $true
    }
    catch {
        $script:IsConnected = $false
        Write-ToolkitErrorLog $_ -Context 'Connexion au serveur Milestone'
        $answer = Show-ToolkitMessage -Text (($script:T.App_ConnectFailed -f $_.Exception.Message) + "`n`n" + $script:T.App_ConnectRetry) `
            -Title $script:T.App_ConnectFailedTitle -Buttons YesNo -Icon Error
        if ("$answer" -eq 'Yes') { return Connect-Toolkit }
        return $false
    }
}

# Premiere connexion : sans serveur, l'application n'a pas d'utilite.
# exit 0 (et non 1) : l'utilisateur a choisi de ne pas reessayer, ce n'est pas une
# erreur. Un code d'erreur ferait attendre le .bat sur une console masquee (invisible).
if ($Preconnected) {
    # Connexion deja faite dans le Launcher : on relit seulement le nom et la version du serveur
    $script:IsConnected = $true
    try {
        $ms = Get-VmsManagementServer -ErrorAction Stop
        $script:ServerName = "$($ms.Name)"
    }
    catch { Write-ToolkitErrorLog $_ -Context 'Lecture du serveur de gestion' -Level 'WARN' }
}
elseif (-not (Connect-Toolkit)) { exit 0 }

Hide-Console

# ============================================================
# 4. FENETRE
# ============================================================

$ui = Import-ToolkitWindow -Name 'MainWindow'
$script:Window = $ui.Window
$script:C      = $ui.Controls       # tous les controles nommes : $C.BtnSettings, $C.LogOutput...
$C = $script:C

# --- Textes traduits
$C.LblOutputDirHeader.Text = $script:T.MW_LblOutputDir
$C.LblModeCapture.Text     = $script:T.MW_LblModeCapture
$C.LblDate.Text            = $script:T.MW_LblDate
$C.LblHeure.Text           = $script:T.MW_LblHeure
$C.LblSnapshots.Text       = $script:T.MW_LblSnapshots
$C.LblGestion.Text         = $script:T.MW_LblGestion
$C.LblMonitoring.Text      = $script:T.MW_LblMonitoring
$C.LblDiagnostic.Text      = $script:T.MW_LblDiagnostic
$C.LblVersion.Text         = $script:T.MW_Version
$C.BtnOutputDir.Content    = $script:T.MW_BtnOutputDir
$C.BtnOpenOutput.Content   = $script:T.MW_BtnOpenOutput
$C.BtnChangeServer.Content = $script:T.MW_BtnChangeServer
$C.BtnClearLog.Content     = $script:T.MW_BtnClearLog
$C.BtnLogFolder.Content    = $script:T.MW_BtnLogFolder
$C.BtnLogFolder.ToolTip    = $script:T.TT_LogFolder
$C.BtnDiagnostic.Content   = $script:T.MW_BtnDiagnostic
$C.BtnDiagnostic.ToolTip   = $script:T.TT_Diagnostic
$C.TxtJournalHint.Text     = $script:T.MW_JournalHint
$C.BtnCancel.Content       = $script:T.MW_BtnCancel
$C.BtnOpenResult.Content   = $script:T.MW_BtnOpenResult
$C.BtnSettings.Content.Children[1].Text = $script:T.MW_BtnSettings
$C.TabDashboard.Header     = $script:T.MW_TabDashboard
$C.TabJournal.Header       = $script:T.MW_TabJournal
$C.SimulationText.Text     = $script:T.MW_SimulationBanner
$C.TxtBadgeGroup.Text      = $script:T.MW_BadgeWrite
$C.TxtBadgeAlarms.Text     = $script:T.MW_BadgeWrite
$C.SnapshotMode.Items[0].Content = $script:T.MW_CbiLive
$C.SnapshotMode.Items[1].Content = $script:T.MW_CbiHistorique
$C.ActionStatus.Text       = $script:T.MW_StatusReady

$C.DbTitle.Text            = $script:T.DB_Title
$C.BtnDbRefresh.Content    = $script:T.DB_BtnRefresh
$C.BtnDbReport.Content     = $script:T.DB_BtnReport
$C.ChkDbRetention.Content  = $script:T.DB_ChkRetention
$C.DbIssuesTitle.Text      = $script:T.HS_IssuesTitle
$C.DbPlaceholder.Text      = $script:T.DB_NotLoaded

# --- Boutons d'action : libelle + aide contextuelle (infobulle)
$script:ActionDefs = @(
    @{ Btn = 'BtnSnapshotSelected'; Txt = 'TxtSnapshotSelected'; Label = 'MW_BtnSnapshotSel';    Tip = 'TT_SnapshotSel' }
    @{ Btn = 'BtnSnapshotAll';      Txt = 'TxtSnapshotAll';      Label = 'MW_BtnSnapshotAll';    Tip = 'TT_SnapshotAll' }
    @{ Btn = 'BtnPtzSnapshot';      Txt = 'TxtPtzSnapshot';      Label = 'MW_BtnPtz';            Tip = 'TT_Ptz' }
    @{ Btn = 'BtnExportHardware';   Txt = 'TxtExportHardware';   Label = 'MW_BtnExportHardware'; Tip = 'TT_ExportHW' }
    @{ Btn = 'BtnGroupByModel';     Txt = 'TxtGroupByModel';     Label = 'MW_BtnGroupByModel';   Tip = 'TT_GroupModel' }
    @{ Btn = 'BtnAlarms';           Txt = 'TxtAlarms';           Label = 'MW_BtnAlarms';         Tip = 'TT_Alarms' }
    @{ Btn = 'BtnCameraStatus';     Txt = 'TxtCameraStatus';     Label = 'MW_BtnCameraStatus';   Tip = 'TT_CamStatus' }
    @{ Btn = 'BtnPlaybackReport';   Txt = 'TxtPlaybackReport';   Label = 'MW_BtnPlaybackReport'; Tip = 'TT_Playback' }
    @{ Btn = 'BtnRecordingStats';   Txt = 'TxtRecordingStats';   Label = 'MW_BtnRecordingStats'; Tip = 'TT_RecStats' }
    @{ Btn = 'BtnLicenseInfo';      Txt = 'TxtLicenseInfo';      Label = 'MW_BtnLicenseInfo';    Tip = 'TT_License' }
)
foreach ($def in $script:ActionDefs) {
    $C[$def.Txt].Text    = $script:T[$def.Label]
    $C[$def.Btn].ToolTip = $script:T[$def.Tip]
}

# Tous les boutons desactives pendant une action ou sans connexion
$script:BusyButtons = @($script:ActionDefs | ForEach-Object { $C[$_.Btn] }) +
    @($C.BtnDbRefresh, $C.BtnDbReport, $C.BtnChangeServer, $C.BtnSettings)

$C.LogOutput.Document.Blocks.Clear()
$C.LogOutput.Document.PagePadding = [System.Windows.Thickness]::new(16, 12, 16, 12)
$C.SnapshotDate.SelectedDate = [datetime]::Today.AddDays(-1)

# --- Elements qui dependent des parametres (rappele apres la fenetre Parametres)
function Update-SettingsView {
    $company = $script:Settings.branding.companyName
    $script:Window.Title = if ($company) { "$($script:T.MW_AppTitle)  -  $company" } else { $script:T.MW_AppTitle }
    $C.CompanyText.Text       = $company
    $C.CompanyText.Visibility = if ($company) { 'Visible' } else { 'Collapsed' }
    $C.OutputDirText.Text     = $script:Config.outputDirectory
    $C.OutputDirText.ToolTip  = $script:Config.outputDirectory
    $C.SimulationBanner.Visibility = if ($script:Settings.simulationMode) { 'Visible' } else { 'Collapsed' }
    $C.ChkDbRetention.IsChecked    = [bool]$script:Settings.dashboard.includeRetention
}

function Update-ConnectionView {
    if ($script:IsConnected) {
        $C.StatusIndicator.Fill = New-SolidBrush '#A6E3A1'
        $C.StatusText.Text = if ($script:ServerName) { $script:T.CN_Connected -f $script:ServerName } else { $script:T.MW_StatusConnected }
    }
    else {
        $C.StatusIndicator.Fill = New-SolidBrush '#F38BA8'
        $C.StatusText.Text = $script:T.MW_StatusDisconnected
    }
    $C.StatusText.ToolTip = $C.StatusText.Text
    foreach ($def in $script:ActionDefs) { $C[$def.Btn].IsEnabled = $script:IsConnected }
    $C.BtnDbRefresh.IsEnabled = $script:IsConnected
}

Update-SettingsView
Update-ConnectionView

# ============================================================
# 5. JOURNAL ET EXECUTION DES ACTIONS
# ============================================================
# Deux modes d'execution (voir src/Core/BackgroundTask.ps1) :
#   - arriere-plan (par defaut) : l'action tourne dans un second runspace, la fenetre
#     reste utilisable ; une minuterie relit les messages et la progression ;
#   - classique (parametre "backgroundTasks" decoche, ou moteur indisponible) :
#     l'action tourne sur le fil de la fenetre, comme avant la v5.1.
# Les actions sont mises en file d'attente : une seule tourne a la fois.

$script:CancelRequested     = $false
$script:IsCancelled         = { $script:CancelRequested }
$script:LastUIPump          = 0
$script:LastActionOutput    = $null
$script:UiThreadTaskRunning = $false   # vrai pendant une action en mode classique

$script:LogBrushes = @{
    ERROR   = New-SolidBrush '#F38BA8'
    WARN    = New-SolidBrush '#F9A825'
    SUCCESS = New-SolidBrush '#A6E3A1'
    ACTION  = New-SolidBrush '#89B4FA'
    INFO    = New-SolidBrush '#CDD6F4'
}

function Write-UILog {
    <#
    .PARAMETER NoFile
        Message deja ecrit dans le fichier journal (par le fil d'arriere-plan).
    .PARAMETER NoErrorDetail
        Ne pas ajouter le detail de la derniere erreur PowerShell de CE fil
        (l'erreur a eu lieu dans l'autre fil et y a deja ete journalisee).
    #>
    param([string]$Message, [string]$Level = 'INFO', [switch]$NoFile, [switch]$NoErrorDetail)

    $run = [System.Windows.Documents.Run]::new("[$(Get-Date -Format 'HH:mm:ss')] $Message")
    $run.Foreground = if ($script:LogBrushes.ContainsKey($Level)) { $script:LogBrushes[$Level] } else { $script:LogBrushes.INFO }
    $para = [System.Windows.Documents.Paragraph]::new($run)
    $para.Margin     = [System.Windows.Thickness]::new(0)
    $para.LineHeight = 20
    $blocks = $C.LogOutput.Document.Blocks
    $blocks.Add($para)
    if ($blocks.Count -gt 2000) { $blocks.Remove($blocks.FirstBlock) }
    $C.LogOutput.ScrollToEnd()

    # Mode classique uniquement : l'action occupe le fil de la fenetre, on laisse
    # WPF redessiner (~20 fois/seconde). Inutile en arriere-plan.
    if ($script:UiThreadTaskRunning) {
        $now = [Environment]::TickCount
        if (($now - $script:LastUIPump) -ge 50) {
            $script:LastUIPump = $now
            [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
                [System.Windows.Threading.DispatcherPriority]::Render, [Action]{})
        }
    }

    if ($NoFile) { return }
    $fileLevel = if ($Level -in 'ACTION', 'INFO') { 'INFO' } else { $Level }
    Write-ActivityLog -Message $Message -Level $fileLevel -LogDirectory $script:Config.logDirectory

    # Les actions signalent leurs erreurs par un simple message ("ERREUR : ...").
    # Pour le diagnostic, on ajoute dans le fichier le detail technique de la
    # derniere erreur PowerShell (type, ligne, pile d'appels), si pas deja ecrit.
    if ($Level -eq 'ERROR' -and -not $NoErrorDetail -and $global:Error.Count -gt 0 -and
        -not [object]::ReferenceEquals($global:Error[0], $script:LastLoggedError)) {
        Write-ToolkitErrorLog $global:Error[0] -Context 'Derniere erreur PowerShell enregistree'
    }
}

# Callback transmis aux actions en mode classique : la couleur depend du prefixe.
# (En arriere-plan, le runspace definit son propre $logCallback.)
$logCallback = {
    param([string]$Message)
    Write-UILog -Message $Message -Level (Get-ToolkitMessageLevel $Message)
}

function Set-UIProgress {
    param([int]$Current, [int]$Total)
    if ($Total -gt 0) {
        $C.ProgressBar.IsIndeterminate = $false
        $C.ProgressBar.Maximum = [double]$Total
        $C.ProgressBar.Value   = [double]$Current
    }
}

$script:ReportProgress = {
    param([int]$Current, [int]$Total)
    Set-UIProgress -Current $Current -Total $Total
    Update-UiNow
}

# --- File d'attente et moteur d'arriere-plan
$script:TaskQueue       = New-ToolkitTaskQueue
$script:TaskEngine      = $null     # moteur (runspace) ; $null tant qu'il n'est pas demarre
$script:BgFallback      = $false    # $true : moteur inutilisable, memorise pour la session
$script:TaskDispatching = $false
$script:InTaskTick      = $false

function Test-BackgroundMode {
    [bool]$script:Settings.backgroundTasks -and -not $script:BgFallback
}

function Copy-SettingsForTask {
    # Copie profonde : le fil d'arriere-plan ne doit pas lire un objet modifie en meme temps
    Merge-Settings -Base (Get-DefaultSettings) -Override $script:Settings
}

function Switch-ToClassicMode {
    param([string]$Reason)
    $script:BgFallback = $true
    if ($script:TaskEngine) { Stop-ToolkitTaskEngine -Engine $script:TaskEngine; $script:TaskEngine = $null }
    Write-UILog ($script:T.TK_FallbackWarn -f $Reason) 'WARN'
    # La sonde a pu echouer parce que la connexion elle-meme est tombee : on verifie
    # depuis la fenetre pour donner la bonne consigne a l'utilisateur.
    try { Get-VmsManagementServer -ErrorAction Stop | Out-Null }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Verification de la connexion apres echec du moteur' -Level 'WARN'
        Write-UILog $script:T.TK_ConnectionLost 'WARN'
    }
}

function Start-BackgroundEngine {
    <#
    .SYNOPSIS
        Demarre le runspace d'arriere-plan s'il n'existe pas (chargement des scripts,
        des modules et sonde de connexion : quelques secondes, sans figer la fenetre).
    #>
    if ($script:TaskEngine -and $script:TaskEngine.Phase -in 'Init', 'Ready', 'Running') { return }
    try {
        $modules = Get-ToolkitModuleImportPath -Name @((Get-RequiredModules).Name)
        $vars = @{
            AppRoot             = $script:AppRoot
            SrcPath             = $script:SrcPath
            Lang                = $script:Lang
            ToolkitLogDirectory = $script:ToolkitLogDirectory
            LogSessionId        = $script:LogSessionId
            LogDebugEnabled     = [bool]$script:LogDebugEnabled
            DependenciesPath    = $script:DependenciesPath
            ServerName          = $script:ServerName
            Settings            = (Copy-SettingsForTask)
            Config              = (ConvertTo-ToolkitTaskConfig -Config $script:Config)
        }
        $params = @{
            SrcPath          = $script:SrcPath
            LangName         = $script:Lang
            CoreFiles        = $script:TaskCoreFiles
            ActionFiles      = $script:ActionFiles
            ModulePaths      = $modules
            DependenciesPath = $script:DependenciesPath
            Probe            = $true
        }
        Write-ActivityLog ("Moteur d'arriere-plan : demarrage (modules : {0})" -f ($modules -join ', ')) -Level 'DEBUG'
        $script:TaskEngine = Start-ToolkitTaskEngine -InitScript (Get-ToolkitTaskInitScript) -InitParameters $params -Variables $vars
    }
    catch {
        Write-ToolkitErrorLog $_ -Context "Demarrage du moteur d'arriere-plan" -Level 'WARN'
        Switch-ToClassicMode -Reason $_.Exception.Message
    }
}

function Update-TaskEngineMode {
    # Applique le parametre backgroundTasks (il peut changer dans la fenetre Parametres)
    if (Test-BackgroundMode) { Start-BackgroundEngine }
    elseif ($script:TaskEngine -and $script:TaskEngine.Phase -ne 'Running') {
        Stop-ToolkitTaskEngine -Engine $script:TaskEngine
        $script:TaskEngine = $null
    }
}

function Update-TaskView {
    <#
    .SYNOPSIS
        Etat des boutons et du texte de statut selon la file d'attente.
        En arriere-plan, les boutons d'action restent actifs (nouvelle action = file
        d'attente). Seuls sont grises : "Changer de serveur" pendant une tache et
        "Actualiser" si une analyse est deja prevue.
    #>
    if ($script:UiThreadTaskRunning) { return }   # mode classique : Set-UIBusy a tout grise
    $pending = Test-ToolkitTaskPending -Queue $script:TaskQueue
    foreach ($def in $script:ActionDefs) { $C[$def.Btn].IsEnabled = $script:IsConnected }
    $C.BtnDbRefresh.IsEnabled    = $script:IsConnected -and -not (Test-ToolkitTaskPending -Queue $script:TaskQueue -Kind 'Dashboard')
    $C.BtnChangeServer.IsEnabled = -not $pending
    $C.BtnDbReport.IsEnabled     = $true
    $C.BtnSettings.IsEnabled     = $true

    $running = Get-RunningToolkitTask -Queue $script:TaskQueue
    if ($running -and -not $script:CancelRequested) {
        $queued = Get-QueuedToolkitTaskCount -Queue $script:TaskQueue
        $C.ActionStatus.Text = if ($queued -gt 0) { $script:T.TK_StatusQueued -f $running.Name, $queued } else { $running.Name }
    }
    elseif ($pending -and -not $running) {
        # Moteur encore en preparation : on montre que la demande est prise en compte
        $C.ActionStatus.Text = (Get-NextToolkitTask -Queue $script:TaskQueue).Name
        $C.ProgressBar.IsIndeterminate = $true
        $C.ProgressBar.Visibility      = 'Visible'
    }
}

function Set-UIBusy {
    param([string]$ActionName)
    if ($script:UiThreadTaskRunning) {
        # Mode classique : comme avant, tout est grise pendant l'action
        foreach ($btn in $script:BusyButtons) { $btn.IsEnabled = $false }
        $script:Window.Cursor = [System.Windows.Input.Cursors]::Wait
    }
    $C.BtnCancel.IsEnabled        = $true
    $C.BtnCancel.Visibility       = 'Visible'
    $C.BtnOpenResult.Visibility   = 'Collapsed'
    $C.ActionStatus.Text          = $ActionName
    $C.ProgressBar.IsIndeterminate = $true
    $C.ProgressBar.Visibility     = 'Visible'
    Update-TaskView
}

function Set-UIReady {
    foreach ($btn in $script:BusyButtons) { $btn.IsEnabled = $true }
    Update-ConnectionView
    Update-TaskView
    $C.BtnCancel.Visibility        = 'Collapsed'
    $C.ActionStatus.Text           = $script:T.MW_StatusReady
    $C.ProgressBar.IsIndeterminate = $false
    $C.ProgressBar.Value           = 0
    $C.ProgressBar.Visibility      = 'Collapsed'
    $script:Window.Cursor          = [System.Windows.Input.Cursors]::Arrow
}

function Submit-ToolkitTask {
    <#
    .SYNOPSIS
        Ajoute une action a la file d'attente et la lance des que possible.
    .PARAMETER Script
        Code de l'action. Il peut tourner dans l'autre fil : il ne doit utiliser que
        $TaskArgs, $script:Config, $script:Settings, $script:T, $logCallback,
        $script:IsCancelled, $script:ReportProgress et les fonctions des scripts
        (jamais $C ni $script:Window).
    .PARAMETER OnCompleted
        Execute sur le fil de la fenetre en cas de succes : param($Result, $Task).
        C'est la qu'on met a jour l'affichage.
    .PARAMETER StayOnTab
        Ne pas basculer sur l'onglet Journal (utilise par le tableau de bord).
    #>
    param(
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] [scriptblock]$Script,
        [hashtable]$Arguments = @{},
        [scriptblock]$OnCompleted,
        [string]$Kind = 'Action',
        [switch]$StayOnTab
    )
    $ahead = @($script:TaskQueue.Items | Where-Object { $_.Status -in 'Queued', 'Running' }).Count
    Add-ToolkitTask -Queue $script:TaskQueue -Name $Name -Script $Script -Arguments $Arguments `
        -OnCompleted $OnCompleted -Kind $Kind -StayOnTab:$StayOnTab | Out-Null
    if (-not $StayOnTab) { $C.MainTabs.SelectedItem = $C.TabJournal }
    if ($ahead -gt 0) {
        Write-UILog ($script:T.TK_Queued -f $Name, $ahead) 'INFO'
        Write-ActivityLog "Tache '$Name' en file d'attente ($ahead avant)" -Level 'DEBUG'
    }
    Update-TaskView
    Invoke-TaskDispatch
}

function Start-TaskRun {
    # Debut commun aux deux modes : etat, interface, en-tete du journal
    param([Parameter(Mandatory)] $Task)
    Set-ToolkitTaskStatus -Task $Task -Status Running
    $script:CancelRequested  = $false
    $script:LastActionOutput = $null
    $script:TaskChrono = [System.Diagnostics.Stopwatch]::StartNew()
    Set-UIBusy -ActionName $Task.Name
    Write-UILog "--- $($Task.Name) ---" 'ACTION'
    $mode = if ($script:UiThreadTaskRunning) { 'classique' } else { 'arriere-plan' }
    Write-ActivityLog ("Action '{0}' : mode={1}, simulation={2}, sortie={3}" -f $Task.Name, $mode, [bool]$script:Settings.simulationMode, $script:Config.outputDirectory) -Level 'DEBUG'
    if ($script:Settings.simulationMode) { Write-UILog $script:T.MW_SimulationBanner 'WARN' }
}

function Complete-TaskRun {
    <#
    .SYNOPSIS
        Fin commune aux deux modes. $Outcome : Status (Done/Cancelled/Failed),
        Result, ErrorMessage, CancelMessage, OutputPath, PresetUsed.
    #>
    param([Parameter(Mandatory)] $Task, [Parameter(Mandatory)] [hashtable]$Outcome)

    switch ($Outcome.Status) {
        'Done'      { Write-UILog $script:T.App_ActionDone 'SUCCESS' }
        'Cancelled' {
            $msg = if ($Outcome.CancelMessage) { $Outcome.CancelMessage } else { $script:T.App_ActionCancelled }
            Write-UILog $msg 'WARN'
        }
        default     { Write-UILog "ERREUR: $($Outcome.ErrorMessage)" 'ERROR' -NoErrorDetail }
    }
    $elapsed = if ($script:TaskChrono) { $script:TaskChrono.Elapsed.TotalSeconds } else { 0 }
    Write-ActivityLog ("Action '{0}' terminee en {1:N1} s ({2})" -f $Task.Name, $elapsed, $Outcome.Status) -Level 'INFO'

    $Task.Error      = $Outcome.ErrorMessage
    $Task.OutputPath = $Outcome.OutputPath
    Set-ToolkitTaskStatus -Task $Task -Status $(if ($Outcome.Status -in 'Done', 'Cancelled') { $Outcome.Status } else { 'Failed' })
    $script:LastActionOutput = $Outcome.OutputPath

    # Prereglage d'export choisi dans l'autre fil : la sauvegarde se fait ici
    if ($Outcome.PresetUsed -and $script:Config.onPresetUsed) {
        try { & $script:Config.onPresetUsed $Outcome.PresetUsed } catch { Write-ToolkitErrorLog $_ -Context 'Memorisation du prereglage' -Level 'WARN' }
    }

    # Mise a jour de l'affichage propre a l'action (tableau de bord...), sur ce fil
    if ($Outcome.Status -eq 'Done' -and $Task.OnCompleted) {
        try { & $Task.OnCompleted $Outcome.Result $Task }
        catch {
            Write-ToolkitErrorLog $_ -Context "Fin de l'action '$($Task.Name)'"
            Write-UILog "ERREUR: $_" 'ERROR' -NoErrorDetail
        }
    }

    if ($script:LastActionOutput -and (Test-Path -LiteralPath $script:LastActionOutput)) {
        $C.BtnOpenResult.Visibility = 'Visible'
        $C.BtnOpenResult.ToolTip    = $script:LastActionOutput
        Write-UILog ($script:T.App_ResultReady -f $script:LastActionOutput) 'SUCCESS'
        if ($script:Settings.openOutputAfter -and $Outcome.Status -eq 'Done') {
            try { Open-ToolkitPath -Path $script:LastActionOutput | Out-Null } catch { Write-UILog ($script:T.App_OpenFailed -f $_) 'WARN' }
        }
    }
    Remove-FinishedToolkitTask -Queue $script:TaskQueue -Keep 20
}

function Invoke-UiThreadTask {
    # Mode classique : execution sur le fil de la fenetre (comportement d'avant la v5.1)
    param([Parameter(Mandatory)] $Task)
    $script:UiThreadTaskRunning = $true
    Start-TaskRun -Task $Task
    Update-UiNow
    $outcome = @{ Status = 'Done' }
    $TaskArgs = $Task.Arguments      # lu par le script de l'action (portee dynamique)
    try {
        $outcome.Result = & $Task.Script
        if ($script:CancelRequested) { $outcome.Status = 'Cancelled' }
    }
    catch [System.OperationCanceledException] {
        $outcome.Status = 'Cancelled'
        $outcome.CancelMessage = $_.Exception.Message
    }
    catch {
        Write-ToolkitErrorLog $_ -Context "Action '$($Task.Name)'"
        $outcome.Status = 'Failed'
        $outcome.ErrorMessage = "$_"
    }
    finally { $script:UiThreadTaskRunning = $false }
    [void]$TaskArgs
    $outcome.OutputPath = $script:LastActionOutput
    Complete-TaskRun -Task $Task -Outcome $outcome
}

function Invoke-TaskDispatch {
    <#
    .SYNOPSIS
        Lance la prochaine tache de la file si aucune ne tourne.
    #>
    if ($script:TaskDispatching) { return }   # evite la reentrance (pompage en mode classique)
    $script:TaskDispatching = $true
    try {
        Update-TaskEngineMode
        while ($true) {
            $next = Get-NextToolkitTask -Queue $script:TaskQueue
            if (-not $next) { break }

            if (Test-BackgroundMode) {
                if (-not $script:TaskEngine -or $script:TaskEngine.Phase -ne 'Ready') { break }  # init en cours : la minuterie relancera
                Start-TaskRun -Task $next
                try {
                    Start-ToolkitEngineTask -Engine $script:TaskEngine -Task $next -Config $script:Config `
                        -Settings (Copy-SettingsForTask) -DebugEnabled ([bool]$script:LogDebugEnabled)
                }
                catch {
                    Write-ToolkitErrorLog $_ -Context "Lancement de '$($next.Name)' en arriere-plan"
                    Complete-TaskRun -Task $next -Outcome @{ Status = 'Failed'; ErrorMessage = $_.Exception.Message }
                    continue
                }
                break   # la fin sera detectee par la minuterie (Update-TaskEngineTick)
            }
            Invoke-UiThreadTask -Task $next   # synchrone ; puis tache suivante
        }
    }
    finally { $script:TaskDispatching = $false }

    if (Test-ToolkitTaskPending -Queue $script:TaskQueue) { Update-TaskView } else { Set-UIReady }
}

function Update-TaskEngineTick {
    <#
    .SYNOPSIS
        Appele toutes les 100 ms par la minuterie : affiche les messages du fil
        d'arriere-plan, met a jour la progression et traite la fin d'une tache.
    #>
    if ($script:InTaskTick -or -not $script:TaskEngine) { return }
    $script:InTaskTick = $true
    try {
        $engine = $script:TaskEngine
        $sync   = $engine.Sync
        foreach ($m in (Get-ToolkitTaskMessage -Sync $sync)) { Write-UILog -Message $m.Text -Level $m.Level -NoFile }

        $running = $engine.Task
        if ($running -and $engine.Phase -eq 'Running') {
            $running.Progress = $sync.ProgressCurrent
            $running.Total    = $sync.ProgressTotal
            Set-UIProgress -Current $sync.ProgressCurrent -Total $sync.ProgressTotal
        }

        $report = Receive-ToolkitTaskEngine -Engine $engine
        if (-not $report) { return }
        # Derniers messages ecrits juste avant la fin
        foreach ($m in (Get-ToolkitTaskMessage -Sync $sync -Max 100000)) { Write-UILog -Message $m.Text -Level $m.Level -NoFile }
        if ($script:LogDebugEnabled) {
            foreach ($v in $report.Verbose)  { Write-ActivityLog "[arriere-plan] $v" -Level 'DEBUG' }
            foreach ($w in $report.Warnings) { Write-ActivityLog "[arriere-plan] AVERTISSEMENT : $w" -Level 'DEBUG' }
        }

        if ($report.Phase -eq 'Init') {
            if ($report.Status -eq 'Ready') { Write-ActivityLog "Moteur d'arriere-plan pret (connexion Milestone visible)" -Level 'INFO' }
            else {
                Write-ActivityLog ("Moteur d'arriere-plan indisponible :`n" + $report.Error) -Level 'WARN'
                Switch-ToClassicMode -Reason $report.ErrorMessage
            }
        }
        else { Complete-TaskRun -Task $report.Task -Outcome $report }

        Invoke-TaskDispatch
    }
    catch { Write-ToolkitErrorLog $_ -Context 'Minuterie des taches' }
    finally { $script:InTaskTick = $false }
}

$script:TaskTimer = [System.Windows.Threading.DispatcherTimer]::new()
$script:TaskTimer.Interval = [TimeSpan]::FromMilliseconds(100)
$script:TaskTimer.Add_Tick({ Update-TaskEngineTick })

# Retourne @{ Ok = $true; Time = [datetime] ou $null (live) }
function Get-SnapshotDateTime {
    if ($C.SnapshotMode.SelectedIndex -eq 0) { return @{ Ok = $true; Time = $null } }

    $date = $C.SnapshotDate.SelectedDate
    if (-not $date) {
        Show-ToolkitMessage -Text $script:T.App_DateMissing -Title $script:T.App_DateTitle -Icon Warning | Out-Null
        return @{ Ok = $false; Time = $null }
    }
    $h = 0; $m = 0
    if (-not [int]::TryParse($C.SnapshotHour.Text, [ref]$h) -or $h -lt 0 -or $h -gt 23) {
        Show-ToolkitMessage -Text $script:T.App_HourInvalid -Title $script:T.App_HourTitle -Icon Warning | Out-Null
        return @{ Ok = $false; Time = $null }
    }
    if (-not [int]::TryParse($C.SnapshotMinute.Text, [ref]$m) -or $m -lt 0 -or $m -gt 59) {
        Show-ToolkitMessage -Text $script:T.App_MinInvalid -Title $script:T.App_MinTitle -Icon Warning | Out-Null
        return @{ Ok = $false; Time = $null }
    }
    return @{ Ok = $true; Time = $date.Date.AddHours($h).AddMinutes($m) }
}

# ============================================================
# 6. TABLEAU DE BORD SANTE
# ============================================================

$script:DashboardSummary = $null
$script:SeverityBrushes = @{
    Critical = New-SolidBrush '#F38BA8'
    Warning  = New-SolidBrush '#FAB387'
    Info     = New-SolidBrush '#89B4FA'
}

function Show-DashboardSummary {
    param([Parameter(Mandatory)] $Summary, [datetime]$At = (Get-Date))

    $cams = $Summary.Cameras
    $C.Card1Title.Text = $script:T.HS_CardCameras
    $C.Card1Value.Text = "$($cams.Online) / $($cams.Enabled)"
    $C.Card1Sub.Text   = $script:T.HS_CardCamerasSub -f $cams.Disabled

    $C.Card2Title.Text = $script:T.HS_CardOffline
    $C.Card2Value.Text = "$($cams.Offline)"
    $C.Card2Value.Foreground = if ($cams.Offline -gt 0) { $script:SeverityBrushes.Critical } else { New-SolidBrush '#A6E3A1' }
    $C.Card2Sub.Text   = $script:T.HS_CardOfflineSub -f $cams.Unknown

    $C.Card3Title.Text = $script:T.HS_CardServers
    $C.Card3Value.Text = "$($Summary.RecordingServers)"
    $C.Card3Sub.Text   = ''

    $licAlerts = $Summary.Licenses.Expired + $Summary.Licenses.ExpiringSoon
    $C.Card4Title.Text = $script:T.HS_CardLicenses
    $C.Card4Value.Text = "$licAlerts"
    $C.Card4Value.Foreground = if ($Summary.Licenses.Expired -gt 0) { $script:SeverityBrushes.Critical }
                               elseif ($licAlerts -gt 0) { $script:SeverityBrushes.Warning }
                               else { New-SolidBrush '#A6E3A1' }
    $C.Card4Sub.Text   = $script:T.HS_CardLicensesSub

    $C.Card5Title.Text = $script:T.HS_CardRetention
    if ($Summary.Retention -and $null -ne $Summary.Retention.MinDays) {
        $C.Card5Value.Text = "$($Summary.Retention.MinDays) j"
        $C.Card5Sub.Text   = $script:T.HS_CardRetentionSub -f $Summary.Retention.AvgDays
    }
    else { $C.Card5Value.Text = '-'; $C.Card5Sub.Text = '' }

    # Pastille de statut global
    $pill = @{ OK = '#A6E3A1'; Warning = '#FAB387'; Critical = '#F38BA8' }[$Summary.Status]
    $C.DbStatusPill.Background = New-SolidBrush $pill
    $C.DbStatusText.Text       = $script:T["HS_Status$($Summary.Status)"]
    $C.DbStatusPill.Visibility = 'Visible'
    $C.DbLastRefresh.Text      = $script:T.DB_LastRefresh -f $At.ToString('dd/MM/yyyy HH:mm')

    # Liste des points d'attention (objets simples lies au modele XAML)
    $rows = @($Summary.Issues | ForEach-Object {
        [pscustomobject]@{
            Brush        = $script:SeverityBrushes[$_.Severity]
            SeverityText = $script:T["HS_Sev$($_.Severity)"]
            CategoryText = $script:T["HS_Cat$($_.Category)"]
            Subject      = $_.Subject
            Detail       = Format-HealthIssue -Issue $_ -Strings $script:T
        }
    })
    $C.DbIssues.ItemsSource = $rows
    $C.DbPlaceholder.Text       = $script:T.HS_NoIssues
    $C.DbPlaceholder.Visibility = if ($rows.Count -eq 0) { 'Visible' } else { 'Collapsed' }
}

function Invoke-DashboardRefresh {
    # Une seule analyse a la fois (le bouton est aussi grise pendant ce temps)
    if (Test-ToolkitTaskPending -Queue $script:TaskQueue -Kind 'Dashboard') { return }
    Submit-ToolkitTask -Name $script:T.Act_Dashboard -Kind 'Dashboard' -StayOnTab `
        -Arguments @{ IncludeRetention = [bool]$C.ChkDbRetention.IsChecked } -Script {
            Get-DashboardData -Log $logCallback -IncludeRetention:([bool]$TaskArgs.IncludeRetention) `
                -Cancel $script:IsCancelled -ReportProgress $script:ReportProgress
        } -OnCompleted {
            # Fil de la fenetre : analyse (rapide, sans serveur) et affichage
            param($Result)
            $data = @($Result | Where-Object { $_ -and $_.PSObject.Properties['CollectedAt'] }) | Select-Object -Last 1
            if (-not $data) { return }
            if ($data.ServerName) { $script:ServerName = $data.ServerName }
            $script:DashboardSummary = Get-HealthSummary -Data $data -Thresholds $script:Settings.dashboard
            $script:DashboardData    = $data
            Show-DashboardSummary -Summary $script:DashboardSummary -At $data.CollectedAt
            Write-UILog ($script:T.DB_LogDone -f @($script:DashboardSummary.Issues).Count)
        }
}

# ============================================================
# 7. EVENEMENTS
# ============================================================

$C.SnapshotMode.Add_SelectionChanged({
    $C.DateTimePanel.Visibility = if ($C.SnapshotMode.SelectedIndex -eq 1) { 'Visible' } else { 'Collapsed' }
})

# --- Actions (les fonctions sont definies dans src/Actions)
$C.BtnSnapshotSelected.Add_Click({
    $snap = Get-SnapshotDateTime; if (-not $snap.Ok) { return }
    Submit-ToolkitTask -Name $script:T.Act_SnapshotSel -Arguments @{ SnapshotTime = $snap.Time } -Script {
        Get-SnapshotSelected -Config $script:Config -Log $logCallback -Cancel $script:IsCancelled `
            -SnapshotTime $TaskArgs.SnapshotTime
    }
})

$C.BtnSnapshotAll.Add_Click({
    $snap = Get-SnapshotDateTime; if (-not $snap.Ok) { return }
    Submit-ToolkitTask -Name $script:T.Act_SnapshotAll -Arguments @{ SnapshotTime = $snap.Time } -Script {
        Get-SnapshotAll -Config $script:Config -Log $logCallback -Cancel $script:IsCancelled `
            -ReportProgress $script:ReportProgress -SnapshotTime $TaskArgs.SnapshotTime
    }
})

$C.BtnPtzSnapshot.Add_Click({
    $snap = Get-SnapshotDateTime; if (-not $snap.Ok) { return }
    Submit-ToolkitTask -Name $script:T.Act_SnapshotPtz -Arguments @{ SnapshotTime = $snap.Time } -Script {
        Get-PtzPresetSnapshot -Config $script:Config -Log $logCallback -Cancel $script:IsCancelled `
            -ReportProgress $script:ReportProgress -SnapshotTime $TaskArgs.SnapshotTime
    }
})

# Actions standard : meme signature (Config, Log, Cancel, ReportProgress).
# Le nom de la fonction passe par $TaskArgs : le bloc de code est transmis sous forme
# de texte a l'autre fil, les variables locales de cette fonction n'y existent pas.
function Invoke-StandardAction {
    param([string]$NameKey, [string]$Function)
    Submit-ToolkitTask -Name $script:T[$NameKey] -Arguments @{ Function = $Function } -Script {
        & $TaskArgs.Function -Config $script:Config -Log $logCallback -Cancel $script:IsCancelled `
            -ReportProgress $script:ReportProgress
    }
}
$C.BtnExportHardware.Add_Click({ Invoke-StandardAction 'Act_ExportHW'   'Export-HardwareReport' })
$C.BtnGroupByModel.Add_Click({   Invoke-StandardAction 'Act_GroupModel' 'Set-CameraGroupByModel' })
$C.BtnAlarms.Add_Click({         Invoke-StandardAction 'Act_Alarms'     'New-BulkAlarm' })
$C.BtnCameraStatus.Add_Click({   Invoke-StandardAction 'Act_CamStatus'  'Get-CameraStatus' })
$C.BtnPlaybackReport.Add_Click({ Invoke-StandardAction 'Act_Playback'   'Get-PlaybackReport' })
$C.BtnRecordingStats.Add_Click({ Invoke-StandardAction 'Act_RecStats'   'Get-RecordingStats' })

$C.BtnLicenseInfo.Add_Click({
    Submit-ToolkitTask -Name $script:T.Act_License -Script { Get-VmsLicenseSummary -Log $logCallback }
})

# --- Tableau de bord
$C.BtnDbRefresh.Add_Click({ Invoke-DashboardRefresh })

$C.BtnDbReport.Add_Click({
    if (-not $script:DashboardSummary) {
        Show-ToolkitMessage -Text $script:T.DB_NoData -Icon Information | Out-Null
        return
    }
    try {
        $html = ConvertTo-HealthReportHtml -Summary $script:DashboardSummary -Strings $script:T `
            -ServerName $script:ServerName -CompanyName $script:Settings.branding.companyName `
            -AppVersion $script:AppVersion -GeneratedAt $script:DashboardData.CollectedAt
        $path = New-OutputFilePath -Directory $script:Config.outputDirectory -FileName $script:T.DB_ReportFileName `
            -Timestamp:$script:Config.timestampFiles
        [System.IO.File]::WriteAllText($path, $html, [System.Text.UTF8Encoding]::new($true))
        Write-UILog ($script:T.DB_ReportSaved -f $path) 'SUCCESS'
        Open-ToolkitPath -Path $path | Out-Null
    }
    catch { Write-UILog "ERREUR: $_" 'ERROR' }
})

# --- Barre de statut et journal
$C.BtnClearLog.Add_Click({ $C.LogOutput.Document.Blocks.Clear() })

# --- Diagnostic : dossier des journaux et pack a envoyer pour analyse
$C.BtnLogFolder.Add_Click({
    $dir = $script:ToolkitLogDirectory
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
    try { Open-ToolkitPath -Path $dir | Out-Null } catch { Write-UILog ($script:T.App_OpenFailed -f $_) 'WARN' }
})

$C.BtnDiagnostic.Add_Click({
    # Description facultative du probleme, jointe au pack
    $notes = Read-ToolkitInput -Prompt $script:T.DG_NotesPrompt -Title $script:T.DG_Title
    # Etat de la fenetre lu ICI (fil de la fenetre), puis transmis a la tache
    $extra = [ordered]@{ 'Serveur connecte' = [bool]$script:IsConnected }
    if ($script:DashboardSummary) {
        $cams = $script:DashboardSummary.Cameras
        $extra['Cameras (actives / hors ligne)'] = "$($cams.Enabled) / $($cams.Offline)"
        $extra['Serveurs d''enregistrement'] = $script:DashboardSummary.RecordingServers
    }
    $extra['Mode des taches'] = if (Test-BackgroundMode) { 'arriere-plan' } else { 'classique' }
    $servers = @(@($script:ServerName) + @($script:DashboardData.ServerName) | Where-Object { $_ })
    Submit-ToolkitTask -Name $script:T.DG_Title -Arguments @{ Notes = $notes; Extra = $extra; ServerNames = $servers } -Script {
        $envInfo = Get-ToolkitEnvironmentInfo -Lang $script:Lang
        foreach ($k in $TaskArgs.Extra.Keys) { $envInfo[$k] = $TaskArgs.Extra[$k] }
        $pkg = New-DiagnosticPackage -LogDirectory $script:ToolkitLogDirectory `
            -OutputDirectory $script:Config.outputDirectory -Settings $script:Settings `
            -EnvironmentInfo $envInfo -ServerNames $TaskArgs.ServerNames -Notes $TaskArgs.Notes
        & $logCallback ($script:T.DG_Done -f $pkg.LogFiles)
        & $logCallback $script:T.DG_Anonymized
        Register-ActionOutput -Path $pkg.Path
    }
})

# --- Filet de securite : une erreur non prevue dans un bouton ne ferme pas l'application
$script:Window.Dispatcher.Add_UnhandledException({
    param($eventSource, $e)
    [void]$eventSource
    Write-ToolkitErrorLog $e.Exception -Context 'Erreur non geree (interface)'
    try { Write-UILog ("ERREUR: $($e.Exception.Message)") 'ERROR' } catch { Write-Verbose $_ }
    $e.Handled = $true
})

$C.BtnCancel.Add_Click({
    # Annule la tache EN COURS (les taches en attente restent dans la file)
    $script:CancelRequested = $true
    if ($script:TaskEngine -and $script:TaskEngine.Phase -eq 'Running') { $script:TaskEngine.Sync.CancelRequested = $true }
    $C.BtnCancel.IsEnabled  = $false
    $C.ActionStatus.Text    = $script:T.MW_StatusCancelling
})

$C.BtnOpenResult.Add_Click({
    if ($script:LastActionOutput) {
        try { Open-ToolkitPath -Path $script:LastActionOutput | Out-Null }
        catch { Write-UILog ($script:T.App_OpenFailed -f $_) 'WARN' }
    }
})

# --- Dossier de sortie (persiste dans les parametres)
$C.BtnOpenOutput.Add_Click({
    $dir = $script:Config.outputDirectory
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
    Open-ToolkitPath -Path $dir | Out-Null
})

$C.BtnOutputDir.Add_Click({
    $dialog = [System.Windows.Forms.FolderBrowserDialog]::new()
    $dialog.Description         = $script:T.App_ChooseDir
    $dialog.SelectedPath        = $script:Config.outputDirectory
    $dialog.ShowNewFolderButton = $true
    if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $script:Settings.outputDirectory = $dialog.SelectedPath
        $script:Settings = Save-ToolkitSettings -AppRoot $script:AppRoot -Settings $script:Settings
        Update-RuntimeConfig
        Update-SettingsView
        Write-UILog ($script:T.App_OutputChanged -f $script:Config.outputDirectory) 'INFO'
    }
})

# --- Parametres
$C.BtnSettings.Add_Click({
    $result = Show-SettingsWindow -AppRoot $script:AppRoot -Settings $script:Settings -Owner $script:Window
    if ($result) {
        $script:Settings = $result
        Update-RuntimeConfig
        Update-SettingsView
        Set-DebugLogging -Enabled ([bool]$script:Settings.debugLogging)
        Update-TaskEngineMode
        Update-TaskView
        Write-ActivityLog ("Parametres enregistres : " + (ConvertTo-Json -InputObject $script:Settings -Depth 5 -Compress)) -Level 'DEBUG'
        Write-UILog $script:T.ST_Saved 'SUCCESS'
    }
})

# Case "inclure la retention" du tableau de bord : memorisee
$C.ChkDbRetention.Add_Click({
    $script:Settings.dashboard.includeRetention = [bool]$C.ChkDbRetention.IsChecked
    try { $script:Settings = Save-ToolkitSettings -AppRoot $script:AppRoot -Settings $script:Settings } catch { Write-Verbose $_ }
})

# --- Changement de serveur (sans redemarrer l'application)
$C.BtnChangeServer.Add_Click({
    $C.ActionStatus.Text = $script:T.CN_Changing
    Update-UiNow
    try { Disconnect-ManagementServer -ErrorAction SilentlyContinue } catch { Write-Verbose $_ }
    $script:IsConnected = $false
    Write-UILog $script:T.CN_Disconnected 'WARN'

    if (Connect-Toolkit) {
        Write-UILog ($script:T.CN_Connected -f $script:ServerName) 'SUCCESS'
        # Les resultats du tableau de bord concernaient l'ancien serveur
        $script:DashboardSummary = $null
        $C.DbIssues.ItemsSource  = $null
        $C.DbPlaceholder.Text       = $script:T.DB_NotLoaded
        $C.DbPlaceholder.Visibility = 'Visible'
        $C.DbStatusPill.Visibility  = 'Collapsed'
        $C.DbLastRefresh.Text       = ''
        Update-ConnectionView
        if ($script:Settings.dashboard.refreshOnStart) { Invoke-DashboardRefresh }
    }
    else { Update-ConnectionView }
    $C.ActionStatus.Text = $script:T.MW_StatusReady
})

$script:Window.Add_Closing({
    param($eventSource, $e)
    [void]$eventSource
    $running = Get-RunningToolkitTask -Queue $script:TaskQueue
    if ($running -and -not $script:UiThreadTaskRunning) {
        $answer = Show-ToolkitMessage -Text ($script:T.TK_CloseBusy -f $running.Name) -Buttons YesNo -Icon Warning
        if ("$answer" -ne 'Yes') { $e.Cancel = $true; return }
    }
    $script:TaskTimer.Stop()
    if ($script:TaskEngine) { Stop-ToolkitTaskEngine -Engine $script:TaskEngine; $script:TaskEngine = $null }
    Write-ActivityLog -Message $script:T.App_Closing -Level 'INFO' -LogDirectory $script:Config.logDirectory
    try { Disconnect-ManagementServer } catch { Write-Verbose $_ }
    Set-DebugLogging -Enabled $false
    Show-Console
})

function Invoke-PendingUpdatePrompt {
    # Propose la mise a jour trouvee par le Launcher ; "Non" la repousse au prochain lancement
    $upd = $script:PendingUpdate
    $script:PendingUpdate = $null
    if (-not $upd) { return }
    $answer = Show-ToolkitMessage -Text ($script:T.SC_AppUpdateConfirm -f $upd.Version) `
        -Title $script:T.SC_AppUpdateTitle -Buttons YesNo -Icon Question
    if ("$answer" -ne 'Yes') { return }
    try {
        Start-ToolkitUpdate -AppRoot $script:AppRoot -Update $upd
        # Updater.ps1 remplace les fichiers apres la fermeture de l'application
        $script:Window.Close()
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Mise a jour de l application'
        Show-ToolkitMessage -Text ($script:T.SC_AppUpdateErr -f $_.Exception.Message) `
            -Title $script:T.SC_AppUpdateTitle -Icon Error | Out-Null
    }
}

# ============================================================
# AFFICHAGE
# ============================================================

Write-UILog $script:T.App_Started 'SUCCESS'
Write-UILog ($script:T.App_OutputDir -f $script:Config.outputDirectory)

$script:Window.Add_Loaded({
    $script:Window.Activate()
    $script:TaskTimer.Start()
    if (Test-BackgroundMode) {
        # Prechauffage differe : la fenetre s'affiche d'abord, puis le runspace charge
        # les modules pendant que l'utilisateur lit l'ecran.
        $script:Window.Dispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::ApplicationIdle,
            [Action]{ Start-BackgroundEngine }) | Out-Null
    }
    # Mise a jour detectee au demarrage : proposee maintenant que l'utilisateur est connecte
    if ($script:PendingUpdate) {
        $script:Window.Dispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::ContextIdle,
            [Action]{ Invoke-PendingUpdatePrompt }) | Out-Null
    }
    if ($script:Settings.dashboard.refreshOnStart) {
        # Differe : la fenetre s'affiche d'abord, l'analyse demarre ensuite
        $script:Window.Dispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::ContextIdle,
            [Action]{ Invoke-DashboardRefresh }) | Out-Null
    }
})
[void]$script:Window.ShowDialog()

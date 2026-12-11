<#
.SYNOPSIS
    Moteur d'execution des actions en arriere-plan (la fenetre ne se fige plus).
.DESCRIPTION
    Pourquoi : WPF n'a qu'un seul fil (thread) pour dessiner la fenetre. Tant qu'une
    action tourne sur ce fil, la fenetre ne peut ni se redessiner ni reagir aux clics.
    Les actions tournent donc dans un second "runspace" PowerShell (un autre fil).

    Regles de securite entre les deux fils :
      - le fil d'arriere-plan ne touche JAMAIS aux controles de la fenetre principale ;
      - il ne fait qu'ecrire dans un objet partage synchronise ($Sync) : messages du
        journal (file d'attente), progression, resultat, erreur ;
      - la fenetre relit cet objet toutes les ~100 ms (DispatcherTimer, dans App.ps1).

    Le runspace est en STA + ReuseThread : toutes les actions tournent sur le MEME fil,
    compatible avec les boites de dialogue (selecteur de cameras, choix des colonnes,
    confirmations). Elles s'ouvrent comme des fenetres independantes.

    Ce fichier contient :
      1. la file d'attente des taches (pure, testee) ;
      2. l'objet partage et ses fonctions (pures, testees) ;
      3. le moteur (runspace) : aucune dependance a WPF, teste avec un script factice.
    Le "collage" avec la fenetre (minuterie, barre de progression) est dans App.ps1.
#>

# ============================================================
# 1. FILE D'ATTENTE DES TACHES
# ============================================================

$script:ToolkitTaskStatuses = @('Queued', 'Running', 'Done', 'Failed', 'Cancelled')

function New-ToolkitTaskQueue {
    <#
    .SYNOPSIS
        Cree une file d'attente FIFO : une seule tache tourne a la fois.
    #>
    @{
        Items  = [System.Collections.Generic.List[object]]::new()
        NextId = 1
    }
}

function Add-ToolkitTask {
    <#
    .SYNOPSIS
        Ajoute une tache en fin de file et la retourne.
    .PARAMETER Script
        Code de l'action. Il est transmis au fil d'arriere-plan sous forme de TEXTE :
        il ne doit utiliser que $TaskArgs, $script:Config, $script:T, $logCallback,
        $script:IsCancelled, $script:ReportProgress et les fonctions des scripts.
    .PARAMETER Arguments
        Donnees simples (texte, dates, nombres) lues par le script via $TaskArgs.
    .PARAMETER OnCompleted
        Execute sur le fil de la fenetre quand la tache reussit : param($Result, $Task).
    .PARAMETER Kind
        Categorie libre (ex. 'Dashboard') pour griser le bon bouton.
    #>
    param(
        [Parameter(Mandatory)] [hashtable]$Queue,
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] [scriptblock]$Script,
        [hashtable]$Arguments = @{},
        [scriptblock]$OnCompleted,
        [string]$Kind = 'Action',
        [switch]$StayOnTab
    )
    $task = [pscustomobject]@{
        Id          = $Queue.NextId
        Name        = $Name
        Kind        = $Kind
        Script      = $Script
        Arguments   = $Arguments
        OnCompleted = $OnCompleted
        StayOnTab   = [bool]$StayOnTab
        Status      = 'Queued'
        Progress    = 0
        Total       = 0
        OutputPath  = $null
        Error       = $null
        QueuedAt    = Get-Date
        StartedAt   = $null
        EndedAt     = $null
    }
    $Queue.NextId++
    $Queue.Items.Add($task)
    return $task
}

function Get-RunningToolkitTask {
    param([Parameter(Mandatory)] [hashtable]$Queue)
    foreach ($t in $Queue.Items) { if ($t.Status -eq 'Running') { return $t } }
    return $null
}

function Get-NextToolkitTask {
    <#
    .SYNOPSIS
        Retourne la plus ancienne tache en attente, ou $null si une tache tourne deja
        (une seule a la fois) ou si la file est vide.
    #>
    param([Parameter(Mandatory)] [hashtable]$Queue)
    if (Get-RunningToolkitTask -Queue $Queue) { return $null }
    foreach ($t in $Queue.Items) { if ($t.Status -eq 'Queued') { return $t } }
    return $null
}

function Get-QueuedToolkitTaskCount {
    param([Parameter(Mandatory)] [hashtable]$Queue)
    @($Queue.Items | Where-Object { $_.Status -eq 'Queued' }).Count
}

function Set-ToolkitTaskStatus {
    <#
    .SYNOPSIS
        Change l'etat d'une tache. Seules les transitions logiques sont acceptees :
        Queued -> Running/Cancelled ; Running -> Done/Failed/Cancelled.
    #>
    param(
        [Parameter(Mandatory)] $Task,
        [Parameter(Mandatory)] [ValidateSet('Queued', 'Running', 'Done', 'Failed', 'Cancelled')] [string]$Status
    )
    $allowed = @{
        Queued  = @('Running', 'Cancelled')
        Running = @('Done', 'Failed', 'Cancelled')
    }
    $from = "$($Task.Status)"
    if (-not $allowed.ContainsKey($from) -or $Status -notin $allowed[$from]) {
        throw "Transition de tache invalide : $from -> $Status"
    }
    $Task.Status = $Status
    if ($Status -eq 'Running') { $Task.StartedAt = Get-Date }
    else { $Task.EndedAt = Get-Date }
}

function Test-ToolkitTaskPending {
    <#
    .SYNOPSIS
        $true si une tache (eventuellement d'une categorie donnee) attend ou tourne.
    #>
    param([Parameter(Mandatory)] [hashtable]$Queue, [string]$Kind)
    foreach ($t in $Queue.Items) {
        if ($t.Status -in 'Queued', 'Running' -and (-not $Kind -or $t.Kind -eq $Kind)) { return $true }
    }
    return $false
}

function Remove-FinishedToolkitTask {
    <#
    .SYNOPSIS
        Ne garde que les $Keep dernieres taches terminees (historique borne).
    #>
    param([Parameter(Mandatory)] [hashtable]$Queue, [int]$Keep = 20)
    $finished = @($Queue.Items | Where-Object { $_.Status -in 'Done', 'Failed', 'Cancelled' })
    $excess = $finished.Count - $Keep
    for ($i = 0; $i -lt $excess; $i++) { [void]$Queue.Items.Remove($finished[$i]) }
}

function Get-ToolkitTaskState {
    <#
    .SYNOPSIS
        Vue simple des taches (pour un futur panneau "Taches en cours").
        Status : Queued / Running / Done / Failed / Cancelled.
    #>
    param([Parameter(Mandatory)] [hashtable]$Queue)
    @($Queue.Items | ForEach-Object {
        [pscustomobject]@{
            Id         = $_.Id
            Name       = $_.Name
            Kind       = $_.Kind
            Status     = $_.Status
            Progress   = $_.Progress
            Total      = $_.Total
            OutputPath = $_.OutputPath
            Error      = $_.Error
            QueuedAt   = $_.QueuedAt
            StartedAt  = $_.StartedAt
            EndedAt    = $_.EndedAt
        }
    })
}

# ============================================================
# 2. OBJET PARTAGE ENTRE LES DEUX FILS
# ============================================================

function New-ToolkitTaskSync {
    <#
    .SYNOPSIS
        Cree l'objet partage (hashtable synchronisee : lecture/ecriture sures depuis
        deux fils). La file des messages est une ConcurrentQueue (sans verrou).
    #>
    $sync = [hashtable]::Synchronized(@{})
    $sync.Messages = [System.Collections.Concurrent.ConcurrentQueue[object]]::new()
    Reset-ToolkitTaskSync -Sync $sync
    return $sync
}

function Reset-ToolkitTaskSync {
    <#
    .SYNOPSIS
        Remet l'objet partage a zero avant une nouvelle tache (les messages non lus
        sont conserves : ils seront encore affiches).
    #>
    param([Parameter(Mandatory)] [hashtable]$Sync)
    $Sync.CancelRequested  = $false
    $Sync.ProgressCurrent  = 0
    $Sync.ProgressTotal    = 0
    $Sync.LastActionOutput = $null
    $Sync.PresetUsed       = $null
    $Sync.Result           = $null
    $Sync.Error            = $null
    $Sync.ErrorMessage     = $null
    $Sync.CancelMessage    = $null
    $Sync.Status           = 'Idle'
}

function Add-ToolkitTaskMessage {
    param(
        [Parameter(Mandatory)] [hashtable]$Sync,
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Message,
        [string]$Level = 'INFO'
    )
    $Sync.Messages.Enqueue([pscustomobject]@{ Text = $Message; Level = $Level; Time = Get-Date })
}

function Get-ToolkitTaskMessage {
    <#
    .SYNOPSIS
        Retire et retourne les messages en attente (au plus $Max, pour ne pas bloquer
        la fenetre si une action en produit des milliers d'un coup).
    #>
    param([Parameter(Mandatory)] [hashtable]$Sync, [int]$Max = 500)
    $list = [System.Collections.Generic.List[object]]::new()
    $item = $null
    while ($list.Count -lt $Max -and $Sync.Messages.TryDequeue([ref]$item)) { $list.Add($item) }
    return , $list.ToArray()
}

function Get-ToolkitMessageLevel {
    <#
    .SYNOPSIS
        Deduit le niveau d'un message d'action d'apres son prefixe
        ("ERREUR", "AVERTISSEMENT", "[SIMULATION]"...). Utilise pour la couleur.
    #>
    param([AllowEmptyString()] [AllowNull()] [string]$Message)
    $trimmed = "$Message".TrimStart()
    if ($trimmed -match '^(ERREUR|ERROR)')           { return 'ERROR' }
    if ($trimmed -match '^(AVERTISSEMENT|WARN)')     { return 'WARN' }
    if ($trimmed -match '^\[SIMULATION\]')           { return 'WARN' }
    return 'INFO'
}

function ConvertTo-ToolkitTaskConfig {
    <#
    .SYNOPSIS
        Copie la configuration pour l'autre fil, SANS les blocs de code : un bloc de
        code appartient au runspace qui l'a cree et ne doit pas etre execute ailleurs.
    #>
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Config)
    $copy = @{}
    foreach ($k in $Config.Keys) {
        if ($Config[$k] -isnot [scriptblock]) { $copy[$k] = $Config[$k] }
    }
    return $copy
}

# ============================================================
# 3. MOTEUR (RUNSPACE D'ARRIERE-PLAN)
# ============================================================

# Execute dans le runspace pour CHAQUE tache. Definit l'environnement attendu par
# les actions ($logCallback, $script:IsCancelled...) en ne touchant que $TaskSync.
$script:ToolkitTaskRunner = @'
param([string]$TaskScript, $TaskArgs, $TaskConfig, $TaskSettings, [bool]$DebugEnabled)

$script:LogDebugEnabled = $DebugEnabled
if ($null -ne $TaskSettings) { $script:Settings = $TaskSettings }
$script:Config = $TaskConfig
# L'export Hardware memorise son prereglage : la sauvegarde se fera cote fenetre
$script:Config.onPresetUsed = { param([string]$PresetId) $script:TaskSync.PresetUsed = $PresetId }
$script:IsCancelled    = { [bool]$script:TaskSync.CancelRequested }
$script:ReportProgress = {
    param([int]$Current, [int]$Total)
    $script:TaskSync.ProgressCurrent = $Current
    $script:TaskSync.ProgressTotal   = $Total
}
$logCallback = {
    param([string]$Message)
    $level = Get-ToolkitMessageLevel $Message
    # Le fichier est ecrit ici (ordre exact des lignes) ; la fenetre se contente d'afficher
    if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) {
        Write-ActivityLog -Message $Message -Level $level
        if ($level -eq 'ERROR' -and $global:Error.Count -gt 0 -and
            -not [object]::ReferenceEquals($global:Error[0], $script:LastLoggedError)) {
            Write-ToolkitErrorLog $global:Error[0] -Context 'Derniere erreur PowerShell enregistree'
        }
    }
    Add-ToolkitTaskMessage -Sync $script:TaskSync -Message $Message -Level $level
}

$script:TaskSync.Status = 'Running'
try {
    $out = & ([scriptblock]::Create($TaskScript))
    $script:TaskSync.Result = $out
    $script:TaskSync.Status = if ($script:TaskSync.CancelRequested) { 'Cancelled' } else { 'Done' }
}
catch [System.OperationCanceledException] {
    $script:TaskSync.CancelMessage = $_.Exception.Message
    $script:TaskSync.Status = 'Cancelled'
}
catch {
    if (Get-Command Write-ToolkitErrorLog -ErrorAction SilentlyContinue) {
        Write-ToolkitErrorLog $_ -Context 'Tache en arriere-plan'
    }
    $script:TaskSync.ErrorMessage = "$($_.Exception.Message)"
    $script:TaskSync.Error = if (Get-Command Format-ErrorDetail -ErrorAction SilentlyContinue) { Format-ErrorDetail $_ } else { "$_" }
    $script:TaskSync.Status = 'Failed'
}
'@

function Start-ToolkitTaskEngine {
    <#
    .SYNOPSIS
        Cree le runspace d'arriere-plan et lance (sans attendre) son initialisation.
    .PARAMETER InitScript
        Script d'initialisation (chargement des scripts, modules, sonde de connexion).
        Il tourne dans le runspace ; une exception = moteur inutilisable.
    .PARAMETER InitParameters
        Parametres nommes passes au script d'initialisation.
    .PARAMETER Variables
        Variables creees dans le runspace avant tout (ex. ToolkitLogDirectory).
        La variable TaskSync (objet partage) est toujours ajoutee.
    .OUTPUTS
        Objet moteur : a passer a Receive-ToolkitTaskEngine / Start-ToolkitEngineTask.
    #>
    param(
        [Parameter(Mandatory)] [string]$InitScript,
        [hashtable]$InitParameters = @{},
        [hashtable]$Variables = @{}
    )
    $sync = New-ToolkitTaskSync
    $iss  = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $all  = @{} + $Variables
    $all['TaskSync'] = $sync
    foreach ($name in $all.Keys) {
        $iss.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new($name, $all[$name], ''))
    }

    if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') {
        # Meme politique que l'application (Bootstrap : Bypass pour le processus) :
        # sans elle, le chargement des scripts pourrait etre refuse dans ce runspace.
        try { $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass } catch { Write-Verbose "$_" }
    }

    $rs = [runspacefactory]::CreateRunspace($iss)
    # STA : obligatoire pour les fenetres et boites de dialogue (Windows uniquement)
    if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') { $rs.ApartmentState = 'STA' }
    # ReuseThread : toutes les taches sur le meme fil (les fenetres WPF y sont liees)
    $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()

    $engine = @{
        Runspace = $rs
        Sync     = $sync
        Phase    = 'Init'      # Init -> Ready <-> Running ; Failed / Stopped
        Ps       = $null
        Handle   = $null
        Task     = $null
        InitError = $null
    }
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($InitScript)
    foreach ($k in $InitParameters.Keys) { [void]$ps.AddParameter($k, $InitParameters[$k]) }
    $engine.Ps     = $ps
    $engine.Handle = $ps.BeginInvoke()
    return $engine
}

function Start-ToolkitEngineTask {
    <#
    .SYNOPSIS
        Lance une tache dans le runspace (sans attendre). Le moteur doit etre 'Ready'.
    #>
    param(
        [Parameter(Mandatory)] [hashtable]$Engine,
        [Parameter(Mandatory)] $Task,
        [System.Collections.IDictionary]$Config = @{},
        [System.Collections.IDictionary]$Settings,
        [bool]$DebugEnabled = $false
    )
    if ($Engine.Phase -ne 'Ready') { throw "Moteur non disponible (etat : $($Engine.Phase))" }
    Reset-ToolkitTaskSync -Sync $Engine.Sync

    $ps = [powershell]::Create()
    $ps.Runspace = $Engine.Runspace
    [void]$ps.AddScript($script:ToolkitTaskRunner)
    [void]$ps.AddParameter('TaskScript', $Task.Script.ToString())
    [void]$ps.AddParameter('TaskArgs', $Task.Arguments)
    [void]$ps.AddParameter('TaskConfig', (ConvertTo-ToolkitTaskConfig -Config $Config))
    [void]$ps.AddParameter('TaskSettings', $Settings)
    [void]$ps.AddParameter('DebugEnabled', $DebugEnabled)
    $Engine.Ps     = $ps
    $Engine.Task   = $Task
    $Engine.Phase  = 'Running'
    $Engine.Handle = $ps.BeginInvoke()
}

function Receive-ToolkitTaskEngine {
    <#
    .SYNOPSIS
        A appeler regulierement. Si l'initialisation ou la tache en cours vient de se
        terminer, retourne un compte rendu ; sinon $null.
    .OUTPUTS
        @{ Phase = 'Init'|'Task'; Status = 'Ready'|'Failed'|'Done'|'Cancelled'; Task;
           Result; ErrorMessage; Error; CancelMessage; OutputPath; PresetUsed;
           Verbose = [string[]]; Warnings = [string[]] }
    #>
    param([Parameter(Mandatory)] [hashtable]$Engine)
    if (-not $Engine.Ps -or -not $Engine.Handle -or -not $Engine.Handle.IsCompleted) { return $null }

    $ps = $Engine.Ps
    $invokeError = $null
    $output = $null
    try { $output = $ps.EndInvoke($Engine.Handle) }
    catch { $invokeError = $_ }

    $verbose  = @($ps.Streams.Verbose | ForEach-Object { "$($_.Message)" })
    $warnings = @($ps.Streams.Warning | ForEach-Object { "$($_.Message)" })
    $ps.Dispose()
    $Engine.Ps = $null
    $Engine.Handle = $null
    $sync = $Engine.Sync

    if ($Engine.Phase -eq 'Init') {
        $report = @{ Phase = 'Init'; Status = 'Ready'; ErrorMessage = $null; Error = $null; Result = $output
                     Verbose = $verbose; Warnings = $warnings }
        # Seule une erreur BLOQUANTE compte (le script d'init tourne en mode Stop) :
        # un simple avertissement d'un module ne doit pas desactiver le moteur.
        $failure = $invokeError
        if ($failure) {
            $ex = if ($failure.Exception.InnerException) { $failure.Exception.InnerException } else { $failure.Exception }
            # "Stop" emballe l'erreur d'origine : on remonte au message utile
            if ($ex -is [System.Management.Automation.ActionPreferenceStopException] -and $ex.ErrorRecord) {
                $ex = $ex.ErrorRecord.Exception
            }
            $report.Status       = 'Failed'
            $report.ErrorMessage = "$($ex.Message)"
            $report.Error        = if (Get-Command Format-ErrorDetail -ErrorAction SilentlyContinue) { Format-ErrorDetail $failure } else { "$failure" }
            $Engine.Phase        = 'Failed'
            $Engine.InitError    = $report.ErrorMessage
        }
        else { $Engine.Phase = 'Ready' }
        return $report
    }

    # Fin d'une tache
    $task = $Engine.Task
    $Engine.Task  = $null
    $Engine.Phase = 'Ready'
    $status = "$($sync.Status)"
    $report = @{
        Phase         = 'Task'
        Task          = $task
        Status        = $status
        Result        = $sync.Result
        ErrorMessage  = $sync.ErrorMessage
        Error         = $sync.Error
        CancelMessage = $sync.CancelMessage
        OutputPath    = $sync.LastActionOutput
        PresetUsed    = $sync.PresetUsed
        Verbose       = $verbose
        Warnings      = $warnings
    }
    if ($invokeError -or $status -notin 'Done', 'Cancelled', 'Failed') {
        # Le script lui-meme a ete interrompu (arret force, runspace casse...)
        $report.Status = if ($sync.CancelRequested) { 'Cancelled' } else { 'Failed' }
        if ($report.Status -eq 'Failed' -and -not $report.ErrorMessage) {
            $report.ErrorMessage = if ($invokeError) { "$($invokeError.Exception.Message)" } else { "Tache interrompue (etat : $status)" }
        }
    }
    return $report
}

function Stop-ToolkitTaskEngine {
    <#
    .SYNOPSIS
        Arrete le moteur (fermeture de la fenetre). Ne bloque pas si une tache tourne :
        elle est annulee puis le runspace est ferme en arriere-plan.
    #>
    param([Parameter(Mandatory)] [hashtable]$Engine)
    $Engine.Sync.CancelRequested = $true
    $busy = [bool]($Engine.Ps -and $Engine.Handle -and -not $Engine.Handle.IsCompleted)
    try {
        if ($busy) {
            # Demande d'arret sans attendre. PAS de CloseAsync/Dispose ici : fermer un
            # runspace occupe peut bloquer la sortie du processus (constate en test).
            # Le fil disparait avec le processus a la fermeture de l'application.
            [void]$Engine.Ps.BeginStop($null, $null)
        }
        else {
            if ($Engine.Ps) { $Engine.Ps.Dispose() }
            $Engine.Runspace.Close()
            $Engine.Runspace.Dispose()
        }
    }
    catch { Write-Verbose "Arret du moteur : $_" }
    $Engine.Phase = 'Stopped'
}

function Get-ToolkitTaskInitScript {
    <#
    .SYNOPSIS
        Script d'initialisation du runspace de l'application : charge Version.ps1, la
        langue, les scripts Core/Actions, les modules, puis sonde la connexion Milestone.
    .DESCRIPTION
        La sonde (Get-VmsManagementServer) verifie que la connexion ouverte dans la
        fenetre est utilisable depuis ce second fil. Si elle echoue, l'application
        repasse en mode classique (actions sur le fil de la fenetre).
    #>
    @'
param([string]$SrcPath, [string]$LangName, [string[]]$CoreFiles, [string[]]$ActionFiles,
      [string[]]$ModulePaths, [string]$DependenciesPath, [bool]$Probe)

$ErrorActionPreference = 'Stop'
# Les modules installes dans Dependencies/ doivent etre trouvables par nom
# (dependances declarees dans les manifestes, Import-Module ImportExcel...)
if ($DependenciesPath -and (Test-Path -LiteralPath $DependenciesPath) -and
    ($env:PSModulePath -split [System.IO.Path]::PathSeparator) -notcontains $DependenciesPath) {
    $env:PSModulePath = $DependenciesPath + [System.IO.Path]::PathSeparator + $env:PSModulePath
}

. (Join-Path $SrcPath 'Version.ps1')
. (Join-Path $SrcPath "Lang/$LangName.ps1")
foreach ($f in $CoreFiles)   { . (Join-Path $SrcPath "Core/$f.ps1") }
foreach ($f in $ActionFiles) { . (Join-Path $SrcPath "Actions/$f.ps1") }

foreach ($m in $ModulePaths) {
    if ($m) { Import-Module $m -ErrorAction Stop -WarningAction SilentlyContinue | Out-Null }
}
# Assemblys des boites de dialogue (Windows uniquement ; deja chargees dans le processus)
if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') {
    try { Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms }
    catch { Write-Verbose "$_" }
}

if ($Probe) {
    # Leve une exception si la connexion n'est pas visible depuis ce fil
    $ms = Get-VmsManagementServer -ErrorAction Stop
    if (-not $ms) { throw 'Get-VmsManagementServer : aucun serveur retourne' }
}
'@
}

function Get-ToolkitModuleImportPath {
    <#
    .SYNOPSIS
        Chemins des modules a importer dans le runspace, dans le bon ordre (dependances
        d'abord). On reprend EXACTEMENT les modules charges par la fenetre (qui
        peuvent venir de Dependencies/, absent du PSModulePath).
    #>
    param([Parameter(Mandatory)] [string[]]$Name)
    $paths = [System.Collections.Generic.List[string]]::new()
    $add = {
        param($Module)
        $manifest = Join-Path $Module.ModuleBase "$($Module.Name).psd1"
        $p = if (Test-Path -LiteralPath $manifest) { $manifest } else { $Module.Path }
        if ($p -and -not $paths.Contains($p)) { $paths.Add($p) }
    }
    foreach ($n in $Name) {
        $m = Get-Module -Name $n | Select-Object -First 1
        if (-not $m) { if (-not $paths.Contains($n)) { $paths.Add($n) }; continue }
        foreach ($dep in @($m.RequiredModules)) {
            $loaded = Get-Module -Name $dep.Name | Select-Object -First 1
            if ($loaded) { & $add $loaded }
        }
        & $add $m
    }
    return , $paths.ToArray()
}

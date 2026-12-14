# Tests du moteur d'arriere-plan (src/Core/BackgroundTask.ps1).
# La file d'attente et l'objet partage sont testes directement ; le runspace est teste
# avec des scripts factices (pas de WPF ni de serveur Milestone).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\Write-ActivityLog.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\BackgroundTask.ps1')
    $script:CorePath = (Resolve-Path (Join-Path $PSScriptRoot '..\src\Core')).Path

    # Attend la fin de l'init ou de la tache (10 s max)
    function Wait-Engine($Engine) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($sw.Elapsed.TotalSeconds -lt 10) {
            $r = Receive-ToolkitTaskEngine -Engine $Engine
            if ($r) { return $r }
            Start-Sleep -Milliseconds 20
        }
        throw 'Delai depasse'
    }
    # Init factice : charge les fonctions du moteur et du journal, comme l'application
    function New-TestEngine {
        $init = "param([string]`$Core) . (Join-Path `$Core 'Write-ActivityLog.ps1'); . (Join-Path `$Core 'BackgroundTask.ps1'); `$script:T = @{ Hello = 'bonjour' }"
        Start-ToolkitTaskEngine -InitScript $init -InitParameters @{ Core = $script:CorePath } -Variables @{ ToolkitLogDirectory = $null }
    }
}

Describe 'File d attente des taches' {
    It 'ajoute les taches en attente avec un identifiant croissant' {
        $q = New-ToolkitTaskQueue
        $a = Add-ToolkitTask -Queue $q -Name 'A' -Script { 1 }
        $b = Add-ToolkitTask -Queue $q -Name 'B' -Script { 2 } -Kind 'Dashboard'
        $a.Id | Should -Be 1
        $b.Id | Should -Be 2
        $a.Status | Should -Be 'Queued'
        $b.Kind | Should -Be 'Dashboard'
    }
    It 'sert les taches dans l ordre d arrivee (FIFO)' {
        $q = New-ToolkitTaskQueue
        $a = Add-ToolkitTask -Queue $q -Name 'A' -Script { 1 }
        Add-ToolkitTask -Queue $q -Name 'B' -Script { 2 } | Out-Null
        (Get-NextToolkitTask -Queue $q).Name | Should -Be 'A'
        Set-ToolkitTaskStatus -Task $a -Status Running
        Set-ToolkitTaskStatus -Task $a -Status Done
        (Get-NextToolkitTask -Queue $q).Name | Should -Be 'B'
    }
    It 'ne sert rien tant qu une tache tourne' {
        $q = New-ToolkitTaskQueue
        $a = Add-ToolkitTask -Queue $q -Name 'A' -Script { 1 }
        Add-ToolkitTask -Queue $q -Name 'B' -Script { 2 } | Out-Null
        Set-ToolkitTaskStatus -Task $a -Status Running
        Get-NextToolkitTask -Queue $q | Should -BeNullOrEmpty
        (Get-RunningToolkitTask -Queue $q).Name | Should -Be 'A'
        Get-QueuedToolkitTaskCount -Queue $q | Should -Be 1
    }
    It 'retourne $null quand la file est vide' {
        Get-NextToolkitTask -Queue (New-ToolkitTaskQueue) | Should -BeNullOrEmpty
    }
    It 'refuse une transition illogique' {
        $q = New-ToolkitTaskQueue
        $a = Add-ToolkitTask -Queue $q -Name 'A' -Script { 1 }
        { Set-ToolkitTaskStatus -Task $a -Status Done } | Should -Throw
        Set-ToolkitTaskStatus -Task $a -Status Running
        $a.StartedAt | Should -Not -BeNullOrEmpty
        Set-ToolkitTaskStatus -Task $a -Status Failed
        $a.EndedAt | Should -Not -BeNullOrEmpty
        { Set-ToolkitTaskStatus -Task $a -Status Running } | Should -Throw
    }
    It 'indique si une tache d une categorie attend ou tourne' {
        $q = New-ToolkitTaskQueue
        Test-ToolkitTaskPending -Queue $q | Should -BeFalse
        $d = Add-ToolkitTask -Queue $q -Name 'D' -Script { 1 } -Kind 'Dashboard'
        Test-ToolkitTaskPending -Queue $q -Kind 'Dashboard' | Should -BeTrue
        Test-ToolkitTaskPending -Queue $q -Kind 'Action' | Should -BeFalse
        Set-ToolkitTaskStatus -Task $d -Status Running
        Set-ToolkitTaskStatus -Task $d -Status Done
        Test-ToolkitTaskPending -Queue $q | Should -BeFalse
    }
    It 'borne l historique des taches terminees' {
        $q = New-ToolkitTaskQueue
        foreach ($i in 1..5) {
            $t = Add-ToolkitTask -Queue $q -Name "T$i" -Script { 1 }
            Set-ToolkitTaskStatus -Task $t -Status Running
            Set-ToolkitTaskStatus -Task $t -Status Done
        }
        Add-ToolkitTask -Queue $q -Name 'Attente' -Script { 1 } | Out-Null
        Remove-FinishedToolkitTask -Queue $q -Keep 2
        @($q.Items.Name) | Should -Be @('T4', 'T5', 'Attente')
    }
    It 'expose l etat des taches sans le code' {
        $q = New-ToolkitTaskQueue
        $t = Add-ToolkitTask -Queue $q -Name 'Export' -Script { 1 }
        $t.OutputPath = 'C:\x.xlsx'
        $state = Get-ToolkitTaskState -Queue $q
        $state[0].Name | Should -Be 'Export'
        $state[0].Status | Should -Be 'Queued'
        $state[0].OutputPath | Should -Be 'C:\x.xlsx'
        $state[0].PSObject.Properties.Name | Should -Not -Contain 'Script'
    }
}

Describe 'Objet partage' {
    It 'est synchronise et initialise' {
        $s = New-ToolkitTaskSync
        $s.IsSynchronized | Should -BeTrue
        $s.CancelRequested | Should -BeFalse
        $s.Status | Should -Be 'Idle'
    }
    It 'transmet les messages dans l ordre et les retire' {
        $s = New-ToolkitTaskSync
        Add-ToolkitTaskMessage -Sync $s -Message 'un'
        Add-ToolkitTaskMessage -Sync $s -Message 'deux' -Level 'WARN'
        $m = Get-ToolkitTaskMessage -Sync $s
        $m.Count | Should -Be 2
        $m[0].Text | Should -Be 'un'
        $m[1].Level | Should -Be 'WARN'
        (Get-ToolkitTaskMessage -Sync $s).Count | Should -Be 0
    }
    It 'limite le nombre de messages lus d un coup' {
        $s = New-ToolkitTaskSync
        foreach ($i in 1..10) { Add-ToolkitTaskMessage -Sync $s -Message "m$i" }
        (Get-ToolkitTaskMessage -Sync $s -Max 4).Count | Should -Be 4
        (Get-ToolkitTaskMessage -Sync $s).Count | Should -Be 6
    }
    It 'remet a zero sans perdre les messages non lus' {
        $s = New-ToolkitTaskSync
        $s.CancelRequested = $true; $s.ProgressTotal = 9; $s.LastActionOutput = 'x'
        Add-ToolkitTaskMessage -Sync $s -Message 'garde'
        Reset-ToolkitTaskSync -Sync $s
        $s.CancelRequested | Should -BeFalse
        $s.ProgressTotal | Should -Be 0
        $s.LastActionOutput | Should -BeNullOrEmpty
        (Get-ToolkitTaskMessage -Sync $s).Count | Should -Be 1
    }
    It 'deduit le niveau d un message de son prefixe' -ForEach @(
        @{ M = 'ERREUR: x'; L = 'ERROR' }
        @{ M = '  ERROR x'; L = 'ERROR' }
        @{ M = 'AVERTISSEMENT : x'; L = 'WARN' }
        @{ M = 'WARNING x'; L = 'WARN' }
        @{ M = '[SIMULATION] groupe'; L = 'WARN' }
        @{ M = 'Camera 1 ok'; L = 'INFO' }
        @{ M = ''; L = 'INFO' }
    ) {
        Get-ToolkitMessageLevel $M | Should -Be $L
    }
    It 'copie la configuration sans les blocs de code' {
        $cfg = @{ a = 1; outputDirectory = 'C:\o'; onPresetUsed = { 'x' } }
        $copy = ConvertTo-ToolkitTaskConfig -Config $cfg
        $copy.a | Should -Be 1
        $copy.Contains('onPresetUsed') | Should -BeFalse
        $cfg.Contains('onPresetUsed') | Should -BeTrue
    }
}

Describe 'Moteur (runspace)' {
    It 'signale une initialisation reussie' {
        $e = New-TestEngine
        try {
            $r = Wait-Engine $e
            $r.Phase | Should -Be 'Init'
            $r.Status | Should -Be 'Ready'
            $e.Phase | Should -Be 'Ready'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'signale une initialisation en echec avec le message d origine' {
        $e = Start-ToolkitTaskEngine -InitScript '$ErrorActionPreference = "Stop"; throw "non connecte"'
        try {
            $r = Wait-Engine $e
            $r.Status | Should -Be 'Failed'
            $r.ErrorMessage | Should -Match 'non connecte'
            $e.Phase | Should -Be 'Failed'
            { Start-ToolkitEngineTask -Engine $e -Task ([pscustomobject]@{ Script = { 1 }; Arguments = @{} }) } | Should -Throw
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'execute une tache : messages, progression, resultat, fichier produit' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Test' -Arguments @{ N = 3 } -Script {
                & $logCallback "$($script:T.Hello) $($TaskArgs.N)"
                & $logCallback 'ERREUR: exemple'
                & $script:ReportProgress 2 $TaskArgs.N
                $script:TaskSync.LastActionOutput = $script:Config.outputDirectory
                & $script:Config.onPresetUsed 'preset-1'
                [pscustomobject]@{ Value = 42 }
            }
            Start-ToolkitEngineTask -Engine $e -Task $t -Config @{ outputDirectory = 'C:\out'; onPresetUsed = { throw 'ne doit pas passer' } }
            $e.Phase | Should -Be 'Running'
            $r = Wait-Engine $e
            $r.Phase | Should -Be 'Task'
            $r.Status | Should -Be 'Done'
            $r.Result.Value | Should -Be 42
            $r.OutputPath | Should -Be 'C:\out'
            $r.PresetUsed | Should -Be 'preset-1'
            $e.Sync.ProgressCurrent | Should -Be 2
            $e.Sync.ProgressTotal | Should -Be 3
            $m = Get-ToolkitTaskMessage -Sync $e.Sync
            $m[0].Text | Should -Be 'bonjour 3'
            $m[1].Level | Should -Be 'ERROR'
            $e.Phase | Should -Be 'Ready'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'reutilise le meme fil pour toutes les taches (fenetres WPF liees au fil)' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $ids = foreach ($i in 1..2) {
                $t = Add-ToolkitTask -Queue $q -Name "T$i" -Script { [System.Threading.Thread]::CurrentThread.ManagedThreadId }
                Start-ToolkitEngineTask -Engine $e -Task $t
                (Wait-Engine $e).Result
            }
            $ids[0] | Should -Be $ids[1]
            $ids[0] | Should -Not -Be ([System.Threading.Thread]::CurrentThread.ManagedThreadId)
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'annule une tache qui consulte $script:IsCancelled' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Longue' -Script {
                foreach ($i in 1..500) { if (& $script:IsCancelled) { return }; Start-Sleep -Milliseconds 10 }
            }
            Start-ToolkitEngineTask -Engine $e -Task $t
            Start-Sleep -Milliseconds 100
            $e.Sync.CancelRequested = $true
            (Wait-Engine $e).Status | Should -Be 'Cancelled'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'traite le refus d une confirmation comme une annulation' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Refus' -Script { throw [System.OperationCanceledException]::new('refuse') }
            Start-ToolkitEngineTask -Engine $e -Task $t
            $r = Wait-Engine $e
            $r.Status | Should -Be 'Cancelled'
            $r.CancelMessage | Should -Be 'refuse'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'remonte une erreur avec son detail technique, puis reste utilisable' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Erreur' -Script { throw 'panne disque' }
            Start-ToolkitEngineTask -Engine $e -Task $t
            $r = Wait-Engine $e
            $r.Status | Should -Be 'Failed'
            $r.ErrorMessage | Should -Be 'panne disque'
            $r.Error | Should -Match 'Exception'
            $t2 = Add-ToolkitTask -Queue $q -Name 'Apres' -Script { 'ok' }
            Start-ToolkitEngineTask -Engine $e -Task $t2
            (Wait-Engine $e).Result | Should -Be 'ok'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 's arrete sans bloquer pendant une tache' {
        $e = New-TestEngine
        Wait-Engine $e | Out-Null
        $q = New-ToolkitTaskQueue
        $t = Add-ToolkitTask -Queue $q -Name 'Bloquee' -Script { Start-Sleep -Seconds 30 }
        Start-ToolkitEngineTask -Engine $e -Task $t
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        Stop-ToolkitTaskEngine -Engine $e
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 5
        $e.Phase | Should -Be 'Stopped'
    }
}

Describe 'Delai maximal et arret force' {
    It 'decide l action de surveillance' -ForEach @(
        @{ E = 10;   M = 60; C = $null; G = 30; R = 'None' }
        @{ E = 3600; M = 60; C = $null; G = 30; R = 'Timeout' }
        @{ E = 9999; M = 0;  C = $null; G = 30; R = 'None' }       # 0 = illimite
        @{ E = 3700; M = 60; C = 5;     G = 30; R = 'None' }       # annulation en cours : on attend
        @{ E = 10;   M = 60; C = 30;    G = 30; R = 'HardStop' }   # annulation ignoree
        @{ E = 10;   M = 0;  C = 45;    G = 30; R = 'HardStop' }
    ) {
        Get-ToolkitTaskWatchdogAction -ElapsedSeconds $E -TimeoutMinutes $M -CancelElapsedSeconds $C -GraceSeconds $G |
            Should -Be $R
    }
    It 'arrete poliment une tache qui depasse le delai (echec, pas annulation)' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Longue' -Script {
                foreach ($i in 1..500) { if (& $script:IsCancelled) { return }; Start-Sleep -Milliseconds 10 }
            }
            Start-ToolkitEngineTask -Engine $e -Task $t
            Start-Sleep -Milliseconds 150
            $wd = Invoke-ToolkitTaskWatchdog -Engine $e -TimeoutMinutes 0.001 -TimeoutMessage 'trop long'
            $wd.Action | Should -Be 'Timeout'
            $e.Sync.CancelRequested | Should -BeTrue
            $r = Wait-Engine $e
            $r.Status | Should -Be 'Failed'
            $r.TimedOut | Should -BeTrue
            $r.ErrorMessage | Should -Be 'trop long'
            $e.Phase | Should -Be 'Ready'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'arrete de force une tache qui ignore l annulation, puis reutilise le runspace' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Sourde' -Script { Start-Sleep -Seconds 30 }
            Start-ToolkitEngineTask -Engine $e -Task $t
            Start-Sleep -Milliseconds 100
            Request-ToolkitEngineCancel -Engine $e
            Invoke-ToolkitTaskWatchdog -Engine $e -GraceSeconds 5 | Should -BeNullOrEmpty   # encore dans le delai de grace
            $wd = Invoke-ToolkitTaskWatchdog -Engine $e -GraceSeconds 0 -StopWaitMilliseconds 3000
            $wd.Action | Should -Be 'HardStop'
            $wd.Report.HardStopped | Should -BeTrue
            $wd.Report.Recycled | Should -BeFalse
            $wd.Report.Status | Should -Be 'Cancelled'
            $wd.Report.Task.Name | Should -Be 'Sourde'
            $e.Phase | Should -Be 'Ready'
            $t2 = Add-ToolkitTask -Queue $q -Name 'Suivante' -Script { 'ok' }
            Start-ToolkitEngineTask -Engine $e -Task $t2
            (Wait-Engine $e).Result | Should -Be 'ok'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'abandonne un runspace bloque dans un appel .NET et le libere plus tard' {
        $e = New-TestEngine
        Wait-Engine $e | Out-Null
        $q = New-ToolkitTaskQueue
        $t = Add-ToolkitTask -Queue $q -Name 'Bloquee' -Script { [System.Threading.Thread]::Sleep(2500) }
        Start-ToolkitEngineTask -Engine $e -Task $t
        Start-Sleep -Milliseconds 100
        $before = $script:ToolkitRetiredEngines.Count
        $r = Stop-ToolkitEngineTask -Engine $e -WaitMilliseconds 200
        $r.Recycled | Should -BeTrue
        $e.Phase | Should -Be 'Stopped'
        $script:ToolkitRetiredEngines.Count | Should -Be ($before + 1)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ((Remove-RetiredToolkitEngine) -gt 0 -and $sw.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 100 }
        $script:ToolkitRetiredEngines.Count | Should -Be 0
    }
    It 'vide $Error au debut de chaque tache' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Erreurs' -Script { Write-Error 'ancienne' -ErrorAction SilentlyContinue; $global:Error.Count }
            Start-ToolkitEngineTask -Engine $e -Task $t
            (Wait-Engine $e).Result | Should -BeGreaterThan 0
            $t2 = Add-ToolkitTask -Queue $q -Name 'Propre' -Script { $global:Error.Count }
            Start-ToolkitEngineTask -Engine $e -Task $t2
            (Wait-Engine $e).Result | Should -Be 0
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
    It 'attend l arret de la tache avant de rendre la main (fermeture puis deconnexion)' {
        $e = New-TestEngine
        Wait-Engine $e | Out-Null
        $q = New-ToolkitTaskQueue
        $t = Add-ToolkitTask -Queue $q -Name 'Polie' -Script {
            foreach ($i in 1..1000) { if (& $script:IsCancelled) { return }; Start-Sleep -Milliseconds 10 }
        }
        Start-ToolkitEngineTask -Engine $e -Task $t
        Start-Sleep -Milliseconds 100
        Stop-ToolkitTaskEngine -Engine $e -WaitSeconds 5
        $e.StopOutcome | Should -Be 'Stopped'
        $e.Phase | Should -Be 'Stopped'
    }
    It 'signale un moteur inactif comme Idle' {
        $e = New-TestEngine
        Wait-Engine $e | Out-Null
        Stop-ToolkitTaskEngine -Engine $e -WaitSeconds 5
        $e.StopOutcome | Should -Be 'Idle'
    }
    It 'ne bloque pas au-dela du delai si le fil reste bloque' {
        $e = New-TestEngine
        Wait-Engine $e | Out-Null
        $q = New-ToolkitTaskQueue
        $t = Add-ToolkitTask -Queue $q -Name 'Bloquee' -Script { [System.Threading.Thread]::Sleep(4000) }
        Start-ToolkitEngineTask -Engine $e -Task $t
        Start-Sleep -Milliseconds 100
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        Stop-ToolkitTaskEngine -Engine $e -WaitSeconds 1
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 3
        $e.StopOutcome | Should -Be 'Abandoned'
    }
}

Describe 'Script d initialisation de l application' {
    It 'est syntaxiquement valide' {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseInput((Get-ToolkitTaskInitScript), [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
    }
    It 'charge les vrais scripts de l application dans le runspace (sans module ni sonde)' {
        $src = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
        $logDir = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_bg_" + [guid]::NewGuid().ToString('N'))
        $params = @{
            SrcPath = $src; LangName = 'fr'; ModulePaths = @(); DependenciesPath = ''; Probe = $false
            CoreFiles   = @('RequiredModules', 'Initialize-Modules', 'Write-ActivityLog', 'Diagnostics', 'Invoke-PtzPreset',
                            'Settings', 'ExportPresets', 'HealthSummary', 'UiHelpers', 'BackgroundTask')
            ActionFiles = @('Get-SnapshotSelected', 'Get-SnapshotAll', 'Get-PtzPresetSnapshot', 'Export-HardwareReport',
                            'Set-CameraGroupByModel', 'New-BulkAlarm', 'Get-RecordingStats', 'Get-LicenseInfo',
                            'Get-CameraStatus', 'Get-PlaybackReport', 'Get-DashboardData', 'Get-CameraGroupContent')
        }
        $e = Start-ToolkitTaskEngine -InitScript (Get-ToolkitTaskInitScript) -InitParameters $params `
            -Variables @{ ToolkitLogDirectory = $logDir; LogSessionId = 'test01'; LogDebugEnabled = $false; Lang = 'fr' }
        try {
            $init = Wait-Engine $e
            $init.ErrorMessage | Should -BeNullOrEmpty
            $init.Status | Should -Be 'Ready'
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Integration' -Script {
                & $logCallback 'AVERTISSEMENT : message de test'
                Register-ActionOutput -Path 'C:\resultat.xlsx'
                $null -ne (Get-Command Export-HardwareReport -ErrorAction SilentlyContinue)
                $script:T.App_ActionDone
            }
            Start-ToolkitEngineTask -Engine $e -Task $t -Config @{ outputDirectory = $logDir }
            $r = Wait-Engine $e
            $r.Status | Should -Be 'Done'
            $r.OutputPath | Should -Be 'C:\resultat.xlsx'
            $r.Result[0] | Should -BeTrue
            $r.Result[1] | Should -Not -BeNullOrEmpty
            (Get-ToolkitTaskMessage -Sync $e.Sync)[0].Level | Should -Be 'WARN'
            # Le fil d'arriere-plan ecrit lui-meme le fichier journal, avec l'identifiant de session
            $log = Get-ChildItem $logDir -Filter 'MilestoneToolkit_*.log' | Get-Content -Raw
            $log | Should -Match '\[test01\] AVERTISSEMENT : message de test'
        }
        finally {
            Stop-ToolkitTaskEngine -Engine $e
            Remove-Item $logDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    It 'conserve le nom d un module non charge (import par nom)' {
        $p = Get-ToolkitModuleImportPath -Name 'ModuleInexistantXyz'
        $p | Should -Be @('ModuleInexistantXyz')
    }
}

Describe 'Suivi en direct des taches' {
    It 'formate les durees' {
        Format-ToolkitDuration 8 | Should -Be '8 s'
        Format-ToolkitDuration 65 | Should -Be '1 min 05 s'
        Format-ToolkitDuration 3780 | Should -Be '1 h 03 min'
        Format-ToolkitDuration -5 | Should -Be '0 s'
    }
    It 'estime le temps restant seulement quand le rythme est connu' {
        Get-ToolkitTaskEtaSeconds -Done 10 -Total 100 -ElapsedSeconds 20 | Should -Be 180
        Get-ToolkitTaskEtaSeconds -Done 1 -Total 100 -ElapsedSeconds 20 | Should -BeNullOrEmpty
        Get-ToolkitTaskEtaSeconds -Done 10 -Total 100 -ElapsedSeconds 2 | Should -BeNullOrEmpty
        Get-ToolkitTaskEtaSeconds -Done 100 -Total 100 -ElapsedSeconds 60 | Should -BeNullOrEmpty
    }
    It 'une nouvelle tache porte les champs de suivi' {
        $t = Add-ToolkitTask -Queue (New-ToolkitTaskQueue) -Name 'A' -Script { 1 }
        foreach ($p in 'Step', 'StepStartedAt', 'LastActivityAt', 'LastMessage', 'EngineWaitLogged') {
            $t.PSObject.Properties[$p] | Should -Not -BeNullOrEmpty
        }
        Set-ToolkitTaskStatus -Task $t -Status Running
        $t.LastActivityAt | Should -Not -BeNullOrEmpty
    }
    It 'Set-ToolkitTaskActivity note etape, message et heure' {
        $sync = New-ToolkitTaskSync
        $sync.LastActivityAt = (Get-Date).AddMinutes(-5)
        Set-ToolkitTaskActivity -Target $sync -Step 'Lecture des cameras'
        $sync.Step | Should -Be 'Lecture des cameras'
        $sync.StepStartedAt | Should -Not -BeNullOrEmpty
        ((Get-Date) - $sync.LastActivityAt).TotalSeconds | Should -BeLessThan 5
        Set-ToolkitTaskActivity -Target $sync -Message 'camera 3'
        $sync.LastMessage | Should -Be 'camera 3'
        $sync.Step | Should -Be 'Lecture des cameras'
        Set-ToolkitTaskActivity -Target $sync -ClearStep
        $sync.Step | Should -BeNullOrEmpty
        Reset-ToolkitTaskSync -Sync $sync
        $sync.LastMessage | Should -BeNullOrEmpty
    }
    It 'affiche etape, progression, reste et signale l absence de nouvelles' {
        $now = Get-Date
        $t = [pscustomobject]@{ StartedAt = $now.AddSeconds(-40); Step = 'Interrogation du serveur : Get-VmsCamera'
            StepStartedAt = $now.AddSeconds(-30); LastActivityAt = $now.AddSeconds(-30); LastMessage = 'x'
            Progress = 10; Total = 100 }
        $i = Get-ToolkitTaskLiveInfo -Task $t -Now $now
        $i.Elapsed | Should -Be '40 s'
        $i.Activity | Should -Be 'Interrogation du serveur : Get-VmsCamera'
        $i.StepSince | Should -Be '30 s'
        $i.Progress | Should -Be '10 / 100'
        $i.Eta | Should -Be '6 min 00 s'
        $i.Stale | Should -BeTrue
        $t.LastActivityAt = $now.AddSeconds(-2); $t.Step = $null
        $i = Get-ToolkitTaskLiveInfo -Task $t -Now $now
        $i.Stale | Should -BeFalse
        $i.Activity | Should -Be 'x'
    }
    It 'le moteur met a jour etape et activite depuis l autre fil' {
        $e = New-TestEngine
        try {
            Wait-Engine $e | Out-Null
            $task = Add-ToolkitTask -Queue (New-ToolkitTaskQueue) -Name 'T' -Script { & $script:ReportStep 'Etape 1'; & $logCallback 'ligne'; 'ok' }
            Start-ToolkitEngineTask -Engine $e -Task $task
            $r = Wait-Engine $e
            $r.Status | Should -Be 'Done'
            $e.Sync.Step | Should -Be 'Etape 1'
            $e.Sync.LastMessage | Should -Be 'ligne'
        }
        finally { Stop-ToolkitTaskEngine -Engine $e }
    }
}

# Tests de l'execution en parallele (src/Core/ParallelRunner.ps1) et des appels
# Milestone groupes (captures, statistiques, lecture) avec des commandes simulees.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\CameraSnapshot.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\ParallelRunner.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\BackgroundTask.ps1')
    . (Join-Path $PSScriptRoot '..\src\Actions\Get-RecordingStats.ps1')
    # Journal simule : on garde les lignes pour les verifier
    $script:Logged = [System.Collections.Generic.List[string]]::new()
    function Write-ActivityLog { param([string]$Message, [string]$Level = 'INFO') $script:Logged.Add("[$Level] $Message") }
    $script:T = @{ PAR_LogProgress = '{0}/{1} ({2} %)'; PAR_LogPartialErrors = 'AVERTISSEMENT: {0} : {1} : {2}' }
    $script:Root = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_par_" + [guid]::NewGuid())
    New-Item -Path $script:Root -ItemType Directory -Force | Out-Null
}
AfterAll {
    Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Invoke-ToolkitParallel : execution sequentielle' {
    BeforeEach { $script:Logged.Clear() }
    It 'traite chaque element dans l ordre et passe les arguments partages' {
        $r = @(Invoke-ToolkitParallel -InputObject 1, 2, 3 -ScriptBlock { param($i, $s) $i * $s.Mult } -Arguments @{ Mult = 10 } -ThrottleLimit 1)
        $r.Count | Should -Be 3
        $r.Result | Should -Be @(10, 20, 30)
        $r.Index  | Should -Be @(0, 1, 2)
        @($r | Where-Object Error).Count | Should -Be 0
    }
    It 'capture l erreur d un element sans arreter les autres' {
        $r = @(Invoke-ToolkitParallel -InputObject 1, 2, 3 -ScriptBlock { param($i) if ($i -eq 2) { throw "boom $i" }; $i } -ThrottleLimit 1)
        $r.Count | Should -Be 3
        $r[1].Error | Should -Be 'boom 2'
        $r[1].ErrorRecord | Should -Not -BeNullOrEmpty
        $r[2].Result | Should -Be 3
    }
    It 'transforme une erreur non bloquante en erreur capturee' {
        $r = @(Invoke-ToolkitParallel -InputObject 1 -ScriptBlock { param($i) Write-Error 'non bloquante' } -ThrottleLimit 1)
        $r[0].Error | Should -Be 'non bloquante'
    }
    It 's arrete des que l annulation est demandee' {
        $state = @{ N = 0 }
        $r = @(Invoke-ToolkitParallel -InputObject (1..10) -ScriptBlock { param($i) $i } -ThrottleLimit 1 `
            -Cancel { $state.N -ge 3 } -OnResult { param($x) $state.N++ })
        $r.Count | Should -Be 3
    }
    It 'appelle OnProgress apres chaque element' {
        $seen = [System.Collections.Generic.List[string]]::new()
        Invoke-ToolkitParallel -InputObject 'a', 'b' -ScriptBlock { param($i) $i } -ThrottleLimit 1 `
            -OnProgress { param($d, $t) $seen.Add("$d/$t") } | Out-Null
        $seen | Should -Be @('1/2', '2/2')
    }
    It 'retourne une liste vide sans element' {
        @(Invoke-ToolkitParallel -InputObject @() -ScriptBlock { param($i) $i }).Count | Should -Be 0
    }
    It 'mesure la duree de chaque element' {
        $r = @(Invoke-ToolkitParallel -InputObject 1 -ScriptBlock { param($i) Start-Sleep -Milliseconds 120; $i } -ThrottleLimit 1)
        $r[0].Seconds | Should -BeGreaterOrEqual 0.1
    }
}

Describe 'Invoke-ToolkitParallel : pool de runspaces' {
    BeforeEach { $script:Logged.Clear() }
    It 'execute en parallele et rend les resultats dans l ordre' {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $r = @(Invoke-ToolkitParallel -InputObject (1..8) -ScriptBlock { param($i, $s) Start-Sleep -Milliseconds 400; $i + $s.Add } `
            -Arguments @{ Add = 100 } -ThrottleLimit 4)
        $sw.Stop()
        $r.Count | Should -Be 8
        $r.Result | Should -Be (101..108)
        # Sequentiel : 3,2 s ; en parallele (sonde + 2 vagues) : bien moins
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 2.8
    }
    It 'capture l erreur d un element dans le pool' {
        $r = @(Invoke-ToolkitParallel -InputObject (1..4) -ScriptBlock { param($i) if ($i -eq 3) { throw 'echec 3' }; $i } -ThrottleLimit 2)
        $r.Count | Should -Be 4
        $r[2].Error | Should -Be 'echec 3'
        $r[3].Result | Should -Be 4
    }
    It 'repasse en sequentiel (un seul WARN) si le pool ne connait pas la commande' {
        # La fonction n'existe que dans CE runspace : echec dans le pool, succes en repli
        function global:Get-ToolkitTestOnlyHere { param($x) "ok $x" }
        try {
            Close-ToolkitSharedPool   # pool tout neuf : c'est lui qui est sonde
            $r = @(Invoke-ToolkitParallel -InputObject (1..4) -ScriptBlock { param($i) Get-ToolkitTestOnlyHere $i } -ThrottleLimit 2 -MinParallelItems 2)
            $r.Result | Should -Be @('ok 1', 'ok 2', 'ok 3', 'ok 4')
            @($script:Logged | Where-Object { $_ -like '`[WARN`]*' }).Count | Should -Be 1
        }
        finally { Remove-Item function:Get-ToolkitTestOnlyHere -ErrorAction SilentlyContinue }
    }
    It 'arrete le travail en attente a l annulation' {
        $state = @{ N = 0 }
        $r = @(Invoke-ToolkitParallel -InputObject (1..20) -ScriptBlock { param($i) Start-Sleep -Milliseconds 200; $i } -ThrottleLimit 2 `
            -Cancel { $state.N -ge 3 } -OnResult { param($x) $state.N++ })
        $r.Count | Should -BeLessThan 20
        $r.Count | Should -BeGreaterOrEqual 3
    }
}

Describe 'Fonctions utilitaires' {
    It 'Test-ToolkitProgressStep signale chaque palier de 10 %' {
        $hits = @(1..100 | Where-Object { Test-ToolkitProgressStep -Done $_ -Total 100 })
        $hits | Should -Be @(10, 20, 30, 40, 50, 60, 70, 80, 90, 100)
        Test-ToolkitProgressStep -Done 1 -Total 3 | Should -BeTrue
        Test-ToolkitProgressStep -Done 0 -Total 10 | Should -BeFalse
        Test-ToolkitProgressStep -Done 5 -Total 0 | Should -BeFalse
    }
    It 'Split-ToolkitBatch decoupe sans perdre d element' {
        $b = Split-ToolkitBatch -InputObject (1..25) -Size 10
        $b.Count | Should -Be 3
        $b[0].Count | Should -Be 10
        $b[2] | Should -Be @(21, 22, 23, 24, 25)
        (Split-ToolkitBatch -InputObject @(7) -Size 10)[0] | Should -Be @(7)
        (Split-ToolkitBatch -InputObject @() -Size 10).Count | Should -Be 0
    }
    It 'Get-ToolkitBatchSize vise 4 lots par fil avec un minimum' {
        Get-ToolkitBatchSize -Count 1000 -Parallelism 4 | Should -Be 63
        Get-ToolkitBatchSize -Count 30 -Parallelism 4 | Should -Be 10
    }
    It 'Get-ToolkitParallelism lit la configuration et la borne' {
        Get-ToolkitParallelism -Config @{ parallelism = 8 } | Should -Be 8
        Get-ToolkitParallelism -Config @{ parallelism = 50 } | Should -Be 16
        Get-ToolkitParallelism -Config @{ parallelism = 'x' } | Should -Be 4
        Get-ToolkitParallelism -Config @{} | Should -BeOfType [int]
    }
    It 'Test-ToolkitParallelFallbackError reconnait une commande inconnue ou une connexion absente' {
        $e = try { Get-CommandQuiNExistePas } catch { $_ }
        Test-ToolkitParallelFallbackError $e | Should -BeTrue
        Test-ToolkitParallelFallbackError ([System.Exception]::new('You are not connected to a Management Server')) | Should -BeTrue
        Test-ToolkitParallelFallbackError ([System.Exception]::new('Timeout waiting for image')) | Should -BeFalse
        Test-ToolkitParallelFallbackError $null | Should -BeFalse
    }
    It 'Get-SnapshotResultStatus lit le statut d une capture' {
        Get-SnapshotResultStatus $null | Should -Be 'Error'
        Get-SnapshotResultStatus ([pscustomobject]@{ Error = 'x'; Result = $null }) | Should -Be 'Error'
        Get-SnapshotResultStatus ([pscustomobject]@{ Error = $null; Result = [pscustomobject]@{ Status = 'Ok' } }) | Should -Be 'Ok'
        Get-SnapshotResultStatus ([pscustomobject]@{ Error = $null; Result = $null }) | Should -Be 'Empty'
    }
}

Describe 'Captures avec Get-Snapshot simule' {
    BeforeAll {
        function global:Get-Snapshot {
            param([Parameter(ValueFromPipeline)] $Camera, [string]$Behavior, [int]$Quality, [datetime]$Timestamp,
                  [switch]$Save, [string]$Path, [string]$FileName)
            process {
                if ($Camera.Fail) { throw "pas d'image" }
                if ($Save) { Set-Content -LiteralPath (Join-Path $Path $FileName) -Value 'jpg'; return }
                if ($Camera.Empty) { return $null }
                [pscustomobject]@{ Bytes = [byte[]](1, 2, 3) }
            }
        }
    }
    AfterAll { Remove-Item function:Get-Snapshot -ErrorAction SilentlyContinue }

    It 'enregistre les fichiers et distingue succes, image vide, erreur et serveur bloque' {
        $tracker = New-SnapshotRecorderTracker
        $tracker.Blocked['RS-MORT'] = $true
        $items = @(
            @{ Camera = [pscustomobject]@{ Name = 'A' }; Recorder = 'RS1'; FilePath = (Join-Path $script:Root 'a.jpg') }
            @{ Camera = [pscustomobject]@{ Name = 'B'; Empty = $true }; Recorder = 'RS1'; FilePath = (Join-Path $script:Root 'b.jpg') }
            @{ Camera = [pscustomobject]@{ Name = 'C'; Fail = $true }; Recorder = 'RS1'; FilePath = (Join-Path $script:Root 'c.jpg') }
            @{ Camera = [pscustomobject]@{ Name = 'D' }; Recorder = 'RS-MORT'; FilePath = (Join-Path $script:Root 'd.jpg') }
        )
        $r = @(Invoke-ToolkitParallel -InputObject $items -ScriptBlock (Get-SnapshotWorkScript) -ThrottleLimit 1 `
            -Arguments @{ Mode = 'Bytes'; Snap = @{ Behavior = 'GetEnd'; Quality = 90 }; Tracker = $tracker })
        ($r | ForEach-Object { Get-SnapshotResultStatus $_ }) | Should -Be @('Ok', 'Empty', 'Error', 'Recorder')
        Test-Path (Join-Path $script:Root 'a.jpg') | Should -BeTrue
        Test-Path (Join-Path $script:Root 'd.jpg') | Should -BeFalse
    }
    It 'mode Save : Get-Snapshot ecrit lui-meme le fichier' {
        $items = @(@{ Camera = [pscustomobject]@{ Name = 'E' }; Recorder = ''; FileName = 'e.jpg' })
        $r = @(Invoke-ToolkitParallel -InputObject $items -ScriptBlock (Get-SnapshotWorkScript) -ThrottleLimit 1 `
            -Arguments @{ Mode = 'Save'; Folder = $script:Root; Snap = @{ Quality = 90 }; Tracker = $null })
        Get-SnapshotResultStatus $r[0] | Should -Be 'Ok'
        Test-Path (Join-Path $script:Root 'e.jpg') | Should -BeTrue
    }
}

Describe 'Get-RecordingStatsMap avec Get-CameraRecordingStats simule' {
    BeforeAll {
        $script:Cams = @(1..5 | ForEach-Object {
            [pscustomobject]@{ Id = ('0000000{0}-0000-0000-0000-000000000000' -f $_); Name = "Cam$_" } })
    }
    AfterEach { Remove-Item function:Get-CameraRecordingStats -ErrorAction SilentlyContinue }

    It 'appel groupe : une statistique par camera et par type, erreur isolee' {
        $script:Calls = 0
        function global:Get-CameraRecordingStats {
            [CmdletBinding()]
            param([guid[]]$Id, [datetime]$StartTime, [datetime]$EndTime, [string]$SequenceType)
            $script:Calls++
            foreach ($i in $Id) {
                $stats = if ("$i" -like '00000003*') { Write-Error "camera $i injoignable"; $null }
                         else { [pscustomobject]@{ SequenceCount = $(if ($SequenceType -eq 'MotionSequence') { 2 } else { 1 }); PercentRecorded = 50; TimeRecorded = [timespan]::FromHours(1) } }
                [pscustomobject]@{ DeviceId = "$i"; RecordingStats = $stats }
            }
        }
        $m = Get-RecordingStatsMap -Cameras $script:Cams -StartTime (Get-Date).AddDays(-7) -EndTime (Get-Date) -Parallelism 4
        $m.Done | Should -Be 5
        $script:Calls | Should -Be 2          # 5 cameras = 1 lot, 2 types
        $m.Rec.Count | Should -Be 4
        $m.Mot['00000001-0000-0000-0000-000000000000'].SequenceCount | Should -Be 2
        $m.RecError.ContainsKey('00000003-0000-0000-0000-000000000000') | Should -BeTrue
    }
    It 'repli camera par camera si -Id n accepte qu une seule camera' {
        function global:Get-CameraRecordingStats {
            [CmdletBinding()]
            param([guid]$Id, [datetime]$StartTime, [datetime]$EndTime, [string]$SequenceType)
            [pscustomobject]@{ DeviceId = "$Id"; RecordingStats = [pscustomobject]@{ SequenceCount = 7; PercentRecorded = 10; TimeRecorded = [timespan]::Zero } }
        }
        $m = Get-RecordingStatsMap -Cameras $script:Cams -StartTime (Get-Date).AddDays(-7) -EndTime (Get-Date) -Parallelism 1
        $m.Done | Should -Be 5
        $m.Rec.Count | Should -Be 5
        $m.Mot['00000005-0000-0000-0000-000000000000'].SequenceCount | Should -Be 7
    }
    It 's arrete entre deux lots a l annulation' {
        function global:Get-CameraRecordingStats {
            [CmdletBinding()]
            param([guid[]]$Id, [datetime]$StartTime, [datetime]$EndTime, [string]$SequenceType)
            foreach ($i in $Id) { [pscustomobject]@{ DeviceId = "$i"; RecordingStats = [pscustomobject]@{ SequenceCount = 1 } } }
        }
        $many = @(1..60 | ForEach-Object { [pscustomobject]@{ Id = [guid]::NewGuid().ToString(); Name = "C$_" } })
        $state = @{ Calls = 0 }
        $m = Get-RecordingStatsMap -Cameras $many -StartTime (Get-Date).AddDays(-7) -EndTime (Get-Date) -Parallelism 1 `
            -ReportProgress { param($d, $t) $state.Calls++ } -Cancel { $state.Calls -ge 1 }
        $m.Done | Should -Be 20               # lots de 20 : un seul lot traite
    }
}

Describe 'Get-ToolkitPlaybackInfo avec Get-PlaybackInfo simule' {
    AfterEach { Remove-Item function:Get-PlaybackInfo -ErrorAction SilentlyContinue }
    BeforeAll {
        function script:New-TestCams([int]$n) {
            @(1..$n | ForEach-Object { [pscustomobject]@{ Path = "Camera[$([guid]::NewGuid())]" } })
        }
    }
    It 'passe tous les chemins en un appel et -Parallel au-dela de 60 cameras' {
        $script:Seen = @{}
        function global:Get-PlaybackInfo {
            [CmdletBinding()]
            param([string[]]$Path, [switch]$Parallel)
            $script:Seen.Count = $Path.Count; $script:Seen.Parallel = [bool]$Parallel
            foreach ($p in $Path) { [pscustomobject]@{ Path = $p; Begin = (Get-Date).AddDays(-3); End = Get-Date } }
        }
        @(Get-ToolkitPlaybackInfo -Cameras (New-TestCams 61)).Count | Should -Be 61
        $script:Seen.Count | Should -Be 61
        $script:Seen.Parallel | Should -BeTrue
        @(Get-ToolkitPlaybackInfo -Cameras (New-TestCams 5)).Count | Should -Be 5
        $script:Seen.Parallel | Should -BeFalse
    }
    It 'garde les cameras qui repondent quand une autre echoue' {
        function global:Get-PlaybackInfo {
            [CmdletBinding()]
            param([string[]]$Path, [switch]$Parallel)
            Write-Error 'Camera not available'
            foreach ($p in ($Path | Select-Object -Skip 1)) { [pscustomobject]@{ Path = $p; Begin = Get-Date; End = Get-Date } }
        }
        $logged = [System.Collections.Generic.List[string]]::new()
        $r = @(Get-ToolkitPlaybackInfo -Cameras (New-TestCams 3) -Log { param($m) $logged.Add($m) })
        $r.Count | Should -Be 2
        $logged.Count | Should -Be 1
    }
    It 'leve une exception si aucune camera ne repond' {
        function global:Get-PlaybackInfo {
            [CmdletBinding()]
            param([string[]]$Path, [switch]$Parallel)
            Write-Error 'serveur injoignable'
        }
        { Get-ToolkitPlaybackInfo -Cameras (New-TestCams 2) } | Should -Throw
    }
}

Describe 'Pool partage (reutilise d une action a l autre)' {
    BeforeEach { $script:ToolkitSharedPool = $null; $script:PoolCreated = 0 }
    AfterEach { $script:ToolkitSharedPool = $null }
    BeforeAll {
        $script:FakeFactory = {
            param($m, $t)
            $script:PoolCreated++
            $p = [pscustomobject]@{ RunspacePoolStateInfo = [pscustomobject]@{ State = 'Opened' }; Closed = $false }
            $p | Add-Member ScriptMethod Close { $this.Closed = $true; $this.RunspacePoolStateInfo.State = 'Closed' }
            $p | Add-Member ScriptMethod Dispose { }
            $p
        }
    }
    It 'cree le pool une seule fois pour une meme configuration' {
        $a = Get-ToolkitSharedPool -Modules @('M') -ThrottleLimit 4 -Factory $script:FakeFactory
        $b = Get-ToolkitSharedPool -Modules @('M') -ThrottleLimit 4 -Factory $script:FakeFactory
        $script:PoolCreated | Should -Be 1
        $a.Fresh | Should -BeTrue
        $b.Fresh | Should -BeFalse
        [object]::ReferenceEquals($a.Pool, $b.Pool) | Should -BeTrue
    }
    It 'recree le pool si le nombre de fils change (l ancien est ferme)' {
        $a = Get-ToolkitSharedPool -Modules @('M') -ThrottleLimit 4 -Factory $script:FakeFactory
        $b = Get-ToolkitSharedPool -Modules @('M') -ThrottleLimit 2 -Factory $script:FakeFactory
        $script:PoolCreated | Should -Be 2
        $a.Pool.Closed | Should -BeTrue
        $b.Fresh | Should -BeTrue
    }
    It 'recree le pool s il a ete ferme' {
        $a = Get-ToolkitSharedPool -Modules @('M') -ThrottleLimit 4 -Factory $script:FakeFactory
        $a.Pool.Close()
        [void](Get-ToolkitSharedPool -Modules @('M') -ThrottleLimit 4 -Factory $script:FakeFactory)
        $script:PoolCreated | Should -Be 2
    }
    It 'la cle ne depend pas de l ordre des modules' {
        Get-ToolkitSharedPoolKey -Modules @('b', 'a') -ThrottleLimit 4 | Should -Be (Get-ToolkitSharedPoolKey -Modules @('a', 'b') -ThrottleLimit 4)
    }
    It 'deux appels Invoke-ToolkitParallel reels reutilisent le meme pool' {
        $script:ToolkitSharedPool = $null
        $r1 = @(Invoke-ToolkitParallel -InputObject (1..10) -ScriptBlock { param($i) $i * 2 } -ThrottleLimit 3)
        $first = $script:ToolkitSharedPool.Pool
        $r2 = @(Invoke-ToolkitParallel -InputObject (1..10) -ScriptBlock { param($i) $i * 3 } -ThrottleLimit 3)
        $r1.Count | Should -Be 10
        $r2[9].Result | Should -Be 30
        $first | Should -Not -BeNullOrEmpty
        [object]::ReferenceEquals($first, $script:ToolkitSharedPool.Pool) | Should -BeTrue
        Close-ToolkitSharedPool
    }
}

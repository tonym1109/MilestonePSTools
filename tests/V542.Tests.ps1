# Tests v5.4.2 : modules du projet des le premier lancement, minuterie de surveillance
# separee (arret force fiable), MipSdkRedist non requis.

BeforeAll {
    $script:Version = '0.0.0'
    . (Join-Path $PSScriptRoot '..\src\Lang\fr.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\Write-ActivityLog.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\BackgroundTask.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\Diagnostics.ps1')
    $script:CorePath = (Resolve-Path (Join-Path $PSScriptRoot '..\src\Core')).Path
    $script:SrcPath  = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    $script:IsWin = [System.Environment]::OSVersion.Platform -eq 'Win32NT'

    function Import-FunctionFromFile {
        # Charge seulement les fonctions demandees d'un script (sans executer le reste)
        param([string]$Path, [string[]]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $Name }, $true) |
            ForEach-Object { $_.Extent.Text }
    }
    function Get-FunctionText {
        param([string]$Path, [string]$Name)
        (Import-FunctionFromFile -Path $Path -Name $Name) -join "`n"
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'Core\Show-Launcher.ps1') -Name 'ConvertTo-LauncherErrorText')) {
        . ([scriptblock]::Create($t))
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'App.ps1') -Name 'Invoke-TaskWatchdogTick')) {
        . ([scriptblock]::Create($t))
    }
}

Describe 'Valeur parasite renvoyee par une methode .NET' {
    It 'le piege existe bien : $null ecrit dans la sortie rend le resultat "vrai"' {
        function Test-Leak { [System.Environment]::GetEnvironmentVariable('MT_NOPE_' + [guid]::NewGuid().ToString('N')); return '' }
        $r = Test-Leak
        @($r).Count | Should -Be 2
        [bool]$r | Should -BeTrue
    }
    It 'Update-UiNow ne renvoie rien' -Skip:(-not $script:IsWin) {
        Add-Type -AssemblyName WindowsBase
        . (Join-Path $script:SrcPath 'Core\UiHelpers.ps1')
        @(Update-UiNow).Count | Should -Be 0
    }
    It 'Update-UiNow ignore le resultat de Dispatcher.Invoke' {
        Get-FunctionText -Path (Join-Path $script:SrcPath 'Core\UiHelpers.ps1') -Name 'Update-UiNow' |
            Should -Match '\[void\]\[System\.Windows\.Threading\.Dispatcher\]::CurrentDispatcher\.Invoke'
    }
    It 'la boucle de decompression n''ajoute rien a la valeur de retour' {
        $f = Get-FunctionText -Path (Join-Path $script:SrcPath 'Core\Show-Launcher.ps1') -Name 'Invoke-LauncherExtraction'
        foreach ($line in ($f -split "`n" | Where-Object { $_ -match '\b(Update-UiNow|Set-LauncherRow|& \$flush)\s*$|Set-LauncherRow -Id' })) {
            $line | Should -Match '\$null = '
        }
    }
}

Describe 'ConvertTo-LauncherErrorText' {
    It 'rien, $null ou des espaces : pas d''erreur' {
        ConvertTo-LauncherErrorText @() | Should -Be ''
        ConvertTo-LauncherErrorText @($null, $null, '') | Should -Be ''
        ConvertTo-LauncherErrorText @('   ', $null) | Should -Be ''
    }
    It 'garde le vrai message' {
        ConvertTo-LauncherErrorText @($null, $null, 'Paquet REFUSE') | Should -Be 'Paquet REFUSE'
    }
}

Describe 'Avertissement du demarrage' {
    It 'le detail n''est jamais vide' {
        $script:T.LN_WarnUnknownDetail | Should -Not -BeNullOrEmpty
        (Get-Content (Join-Path $script:SrcPath 'Core\Show-Launcher.ps1') -Raw) | Should -Match "LN_WarnUnknownDetail"
    }
}

Describe 'Modules non requis (MipSdkRedist)' {
    It 'absent : pas de ligne' {
        Mock Get-Module { }
        @(Get-ToolkitModuleVersionRows).Name | Should -Not -Contain 'MipSdkRedist'
    }
    It 'present : ligne neutre "non requis", jamais en alerte' {
        $r = ConvertTo-ToolkitModuleRow -Name 'MipSdkRedist' -Version '23.2.0' -ModuleBase 'C:\Program Files\x' -Loaded $true `
            -BundledVersion '25.2.0' -Required $false
        $r.Required | Should -BeFalse
        $r.Mismatch | Should -BeFalse
        $r.DiagnosticText | Should -Match 'non requis'
        Format-ToolkitModuleRow -Row $r -Strings $script:T | Should -Match 'non requis'
    }
    It 'la fenetre A propos ne colore pas un module non requis' {
        (Get-Content (Join-Path $script:SrcPath 'Core\Show-SettingsWindow.ps1') -Raw) | Should -Match '\$row\.Required -and'
    }
}

Describe 'Minuterie de surveillance separee' {
    BeforeAll {
        $app = Get-Content (Join-Path $script:SrcPath 'App.ps1') -Raw
    }
    It 'est creee, demarree et arretee avec la minuterie principale' {
        $app | Should -Match '\$script:WatchdogTimer\.Add_Tick\(\{ Invoke-TaskWatchdogTick \}\)'
        $app | Should -Match '\$script:WatchdogTimer\.Start\(\)'
        $app | Should -Match '\$script:WatchdogTimer\.Stop\(\)'
    }
    It 'la minuterie principale ne fait plus l''arret force et n''ouvre plus de fenetre' {
        $tick = Get-FunctionText -Path (Join-Path $script:SrcPath 'App.ps1') -Name 'Update-TaskEngineTick'
        $tick | Should -Not -Match 'Invoke-ToolkitTaskWatchdog'
        $tick | Should -Not -Match 'Invoke-UiRequestForTask'
        $tick | Should -Match 'BeginInvoke'
    }
    Context 'arret force d''une tache bloquee' {
        BeforeAll {
            function Write-UILog { param($Message, $Level, [switch]$NoFile) $script:UiLines.Add("$Level $Message") }
            function Update-TaskPanel { $script:PanelUpdates++ }
            function Complete-TaskRun { param($Task, $Outcome) $script:Completed = $Outcome }
            function Invoke-TaskDispatch { $script:Dispatched++ }
            function Wait-Engine($Engine) {
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                while ($sw.Elapsed.TotalSeconds -lt 10) {
                    $r = Receive-ToolkitTaskEngine -Engine $Engine
                    if ($r) { return $r }
                    Start-Sleep -Milliseconds 20
                }
                throw 'Delai depasse'
            }
        }
        BeforeEach {
            $script:UiLines = [System.Collections.Generic.List[string]]::new()
            $script:PanelUpdates = 0; $script:Dispatched = 0; $script:Completed = $null
            $script:InWatchdogTick = $false; $script:InTaskTick = $false
            $script:UiThreadTaskRunning = $false; $script:CancelRequested = $false
            $script:TaskTickStaleSeconds = 5
            $script:Settings = @{ taskTimeoutMinutes = 0 }
            $script:TaskTimer = [pscustomobject]@{ IsEnabled = $true; Restarts = 0 }
            $script:TaskTimer | Add-Member ScriptMethod Stop { } -Force
            $script:TaskTimer | Add-Member ScriptMethod Start { $this.Restarts++ } -Force
        }
        It 'arrete de force apres le delai de grace, meme si la minuterie principale est figee' {
            $init = "param([string]`$Core) . (Join-Path `$Core 'Write-ActivityLog.ps1'); . (Join-Path `$Core 'BackgroundTask.ps1')"
            $e = Start-ToolkitTaskEngine -InitScript $init -InitParameters @{ Core = $script:CorePath } -Variables @{ ToolkitLogDirectory = $null }
            Wait-Engine $e | Out-Null
            $script:TaskEngine = $e
            $q = New-ToolkitTaskQueue
            $t = Add-ToolkitTask -Queue $q -Name 'Get-ItemState bloque' -Script { [System.Threading.Thread]::Sleep(3000) }
            Start-ToolkitEngineTask -Engine $e -Task $t
            Start-Sleep -Milliseconds 100
            # Minuterie principale figee depuis 10 s
            $script:LastTaskTickAt = [datetime]::UtcNow.AddSeconds(-10)
            $script:ToolkitTaskCancelGraceSeconds = 0
            $script:ToolkitTaskStopWaitMilliseconds = 200
            Request-ToolkitEngineCancel -Engine $e
            Start-Sleep -Milliseconds 50
            Invoke-TaskWatchdogTick
            $script:TaskTimer.Restarts | Should -Be 1          # minuterie principale relancee
            $script:Completed | Should -Not -BeNullOrEmpty
            $script:Completed.HardStopped | Should -BeTrue
            $script:Completed.Task.Name | Should -Be 'Get-ItemState bloque'
            $script:Dispatched | Should -Be 1
            ($script:UiLines -join "`n") | Should -Match 'WARN'
            $script:TaskEngine | Should -BeNullOrEmpty         # fil abandonne : nouveau moteur
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while ((Remove-RetiredToolkitEngine) -gt 0 -and $sw.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 100 }
        }
        It 'ne relance pas la minuterie en mode classique (action sur le fil de la fenetre)' {
            $script:TaskEngine = $null
            $script:UiThreadTaskRunning = $true
            $script:LastTaskTickAt = [datetime]::UtcNow.AddSeconds(-30)
            Invoke-TaskWatchdogTick
            $script:TaskTimer.Restarts | Should -Be 0
        }
        AfterAll {
            $script:ToolkitTaskCancelGraceSeconds = 15
            $script:ToolkitTaskStopWaitMilliseconds = 2000
        }
    }
}

Describe 'Fenetre de choix demandee pendant une tache (v5.4.3)' {
    It 'le code qui ouvre la fenetre est avant le premier return du tick' {
        $tick = Get-FunctionText -Path (Join-Path $script:SrcPath 'App.ps1') -Name 'Update-TaskEngineTick'
        $tick.IndexOf('BeginInvoke') | Should -BeGreaterThan 0
        $tick.IndexOf('BeginInvoke') | Should -BeLessThan $tick.IndexOf('if (-not $report) { return }')
    }
    BeforeAll {
        if ($script:IsWin) { Add-Type -AssemblyName WindowsBase }
        foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'App.ps1') -Name 'Update-TaskEngineTick')) {
            . ([scriptblock]::Create($t))
        }
        function Write-UILog { param($Message, $Level, [switch]$NoFile) }
        function Write-ToolkitErrorLog { param($ErrorRecord, $Context, $Level) throw "tick : $ErrorRecord" }
    }
    It 'est postee meme quand le tick se termine tot (tache toujours en cours)' -Skip:(-not $script:IsWin) {
        $disp = [pscustomobject]@{ Calls = [System.Collections.Generic.List[object]]::new() }
        $disp | Add-Member ScriptMethod BeginInvoke { param($p, $a) $this.Calls.Add($a) } -Force
        $script:Window = [pscustomobject]@{ Dispatcher = $disp }
        $sync = New-ToolkitTaskSync
        $sync.UiRequest = @{ Id = 1; Command = 'Show-ExportColumnSelector'; Arguments = @{} }
        # Moteur "en cours" sans fin de tache : Receive-ToolkitTaskEngine renvoie $null -> return
        $script:TaskEngine = @{ Sync = $sync; Phase = 'Running'; Task = $null; Ps = $null; Handle = $null }
        $script:InTaskTick = $false; $script:UiRequestBusy = $false; $script:UiRequestPosted = $false
        $script:PendingUiRequest = $null
        Update-TaskEngineTick
        $disp.Calls.Count | Should -Be 1
        $script:PendingUiRequest.Id | Should -Be 1
        $sync.UiRequest | Should -BeNullOrEmpty
        Update-TaskEngineTick                      # pas de double ouverture
        $disp.Calls.Count | Should -Be 1
    }
}

Describe 'Etat temps reel avec un module ancien' {
    It 'previent dans le journal si Get-ItemState ne connait pas -Timeout' {
        (Get-Content (Join-Path $script:SrcPath 'Actions\Get-DashboardData.ps1') -Raw) | Should -Match 'DB_OldItemStateModule'
        $script:T.DB_OldItemStateModule | Should -Not -BeNullOrEmpty
    }
}

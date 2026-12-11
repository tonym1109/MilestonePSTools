# Tests du journal (src/Core/Write-ActivityLog.ps1) et du diagnostic (src/Core/Diagnostics.ps1).
# Lancer :  Invoke-Pester ./tests

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\Write-ActivityLog.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\Diagnostics.ps1')
    $script:AppVersion = '9.9.9'
}

Describe 'Write-ActivityLog' {
    BeforeEach {
        $script:dir = Join-Path $TestDrive ("logs_" + [guid]::NewGuid().ToString('N'))
        $script:LogDebugEnabled = $false
    }
    It 'ecrit date complete, niveau et identifiant de session' {
        Write-ActivityLog 'bonjour' -Level 'WARN' -LogDirectory $script:dir
        $line = Get-Content (Get-ChildItem $script:dir -Filter 'MilestoneToolkit_*.log').FullName
        $line | Should -Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} \[WARN \] \[[0-9a-f]{6}\] bonjour$'
    }
    It 'indente les messages sur plusieurs lignes' {
        Write-ActivityLog "ligne1`nligne2" -LogDirectory $script:dir
        $lines = @(Get-Content (Get-ChildItem $script:dir -Filter '*.log').FullName)
        $lines.Count | Should -Be 2
        $lines[1] | Should -Match '^\s{20,}ligne2$'
    }
    It 'n''ecrit pas le niveau DEBUG si le journal detaille est desactive' {
        Write-ActivityLog 'cache' -Level 'DEBUG' -LogDirectory $script:dir
        Test-Path $script:dir | Should -BeFalse
        $script:LogDebugEnabled = $true
        Write-ActivityLog 'visible' -Level 'DEBUG' -LogDirectory $script:dir
        (Get-Content (Get-ChildItem $script:dir -Filter '*.log').FullName) | Should -Match 'visible'
    }
    It 'utilise le dossier par defaut ($script:ToolkitLogDirectory)' {
        $script:ToolkitLogDirectory = $script:dir
        try { Write-ActivityLog 'defaut' } finally { $script:ToolkitLogDirectory = $null }
        (Get-ChildItem $script:dir -Filter '*.log').Count | Should -Be 1
    }
}

Describe 'Format-ErrorDetail' {
    It 'decrit le type, le message, l''exception interne et la pile d''appels' {
        try {
            $inner = [System.IO.IOException]::new('disque absent')
            throw [System.InvalidOperationException]::new('echec export', $inner)
        }
        catch { $detail = Format-ErrorDetail $_ -Context 'Test' }
        $detail | Should -Match 'Contexte\s+: Test'
        $detail | Should -Match 'System.InvalidOperationException'
        $detail | Should -Match 'echec export'
        $detail | Should -Match 'Interne.*System.IO.IOException : disque absent'
        $detail | Should -Match 'Pile d''appels'
        $detail | Should -Match 'Diagnostics.Tests.ps1'
    }
    It 'accepte une exception .NET seule' {
        Format-ErrorDetail ([System.Exception]::new('boom')) | Should -Match 'Message\s+: boom'
    }
    It 'Write-ToolkitErrorLog ecrit le detail dans le fichier' {
        $dir = Join-Path $TestDrive 'errlog'
        $script:ToolkitLogDirectory = $dir
        try {
            try { Get-Item -LiteralPath (Join-Path $TestDrive 'inexistant') -ErrorAction Stop }
            catch { Write-ToolkitErrorLog $_ -Context 'Lecture' }
        }
        finally { $script:ToolkitLogDirectory = $null }
        $text = Get-Content (Get-ChildItem $dir -Filter '*.log').FullName -Raw
        $text | Should -Match '\[ERROR\]'
        $text | Should -Match 'Commande\s+: Get-Item'
    }
}

Describe 'Protect-DiagnosticText' {
    It 'remplace les valeurs sensibles sans tenir compte de la casse' {
        $r = Protect-DiagnosticText -Text 'Connexion a SRV-VMS01.corp.local par jdupont' `
            -Replacements @{ 'srv-vms01.corp.local' = '[SERVEUR]'; 'jdupont' = '[UTILISATEUR]' }
        $r | Should -Be 'Connexion a [SERVEUR] par [UTILISATEUR]'
    }
    It 'remplace d''abord la valeur la plus longue' {
        $r = Protect-DiagnosticText -Text 'srv01.corp.local et srv01' `
            -Replacements @{ 'srv01' = '[S]'; 'srv01.corp.local' = '[SERVEUR]' }
        $r | Should -Be '[SERVEUR] et [S]'
    }
    It 'donne un repere stable a chaque adresse IP' {
        $map = @{}
        $a = Protect-DiagnosticText -Text 'cam 10.0.0.5 puis 192.168.1.20 puis 10.0.0.5' -IpMap $map
        $a | Should -Be 'cam [IP1] puis [IP2] puis [IP1]'
        # Meme table pour un autre fichier : meme repere
        Protect-DiagnosticText -Text '192.168.1.20' -IpMap $map | Should -Be '[IP2]'
    }
    It 'ne touche pas aux numeros de version ni a localhost' {
        Protect-DiagnosticText -Text 'v5.0.0.1 et 1.2.3 et 127.0.0.1' | Should -Be 'v5.0.0.1 et 1.2.3 et 127.0.0.1'
    }
    It 'ignore les valeurs trop courtes (risque de tout remplacer)' {
        Protect-DiagnosticText -Text 'abc ab' -Replacements @{ 'ab' = '[X]' } | Should -Be 'abc ab'
    }
}

Describe 'Get-DiagnosticReplacements' {
    It 'masque le serveur, son nom court et le poste' {
        $map = Get-DiagnosticReplacements -ServerNames @('http://srv-vms01.corp.local')
        $map['http://srv-vms01.corp.local'] | Should -Be '[SERVEUR]'
        $map['srv-vms01'] | Should -Be '[SERVEUR]'
        if ([System.Environment]::MachineName.Length -ge 3) {
            $map[[System.Environment]::MachineName] | Should -Be '[POSTE]'
        }
    }
}

Describe 'Get-ToolkitEnvironmentInfo' {
    It 'decrit l''application et PowerShell' {
        $info = Get-ToolkitEnvironmentInfo -Lang 'fr'
        $info['Application'] | Should -Be 'Milestone Toolkit v9.9.9'
        $info['PowerShell'] | Should -Match '^\d+\.\d+'
        $info.Contains('Module MilestonePSTools') | Should -BeTrue
        Format-EnvironmentInfo -Info $info | Should -Match 'Application\s+: Milestone Toolkit v9.9.9'
    }
}

Describe 'New-DiagnosticPackage' {
    BeforeAll {
        $script:logDir = Join-Path $TestDrive 'Logs'
        $script:outDir = Join-Path $TestDrive 'Output'
        New-Item -ItemType Directory -Path $script:logDir -Force | Out-Null
        $today = Get-Date -Format 'yyyy-MM-dd'
        "2026-01-01 10:00:00.000 [INFO ] [abc123] Connecte a srv-vms01.corp.local (10.1.2.3) par $([System.Environment]::UserName)" |
            Set-Content (Join-Path $script:logDir "MilestoneToolkit_$today.log")
        $old = Join-Path $script:logDir 'MilestoneToolkit_2000-01-01.log'
        'ancien' | Set-Content $old
        (Get-Item $old).LastWriteTime = (Get-Date).AddDays(-40)
        'autre fichier' | Set-Content (Join-Path $script:logDir 'notes.txt')

        $script:pkg = New-DiagnosticPackage -LogDirectory $script:logDir -OutputDirectory $script:outDir `
            -Settings @{ language = 'fr'; outputDirectory = './Output' } `
            -EnvironmentInfo ([ordered]@{ Application = 'Milestone Toolkit v9.9.9' }) `
            -ServerNames @('srv-vms01.corp.local') -Notes 'Export bloque' -Days 7
        $script:extract = Join-Path $TestDrive 'extract'
        Expand-Archive -Path $script:pkg.Path -DestinationPath $script:extract
    }
    It 'cree une archive Diagnostic_*.zip dans le dossier de sortie' {
        $script:pkg.Path | Should -Match 'Diagnostic_\d{4}-\d{2}-\d{2}_\d{4}\.zip$'
        Test-Path $script:pkg.Path | Should -BeTrue
        $script:pkg.Anonymized | Should -BeTrue
    }
    It 'contient environnement, parametres et seulement les journaux recents' {
        Test-Path (Join-Path $script:extract 'environnement.txt') | Should -BeTrue
        Test-Path (Join-Path $script:extract 'parametres.json') | Should -BeTrue
        $logs = @(Get-ChildItem (Join-Path $script:extract 'journaux'))
        $logs.Count | Should -Be 1
        $script:pkg.LogFiles | Should -Be 1
        (Get-Content (Join-Path $script:extract 'environnement.txt') -Raw) | Should -Match 'Export bloque'
    }
    It 'anonymise le contenu des journaux' {
        $text = Get-Content (Get-ChildItem (Join-Path $script:extract 'journaux')).FullName -Raw
        $text | Should -Not -Match 'srv-vms01'
        $text | Should -Not -Match '10\.1\.2\.3'
        $text | Should -Match '\[SERVEUR\] \(\[IP1\]\)'
        if ([System.Environment]::UserName.Length -ge 3) {
            $text | Should -Not -Match ([regex]::Escape([System.Environment]::UserName))
        }
    }
    It 'ne modifie pas les journaux d''origine' {
        (Get-Content (Join-Path $script:logDir "MilestoneToolkit_$(Get-Date -Format 'yyyy-MM-dd').log") -Raw) |
            Should -Match 'srv-vms01'
    }
}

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
    It 'masque les adresses IPv6 completes et abregees avec un repere stable' {
        $map = @{}
        $r = Protect-DiagnosticText -Text 'cam fe80::1c2b:3ff:fe4d:5e6f%12 et 2001:0db8:85a3:0000:0000:8a2e:0370:7334 puis FE80::1C2B:3FF:FE4D:5E6F%12' -IpMap $map
        $r | Should -Be 'cam [IP1] et [IP2] puis [IP1]'
        Protect-DiagnosticText -Text 'srv [2001:db8::42]:7563' | Should -Be 'srv [[IP1]]:7563'
    }
    It 'IPv6 : ne touche ni aux heures, ni aux versions, ni au code, ni a ::1' {
        $t = '2026-01-01 10:00:00.000 [INFO ] 12:30:45 v5.0.0.1 [System.IO.File]::Add() ::1 Contexte : x'
        Protect-DiagnosticText -Text $t | Should -Be $t
    }
    It 'IPv6 et IPv4 partagent la numerotation' {
        $map = @{}
        Protect-DiagnosticText -Text '10.0.0.1 2001:db8::1' -IpMap $map | Should -Be '[IP1] [IP2]'
    }
    It 'masque les adresses MAC avec deux-points ou tirets' {
        $map = @{}
        $r = Protect-DiagnosticText -Text 'MAC 00:40:8C:A1:B2:C3, 00-40-8c-a1-b2-c3 et AA:BB:CC:DD:EE:FF' -MacMap $map
        $r | Should -Be 'MAC [MAC1], [MAC1] et [MAC2]'
    }
    It 'MAC : ne touche pas aux heures, GUID ni separateurs melanges' {
        $t = '10:00:00 1b4e28ba-2fa1-11d2-883f-0016d3cca427 00:40-8c:a1:b2:c3'
        Protect-DiagnosticText -Text $t | Should -Be $t
    }
    It 'masque le nom d hote des adresses web mais garde le chemin' {
        $map = @{}
        $r = Protect-DiagnosticText -Text 'GET https://cam-hall.corp.local:8443/onvif/device et http://CAM-HALL.corp.local/x' -HostMap $map
        $r | Should -Be 'GET https://[HOTE1]:8443/onvif/device et http://[HOTE1]/x'
        Protect-DiagnosticText -Text 'rtsp://admin:secret@cam01/stream' | Should -Be 'rtsp://[IDENTIFIANT]@[HOTE1]/stream'
    }
    It 'adresses web : IP masquee comme IP, hotes publics et reperes conserves' {
        Protect-DiagnosticText -Text 'http://10.0.0.5/axis-cgi' | Should -Be 'http://[IP1]/axis-cgi'
        Protect-DiagnosticText -Text 'https://api.github.com/repos/x et http://localhost:80' |
            Should -Be 'https://api.github.com/repos/x et http://localhost:80'
        Protect-DiagnosticText -Text 'http://srv01/' -Replacements @{ 'srv01' = '[SERVEUR]' } | Should -Be 'http://[SERVEUR]/'
    }
    It 'reste rapide avec des milliers de noms' {
        $rep = @{}
        1..3000 | ForEach-Object { $rep["Camera-$_-Hall"] = '[CAMERA]' }
        $text = (1..2000 | ForEach-Object { "ligne $_ Camera-$_-Hall ok" }) -join "`n"
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $r = Protect-DiagnosticText -Text $text -Replacements $rep
        $sw.Stop()
        $r | Should -Not -Match 'Camera-\d+-Hall'
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 10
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
    It 'masque le dernier compte et les serveurs memorises dans les parametres' {
        $settings = @{ lastUser = 'CORP\jdupont'; lastServer = 'https://vms-paris.corp.local:443'
                       recentServers = @('vms-lyon.corp.local', 'http://10.2.3.4') }
        $map = Get-DiagnosticReplacements -Settings $settings
        $map['CORP\jdupont'] | Should -Be '[UTILISATEUR]'
        $map['jdupont'] | Should -Be '[UTILISATEUR]'
        $map['vms-paris.corp.local'] | Should -Be '[SERVEUR]'
        $map['vms-paris'] | Should -Be '[SERVEUR]'
        $map['vms-lyon'] | Should -Be '[SERVEUR]'
        $map.ContainsKey('10') | Should -BeFalse
        (Get-DiagnosticReplacements -Settings @{ lastUser = 'tech@corp.local' })['tech'] | Should -Be '[UTILISATEUR]'
    }
    It 'masque les noms de serveurs d enregistrement et de cameras fournis' {
        $map = Get-DiagnosticReplacements -RecorderNames @('REC-01') -CameraNames @('Parking Nord', 'ab', '')
        $map['REC-01'] | Should -Be '[ENREGISTREUR]'
        $map['Parking Nord'] | Should -Be '[CAMERA]'
        $map.ContainsKey('ab') | Should -BeFalse
        $r = Protect-DiagnosticText -Text 'Parking Nord sur REC-01 (parking nord)' -Replacements $map
        $r | Should -Be '[CAMERA] sur [ENREGISTREUR] ([CAMERA])'
    }
}

Describe 'Get-ToolkitEnvironmentInfo' {
    It 'decrit l''application et PowerShell' {
        $info = Get-ToolkitEnvironmentInfo -Lang 'fr'
        $info['Application'] | Should -Be 'Milestone XTool v9.9.9'
        $info['PowerShell'] | Should -Match '^\d+\.\d+'
        $info.Contains('Module MilestonePSTools') | Should -BeTrue
        Format-EnvironmentInfo -Info $info | Should -Match 'Application\s+: Milestone XTool v9.9.9'
    }
}

Describe 'New-DiagnosticPackage' {
    BeforeAll {
        $script:logDir = Join-Path $TestDrive 'Logs'
        $script:outDir = Join-Path $TestDrive 'Output'
        New-Item -ItemType Directory -Path $script:logDir -Force | Out-Null
        $today = Get-Date -Format 'yyyy-MM-dd'
        ("2026-01-01 10:00:00.000 [INFO ] [abc123] Connecte a srv-vms01.corp.local (10.1.2.3) par $([System.Environment]::UserName)`n" +
         "2026-01-01 10:00:01.000 [WARN ] [abc123] Camera Quai Est (00:40:8c:a1:b2:c3, fe80::1) hors ligne v5.0.0.1") |
            Set-Content (Join-Path $script:logDir "MilestoneToolkit_$today.log")
        $old = Join-Path $script:logDir 'MilestoneToolkit_2000-01-01.log'
        'ancien' | Set-Content $old
        (Get-Item $old).LastWriteTime = (Get-Date).AddDays(-40)
        'autre fichier' | Set-Content (Join-Path $script:logDir 'notes.txt')

        $script:pkg = New-DiagnosticPackage -LogDirectory $script:logDir -OutputDirectory $script:outDir `
            -Settings @{ language = 'fr'; outputDirectory = './Output' } `
            -EnvironmentInfo ([ordered]@{ Application = 'Milestone XTool v9.9.9' }) `
            -ServerNames @('srv-vms01.corp.local') -Notes 'Export bloque' -Days 7 -CameraNames @('Quai Est')
        $script:extract = Join-Path $TestDrive 'extract'
        Expand-Archive -Path $script:pkg.Path -DestinationPath $script:extract
    }
    It 'cree une archive Diagnostic_*.zip dans le dossier de sortie' {
        $script:pkg.Path | Should -Match 'Diagnostic_\d{4}-\d{2}-\d{2}_\d{4}(_v[0-9.]+)?\.zip$'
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
        $text | Should -Match 'Camera \[CAMERA\] \(\[MAC1\], \[IP2\]\) hors ligne v5\.0\.0\.1'
        $text | Should -Match '2026-01-01 10:00:01\.000'
        if ([System.Environment]::UserName.Length -ge 3) {
            $text | Should -Not -Match ([regex]::Escape([System.Environment]::UserName))
        }
    }
    It 'ne modifie pas les journaux d''origine' {
        (Get-Content (Join-Path $script:logDir "MilestoneToolkit_$(Get-Date -Format 'yyyy-MM-dd').log") -Raw) |
            Should -Match 'srv-vms01'
    }
}

Describe 'Select-MipSdkLogFiles' {
    BeforeAll {
        $now = Get-Date
        function New-FakeFile($Name, $Length, $Age) { [pscustomobject]@{ Name = $Name; Length = $Length; LastWriteTime = $now.AddHours(-$Age) } }
    }
    It 'prend les plus recents d abord, dans la limite de taille' {
        $files = @((New-FakeFile 'a.log' 2MB 30), (New-FakeFile 'b.log' 2MB 1), (New-FakeFile 'c.log' 2MB 10))
        $r = @(Select-MipSdkLogFiles -Files $files -Since $now.AddDays(-2) -MaxBytes 5MB)
        $r.File.Name | Should -Be @('b.log', 'c.log')
        $r | ForEach-Object { $_.TailBytes | Should -Be 0 }
    }
    It 'ignore les fichiers trop anciens' {
        $files = @((New-FakeFile 'vieux.log' 10 100))
        @(Select-MipSdkLogFiles -Files $files -Since $now.AddDays(-2) -MaxBytes 5MB).Count | Should -Be 0
    }
    It 'garde la fin d un fichier recent trop gros' {
        $files = @((New-FakeFile 'gros.log' 20MB 1), (New-FakeFile 'petit.log' 1KB 2))
        $r = @(Select-MipSdkLogFiles -Files $files -Since $now.AddDays(-2) -MaxBytes 5MB)
        $r.Count | Should -Be 1
        $r[0].File.Name | Should -Be 'gros.log'
        $r[0].TailBytes | Should -Be 5MB
    }
}

Describe 'New-DiagnosticPackage avec journaux MIP SDK' {
    BeforeAll {
        $script:logDir2 = Join-Path $TestDrive 'Logs2'
        $script:mipDir  = Join-Path $TestDrive 'MIPSDK'
        New-Item -ItemType Directory -Path $script:logDir2, $script:mipDir -Force | Out-Null
        'Connexion a srv-vms01.corp.local (10.9.8.7) refusee' | Set-Content (Join-Path $script:mipDir 'MilestonePSTools20261214.log')
        $vieux = Join-Path $script:mipDir 'MilestonePSTools20200101.log'
        'ancien' | Set-Content $vieux
        (Get-Item $vieux).LastWriteTime = (Get-Date).AddDays(-30)
        'autre' | Set-Content (Join-Path $script:mipDir 'AutreProgramme.log')
        # Fichier trop gros : seule la fin est gardee
        $gros = Join-Path $script:mipDir 'MilestonePSTools_gros.log'
        (('x' * 99 + "`n") * 200 + 'DERNIERE LIGNE') | Set-Content $gros -NoNewline
        (Get-Item $gros).LastWriteTime = (Get-Date).AddDays(-1)

        $script:pkg2 = New-DiagnosticPackage -LogDirectory $script:logDir2 -OutputDirectory (Join-Path $TestDrive 'Out2') `
            -EnvironmentInfo ([ordered]@{ Application = 'Milestone XTool v9.9.9' }) -ServerNames @('srv-vms01.corp.local') `
            -MipSdkLogDirectory $script:mipDir -MipSdkMaxBytes 3000
        $script:extract2 = Join-Path $TestDrive 'extract2'
        Expand-Archive -Path $script:pkg2.Path -DestinationPath $script:extract2
    }
    It 'joint les journaux MIP SDK recents, anonymises' {
        $dir = Join-Path $script:extract2 'journaux_mipsdk'
        $names = @(Get-ChildItem $dir | ForEach-Object Name)
        $names | Should -Contain 'MilestonePSTools20261214.log'
        $names | Should -Not -Contain 'MilestonePSTools20200101.log'
        $names | Should -Not -Contain 'AutreProgramme.log'
        $text = Get-Content (Join-Path $dir 'MilestonePSTools20261214.log') -Raw
        $text | Should -Not -Match 'srv-vms01'
        $text | Should -Not -Match '10\.9\.8\.7'
    }
    It 'respecte la limite de taille (le plus recent d abord)' {
        $script:pkg2.MipSdkLogFiles | Should -Be 1
    }
    It 'ignore sans erreur un dossier MIP SDK absent' {
        $p = New-DiagnosticPackage -LogDirectory $script:logDir2 -OutputDirectory (Join-Path $TestDrive 'Out3') `
            -EnvironmentInfo ([ordered]@{ Application = 'x' }) -MipSdkLogDirectory (Join-Path $TestDrive 'absent')
        $p.MipSdkLogFiles | Should -Be 0
    }
}

Describe 'Read-SharedTextFile' {
    It 'lit seulement la fin sans ligne coupee' {
        $f = Join-Path $TestDrive 'gros.log'
        ((1..100 | ForEach-Object { "ligne $_" }) -join "`n") | Set-Content $f -NoNewline
        $t = Read-SharedTextFile -Path $f -TailBytes 30
        $t | Should -Match 'tronque'
        $t | Should -Match 'ligne 100$'
        $t | Should -Not -Match 'ligne 1\b'
    }
    It 'lit tout le fichier sans limite' {
        $f = Join-Path $TestDrive 'petit.log'
        'abc' | Set-Content $f -NoNewline
        Read-SharedTextFile -Path $f | Should -Be 'abc'
    }
}

Describe 'Format-ModuleLoadInfo' {
    It 'indique un module charge depuis le projet avec la version embarquee' {
        Format-ModuleLoadInfo -Version '25.2.61' -ModuleBase '/outil/Dependencies/MilestonePSTools/25.2.61' `
            -BundledVersion '25.2.61' -DependenciesPath '/outil/Dependencies' | Should -Be '25.2.61 (charge depuis le projet)'
    }
    It 'signale une version differente de la version embarquee' {
        Format-ModuleLoadInfo -Version '24.2.12' -ModuleBase '/pc/Modules/MilestonePSTools/24.2.12' `
            -BundledVersion '25.2.61' -DependenciesPath '/outil/Dependencies' |
            Should -Be '24.2.12 (charge depuis le PC) ; ATTENTION version embarquee 25.2.61'
    }
    It 'signale le paquet embarque non utilise meme a version egale' {
        Format-ModuleLoadInfo -Version '25.2.61' -ModuleBase '/pc/Modules/MilestonePSTools/25.2.61' `
            -BundledVersion '25.2.61' -DependenciesPath '/outil/Dependencies' | Should -Match 'non utilise'
    }
}

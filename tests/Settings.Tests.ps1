# Tests du service de parametres (src/Core/Settings.ps1).
# Lancer :  Invoke-Pester ./tests

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\Settings.ps1')
}

Describe 'Get-DefaultSettings' {
    It 'retourne un nouvel objet a chaque appel (pas de partage accidentel)' {
        $a = Get-DefaultSettings
        $b = Get-DefaultSettings
        $a.dashboard.licenseWarningDays = 999
        $b.dashboard.licenseWarningDays | Should -Be 30
    }
}

Describe 'Test-ToolkitSettings' {
    It 'corrige une qualite hors limites' {
        (Test-ToolkitSettings @{ snapshotQuality = 500 }).snapshotQuality | Should -Be 100
        (Test-ToolkitSettings @{ snapshotQuality = -3 }).snapshotQuality  | Should -Be 1
        (Test-ToolkitSettings @{ snapshotQuality = 'abc' }).snapshotQuality | Should -Be 95
    }
    It 'rejette une langue inconnue' {
        (Test-ToolkitSettings @{ language = 'de' }).language | Should -BeNullOrEmpty
        (Test-ToolkitSettings @{ language = 'en' }).language | Should -Be 'en'
    }
    It 'rejette un separateur CSV non autorise' {
        (Test-ToolkitSettings @{ csvDelimiter = 'X' }).csvDelimiter | Should -Be ';'
        (Test-ToolkitSettings @{ csvDelimiter = ',' }).csvDelimiter | Should -Be ','
    }
    It 'accepte les booleens ecrits en texte' {
        (Test-ToolkitSettings @{ simulationMode = 'true' }).simulationMode | Should -BeTrue
        (Test-ToolkitSettings @{ simulationMode = 'n/importe' }).simulationMode | Should -BeFalse
    }
    It 'ignore les cles inconnues' {
        (Test-ToolkitSettings @{ cleInconnue = 1 }).Contains('cleInconnue') | Should -BeFalse
    }
    It 'complete un sous-objet partiel avec les valeurs par defaut' {
        $s = Test-ToolkitSettings @{ dashboard = @{ licenseWarningDays = 60 } }
        $s.dashboard.licenseWarningDays | Should -Be 60
        $s.dashboard.refreshOnStart     | Should -BeFalse
    }
    It 'n analyse plus le parc automatiquement par defaut' {
        (Get-DefaultSettings).dashboard.refreshOnStart | Should -BeFalse
        (Test-ToolkitSettings @{ dashboard = @{ refreshOnStart = 'true' } }).dashboard.refreshOnStart | Should -BeTrue
    }
    It 'active les taches en arriere-plan par defaut et accepte de les desactiver' {
        (Get-DefaultSettings).backgroundTasks | Should -BeTrue
        (Test-ToolkitSettings @{ backgroundTasks = 'false' }).backgroundTasks | Should -BeFalse
        (Test-ToolkitSettings @{ backgroundTasks = 'n/importe' }).backgroundTasks | Should -BeTrue
    }
    It 'borne le delai maximal des taches (0 = illimite)' {
        (Get-DefaultSettings).taskTimeoutMinutes | Should -Be 60
        (Test-ToolkitSettings @{ taskTimeoutMinutes = 0 }).taskTimeoutMinutes | Should -Be 0
        (Test-ToolkitSettings @{ taskTimeoutMinutes = '15' }).taskTimeoutMinutes | Should -Be 15
        (Test-ToolkitSettings @{ taskTimeoutMinutes = -5 }).taskTimeoutMinutes | Should -Be 0
        (Test-ToolkitSettings @{ taskTimeoutMinutes = 99999 }).taskTimeoutMinutes | Should -Be 1440
        (Test-ToolkitSettings @{ taskTimeoutMinutes = 'abc' }).taskTimeoutMinutes | Should -Be 60
    }
    It 'borne le nombre de cameras traitees en meme temps (1 a 16)' {
        (Get-DefaultSettings).parallelism | Should -Be 4
        (Test-ToolkitSettings @{ parallelism = '8' }).parallelism | Should -Be 8
        (Test-ToolkitSettings @{ parallelism = 0 }).parallelism | Should -Be 1
        (Test-ToolkitSettings @{ parallelism = 99 }).parallelism | Should -Be 16
        (Test-ToolkitSettings @{ parallelism = 'abc' }).parallelism | Should -Be 4
    }
    It 'borne la retention exigee (0 = retention configuree, 0 a 3650)' {
        (Get-DefaultSettings).retentionRequiredDays | Should -Be 0
        (Test-ToolkitSettings @{ retentionRequiredDays = '30' }).retentionRequiredDays | Should -Be 30
        (Test-ToolkitSettings @{ retentionRequiredDays = -3 }).retentionRequiredDays | Should -Be 0
        (Test-ToolkitSettings @{ retentionRequiredDays = 99999 }).retentionRequiredDays | Should -Be 3650
        (Test-ToolkitSettings @{ retentionRequiredDays = 'abc' }).retentionRequiredDays | Should -Be 0
    }
    It 'tronque un nom de societe trop long' {
        (Test-ToolkitSettings @{ branding = @{ companyName = ('x' * 100) } }).branding.companyName.Length | Should -Be 60
    }
}

Describe 'Lecture / ecriture / migration' {
    BeforeEach {
        $script:root = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:root | Out-Null
    }
    AfterEach { Remove-Item $script:root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'retourne les valeurs par defaut sans fichier' {
        $s = Read-ToolkitSettings -AppRoot $script:root
        $s.outputDirectory | Should -Be './Output'
        $s.language        | Should -BeNullOrEmpty
    }
    It 'sauvegarde puis relit les memes valeurs' {
        $s = Get-DefaultSettings
        $s.language = 'en'; $s.snapshotQuality = 80; $s.branding.companyName = 'ACME'
        Save-ToolkitSettings -AppRoot $script:root -Settings $s | Out-Null
        $r = Read-ToolkitSettings -AppRoot $script:root
        $r.language | Should -Be 'en'
        $r.snapshotQuality | Should -Be 80
        $r.branding.companyName | Should -Be 'ACME'
    }
    It 'migre un ancien config.json et le copie dans UserData' {
        '{ "outputDirectory": "D:/Rapports", "snapshotQuality": 70, "language": "en", "autoUpdate": { "enabled": false, "repo": "x/y" } }' |
            Set-Content (Join-Path $script:root 'config.json')
        $s = Read-ToolkitSettings -AppRoot $script:root
        $s.outputDirectory    | Should -Be 'D:/Rapports'
        $s.snapshotQuality    | Should -Be 70
        $s.autoUpdate.enabled | Should -BeFalse
        Test-Path (Get-SettingsPath -AppRoot $script:root) | Should -BeTrue
    }
    It 'survit a un fichier JSON corrompu' {
        New-Item -ItemType Directory -Path (Get-UserDataPath -AppRoot $script:root) | Out-Null
        '{ ceci n est pas du json' | Set-Content (Get-SettingsPath -AppRoot $script:root)
        { Read-ToolkitSettings -AppRoot $script:root } | Should -Not -Throw
        (Read-ToolkitSettings -AppRoot $script:root).snapshotQuality | Should -Be 95
    }
}

Describe 'New-OutputFilePath' {
    It 'ajoute la date et l heure quand -Timestamp est demande' {
        $dir = [System.IO.Path]::GetTempPath()
        $p = New-OutputFilePath -Directory $dir -FileName 'Etat.csv' -Timestamp -Now ([datetime]'2026-12-11 14:30')
        [System.IO.Path]::GetFileName($p) | Should -Be 'Etat_2026-12-11_1430.csv'
    }
    It 'garde le nom tel quel sinon' {
        $p = New-OutputFilePath -Directory ([System.IO.Path]::GetTempPath()) -FileName 'Etat.csv'
        [System.IO.Path]::GetFileName($p) | Should -Be 'Etat.csv'
    }
}

Describe 'Reglages de connexion (demarrage)' {
    It 'a des valeurs par defaut sures' {
        $s = Get-DefaultSettings
        $s.autoConnect | Should -BeFalse
        $s.authMode    | Should -Be 'windows'
        @($s.recentServers).Count | Should -Be 0
        $s.lastServer  | Should -Be ''
    }
    It 'migre autoLogin vers autoConnect' {
        (Test-ToolkitSettings @{ autoLogin = $true }).autoConnect | Should -BeTrue
        (Test-ToolkitSettings @{ autoLogin = $true; autoConnect = $false }).autoConnect | Should -BeFalse
    }
    It 'rejette un mode d authentification inconnu' {
        (Test-ToolkitSettings @{ authMode = 'ntlm' }).authMode  | Should -Be 'windows'
        (Test-ToolkitSettings @{ authMode = 'basic' }).authMode | Should -Be 'basic'
    }
    It 'nettoie la liste des serveurs recents (vides, doublons, limite de 10)' {
        $in = @('a', ' ', 'A', 'b') + (1..20 | ForEach-Object { "srv$_" })
        $r = (Test-ToolkitSettings @{ recentServers = $in }).recentServers
        @($r).Count | Should -Be 10
        $r[0] | Should -Be 'a'
        $r[1] | Should -Be 'b'
    }
    It 'accepte un serveur recent ecrit comme simple texte' {
        @((Test-ToolkitSettings @{ recentServers = 'srv01' }).recentServers) | Should -Be @('srv01')
    }
    It 'conserve serveurs et utilisateur apres sauvegarde / lecture' {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_" + [guid]::NewGuid().ToString('N'))
        try {
            $s = Get-DefaultSettings
            $s.recentServers = @('srv01'); $s.lastServer = 'srv01'; $s.lastUser = 'DOM\tech'; $s.authMode = 'basic'
            Save-ToolkitSettings -AppRoot $root -Settings $s | Out-Null
            $r = Read-ToolkitSettings -AppRoot $root
            @($r.recentServers) | Should -Be @('srv01')
            $r.lastServer | Should -Be 'srv01'
            $r.lastUser   | Should -Be 'DOM\tech'
            $r.authMode   | Should -Be 'basic'
            # Jamais de mot de passe dans le fichier
            (Get-Content (Get-SettingsPath -AppRoot $root) -Raw) | Should -Not -Match -RegularExpression '(?i)password|motdepasse'
        }
        finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Add-RecentServer' {
    It 'place le serveur en tete' {
        Add-RecentServer -Recent @('a', 'b') -Server 'c' | Should -Be @('c', 'a', 'b')
    }
    It 'deduplique sans tenir compte de la casse (le plus recent gagne)' {
        $r = Add-RecentServer -Recent @('Srv01', 'b') -Server 'srv01'
        $r | Should -Be @('srv01', 'b')
    }
    It 'limite a 10 elements' {
        $r = Add-RecentServer -Recent (1..10 | ForEach-Object { "s$_" }) -Server 'nouveau'
        @($r).Count | Should -Be 10
        $r[0]  | Should -Be 'nouveau'
        $r[-1] | Should -Be 's9'
    }
    It 'ignore un serveur vide et gere une liste vide' {
        @(Add-RecentServer -Recent @('a') -Server '  ') | Should -Be @('a')
        @(Add-RecentServer -Recent @() -Server 'a')     | Should -Be @('a')
        @(Add-RecentServer -Recent $null -Server 'a')   | Should -Be @('a')
    }
}

Describe 'ConvertTo-ServerUri' {
    It 'ajoute http:// a un nom court' {
        ConvertTo-ServerUri 'srv01' | Should -Be 'http://srv01'
        ConvertTo-ServerUri ' srv01.exemple.local ' | Should -Be 'http://srv01.exemple.local'
    }
    It 'conserve http et https et retire le / final' {
        ConvertTo-ServerUri 'https://srv01/' | Should -Be 'https://srv01'
        ConvertTo-ServerUri 'http://srv01:8080' | Should -Be 'http://srv01:8080'
    }
    It 'accepte un nom avec port et une adresse IP' {
        ConvertTo-ServerUri 'srv01:81' | Should -Be 'http://srv01:81'
        ConvertTo-ServerUri '192.168.1.10' | Should -Be 'http://192.168.1.10'
    }
    It 'refuse vide, espaces internes et autres schemas' {
        ConvertTo-ServerUri '' | Should -BeNullOrEmpty
        ConvertTo-ServerUri '   ' | Should -BeNullOrEmpty
        ConvertTo-ServerUri 'srv 01' | Should -BeNullOrEmpty
        ConvertTo-ServerUri 'ftp://srv01' | Should -BeNullOrEmpty
    }
}

Describe 'Resolve-DefaultLanguage' {
    It 'choisit le francais pour une culture fr-*, sinon l anglais' {
        Resolve-DefaultLanguage -CultureName 'fr-FR' | Should -Be 'fr'
        Resolve-DefaultLanguage -CultureName 'fr-CA' | Should -Be 'fr'
        Resolve-DefaultLanguage -CultureName 'en-US' | Should -Be 'en'
        Resolve-DefaultLanguage -CultureName 'de-DE' | Should -Be 'en'
        Resolve-DefaultLanguage -CultureName ''      | Should -Be 'en'
    }
}

Describe 'Position de la fenetre principale' {
    It 'n a aucune position memorisee par defaut' {
        $d = Get-DefaultSettings
        $d.window.width | Should -Be 0
        $d.window.lastPage | Should -Be 'Home'
        $d.window.maximized | Should -BeFalse
    }
    It 'conserve une position valide (y compris un ecran a gauche du principal)' {
        $s = Test-ToolkitSettings @{ window = @{ left = -1500; top = 40; width = 1200; height = 760; maximized = 'true'; lastPage = 'Cameras' } }
        $s.window.left | Should -Be -1500
        $s.window.width | Should -Be 1200
        $s.window.maximized | Should -BeTrue
        $s.window.lastPage | Should -Be 'Cameras'
    }
    It 'oublie une taille trop petite ou illisible' {
        (Test-ToolkitSettings @{ window = @{ width = 50; height = 900 } }).window.width | Should -Be 0
        (Test-ToolkitSettings @{ window = @{ width = 'abc'; height = 900 } }).window.height | Should -Be 0
    }
    It 'remplace une page inconnue par l accueil et normalise la casse' {
        (Test-ToolkitSettings @{ window = @{ lastPage = 'Pirate' } }).window.lastPage | Should -Be 'Home'
        (Test-ToolkitSettings @{ window = @{ lastPage = 'journal' } }).window.lastPage | Should -Be 'Journal'
    }
}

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

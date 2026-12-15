# Tests de la vue Cameras (fonctions pures).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\CameraView.ps1')
    $script:Data = [pscustomobject]@{
        Cameras = @(
            [pscustomobject]@{ Id = 'A1'; Name = 'Quai 3 PTZ';  Enabled = $true;  Model = 'AXIS Q6075'; RecordingServer = 'REC-01'; Address = '10.0.0.31' }
            [pscustomobject]@{ Id = 'B2'; Name = 'Hall';        Enabled = $true;  Model = 'Bosch FLEX'; RecordingServer = 'REC-02'; Address = '10.0.0.40' }
            [pscustomobject]@{ Id = 'C3'; Name = 'Atelier';     Enabled = $false; Model = 'Hanwha';     RecordingServer = 'REC-02'; Address = '10.0.0.50' }
            [pscustomobject]@{ Id = 'D4'; Name = 'Sans etat';   Enabled = $true }
        )
        States = @(
            [pscustomobject]@{ Id = 'a1'; State = 'NotResponding' }
            [pscustomobject]@{ Id = 'B2'; State = 'Responding' }
        )
        Retention = @(
            [pscustomobject]@{ Id = 'B2'; Begin = [datetime]'2026-01-01'; End = [datetime]'2026-01-31' }
        )
    }
    $script:Strings = @{ CV_StateOffline = 'Hors ligne'; CV_StateOnline = 'En ligne' }
}

Describe 'Get-CameraViewRows' {
    BeforeAll { $script:Rows = Get-CameraViewRows -Data $script:Data -Strings $script:Strings }

    It 'produit une ligne par camera' { $script:Rows.Count | Should -Be 4 }
    It 'classe les etats (casse des Id ignoree)' {
        ($script:Rows | Where-Object Name -eq 'Quai 3 PTZ').StateKey | Should -Be 'Offline'
        ($script:Rows | Where-Object Name -eq 'Hall').StateKey       | Should -Be 'Online'
        ($script:Rows | Where-Object Name -eq 'Atelier').StateKey    | Should -Be 'Disabled'
        ($script:Rows | Where-Object Name -eq 'Sans etat').StateKey  | Should -Be 'Unknown'
    }
    It 'trie les cameras hors ligne en premier' { $script:Rows[0].Name | Should -Be 'Quai 3 PTZ' }
    It 'utilise les textes de langue, sinon la cle' {
        ($script:Rows | Where-Object Name -eq 'Hall').StateText | Should -Be 'En ligne'
        ($script:Rows | Where-Object Name -eq 'Atelier').StateText | Should -Be 'Disabled'
    }
    It 'calcule la retention en jours quand elle est disponible' {
        $h = $script:Rows | Where-Object Name -eq 'Hall'
        $h.RetentionDays | Should -Be 30
        $h.RetentionText | Should -Be '30 j'
        ($script:Rows | Where-Object Name -eq 'Quai 3 PTZ').RetentionText | Should -Be '-'
    }
    It 'tolere les champs facultatifs absents' {
        $d = $script:Rows | Where-Object Name -eq 'Sans etat'
        $d.Model | Should -Be ''
        $d.Server | Should -Be ''
    }
    It 'accepte des donnees vides ou sans retention' {
        @(Get-CameraViewRows -Data ([pscustomobject]@{ Cameras = @(); States = @(); Retention = $null })).Count | Should -Be 0
        @(Get-CameraViewRows -Data ([pscustomobject]@{ Cameras = $null })).Count | Should -Be 0
    }
}

Describe 'Select-CameraViewRows et Get-CameraViewCounts' {
    BeforeAll { $script:Rows = Get-CameraViewRows -Data $script:Data -Strings $script:Strings }

    It 'sans filtre, retourne les cameras actives (pas les desactivees)' {
        $r = @(Select-CameraViewRows -Rows $script:Rows)
        $r.Count | Should -Be 3
        $r.Name | Should -Not -Contain 'Atelier'
    }
    It 'filtre les cameras hors ligne' {
        @(Select-CameraViewRows -Rows $script:Rows -Filter Offline).Name | Should -Be @('Quai 3 PTZ')
    }
    It 'filtre les cameras desactivees' {
        @(Select-CameraViewRows -Rows $script:Rows -Filter Disabled).Name | Should -Be @('Atelier')
    }
    It 'recherche dans le nom, le modele, l IP et le serveur sans tenir compte de la casse' {
        @(Select-CameraViewRows -Rows $script:Rows -Text 'hall').Count | Should -Be 1
        @(Select-CameraViewRows -Rows $script:Rows -Text 'axis').Count | Should -Be 1
        @(Select-CameraViewRows -Rows $script:Rows -Text '10.0.0.4').Count | Should -Be 1
        @(Select-CameraViewRows -Rows $script:Rows -Filter Disabled -Text '10.0.0.5').Count | Should -Be 1
        @(Select-CameraViewRows -Rows $script:Rows -Text 'rec-02').Count | Should -Be 1
        @(Select-CameraViewRows -Rows $script:Rows -Filter Disabled -Text 'rec-02').Count | Should -Be 1
    }
    It 'combine filtre et recherche' {
        @(Select-CameraViewRows -Rows $script:Rows -Filter Offline -Text 'hall').Count | Should -Be 0
    }
    It 'accepte une liste vide ou nulle' {
        @(Select-CameraViewRows -Rows $null).Count | Should -Be 0
        @(Select-CameraViewRows -Rows @()).Count | Should -Be 0
    }
    It 'compte les cameras' {
        $c = Get-CameraViewCounts -Rows $script:Rows
        $c.All | Should -Be 3
        $c.Offline | Should -Be 1
        $c.Disabled | Should -Be 1
    }
    It 'fonctionne avec des objets Milestone fictifs (proprietes en plus)' {
        $mock = [pscustomobject]@{ Cameras = @([pscustomobject]@{ Id = [guid]::NewGuid(); Name = 'X'; Enabled = $true; Path = 'Camera[x]' }); States = @() }
        (Get-CameraViewRows -Data $mock)[0].StateKey | Should -Be 'Unknown'
    }
}

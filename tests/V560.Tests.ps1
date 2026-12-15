# Tests v5.6.0 : rapports HTML livrables (formats au choix), etat lu sur le serveur
# d'enregistrement, filtres En ligne / Inconnu, vue Peripheriques, groupes par modele.

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\Settings.ps1')
    . (Join-Path $script:SrcPath 'Core\HealthSummary.ps1')
    . (Join-Path $script:SrcPath 'Core\CameraView.ps1')
    . (Join-Path $script:SrcPath 'Core\HtmlReport.ps1')
    function Import-FunctionFromFile {
        param([string]$Path, [string[]]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $Name }, $true) |
            ForEach-Object { $_.Extent.Text }
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'Actions\Set-CameraGroupByModel.ps1') -Name 'ConvertTo-DeviceGroupName', 'Find-DeviceGroupByName')) {
        . ([scriptblock]::Create($t))
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'Actions\Get-DashboardData.ps1') -Name 'ConvertTo-DashboardRecorderState', 'Get-DashboardMissingStateCameras')) {
        . ([scriptblock]::Create($t))
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'Actions\Export-HardwareReport.ps1') -Name 'ConvertTo-InventoryHtml')) {
        . ([scriptblock]::Create($t))
    }
    function Write-ActivityLog { param($Message, $Level) }

    # Parc fictif : 1 peripherique a 2 cameras (1 en ligne, 1 hors ligne), 1 a 1 camera
    # absente de l'Event Server (lue sur le serveur d'enregistrement), 1 a 1 camera inconnue,
    # 1 peripherique desactive.
    $script:Data = [pscustomobject]@{
        Cameras = @(
            [pscustomobject]@{ Id = 'C1'; Name = 'Entree'; Enabled = $true; HardwareId = 'H1'; RecordingServerId = 'R1'; Model = 'M1'; Address = '10.0.0.1'; RecordingServer = 'RS1' }
            [pscustomobject]@{ Id = 'C2'; Name = 'Parking'; Enabled = $true; HardwareId = 'H1'; RecordingServerId = 'R1'; Model = 'M1'; Address = '10.0.0.1'; RecordingServer = 'RS1' }
            [pscustomobject]@{ Id = 'C3'; Name = 'Quai'; Enabled = $true; HardwareId = 'H2'; RecordingServerId = 'R1'; Model = 'M2'; Address = '10.0.0.2'; RecordingServer = 'RS1' }
            [pscustomobject]@{ Id = 'C4'; Name = 'Toit'; Enabled = $true; HardwareId = 'H3'; RecordingServerId = 'R2'; Model = 'M2'; Address = '10.0.0.3'; RecordingServer = 'RS2' }
            [pscustomobject]@{ Id = 'C5'; Name = 'Stock'; Enabled = $false; HardwareId = 'H4'; RecordingServerId = 'R2'; Model = 'M3'; Address = '10.0.0.4'; RecordingServer = 'RS2' }
        )
        Hardware = @(
            [pscustomobject]@{ Id = 'H1'; Name = 'Encodeur A'; Enabled = $true; Model = 'M1'; Address = '10.0.0.1'; Server = 'RS1'; Mac = 'AA' }
            [pscustomobject]@{ Id = 'H2'; Name = 'Cam Quai'; Enabled = $true; Model = 'M2'; Address = '10.0.0.2'; Server = 'RS1'; Mac = '' }
            [pscustomobject]@{ Id = 'H3'; Name = 'Cam Toit'; Enabled = $true; Model = 'M2'; Address = '10.0.0.3'; Server = 'RS2'; Mac = '' }
            [pscustomobject]@{ Id = 'H4'; Name = 'Cam Stock'; Enabled = $false; Model = 'M3'; Address = '10.0.0.4'; Server = 'RS2'; Mac = '' }
        )
        States = @(
            [pscustomobject]@{ Id = 'c1'; State = 'Responding'; Source = 'EventServer' }
            [pscustomobject]@{ Id = 'c2'; State = 'NotResponding'; Source = 'EventServer' }
            [pscustomobject]@{ Id = 'c3'; State = 'Responding'; Source = 'Recorder'; Recording = $false }
        )
        RecordingServers = @(); Licenses = @(); LicenseDetails = @(); Retention = $null; Errors = @()
    }
}

Describe 'Groupes par modele : nom du groupe' {
    It 'retire les espaces en trop et remplace les separateurs de chemin' {
        ConvertTo-DeviceGroupName -Model '  AXIS  P3245/LV ' | Should -Be 'AXIS P3245-LV'
    }
    It 'modele vide : nom de repli' {
        ConvertTo-DeviceGroupName -Model '  ' -Fallback 'Inconnu' | Should -Be 'Inconnu'
    }
    It 'retrouve un groupe dont le nom contient [ ] (ignore par -like)' {
        $groups = @([pscustomobject]@{ Name = 'DS-2CD[2]' }, [pscustomobject]@{ Name = 'Autre' })
        (Find-DeviceGroupByName -Groups $groups -Name 'ds-2cd[2]').Name | Should -Be 'DS-2CD[2]'
    }
    It 'ne confond pas un nom avec un motif' {
        $groups = @([pscustomobject]@{ Name = 'AXIS M1' })
        Find-DeviceGroupByName -Groups $groups -Name 'AXIS*' | Should -BeNullOrEmpty
    }
}

Describe 'Etat lu sur le serveur d enregistrement' {
    It 'categorie -> etat Event Server equivalent' {
        ConvertTo-DashboardRecorderState 'Ok' | Should -Be 'Responding'
        ConvertTo-DashboardRecorderState 'StorageIssue' | Should -Be 'Responding'
        ConvertTo-DashboardRecorderState 'NoConnection' | Should -Be 'NotResponding'
        ConvertTo-DashboardRecorderState 'NotStarted' | Should -BeNullOrEmpty
    }
    It 'cameras actives sans etat, groupees par serveur' {
        $m = Get-DashboardMissingStateCameras -Data $script:Data
        @($m.Keys) | Should -Be @('r2')
        @($m['r2'] | ForEach-Object Name) | Should -Be @('Toit')
    }
}

Describe 'Points d attention : cameras inconnues ou lues sur le serveur' {
    BeforeAll { $script:Sum = Get-HealthSummary -Data $script:Data }
    It 'une seule alerte pour les cameras inconnues, avec le filtre Unknown' {
        $i = @($script:Sum.Issues | Where-Object MessageKey -eq 'HS_CamUnknown')
        $i.Count | Should -Be 1
        $i[0].Severity | Should -Be 'Warning'
        $i[0].Filter | Should -Be 'Unknown'
        $i[0].Subject | Should -Be 'Toit'
    }
    It 'information pour les cameras absentes de l Event Server (et qui n enregistrent pas)' {
        $i = @($script:Sum.Issues | Where-Object MessageKey -eq 'HS_CamFromRecorder')
        $i.Count | Should -Be 1
        $i[0].Args | Should -Be @(1, 1)
    }
    It 'camera lue sur le serveur comptee en ligne' {
        $script:Sum.Cameras.Online | Should -Be 2
        $script:Sum.Cameras.Unknown | Should -Be 1
    }
    It 'les nouveaux messages et conseils existent en francais et en anglais' {
        foreach ($k in 'HS_CamUnknown', 'HS_CamFromRecorder', 'HS_Advice_CamUnknown', 'HS_Advice_CamFromRecorder') {
            $script:T[$k] | Should -Not -BeNullOrEmpty
        }
    }
    It 'liste de noms abregee' {
        Format-HealthNameList -Names @('a', 'b', 'c', 'd', 'e') | Should -Be 'a, b, c (+2)'
    }
}

Describe 'Page Cameras : filtres En ligne / Inconnu / serveur' {
    BeforeAll { $script:Rows = @(Get-CameraViewRows -Data $script:Data -Strings $script:T) }
    It 'compteurs' {
        $c = Get-CameraViewCounts -Rows $script:Rows
        $c.All | Should -Be 4; $c.Online | Should -Be 2; $c.Offline | Should -Be 1; $c.Unknown | Should -Be 1; $c.Disabled | Should -Be 1
    }
    It 'filtre En ligne' { @(Select-CameraViewRows -Rows $script:Rows -Filter Online | ForEach-Object Name) | Should -Be @('Entree', 'Quai') }
    It 'filtre Inconnu' { @(Select-CameraViewRows -Rows $script:Rows -Filter Unknown | ForEach-Object Name) | Should -Be @('Toit') }
    It 'filtre Recorder (lien du point d attention)' {
        $r = @(Select-CameraViewRows -Rows $script:Rows -Filter Recorder)
        $r.Name | Should -Be 'Quai'
        $r.RecordingNow | Should -BeFalse
    }
}

Describe 'Vue Peripheriques' {
    BeforeAll {
        $script:Cams = @(Get-CameraViewRows -Data $script:Data -Strings $script:T)
        $script:Dev = @(Get-DeviceViewRows -Data $script:Data -CameraRows $script:Cams -Strings $script:T)
    }
    It 'etat agrege d apres les cameras' {
        Get-DeviceStateKey -Enabled $true -CameraStates @('Online', 'Offline') | Should -Be 'Partial'
        Get-DeviceStateKey -Enabled $true -CameraStates @('Offline') | Should -Be 'Offline'
        Get-DeviceStateKey -Enabled $true -CameraStates @('Online', 'Unknown') | Should -Be 'Unknown'
        Get-DeviceStateKey -Enabled $true -CameraStates @('Disabled') | Should -Be 'NoCamera'
        Get-DeviceStateKey -Enabled $false -CameraStates @('Online') | Should -Be 'Disabled'
    }
    It 'une ligne par peripherique, problemes en tete, cameras rattachees' {
        $script:Dev.Count | Should -Be 4
        $script:Dev[0].Name | Should -Be 'Encodeur A'
        $script:Dev[0].StateKey | Should -Be 'Partial'
        $script:Dev[0].StateText | Should -Be $script:T.DV_StatePartial
        $script:Dev[0].CamerasText | Should -Be 'Entree, Parking'
    }
    It 'filtre Hors ligne inclut les partiels ; recherche par nom de camera' {
        @(Select-DeviceViewRows -Rows $script:Dev -Filter Offline).Name | Should -Be 'Encodeur A'
        @(Select-DeviceViewRows -Rows $script:Dev -Text 'parking').Name | Should -Be 'Encodeur A'
        (Get-DeviceViewCounts -Rows $script:Dev).Disabled | Should -Be 1
    }
    It 'export de la liste' {
        $r = @(ConvertTo-DeviceExportRows -Rows $script:Dev -Strings $script:T)
        $r[0].($script:T.DV_CameraNames) | Should -Be 'Entree, Parking'
    }
    It 'Boitier n apparait plus dans les textes francais' {
        ($script:T.Values -join ' ') | Should -Not -MatchExactly 'Boîtier'
    }
}

Describe 'Rapports HTML' {
    It 'formats : HTML seul par defaut, jamais aucun' {
        $f = Get-ToolkitReportFormats -Config @{}
        $f.Html | Should -BeTrue; $f.Xlsx | Should -BeFalse; $f.Csv | Should -BeFalse
        (Get-ToolkitReportFormats -Config @{ reportHtml = $false; reportXlsx = $false; reportCsv = $false }).Html | Should -BeTrue
        (Get-ToolkitReportFormats -Config @{ reportHtml = $false; reportXlsx = $true }).Html | Should -BeFalse
    }
    It 'parametres : section reports avec HTML coche par defaut, aucun coche => HTML' {
        $d = Get-DefaultSettings
        $d.reports.html | Should -BeTrue
        $d.reports.xlsx | Should -BeFalse
        $s = Get-DefaultSettings; $s.reports.html = $false
        (Test-ToolkitSettings -Settings $s).reports.html | Should -BeTrue
    }
    It 'echappe les donnees, colore les lignes par gravite, inclut tri et recherche' {
        $rows = @([pscustomobject]@{ Nom = '<b>x</b>'; Etat = 'KO' }, [pscustomobject]@{ Nom = 'y'; Etat = 'OK' })
        $html = New-ToolkitHtmlReport -Title 'Essai' -Sections @([pscustomobject]@{ Title = 'S'; Rows = $rows; Severity = @('error', ''); Note = '' }) -Strings $script:T -CompanyName 'ACME' -ServerName 'srv'
        $html | Should -Match '&lt;b&gt;x&lt;/b&gt;'
        $html | Should -Not -Match '<b>x</b>'
        $html | Should -Match '<tr class="error">'
        $html | Should -Match 'id="q"'
        $html | Should -Match 'ACME'
        $html | Should -Match ([regex]::Escape($script:T.HR_OnlyIssues))
    }
    It 'cartes de synthese par defaut' {
        $k = @(Get-ToolkitReportSummary -Sections @([pscustomobject]@{ Rows = @(1, 2, 3); Severity = @('error', 'warn', '') }) -Strings $script:T)
        $k[0].Value | Should -Be '3'; $k[1].Value | Should -Be '1'; $k[1].Tone | Should -Be 'error'; $k[2].Tone | Should -Be 'warn'
    }
    It 'image : une valeur data:image est affichee, sans caractere dangereux' {
        $t = ConvertTo-ToolkitHtmlTable -Rows @([pscustomobject]@{ Img = 'data:image/png;base64,AAA"onerror=x' })
        $t | Should -Match '<img src="data:image/png;base64,AAAonerror=x"'
        $t | Should -Not -Match '"onerror'
    }
    It 'plusieurs sections a plat avec la colonne Section' {
        $r = @(ConvertTo-ToolkitSectionRows -Sections @(
            [pscustomobject]@{ Title = 'A'; Rows = @([pscustomobject]@{ X = 1 }) },
            [pscustomobject]@{ Title = 'B'; Rows = @([pscustomobject]@{ Y = 2 }) }) -Strings $script:T)
        $r.Count | Should -Be 2
        $r[1].Section | Should -Be 'B'
        $r[1].X | Should -Be ''
        $r[1].Y | Should -Be 2
    }
    It 'inventaire : colonnes choisies, captures incluses, cartes de synthese' {
        $cols = @([pscustomobject]@{ Name = 'Nom'; Header = 'Nom' }, [pscustomobject]@{ Name = 'Modele'; Header = 'Modèle' }, [pscustomobject]@{ Name = 'Snapshot'; Header = 'Capture' })
        $rows = @([pscustomobject]@{ Nom = 'Cam1'; Modele = 'M1'; __Snap = 'x.jpg' }, [pscustomobject]@{ Nom = 'Cam2'; Modele = 'M1'; __Snap = '' })
        $html = ConvertTo-InventoryHtml -Columns $cols -Rows $rows -Title 'Inventaire' -Strings $script:T `
            -ImageConverter { param($p) if ($p) { 'data:image/jpeg;base64,QUJD' } else { '' } }
        $html | Should -Match 'data:image/jpeg;base64,QUJD'
        $html | Should -Match ([regex]::Escape($script:T.HR_KpiModels))
        $html | Should -Match 'Cam2'
    }
    It 'les nouvelles cles de langue existent en anglais' {
        $en = @{}
        $script:T = $null
        . (Join-Path $script:SrcPath 'Lang\en.ps1')
        foreach ($k in 'HR_LogSaved', 'ST_ReportFormats', 'DV_StatePartial', 'CV_ChipUnknown', 'HS_CamUnknown') { $script:T[$k] | Should -Not -BeNullOrEmpty }
        . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    }
}

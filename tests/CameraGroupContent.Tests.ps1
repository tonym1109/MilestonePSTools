# Tests des fonctions pures de l'action "Contenu des dossiers camera"
# (src/Actions/Get-CameraGroupContent.ps1). Aucun appel Milestone : des faux groupes et
# de fausses cameras remplacent Get-VmsDeviceGroup / Get-VmsDeviceGroupMember.

BeforeAll {
    $src = Join-Path $PSScriptRoot '..\src'
    . (Join-Path $src 'Lang\fr.ps1')
    . (Join-Path $src 'Actions\Get-CameraGroupContent.ps1')

    function New-FakeCam([string]$Id, [string]$Name, [bool]$Enabled = $true, [string]$Hw = '') {
        [pscustomobject]@{ Id = $Id; Name = $Name; Enabled = $Enabled; ParentItemPath = $Hw }
    }
    # Faux groupe : nom, cameras, sous-groupes
    function New-FakeGroup([string]$Name, [object[]]$Cams = @(), [object[]]$Kids = @()) {
        [pscustomobject]@{ Name = $Name; Cams = $Cams; Kids = $Kids }
    }
    function Read-FakeTree([object[]]$Top) {
        $script:FakeTop = $Top
        Read-CameraGroupTree -GetChildren {
            param($Parent)
            if ($null -eq $Parent) { $script:FakeTop } else { $Parent.Kids }
        } -GetMembers { param($Group) $Group.Cams }
    }

    $script:camA = New-FakeCam 'id-a' 'Entree' $true 'Hardware[h1]'
    $script:camB = New-FakeCam 'id-b' 'Quai' $false 'Hardware[h2]'
    $script:camC = New-FakeCam 'id-c' 'Parking' $true 'Hardware[inconnu]'
    # Site A (A) > Batiment 1 (B, A) > Etage 2 (C) ; Site B (B)
    $script:sample = @(
        (New-FakeGroup 'Site B' @($camB)),
        (New-FakeGroup 'Site A' @($camA) @(
            (New-FakeGroup 'Batiment 1' @($camB, $camA) @(
                (New-FakeGroup 'Etage 2' @($camC))
            ))
        ))
    )
}

Describe 'Read-CameraGroupTree et Get-CameraGroupFlatList' {
    It 'construit les chemins complets et trie les dossiers par nom' {
        $roots = @(Read-FakeTree $script:sample)
        $roots.Count | Should -Be 2
        $roots[0].Name | Should -Be 'Site A'
        $flat = @(Get-CameraGroupFlatList -Roots $roots)
        @($flat | ForEach-Object Path) | Should -Be @('Site A', 'Site A / Batiment 1', 'Site A / Batiment 1 / Etage 2', 'Site B')
        @($flat | ForEach-Object Depth) | Should -Be @(0, 1, 2, 0)
        @($flat | ForEach-Object TopName) | Should -Be @('Site A', 'Site A', 'Site A', 'Site B')
    }
    It 'donne une cle unique a chaque dossier' {
        $flat = @(Get-CameraGroupFlatList -Roots (Read-FakeTree $script:sample))
        @($flat | ForEach-Object Key | Select-Object -Unique).Count | Should -Be 4
    }
    It 'compte les cameras du dossier et, sans doublon, avec les sous-dossiers' {
        $siteA = @(Read-FakeTree $script:sample)[0]
        $siteA.DirectCount | Should -Be 1
        $siteA.TotalCount  | Should -Be 3     # A, B, C : A compte une seule fois
        $siteA.Children[0].DirectCount | Should -Be 2
        $siteA.Children[0].TotalCount  | Should -Be 3
    }
    It 'note l erreur d un dossier illisible sans arreter la lecture' {
        $bad = New-FakeGroup 'Casse'
        $roots = @(Read-CameraGroupTree -GetChildren {
                param($Parent) if ($null -eq $Parent) { @($bad, (New-FakeGroup 'Ok' @($script:camA))) } else { @() }
            } -GetMembers {
                param($Group) if ($Group.Name -eq 'Casse') { throw 'acces refuse' } else { $Group.Cams }
            })
        $roots.Count | Should -Be 2
        $roots[0].Error | Should -Match 'acces refuse'
        $roots[1].DirectCount | Should -Be 1
    }
    It 'renvoie une liste vide sans dossier' {
        @(Read-FakeTree @()).Count | Should -Be 0
        @(Get-CameraGroupFlatList -Roots @()).Count | Should -Be 0
    }
    It 's arrete sur annulation' {
        $roots = @(Read-CameraGroupTree -Cancel { $true } -GetChildren { param($Parent) $script:sample } -GetMembers { param($Group) $Group.Cams })
        $roots.Count | Should -Be 0
    }
}

Describe 'Resolve-CameraGroupExportList (sous-dossiers)' {
    BeforeAll {
        $script:roots = @(Read-FakeTree $script:sample)
        $script:siteA = $script:roots[0]
        $script:bat1  = $script:siteA.Children[0]
    }
    It 'inclut les sous-dossiers d un dossier coche' {
        $r = @(Resolve-CameraGroupExportList -Roots $script:roots -SelectedKeys @($script:siteA.Key) -IncludeSubgroups)
        @($r | ForEach-Object Path) | Should -Be @('Site A', 'Site A / Batiment 1', 'Site A / Batiment 1 / Etage 2')
    }
    It 'sans l option, ne prend que le dossier coche' {
        $r = @(Resolve-CameraGroupExportList -Roots $script:roots -SelectedKeys @($script:siteA.Key))
        @($r | ForEach-Object Path) | Should -Be @('Site A')
    }
    It 'ne duplique pas un sous-dossier coche en plus de son parent' {
        $r = @(Resolve-CameraGroupExportList -Roots $script:roots -SelectedKeys @($script:siteA.Key, $script:bat1.Key) -IncludeSubgroups)
        $r.Count | Should -Be 3
    }
    It 'un sous-dossier coche seul n entraine pas son parent' {
        $r = @(Resolve-CameraGroupExportList -Roots $script:roots -SelectedKeys @($script:bat1.Key) -IncludeSubgroups)
        @($r | ForEach-Object Path) | Should -Be @('Site A / Batiment 1', 'Site A / Batiment 1 / Etage 2')
    }
    It 'aucune selection : liste vide' {
        @(Resolve-CameraGroupExportList -Roots $script:roots -SelectedKeys @()).Count | Should -Be 0
    }
}

Describe 'Test-CameraGroupNodeMatch et Format-CameraGroupNodeLabel' {
    BeforeAll { $script:siteA = @(Read-FakeTree $script:sample)[0] }
    It 'garde visible un parent dont un sous-dossier correspond' {
        Test-CameraGroupNodeMatch -Node $script:siteA -Text 'etage' | Should -BeTrue
        Test-CameraGroupNodeMatch -Node $script:siteA -Text 'zzz' | Should -BeFalse
        Test-CameraGroupNodeMatch -Node $script:siteA -Text '' | Should -BeTrue
    }
    It 'affiche le total avec les sous-dossiers seulement s il y en a' {
        Format-CameraGroupNodeLabel -Node $script:siteA | Should -Be ($script:T.CG_NodeLabelSub -f 'Site A', 1, 3)
        Format-CameraGroupNodeLabel -Node $script:siteA.Children[0].Children[0] | Should -Be ($script:T.CG_NodeLabel -f 'Etage 2', 1)
    }
}

Describe 'Carte du materiel' {
    It 'extrait l adresse IP de l adresse du materiel' {
        Get-HardwareIpAddress 'http://192.168.1.20:80/' | Should -Be '192.168.1.20'
        Get-HardwareIpAddress 'https://cam-quai.local/' | Should -Be 'cam-quai.local'
        Get-HardwareIpAddress '' | Should -Be ''
    }
    It 'associe modele, IP et serveur d enregistrement' {
        $map = New-CameraHardwareMap -Recorders @([pscustomobject]@{ Path = 'RecordingServer[r1]'; Name = 'REC-01' }) -Hardware @(
            [pscustomobject]@{ Path = 'Hardware[h1]'; Model = 'AXIS P3245'; Address = 'http://10.0.0.5/'; ParentItemPath = 'RecordingServer[r1]' },
            [pscustomobject]@{ Path = 'Hardware[h2]'; Model = 'Bosch'; Address = 'http://10.0.0.6/'; ParentItemPath = 'RecordingServer[absent]' })
        $map['Hardware[h1]'].Model    | Should -Be 'AXIS P3245'
        $map['Hardware[h1]'].Ip       | Should -Be '10.0.0.5'
        $map['Hardware[h1]'].Recorder | Should -Be 'REC-01'
        $map['Hardware[h2]'].Recorder | Should -Be ''
    }
}

Describe 'New-CameraGroupContentReport (lignes et doublons)' {
    BeforeAll {
        $script:roots = @(Read-FakeTree $script:sample)
        $script:map = New-CameraHardwareMap -Recorders @([pscustomobject]@{ Path = 'R1'; Name = 'REC-01' }) -Hardware @(
            [pscustomobject]@{ Path = 'Hardware[h1]'; Model = 'M1'; Address = 'http://10.0.0.1/'; ParentItemPath = 'R1' },
            [pscustomobject]@{ Path = 'Hardware[h2]'; Model = 'M2'; Address = 'http://10.0.0.2/'; ParentItemPath = 'R1' })
        $keys = @(Get-CameraGroupFlatList -Roots $script:roots | ForEach-Object Key)
        $nodes = @(Resolve-CameraGroupExportList -Roots $script:roots -SelectedKeys $keys)
        $script:report = New-CameraGroupContentReport -Nodes $nodes -HardwareMap $script:map
    }
    It 'une ligne par camera et par dossier, cameras distinctes comptees une fois' {
        $script:report.Rows.Count | Should -Be 5        # A ; B, A ; C ; B
        $script:report.DistinctCount | Should -Be 3
        $script:report.MultiGroupCount | Should -Be 2   # A et B sont dans deux dossiers
        $script:report.MissingHardwareCount | Should -Be 1
    }
    It 'construit les colonnes dans l ordre attendu' {
        $row = $script:report.Rows[0]
        @($row.PSObject.Properties.Name) | Should -Be @($script:T.CG_ColPath, $script:T.CG_ColCamera, $script:T.CG_ColEnabled,
            $script:T.CG_ColModel, $script:T.CG_ColIp, $script:T.CG_ColRecorder, $script:T.CG_ColId)
        $row.($script:T.CG_ColPath)     | Should -Be 'Site A'
        $row.($script:T.CG_ColCamera)   | Should -Be 'Entree'
        $row.($script:T.CG_ColEnabled)  | Should -Be $script:T.CG_Yes
        $row.($script:T.CG_ColModel)    | Should -Be 'M1'
        $row.($script:T.CG_ColIp)       | Should -Be '10.0.0.1'
        $row.($script:T.CG_ColRecorder) | Should -Be 'REC-01'
        $row.($script:T.CG_ColId)       | Should -Be 'id-a'
    }
    It 'camera desactivee et materiel inconnu' {
        $b = $script:report.Rows | Where-Object { $_.($script:T.CG_ColId) -eq 'id-b' } | Select-Object -First 1
        $b.($script:T.CG_ColEnabled) | Should -Be $script:T.CG_No
        $c = $script:report.Rows | Where-Object { $_.($script:T.CG_ColId) -eq 'id-c' }
        $c.($script:T.CG_ColModel) | Should -Be ''
        $c.($script:T.CG_ColPath)  | Should -Be 'Site A / Batiment 1 / Etage 2'
    }
    It 'regroupe les lignes par dossier de premier niveau' {
        $sheets = @($script:report.Sheets.Values)
        $sheets.Count | Should -Be 2
        $sheets[0].Name | Should -Be 'Site A'
        $sheets[0].Rows.Count | Should -Be 4
        $sheets[1].Rows.Count | Should -Be 1
    }
    It 'feuilles Excel : Toutes en premier puis une par dossier de premier niveau' {
        $s = @(Get-CameraGroupExcelSheets -Report $script:report -AllName 'Toutes')
        @($s | ForEach-Object { $_.Name }) | Should -Be @('Toutes', 'Site A', 'Site B')
        @($s[0].Rows).Count | Should -Be 5
    }
    It 'rapport vide sans dossier' {
        $r = New-CameraGroupContentReport -Nodes @()
        $r.Rows.Count | Should -Be 0
        $r.DistinctCount | Should -Be 0
    }
}

Describe 'Get-ExcelSheetName' {
    It 'remplace les caracteres interdits et limite a 31 caracteres' {
        $used = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        Get-ExcelSheetName -Name 'Site [A]/B:C*?' -Used $used | Should -Be 'Site _A__B_C__'
        (Get-ExcelSheetName -Name ('x' * 40) -Used $used).Length | Should -Be 31
    }
    It 'rend les noms uniques sans tenir compte de la casse' {
        $used = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        Get-ExcelSheetName -Name 'Toutes' -Used $used | Should -Be 'Toutes'
        Get-ExcelSheetName -Name 'toutes' -Used $used | Should -Be 'toutes (2)'
        $long = 'y' * 31
        Get-ExcelSheetName -Name $long -Used $used | Should -Be $long
        $second = Get-ExcelSheetName -Name $long -Used $used
        $second.Length | Should -BeLessOrEqual 31
        $second | Should -Match ' \(2\)$'
    }
    It 'nom vide : nom de repli' {
        Get-ExcelSheetName -Name '  ' -Fallback 'Dossier' | Should -Be 'Dossier'
    }
}

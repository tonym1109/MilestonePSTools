# Tests v5.5.0 : carte "Materiel" (statistiques par modele), adresse MAC, export de la
# liste des cameras, retrait de "Etat cameras", installation directe des mises a jour.

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\HealthSummary.ps1')
    . (Join-Path $script:SrcPath 'Core\CameraView.ps1')
    . (Join-Path $script:SrcPath 'Core\UpdateCheck.ps1')

    function Import-FunctionFromFile {
        param([string]$Path, [string[]]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $Name }, $true) |
            ForEach-Object { $_.Extent.Text }
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'Actions\Get-DashboardData.ps1') -Name 'ConvertTo-ToolkitMacText')) {
        . ([scriptblock]::Create($t))
    }

    $script:Data = [pscustomobject]@{
        Hardware = @(
            [pscustomobject]@{ Id = 'H1'; Name = 'Quai';    Enabled = $true;  Model = 'AXIS P3245'; Server = 'REC-01' }
            [pscustomobject]@{ Id = 'H2'; Name = 'Hall';    Enabled = $true;  Model = 'AXIS P3245'; Server = 'REC-02' }
            [pscustomobject]@{ Id = 'H3'; Name = 'Parking'; Enabled = $true;  Model = 'Bosch FLEX'; Server = 'REC-01' }
            [pscustomobject]@{ Id = 'H4'; Name = 'Ancien';  Enabled = $false; Model = 'Bosch FLEX'; Server = 'REC-01' }
        )
        Cameras = @(
            [pscustomobject]@{ Id = 'C1'; Enabled = $true;  HardwareId = 'h1' }
            [pscustomobject]@{ Id = 'C2'; Enabled = $true;  HardwareId = 'H2' }
            [pscustomobject]@{ Id = 'C3'; Enabled = $false; HardwareId = 'H2' }
            [pscustomobject]@{ Id = 'C4'; Enabled = $true;  HardwareId = 'H3' }
            [pscustomobject]@{ Id = 'C5'; Enabled = $true;  HardwareId = 'H4' }
        )
    }
}

Describe 'Get-HardwareStats' {
    BeforeAll {
        $script:Stats = Get-HardwareStats -Data $script:Data -StateById @{ c1 = 'Responding'; c2 = 'NotResponding' }
    }
    It 'compte les boitiers actifs et desactives' {
        $script:Stats.Total    | Should -Be 4
        $script:Stats.Enabled  | Should -Be 3
        $script:Stats.Disabled | Should -Be 1
    }
    It 'regroupe par modele, le plus repandu en premier (boitiers desactives exclus)' {
        $script:Stats.ModelCount | Should -Be 2
        $script:Stats.Models[0].Model    | Should -Be 'AXIS P3245'
        $script:Stats.Models[0].Hardware | Should -Be 2
        ($script:Stats.Models | Where-Object Model -eq 'Bosch FLEX').Hardware | Should -Be 1
    }
    It 'compte les cameras actives par modele, en ligne / hors ligne / inconnu' {
        $axis = $script:Stats.Models[0]
        $axis.Cameras | Should -Be 2
        $axis.Online  | Should -Be 1
        $axis.Offline | Should -Be 1
        $bosch = $script:Stats.Models | Where-Object Model -eq 'Bosch FLEX'
        $bosch.Cameras | Should -Be 1
        $bosch.Unknown | Should -Be 1
    }
    It 'liste les serveurs concernes sans doublon' {
        @($script:Stats.Models[0].Servers) | Should -Be @('REC-01', 'REC-02')
    }
    It 'accepte une analyse sans materiel' {
        $s = Get-HardwareStats -Data ([pscustomobject]@{ Hardware = @(); Cameras = @() })
        $s.Total | Should -Be 0
        $s.ModelCount | Should -Be 0
    }
    It 'le resume de sante contient la carte Materiel si les donnees existent' {
        $src = Get-Content (Join-Path $script:SrcPath 'Core\HealthSummary.ps1') -Raw
        $src | Should -Match "Hardware\s*=\s*\`$\(if \(\`$Data\.PSObject\.Properties\['Hardware'\]\)"
    }
}

Describe 'ConvertTo-ToolkitMacText' {
    It 'normalise les formats courants' {
        ConvertTo-ToolkitMacText -Value '00408cfa1234'      | Should -Be '00:40:8C:FA:12:34'
        ConvertTo-ToolkitMacText -Value '00-40-8C-FA-12-34' | Should -Be '00:40:8C:FA:12:34'
        ConvertTo-ToolkitMacText -Value '0040.8cfa.1234'    | Should -Be '00:40:8C:FA:12:34'
    }
    It 'laisse une valeur inattendue telle quelle (et vide si vide)' {
        ConvertTo-ToolkitMacText -Value ' inconnu ' | Should -Be 'inconnu'
        ConvertTo-ToolkitMacText -Value ''          | Should -Be ''
    }
}

Describe 'ConvertTo-CameraExportRows' {
    It 'produit une ligne par camera avec les en-tetes traduits' {
        $rows = @([pscustomobject]@{ Name = 'Hall'; StateText = 'En ligne'; Model = 'AXIS'; Address = '10.0.0.40'
                Mac = '00:40:8C:FA:12:34'; HardwareName = 'Boitier hall'; Server = 'REC-02'; RetentionDays = 30 })
        $out = @(ConvertTo-CameraExportRows -Rows $rows -Strings $script:T)
        $out.Count | Should -Be 1
        $out[0].($script:T.CV_Mac)      | Should -Be '00:40:8C:FA:12:34'
        $out[0].($script:T.CV_Address)  | Should -Be '10.0.0.40'
        $out[0].($script:T.CV_Hardware) | Should -Be 'Boitier hall'
        @($out[0].PSObject.Properties).Count | Should -Be 8
    }
    It 'retention inconnue : cellule vide ; liste nulle : aucune ligne' {
        $out = @(ConvertTo-CameraExportRows -Rows @([pscustomobject]@{ Name = 'X'; RetentionDays = $null }) -Strings @{})
        $out[0].Retention | Should -Be ''
        @(ConvertTo-CameraExportRows -Rows $null).Count | Should -Be 0
    }
}

Describe 'Fenetre principale v5.5.0' {
    BeforeAll { $script:Xaml = Get-Content (Join-Path $script:SrcPath 'UI\MainWindow.xaml') -Raw }
    It 'carte Materiel, detail par modele et case Adresses MAC' {
        foreach ($n in 'BtnKpiHardware', 'Kpi6Value', 'Kpi6Sub', 'DbDetailHardware', 'DbHwModels', 'ChkDbMac', 'ChkDbMac2') {
            $script:Xaml | Should -Match "x:Name=""$n"""
        }
    }
    It 'fiche camera : MAC, boitier, bouton Copier ; export de la liste' {
        foreach ($n in 'DetMac', 'DetHardware', 'BtnDetCopy', 'BtnCamCsv') {
            $script:Xaml | Should -Match "x:Name=""$n"""
        }
    }
    It '"Etat cameras" est retire (bouton, tuile, script, references)' {
        $script:Xaml | Should -Not -Match 'x:Name="BtnCameraStatus"'
        $script:Xaml | Should -Not -Match 'x:Name="TileCamStatus"'
        Test-Path (Join-Path $script:SrcPath 'Actions\Get-CameraStatus.ps1') | Should -BeFalse
        $hits = @(Get-ChildItem $script:SrcPath -Recurse -Include *.ps1, *.xaml |
            Select-String -Pattern 'Get-CameraStatus\b|BtnCameraStatus|TileCamStatus' -List)
        $hits | Should -BeNullOrEmpty
        (Get-Content (Join-Path $script:SrcPath '..\release-files.txt') -Raw) | Should -Not -Match 'Get-CameraStatus'
    }
    It 'la case Adresses MAC est memorisee (cochee par defaut)' {
        $src = Get-Content (Join-Path $script:SrcPath 'Core\Settings.ps1') -Raw
        $src | Should -Match 'includeMac\s*=\s*\$true'
    }
}

Describe 'Mise a jour directe : verification' {
    BeforeAll {
        $script:Hash = 'a' * 64
        $script:Rel = [pscustomobject]@{
            tag_name = 'v5.5.1'
            zipball_url = 'https://api.github.com/repos/tonym1109/MilestonePSTools/zipball/v5.5.1'
            body = "Notes`n`nsha256: $($script:Hash)"
        }
    }
    It 'release avec archive de confiance et empreinte : installation proposee' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.5.1'" -CurrentVersion '5.5.0' -Release $script:Rel
        $r.Status | Should -Be 'Available'
        $r.Update.ZipUrl | Should -Be $script:Rel.zipball_url
        Test-ToolkitUpdateInstallable -Update $r.Update | Should -BeTrue
        $r.Update.DownloadUrl | Should -Match '^https://github\.com/'
    }
    It 'sans release : lien de telechargement seul' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.5.1'" -CurrentVersion '5.5.0'
        $r.Update.ContainsKey('ZipUrl') | Should -BeFalse
        Test-ToolkitUpdateInstallable -Update $r.Update | Should -BeFalse
    }
    It 'release sans empreinte (pas encore calculee) : lien seul' {
        $rel = [pscustomobject]@{ tag_name = 'v5.5.1'; zipball_url = $script:Rel.zipball_url; body = 'Notes' }
        $r = New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.5.1'" -CurrentVersion '5.5.0' -Release $rel
        Test-ToolkitUpdateInstallable -Update $r.Update | Should -BeFalse
    }
    It 'release d une autre version ou d un autre depot : refusee' {
        $other = [pscustomobject]@{ tag_name = 'v5.5.0'; zipball_url = $script:Rel.zipball_url; body = $script:Rel.body }
        $r = New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.5.1'" -CurrentVersion '5.5.0' -Release $other
        Test-ToolkitUpdateInstallable -Update $r.Update | Should -BeFalse
        $evil = [pscustomobject]@{ tag_name = 'v5.5.1'; zipball_url = 'https://api.github.com/repos/someone/else/zipball/v5.5.1'; body = $script:Rel.body }
        $r = New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.5.1'" -CurrentVersion '5.5.0' -Release $evil
        Test-ToolkitUpdateInstallable -Update $r.Update | Should -BeFalse
    }
    It 'refuse une entree qui n est pas une table' {
        Test-ToolkitUpdateInstallable -Update $null | Should -BeFalse
        Test-ToolkitUpdateInstallable -Update 'x' | Should -BeFalse
    }
}

Describe 'Mise a jour directe : compte rendu de l updater' {
    It 'lit le dernier resultat puis supprime le fichier' {
        $f = Join-Path ([System.IO.Path]::GetTempPath()) ("upd_{0}.txt" -f [guid]::NewGuid().ToString('N'))
        "[2026-01-01 10:00:00] Mise a jour terminee : RolledBack`n[2026-01-02 10:00:00] Mise a jour terminee : Updated" |
            Out-File -FilePath $f -Encoding UTF8
        $r = Get-ToolkitUpdaterReport -Path $f
        $r.Result | Should -Be 'Updated'
        Test-Path $f | Should -BeFalse
    }
    It 'echec : resultat rapporte ; pas de fichier : rien' {
        $f = Join-Path ([System.IO.Path]::GetTempPath()) ("upd_{0}.txt" -f [guid]::NewGuid().ToString('N'))
        "[2026-01-01 10:00:00] Echec de la copie`n[2026-01-01 10:00:01] Mise a jour terminee : RolledBack" |
            Out-File -FilePath $f -Encoding UTF8
        (Get-ToolkitUpdaterReport -Path $f).Result | Should -Be 'RolledBack'
        Get-ToolkitUpdaterReport -Path $f | Should -BeNullOrEmpty
    }
    It 'le message de fin de l updater correspond a ce que lit l application' {
        (Get-Content (Join-Path $script:SrcPath 'Core\Updater.ps1') -Raw) | Should -Match 'Mise a jour terminee : \$result'
    }
}

Describe 'Mise a jour directe : application' {
    BeforeAll { $script:App = Get-Content (Join-Path $script:SrcPath 'App.ps1') -Raw }
    It 'demande confirmation et refuse pendant une action' {
        $script:App | Should -Match 'UP_BusyRefused'
        $script:App | Should -Match 'UP_Confirm -f'
        $script:App | Should -Match '-Buttons YesNo -Icon Question'
    }
    It 'apres un echec, le bandeau repasse au lien de telechargement' {
        $script:App | Should -Match '\$script:UpdateInstallFailed = \$true'
    }
    It 'publication : le tag declenche la release et son empreinte (workflow publie sur main)' {
        $root = Join-Path $script:SrcPath '..'
        (Get-Content (Join-Path $root 'tools\Publish-ToMain.sh') -Raw) | Should -Match 'refs/tags/\$tag'
        $wf = Get-Content (Join-Path $root '.github\workflows\release-sha256.yml') -Raw
        $wf | Should -Match "tags: \['v\*'\]"
        $wf | Should -Match 'gh release create'
        $wf | Should -Match 'sha256: %s'
        (Get-Content (Join-Path $root 'release-files.txt') -Raw) | Should -Match '(?m)^\.github/workflows/release-sha256\.yml'
    }
}

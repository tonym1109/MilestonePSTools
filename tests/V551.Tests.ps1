# Tests v5.5.1 : inventaire rapide (sans Get-VmsCameraReport) et Excel sans Excel
# (le sous-processus charge ImportExcel par son MANIFESTE, pas par son dossier).

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\TableExport.ps1')
    function Import-FunctionFromFile {
        param([string]$Path, [string[]]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $Name }, $false) |
            ForEach-Object { $_.Extent.Text }
    }
    $script:EhFile = Join-Path $script:SrcPath 'Actions\Export-HardwareReport.ps1'
    foreach ($t in @(Import-FunctionFromFile -Path $script:EhFile -Name 'ConvertTo-InventoryBaseRows', 'ConvertTo-InventoryMacText', 'Get-InventoryHardwareSettingValue')) {
        . ([scriptblock]::Create($t))
    }
}

Describe 'Excel sans Excel : chemin du module ImportExcel' {
    BeforeAll {
        # Rangement identique au module fourni : <Nom>\<Version>\<Nom>.psd1
        $script:Root = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_mod_{0}" -f [guid]::NewGuid().ToString('N'))
        $script:Base = Join-Path $script:Root 'FakeXl/7.8.10'
        New-Item -ItemType Directory -Path $script:Base -Force | Out-Null
        Set-Content -Path (Join-Path $script:Base 'FakeXl.psm1') -Value 'function Test-FakeXl { 42 }'
        New-ModuleManifest -Path (Join-Path $script:Base 'FakeXl.psd1') -RootModule 'FakeXl.psm1' -ModuleVersion '7.8.10' -FunctionsToExport 'Test-FakeXl'
        $script:Mod = [pscustomobject]@{ Name = 'FakeXl'; ModuleBase = $script:Base; Path = (Join-Path $script:Base 'FakeXl.psm1') }
    }
    AfterAll { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'retourne le manifeste .psd1 et non le dossier de version' {
        $p = Get-ToolkitModuleManifestPath -Module $script:Mod
        $p | Should -Be (Join-Path $script:Base 'FakeXl.psd1')
    }
    It 'Import-Module fonctionne avec ce chemin (cas qui echouait en 5.5.0)' {
        $p = Get-ToolkitModuleManifestPath -Module $script:Mod
        # Windows : powershell.exe 5.1, celui du sous-processus Excel de l'outil
        $exe = if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') { 'powershell.exe' } else { 'pwsh' }
        $out = & $exe -NoProfile -Command "Import-Module '$p' -Force -ErrorAction Stop; Test-FakeXl" 2>&1
        "$out" | Should -Be '42'
    }
    It 'sans manifeste : le fichier du module, puis le dossier en dernier recours' {
        $noPsd = [pscustomobject]@{ Name = 'Absent'; ModuleBase = $script:Base; Path = (Join-Path $script:Base 'FakeXl.psm1') }
        Get-ToolkitModuleManifestPath -Module $noPsd | Should -Be (Join-Path $script:Base 'FakeXl.psm1')
        $none = [pscustomobject]@{ Name = 'Absent'; ModuleBase = $script:Base; Path = $null }
        Get-ToolkitModuleManifestPath -Module $none | Should -Be $script:Base
    }
    It 'les exports Excel utilisent tous Get-ToolkitImportExcelPath' {
        (Get-Content $script:EhFile -Raw) | Should -Not -Match 'ImExPath\s*=\s*\(Get-Module ImportExcel'
        (Get-Content $script:EhFile -Raw) | Should -Match 'ImExPath\s*=\s*Get-ToolkitImportExcelPath'
        (Get-Content (Join-Path $script:SrcPath 'Actions\Get-CameraGroupContent.ps1') -Raw) | Should -Match 'Get-ToolkitImportExcelPath'
    }
}

Describe 'ConvertTo-InventoryBaseRows' {
    BeforeAll {
        $script:Hw = @(
            [pscustomobject]@{ Id = 'H1'; Path = 'Hardware[H1]'; Name = 'Boitier B'; Enabled = $true; Model = 'AXIS P3245'
                Address = 'http://10.0.0.31/'; UserName = 'root'; DriverPath = 'HardwareDriver[D1]'; RecorderName = 'REC-01' }
            [pscustomobject]@{ Id = 'H2'; Path = 'Hardware[H2]'; Name = 'Boitier A'; Enabled = $true; Model = 'Bosch FLEX'
                Address = 'http://10.0.0.40/'; UserName = 'service'; DriverPath = 'HardwareDriver[D2]'; RecorderName = 'REC-01' }
            [pscustomobject]@{ Id = 'H3'; Path = 'Hardware[H3]'; Name = 'Ancien'; Enabled = $false; Model = 'X'
                Address = 'http://10.0.0.50/'; UserName = 'u'; DriverPath = 'HardwareDriver[D1]'; RecorderName = 'REC-02' }
        )
        $script:Cams = @(
            [pscustomobject]@{ Id = 'C1'; Name = 'Quai';    Enabled = $true;  ParentItemPath = 'hardware[h1]' }
            [pscustomobject]@{ Id = 'C2'; Name = 'Hall';    Enabled = $true;  ParentItemPath = 'Hardware[H2]' }
            [pscustomobject]@{ Id = 'C3'; Name = 'Off';     Enabled = $false; ParentItemPath = 'Hardware[H2]' }
            [pscustomobject]@{ Id = 'C4'; Name = 'Atelier'; Enabled = $true;  ParentItemPath = 'Hardware[H3]' }
        )
        $script:Settings = @{ h1 = @{ Mac = '00408cfa1234'; Firmware = '10.12.1'; Password = $null } }
        $script:Drivers  = @{ 'hardwaredriver[d1]' = 'Axis'; 'hardwaredriver[d2]' = 'Bosch' }
        $script:Rows = @(ConvertTo-InventoryBaseRows -Hardware $script:Hw -Cameras $script:Cams -Settings $script:Settings -DriverGroups $script:Drivers)
    }
    It 'une ligne par camera active d un boitier actif' {
        $script:Rows.Count | Should -Be 2
        $script:Rows.Name | Should -Not -Contain 'Off'
        $script:Rows.Name | Should -Not -Contain 'Atelier'
    }
    It 'memes noms de champs que Get-VmsCameraReport (utilises par l inventaire)' {
        foreach ($f in 'Name', 'Id', 'Model', 'Address', 'Username', 'Password', 'MAC', 'Firmware', 'DriverFamily', 'RecorderName') {
            $script:Rows[0].PSObject.Properties[$f] | Should -Not -BeNullOrEmpty
        }
    }
    It 'fabricant par la table des pilotes, MAC normalisee, firmware' {
        $q = $script:Rows | Where-Object Name -eq 'Quai'
        $q.DriverFamily | Should -Be 'Axis'
        $q.MAC | Should -Be '00:40:8C:FA:12:34'
        $q.Firmware | Should -Be '10.12.1'
        $q.Username | Should -Be 'root'
        $q.RecorderName | Should -Be 'REC-01'
    }
    It 'boitier sans reglages lus : MAC et firmware vides, mot de passe "NotIncluded"' {
        $h = $script:Rows | Where-Object Name -eq 'Hall'
        $h.MAC | Should -Be ''
        $h.Firmware | Should -Be ''
        $h.Password | Should -Be 'NotIncluded'
    }
    It 'ordre : serveur, boitier, camera' {
        $script:Rows[0].HardwareName | Should -Be 'Boitier A'
    }
    It 'accepte aussi un HardwareId sur la camera, et des listes vides' {
        $r = @(ConvertTo-InventoryBaseRows -Hardware $script:Hw -Cameras @([pscustomobject]@{ Id = 'C9'; Name = 'X'; HardwareId = 'h2' }))
        $r.Count | Should -Be 1
        @(ConvertTo-InventoryBaseRows -Hardware @() -Cameras @()).Count | Should -Be 0
    }
}

Describe 'Get-InventoryHardwareSettingValue' {
    It 'lit le premier nom present (objet ou table), sinon vide' {
        Get-InventoryHardwareSettingValue -Settings ([pscustomobject]@{ FirmwareVersion = ' 1.2 ' }) -Names 'FirmwareVersion' | Should -Be '1.2'
        Get-InventoryHardwareSettingValue -Settings @{ Firmware = '3' } -Names 'FirmwareVersion', 'Firmware' | Should -Be '3'
        Get-InventoryHardwareSettingValue -Settings $null -Names 'x' | Should -Be ''
        Get-InventoryHardwareSettingValue -Settings @{ a = '' } -Names 'a' | Should -Be ''
    }
}

Describe 'Inventaire : Get-VmsCameraReport seulement en secours' {
    It 'un seul appel direct, apres l echec de la collecte rapide' {
        $src = Get-Content $script:EhFile -Raw
        $src | Should -Match 'Get-ToolkitInventoryBase -Log'
        $i = $src.IndexOf('Get-ToolkitInventoryBase -Log'); $j = $src.IndexOf('@(Get-VmsCameraReport)')
        $j | Should -BeGreaterThan $i
        $src | Should -Match 'if \(\$null -eq \$camReport\)'
    }
}

# Tests v5.4.1 : ligne de progression du journal, inventaire Excel/CSV, "A propos".

BeforeAll {
    $script:Version = '0.0.0'
    . (Join-Path $PSScriptRoot '..\src\Lang\fr.ps1')
    function Write-ActivityLog { param($Message, $Level, $LogDirectory) }
    . (Join-Path $PSScriptRoot '..\src\Core\BackgroundTask.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\TableExport.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\Diagnostics.ps1')
    $script:IsWin = [System.Environment]::OSVersion.Platform -eq 'Win32NT'
}

Describe 'Ligne de progression du journal' {
    It 'ne garde que la derniere ligne PROGRESS d''une suite' {
        $msgs = @(
            [pscustomobject]@{ Text = 'debut'; Level = 'INFO' }
            [pscustomobject]@{ Text = '[1/3] A'; Level = 'PROGRESS' }
            [pscustomobject]@{ Text = '[2/3] B'; Level = 'PROGRESS' }
            [pscustomobject]@{ Text = 'AVERTISSEMENT : C'; Level = 'WARN' }
            [pscustomobject]@{ Text = '[3/3] C'; Level = 'PROGRESS' }
        )
        $out = Select-ToolkitDisplayMessage $msgs
        @($out).Count | Should -Be 4
        ($out | ForEach-Object Text) -join '|' | Should -Be 'debut|[2/3] B|AVERTISSEMENT : C|[3/3] C'
    }
    It 'accepte un lot vide' {
        (Select-ToolkitDisplayMessage @()).Count | Should -Be 0
    }
    It 'passe par le canal ReportItem quand il existe' {
        $script:seen = @()
        $script:ReportItem = { param($t) $script:seen += "item:$t" }
        Write-ToolkitItemProgress '[1/2] Cam' -Log { param($m) $script:seen += "log:$m" }
        $script:seen | Should -Be @('item:[1/2] Cam')
        $script:ReportItem = $null
    }
    It 'retombe sur le journal normal sans canal' {
        $script:ReportItem = $null
        $script:seen = @()
        Write-ToolkitItemProgress '[1/2] Cam' -Log { param($m) $script:seen += "log:$m" }
        $script:seen | Should -Be @('log:[1/2] Cam')
    }
    It 'le moteur d''arriere-plan definit le canal ReportItem' {
        $src = Get-Content (Join-Path $PSScriptRoot '..\src\Core\BackgroundTask.ps1') -Raw
        $src | Should -Match '\$script:ReportItem = \{'
        $src | Should -Match "-Level 'PROGRESS'"
    }
    It 'les actions n''ecrivent plus une ligne complete par camera' {
        $dir = Join-Path $PSScriptRoot '..\src\Actions'
        foreach ($key in 'EH_LogCamRow', 'SA_LogOk', 'PTZ_LogCamera', 'PAR_LogProgress') {
            $hits = Select-String -Path (Join-Path $dir '*.ps1') -Pattern "& \`$Log \(\`$script:T\.$key"
            @($hits).Count | Should -Be 0 -Because $key
        }
    }
}

Describe 'En-tetes uniques et erreurs du sous-processus' {
    It 'rend les en-tetes uniques sans tenir compte de la casse' {
        $h = @(Get-ToolkitUniqueHeader -Header @('Flux', 'flux', 'IP', 'Flux', ''))
        $h | Should -Be @('Flux', 'flux (2)', 'IP', 'Flux (3)', 'Colonne')
    }
    It 'lit la raison ecrite par le sous-processus' {
        $f = Join-Path $TestDrive 'e.err'
        Set-Content -LiteralPath $f -Value 'Export-Excel : boom (ligne 12)' -Encoding UTF8
        Read-ToolkitXlsxProcessError -ErrorFile $f -ExitCode 2 | Should -Be 'Export-Excel : boom (ligne 12)'
    }
    It 'donne le code si aucun fichier d''erreur' {
        Read-ToolkitXlsxProcessError -ErrorFile (Join-Path $TestDrive 'absent.err') -ExitCode 1 | Should -Be 'code 1'
    }
    It 'le constructeur d''inventaire ecrit son erreur et calcule les lettres en entiers' {
        $script:ToolkitInventoryXlsxBuilder | Should -Match 'param\(\[string\]\$J, \[string\]\$E\)'
        $script:ToolkitInventoryXlsxBuilder | Should -Match 'Set-Content -LiteralPath \$E'
        # Fonction cc extraite et executee : 1 -> A, 26 -> Z, 27 -> AA, 53 -> BA
        $line = ($script:ToolkitInventoryXlsxBuilder -split "`n" | Where-Object { $_ -match '^\s*function cc' }) | Select-Object -First 1
        . ([scriptblock]::Create($line))
        cc 1  | Should -Be 'A'
        cc 26 | Should -Be 'Z'
        cc 27 | Should -Be 'AA'
        cc 53 | Should -Be 'BA'
    }
}

Describe 'CSV de secours de l''inventaire' {
    BeforeAll {
        $script:Cols = @(
            @{ Name = 'Nom'; Group = 'base'; Header = 'Nom' }
            @{ Name = 'IP'; Group = 'base'; Header = 'IP' }
            @{ Name = 'Snapshot'; Group = 'snap'; Header = 'Snapshot Live' }
        )
        $img = Join-Path $TestDrive 'src.jpg'
        [System.IO.File]::WriteAllBytes($img, [byte[]](1, 2, 3))
        $script:Rows = @(
            [pscustomobject]@{ Nom = 'Cam/1'; IP = '10.0.0.1'; Snapshot = ''; __Snap = $img; __SnapJ7 = ''; __RefImg = '' }
            [pscustomobject]@{ Nom = 'Cam 2'; IP = '10.0.0.2'; Snapshot = ''; __Snap = ''; __SnapJ7 = ''; __RefImg = '' }
        )
    }
    It 'omet les colonnes d''images quand l''Excel existe' {
        $p = Join-Path $TestDrive 'a.csv'
        Export-ToolkitInventoryCsv -Columns $script:Cols -Rows $script:Rows -Path $p -Delimiter ';'
        $csv = @(Import-Csv -LiteralPath $p -Delimiter ';')
        $csv.Count | Should -Be 2
        $csv[0].PSObject.Properties.Name | Should -Be @('Nom', 'IP')
    }
    It 'copie les images et donne leur chemin sans Excel' {
        $p = Join-Path $TestDrive 'b.csv'
        $dir = Join-Path $TestDrive 'b_captures'
        Export-ToolkitInventoryCsv -Columns $script:Cols -Rows $script:Rows -Path $p -Delimiter ';' -ImageFolder $dir
        $csv = @(Import-Csv -LiteralPath $p -Delimiter ';')
        $csv[0].'Snapshot Live' | Should -Match '^b_captures[\\/]001_Cam_1_Snapshot\.jpg$'
        $csv[1].'Snapshot Live' | Should -Be ''
        Test-Path (Join-Path $dir '001_Cam_1_Snapshot.jpg') | Should -BeTrue
    }
}

Describe 'Modules PowerShell (A propos)' {
    It 'module charge depuis l''outil' {
        $r = ConvertTo-ToolkitModuleRow -Name 'MilestonePSTools' -Version '25.2.61' -ModuleBase 'C:\T\Dependencies\MilestonePSTools\25.2.61' `
            -Loaded $true -BundledVersion '25.2.61' -DependenciesPath 'C:\T\Dependencies'
        $r.State | Should -Be 'Loaded'
        $r.FromProject | Should -BeTrue
        $r.Mismatch | Should -BeFalse
        Format-ToolkitModuleRow -Row $r -Strings $script:T | Should -Be "MilestonePSTools 25.2.61 - fourni avec l'outil"
    }
    It 'signale une version differente de celle fournie' {
        $r = ConvertTo-ToolkitModuleRow -Name 'ImportExcel' -Version '7.1.0' -ModuleBase 'C:\Program Files\x' -Loaded $true `
            -BundledVersion '7.8.10' -DependenciesPath 'C:\T\Dependencies'
        $r.Mismatch | Should -BeTrue
        $r.DiagnosticText | Should -Match 'ATTENTION version embarquee 7.8.10'
        Format-ToolkitModuleRow -Row $r -Strings $script:T | Should -Match 'installé sur le PC.*7\.8\.10'
    }
    It 'module installe non charge, puis absent' {
        $i = ConvertTo-ToolkitModuleRow -Name 'MipSdkRedist' -Version '25.2.0' -Loaded $false
        $i.State | Should -Be 'Installed'
        Format-ToolkitModuleRow -Row $i -Strings $script:T | Should -Match 'non chargé'
        $a = ConvertTo-ToolkitModuleRow -Name 'X' -BundledVersion '1.0'
        $a.State | Should -Be 'Absent'
        $a.DiagnosticText | Should -Be 'absent ; version embarquee 1.0'
    }
    It 'liste les modules requis (MipSdkRedist seulement s''il est present)' {
        $names = @(Get-ToolkitModuleVersionRows).Name
        $names | Should -Contain 'MilestonePSTools'
        $names | Should -Contain 'ImportExcel'
    }
    It 'la fenetre Parametres contient le bouton de mise a jour et la liste des modules' {
        $x = Get-Content (Join-Path $PSScriptRoot '..\src\UI\SettingsWindow.xaml') -Raw
        foreach ($n in 'BtnAboutUpdate', 'BtnAboutNotes', 'LblAboutUpdateStatus', 'ListAboutModules', 'BtnAboutCopy', 'LblAboutModules') {
            $x | Should -Match "x:Name=`"$n`""
        }
    }
}

Describe 'Inventaire Excel sans Excel (ImportExcel embarque)' -Skip:(-not ([System.Environment]::OSVersion.Platform -eq 'Win32NT')) {
    BeforeAll {
        # ImportExcel embarque (paquet .nupkg = archive zip), extrait comme le fait l'outil
        $pkg = Get-ChildItem (Join-Path $PSScriptRoot '..\Dependencies\packages') -Filter 'importexcel.*.nupkg' | Select-Object -First 1
        $script:ModDir = Join-Path $TestDrive 'ImportExcel'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($pkg.FullName, $script:ModDir)

        Add-Type -AssemblyName System.Drawing
        $script:Img = Join-Path $TestDrive 'snap.jpg'
        $bmp = [System.Drawing.Bitmap]::new(320, 180)
        $g = [System.Drawing.Graphics]::FromImage($bmp); $g.Clear([System.Drawing.Color]::SteelBlue); $g.Dispose()
        $bmp.Save($script:Img, [System.Drawing.Imaging.ImageFormat]::Jpeg); $bmp.Dispose()
    }
    It 'cree le classeur (plusieurs feuilles, en-tetes accentues, images)' {
        $cols = @(
            [ordered]@{ Name = 'Nom'; Group = 'base'; Header = 'Nom' }
            [ordered]@{ Name = 'IP'; Group = 'base'; Header = 'Adresse IP' }
            [ordered]@{ Name = 'CodecEnreg'; Group = 'stream'; Header = 'Codec (Enreg.)' }
            [ordered]@{ Name = 'Retention'; Group = 'ret'; Header = 'Rétention disponible' }
            [ordered]@{ Name = 'Snapshot'; Group = 'snap'; Header = 'Snapshot Live' }
        )
        $cams = @(for ($i = 1; $i -le 60; $i++) {
            [pscustomobject]@{ Nom = "Caméra $i"; IP = "10.0.0.$i"; CodecEnreg = 'H.264'; Retention = '30 j'; Snapshot = ''
                __Snap = $(if ($i % 10 -eq 0) { $script:Img } else { '' }); __SnapJ7 = ''; __RefImg = '' }
        })
        $xlsx = Join-Path $TestDrive 'out\Liste.xlsx'
        New-Item -ItemType Directory -Path (Split-Path $xlsx) -Force | Out-Null
        $payload = [ordered]@{
            XlsxPath = $xlsx; ImExPath = $script:ModDir; SheetBase = 'Cameras'; RowsPerPage = 25
            SnapCol = 5; SnapJ7Col = 0; RefImgCol = 0
            GroupColors = @{
                base = @{ Bg = 0x44413D; Fg = 0xF4D6CD }; stream = @{ Bg = 0x1D3557; Fg = 0xA8DADC }
                ret  = @{ Bg = 0x1B4332; Fg = 0xA6E3A1 }; snap   = @{ Bg = 0x2D2B55; Fg = 0xCBA6F7 }
            }
            Columns = $cols; Cameras = $cams
        }
        $work = Join-Path $TestDrive 'work'
        New-Item -ItemType Directory -Path $work -Force | Out-Null
        $res = Invoke-ToolkitXlsxProcess -ScriptText $script:ToolkitInventoryXlsxBuilder -Payload $payload -WorkDir $work -OutputPath $xlsx
        $res.Error | Should -BeNullOrEmpty
        $res.Ok | Should -BeTrue
        Test-Path $xlsx | Should -BeTrue
        # Lecture du classeur : 3 feuilles de 25 / 25 / 10 cameras
        $zip = [System.IO.Compression.ZipFile]::OpenRead($xlsx)
        try { @($zip.Entries | Where-Object FullName -like 'xl/worksheets/sheet*.xml').Count | Should -Be 3 }
        finally { $zip.Dispose() }
    }
    It 'rapporte une erreur lisible si le module est introuvable' {
        $work = Join-Path $TestDrive 'work2'
        New-Item -ItemType Directory -Path $work -Force | Out-Null
        $payload = [ordered]@{ XlsxPath = (Join-Path $TestDrive 'x.xlsx'); ImExPath = (Join-Path $TestDrive 'nulle-part'); Columns = @(); Cameras = @() }
        $res = Invoke-ToolkitXlsxProcess -ScriptText $script:ToolkitInventoryXlsxBuilder -Payload $payload -WorkDir $work -OutputPath (Join-Path $TestDrive 'x.xlsx')
        $res.Ok | Should -BeFalse
        $res.Error | Should -Match 'ligne \d+'
    }
}

Describe 'Fenetres de choix demandees a la fenetre principale' {
    BeforeAll {
        function Show-ExportColumnSelector { param($AppRoot, $SelectedPresetId) "direct:$AppRoot" }
    }
    AfterEach {
        $script:ToolkitInBackground = $false
        $script:TaskSync = $null
    }
    It 'appelle la fenetre directement hors arriere-plan' {
        $script:ToolkitInBackground = $false
        Invoke-ToolkitUiRequest -Command 'Show-ExportColumnSelector' -Arguments @{ AppRoot = 'X' } | Should -Be 'direct:X'
    }
    It 'refuse une commande hors liste' {
        { Invoke-ToolkitUiRequest -Command 'Remove-Item' } | Should -Throw
    }
    It 'en arriere-plan, depose la demande et attend la reponse de la fenetre' {
        $script:ToolkitInBackground = $true
        $script:TaskSync = New-ToolkitTaskSync
        # Fenetre principale simulee par un autre fil
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($s)
            $limit = [DateTime]::Now.AddSeconds(10)
            while (-not $s.UiRequest -and [DateTime]::Now -lt $limit) { Start-Sleep -Milliseconds 20 }
            $req = $s.UiRequest; $s.UiRequest = $null
            $s.UiResponse = @{ Id = $req.Id; Result = "ui:$($req.Arguments.AppRoot)"; Error = $null }
        }).AddArgument($script:TaskSync)
        $h = $ps.BeginInvoke()
        try {
            Invoke-ToolkitUiRequest -Command 'Show-ExportColumnSelector' -Arguments @{ AppRoot = 'Y' } -PollMilliseconds 20 | Should -Be 'ui:Y'
            $script:TaskSync.Step | Should -BeNullOrEmpty
        }
        finally { [void]$ps.EndInvoke($h); $ps.Dispose() }
    }
    It 'rend la main si la tache est annulee pendant l''attente' {
        $script:ToolkitInBackground = $true
        $script:TaskSync = New-ToolkitTaskSync
        $script:TaskSync.CancelRequested = $true
        Invoke-ToolkitUiRequest -Command 'Show-ExportColumnSelector' -PollMilliseconds 20 | Should -BeNullOrEmpty
        $script:TaskSync.UiRequest | Should -BeNullOrEmpty
    }
    It 'les actions n''ouvrent plus de fenetre directement' {
        $dir = Join-Path $PSScriptRoot '..\src\Actions'
        foreach ($p in '= Show-ExportColumnSelector', '= Show-CameraGroupSelector', '= Show-AlarmBuilderDialog') {
            @(Select-String -Path (Join-Path $dir '*.ps1') -SimpleMatch -Pattern $p).Count | Should -Be 0 -Because $p
        }
    }
}

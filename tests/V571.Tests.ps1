# Tests v5.7.1-5.7.3 : nom Milestone XTool, depot MilestoneXTool, lanceur unique, version dans les noms de fichiers, dossier renomme apres mise a jour.

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    $script:RootPath = Split-Path $script:SrcPath -Parent
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\Settings.ps1')
    . (Join-Path $script:SrcPath 'Core\UpdateCheck.ps1')
    . (Join-Path $script:SrcPath 'Core\Updater.ps1')
    $script:UpdaterLog = Join-Path $TestDrive 'updater.log'
    $script:Hash = 'a' * 64
}

Describe 'Depot de confiance' {
    It 'accepte le depot, refuse un autre' {
        Test-TrustedUpdateUrl 'https://api.github.com/repos/tonym1109/MilestoneXTool/zipball/v5.7.3' | Should -BeTrue
        Test-TrustedUpdateUrl 'https://github.com/tonym1109/MilestoneXTool/releases/download/v5.7.3/MilestoneXTool-5.7.3.zip' | Should -BeTrue
        Test-TrustedUpdateUrl 'https://github.com/tonym1109/MilestoneXToolEvil/releases/download/v1/x.zip' | Should -BeFalse
        Test-TrustedUpdateUrl 'https://github.com/someone/MilestoneXTool/releases/download/v1/x.zip' | Should -BeFalse
    }
    It 'fichier joint -> hote des fichiers GitHub' {
        $start = 'https://github.com/tonym1109/MilestoneXTool/releases/download/v5.7.3/MilestoneXTool-5.7.3.zip'
        Test-TrustedUpdateRedirect -Url 'https://release-assets.githubusercontent.com/x/y' -StartUrl $start | Should -BeTrue
        Test-TrustedUpdateRedirect -Url 'https://release-assets.githubusercontent.com/x/y' -StartUrl 'https://github.com/tonym1109/MilestoneXTool/archive/x.zip' | Should -BeFalse
    }
}

Describe 'Fichier joint a la release' {
    BeforeAll {
        $script:Remote = "`$script:AppVersion = '5.8.0'"
        function New-Release([string[]]$Assets) {
            [pscustomobject]@{
                tag_name = 'v5.8.0'; zipball_url = 'https://api.github.com/repos/tonym1109/MilestoneXTool/zipball/v5.8.0'
                body = "notes`nsha256: $($script:Hash)`nsha256-asset: $($script:Hash)"
                assets = @($Assets | ForEach-Object { [pscustomobject]@{ name = $_ } })
            }
        }
    }
    It 'nom du fichier joint' { Get-ToolkitUpdateAssetName -Version 'v5.8.0' | Should -Be 'MilestoneXTool-5.8.0.zip' }
    It 'fichier joint present : lien releases/download' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent $script:Remote -CurrentVersion '5.7.3' -Release (New-Release 'MilestoneXTool-5.8.0.zip')
        $r.Update.ZipUrl | Should -Match '/MilestoneXTool-5\.8\.0\.zip$'
    }
    It 'sans fichier joint : zipball' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent $script:Remote -CurrentVersion '5.7.3' -Release (New-Release @())
        $r.Update.ZipUrl | Should -Match 'MilestoneXTool/zipball'
    }
}

Describe 'Lanceur' {
    It 'archive valide seulement avec le lanceur' {
        $base = @('src/App.ps1', 'src/Version.ps1', 'src/Bootstrap.ps1', 'src/Core/Updater.ps1')
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        foreach ($f in $base + 'Demarrer Milestone XTool.bat') { New-Item -ItemType File -Path (Join-Path $root $f) -Force | Out-Null }
        @(Test-UpdateArchiveLayout -Root $root).Count | Should -Be 0
        Remove-Item (Join-Path $root 'Demarrer Milestone XTool.bat')
        Test-UpdateArchiveLayout -Root $root | Should -Contain 'Demarrer Milestone XTool.bat'
    }
    It 'le depot livre un seul lanceur' {
        Test-Path (Join-Path $script:RootPath 'Demarrer Milestone XTool.bat') | Should -BeTrue
        Test-Path (Join-Path $script:RootPath 'Demarrer Milestone Toolkit.bat') | Should -BeFalse
        $list = Get-Content (Join-Path $script:RootPath 'release-files.txt')
        $list | Should -Contain 'Demarrer Milestone XTool.bat'
        $list | Should -Not -Contain 'Demarrer Milestone Toolkit.bat'
    }
    It 'supprime l ancien relais (5.7.1-5.7.2), jamais un autre fichier du meme nom' {
        $root = Join-Path $TestDrive ([guid]::NewGuid()); New-Item -ItemType Directory $root | Out-Null
        $old = Join-Path $root 'Demarrer Milestone Toolkit.bat'
        Set-Content $old "@echo off`r`ncall `"%~dp0Demarrer Milestone XTool.bat`" %*"
        Remove-LegacyLauncher -AppRoot $root | Should -BeTrue
        Test-Path $old | Should -BeFalse
        Set-Content $old "@echo off`r`necho lanceur personnel"
        Remove-LegacyLauncher -AppRoot $root | Should -BeFalse
        Test-Path $old | Should -BeTrue
    }
}

Describe 'Dossier renomme apres une mise a jour' {
    It 'suit la version seulement si le nom finit par la version installee' {
        Get-VersionedFolderName 'MilestoneXTool-5.7.1' '5.7.1' '5.8.0' | Should -Be 'MilestoneXTool-5.8.0'
        Get-VersionedFolderName 'Outil_v5.7.1' '5.7.1' '5.8.0' | Should -Be 'Outil_v5.8.0'
        Get-VersionedFolderName 'MilestoneXTool' '5.7.1' '5.8.0' | Should -BeNullOrEmpty
        Get-VersionedFolderName 'MilestoneXTool-5.7.10' '5.7.1' '5.8.0' | Should -BeNullOrEmpty
        Get-VersionedFolderName 'MilestoneXTool-5.7.1' '5.7.1' '5.7.1' | Should -BeNullOrEmpty
    }
    It 'renomme le dossier, garde le nom si la place est prise' {
        $parent = Join-Path $TestDrive ([guid]::NewGuid())
        $old = Join-Path $parent 'MilestoneXTool-5.7.1'; New-Item -ItemType Directory $old -Force | Out-Null
        $new = Rename-VersionedFolder -Target $old -OldVersion '5.7.1' -NewVersion '5.8.0'
        Split-Path -Leaf $new | Should -Be 'MilestoneXTool-5.8.0'
        Test-Path $new | Should -BeTrue
        New-Item -ItemType Directory (Join-Path $parent 'MilestoneXTool-5.9.0') | Out-Null
        $kept = Rename-VersionedFolder -Target $new -OldVersion '5.8.0' -NewVersion '5.9.0'
        $kept | Should -Be ([System.IO.Path]::GetFullPath($new))
    }
    It 'lit la version d un dossier' {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory (Join-Path $root 'src') -Force | Out-Null
        Set-Content (Join-Path $root 'src\Version.ps1') "`$script:AppVersion = '5.7.1'"
        Get-UpdaterVersion -Root $root | Should -Be '5.7.1'
    }
}

Describe 'Version dans les noms de fichiers' {
    It 'rapports : _v<version> a la fin du nom' {
        $d = Join-Path $TestDrive 'out'
        Split-Path -Leaf (New-OutputFilePath -Directory $d -FileName 'Inventaire.html' -Timestamp -Now ([datetime]'2026-12-16 14:30') -Version '5.7.1') |
            Should -Be 'Inventaire_2026-12-16_1430_v5.7.1.html'
        Split-Path -Leaf (New-OutputFilePath -Directory $d -FileName 'Inventaire.html' -Version '5.7.1') | Should -Be 'Inventaire_v5.7.1.html'
        Split-Path -Leaf (New-OutputFilePath -Directory $d -FileName 'Inventaire.html' -Version '') | Should -Be 'Inventaire.html'
    }
    It 'dossier de sortie choisi dans l outil : enregistre en relatif' {
        $root = Join-Path $TestDrive 'MilestoneXTool-5.7.1'
        ConvertTo-ToolkitRelativePath -AppRoot $root -Path (Join-Path $root 'Output/Client') | Should -Be './Output/Client'
        ConvertTo-ToolkitRelativePath -AppRoot $root -Path $root | Should -Be '.'
        $other = Join-Path $TestDrive 'Audits'
        ConvertTo-ToolkitRelativePath -AppRoot $root -Path $other | Should -Be $other
        ConvertTo-ToolkitRelativePath -AppRoot $root -Path "$root-old" | Should -Be "$root-old"
        ConvertTo-ToolkitRelativePath -AppRoot $root -Path './Output' | Should -Be './Output'
    }
    It 'archive de release : dossier racine MilestoneXTool-<version>, un seul nom de fichier' {
        $wf = Get-Content -Raw (Join-Path $script:RootPath '.github/workflows/release-sha256.yml')
        $wf | Should -Match 'MilestoneXTool-\$VER'
        $wf | Should -Not -Match 'MilestoneToolkit'
    }
}

Describe 'Nom de l outil' {
    It 'Milestone XTool dans la fenetre et les textes' {
        $script:T.MW_AppTitle | Should -Match '^Milestone XTool'
        Get-Content -Raw (Join-Path $script:SrcPath 'UI\MainWindow.xaml') | Should -Not -Match 'Milestone Toolkit'
        Get-Content -Raw (Join-Path $script:SrcPath 'Lang\en.ps1') | Should -Not -Match 'Milestone Toolkit'
    }
}

Describe 'Depot renomme (v5.7.2)' {
    It 'interroge le depot MilestoneXTool' {
        $script:TrustedUpdateRepo | Should -Be 'tonym1109/MilestoneXTool'
        (Get-ToolkitUpdateLinks).VersionUrl | Should -Be 'https://raw.githubusercontent.com/tonym1109/MilestoneXTool/main/src/Version.ps1'
    }
    It 'les liens du README et de A propos visent le nouveau depot' {
        Get-Content -Raw (Join-Path $script:RootPath 'README.md') | Should -Not -Match 'github\.com/tonym1109/MilestonePSTools'
        Get-Content -Raw (Join-Path $script:SrcPath 'Core\Show-SettingsWindow.ps1') | Should -Match "ToolkitProjectUrl = 'https://github.com/tonym1109/MilestoneXTool'"
    }
}

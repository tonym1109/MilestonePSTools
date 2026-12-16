# Tests v5.8.0 : icone de l'outil, raccourci MilestoneXTool, lanceur MilestoneXTool.bat.

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    $script:RootPath = Split-Path $script:SrcPath -Parent
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\UpdateCheck.ps1')
    . (Join-Path $script:SrcPath 'Core\Shortcut.ps1')
    $script:Root = 'C:\Outils\MilestoneXTool-5.8.0'
    $script:Spec = Get-ToolkitShortcutSpec -AppRoot $script:Root
}

Describe 'Lanceur MilestoneXTool.bat' {
    It 'le depot livre un seul lanceur, sous le nouveau nom' {
        Test-Path (Join-Path $script:RootPath 'MilestoneXTool.bat') | Should -BeTrue
        @(Get-ChildItem -LiteralPath $script:RootPath -Filter '*.bat' -File).Count | Should -Be 1
        $list = Get-Content (Join-Path $script:RootPath 'release-files.txt')
        $list | Should -Contain 'MilestoneXTool.bat'
        $list | Where-Object { $_ -match 'Demarrer' } | Should -BeNullOrEmpty
    }
    It 'plus aucune trace de l ancien nom dans le code' {
        Get-ChildItem -LiteralPath $script:SrcPath -Recurse -File |
            Select-String -Pattern 'Demarrer Milestone' -SimpleMatch | Should -BeNullOrEmpty
        Get-Command Remove-LegacyLauncher -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
    It 'archive de mise a jour : n importe quel lanceur .bat suffit' {
        $base = @('src/App.ps1', 'src/Version.ps1', 'src/Bootstrap.ps1', 'src/Core/Updater.ps1')
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        foreach ($f in $base + 'MilestoneXTool.bat') { New-Item -ItemType File -Path (Join-Path $root $f) -Force | Out-Null }
        @(Test-UpdateArchiveLayout -Root $root).Count | Should -Be 0
        Rename-Item (Join-Path $root 'MilestoneXTool.bat') 'NomFutur.bat'
        @(Test-UpdateArchiveLayout -Root $root).Count | Should -Be 0
        Remove-Item (Join-Path $root 'NomFutur.bat')
        Test-UpdateArchiveLayout -Root $root | Should -Contain 'MilestoneXTool.bat'
    }
    It 'l updater relance MilestoneXTool.bat, sinon un autre .bat du dossier' {
        $u = Get-Content -Raw (Join-Path $script:SrcPath 'Core\Updater.ps1')
        $u | Should -Match "'MilestoneXTool\.bat'"
        $u | Should -Match "-Filter '\*\.bat'"
    }
    It 'le raccourci cree au demarrage n est jamais versionne' {
        Get-Content (Join-Path $script:RootPath '.gitignore') | Should -Contain '/MilestoneXTool.lnk'
    }
}

Describe 'Icone' {
    It 'le fichier .ico existe, est livre et contient plusieurs tailles' {
        $ico = Join-Path $script:SrcPath 'UI\Assets\MilestoneXTool.ico'
        Test-Path $ico | Should -BeTrue
        $b = [System.IO.File]::ReadAllBytes($ico)
        # En-tete ICO : 0,0 puis type 1 (icone) puis nombre d'images
        $b[0..3] | Should -Be @(0, 0, 1, 0)
        [BitConverter]::ToUInt16($b, 4) | Should -BeGreaterOrEqual 5
        Get-Content (Join-Path $script:RootPath 'release-files.txt') | Should -Contain 'src/'
    }
    It 'toutes les fenetres recoivent l icone' {
        $ui = Get-Content -Raw (Join-Path $script:SrcPath 'Core\UiHelpers.ps1')
        $ui | Should -Match 'function Set-ToolkitWindowIcon'
        $ui | Should -Match 'MergedDictionaries\.Add\(\$theme\)\s+Set-ToolkitWindowIcon -Window \$window'
        $ui | Should -Match "'MilestoneXTool\.ico'"
    }
    It 'l ecran de demarrage dessine la meme icone (voyant orange)' {
        Get-Content -Raw (Join-Path $script:SrcPath 'UI\Launcher.xaml') | Should -Match '#FF8A3D'
    }
}

Describe 'Raccourci : contenu attendu' {
    It 'vise le lanceur, dans le dossier de l outil, avec l icone' {
        $script:Spec.TargetPath | Should -Be ([System.IO.Path]::Combine($script:Root, 'MilestoneXTool.bat'))
        $script:Spec.WorkingDirectory | Should -Be $script:Root
        $script:Spec.IconLocation | Should -Match 'MilestoneXTool\.ico,0$'
        $script:Spec.IconLocation | Should -BeLike "$script:Root*"
        $script:Spec.WindowStyle | Should -Be 7
    }
    It 'ignore une barre oblique finale' {
        (Get-ToolkitShortcutSpec -AppRoot "$script:Root\").TargetPath | Should -Be $script:Spec.TargetPath
    }
}

Describe 'Raccourci : a jour ou non' {
    It 'a jour si cible, dossier et icone correspondent (majuscules ignorees)' {
        $cur = [pscustomobject]@{
            TargetPath = $script:Spec.TargetPath.ToUpperInvariant()
            WorkingDirectory = $script:Spec.WorkingDirectory
            IconLocation = $script:Spec.IconLocation
        }
        Test-ToolkitShortcutCurrent -Current $cur -Spec $script:Spec | Should -BeTrue
    }
    It 'pas a jour : absent, ou dossier renomme apres une mise a jour' {
        Test-ToolkitShortcutCurrent -Current $null -Spec $script:Spec | Should -BeFalse
        $old = Get-ToolkitShortcutSpec -AppRoot 'C:\Outils\MilestoneXTool-5.7.3'
        Test-ToolkitShortcutCurrent -Current $old -Spec $script:Spec | Should -BeFalse
    }
}

Describe 'Raccourci du Bureau : on ne touche qu au notre' {
    It 'remis a jour s il vise un lanceur qui n existe plus (ancien dossier)' {
        Test-ToolkitShortcutAdoptable -CurrentTarget 'C:\Outils\MilestoneXTool-5.7.3\MilestoneXTool.bat' -Spec $script:Spec `
            -Exists { $false } | Should -BeTrue
    }
    It 'remis a jour s il vise deja ce dossier' {
        Test-ToolkitShortcutAdoptable -CurrentTarget $script:Spec.TargetPath -Spec $script:Spec -Exists { $true } | Should -BeTrue
    }
    It 'jamais s il vise une autre installation encore presente' {
        Test-ToolkitShortcutAdoptable -CurrentTarget 'D:\Autre\MilestoneXTool.bat' -Spec $script:Spec `
            -Exists { $true } | Should -BeFalse
    }
    It 'jamais s il vise un autre programme' {
        Test-ToolkitShortcutAdoptable -CurrentTarget 'C:\Programmes\Autre.exe' -Spec $script:Spec -Exists { $false } | Should -BeFalse
        Test-ToolkitShortcutAdoptable -CurrentTarget '' -Spec $script:Spec | Should -BeFalse
    }
}

Describe 'Raccourcis au demarrage (Update-ToolkitShortcuts)' {
    BeforeEach {
        $script:App = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType File -Path (Join-Path $script:App 'MilestoneXTool.bat') -Force | Out-Null
        $script:Writes = [System.Collections.Generic.List[string]]::new()
        Mock Test-ToolkitShortcutSupported { $true }
        Mock Write-ToolkitShortcut { $script:Writes.Add($Path) }
        Mock Get-ToolkitDesktopShortcutPath { 'BUREAU\MilestoneXTool.lnk' }
    }
    It 'cree le raccourci du dossier, ne cree pas celui du Bureau' {
        Mock Read-ToolkitShortcut { $null }
        $w = @(Update-ToolkitShortcuts -AppRoot $script:App)
        $w.Count | Should -Be 1
        $w[0] | Should -Be ([System.IO.Path]::Combine($script:App, 'MilestoneXTool.lnk'))
    }
    It 'ne reecrit rien si tout est a jour' {
        Mock Read-ToolkitShortcut { Get-ToolkitShortcutSpec -AppRoot $script:App }
        @(Update-ToolkitShortcuts -AppRoot $script:App).Count | Should -Be 0
        $script:Writes.Count | Should -Be 0
    }
    It 'repare le raccourci du Bureau apres renommage du dossier' {
        Mock Read-ToolkitShortcut { Get-ToolkitShortcutSpec -AppRoot $script:App } -ParameterFilter { $Path -notlike 'BUREAU*' }
        Mock Read-ToolkitShortcut { Get-ToolkitShortcutSpec -AppRoot (Join-Path $TestDrive 'disparu-5.7.3') } -ParameterFilter { $Path -like 'BUREAU*' }
        $w = @(Update-ToolkitShortcuts -AppRoot $script:App)
        $w | Should -Be @('BUREAU\MilestoneXTool.lnk')
    }
    It 'ne fait rien hors Windows ou sans lanceur' {
        Mock Test-ToolkitShortcutSupported { $false }
        @(Update-ToolkitShortcuts -AppRoot $script:App).Count | Should -Be 0
        Mock Test-ToolkitShortcutSupported { $true }
        Mock Read-ToolkitShortcut { $null }
        @(Update-ToolkitShortcuts -AppRoot (Join-Path $TestDrive 'vide')).Count | Should -Be 0
    }
}

Describe 'Branchements' {
    It 'Bootstrap met les raccourcis a jour, App charge Shortcut.ps1' {
        Get-Content -Raw (Join-Path $script:SrcPath 'Bootstrap.ps1') | Should -Match 'Update-ToolkitShortcuts -AppRoot \$AppRoot'
        Get-Content -Raw (Join-Path $script:SrcPath 'Bootstrap.ps1') | Should -Match "'Shortcut'"
        Get-Content -Raw (Join-Path $script:SrcPath 'App.ps1') | Should -Match "'Shortcut'"
    }
    It 'bouton Raccourci sur le Bureau, textes fr et en' {
        Get-Content -Raw (Join-Path $script:SrcPath 'UI\SettingsWindow.xaml') | Should -Match 'x:Name="BtnDesktopShortcut"'
        foreach ($lang in 'fr', 'en') {
            $T = $null; . (Join-Path $script:SrcPath "Lang\$lang.ps1")
            foreach ($k in 'AB_BtnDesktopShortcut', 'AB_DesktopShortcutTip', 'AB_DesktopShortcutDone', 'AB_DesktopShortcutFailed') {
                $script:T[$k] | Should -Not -BeNullOrEmpty
            }
        }
    }
}

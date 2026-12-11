# Tests des fonctions pures de src/Core/UiHelpers.ps1 (sans WPF).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\UiHelpers.ps1')
    $script:Primary   = [pscustomobject]@{ Left = 0; Top = 0; Width = 1920; Height = 1040 }
    $script:Secondary = [pscustomobject]@{ Left = 1920; Top = 0; Width = 1280; Height = 984 }
}

Describe 'ConvertTo-XamlText' {
    It 'protege les caracteres speciaux du XML' {
        ConvertTo-XamlText 'A & B <c> "d"' | Should -Be 'A &amp; B &lt;c&gt; &quot;d&quot;'
    }
    It 'laisse les accents intacts' {
        ConvertTo-XamlText 'Caméras désactivées' | Should -Be 'Caméras désactivées'
    }
    It 'accepte un texte vide' {
        ConvertTo-XamlText '' | Should -Be ''
    }
}

Describe 'Get-SafeWindowPlacement' {
    It 'retourne $null si rien n est memorise' {
        Get-SafeWindowPlacement -Saved @{ width = 0; height = 0 } -WorkAreas @($script:Primary) | Should -BeNullOrEmpty
        Get-SafeWindowPlacement -Saved $null -WorkAreas @($script:Primary) | Should -BeNullOrEmpty
    }
    It 'retourne $null sans ecran connu' {
        Get-SafeWindowPlacement -Saved @{ left = 0; top = 0; width = 800; height = 600 } -WorkAreas @() | Should -BeNullOrEmpty
    }
    It 'conserve une position visible' {
        $p = Get-SafeWindowPlacement -Saved @{ left = 100; top = 50; width = 1200; height = 800; maximized = $true } -WorkAreas @($script:Primary)
        $p.Left | Should -Be 100
        $p.Top | Should -Be 50
        $p.Width | Should -Be 1200
        $p.Maximized | Should -BeTrue
    }
    It 'garde la fenetre sur le second ecran s il est branche' {
        $p = Get-SafeWindowPlacement -Saved @{ left = 2000; top = 10; width = 1000; height = 700 } -WorkAreas @($script:Primary, $script:Secondary)
        $p.Left | Should -Be 2000
    }
    It 'recentre sur l ecran principal si le second ecran est debranche' {
        $p = Get-SafeWindowPlacement -Saved @{ left = 2000; top = 10; width = 1000; height = 700 } -WorkAreas @($script:Primary)
        $p.Left | Should -Be 460
        $p.Top | Should -Be 170
    }
    It 'recentre une fenetre dont la barre de titre est au-dessus de l ecran' {
        $p = Get-SafeWindowPlacement -Saved @{ left = 100; top = -500; width = 1000; height = 700 } -WorkAreas @($script:Primary)
        $p.Top | Should -BeGreaterOrEqual 0
    }
    It 'reduit une fenetre plus grande que l ecran (768 px a 125 %)' {
        $small = [pscustomobject]@{ Left = 0; Top = 0; Width = 1093; Height = 582 }
        $p = Get-SafeWindowPlacement -Saved @{ left = 0; top = 0; width = 1280; height = 800 } -WorkAreas @($small)
        $p.Width | Should -Be 1093
        $p.Height | Should -Be 582
    }
    It 'ramene dans l ecran une fenetre qui deborde a droite' {
        $p = Get-SafeWindowPlacement -Saved @{ left = 1500; top = 0; width = 1000; height = 700 } -WorkAreas @($script:Primary)
        ($p.Left + $p.Width) | Should -BeLessOrEqual 1920
    }
}

Describe 'Boite de dialogue commune' {
    It 'le XAML de la boite de dialogue est un XML valide' {
        { [xml]$script:ToolkitDialogXaml } | Should -Not -Throw
    }
    It 'n utilise que des ressources du theme' {
        $theme = Get-Content (Join-Path $PSScriptRoot '..\src\UI\Theme.xaml') -Raw
        $keys  = [regex]::Matches($theme, 'x:Key="([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
        $refs  = [regex]::Matches($script:ToolkitDialogXaml, '\{DynamicResource\s+([A-Za-z0-9_]+)\}') | ForEach-Object { $_.Groups[1].Value }
        @($refs | Where-Object { $_ -notin $keys }) | Should -BeNullOrEmpty
    }
}

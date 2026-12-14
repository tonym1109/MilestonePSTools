# Tests des plages de versions des modules requis (RequiredModules.ps1 / ModuleSetup.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\RequiredModules.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\ModuleSetup.ps1')
}

Describe 'Get-RequiredModules' {
    It 'definit une plage de versions lisible pour chaque module' {
        foreach ($m in Get-RequiredModules) {
            [version]$m.MinimumVersion | Should -BeLessThan ([version]$m.MaximumVersion) -Because $m.Name
        }
    }
}

Describe 'Test-ModuleVersionInRange' {
    It 'accepte les bornes et l interieur de la plage' {
        Test-ModuleVersionInRange -Version '23.2.0' -MinimumVersion '23.2.0' -MaximumVersion '25.99.99' | Should -BeTrue
        Test-ModuleVersionInRange -Version '24.1.27' -MinimumVersion '23.2.0' -MaximumVersion '25.99.99' | Should -BeTrue
        Test-ModuleVersionInRange -Version '25.99.99' -MinimumVersion '23.2.0' -MaximumVersion '25.99.99' | Should -BeTrue
    }
    It 'refuse une version trop ancienne, trop recente ou illisible' {
        Test-ModuleVersionInRange -Version '22.3.1' -MinimumVersion '23.2.0' -MaximumVersion '25.99.99' | Should -BeFalse
        Test-ModuleVersionInRange -Version '26.0.0' -MinimumVersion '23.2.0' -MaximumVersion '25.99.99' | Should -BeFalse
        Test-ModuleVersionInRange -Version 'abc' -MinimumVersion '1.0' -MaximumVersion '2.0' | Should -BeFalse
        Test-ModuleVersionInRange -Version '' | Should -BeFalse
    }
    It 'ignore une borne absente' {
        Test-ModuleVersionInRange -Version '99.0' -MinimumVersion '1.0' | Should -BeTrue
        Test-ModuleVersionInRange -Version '0.1' -MaximumVersion '1.0' | Should -BeTrue
    }
}

Describe 'Plage MilestonePSTools' {
    It 'exige 24.2.12 (alarmes) et recommande 25.2.61' {
        $m = Get-RequiredModuleSpec -Name 'MilestonePSTools'
        $m.MinimumVersion | Should -Be '24.2.12'
        $m.MaximumVersion | Should -Be '25.99.99'
        $m.RecommendedVersion | Should -Be '25.2.61'
        Test-ModuleVersionInRange -Version $m.RecommendedVersion -MinimumVersion $m.MinimumVersion -MaximumVersion $m.MaximumVersion | Should -BeTrue
    }
}

Describe 'Test-ModuleVersionBelowRecommended' {
    It 'signale une version plus ancienne que la recommandee' {
        Test-ModuleVersionBelowRecommended -Version '24.2.12' -RecommendedVersion '25.2.61' | Should -BeTrue
        Test-ModuleVersionBelowRecommended -Version '25.2.38' -RecommendedVersion '25.2.61' | Should -BeTrue
    }
    It 'accepte la version recommandee ou plus recente' {
        Test-ModuleVersionBelowRecommended -Version '25.2.61' -RecommendedVersion '25.2.61' | Should -BeFalse
        Test-ModuleVersionBelowRecommended -Version '25.3.1' -RecommendedVersion '25.2.61' | Should -BeFalse
    }
    It 'ne signale rien sans recommandation ou avec une version illisible' {
        Test-ModuleVersionBelowRecommended -Version '1.0' -RecommendedVersion '' | Should -BeFalse
        Test-ModuleVersionBelowRecommended -Version 'abc' -RecommendedVersion '25.2.61' | Should -BeFalse
    }
}

Describe 'Format-ModuleVersionRange' {
    It 'affiche la borne haute en x' {
        Format-ModuleVersionRange -MinimumVersion '7.1.0' -MaximumVersion '7.99.99' | Should -Be '7.1.0 - 7.x'
    }
}

Describe 'Get-ModuleVersionParameters' {
    It 'donne MinimumVersion et MaximumVersion pour Install-Module' {
        $p = Get-ModuleVersionParameters -Name 'ImportExcel'
        $p.MinimumVersion | Should -Be (Get-RequiredModuleSpec -Name 'ImportExcel').MinimumVersion
        $p.MaximumVersion | Should -Be (Get-RequiredModuleSpec -Name 'ImportExcel').MaximumVersion
        (Get-ModuleVersionParameters -Name 'Inconnu').Count | Should -Be 0
    }
}

Describe 'Get-ModuleStatus' {
    It 'retient la version la plus recente dans la plage' {
        Mock Get-Module {
            @([pscustomobject]@{ Name = 'ImportExcel'; Version = [version]'8.0.0' },
              [pscustomobject]@{ Name = 'ImportExcel'; Version = [version]'7.8.4' })
        }
        $st = Get-ModuleStatus -Name 'ImportExcel'
        $st.Found | Should -BeTrue
        $st.Version | Should -Be '7.8.4'
        $st.InRange | Should -BeTrue
    }
    It 'signale une version installee hors plage sans la bloquer' {
        Mock Get-Module { @([pscustomobject]@{ Name = 'ImportExcel'; Version = [version]'6.5.0' }) }
        $st = Get-ModuleStatus -Name 'ImportExcel'
        $st.Found | Should -BeTrue
        $st.InRange | Should -BeFalse
        $st.Range | Should -Match '^7\.'
    }
    It 'signale une version dans la plage mais plus ancienne que la recommandee' {
        Mock Get-Module { @([pscustomobject]@{ Name = 'MilestonePSTools'; Version = [version]'24.2.12' }) }
        $st = Get-ModuleStatus -Name 'MilestonePSTools'
        $st.InRange | Should -BeTrue
        $st.BelowRecommended | Should -BeTrue
        $st.Recommended | Should -Be '25.2.61'
    }
    It 'ne signale rien avec la version recommandee' {
        Mock Get-Module { @([pscustomobject]@{ Name = 'MilestonePSTools'; Version = [version]'25.2.61' }) }
        (Get-ModuleStatus -Name 'MilestonePSTools').BelowRecommended | Should -BeFalse
    }
    It 'ne cumule pas hors plage et recommandation' {
        Mock Get-Module { @([pscustomobject]@{ Name = 'MilestonePSTools'; Version = [version]'23.2.0' }) }
        $st = Get-ModuleStatus -Name 'MilestonePSTools'
        $st.InRange | Should -BeFalse
        $st.BelowRecommended | Should -BeFalse
    }
    It 'lit la version du cache hors ligne' {
        $deps = Join-Path $TestDrive 'Dependencies'
        New-Item -ItemType Directory -Path (Join-Path $deps 'ImportExcel') -Force | Out-Null
        "@{ ModuleVersion = '7.8.4' }" | Set-Content (Join-Path $deps 'ImportExcel/ImportExcel.psd1')
        $st = Get-ModuleStatus -Name 'ImportExcel' -DependenciesPath $deps
        $st.Source | Should -Be 'cache'
        $st.Version | Should -Be '7.8.4'
        $st.InRange | Should -BeTrue
    }
}

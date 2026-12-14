# Tests de la liste des modules requis (RequiredModules.ps1) : les versions viennent
# du manifeste des paquets embarques (source unique de verite).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\RequiredModules.ps1')
}

Describe 'Get-RequiredModules' {
    It 'liste MilestonePSTools et ImportExcel avec leur cle de traduction' {
        $m = @(Get-RequiredModules)
        $m.Name | Should -Be @('MilestonePSTools', 'ImportExcel')
        $m.DescriptionKey | Should -Be @('LN_ModuleMilestone', 'LN_ModuleExcel')
    }
    It 'lit la version embarquee dans le manifeste du projet' {
        (Get-RequiredModuleSpec -Name 'MilestonePSTools').Version | Should -Be '25.2.61'
    }
    It 'manifeste absent : version vide (le chargeur passe alors au secours)' {
        $m = Get-RequiredModuleSpec -Name 'MilestonePSTools' -DependenciesPath (Join-Path $TestDrive 'rien')
        $m.Version | Should -Be ''
    }
    It 'manifeste illisible : version vide sans erreur' {
        $pk = Join-Path $TestDrive 'casse/packages'
        New-Item -ItemType Directory -Path $pk -Force | Out-Null
        'pas du json' | Set-Content (Join-Path $pk 'manifest.json')
        (Get-RequiredModuleSpec -Name 'ImportExcel' -DependenciesPath (Join-Path $TestDrive 'casse')).Version | Should -Be ''
    }
    It 'module inconnu : rien' {
        Get-RequiredModuleSpec -Name 'Inconnu' | Should -BeNullOrEmpty
    }
}

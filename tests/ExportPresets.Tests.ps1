# Tests des prereglages d'export (src/Core/ExportPresets.ps1)
# et de la detection du cache hors ligne (src/Core/RequiredModules.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\ExportPresets.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\RequiredModules.ps1')
}

Describe 'Prereglages integres' {
    It 'ne contiennent que des colonnes connues' {
        $keys = Get-ExportColumnKeys
        foreach ($p in Get-BuiltInExportPresets) {
            foreach ($c in $p.Columns) { $keys | Should -Contain $c }
        }
    }
    It 'n incluent jamais le mot de passe' {
        foreach ($p in Get-BuiltInExportPresets) { $p.Columns | Should -Not -Contain 'MotDePasse' }
    }
    It 'ont des identifiants uniques' {
        $ids = (Get-BuiltInExportPresets).Id
        ($ids | Select-Object -Unique).Count | Should -Be $ids.Count
    }
}

Describe 'Prereglages utilisateur' {
    BeforeEach {
        $script:root = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:root | Out-Null
    }
    AfterEach { Remove-Item $script:root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'liste vide au depart' {
        @(Get-UserExportPresets -AppRoot $script:root).Count | Should -Be 0
    }
    It 'enregistre et relit un prereglage (ordre canonique, sans doublon)' {
        Save-UserExportPreset -AppRoot $script:root -Name 'Audit client' -Columns 'IP','Nom','IP','Inconnue' -RowsPerPage 25 | Out-Null
        $p = @(Get-UserExportPresets -AppRoot $script:root)
        $p.Count          | Should -Be 1
        $p[0].Name        | Should -Be 'Audit client'
        $p[0].Columns     | Should -Be @('Nom','IP')
        $p[0].RowsPerPage | Should -Be 25
    }
    It 'retire toujours le mot de passe' {
        Save-UserExportPreset -AppRoot $script:root -Name 'X' -Columns 'Nom','MotDePasse' | Out-Null
        (Get-UserExportPresets -AppRoot $script:root)[0].Columns | Should -Not -Contain 'MotDePasse'
    }
    It 'remplace un prereglage du meme nom' {
        Save-UserExportPreset -AppRoot $script:root -Name 'Audit' -Columns 'Nom' | Out-Null
        Save-UserExportPreset -AppRoot $script:root -Name 'audit' -Columns 'IP' | Out-Null
        $p = @(Get-UserExportPresets -AppRoot $script:root)
        $p.Count      | Should -Be 1
        $p[0].Columns | Should -Be @('IP')
    }
    It 'supprime un prereglage' {
        Save-UserExportPreset -AppRoot $script:root -Name 'A' -Columns 'Nom' | Out-Null
        Save-UserExportPreset -AppRoot $script:root -Name 'B' -Columns 'Nom' | Out-Null
        Remove-UserExportPreset -AppRoot $script:root -Name 'A'
        (Get-UserExportPresets -AppRoot $script:root).Name | Should -Be @('B')
    }
    It 'refuse un prereglage sans colonne valide' {
        { Save-UserExportPreset -AppRoot $script:root -Name 'Vide' -Columns 'MotDePasse' } | Should -Throw
    }
    It 'ecrit un tableau JSON plat (pas de [[...]] sous PowerShell 5.1)' {
        Save-UserExportPreset -AppRoot $script:root -Name 'Solo' -Columns 'Nom' | Out-Null
        $txt = (Get-Content (Get-ExportPresetFile -AppRoot $script:root) -Raw).Trim()
        $txt | Should -Match '^\[\s*\{'
    }
    It 'relit un fichier imbrique [[...]] ecrit par la v5.0.0' {
        $f = Get-ExportPresetFile -AppRoot $script:root
        New-Item -ItemType Directory -Path (Split-Path $f) -Force | Out-Null
        '[[{"name":"A","columns":["Nom"],"rowsPerPage":0},{"name":"B","columns":["Nom"],"rowsPerPage":0}]]' | Set-Content $f
        (Get-UserExportPresets -AppRoot $script:root).Name | Should -Be @('A', 'B')
    }
    It 'ignore un fichier corrompu' {
        $f = Get-ExportPresetFile -AppRoot $script:root
        New-Item -ItemType Directory -Path (Split-Path $f) -Force | Out-Null
        'pas du json' | Set-Content $f
        @(Get-UserExportPresets -AppRoot $script:root).Count | Should -Be 0
    }
}

Describe 'Get-OfflineCacheState' {
    BeforeEach {
        $script:deps = Join-Path ([System.IO.Path]::GetTempPath()) ("deps_" + [guid]::NewGuid().ToString('N'))
    }
    AfterEach { Remove-Item $script:deps -Recurse -Force -ErrorAction SilentlyContinue }

    It 'sans dossier : rien en cache, pas de mode hors ligne' {
        $s = Get-OfflineCacheState -DependenciesPath $script:deps
        $s.Exists     | Should -BeFalse
        $s.IsComplete | Should -BeFalse
    }
    It 'cache partiel : pas de mode hors ligne (bug corrige de la v4)' {
        New-Item -ItemType Directory -Path (Join-Path $script:deps 'ImportExcel') -Force | Out-Null
        $s = Get-OfflineCacheState -DependenciesPath $script:deps
        $s.Exists     | Should -BeTrue
        $s.IsComplete | Should -BeFalse
        $s.Missing    | Should -Contain 'MilestonePSTools'
    }
    It 'cache complet (dossiers ou archives) : mode hors ligne' {
        New-Item -ItemType Directory -Path (Join-Path $script:deps 'MilestonePSTools') -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $script:deps 'ImportExcel.nupkg') -Force | Out-Null
        (Get-OfflineCacheState -DependenciesPath $script:deps).IsComplete | Should -BeTrue
    }
}

<#
.SYNOPSIS
    Liste canonique des modules PowerShell requis — SOURCE UNIQUE DE VERITE.
    Utilise par Initialize-Modules, Show-StartupCheck et Save-Dependencies.
    DescriptionKey : cle de traduction dans $script:T (voir src/Lang/*.ps1).
#>

function Get-RequiredModules {
    @(
        [pscustomobject]@{ Name = 'MilestonePSTools'; Required = $true; DescriptionKey = 'SC_ModuleDesc' }
        [pscustomobject]@{ Name = 'ImportExcel';      Required = $true; DescriptionKey = 'SC_ModuleExcelDesc' }
    )
}

function Get-OfflineCacheState {
    <#
    .SYNOPSIS
        Decrit le contenu du cache hors ligne (dossier Dependencies/).
    .DESCRIPTION
        Avant la v5, le simple fait que le dossier Dependencies/ EXISTE suffisait a
        basculer en mode hors ligne. Or ce dossier etait livre dans le depot (avec une
        archive ImportExcel) : tout le monde demarrait donc en mode hors ligne et
        MilestonePSTools n'etait jamais installe automatiquement.

        Desormais :
          - Present  : modules trouves dans le cache (dossier ou archive .nupkg)
          - Missing  : modules absents du cache
          - IsComplete : TOUS les modules sont en cache => mode hors ligne legitime
    #>
    param([string]$DependenciesPath)

    $names   = @((Get-RequiredModules).Name)
    $present = [System.Collections.Generic.List[string]]::new()
    $missing = [System.Collections.Generic.List[string]]::new()

    $exists = [bool]($DependenciesPath -and (Test-Path -LiteralPath $DependenciesPath))
    foreach ($name in $names) {
        $found = $false
        if ($exists) {
            $dir     = Join-Path $DependenciesPath $name
            $archive = Join-Path $DependenciesPath "$name.nupkg"
            $found   = (Test-Path -LiteralPath $dir) -or (Test-Path -LiteralPath $archive)
        }
        if ($found) { $present.Add($name) } else { $missing.Add($name) }
    }

    [pscustomobject]@{
        Exists     = $exists
        Present    = $present.ToArray()
        Missing    = $missing.ToArray()
        IsComplete = ($missing.Count -eq 0)
    }
}

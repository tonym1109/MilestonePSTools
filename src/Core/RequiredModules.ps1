<#
.SYNOPSIS
    Liste canonique des modules PowerShell requis — SOURCE UNIQUE DE VERITE.
    Utilise par Initialize-Modules, Show-Launcher et Save-Dependencies.
    DescriptionKey : cle de traduction dans $script:T (voir src/Lang/*.ps1).
#>

function Get-RequiredModules {
    <#
    .DESCRIPTION
        MinimumVersion / MaximumVersion = PLAGE TESTEE. Sans plage, Install-Module prendrait
        toujours la toute derniere version publiee, y compris une version majeure future
        qui pourrait casser l'outil sans prevenir. Une version installee hors plage n'est
        PAS bloquante : la fenetre de demarrage affiche seulement un avertissement.

        A CONFIRMER PAR LE PROPRIETAIRE (versions choisies sans acces a PowerShell Gallery,
        d'apres les commandes utilisees dans le code) : verifier sur le poste avec
        Get-Module MilestonePSTools, ImportExcel -ListAvailable, puis ajuster ici.
          - MilestonePSTools 23.2.0 minimum : Get-VmsCameraStream, *-VmsAlarmDefinition,
            New-VmsDeviceGroup / Get-VmsDeviceGroupMember, Get-VmsCameraReport.
            Maximum 25.99.99 : derniere version majeure connue lors de l'ecriture.
          - ImportExcel 7.1.0 minimum (Export-Excel -ExcelPackage -PassThru), branche 7.x.
    #>
    @(
        [pscustomobject]@{ Name = 'MilestonePSTools'; Required = $true; DescriptionKey = 'LN_ModuleMilestone'
                           MinimumVersion = '23.2.0'; MaximumVersion = '25.99.99' }
        [pscustomobject]@{ Name = 'ImportExcel';      Required = $true; DescriptionKey = 'LN_ModuleExcel'
                           MinimumVersion = '7.1.0';  MaximumVersion = '7.99.99' }
    )
}

function Test-ModuleVersionInRange {
    <#
    .SYNOPSIS
        Pure : $true si la version est dans la plage testee (bornes incluses). Une version
        illisible ou vide est consideree hors plage ; une borne absente n'est pas verifiee.
    #>
    param([string]$Version, [string]$MinimumVersion, [string]$MaximumVersion)
    $v = $null
    if (-not [version]::TryParse("$Version".Trim(), [ref]$v)) { return $false }
    $min = $null; $max = $null
    if ($MinimumVersion -and [version]::TryParse($MinimumVersion, [ref]$min) -and $v -lt $min) { return $false }
    if ($MaximumVersion -and [version]::TryParse($MaximumVersion, [ref]$max) -and $v -gt $max) { return $false }
    return $true
}

function Format-ModuleVersionRange {
    # Texte lisible de la plage : "23.2.0 - 25.x"
    param([string]$MinimumVersion, [string]$MaximumVersion)
    $maxText = "$MaximumVersion" -replace '\.99\.99$', '.x'
    return "$MinimumVersion - $maxText"
}

function Get-RequiredModuleSpec {
    # Definition d'un module requis par son nom ($null si inconnu)
    param([Parameter(Mandatory)] [string]$Name)
    return (Get-RequiredModules | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)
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

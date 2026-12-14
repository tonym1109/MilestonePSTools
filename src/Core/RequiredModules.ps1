<#
.SYNOPSIS
    Liste canonique des modules PowerShell requis.
    Les VERSIONS viennent de Dependencies/packages/manifest.json (source unique de verite :
    le paquet embarque dans le projet). Utilise par Initialize-Modules, Show-Launcher,
    Diagnostics et tools/Update-BundledModules.ps1.
    DescriptionKey : cle de traduction dans $script:T (voir src/Lang/*.ps1).
#>

# Lecture du manifeste, recollage, verification et decompression des paquets embarques
. (Join-Path $PSScriptRoot 'BundledModules.ps1')

# Dossier Dependencies/ du projet (src/Core -> racine). Calcule au chargement du fichier :
# $PSScriptRoot n'a pas la meme valeur a l'interieur des fonctions appelees ailleurs.
$script:ToolkitDependenciesPath = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Dependencies'

function Get-RequiredModules {
    <#
    .DESCRIPTION
        Version = version EMBARQUEE (manifeste des paquets), '' si le manifeste est absent
        ou illisible. L'outil charge toujours cette version : plus de plage de versions,
        plus d'installation depuis PowerShell Gallery.
        Pour changer de version : tools/Update-BundledModules.ps1, puis relire
        docs/MilestonePSTools-changelog.md (regle de montee de version).
    #>
    param([string]$DependenciesPath = $script:ToolkitDependenciesPath)
    $entries = @()
    if ($DependenciesPath) {
        try { $entries = @(Read-BundledPackageManifest -PackagesPath (Get-BundledPackagesPath -DependenciesPath $DependenciesPath)) }
        catch { $entries = @() }
    }
    foreach ($m in @(
            @{ Name = 'MilestonePSTools'; DescriptionKey = 'LN_ModuleMilestone' }
            @{ Name = 'ImportExcel';      DescriptionKey = 'LN_ModuleExcel' })) {
        $e = $entries | Where-Object { $_.Name -eq $m.Name } | Select-Object -First 1
        [pscustomobject]@{
            Name           = $m.Name
            Required       = $true
            DescriptionKey = $m.DescriptionKey
            Version        = if ($e) { "$($e.Version)" } else { '' }
        }
    }
}

function Get-RequiredModuleSpec {
    # Definition d'un module requis par son nom ($null si inconnu)
    param([Parameter(Mandatory)] [string]$Name, [string]$DependenciesPath = $script:ToolkitDependenciesPath)
    return (Get-RequiredModules -DependenciesPath $DependenciesPath | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)
}

<#
.SYNOPSIS
    MAINTENEUR UNIQUEMENT : change la version d'un module embarque dans le projet
    (Dependencies/packages). Les utilisateurs de l'outil n'en ont jamais besoin.
.DESCRIPTION
    1. Telecharge le paquet officiel depuis PowerShell Gallery (ou prend un .nupkg local) ;
    2. Verifie son empreinte SHA512 contre celle publiee par la Gallery (PackageHash) ;
    3. Le copie dans Dependencies/packages, coupe en morceaux de 45 Mo maximum s'il est
       plus gros (limite GitHub : 100 Mo par fichier, avertissement des 50 Mo) ;
    4. Reecrit Dependencies/packages/manifest.json et supprime les fichiers de l'ancienne version.

    Avant de committer : tester l'outil avec la nouvelle version et suivre la regle de
    montee de version de docs/MilestonePSTools-changelog.md.
.EXAMPLE
    .\tools\Update-BundledModules.ps1 -Name MilestonePSTools -Version 25.2.61
.EXAMPLE
    .\tools\Update-BundledModules.ps1 -LocalPackage C:\Temp\milestonepstools.25.2.61.nupkg
    # Paquet deja telecharge : seule l'empreinte est demandee a la Gallery
.EXAMPLE
    .\tools\Update-BundledModules.ps1 -LocalPackage .\x.nupkg -ExpectedSha512 'DU8K...'
    # Sans Internet : empreinte relevee a la main sur la page du paquet
#>

#Requires -Version 5.1
[CmdletBinding(DefaultParameterSetName = 'Gallery')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Gallery')] [string]$Name,
    [Parameter(Mandatory, ParameterSetName = 'Gallery')] [string]$Version,
    [Parameter(Mandatory, ParameterSetName = 'Local')] [string[]]$LocalPackage,
    # Empreinte attendue (base64) : evite la consultation de la Gallery (un seul paquet)
    [string]$ExpectedSha512,
    [string]$PackagesPath = (Join-Path (Split-Path -Parent $PSScriptRoot) 'Dependencies/packages'),
    [int]$PartSizeMB = 45
)

$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Core/BundledModules.ps1')
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$gallery = 'https://www.powershellgallery.com/api/v2'

function Get-GalleryPackageHash {
    # Empreinte publiee par la Gallery (flux OData) : la reference de confiance
    param([string]$Id, [string]$Ver)
    $url = "$gallery/Packages(Id='$Id',Version='$Ver')"
    [xml]$xml = (Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 60).Content
    $props = $xml.entry.properties
    if ("$($props.PackageHashAlgorithm.'#text')$($props.PackageHashAlgorithm)" -notmatch 'SHA512') {
        throw "Algorithme d'empreinte inattendu pour $Id $Ver."
    }
    $hash = if ($props.PackageHash -is [string]) { $props.PackageHash } else { $props.PackageHash.'#text' }
    if (-not $hash) { throw "Empreinte introuvable sur la Gallery pour $Id $Ver." }
    return "$hash"
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) ("bundled_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    $sources = if ($PSCmdlet.ParameterSetName -eq 'Gallery') {
        $file = Join-Path $work ("{0}.{1}.nupkg" -f $Name.ToLowerInvariant(), $Version)
        Write-Host "Telechargement de $Name $Version depuis PowerShell Gallery..."
        $old = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
        try { Invoke-WebRequest -Uri "$gallery/package/$Name/$Version" -OutFile $file -UseBasicParsing -TimeoutSec 600 }
        finally { $ProgressPreference = $old }
        @($file)
    }
    else { @($LocalPackage | ForEach-Object { (Resolve-Path -LiteralPath $_).ProviderPath }) }
    if ($ExpectedSha512 -and @($sources).Count -ne 1) { throw '-ExpectedSha512 ne s''utilise qu''avec un seul paquet.' }

    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($e in @(Read-BundledPackageManifest -PackagesPath $PackagesPath)) { $entries.Add($e) }

    foreach ($src in $sources) {
        $id = Get-NupkgIdentity -Path $src
        $hash = Get-FileSha512Base64 -Path $src
        $expected = if ($ExpectedSha512) { $ExpectedSha512 } else { Get-GalleryPackageHash -Id $id.Name -Ver $id.Version }
        if ($hash -ne $expected) {
            throw "Empreinte de $($id.Name) $($id.Version) differente de la Gallery (attendu $expected, obtenu $hash) : paquet refuse."
        }
        Write-Host "$($id.Name) $($id.Version) : empreinte SHA512 conforme."

        # Fichiers de l'ancienne version de ce module : supprimes
        $previous = $entries | Where-Object { $_.Name -eq $id.Name }
        foreach ($p in @($previous)) {
            foreach ($part in $p.Parts) { Remove-Item -LiteralPath (Join-Path $PackagesPath $part) -Force -ErrorAction SilentlyContinue }
            [void]$entries.Remove($p)
        }
        $base = "{0}.{1}" -f $id.Name.ToLowerInvariant(), $id.Version
        $parts = Split-BundledPackage -Path $src -Destination $PackagesPath -BaseName $base -PartSize ([long]$PartSizeMB * 1MB)
        $entries.Add([pscustomobject]@{
            Name = $id.Name; Version = $id.Version; Sha512 = $hash
            Size = (Get-Item -LiteralPath $src).Length; Parts = $parts
        })
        Write-Host "$($id.Name) $($id.Version) : $(@($parts).Count) fichier(s) -> $($parts -join ', ')"
    }

    $json = ConvertTo-BundledPackageManifestJson -Packages $entries.ToArray()
    [System.IO.File]::WriteAllText((Join-Path $PackagesPath 'manifest.json'), $json + "`n", [System.Text.UTF8Encoding]::new($false))
    # Controle : le manifeste ecrit doit se relire sans erreur
    $null = Read-BundledPackageManifest -PackagesPath $PackagesPath
    Write-Host "Manifeste mis a jour : $(Join-Path $PackagesPath 'manifest.json')"
}
finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

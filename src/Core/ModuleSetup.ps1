<#
.SYNOPSIS
    Verification, installation et cache hors ligne des modules requis (sans interface).
.DESCRIPTION
    Logique reprise de l'ancien Show-StartupCheck, separee de l'affichage pour que la
    fenetre de demarrage (Show-Launcher) ne contienne que de l'interface.
#>

function Get-CachedModuleVersion {
    <#
    .SYNOPSIS
        Version d'un module du cache Dependencies/ (lue dans son manifeste .psd1), '' si inconnue.
    #>
    param([Parameter(Mandatory)] [string]$Path, [Parameter(Mandatory)] [string]$Name)
    $manifest = Get-ChildItem -LiteralPath $Path -Filter "$Name.psd1" -Recurse -File -Depth 2 -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $manifest) { return '' }
    try { return "$((Import-PowerShellDataFile -LiteralPath $manifest.FullName -ErrorAction Stop).ModuleVersion)" }
    catch { return '' }
}

function Get-ModuleStatus {
    <#
    .SYNOPSIS
        Etat d'un module : @{ Found; Source = 'cache'|'system'|''; Version; InRange; Range;
        Recommended; BelowRecommended }.
        InRange = $false : version hors de la plage testee (avertissement, pas un blocage).
        Si plusieurs versions sont installees, la plus recente DANS la plage est retenue.
    #>
    param([Parameter(Mandatory)] [string]$Name, [string]$DependenciesPath)

    $spec  = Get-RequiredModuleSpec -Name $Name
    $min   = if ($spec) { "$($spec.MinimumVersion)" } else { '' }
    $max   = if ($spec) { "$($spec.MaximumVersion)" } else { '' }
    $range = Format-ModuleVersionRange -MinimumVersion $min -MaximumVersion $max
    $rec   = if ($spec -and $spec.PSObject.Properties['RecommendedVersion']) { "$($spec.RecommendedVersion)" } else { '' }
    # BelowRecommended : dans la plage mais plus ancienne que la version conseillee (info, pas un blocage)
    $result = { param($found, $source, $ver, $inRange)
        @{ Found = $found; Source = $source; Version = "$ver"; InRange = $inRange; Range = $range
           Recommended = $rec
           BelowRecommended = [bool]($found -and $inRange -and (Test-ModuleVersionBelowRecommended -Version "$ver" -RecommendedVersion $rec)) } }

    $cachePath = if ($DependenciesPath) { Join-Path $DependenciesPath $Name } else { $null }
    if ($cachePath -and (Test-Path -LiteralPath $cachePath)) {
        $ver = Get-CachedModuleVersion -Path $cachePath -Name $Name
        # Version illisible : on ne signale rien (le cache a ete prepare par l'outil)
        $inRange = (-not $ver) -or (Test-ModuleVersionInRange -Version $ver -MinimumVersion $min -MaximumVersion $max)
        return (& $result $true 'cache' $ver $inRange)
    }
    $installed = @(Get-Module -ListAvailable -Name $Name -ErrorAction SilentlyContinue | Sort-Object Version -Descending)
    if ($installed.Count -gt 0) {
        $best = $installed | Where-Object { Test-ModuleVersionInRange -Version "$($_.Version)" -MinimumVersion $min -MaximumVersion $max } |
            Select-Object -First 1
        if ($best) { return (& $result $true 'system' $best.Version $true) }
        return (& $result $true 'system' $installed[0].Version $false)
    }
    return (& $result $false '' '' $true)
}

function Get-ModuleVersionParameters {
    <#
    .SYNOPSIS
        Pure : parametres -MinimumVersion / -MaximumVersion du module (pour Install-Module,
        Import-Module, Find-Module). Table vide si le module n'a pas de plage definie.
    #>
    param([Parameter(Mandatory)] [string]$Name)
    $p = @{}
    $spec = Get-RequiredModuleSpec -Name $Name
    if ($spec -and $spec.MinimumVersion) { $p['MinimumVersion'] = "$($spec.MinimumVersion)" }
    if ($spec -and $spec.MaximumVersion) { $p['MaximumVersion'] = "$($spec.MaximumVersion)" }
    return $p
}

function Test-InternetForGallery {
    # Test DNS rapide : suffisant pour decider d'installer automatiquement
    try { [System.Net.Dns]::GetHostEntry('www.powershellgallery.com') | Out-Null; return $true }
    catch { return $false }
}

function Install-ToolkitModule {
    <#
    .SYNOPSIS
        Installe un module depuis PowerShell Gallery (portee utilisateur). Leve une exception en cas d'echec.
    #>
    param([Parameter(Mandatory)] [string]$Name)
    # Plage testee (RequiredModules.ps1) : jamais une future version majeure non testee
    $versionParams = Get-ModuleVersionParameters -Name $Name
    # TLS 1.2 requis par PSGallery (PS 5.1 utilise TLS 1.0 par defaut)
    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $oldProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        # NuGet requis pour Install-Module
        $null = Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 `
            -Force -Scope CurrentUser -ErrorAction SilentlyContinue
        $null = Install-Module -Name $Name -Repository PSGallery -Force -Scope CurrentUser `
            -ErrorAction Stop -WarningAction SilentlyContinue @versionParams
    }
    finally { $ProgressPreference = $oldProgress }
}

function Save-ModuleToCache {
    <#
    .SYNOPSIS
        Telecharge un module dans Dependencies/ (cache hors ligne). Leve une exception en cas d'echec.
    #>
    param([Parameter(Mandatory)] [string]$Name, [Parameter(Mandatory)] [string]$DependenciesPath)

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $runId       = [System.Guid]::NewGuid().ToString('N').Substring(0, 8)
    $localPath   = Join-Path $DependenciesPath $Name
    $tempNupkg   = Join-Path $env:TEMP "$Name.$runId.zip"
    $tempExtract = Join-Path $env:TEMP "$Name.$runId.extract"
    $oldProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        if (-not (Test-Path $DependenciesPath)) { New-Item -Path $DependenciesPath -ItemType Directory -Force | Out-Null }
        if (Test-Path $localPath) { Remove-Item $localPath -Recurse -Force -ErrorAction SilentlyContinue }
        New-Item $localPath -ItemType Directory -Force | Out-Null

        # Version la plus recente DANS la plage testee. Si PowerShellGet ne repond pas,
        # on prend la derniere version publiee (avertissement au journal).
        $url = "https://www.powershellgallery.com/api/v2/package/$Name"
        try {
            $versionParams = Get-ModuleVersionParameters -Name $Name
            $found = Find-Module -Name $Name -Repository PSGallery -ErrorAction Stop @versionParams |
                Select-Object -First 1
            if ($found) { $url = "$url/$($found.Version)" }
        }
        catch {
            Write-ActivityLog "Cache hors ligne : plage de versions de $Name non resolue, derniere version utilisee ($_)" -Level 'WARN'
        }
        $wc = [System.Net.WebClient]::new()
        try { $wc.DownloadFile($url, $tempNupkg) }
        finally { $wc.Dispose() }

        # Un .nupkg est un ZIP
        Expand-Archive -Path $tempNupkg -DestinationPath $tempExtract -Force -ErrorAction Stop

        # Copie des fichiers du module (sans les metadonnees NuGet)
        Get-ChildItem $tempExtract | Where-Object {
            $_.Name -notin @('[Content_Types].xml') -and
            $_.Extension -notin @('.nuspec', '.psmdcp') -and
            $_.Name -notin @('_rels', 'package')
        } | Copy-Item -Destination $localPath -Recurse -Force
    }
    finally {
        $ProgressPreference = $oldProgress
        Remove-Item $tempNupkg, $tempExtract -Recurse -Force -ErrorAction SilentlyContinue
    }
}

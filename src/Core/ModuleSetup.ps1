<#
.SYNOPSIS
    Verification, installation et cache hors ligne des modules requis (sans interface).
.DESCRIPTION
    Logique reprise de l'ancien Show-StartupCheck, separee de l'affichage pour que la
    fenetre de demarrage (Show-Launcher) ne contienne que de l'interface.
#>

function Get-ModuleStatus {
    <#
    .SYNOPSIS
        Etat d'un module : @{ Found; Source = 'cache'|'system'|''; Version }.
    #>
    param([Parameter(Mandatory)] [string]$Name, [string]$DependenciesPath)

    if ($DependenciesPath -and (Test-Path -LiteralPath (Join-Path $DependenciesPath $Name))) {
        return @{ Found = $true; Source = 'cache'; Version = '' }
    }
    $installed = Get-Module -ListAvailable -Name $Name -ErrorAction SilentlyContinue
    if ($installed) {
        $ver = ($installed | Sort-Object Version -Descending | Select-Object -First 1).Version
        return @{ Found = $true; Source = 'system'; Version = "$ver" }
    }
    return @{ Found = $false; Source = ''; Version = '' }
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
            -ErrorAction Stop -WarningAction SilentlyContinue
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

        $wc = [System.Net.WebClient]::new()
        try { $wc.DownloadFile("https://www.powershellgallery.com/api/v2/package/$Name", $tempNupkg) }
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

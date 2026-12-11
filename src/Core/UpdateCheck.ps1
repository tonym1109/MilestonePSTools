<#
.SYNOPSIS
    Mises a jour de Milestone Toolkit : verification (non bloquante) et installation.
.DESCRIPTION
    La verification tourne dans un runspace separe pendant que la fenetre de demarrage
    reste utilisable. Le resultat est memorise dans $script:PendingUpdate et propose a
    l'utilisateur APRES la connexion (fenetre principale). L'installation delegue a
    src/Core/Updater.ps1, lance dans un processus distinct.
#>

# SECURITE : depot de mise a jour CODE EN DUR et non configurable. Un fichier
# local modifie ne doit jamais pouvoir rediriger les mises a jour vers un depot
# tiers (ce serait de l'execution de code arbitraire).
$script:TrustedUpdateRepo = 'tonym1109/MilestonePSTools'

function Test-UpdateAvailable {
    <#
    .SYNOPSIS
        Pure : $true si la version distante (ex. "v5.2.0") est strictement superieure.
    #>
    param([string]$RemoteTag, [string]$CurrentVersion)
    $remote  = try { [version](("$RemoteTag").Trim() -replace '^v', '') } catch { $null }
    $current = try { [version](("$CurrentVersion").Trim() -replace '^v', '') } catch { $null }
    if (-not $remote -or -not $current) { return $false }
    return ($remote -gt $current)
}

function Test-TrustedUpdateUrl {
    <#
    .SYNOPSIS
        Pure : l'archive doit venir de GitHub, en HTTPS, pour le depot de confiance.
    #>
    param([string]$Url, [string]$Repo = $script:TrustedUpdateRepo)
    $uri = $null
    if (-not [System.Uri]::TryCreate("$Url", [System.UriKind]::Absolute, [ref]$uri)) { return $false }
    return ($uri.Scheme -eq 'https' -and
            $uri.Host -match '(^|\.)github\.com$' -and
            $uri.AbsolutePath -match "/repos/$([regex]::Escape($Repo))/")
}

function Start-UpdateCheckAsync {
    <#
    .SYNOPSIS
        Lance la verification dans un runspace. Retourne un objet a interroger avec
        Get-UpdateCheckResult (jamais bloquant). Retourne $null si les mises a jour
        sont desactivees dans les parametres.
    #>
    param([string]$CurrentVersion, [string]$Repo = $script:TrustedUpdateRepo)

    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($Repo)
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $r = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" `
            -Headers @{ 'User-Agent' = 'MilestoneToolkitUpdater' } -TimeoutSec 10 -ErrorAction Stop
        @{ Tag = "$($r.tag_name)"; ZipUrl = "$($r.zipball_url)"; Url = "$($r.html_url)"; Body = "$($r.body)" }
    }).AddArgument($Repo)
    return [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke(); Current = $CurrentVersion; Done = $false }
}

function Get-UpdateCheckResult {
    <#
    .SYNOPSIS
        Interroge la verification. Retourne $null tant qu'elle n'est pas terminee, sinon
        @{ Status = 'UpToDate'|'Available'|'Error'; Update = <infos ou $null> }.
    #>
    param([Parameter(Mandatory)] $Check)
    if (-not $Check.Handle.IsCompleted) { return $null }
    try {
        $out = @($Check.Ps.EndInvoke($Check.Handle))
        $rel = $out | Where-Object { $_ -is [System.Collections.IDictionary] } | Select-Object -First 1
        if ($Check.Ps.HadErrors -or -not $rel) { return @{ Status = 'Error'; Update = $null } }
        if (Test-UpdateAvailable -RemoteTag $rel.Tag -CurrentVersion $Check.Current) {
            return @{ Status = 'Available'; Update = @{
                Version = ("$($rel.Tag)" -replace '^v', ''); Tag = $rel.Tag; ZipUrl = $rel.ZipUrl
                NotesUrl = $rel.Url; Notes = $rel.Body } }
        }
        return @{ Status = 'UpToDate'; Update = $null }
    }
    catch { return @{ Status = 'Error'; Update = $null } }
    finally { $Check.Ps.Dispose() }
}

function Start-ToolkitUpdate {
    <#
    .SYNOPSIS
        Telecharge l'archive de la mise a jour et lance Updater.ps1 (processus separe) qui
        remplace les fichiers apres la fermeture de l'application. Leve une exception en
        cas de probleme ; l'appelant ferme ensuite l'application.
    #>
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Update
    )
    if (-not (Test-TrustedUpdateUrl -Url $Update.ZipUrl)) {
        throw ($script:T.SC_AppUpdateUntrusted -f $Update.ZipUrl)
    }

    # SHA256 optionnel : si les notes de release contiennent "sha256: <hash>", on verifie
    $expectedHash = $null
    if ("$($Update.Notes)" -match '(?im)^\s*sha256\s*[:=]\s*([0-9a-fA-F]{64})\s*$') { $expectedHash = $Matches[1] }

    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tempDir = Join-Path $env:TEMP ("MilestoneToolkitUpdate_{0}" -f [guid]::NewGuid())
    $zipPath = Join-Path $tempDir 'release.zip'
    $extract = Join-Path $tempDir 'extract'
    New-Item -Path $tempDir, $extract -ItemType Directory -Force | Out-Null

    Invoke-WebRequest -Uri $Update.ZipUrl -OutFile $zipPath `
        -Headers @{ 'User-Agent' = 'MilestoneToolkitUpdater' } -UseBasicParsing -ErrorAction Stop

    if ($expectedHash) {
        $actual = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
        if ($actual -ne $expectedHash) { throw ($script:T.SC_AppUpdateBadHash -f $expectedHash, $actual) }
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extract)
    $srcRoot = Get-ChildItem -Path $extract | Where-Object PSIsContainer | Select-Object -First 1
    if (-not $srcRoot) { throw 'Archive vide ou structure inattendue.' }

    $updaterPath = Join-Path $AppRoot 'src\Core\Updater.ps1'
    $batPath     = Join-Path $AppRoot 'Demarrer Milestone Toolkit.bat'
    $psExe = (Get-Command powershell -ErrorAction SilentlyContinue).Source
    if (-not $psExe) { $psExe = 'powershell.exe' }
    Start-Process -FilePath $psExe -WindowStyle Hidden `
        -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                      "`"$updaterPath`"", "`"$AppRoot`"", "`"$($srcRoot.FullName)`"", "`"$batPath`""
}

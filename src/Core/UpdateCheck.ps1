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

# Hotes GitHub autorises pour le telechargement. L'archive "zipball" est servie par
# api.github.com puis redirigee vers codeload.github.com. objects.githubusercontent.com
# (pieces jointes de release) n'est PAS accepte : ses chemins ne contiennent pas le nom
# du depot, on ne pourrait donc pas verifier qu'il s'agit bien de NOTRE depot.
$script:TrustedUpdateHosts = @('api.github.com', 'github.com', 'codeload.github.com')

function Test-TrustedUpdateUrl {
    <#
    .SYNOPSIS
        Pure : l'adresse doit etre en HTTPS, sur un hote GitHub connu (nom EXACT, pas
        de sous-domaine) et son chemin doit COMMENCER par le depot de confiance.
    .DESCRIPTION
        Ancrage strict : "https://evil.com/repos/<depot>/" ou
        "https://api.github.com/x/repos/<depot>/" sont refuses.
          - api.github.com : /repos/<proprietaire>/<depot>/...
          - github.com, codeload.github.com : /<proprietaire>/<depot>/...
    #>
    param([string]$Url, [string]$Repo = $script:TrustedUpdateRepo)
    $uri = $null
    if (-not [System.Uri]::TryCreate("$Url", [System.UriKind]::Absolute, [ref]$uri)) { return $false }
    if ($uri.Scheme -ne 'https' -or $uri.UserInfo -or -not $uri.IsDefaultPort) { return $false }
    $hostName = $uri.Host.ToLowerInvariant()
    if ($hostName -notin $script:TrustedUpdateHosts) { return $false }
    $prefix = if ($hostName -eq 'api.github.com') { "/repos/$Repo/" } else { "/$Repo/" }
    # AbsolutePath est deja normalise par System.Uri ("/a/../b" -> "/b")
    return $uri.AbsolutePath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-UpdateExpectedHash {
    <#
    .SYNOPSIS
        Pure : extrait l'empreinte "sha256: <64 hex>" des notes de release ($null si absente).
        Le workflow release-sha256.yml l'ajoute automatiquement a chaque release.
    #>
    param([string]$Notes)
    if ("$Notes" -match '(?im)^\s*sha256\s*[:=]\s*([0-9a-f]{64})\s*$') { return $Matches[1].ToUpperInvariant() }
    return $null
}

function Test-UpdateArchiveLayout {
    <#
    .SYNOPSIS
        Verifie que le dossier extrait ressemble bien a Milestone Toolkit avant de
        remplacer quoi que ce soit (archive tronquee, mauvais depot, mauvais format).
        Retourne la liste des elements manquants (vide = structure correcte).
    #>
    param([Parameter(Mandatory)] [string]$Root)
    $expected = @('src/App.ps1', 'src/Version.ps1', 'src/Bootstrap.ps1', 'src/Core/Updater.ps1',
                  'Demarrer Milestone Toolkit.bat')
    return @($expected | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Root $_) -PathType Leaf) })
}

function Save-TrustedUpdateArchive {
    <#
    .SYNOPSIS
        Telecharge l'archive en suivant les redirections A LA MAIN : chaque adresse
        (y compris la redirection vers codeload.github.com) est verifiee par
        Test-TrustedUpdateUrl. Une redirection vers un autre hote est refusee.
    #>
    param([Parameter(Mandatory)] [string]$Url, [Parameter(Mandatory)] [string]$OutFile, [int]$MaxRedirects = 5)
    $current = $Url
    for ($i = 0; $i -le $MaxRedirects; $i++) {
        if (-not (Test-TrustedUpdateUrl -Url $current)) { throw ($script:T.SC_AppUpdateUntrusted -f $current) }
        $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create($current)
        $req.AllowAutoRedirect = $false
        $req.UserAgent = 'MilestoneToolkitUpdater'
        $req.Timeout = 60000
        $resp = $null
        try {
            try { $resp = [System.Net.HttpWebResponse]$req.GetResponse() }
            catch [System.Net.WebException] {
                # 3xx peut arriver ici selon la version de .NET : on recupere la reponse
                if ($_.Exception.Response) { $resp = [System.Net.HttpWebResponse]$_.Exception.Response } else { throw }
            }
            $code = [int]$resp.StatusCode
            if ($code -ge 300 -and $code -lt 400) {
                $location = $resp.Headers['Location']
                if (-not $location) { throw "Redirection sans destination ($code)." }
                $current = ([System.Uri]::new([System.Uri]$current, $location)).AbsoluteUri
                continue
            }
            if ($code -ne 200) { throw "Telechargement refuse par le serveur (HTTP $code)." }
            $in = $resp.GetResponseStream()
            $out = [System.IO.File]::Create($OutFile)
            try { $in.CopyTo($out) } finally { $out.Dispose(); $in.Dispose() }
            return
        }
        finally { if ($resp) { $resp.Close() } }
    }
    throw 'Trop de redirections lors du telechargement de la mise a jour.'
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

function Get-ToolkitUpdatePackage {
    <#
    .SYNOPSIS
        Prepare la mise a jour SANS rien remplacer : telecharge l'archive, verifie son
        empreinte SHA256 (OBLIGATOIRE), l'extrait et controle sa structure.
        Retourne @{ WorkDir; SourceRoot }. Leve une exception en cas de probleme
        (le dossier temporaire est alors supprime).
    .DESCRIPTION
        Chaine de confiance : depot fige dans le code + adresses GitHub ancrees +
        empreinte publiee dans les notes de release par le workflow release-sha256.yml.
        Sans empreinte, on refuse : sinon une archive modifiee en transit ou servie
        par un faux serveur serait installee sans controle.
    #>
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Update)

    if (-not (Test-TrustedUpdateUrl -Url $Update.ZipUrl)) {
        throw ($script:T.SC_AppUpdateUntrusted -f $Update.ZipUrl)
    }
    $expectedHash = Get-UpdateExpectedHash -Notes $Update.Notes
    if (-not $expectedHash) { throw $script:T.SC_AppUpdateNoHash }

    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("MilestoneToolkitUpdate_{0}" -f [guid]::NewGuid().ToString('N'))
    $zipPath = Join-Path $tempDir 'release.zip'
    $extract = Join-Path $tempDir 'extract'
    try {
        New-Item -Path $tempDir, $extract -ItemType Directory -Force | Out-Null
        Save-TrustedUpdateArchive -Url $Update.ZipUrl -OutFile $zipPath

        $actual = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash
        if ($actual -ne $expectedHash) { throw ($script:T.SC_AppUpdateBadHash -f $expectedHash, $actual) }

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extract)
        # Archive GitHub : un seul dossier racine "<proprietaire>-<depot>-<commit>"
        $roots = @(Get-ChildItem -LiteralPath $extract -Force)
        if ($roots.Count -ne 1 -or -not $roots[0].PSIsContainer) { throw ($script:T.SC_AppUpdateBadLayout -f 'racine') }
        $missing = @(Test-UpdateArchiveLayout -Root $roots[0].FullName)
        if ($missing.Count -gt 0) { throw ($script:T.SC_AppUpdateBadLayout -f ($missing -join ', ')) }
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        return @{ WorkDir = $tempDir; SourceRoot = $roots[0].FullName }
    }
    catch {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
}

function Start-ToolkitUpdatePackageAsync {
    <#
    .SYNOPSIS
        Get-ToolkitUpdatePackage dans un runspace : l'archive (~120 Mo depuis que les
        modules sont embarques) est telechargee, verifiee et extraite sans figer la fenetre.
        A attendre avec Wait-ToolkitUpdatePackage.
    #>
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Update)
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($CoreFile, $Update, $Texts)
        $script:T = $Texts
        . $CoreFile
        Get-ToolkitUpdatePackage -Update $Update
    }).AddArgument($PSCommandPath).AddArgument($Update).AddArgument($script:T)
    return [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke() }
}

function Wait-ToolkitUpdatePackage {
    <#
    .SYNOPSIS
        Attend la preparation lancee par Start-ToolkitUpdatePackageAsync en appelant
        $OnWait regulierement (ex. Update-UiNow). Retourne @{ WorkDir; SourceRoot } ou
        leve l'exception du runspace.
    #>
    param([Parameter(Mandatory)] $Job, [scriptblock]$OnWait = {})
    try {
        while (-not $Job.Handle.IsCompleted) { & $OnWait; Start-Sleep -Milliseconds 100 }
        $out = @($Job.Ps.EndInvoke($Job.Handle))
        if ($Job.Ps.Streams.Error.Count -gt 0) { throw $Job.Ps.Streams.Error[0].Exception }
        $pkg = $out | Where-Object { $_ -is [System.Collections.IDictionary] } | Select-Object -First 1
        if (-not $pkg) { throw 'Preparation de la mise a jour : aucun resultat.' }
        return $pkg
    }
    catch [System.Management.Automation.MethodInvocationException] {
        # EndInvoke enveloppe l'erreur du runspace : on remonte le message d'origine
        if ($_.Exception.InnerException) { throw $_.Exception.InnerException }
        throw
    }
    finally { $Job.Ps.Dispose() }
}

function Remove-ToolkitUpdatePackage {
    # Abandon (fermeture annulee...) : supprime les fichiers telecharges
    param($Package)
    if ($Package -and $Package.WorkDir) {
        Remove-Item -LiteralPath $Package.WorkDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Start-ToolkitUpdater {
    <#
    .SYNOPSIS
        Lance Updater.ps1 dans un processus separe. A appeler UNIQUEMENT quand la
        fermeture de la fenetre est definitive : l'updater attend la fin du processus
        $ParentPid avant de remplacer les fichiers.
    .DESCRIPTION
        L'updater est d'abord copie dans le dossier temporaire : il ne s'ecrase donc
        pas lui-meme pendant la copie des nouveaux fichiers.
    #>
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] $Package,
        [int]$ParentPid = $PID
    )
    $updaterCopy = Join-Path $Package.WorkDir 'Updater.ps1'
    Copy-Item -LiteralPath (Join-Path $AppRoot 'src\Core\Updater.ps1') -Destination $updaterCopy -Force -ErrorAction Stop
    $batPath = Join-Path $AppRoot 'Demarrer Milestone Toolkit.bat'
    $psExe = (Get-Command powershell -ErrorAction SilentlyContinue).Source
    if (-not $psExe) { $psExe = 'powershell.exe' }
    # Guillemets : un "\" final suivi de '"' serait lu comme un guillemet echappe
    $q = { param($p) '"' + "$p".TrimEnd('\') + '"' }
    Start-Process -FilePath $psExe -WindowStyle Hidden -ErrorAction Stop `
        -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $q $updaterCopy),
                      '-Target', (& $q $AppRoot), '-Source', (& $q $Package.SourceRoot),
                      '-Launcher', (& $q $batPath), '-ParentPid', "$ParentPid",
                      '-WorkDir', (& $q $Package.WorkDir) | Out-Null
}

<#
.SYNOPSIS
    Mises a jour de Milestone XTool : verification (non bloquante), installation directe
    (apres confirmation) et lien de telechargement en secours.
.DESCRIPTION
    La verification tourne dans un runspace separe pendant que la fenetre de demarrage
    reste utilisable. Elle lit src/Version.ps1 sur la branche "main" (version livrable)
    du depot GitHub et compare avec la version locale. Le resultat est memorise dans
    $script:PendingUpdate et affiche sur l'accueil avec un lien "Telecharger sur GitHub".

    INSTALLATION DIRECTE (5.5.0) : si une version plus recente existe, la verification
    lit aussi la release GitHub "v<version>" (archive + empreinte SHA256 publiee par
    tools/Publish-ToMain.sh). Avec ces deux informations, l'outil propose "Installer" :
    telechargement verifie, fermeture, remplacement des fichiers par src/Core/Updater.ps1
    puis redemarrage. Sans release ou sans empreinte : lien de telechargement seul.
#>

# SECURITE : depot de mise a jour CODE EN DUR et non configurable. Un fichier
# local modifie ne doit jamais pouvoir rediriger les mises a jour vers un depot
# tiers (ce serait de l'execution de code arbitraire).
$script:TrustedUpdateRepo = 'tonym1109/MilestoneXTool'
# Liste des depots acceptes (un seul depuis la 5.7.3, l'ancien nom n'etant plus utilise).
$script:TrustedUpdateRepos = @($script:TrustedUpdateRepo)

# Branche livrable lue par la verification (la branche de developpement n'est jamais proposee)
$script:UpdateReleaseBranch = 'main'

# Installation directe depuis l'application (toujours apres confirmation de l'utilisateur).
# Constante dans le code et non dans settings.json : un fichier local modifie ne doit
# pas pouvoir changer ce comportement.
$script:UpdateAutoInstall = $true

function Get-ToolkitVersionFromScript {
    <#
    .SYNOPSIS
        Pure : extrait la version de Milestone XTool du contenu de src/Version.ps1
        ($script:AppVersion = 'X.Y.Z'). Retourne $null si introuvable ou invalide.
    #>
    param([AllowNull()][AllowEmptyString()][string]$Content)
    if (-not $Content) { return $null }
    $m = [regex]::Match($Content, "(?m)^[\s\uFEFF]*\`$script:AppVersion\s*=\s*['""]([0-9]+(\.[0-9]+){1,3})['""]")
    if (-not $m.Success) { return $null }
    return $m.Groups[1].Value
}

function Get-ToolkitUpdateLinks {
    <#
    .SYNOPSIS
        Pure : adresses GitHub (fixes) proposees a l'utilisateur pour une mise a jour manuelle.
    #>
    param([string]$Repo = $script:TrustedUpdateRepo, [string]$Branch = $script:UpdateReleaseBranch)
    @{
        VersionUrl  = "https://raw.githubusercontent.com/$Repo/$Branch/src/Version.ps1"
        DownloadUrl = "https://github.com/$Repo/archive/refs/heads/$Branch.zip"
        NotesUrl    = "https://github.com/$Repo/blob/$Branch/CHANGELOG.md"
    }
}

function New-ToolkitUpdateCheckResult {
    <#
    .SYNOPSIS
        Pure : construit le resultat de la verification a partir du contenu distant de
        src/Version.ps1 (ou $null si le telechargement a echoue).
    #>
    param([AllowNull()][AllowEmptyString()][string]$RemoteContent, [string]$CurrentVersion,
        [string]$Repo = $script:TrustedUpdateRepo,
        # Release GitHub "v<version>" (objet JSON de l'API : zipball_url, body), si lue
        [AllowNull()] $Release = $null)
    $remote = Get-ToolkitVersionFromScript -Content $RemoteContent
    if (-not $remote) { return @{ Status = 'Error'; Update = $null } }
    if (-not (Test-UpdateAvailable -RemoteTag $remote -CurrentVersion $CurrentVersion)) {
        return @{ Status = 'UpToDate'; Update = $null }
    }
    $links = Get-ToolkitUpdateLinks -Repo $Repo
    $update = @{
        Version = $remote; Tag = "v$remote"
        DownloadUrl = $links.DownloadUrl; NotesUrl = $links.NotesUrl }
    # Installation directe possible seulement si la release correspond EXACTEMENT a la
    # version annoncee, que son archive est sur notre depot et que l'empreinte est publiee.
    if ($Release) {
        $tag  = "$($Release.tag_name)"
        $zip  = "$($Release.zipball_url)"
        $body = "$($Release.body)"
        if ($tag -eq "v$remote") {
            # 5.5.2 : de preference le FICHIER JOINT a la release (statique, taille connue,
            # reprise possible) plutot que le zipball genere a la volee (coupures).
            $trusted   = @(@($Repo) + $script:TrustedUpdateRepos | Where-Object { $_ } | Select-Object -Unique)
            $assetName = Get-ToolkitUpdateAssetName -Version $remote
            $assetHash = Get-UpdateAssetHash -Notes $body
            $hasAsset  = @($Release.assets | Where-Object { $_ -and "$($_.name)" -eq $assetName }).Count -gt 0
            $assetUrl  = "https://github.com/$Repo/releases/download/v$remote/$assetName"
            if ($hasAsset -and $assetHash -and (Test-TrustedUpdateUrl -Url $assetUrl -Repo $trusted)) {
                $update.ZipUrl = $assetUrl
                $update.Notes  = $body
                $update.Hash   = $assetHash
            }
            elseif ((Test-TrustedUpdateUrl -Url $zip -Repo $trusted) -and (Get-UpdateExpectedHash -Notes $body)) {
                $update.ZipUrl = $zip
                $update.Notes  = $body
                $update.Hash   = Get-UpdateExpectedHash -Notes $body
            }
        }
    }
    return @{ Status = 'Available'; Update = $update }
}

function Get-ToolkitUpdateAssetName {
    # Pure : nom du fichier joint a chaque release par le workflow release-sha256.yml
    param([Parameter(Mandatory)] [string]$Version)
    return "MilestoneXTool-$($Version.Trim() -replace '^v', '').zip"
}

function Get-ToolkitUpdateHash {
    # Pure : empreinte attendue d'une mise a jour (champ Hash, sinon ligne "sha256:" des notes)
    param([AllowNull()] $Update)
    if (-not ($Update -is [System.Collections.IDictionary])) { return $null }
    if ($Update.Contains('Hash') -and "$($Update.Hash)" -match '^[0-9a-fA-F]{64}$') { return "$($Update.Hash)".ToUpperInvariant() }
    return (Get-UpdateExpectedHash -Notes "$($Update.Notes)")
}

function Test-ToolkitUpdateInstallable {
    <#
    .SYNOPSIS
        Pure : $true si la mise a jour peut etre installee directement (archive de
        confiance + empreinte SHA256), sinon seul le lien de telechargement est propose.
    #>
    param([AllowNull()] $Update)
    if (-not $script:UpdateAutoInstall -or -not ($Update -is [System.Collections.IDictionary])) { return $false }
    return [bool]((Test-TrustedUpdateUrl -Url "$($Update.ZipUrl)") -and (Get-ToolkitUpdateHash -Update $Update))
}

function Get-ToolkitUpdaterReport {
    <#
    .SYNOPSIS
        Lit (puis supprime) le compte rendu laisse par Updater.ps1 lors de la derniere
        mise a jour : @{ Result = 'Updated'|'RolledBack'|'Aborted'|'Failed'|'Unknown'; Text }
        ou $null s'il n'y en a pas.
        Sans -Path : nom actuel, sinon ancien nom (une mise a jour DEPUIS une version
        anterieure a la 5.7.3 est faite par l'updater de cette version, qui ecrit l'ancien nom).
    #>
    param([string]$Path, [switch]$Keep)
    if (-not $Path) {
        $tmp = [System.IO.Path]::GetTempPath()
        $Path = @('MilestoneXToolUpdate_error.txt', 'MilestoneToolkitUpdate_error.txt') |
            ForEach-Object { Join-Path $tmp $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if (-not $Path) { return $null }
    }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $text = try { (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop).Trim() } catch { '' }
    if (-not $Keep) { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue }
    $result = 'Unknown'
    $m = [regex]::Matches($text, 'Mise a jour terminee : (\w+)')
    if ($m.Count -gt 0) { $result = $m[$m.Count - 1].Groups[1].Value }
    return @{ Result = $result; Text = $text }
}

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

# Fichiers joints aux releases : "https://github.com/<depot>/releases/download/..." redirige
# vers un de ces hotes (adresse signee, sans le nom du depot). Acceptes UNIQUEMENT comme
# redirection depuis cette adresse ancree ; l'empreinte SHA256 garantit le contenu.
$script:TrustedUpdateAssetHosts = @('release-assets.githubusercontent.com', 'objects.githubusercontent.com')

function Test-TrustedUpdateRedirect {
    <#
    .SYNOPSIS
        Pure : $true si $Url est une etape acceptable d'une redirection partie de $StartUrl.
        Soit une adresse ancree sur le depot (Test-TrustedUpdateUrl), soit, si le depart
        est un fichier joint de release de NOTRE depot, un hote de fichiers GitHub exact.
    #>
    param([string]$Url, [string]$StartUrl, [string[]]$Repo = $script:TrustedUpdateRepos)
    if (Test-TrustedUpdateUrl -Url $Url -Repo $Repo) { return $true }
    if (-not (Test-TrustedUpdateUrl -Url $StartUrl -Repo $Repo)) { return $false }
    $start = [System.Uri]$StartUrl
    if ($start.Host -ne 'github.com') { return $false }
    $isAsset = @($Repo | Where-Object { $_ -and $start.AbsolutePath.StartsWith("/$_/releases/download/", [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
    if (-not $isAsset) { return $false }
    $uri = $null
    if (-not [System.Uri]::TryCreate("$Url", [System.UriKind]::Absolute, [ref]$uri)) { return $false }
    if ($uri.Scheme -ne 'https' -or $uri.UserInfo -or -not $uri.IsDefaultPort) { return $false }
    return ($uri.Host.ToLowerInvariant() -in $script:TrustedUpdateAssetHosts)
}

function Get-UpdateAssetHash {
    # Pure : empreinte "sha256-asset: <64 hex>" du fichier joint ($null si absente)
    param([string]$Notes)
    if ("$Notes" -match '(?im)^\s*sha256-asset\s*[:=]\s*([0-9a-f]{64})\s*$') { return $Matches[1].ToUpperInvariant() }
    return $null
}

function Get-UpdateResumeMode {
    <#
    .SYNOPSIS
        Pure : que faire de la reponse a une (re)prise de telechargement.
        'Append' (206 : la suite du fichier), 'Restart' (200 : le serveur renvoie tout),
        'Complete' (416 alors qu'on a deja des octets : rien a ajouter), 'Fail' sinon.
    #>
    param([int]$StatusCode, [long]$ExistingBytes)
    if ($StatusCode -eq 206 -and $ExistingBytes -gt 0) { return 'Append' }
    if ($StatusCode -eq 200) { return 'Restart' }
    if ($StatusCode -eq 416 -and $ExistingBytes -gt 0) { return 'Complete' }
    return 'Fail'
}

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
        $Repo : un ou plusieurs depots de confiance (par defaut : ancien et nouveau nom).
    #>
    param([string]$Url, [string[]]$Repo = $script:TrustedUpdateRepos)
    $uri = $null
    if (-not [System.Uri]::TryCreate("$Url", [System.UriKind]::Absolute, [ref]$uri)) { return $false }
    if ($uri.Scheme -ne 'https' -or $uri.UserInfo -or -not $uri.IsDefaultPort) { return $false }
    $hostName = $uri.Host.ToLowerInvariant()
    if ($hostName -notin $script:TrustedUpdateHosts) { return $false }
    foreach ($r in @($Repo | Where-Object { $_ })) {
        $prefix = if ($hostName -eq 'api.github.com') { "/repos/$r/" } else { "/$r/" }
        # AbsolutePath est deja normalise par System.Uri ("/a/../b" -> "/b")
        if ($uri.AbsolutePath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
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

# Lanceur de l'outil (a la racine du dossier)
$script:ToolkitLauncherNames = @('Demarrer Milestone XTool.bat')
# Ancien lanceur relais (5.7.1 et 5.7.2), supprime au demarrage par Remove-LegacyLauncher
$script:ToolkitLegacyLauncher = 'Demarrer Milestone Toolkit.bat'

function Remove-LegacyLauncher {
    <#
    .SYNOPSIS
        Supprime l'ancien lanceur relais livre par les versions 5.7.1 et 5.7.2 (la mise a
        jour ne supprime jamais de fichier). Uniquement s'il s'agit bien de ce relais :
        petit fichier qui appelle le nouveau lanceur. Retourne $true s'il a ete supprime.
    #>
    param([Parameter(Mandatory)] [string]$AppRoot)
    $p = Join-Path $AppRoot $script:ToolkitLegacyLauncher
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $p
    if ($item.Length -gt 2KB) { return $false }
    $text = Get-Content -LiteralPath $p -Raw -ErrorAction SilentlyContinue
    if ("$text" -notmatch 'call "%~dp0Demarrer Milestone XTool\.bat"') { return $false }
    try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop; return $true }
    catch { return $false }
}

function Get-ToolkitLauncherPath {
    # Lanceur a relancer apres une mise a jour : le plus recent present
    param([Parameter(Mandatory)] [string]$AppRoot)
    foreach ($n in $script:ToolkitLauncherNames) {
        $p = Join-Path $AppRoot $n
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    return (Join-Path $AppRoot $script:ToolkitLauncherNames[0])
}

function Test-UpdateArchiveLayout {
    <#
    .SYNOPSIS
        Verifie que le dossier extrait ressemble bien a Milestone XTool avant de
        remplacer quoi que ce soit (archive tronquee, mauvais depot, mauvais format).
        Retourne la liste des elements manquants (vide = structure correcte).
    #>
    param([Parameter(Mandatory)] [string]$Root)
    $expected = @('src/App.ps1', 'src/Version.ps1', 'src/Bootstrap.ps1', 'src/Core/Updater.ps1')
    $missing = @($expected | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Root $_) -PathType Leaf) })
    # Lanceur : nouveau nom (5.7.1+) ou ancien
    $launchers = @($script:ToolkitLauncherNames | Where-Object { Test-Path -LiteralPath (Join-Path $Root $_) -PathType Leaf })
    if ($launchers.Count -eq 0) { $missing += $script:ToolkitLauncherNames[0] }
    return $missing
}

function Save-TrustedUpdateArchive {
    <#
    .SYNOPSIS
        Telecharge l'archive en suivant les redirections A LA MAIN (chaque etape verifiee
        par Test-TrustedUpdateRedirect), en plusieurs tentatives AVEC REPRISE quand le
        serveur l'accepte, puis en secours via BITS (service de transfert de Windows).
    .PARAMETER Progress
        Table synchronisee (facultative) : Received / Total (octets), Attempt, Host.
    .NOTES
        v5.5.2 : en 5.5.1 une seule tentative ; une coupure ("connexion fermee par l'hote
        distant") faisait echouer toute la mise a jour.
    #>
    param(
        [Parameter(Mandatory)] [string]$Url,
        [Parameter(Mandatory)] [string]$OutFile,
        [int]$MaxRedirects = 5,
        [int]$Attempts = 4,
        [System.Collections.IDictionary]$Progress = $null,
        [scriptblock]$Pause = { param($Seconds) Start-Sleep -Seconds $Seconds }
    )
    if (-not (Test-TrustedUpdateUrl -Url $Url)) { throw ($script:T.SC_AppUpdateUntrusted -f $Url) }
    if (-not $Progress) { $Progress = @{} }
    $lastError = $null; $lastHost = ''
    if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force }
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        $Progress.Attempt = $attempt
        try {
            $done = Invoke-TrustedUpdateDownloadOnce -Url $Url -OutFile $OutFile -MaxRedirects $MaxRedirects -Progress $Progress
            if ($done) { return }
        }
        catch {
            $lastError = $_.Exception.Message
            if ($_.Exception.InnerException) { $lastError = $_.Exception.InnerException.Message }
            $lastHost = "$($Progress.Host)"
            # Adresse refusee : inutile d'insister
            if ($lastError -like '*Source refus*' -or $lastError -like '*Untrusted*') { throw }
        }
        if ($attempt -lt $Attempts) { & $Pause ([Math]::Min(2 * $attempt, 8)) }
    }
    # Secours : BITS (reprend seul, proxy du systeme). Seulement pour un fichier joint de
    # release (taille connue) ; l'empreinte est verifiee ensuite comme pour le reste.
    $bits = Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue
    if ($bits -and $Url -match '/releases/download/') {
        try {
            $Progress.Host = 'BITS'
            if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force }
            Start-BitsTransfer -Source $Url -Destination $OutFile -ErrorAction Stop
            if ((Test-Path -LiteralPath $OutFile) -and (Get-Item -LiteralPath $OutFile).Length -gt 0) { return }
        }
        catch { $lastError = "$lastError | BITS : $($_.Exception.Message)" }
    }
    $mb = [Math]::Round(([double]$Progress.Received) / 1MB, 1)
    throw ($script:T.UP_DownloadDetails -f $Attempts, $mb, $lastHost, $lastError)
}

function Invoke-TrustedUpdateDownloadOnce {
    <#
    .SYNOPSIS
        Une tentative : suit les redirections verifiees, demande la suite du fichier si des
        octets sont deja la (Range), ecrit par blocs en mettant $Progress a jour.
        Retourne $true quand le fichier est complet.
    #>
    param([string]$Url, [string]$OutFile, [int]$MaxRedirects, [System.Collections.IDictionary]$Progress)
    $existing = if (Test-Path -LiteralPath $OutFile) { (Get-Item -LiteralPath $OutFile).Length } else { 0 }
    $current = $Url
    for ($i = 0; $i -le $MaxRedirects; $i++) {
        if (-not (Test-TrustedUpdateRedirect -Url $current -StartUrl $Url)) { throw ($script:T.SC_AppUpdateUntrusted -f $current) }
        $Progress.Host = ([System.Uri]$current).Host
        $req = [System.Net.HttpWebRequest][System.Net.WebRequest]::Create($current)
        $req.AllowAutoRedirect = $false
        $req.UserAgent = 'MilestoneXToolUpdater'
        $req.Timeout = 60000
        $req.ReadWriteTimeout = 120000
        if ($existing -gt 0) { $req.AddRange([long]$existing) }
        $resp = $null
        try {
            try { $resp = [System.Net.HttpWebResponse]$req.GetResponse() }
            catch [System.Net.WebException] {
                if ($_.Exception.Response) { $resp = [System.Net.HttpWebResponse]$_.Exception.Response } else { throw }
            }
            $code = [int]$resp.StatusCode
            if ($code -ge 300 -and $code -lt 400) {
                $location = $resp.Headers['Location']
                if (-not $location) { throw "Redirection sans destination ($code)." }
                $current = ([System.Uri]::new([System.Uri]$current, $location)).AbsoluteUri
                continue
            }
            $mode = Get-UpdateResumeMode -StatusCode $code -ExistingBytes $existing
            switch ($mode) {
                'Complete' { return $true }
                'Fail'     { throw "Telechargement refuse par le serveur (HTTP $code)." }
            }
            $append = ($mode -eq 'Append')
            if (-not $append) { $existing = 0 }
            $len = [long]$resp.ContentLength
            $Progress.Total = if ($len -gt 0) { $existing + $len } else { 0 }
            $Progress.Received = $existing
            $in = $resp.GetResponseStream()
            $fileMode = if ($append) { [System.IO.FileMode]::Append } else { [System.IO.FileMode]::Create }
            $out = [System.IO.File]::Open($OutFile, $fileMode, [System.IO.FileAccess]::Write)
            try {
                $buffer = New-Object byte[] 262144
                while (($n = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $out.Write($buffer, 0, $n)
                    $Progress.Received = [long]$Progress.Received + $n
                }
            }
            finally { $out.Dispose(); $in.Dispose() }
            # Taille annoncee non atteinte : coupure silencieuse, on reprendra
            if ($Progress.Total -gt 0 -and [long]$Progress.Received -lt [long]$Progress.Total) {
                throw ("Transfert incomplet ({0} / {1} octets)." -f $Progress.Received, $Progress.Total)
            }
            return $true
        }
        finally { if ($resp) { $resp.Close() } }
    }
    throw 'Trop de redirections lors du telechargement de la mise a jour.'
}

function Start-UpdateCheckAsync {
    <#
    .SYNOPSIS
        Lance la verification dans un runspace. Retourne un objet a interroger avec
        Get-UpdateCheckResult (jamais bloquant).
    #>
    param([string]$CurrentVersion, [string]$Repo = $script:TrustedUpdateRepo)

    $url = (Get-ToolkitUpdateLinks -Repo $Repo).VersionUrl
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($Url, $Repo, $CoreFile, $Current)
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $headers = @{ 'User-Agent' = 'MilestoneXToolUpdateCheck' }
        $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop -Headers $headers
        $content = "$($r.Content)"
        $release = $null
        # Version plus recente : on lit aussi la release (archive + empreinte). Un echec ici
        # n'empeche pas la proposition : on retombe sur le simple lien de telechargement.
        try {
            . $CoreFile
            $remote = Get-ToolkitVersionFromScript -Content $content
            if ($remote -and (Test-UpdateAvailable -RemoteTag $remote -CurrentVersion $Current)) {
                $rel = Invoke-WebRequest -Uri "https://api.github.com/repos/$Repo/releases/tags/v$remote" `
                    -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop -Headers $headers
                $release = $rel.Content | ConvertFrom-Json
            }
        }
        catch { $release = $null }
        [pscustomobject]@{ Content = $content; Release = $release }
    }).AddArgument($url).AddArgument($Repo).AddArgument($PSCommandPath).AddArgument($CurrentVersion)
    return [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke(); Current = $CurrentVersion; Repo = $Repo; Done = $false }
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
        # Pas de test de HadErrors : une erreur rattrapee (lecture de la release) peut le
        # positionner alors que la version, elle, a bien ete lue.
        $res = $out | Where-Object { $_ -and $_.PSObject.Properties['Content'] } | Select-Object -First 1
        if (-not $res) { return @{ Status = 'Error'; Update = $null } }
        return New-ToolkitUpdateCheckResult -RemoteContent "$($res.Content)" -CurrentVersion $Check.Current `
            -Repo $Check.Repo -Release $res.Release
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
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Update,
        [System.Collections.IDictionary]$Progress = $null)

    if (-not (Test-TrustedUpdateUrl -Url $Update.ZipUrl)) {
        throw ($script:T.SC_AppUpdateUntrusted -f $Update.ZipUrl)
    }
    $expectedHash = Get-ToolkitUpdateHash -Update $Update
    if (-not $expectedHash) { throw $script:T.SC_AppUpdateNoHash }

    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("MilestoneXToolUpdate_{0}" -f [guid]::NewGuid().ToString('N'))
    $zipPath = Join-Path $tempDir 'release.zip'
    $extract = Join-Path $tempDir 'extract'
    try {
        New-Item -Path $tempDir, $extract -ItemType Directory -Force | Out-Null
        Save-TrustedUpdateArchive -Url $Update.ZipUrl -OutFile $zipPath -Progress $Progress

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
    # Progression partagee avec la fenetre (Mo recus / total, tentative)
    $progress = [hashtable]::Synchronized(@{ Received = [long]0; Total = [long]0; Attempt = 0; Host = '' })
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($CoreFile, $Update, $Texts, $Progress)
        $script:T = $Texts
        . $CoreFile
        Get-ToolkitUpdatePackage -Update $Update -Progress $Progress
    }).AddArgument($PSCommandPath).AddArgument($Update).AddArgument($script:T).AddArgument($progress)
    return [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke(); Progress = $progress }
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
    $batPath = Get-ToolkitLauncherPath -AppRoot $AppRoot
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

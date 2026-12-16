<#
.SYNOPSIS
    Outils de diagnostic : description de l'environnement, en-tete de session dans
    le journal, anonymisation et "pack diagnostic" (archive .zip a envoyer pour analyse).
.DESCRIPTION
    Le pack diagnostic contient :
      - environnement.txt : versions (application, PowerShell, Windows, modules) ;
      - parametres.json   : les parametres de l'application (aucun mot de passe) ;
      - les journaux des derniers jours (et les transcriptions du mode detaille) ;
      - les journaux MIP SDK ecrits par MilestonePSTools (connexion, SDK), 2 derniers
        jours, ~5 Mo au plus, les plus recents d'abord (dossier journaux_mipsdk).
    Avant d'etre mis dans l'archive, tous les textes sont ANONYMISES : nom du poste,
    nom de l'utilisateur, serveurs Milestone (connecte et memorises), serveurs
    d'enregistrement et cameras connus, adresses IPv4/IPv6, MAC et noms d'hotes des
    adresses web sont remplaces par des reperes ([POSTE], [UTILISATEUR], [SERVEUR],
    [CAMERA], [IP1], [MAC1], [HOTE1]...). Les fichiers d'origine dans Logs/ ne sont
    pas modifies.
#>

function Get-ToolkitEnvironmentInfo {
    <#
    .SYNOPSIS
        Retourne un dictionnaire ordonne decrivant l'environnement d'execution.
    #>
    param(
        [string]$AppVersion = $script:AppVersion,
        [string]$Lang
    )

    $info = [ordered]@{}
    $info['Application']      = "Milestone XTool v$AppVersion"
    $info['Date']             = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
    $info['Session']          = $script:LogSessionId
    $info['PowerShell']       = "$($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"
    $info['CLR']              = "$([System.Environment]::Version)"
    $info['Systeme']          = "$([System.Environment]::OSVersion.VersionString)"
    $info['Processus 64 bits'] = [System.Environment]::Is64BitProcess
    $info['Culture']          = "$([System.Globalization.CultureInfo]::CurrentCulture.Name) / interface $([System.Globalization.CultureInfo]::CurrentUICulture.Name)"
    if ($Lang) { $info['Langue application'] = $Lang }

    try {
        $caption = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).Caption
        if ($caption) { $info['Windows'] = "$caption" }
    }
    catch { Write-Verbose "Get-CimInstance indisponible : $_" }

    # Modules : version chargee, origine et ecart avec la version embarquee
    foreach ($row in @(Get-ToolkitModuleVersionRows)) {
        $info["Module $($row.Name)"] = $row.DiagnosticText
    }
    return $info
}

$script:ToolkitTrackedModules = @('MilestonePSTools', 'MipSdkRedist', 'ImportExcel')
# Modules suivis mais plus necessaires : MipSdkRedist est inclus dans MilestonePSTools 25
# (affiche seulement s'il est present sur le PC, sans alerte).
$script:ToolkitOptionalModules = @('MipSdkRedist')

function ConvertTo-ToolkitModuleRow {
    <#
    .SYNOPSIS
        Pure : etat d'un module PowerShell pour "A propos" et le pack diagnostic.
        State = Loaded (charge), Installed (present mais non charge) ou Absent.
    #>
    param(
        [Parameter(Mandatory)] [string]$Name,
        [string]$Version, [string]$ModuleBase, [bool]$Loaded,
        [string]$BundledVersion, [string]$DependenciesPath,
        [bool]$Required = $true
    )
    $fromProject = $false
    if ($DependenciesPath -and $ModuleBase) {
        $fromProject = $ModuleBase.StartsWith($DependenciesPath.TrimEnd('\', '/'), [System.StringComparison]::OrdinalIgnoreCase)
    }
    $state = if ($Loaded) { 'Loaded' } elseif ($Version) { 'Installed' } else { 'Absent' }
    $diag = switch ($state) {
        'Loaded'    { Format-ModuleLoadInfo -Version $Version -ModuleBase $ModuleBase -BundledVersion $BundledVersion -DependenciesPath $DependenciesPath }
        'Installed' { "$Version (installe, non charge)" + $(if ($BundledVersion) { " ; version embarquee $BundledVersion" }) }
        default     { 'absent' + $(if ($BundledVersion) { " ; version embarquee $BundledVersion" }) }
    }
    if (-not $Required) { $diag += ' (non requis)' }
    [pscustomobject]@{
        Name           = $Name
        Version        = $Version
        State          = $state
        FromProject    = $fromProject
        BundledVersion = $BundledVersion
        Required       = $Required
        Mismatch       = [bool]($Required -and $Version -and $BundledVersion -and $Version -ne $BundledVersion)
        DiagnosticText = $diag
    }
}

function Get-ToolkitModuleVersionRows {
    <#
    .SYNOPSIS
        Modules PowerShell utilises par l'outil : version chargee (ou installee), origine
        (embarque dans l'outil ou installe sur le PC) et version embarquee attendue.
    #>
    $bundled = @{}
    if (Get-Command Get-RequiredModules -ErrorAction SilentlyContinue) {
        try { foreach ($r in @(Get-RequiredModules)) { $bundled[$r.Name] = "$($r.Version)" } }
        catch { Write-Verbose "Manifeste des paquets illisible : $_" }
    }
    $deps = if ($script:ToolkitDependenciesPath) { "$script:ToolkitDependenciesPath" } else { '' }
    foreach ($m in $script:ToolkitTrackedModules) {
        $loaded = Get-Module -Name $m | Select-Object -First 1
        $mod = if ($loaded) { $loaded } else {
            Get-Module -Name $m -ListAvailable -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
        }
        $required = $m -notin $script:ToolkitOptionalModules
        if (-not $required -and -not $mod) { continue }   # non requis et absent : rien a signaler
        ConvertTo-ToolkitModuleRow -Name $m -Version $(if ($mod) { "$($mod.Version)" } else { '' }) `
            -ModuleBase $(if ($mod) { "$($mod.ModuleBase)" } else { '' }) -Loaded ([bool]$loaded) `
            -BundledVersion "$($bundled[$m])" -DependenciesPath $deps -Required $required
    }
}

function Format-ToolkitModuleRow {
    <#
    .SYNOPSIS
        Pure : ligne lisible pour "A propos" ("MilestonePSTools 25.2.61 - fourni avec l'outil").
    #>
    param([Parameter(Mandatory)] $Row, [Parameter(Mandatory)] [hashtable]$Strings)
    $text = switch ($Row.State) {
        'Loaded'    { $Strings.AB_ModLoaded -f $Row.Name, $Row.Version, $(if ($Row.FromProject) { $Strings.AB_ModFromProject } else { $Strings.AB_ModFromPc }) }
        'Installed' { $Strings.AB_ModInstalled -f $Row.Name, $Row.Version }
        default     { $Strings.AB_ModAbsent -f $Row.Name }
    }
    if ($Row.Mismatch) { $text += ' ' + ($Strings.AB_ModMismatch -f $Row.BundledVersion) }
    if ($Row.PSObject.Properties['Required'] -and -not $Row.Required) { $text += ' ' + $Strings.AB_ModNotRequired }
    return $text
}

function Format-ModuleLoadInfo {
    <#
    .SYNOPSIS
        Pure : texte du pack diagnostic pour un module charge : origine (projet ou PC)
        et ecart eventuel avec la version embarquee (cause frequente de comportement different).
    #>
    param([string]$Version, [string]$ModuleBase, [string]$BundledVersion, [string]$DependenciesPath)
    $fromProject = $false
    if ($DependenciesPath -and $ModuleBase) {
        $root = $DependenciesPath.TrimEnd('\', '/')
        $fromProject = $ModuleBase.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)
    }
    $origin = if ($fromProject) { 'charge depuis le projet' } else { 'charge depuis le PC' }
    $text = "$Version ($origin)"
    if ($BundledVersion -and $BundledVersion -ne $Version) { $text += " ; ATTENTION version embarquee $BundledVersion" }
    elseif ($BundledVersion -and -not $fromProject) { $text += " ; ATTENTION paquet embarque non utilise" }
    return $text
}

function Format-EnvironmentInfo {
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Info)
    $width = ($Info.Keys | ForEach-Object { "$_".Length } | Measure-Object -Maximum).Maximum
    return (($Info.Keys | ForEach-Object { "{0} : {1}" -f "$_".PadRight($width), $Info[$_] }) -join "`n")
}

function Write-LogSessionHeader {
    <#
    .SYNOPSIS
        Ecrit en tete de session dans le journal : versions et parametres. C'est la
        premiere chose a lire pour comprendre un probleme signale.
    #>
    param(
        [System.Collections.IDictionary]$Info = (Get-ToolkitEnvironmentInfo),
        [hashtable]$Settings
    )
    $text = "===== DEMARRAGE DE SESSION =====`n" + (Format-EnvironmentInfo -Info $Info)
    if ($Settings) {
        $json = ConvertTo-Json -InputObject $Settings -Depth 5 -Compress
        $text += "`nParametres : $json"
    }
    Write-ActivityLog -Message $text -Level 'INFO'
}

# Hotes publics sans information sur le client : gardes en clair dans les adresses web
$script:DiagnosticPublicHosts = @('localhost', 'github.com', 'api.github.com', 'codeload.github.com',
    'www.powershellgallery.com', 'powershellgallery.com', 'www.milestonesys.com', 'doc.milestonesys.com')

function Protect-DiagnosticText {
    <#
    .SYNOPSIS
        Anonymise un texte : remplace les valeurs sensibles par des reperes, puis les
        adresses (web, MAC, IPv6, IPv4) par des reperes numerotes [HOTE1], [MAC1], [IP1]...
        La meme valeur garde le meme repere, ce qui permet encore de suivre un
        equipement d'une ligne a l'autre.
    .PARAMETER Replacements
        Dictionnaire valeur sensible -> repere, ex. @{ 'SRV-VMS01' = '[SERVEUR]' }.
    .PARAMETER IpMap
        Tables partagees entre plusieurs fichiers pour garder des reperes coherents
        (IpMap : IPv4 et IPv6 ; MacMap : adresses MAC ; HostMap : noms d'hotes des URL).
    #>
    param(
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Text,
        [hashtable]$Replacements = @{},
        [hashtable]$IpMap = @{},
        [hashtable]$MacMap = @{},
        [hashtable]$HostMap = @{}
    )
    $out = $Text
    $ic = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase

    # 1. Valeurs connues, en UNE passe (rapide meme avec des milliers de noms de cameras).
    #    Les plus longues d'abord : "SRV-VMS01.domaine.local" avant "SRV-VMS01".
    $keys = @($Replacements.Keys | ForEach-Object { "$_" } | Where-Object { $_.Trim().Length -ge 3 } |
        Sort-Object -Property @{ Expression = { $_.Length }; Descending = $true }, @{ Expression = { $_ } })
    if ($keys.Count -gt 0) {
        $lookup = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $keys) { if (-not $lookup.ContainsKey($k)) { $lookup[$k] = "$($Replacements[$k])" } }
        $pattern = ($keys | ForEach-Object { [regex]::Escape($_) }) -join '|'
        $out = [regex]::Replace($out, $pattern, { param($m) $lookup[$m.Value] }, $ic)
    }

    # 2. Nom d'hote des adresses web (http://camera-hall.corp.local/...). Les adresses
    #    IP sont laissees a l'etape 4 (repere [IPn] coherent avec le reste du texte).
    $urlPattern = '(?<scheme>\b(?:https?|rtsp|rtmp|ftp|net\.tcp|wss?)://)(?<user>[^@\s/]+@)?(?<host>[^\s/:''"<>()\[\]\\]+)'
    $out = [regex]::Replace($out, $urlPattern, {
        param($m)
        $hostName = $m.Groups['host'].Value
        $userPart = if ($m.Groups['user'].Success) { '[IDENTIFIANT]@' } else { '' }
        $isIp = $hostName -match '^\d{1,3}(\.\d{1,3}){3}$'
        if ($isIp -or $hostName.ToLowerInvariant() -in $script:DiagnosticPublicHosts) {
            return $m.Groups['scheme'].Value + $userPart + $hostName
        }
        $key = $hostName.ToLowerInvariant()
        if (-not $HostMap.ContainsKey($key)) { $HostMap[$key] = "[HOTE$($HostMap.Count + 1)]" }
        return $m.Groups['scheme'].Value + $userPart + $HostMap[$key]
    }, $ic)

    # 3. Adresses MAC (aa:bb:cc:dd:ee:ff ou aa-bb-cc-dd-ee-ff, meme separateur partout)
    $macPattern = '(?<![\w:-])[0-9a-f]{2}([:-])[0-9a-f]{2}(?:\1[0-9a-f]{2}){4}(?![\w:-])'
    $out = [regex]::Replace($out, $macPattern, {
        param($m)
        $key = $m.Value.ToLowerInvariant() -replace '-', ':'
        if (-not $MacMap.ContainsKey($key)) { $MacMap[$key] = "[MAC$($MacMap.Count + 1)]" }
        return $MacMap[$key]
    }, $ic)

    # 4. Adresses IP, en une passe pour numeroter dans l'ordre du texte.
    #    IPv4 : 4 nombres de 0 a 255 (un numero de version "v5.0.0.1" est exclu par le "v").
    #    IPv6 : candidat large puis validation stricte : il faut "::" ou 8 groupes
    #    (une heure 12:30:45 n'en a que 3), au moins 2 groupes non vides
    #    ("[Type]::Add" n'est pas une adresse), et .NET doit la reconnaitre.
    $ipv4 = '(?<![\w.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\w.])'
    $ipv6 = '(?<![\w:.\]])(?:[0-9a-f]{0,4}:){2,7}[0-9a-f]{0,4}(?:%\w+)?(?![\w:.])'
    $out = [regex]::Replace($out, "(?<v4>$ipv4)|(?<v6>$ipv6)", {
        param($m)
        $value = $m.Value
        if ($m.Groups['v4'].Success) {
            # Adresses sans information sensible : laissees telles quelles
            if ($value -in '127.0.0.1', '0.0.0.0', '255.255.255.255') { return $value }
            $key = $value
        }
        else {
            $core   = $value.Split('%')[0]
            $groups = @($core.Split(':') | Where-Object { $_ })
            $colons = ($core.ToCharArray() | Where-Object { $_ -eq ':' }).Count
            if ($groups.Count -lt 2 -or (-not $core.Contains('::') -and $colons -ne 7)) { return $value }
            $parsed = $null
            if (-not [System.Net.IPAddress]::TryParse($core, [ref]$parsed) -or
                $parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetworkV6 -or
                [System.Net.IPAddress]::IsLoopback($parsed)) { return $value }
            $key = $parsed.ToString().ToLowerInvariant()
        }
        if (-not $IpMap.ContainsKey($key)) { $IpMap[$key] = "[IP$($IpMap.Count + 1)]" }
        return $IpMap[$key]
    }, $ic)
    return $out
}

function Get-DiagnosticReplacements {
    <#
    .SYNOPSIS
        Construit la liste des valeurs a masquer : poste, utilisateur, domaine, serveurs
        (y compris ceux memorises dans les parametres), dernier compte utilise, et les
        noms de serveurs d'enregistrement / cameras s'ils sont fournis.
    .PARAMETER Settings
        Parametres de l'application : lastUser, lastServer et recentServers sont masques.
    .PARAMETER RecorderNames
        Noms des serveurs d'enregistrement deja connus (aucune requete au serveur ici).
    .PARAMETER CameraNames
        Noms des cameras deja connus (idem).
    #>
    param(
        [string[]]$ServerNames = @(),
        [System.Collections.IDictionary]$Settings,
        [string[]]$RecorderNames = @(),
        [string[]]$CameraNames = @()
    )
    $map = @{}
    $add = { param($value, $tag) if ($value -and "$value".Trim().Length -ge 3) { $map["$value".Trim()] = $tag } }
    # Ordre = priorite : une valeur ecrite plus tard remplace le repere d'une valeur
    # identique ecrite avant. Cameras d'abord (le moins precis), poste/utilisateur ensuite.
    foreach ($n in $CameraNames)   { & $add $n '[CAMERA]' }
    foreach ($n in $RecorderNames) { & $add $n '[ENREGISTREUR]' }

    $servers = [System.Collections.Generic.List[string]]::new()
    foreach ($s in $ServerNames) { if ($s) { $servers.Add("$s") } }
    if ($Settings) {
        if ($Settings['lastServer']) { $servers.Add("$($Settings['lastServer'])") }
        foreach ($s in @($Settings['recentServers'])) {
            # Entree texte ou objet { server = ... } selon la version des parametres
            $name = if ($s -is [System.Collections.IDictionary]) { $s['server'] } elseif ($s -is [string]) { $s } else { $s.server }
            if ($name) { $servers.Add("$name") }
        }
    }
    foreach ($s in $servers) {
        & $add $s '[SERVEUR]'
        # Nom sans le protocole ni le port, puis nom court : "http://srv01.corp.local:80" -> "srv01"
        $hostOnly = ("$s" -replace '^[a-z][a-z0-9+.-]*://', '').Split('/')[0].Split(':')[0]
        if ($hostOnly -notmatch '^[\d.]+$') {
            & $add $hostOnly '[SERVEUR]'
            & $add $hostOnly.Split('.')[0] '[SERVEUR]'
        }
    }

    # Domaine avant le poste : sur un poste hors domaine, Windows renvoie le nom du poste
    # comme domaine, et le repere [POSTE] (ecrit ensuite) doit l'emporter.
    & $add ([System.Environment]::UserDomainName) '[DOMAINE]'
    & $add ([System.Environment]::MachineName) '[POSTE]'
    if ($Settings -and $Settings['lastUser']) {
        $user = "$($Settings['lastUser'])"
        & $add $user '[UTILISATEUR]'
        # "DOMAINE\compte" ou "compte@domaine" : on masque aussi le compte seul
        $account = if ($user.Contains('\')) { $user.Split('\')[-1] } else { $user.Split('@')[0] }
        & $add $account '[UTILISATEUR]'
    }
    & $add ([System.Environment]::UserName) '[UTILISATEUR]'
    return $map
}

function Get-DefaultMipSdkLogDirectory {
    # Dossier des journaux MIP SDK du module (23.3.33+) ; '' hors Windows
    if (-not $env:ProgramData) { return '' }
    return (Join-Path $env:ProgramData 'Milestone\MIPSDK')
}

function Select-MipSdkLogFiles {
    <#
    .SYNOPSIS
        Pure : choisit les journaux MIP SDK a joindre. Les plus recents d'abord, modifies
        depuis Since, jusqu'a MaxBytes au total. Si le plus recent depasse a lui seul la
        limite, seule sa FIN est gardee (TailBytes) : ce sont les lignes utiles.
    .OUTPUTS
        Objets @{ File; TailBytes } (TailBytes = 0 : fichier entier).
    #>
    param(
        [object[]]$Files = @(),
        [datetime]$Since,
        [long]$MaxBytes = 5MB
    )
    $total = [long]0
    $sorted = @($Files | Where-Object { $_ -and $_.LastWriteTime -ge $Since } |
        Sort-Object -Property LastWriteTime -Descending)
    foreach ($f in $sorted) {
        $size = [long]$f.Length
        if ($total -eq 0 -and $size -gt $MaxBytes) {
            [pscustomobject]@{ File = $f; TailBytes = $MaxBytes }
            break
        }
        if ($total + $size -gt $MaxBytes) { break }
        $total += $size
        [pscustomobject]@{ File = $f; TailBytes = [long]0 }
    }
}

function Read-SharedTextFile {
    <#
    .SYNOPSIS
        Lit un fichier texte encore ouvert en ecriture par un autre programme
        (FileShare.ReadWrite). TailBytes > 0 : seulement la fin, sans la 1re ligne coupee.
    #>
    param([Parameter(Mandatory)] [string]$Path, [long]$TailBytes = 0)
    $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        $cut = $TailBytes -gt 0 -and $fs.Length -gt $TailBytes
        if ($cut) { $fs.Seek(-$TailBytes, [System.IO.SeekOrigin]::End) | Out-Null }
        $reader = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8)
        $content = $reader.ReadToEnd()
        $reader.Dispose()
        if ($cut) {
            $nl = $content.IndexOf("`n")
            if ($nl -ge 0) { $content = $content.Substring($nl + 1) }
            $content = "[... debut du fichier tronque ...]`n" + $content
        }
        return $content
    }
    finally { $fs.Dispose() }
}

function New-DiagnosticPackage {
    <#
    .SYNOPSIS
        Cree l'archive Diagnostic_AAAA-MM-JJ_HHmm_v<version>.zip et retourne son chemin.
    .PARAMETER Days
        Nombre de jours de journaux a inclure.
    .PARAMETER NoAnonymize
        Ne pas anonymiser (deconseille : a reserver a un usage interne).
    #>
    param(
        [Parameter(Mandatory)] [string]$LogDirectory,
        [Parameter(Mandatory)] [string]$OutputDirectory,
        [hashtable]$Settings,
        [System.Collections.IDictionary]$EnvironmentInfo = (Get-ToolkitEnvironmentInfo),
        [string[]]$ServerNames = @(),
        # Noms deja connus de la session (tableau de bord) : pas de requete au serveur
        [string[]]$RecorderNames = @(),
        [string[]]$CameraNames = @(),
        [string]$Notes,
        [int]$Days = 7,
        # Journaux MIP SDK du module : ignores sans bruit si le dossier n'existe pas
        [string]$MipSdkLogDirectory = (Get-DefaultMipSdkLogDirectory),
        [int]$MipSdkDays = 2,
        [long]$MipSdkMaxBytes = 5MB,
        [switch]$NoAnonymize,
        # 5.7.1 : version de l'outil dans le nom de l'archive ('' : aucune)
        [AllowEmptyString()] [string]$Version = "$script:AppVersion"
    )

    $stamp   = Get-Date -Format 'yyyy-MM-dd_HHmm'
    if ($Version) { $stamp += "_v$Version" }
    $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("MilestoneToolkit_diag_" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -Path $workDir -ItemType Directory -Force | Out-Null

    $replacements = if ($NoAnonymize) { @{} } else {
        Get-DiagnosticReplacements -ServerNames $ServerNames -Settings $Settings `
            -RecorderNames $RecorderNames -CameraNames $CameraNames
    }
    $ipMap = @{}; $macMap = @{}; $hostMap = @{}
    $utf8  = [System.Text.UTF8Encoding]::new($true)   # BOM : lisible dans le Bloc-notes
    $protect = {
        param([string]$t)
        if ($NoAnonymize) { return $t }
        return Protect-DiagnosticText -Text $t -Replacements $replacements -IpMap $ipMap -MacMap $macMap -HostMap $hostMap
    }

    try {
        # 1. Environnement
        $envText = Format-EnvironmentInfo -Info $EnvironmentInfo
        if ($Notes) { $envText += "`n`nRemarques :`n$Notes" }
        $envText += "`n`nAnonymise : $(-not $NoAnonymize)"
        [System.IO.File]::WriteAllText((Join-Path $workDir 'environnement.txt'), (& $protect $envText), $utf8)

        # 2. Parametres
        if ($Settings) {
            $json = ConvertTo-Json -InputObject $Settings -Depth 5
            [System.IO.File]::WriteAllText((Join-Path $workDir 'parametres.json'), (& $protect $json), $utf8)
        }

        # 3. Journaux recents
        $copied = 0
        if (Test-Path -LiteralPath $LogDirectory) {
            $limit = (Get-Date).Date.AddDays(-[Math]::Max(0, $Days - 1))
            $logs = Get-ChildItem -LiteralPath $LogDirectory -File -ErrorAction SilentlyContinue |
                Where-Object { ($_.Name -like 'MilestoneToolkit_*.log' -or $_.Name -like 'Transcript_*.txt') -and $_.LastWriteTime -ge $limit } |
                Sort-Object Name
            $logDir = Join-Path $workDir 'journaux'
            New-Item -Path $logDir -ItemType Directory -Force | Out-Null
            foreach ($f in $logs) {
                # Lecture partagee : le journal du jour est encore ouvert en ecriture
                $content = Read-SharedTextFile -Path $f.FullName
                [System.IO.File]::WriteAllText((Join-Path $logDir $f.Name), (& $protect $content), $utf8)
                $copied++
            }
        }

        # 4. Journaux MIP SDK (MilestonePSTools*.log) : utiles pour les problemes de
        #    connexion. Facultatifs : toute erreur ici est ignoree (pack quand meme cree).
        $mipCopied = 0
        if ($MipSdkLogDirectory -and (Test-Path -LiteralPath $MipSdkLogDirectory)) {
            try {
                $mipFiles = @(Get-ChildItem -LiteralPath $MipSdkLogDirectory -File -Filter 'MilestonePSTools*.log' -ErrorAction SilentlyContinue)
                $since = (Get-Date).Date.AddDays(-[Math]::Max(0, $MipSdkDays - 1))
                $selected = @(Select-MipSdkLogFiles -Files $mipFiles -Since $since -MaxBytes $MipSdkMaxBytes)
                if ($selected.Count -gt 0) {
                    $mipDir = Join-Path $workDir 'journaux_mipsdk'
                    New-Item -Path $mipDir -ItemType Directory -Force | Out-Null
                    foreach ($sel in $selected) {
                        try {
                            $content = Read-SharedTextFile -Path $sel.File.FullName -TailBytes $sel.TailBytes
                            [System.IO.File]::WriteAllText((Join-Path $mipDir $sel.File.Name), (& $protect $content), $utf8)
                            $mipCopied++
                        }
                        catch { Write-Verbose "Journal MIP SDK illisible ($($sel.File.Name)) : $_" }
                    }
                }
            }
            catch { Write-Verbose "Journaux MIP SDK ignores : $_" }
        }

        # 5. Archive
        if (-not (Test-Path -LiteralPath $OutputDirectory)) {
            New-Item -Path $OutputDirectory -ItemType Directory -Force | Out-Null
        }
        $zip = Join-Path $OutputDirectory "Diagnostic_$stamp.zip"
        if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
        Compress-Archive -Path (Join-Path $workDir '*') -DestinationPath $zip -ErrorAction Stop

        return [pscustomobject]@{ Path = $zip; LogFiles = $copied; MipSdkLogFiles = $mipCopied; Anonymized = (-not $NoAnonymize) }
    }
    finally {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

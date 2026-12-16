<#
.SYNOPSIS
    Service de parametres de Milestone XTool — SOURCE UNIQUE DE VERITE.
.DESCRIPTION
    Les reglages de l'utilisateur sont stockes dans UserData/settings.json.
    Ce dossier n'est jamais livre dans les mises a jour : les reglages du client
    survivent donc a chaque mise a jour (l'ancien config.json etait ecrase).

    Fonctionnement :
      1. On part des valeurs par defaut (Get-DefaultSettings).
      2. On fusionne par-dessus le fichier de l'utilisateur s'il existe.
         S'il n'existe pas mais qu'un ancien config.json est present, on le migre.
      3. On valide/corrige chaque valeur (Test-ToolkitSettings) : un fichier
         abime ou modifie a la main ne peut jamais faire planter l'application.

    Toutes les fonctions de ce fichier sont "pures" (aucune dependance a WPF ni a
    Milestone) : elles sont couvertes par les tests automatiques (tests/).
#>

$script:SettingsSchemaVersion = 1

# Valeurs autorisees — partagees avec la fenetre de parametres
$script:AllowedLanguages     = @('fr', 'en')
$script:AllowedCsvDelimiters = @(';', ',', "`t", '|')
$script:AllowedCsvEncodings  = @('UTF8', 'Unicode', 'Default', 'ASCII')
$script:AllowedAuthModes     = @('windows', 'windowsOther', 'basic')
$script:MaxRecentServers     = 10
# Pages de la fenetre principale (derniere page ouverte memorisee)
$script:AllowedPages         = @('Home', 'Cameras', 'Exports', 'Changes', 'Journal')

function Get-DefaultSettings {
    <#
    .SYNOPSIS
        Retourne un NOUVEL objet de parametres par defaut (hashtable ordonnee).
    #>
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param()

    [ordered]@{
        schemaVersion   = $script:SettingsSchemaVersion
        language        = $null           # $null = demander au premier lancement
        outputDirectory = './Output'
        timestampFiles  = $true           # Ajoute la date/heure au nom des rapports
        openOutputAfter = $true           # Propose d'ouvrir le dossier apres un export
        snapshotQuality = 95
        csvDelimiter    = ';'
        csvEncoding     = 'UTF8'
        autoConnect     = $false          # Reconnexion automatique au dernier serveur (remplace autoLogin)
        authMode        = 'windows'       # windows | windowsOther | basic
        lastServer      = ''
        recentServers   = @()             # 10 max, le plus recent en premier
        lastUser        = ''              # Jamais de mot de passe memorise
        simulationMode  = $false          # Actions qui modifient le serveur : simulees seulement
        debugLogging    = $false          # Journal detaille (diagnostic) : plus verbeux, a activer sur demande
        backgroundTasks = $true           # Actions en arriere-plan (fenetre jamais figee) ; $false = mode classique
        taskTimeoutMinutes = 60           # Duree maximale d'une action avant arret force ; 0 = illimite
        parallelism     = 4               # Cameras traitees en meme temps (captures, statistiques) ; 1 = une par une
        retentionRequiredDays = 0         # Controle de la retention : jours exiges ; 0 = retention configuree du stockage
        autoUpdate      = [ordered]@{ enabled = $true }
        dashboard       = [ordered]@{
            refreshOnStart       = $false  # L'analyse de sante se lance a la demande (bouton Actualiser)
            includeRetention     = $false  # Analyse de retention (plus lente sur gros parcs)
            includeMac           = $true   # Adresses MAC des boitiers (un appel par boitier, en parallele)
            licenseWarningDays   = 30
            retentionWarningDays = 7
        }
        # Formats des rapports : HTML (livrable client) par defaut ; Excel et CSV en option
        reports         = [ordered]@{
            html = $true
            xlsx = $false
            csv  = $false
        }
        branding        = [ordered]@{
            companyName = ''              # Affiche dans le titre et les rapports
        }
        lastExportPreset = ''
        # Taille et position de la fenetre principale a la fermeture (width = 0 : jamais memorisee)
        window          = [ordered]@{
            left      = 0
            top       = 0
            width     = 0
            height    = 0
            maximized = $false
            lastPage  = 'Home'
        }
    }
}

function ConvertTo-Hashtable {
    <#
    .SYNOPSIS
        Convertit recursivement un PSCustomObject (ConvertFrom-Json) en hashtable ordonnee.
        PowerShell 5.1 ne dispose pas de ConvertFrom-Json -AsHashtable.
    #>
    param([Parameter(ValueFromPipeline)] $InputObject)

    process {
        if ($null -eq $InputObject) { return $null }

        if ($InputObject -is [System.Collections.IDictionary]) {
            $h = [ordered]@{}
            foreach ($k in $InputObject.Keys) { $h[$k] = ConvertTo-Hashtable $InputObject[$k] }
            return $h
        }
        if ($InputObject -is [psobject] -and $InputObject.PSObject.Properties.Count -gt 0 -and
            $InputObject -isnot [string] -and $InputObject -isnot [ValueType] -and
            $InputObject -isnot [System.Collections.IEnumerable]) {
            $h = [ordered]@{}
            foreach ($p in $InputObject.PSObject.Properties) { $h[$p.Name] = ConvertTo-Hashtable $p.Value }
            return $h
        }
        if ($InputObject -is [System.Collections.IEnumerable] -and $InputObject -isnot [string]) {
            # La virgule empeche PowerShell de "derouler" le tableau a la sortie
            return , @($InputObject | ForEach-Object { ConvertTo-Hashtable $_ })
        }
        return $InputObject
    }
}

function Merge-Settings {
    <#
    .SYNOPSIS
        Fusionne $Override par-dessus $Base (recursif). Seules les cles connues de
        $Base sont conservees : une cle inconnue (faute de frappe...) est ignoree.
    #>
    param(
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Base,
        [System.Collections.IDictionary]$Override
    )

    $result = [ordered]@{}
    foreach ($key in $Base.Keys) {
        $baseVal = $Base[$key]
        if ($Override -and $Override.Contains($key)) {
            $ovVal = $Override[$key]
            if ($baseVal -is [System.Collections.IDictionary]) {
                $result[$key] = if ($ovVal -is [System.Collections.IDictionary]) {
                    Merge-Settings -Base $baseVal -Override $ovVal
                } else { Merge-Settings -Base $baseVal }
            }
            else { $result[$key] = $ovVal }
        }
        elseif ($baseVal -is [System.Collections.IDictionary]) {
            $result[$key] = Merge-Settings -Base $baseVal
        }
        else { $result[$key] = $baseVal }
    }
    return $result
}

function ConvertTo-SafeInt {
    param($Value, [int]$Default, [int]$Min, [int]$Max)
    $n = 0
    if (-not [int]::TryParse("$Value", [ref]$n)) { return $Default }
    return [Math]::Min($Max, [Math]::Max($Min, $n))
}

function ConvertTo-SafeBool {
    param($Value, [bool]$Default)
    if ($Value -is [bool]) { return $Value }
    switch -Regex ("$Value") {
        '^(?i)(true|1|yes|oui)$'  { return $true }
        '^(?i)(false|0|no|non)$'  { return $false }
    }
    return $Default
}

function ConvertTo-RecentServerList {
    <#
    .SYNOPSIS
        Nettoie une liste de serveurs lue dans le JSON : textes non vides, sans doublon
        (casse ignoree), 10 au maximum. Accepte aussi un simple texte (fichier edite a la main).
    #>
    param($Servers)
    $out = [System.Collections.Generic.List[string]]::new()
    foreach ($item in @($Servers)) {
        $name = "$item".Trim()
        if ($name.Length -eq 0 -or $name.Length -gt 255) { continue }
        if ($out | Where-Object { $_ -ieq $name }) { continue }
        if ($out.Count -ge $script:MaxRecentServers) { break }
        $out.Add($name)
    }
    # Pas de virgule : l'appelant entoure l'appel de @() (sinon tableau imbrique)
    return $out.ToArray()
}

function Add-RecentServer {
    <#
    .SYNOPSIS
        Place $Server en tete de la liste des serveurs recents (sans doublon, casse ignoree,
        10 au maximum). Retourne la nouvelle liste ; l'originale n'est pas modifiee.
    #>
    param(
        $Recent,
        [string]$Server
    )
    $name = "$Server".Trim()
    if ($name.Length -eq 0) { return @(ConvertTo-RecentServerList -Servers $Recent) }
    $all = @($name) + @($Recent)
    return @(ConvertTo-RecentServerList -Servers $all)
}

function ConvertTo-ServerUri {
    <#
    .SYNOPSIS
        Normalise une adresse saisie par l'utilisateur : "srv01" devient "http://srv01".
        Retourne $null si l'adresse est vide ou invalide. Seuls http et https sont acceptes.
    #>
    param([string]$Address)
    $a = "$Address".Trim()
    if ($a.Length -eq 0 -or $a -match '\s') { return $null }
    if ($a -notmatch '^[A-Za-z][A-Za-z0-9+.-]*://') { $a = "http://$a" }
    $uri = $null
    if (-not [System.Uri]::TryCreate($a, [System.UriKind]::Absolute, [ref]$uri)) { return $null }
    if ($uri.Scheme -notin @('http', 'https') -or [string]::IsNullOrEmpty($uri.Host)) { return $null }
    return $a.TrimEnd('/')
}

# ------------------------------------------------------------
# Historique des serveurs partage entre installations
# ------------------------------------------------------------
# Les parametres (settings.json) sont dans le dossier de l'outil : une installation dans
# un nouveau dossier repartait avec une liste vide. Cet historique est range dans le profil
# Windows (%LOCALAPPDATA%\MilestoneXTool), comme le fait le dialogue Milestone : il survit
# aux mises a jour manuelles et aux reinstallations.
# Avant la 5.7.3 : %LOCALAPPDATA%\MilestoneToolkit. Tant que le nouveau fichier n'existe pas,
# l'ancien est lu ; le premier enregistrement cree le nouveau (l'ancien n'est pas supprime).
function Get-SharedServerHistoryPath {
    param([string]$BaseDirectory = $env:LOCALAPPDATA, [switch]$Legacy)
    if (-not $BaseDirectory) { return $null }
    $folder = if ($Legacy) { 'MilestoneToolkit' } else { 'MilestoneXTool' }
    return (Join-Path (Join-Path $BaseDirectory $folder) 'recent-servers.json')
}

function Read-SharedServerHistory {
    param([string]$Path)
    if (-not $Path) {
        $Path = Get-SharedServerHistoryPath
        if ($Path -and -not (Test-Path -LiteralPath $Path)) { $Path = Get-SharedServerHistoryPath -Legacy }
    }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    try {
        $data = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        return @(ConvertTo-RecentServerList -Servers $data.servers)
    }
    catch { return @() }   # fichier abime : on l'ignore, il sera reecrit
}

function Save-SharedServerHistory {
    param([string]$Server, [string]$Path = (Get-SharedServerHistoryPath))
    if (-not $Path -or -not "$Server".Trim()) { return }
    try {
        # Chemin par defaut : lecture avec repli sur l'ancien dossier (rien n'est perdu au passage)
        $current = if ($PSBoundParameters.ContainsKey('Path')) { Read-SharedServerHistory -Path $Path } else { Read-SharedServerHistory }
        $list = @(Add-RecentServer -Recent $current -Server $Server)
        $dir = Split-Path -Parent $Path
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [ordered]@{ servers = $list } | ConvertTo-Json | Set-Content -LiteralPath $Path -Encoding UTF8
    }
    catch { Write-Verbose "Historique partage des serveurs non enregistre : $_" }
}

function Get-LauncherServerChoice {
    <#
    .SYNOPSIS
        Liste proposee dans la case "Serveur" et texte pre-rempli : serveurs de l'outil,
        puis historique partage, et "localhost" a defaut (jamais de case vide).
    #>
    param([string]$LastServer, $Recent, $Shared)
    $items = @(ConvertTo-RecentServerList -Servers (@($Recent) + @($Shared)))
    if ($items.Count -eq 0) { $items = @('localhost') }
    $text = if ("$LastServer".Trim()) { "$LastServer".Trim() } else { $items[0] }
    return [pscustomobject]@{ Items = [string[]]$items; Text = $text }
}

function ConvertFrom-LoginUri {
    <#
    .SYNOPSIS
        Adresse a memoriser apres une connexion par le dialogue Milestone : "srv01" pour
        http sur le port 80, sinon l'adresse complete ("https://srv01", "http://srv01:8080").
    #>
    param($Uri)
    $u = $null
    if ($Uri -is [System.Uri]) { $u = $Uri }
    elseif (-not [System.Uri]::TryCreate("$Uri", [System.UriKind]::Absolute, [ref]$u)) { return '' }
    if ($u.Scheme -notin @('http', 'https') -or -not $u.Host) { return '' }
    if ($u.Scheme -eq 'http' -and $u.IsDefaultPort) { return $u.Host }
    return "$($u.Scheme)://$($u.Authority)"
}

function Resolve-DefaultLanguage {
    <#
    .SYNOPSIS
        Langue par defaut au premier lancement : fr si la langue de Windows est le francais,
        sinon en.
    #>
    param([string]$CultureName = [System.Globalization.CultureInfo]::CurrentUICulture.Name)
    if ("$CultureName" -match '^(?i)fr') { return 'fr' }
    return 'en'
}

function Test-ToolkitSettings {
    <#
    .SYNOPSIS
        Valide et corrige un objet de parametres. Retourne un objet propre ; ne leve
        jamais d'exception (un reglage invalide reprend sa valeur par defaut).
    #>
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Settings)

    $d = Get-DefaultSettings

    # Migration : l'ancien reglage 'autoLogin' devient 'autoConnect'
    if ($Settings.Contains('autoLogin') -and -not $Settings.Contains('autoConnect')) {
        $copy = [ordered]@{}
        foreach ($k in $Settings.Keys) { $copy[$k] = $Settings[$k] }
        $copy['autoConnect'] = $Settings['autoLogin']
        $Settings = $copy
    }
    $s = Merge-Settings -Base $d -Override $Settings

    $s.schemaVersion   = $script:SettingsSchemaVersion
    $s.language        = if ("$($s.language)" -in $script:AllowedLanguages) { "$($s.language)" } else { $null }
    $s.outputDirectory = if ([string]::IsNullOrWhiteSpace("$($s.outputDirectory)")) { $d.outputDirectory } else { "$($s.outputDirectory)".Trim() }
    $s.timestampFiles  = ConvertTo-SafeBool $s.timestampFiles  $d.timestampFiles
    $s.openOutputAfter = ConvertTo-SafeBool $s.openOutputAfter $d.openOutputAfter
    $s.snapshotQuality = ConvertTo-SafeInt  $s.snapshotQuality $d.snapshotQuality 1 100
    $s.csvDelimiter    = if ("$($s.csvDelimiter)" -cin $script:AllowedCsvDelimiters) { "$($s.csvDelimiter)" } else { $d.csvDelimiter }
    $s.csvEncoding     = if ("$($s.csvEncoding)" -in $script:AllowedCsvEncodings) { "$($s.csvEncoding)" } else { $d.csvEncoding }
    $s.autoConnect     = ConvertTo-SafeBool $s.autoConnect    $d.autoConnect
    $s.authMode        = if ("$($s.authMode)" -in $script:AllowedAuthModes) { "$($s.authMode)" } else { $d.authMode }
    $s.lastServer      = "$($s.lastServer)".Trim()
    $s.lastUser        = "$($s.lastUser)".Trim()
    $s.recentServers   = @(ConvertTo-RecentServerList -Servers $s.recentServers)
    $s.simulationMode  = ConvertTo-SafeBool $s.simulationMode $d.simulationMode
    $s.debugLogging    = ConvertTo-SafeBool $s.debugLogging   $d.debugLogging
    $s.backgroundTasks = ConvertTo-SafeBool $s.backgroundTasks $d.backgroundTasks
    $s.taskTimeoutMinutes = ConvertTo-SafeInt $s.taskTimeoutMinutes $d.taskTimeoutMinutes 0 1440
    $s.parallelism     = ConvertTo-SafeInt $s.parallelism $d.parallelism 1 16
    $s.retentionRequiredDays = ConvertTo-SafeInt $s.retentionRequiredDays $d.retentionRequiredDays 0 3650

    $s.autoUpdate.enabled = ConvertTo-SafeBool $s.autoUpdate.enabled $d.autoUpdate.enabled

    $s.dashboard.refreshOnStart       = ConvertTo-SafeBool $s.dashboard.refreshOnStart   $d.dashboard.refreshOnStart
    $s.dashboard.includeRetention     = ConvertTo-SafeBool $s.dashboard.includeRetention $d.dashboard.includeRetention
    $s.dashboard.includeMac           = ConvertTo-SafeBool $s.dashboard.includeMac $d.dashboard.includeMac
    $s.dashboard.licenseWarningDays   = ConvertTo-SafeInt $s.dashboard.licenseWarningDays   $d.dashboard.licenseWarningDays   1 365
    $s.dashboard.retentionWarningDays = ConvertTo-SafeInt $s.dashboard.retentionWarningDays $d.dashboard.retentionWarningDays 1 3650

    $s.reports.html = ConvertTo-SafeBool $s.reports.html $d.reports.html
    $s.reports.xlsx = ConvertTo-SafeBool $s.reports.xlsx $d.reports.xlsx
    $s.reports.csv  = ConvertTo-SafeBool $s.reports.csv  $d.reports.csv
    # Aucun format : un rapport doit toujours produire quelque chose => HTML
    if (-not ($s.reports.html -or $s.reports.xlsx -or $s.reports.csv)) { $s.reports.html = $true }

    $company = "$($s.branding.companyName)".Trim()
    $s.branding.companyName = if ($company.Length -gt 60) { $company.Substring(0, 60) } else { $company }

    $s.lastExportPreset = "$($s.lastExportPreset)"

    # Fenetre : valeurs absurdes (fichier edite a la main, ecran 8K...) => non memorisee.
    # La remise a l'ecran (second ecran debranche) se fait a l'ouverture (Get-SafeWindowPlacement).
    $s.window.left   = ConvertTo-SafeInt $s.window.left   0 -32000 32000
    $s.window.top    = ConvertTo-SafeInt $s.window.top    0 -32000 32000
    $s.window.width  = ConvertTo-SafeInt $s.window.width  0 0 20000
    $s.window.height = ConvertTo-SafeInt $s.window.height 0 0 20000
    if ($s.window.width -lt 400 -or $s.window.height -lt 300) {
        $s.window.width = 0; $s.window.height = 0
    }
    $s.window.maximized = ConvertTo-SafeBool $s.window.maximized $d.window.maximized
    $page = @($script:AllowedPages | Where-Object { $_ -eq "$($s.window.lastPage)" }) | Select-Object -First 1
    $s.window.lastPage  = if ($page) { $page } else { $d.window.lastPage }
    return $s
}

function Get-UserDataPath {
    param([Parameter(Mandatory)] [string]$AppRoot)
    Join-Path $AppRoot 'UserData'
}

function Get-SettingsPath {
    param([Parameter(Mandatory)] [string]$AppRoot)
    Join-Path (Get-UserDataPath -AppRoot $AppRoot) 'settings.json'
}

function Read-JsonFile {
    param([Parameter(Mandatory)] [string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return ConvertTo-Hashtable ($raw | ConvertFrom-Json -ErrorAction Stop)
    }
    catch { return $null }
}

function Write-JsonFile {
    <#
    .SYNOPSIS
        Ecrit un objet en JSON de maniere atomique (fichier temporaire puis
        remplacement) : une coupure en pleine ecriture ne laisse pas de fichier tronque.
    #>
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] $Data
    )
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
    $json = ConvertTo-Json -InputObject $Data -Depth 10
    $tmp  = "$Path.tmp"
    [System.IO.File]::WriteAllText($tmp, $json, [System.Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Read-ToolkitSettings {
    <#
    .SYNOPSIS
        Charge les parametres de l'utilisateur (avec migration de l'ancien config.json).
    #>
    param([Parameter(Mandatory)] [string]$AppRoot)

    $settingsPath = Get-SettingsPath -AppRoot $AppRoot
    $user = Read-JsonFile -Path $settingsPath

    if ($null -eq $user) {
        # Migration : ancien config.json (versions <= 4.x) situe a la racine
        $legacy = Read-JsonFile -Path (Join-Path $AppRoot 'config.json')
        if ($legacy) {
            $migrated = Test-ToolkitSettings -Settings $legacy
            # Out-Null : sans lui, l'objet retourne par Save-ToolkitSettings s'ajouterait
            # au resultat de cette fonction (piege classique de PowerShell).
            try { Save-ToolkitSettings -AppRoot $AppRoot -Settings $migrated | Out-Null } catch { Write-Verbose "Migration non sauvegardee : $_" }
            return $migrated
        }
        return Test-ToolkitSettings -Settings (Get-DefaultSettings)
    }

    return Test-ToolkitSettings -Settings $user
}

function Save-ToolkitSettings {
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [System.Collections.IDictionary]$Settings
    )
    $clean = Test-ToolkitSettings -Settings $Settings
    Write-JsonFile -Path (Get-SettingsPath -AppRoot $AppRoot) -Data $clean
    return $clean
}

function ConvertTo-ToolkitRelativePath {
    <#
    .SYNOPSIS
        Pure (5.7.1) : un dossier situe DANS le dossier de l'outil est enregistre en
        chemin relatif ("./Exports/Client") ; il suit ainsi le dossier quand celui-ci est
        renomme a la mise a jour (MilestoneXTool-5.7.1 -> MilestoneXTool-5.8.0).
        Un dossier ailleurs (D:\Audits) est garde tel quel.
    #>
    param([Parameter(Mandatory)] [string]$AppRoot, [AllowEmptyString()] [string]$Path)
    if (-not $Path -or -not [System.IO.Path]::IsPathRooted($Path)) { return $Path }
    $root = [System.IO.Path]::GetFullPath($AppRoot).TrimEnd('\', '/')
    $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    if ($full -ieq $root) { return '.' }
    foreach ($sep in '\', '/') {
        if ($full.StartsWith($root + $sep, [System.StringComparison]::OrdinalIgnoreCase)) {
            return './' + ($full.Substring($root.Length + 1) -replace '\\', '/')
        }
    }
    return $Path
}

function Resolve-OutputDirectory {
    <#
    .SYNOPSIS
        Transforme un chemin relatif (./Output) en chemin absolu par rapport a AppRoot.
    #>
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [string]$Path
    )
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return [System.IO.Path]::GetFullPath((Join-Path $AppRoot $Path))
}

function New-OutputFilePath {
    <#
    .SYNOPSIS
        Construit le chemin d'un fichier de sortie. Avec -Timestamp, insere la date
        et l'heure avant l'extension : Etat_Cameras.csv -> Etat_Cameras_2026-12-11_1430.csv.
        Ainsi un nouvel export n'ecrase plus le precedent (historique des audits).
        5.7.1 : la version de l'outil termine le nom (Inventaire_2026-12-16_1430_v5.7.1.xlsx) :
        on sait avec quelle version un rapport remis au client a ete produit.
    #>
    param(
        [Parameter(Mandatory)] [string]$Directory,
        [Parameter(Mandatory)] [string]$FileName,
        [switch]$Timestamp,
        [datetime]$Now = (Get-Date),
        # Version ajoutee au nom ('' : aucune)
        [AllowEmptyString()] [string]$Version = "$script:AppVersion"
    )
    if (-not (Test-Path -LiteralPath $Directory)) {
        New-Item -Path $Directory -ItemType Directory -Force | Out-Null
    }
    $base = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
    $ext  = [System.IO.Path]::GetExtension($FileName)
    if ($Timestamp) { $base = '{0}_{1}' -f $base, $Now.ToString('yyyy-MM-dd_HHmm') }
    if ($Version) { $base = '{0}_v{1}' -f $base, $Version }
    $name = $base + $ext
    return [System.IO.Path]::GetFullPath((Join-Path $Directory $name))
}

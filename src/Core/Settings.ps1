<#
.SYNOPSIS
    Service de parametres de Milestone Toolkit — SOURCE UNIQUE DE VERITE.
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
        autoLogin       = $false
        simulationMode  = $false          # Actions qui modifient le serveur : simulees seulement
        debugLogging    = $false          # Journal detaille (diagnostic) : plus verbeux, a activer sur demande
        backgroundTasks = $true           # Actions en arriere-plan (fenetre jamais figee) ; $false = mode classique
        autoUpdate      = [ordered]@{ enabled = $true }
        dashboard       = [ordered]@{
            refreshOnStart       = $false  # L'analyse de sante se lance a la demande (bouton Actualiser)
            includeRetention     = $false  # Analyse de retention (plus lente sur gros parcs)
            licenseWarningDays   = 30
            retentionWarningDays = 7
        }
        branding        = [ordered]@{
            companyName = ''              # Affiche dans le titre et les rapports
        }
        lastExportPreset = ''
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

function Test-ToolkitSettings {
    <#
    .SYNOPSIS
        Valide et corrige un objet de parametres. Retourne un objet propre ; ne leve
        jamais d'exception (un reglage invalide reprend sa valeur par defaut).
    #>
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Settings)

    $d = Get-DefaultSettings
    $s = Merge-Settings -Base $d -Override $Settings

    $s.schemaVersion   = $script:SettingsSchemaVersion
    $s.language        = if ("$($s.language)" -in $script:AllowedLanguages) { "$($s.language)" } else { $null }
    $s.outputDirectory = if ([string]::IsNullOrWhiteSpace("$($s.outputDirectory)")) { $d.outputDirectory } else { "$($s.outputDirectory)".Trim() }
    $s.timestampFiles  = ConvertTo-SafeBool $s.timestampFiles  $d.timestampFiles
    $s.openOutputAfter = ConvertTo-SafeBool $s.openOutputAfter $d.openOutputAfter
    $s.snapshotQuality = ConvertTo-SafeInt  $s.snapshotQuality $d.snapshotQuality 1 100
    $s.csvDelimiter    = if ("$($s.csvDelimiter)" -cin $script:AllowedCsvDelimiters) { "$($s.csvDelimiter)" } else { $d.csvDelimiter }
    $s.csvEncoding     = if ("$($s.csvEncoding)" -in $script:AllowedCsvEncodings) { "$($s.csvEncoding)" } else { $d.csvEncoding }
    $s.autoLogin       = ConvertTo-SafeBool $s.autoLogin      $d.autoLogin
    $s.simulationMode  = ConvertTo-SafeBool $s.simulationMode $d.simulationMode
    $s.debugLogging    = ConvertTo-SafeBool $s.debugLogging   $d.debugLogging
    $s.backgroundTasks = ConvertTo-SafeBool $s.backgroundTasks $d.backgroundTasks

    $s.autoUpdate.enabled = ConvertTo-SafeBool $s.autoUpdate.enabled $d.autoUpdate.enabled

    $s.dashboard.refreshOnStart       = ConvertTo-SafeBool $s.dashboard.refreshOnStart   $d.dashboard.refreshOnStart
    $s.dashboard.includeRetention     = ConvertTo-SafeBool $s.dashboard.includeRetention $d.dashboard.includeRetention
    $s.dashboard.licenseWarningDays   = ConvertTo-SafeInt $s.dashboard.licenseWarningDays   $d.dashboard.licenseWarningDays   1 365
    $s.dashboard.retentionWarningDays = ConvertTo-SafeInt $s.dashboard.retentionWarningDays $d.dashboard.retentionWarningDays 1 3650

    $company = "$($s.branding.companyName)".Trim()
    $s.branding.companyName = if ($company.Length -gt 60) { $company.Substring(0, 60) } else { $company }

    $s.lastExportPreset = "$($s.lastExportPreset)"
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
    #>
    param(
        [Parameter(Mandatory)] [string]$Directory,
        [Parameter(Mandatory)] [string]$FileName,
        [switch]$Timestamp,
        [datetime]$Now = (Get-Date)
    )
    if (-not (Test-Path -LiteralPath $Directory)) {
        New-Item -Path $Directory -ItemType Directory -Force | Out-Null
    }
    $name = $FileName
    if ($Timestamp) {
        $base = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
        $ext  = [System.IO.Path]::GetExtension($FileName)
        $name = '{0}_{1}{2}' -f $base, $Now.ToString('yyyy-MM-dd_HHmm'), $ext
    }
    return [System.IO.Path]::GetFullPath((Join-Path $Directory $name))
}

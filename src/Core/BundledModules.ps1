<#
.SYNOPSIS
    Modules livres AVEC l'outil (Dependencies/packages) : lecture du manifeste,
    reassemblage des morceaux, verification SHA512 et extraction.
.DESCRIPTION
    Pourquoi : chez un client, la machine n'a souvent pas Internet, et une autre version
    du module peut y etre installee. Les paquets officiels (.nupkg de PowerShell Gallery)
    sont donc dans le depot git. GitHub refuse les fichiers
    de plus de 100 Mo : MilestonePSTools (116 Mo) est coupe en morceaux de 45 Mo maximum
    (".nupkg.part01", ".part02"...). Les petits paquets restent en un seul fichier.

    Dependencies/packages/manifest.json decrit chaque paquet :
      name, version, sha512 (base64, comme le "PackageHash" de la Gallery), size, parts.

    L'outil charge TOUJOURS cette version (une seule combinaison testee), jamais celle
    installee sur le PC du client (sauf secours si le paquet est abime, voir
    Initialize-Modules.ps1).

    Au demarrage, si Dependencies/<Nom>/<Version>/ n'existe pas (premier lancement, ou
    nouvelle version livree par une mise a jour de l'outil) :
      1. les morceaux sont recolles dans un fichier temporaire (empreinte calculee en meme temps) ;
      2. empreinte differente => REFUS (fichier abime ou modifie), rien n'est extrait ;
      3. extraction dans Dependencies/<Nom>/<Version>/ sans les metadonnees NuGet ;
      4. les demarrages suivants reutilisent ce dossier (extraction faite une seule fois).

    Aucune dependance a WPF ni au journal de l'application : ce fichier est aussi charge
    dans un runspace (extraction en arriere-plan, Show-Launcher) et par
    tools/Update-BundledModules.ps1. Les messages passent par les parametres -Log / -Progress.
#>

# Taille maximale d'un morceau : sous la limite d'avertissement de GitHub (50 Mo)
$script:BundledPartSize = 45MB

function Get-BundledPackagesPath {
    # Dossier des paquets livres, a l'interieur de Dependencies/
    param([Parameter(Mandatory)] [string]$DependenciesPath)
    return (Join-Path $DependenciesPath 'packages')
}

function Test-BundledPartName {
    # Pure : un nom de morceau est un simple nom de fichier (jamais de dossier ni de "..")
    param([string]$Name)
    if (-not $Name -or $Name.Trim() -ne $Name) { return $false }
    if ($Name -match '[\\/:*?"<>|]' -or $Name -match '^\.+$' -or $Name.Contains('..')) { return $false }
    return $true
}

function ConvertFrom-BundledPackageManifest {
    <#
    .SYNOPSIS
        Pure : lit le texte JSON du manifeste et retourne la liste des paquets valides.
        Leve une exception claire si le manifeste est illisible ou incoherent.
    #>
    param([Parameter(Mandatory)] [AllowEmptyString()] [string]$Json)
    if (-not "$Json".Trim()) { throw 'Manifeste des paquets vide.' }
    try { $data = $Json | ConvertFrom-Json -ErrorAction Stop }
    catch { throw "Manifeste des paquets illisible (JSON invalide) : $($_.Exception.Message)" }
    if (-not $data.PSObject.Properties['packages']) { throw "Manifeste des paquets sans liste 'packages'." }

    $result = [System.Collections.Generic.List[object]]::new()
    foreach ($p in @($data.packages)) {
        if ($null -eq $p) { continue }
        $name = "$($p.name)".Trim()
        if (-not $name -or $name -notmatch '^[A-Za-z0-9._-]+$') { throw "Manifeste : nom de paquet invalide ('$name')." }
        $ver = $null
        if (-not [version]::TryParse("$($p.version)".Trim(), [ref]$ver)) { throw "Manifeste : version invalide pour $name ('$($p.version)')." }
        # SHA512 = 64 octets, soit 88 caracteres en base64
        $hashOk = $false
        try { $hashOk = ([Convert]::FromBase64String("$($p.sha512)")).Length -eq 64 } catch { $hashOk = $false }
        if (-not $hashOk) { throw "Manifeste : empreinte SHA512 invalide pour $name." }
        $size = [long]0
        if (-not [long]::TryParse("$($p.size)", [ref]$size) -or $size -le 0) { throw "Manifeste : taille invalide pour $name." }
        $parts = @(@($p.parts) | Where-Object { $null -ne $_ } | ForEach-Object { "$_" })
        if ($parts.Count -eq 0) { throw "Manifeste : aucun fichier pour $name." }
        foreach ($part in $parts) {
            if (-not (Test-BundledPartName $part)) { throw "Manifeste : nom de fichier refuse pour $name ('$part')." }
        }
        $result.Add([pscustomobject]@{
            Name    = $name
            Version = "$ver"
            Sha512  = "$($p.sha512)"
            Size    = $size
            Parts   = [string[]](Get-BundledPartOrder -Parts $parts)
        })
    }
    return $result.ToArray()
}

function Read-BundledPackageManifest {
    <#
    .SYNOPSIS
        Lit Dependencies/packages/manifest.json. Retourne @() si le fichier n'existe pas.
    #>
    param([Parameter(Mandatory)] [string]$PackagesPath)
    $file = Join-Path $PackagesPath 'manifest.json'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return @() }
    $json = [System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8)
    return @(ConvertFrom-BundledPackageManifest -Json $json)
}

function Get-BundledPackageEntry {
    # Entree du manifeste pour un module ($null si le module n'est pas livre)
    param([Parameter(Mandatory)] [string]$PackagesPath, [Parameter(Mandatory)] [string]$Name)
    try { $all = Read-BundledPackageManifest -PackagesPath $PackagesPath }
    catch { return $null }
    return ($all | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)
}

function Get-BundledPartOrder {
    <#
    .SYNOPSIS
        Pure : ordre de recollage des morceaux. Les noms ".partNN" sont tries par NUMERO
        (part10 apres part09, meme si le manifeste a ete edite a la main) et doivent se
        suivre sans trou depuis 1. Un fichier unique (sans ".partNN") est retourne tel quel.
    #>
    param([Parameter(Mandatory)] [string[]]$Parts)
    if ($Parts.Count -eq 1 -and $Parts[0] -notmatch '\.part\d+$') { return $Parts }
    $numbered = foreach ($p in $Parts) {
        if ($p -notmatch '\.part(\d+)$') { throw "Morceau sans numero '.partNN' : $p" }
        [pscustomobject]@{ Name = $p; Number = [int]$Matches[1] }
    }
    $sorted = @($numbered | Sort-Object Number)
    for ($i = 0; $i -lt $sorted.Count; $i++) {
        if ($sorted[$i].Number -ne $i + 1) { throw "Morceaux incomplets ou en double : part$('{0:D2}' -f ($i + 1)) attendu, trouve $($sorted[$i].Name)." }
    }
    return [string[]]@($sorted.Name)
}

function Test-BundledPackageAvailable {
    # $true si le manifeste decrit ce module ET que tous ses fichiers sont presents
    # (l'empreinte n'est verifiee qu'a l'extraction : trop long pour un simple etat)
    param([Parameter(Mandatory)] [string]$PackagesPath, [Parameter(Mandatory)] [string]$Name)
    $entry = Get-BundledPackageEntry -PackagesPath $PackagesPath -Name $Name
    if (-not $entry) { return $false }
    foreach ($p in $entry.Parts) {
        if (-not (Test-Path -LiteralPath (Join-Path $PackagesPath $p) -PathType Leaf)) { return $false }
    }
    return $true
}

function Join-BundledPackageParts {
    <#
    .SYNOPSIS
        Recolle les morceaux dans $Destination et retourne le SHA512 (base64) du resultat,
        calcule pendant la copie (le fichier de 116 Mo n'est lu qu'une fois).
    #>
    param(
        [Parameter(Mandatory)] [string[]]$Paths,
        [Parameter(Mandatory)] [string]$Destination,
        [scriptblock]$Progress,
        [scriptblock]$CancelRequested
    )
    $total = [long]0
    foreach ($p in $Paths) { $total += (Get-Item -LiteralPath $p).Length }
    $sha = [System.Security.Cryptography.SHA512]::Create()
    $out = [System.IO.File]::Create($Destination)
    $buffer = New-Object byte[] (1MB)
    $done = [long]0; $lastPct = -1
    try {
        foreach ($p in $Paths) {
            $in = [System.IO.File]::OpenRead($p)
            try {
                while (($n = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    [void]$sha.TransformBlock($buffer, 0, $n, $null, 0)
                    $out.Write($buffer, 0, $n)
                    $done += $n
                    $pct = if ($total -gt 0) { [int][math]::Floor($done * 100 / $total) } else { 100 }
                    if ($pct -ne $lastPct) {
                        $lastPct = $pct
                        if ($Progress) { & $Progress 'Join' $pct }
                        if ($CancelRequested -and (& $CancelRequested)) { throw [System.OperationCanceledException]::new('Extraction annulee.') }
                    }
                }
            }
            finally { $in.Dispose() }
        }
        [void]$sha.TransformFinalBlock($buffer, 0, 0)
        return [Convert]::ToBase64String($sha.Hash)
    }
    finally { $out.Dispose(); $sha.Dispose() }
}

function Get-FileSha512Base64 {
    # SHA512 d'un fichier, en base64 (format du "PackageHash" de PowerShell Gallery)
    param([Parameter(Mandatory)] [string]$Path)
    $sha = [System.Security.Cryptography.SHA512]::Create()
    $in = [System.IO.File]::OpenRead($Path)
    try { return [Convert]::ToBase64String($sha.ComputeHash($in)) }
    finally { $in.Dispose(); $sha.Dispose() }
}

function Test-NupkgMetadataEntry {
    <#
    .SYNOPSIS
        Pure : $true pour les fichiers propres au format NuGet, inutiles au module
        (_rels/, [Content_Types].xml, package/, *.nuspec a la racine).
    #>
    param([Parameter(Mandatory)] [string]$EntryName)
    $n = $EntryName.Replace('\', '/').TrimStart('/')
    if ($n -like '_rels/*' -or $n -like 'package/*') { return $true }
    if ($n -eq '[Content_Types].xml' -or $n -eq '%5BContent_Types%5D.xml') { return $true }
    if ($n -notmatch '/' -and $n -like '*.nuspec') { return $true }
    return $false
}

function ConvertFrom-NupkgEntryName {
    <#
    .SYNOPSIS
        Pure : nom d'entree du zip -> chemin relatif. NuGet encode certains caracteres
        (%20 pour un espace...). UnescapeDataString ne transforme pas "+" en espace.
    #>
    param([Parameter(Mandatory)] [string]$EntryName)
    return [System.Uri]::UnescapeDataString($EntryName.Replace('\', '/'))
}

function Expand-NupkgModule {
    <#
    .SYNOPSIS
        Extrait les fichiers du module contenus dans un .nupkg vers $Destination,
        sans les metadonnees NuGet. Refuse toute entree qui sortirait du dossier.
    #>
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [string]$Destination,
        [scriptblock]$Progress,
        [scriptblock]$CancelRequested
    )
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem -ErrorAction Stop
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $root = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entries = @($zip.Entries)
        $i = 0; $lastPct = -1; $count = 0
        foreach ($e in $entries) {
            $i++
            $name = $e.FullName
            if ($name.EndsWith('/') -or $name.EndsWith('\')) { continue }   # dossier
            if (Test-NupkgMetadataEntry -EntryName $name) { continue }
            $rel = ConvertFrom-NupkgEntryName -EntryName $name
            $target = [System.IO.Path]::GetFullPath((Join-Path $Destination $rel))
            # Protection "zip slip" : un nom comme ../../x ecrirait hors du dossier
            if (-not $target.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "Entree refusee dans le paquet (chemin hors du dossier) : $name"
            }
            $dir = [System.IO.Path]::GetDirectoryName($target)
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $in = $e.Open()
            try {
                $out = [System.IO.File]::Create($target)
                try { $in.CopyTo($out) } finally { $out.Dispose() }
            }
            finally { $in.Dispose() }
            $count++
            $pct = [int][math]::Floor($i * 100 / [math]::Max(1, $entries.Count))
            if ($pct -ne $lastPct) {
                $lastPct = $pct
                if ($Progress) { & $Progress 'Extract' $pct }
                if ($CancelRequested -and (& $CancelRequested)) { throw [System.OperationCanceledException]::new('Extraction annulee.') }
            }
        }
        return $count
    }
    finally { $zip.Dispose() }
}

function Get-NupkgIdentity {
    <#
    .SYNOPSIS
        Lit l'identifiant et la version dans le .nuspec d'un .nupkg : @{ Name; Version }.
    #>
    param([Parameter(Mandatory)] [string]$Path)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem -ErrorAction Stop
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $spec = $zip.Entries | Where-Object { $_.FullName -notmatch '/' -and $_.FullName -like '*.nuspec' } | Select-Object -First 1
        if (-not $spec) { throw "Aucun fichier .nuspec dans $Path : ce n'est pas un paquet NuGet." }
        $reader = [System.IO.StreamReader]::new($spec.Open())
        try { [xml]$xml = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $meta = $xml.package.metadata
        return [pscustomobject]@{ Name = "$($meta.id)"; Version = "$($meta.version)" }
    }
    finally { $zip.Dispose() }
}

function Get-BundledModuleManifestPath {
    # Chemin du .psd1 de la version EMBARQUEE : Dependencies/<Nom>/<Version>/<Nom>.psd1
    param([Parameter(Mandatory)] [string]$DependenciesPath, [Parameter(Mandatory)] [string]$Name,
          [Parameter(Mandatory)] [string]$Version)
    return (Join-Path (Join-Path (Join-Path $DependenciesPath $Name) $Version) "$Name.psd1")
}

function Get-ModuleManifestVersion {
    # Version lue dans un .psd1 ('' si absent ou illisible)
    param([Parameter(Mandatory)] [string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    try { return "$((Import-PowerShellDataFile -LiteralPath $Path -ErrorAction Stop).ModuleVersion)" }
    catch { return '' }
}

function Test-BundledExtractionNeeded {
    <#
    .SYNOPSIS
        Pure : $true s'il faut (re)decompresser le paquet embarque, c.-a-d. si la version
        deja decompressee est absente, illisible ou DIFFERENTE de celle du manifeste
        (nouvelle version livree par une mise a jour de l'outil).
    #>
    param([string]$ExtractedVersion, [Parameter(Mandatory)] [string]$PackageVersion)
    $pkg = $null; $ext = $null
    if (-not [version]::TryParse("$PackageVersion".Trim(), [ref]$pkg)) { return $false }
    if (-not [version]::TryParse("$ExtractedVersion".Trim(), [ref]$ext)) { return $true }
    return ($ext -ne $pkg)
}

function Get-BundledPackagesToExtract {
    <#
    .SYNOPSIS
        Paquets embarques (complets) a decompresser avant de pouvoir les charger.
    #>
    param([Parameter(Mandatory)] [string]$DependenciesPath, [Parameter(Mandatory)] [string[]]$Names)
    $pkgPath = Get-BundledPackagesPath -DependenciesPath $DependenciesPath
    $list = foreach ($n in $Names) {
        if (-not (Test-BundledPackageAvailable -PackagesPath $pkgPath -Name $n)) { continue }
        $entry = Get-BundledPackageEntry -PackagesPath $pkgPath -Name $n
        $psd1 = Get-BundledModuleManifestPath -DependenciesPath $DependenciesPath -Name $n -Version $entry.Version
        if (Test-BundledExtractionNeeded -ExtractedVersion (Get-ModuleManifestVersion -Path $psd1) -PackageVersion $entry.Version) { $entry }
    }
    return @($list)
}

function Install-BundledPackage {
    <#
    .SYNOPSIS
        Recolle, verifie (SHA512) et extrait le paquet livre d'un module dans
        Dependencies/<Nom>/<Version>/. Retourne le chemin du .psd1 extrait.
        Leve une exception si l'empreinte ne correspond pas : rien n'est extrait.
    #>
    param(
        [Parameter(Mandatory)] [string]$DependenciesPath,
        [Parameter(Mandatory)] [string]$Name,
        [scriptblock]$Log = { param($Message) Write-Verbose $Message },
        [scriptblock]$Progress,
        [scriptblock]$CancelRequested
    )
    $pkgPath = Get-BundledPackagesPath -DependenciesPath $DependenciesPath
    $entry = Get-BundledPackageEntry -PackagesPath $pkgPath -Name $Name
    if (-not $entry) { throw "Aucun paquet livre pour $Name dans $pkgPath." }
    $parts = foreach ($p in $entry.Parts) {
        $full = Join-Path $pkgPath $p
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Paquet $Name $($entry.Version) incomplet : fichier manquant $p." }
        $full
    }

    $moduleRoot = Join-Path $DependenciesPath $Name
    $staging    = Join-Path $moduleRoot ".$($entry.Version).partial"
    $final      = Join-Path $moduleRoot $entry.Version
    $tempPkg    = Join-Path ([System.IO.Path]::GetTempPath()) ("{0}.{1}.{2}.nupkg" -f $Name, $entry.Version, [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        & $Log "Paquet $Name $($entry.Version) : assemblage de $(@($parts).Count) fichier(s)..."
        $hash = Join-BundledPackageParts -Paths @($parts) -Destination $tempPkg -Progress $Progress -CancelRequested $CancelRequested
        if ($Progress) { & $Progress 'Verify' 100 }
        $size = (Get-Item -LiteralPath $tempPkg).Length
        if ($hash -ne $entry.Sha512 -or $size -ne $entry.Size) {
            # Refus : un paquet abime (telechargement tronque) ou modifie ne doit jamais etre charge
            throw ("Paquet $Name $($entry.Version) REFUSE : empreinte SHA512 differente du manifeste " +
                   "(attendu $($entry.Sha512), obtenu $hash ; taille attendue $($entry.Size), obtenue $size). " +
                   "Les fichiers de Dependencies/packages sont abimes ou incomplets : retelechargez l'outil.")
        }
        & $Log "Paquet $Name $($entry.Version) : empreinte SHA512 verifiee, extraction..."

        # Extraction dans un dossier temporaire puis renommage : une extraction interrompue
        # (fenetre fermee, disque plein) ne laisse jamais un dossier qui semble complet.
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction Stop }
        $count = Expand-NupkgModule -Path $tempPkg -Destination $staging -Progress $Progress -CancelRequested $CancelRequested
        $psd1 = Join-Path $staging "$Name.psd1"
        if (-not (Test-Path -LiteralPath $psd1 -PathType Leaf)) { throw "Paquet $Name : manifeste $Name.psd1 absent apres extraction." }
        if (Test-Path -LiteralPath $final) { Remove-Item -LiteralPath $final -Recurse -Force -ErrorAction Stop }
        Move-Item -LiteralPath $staging -Destination $final -ErrorAction Stop
        & $Log "Paquet $Name $($entry.Version) : $count fichier(s) extrait(s) dans $final."

        Remove-OldLocalModuleVersions -ModuleRoot $moduleRoot -Name $Name -KeepVersion $entry.Version -Log $Log
        return (Join-Path $final "$Name.psd1")
    }
    catch {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
    finally { Remove-Item -LiteralPath $tempPkg -Force -ErrorAction SilentlyContinue }
}

function Invoke-BundledModuleWarmup {
    <#
    .SYNOPSIS
        Lit une fois toutes les DLL d'un module tout juste decompresse.
    .DESCRIPTION
        Pourquoi : au premier lancement, les ~260 Mo de DLL de MilestonePSTools sont
        neuves. L'antivirus les analyse a leur premiere ouverture, et le module en charge
        beaucoup seulement au premier appel serveur : la premiere analyse etait donc tres
        lente, la deuxieme rapide. Les lire ici (pendant que la fenetre de demarrage affiche
        la progression) declenche cette analyse et met les fichiers en cache disque.
        Au mieux : un fichier illisible est ignore. Retourne le nombre de fichiers lus.
    #>
    param([Parameter(Mandatory)] [string]$Path, [scriptblock]$Progress, [scriptblock]$CancelRequested)
    # Filtre fait ici : -Include ne s'applique pas correctement avec -LiteralPath en PowerShell 5.1
    $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.dll', '.exe' })
    $total = [Math]::Max(1, ($files | Measure-Object -Property Length -Sum).Sum)
    $buffer = New-Object byte[] (1MB)
    $done = 0L; $count = 0; $lastPct = -1
    foreach ($f in $files) {
        if ($CancelRequested -and (& $CancelRequested)) { break }
        try {
            $stream = [System.IO.File]::OpenRead($f.FullName)
            try { while ($stream.Read($buffer, 0, $buffer.Length) -gt 0) { } } finally { $stream.Dispose() }
            $count++
        }
        catch { Write-Verbose "Prechauffage : $($f.Name) ignore ($($_.Exception.Message))" }
        $done += $f.Length
        $pct = [int](100 * $done / $total)
        if ($Progress -and $pct -ne $lastPct) { $lastPct = $pct; & $Progress 'Warm' $pct }
    }
    return $count
}

function Remove-OldLocalModuleVersions {
    <#
    .SYNOPSIS
        Supprime de Dependencies/<Nom> tout ce qui n'est pas la version embarquee
        (environ 260 Mo par version de MilestonePSTools) : autres versions, ancienne
        disposition sans dossier de version, restes d'extraction interrompue.
        Au mieux : un fichier verrouille (module charge ailleurs) est laisse en place.
    #>
    param([Parameter(Mandatory)] [string]$ModuleRoot, [Parameter(Mandatory)] [string]$Name,
          [Parameter(Mandatory)] [string]$KeepVersion, [scriptblock]$Log = { param($Message) Write-Verbose $Message })
    foreach ($item in @(Get-ChildItem -LiteralPath $ModuleRoot -Force -ErrorAction SilentlyContinue)) {
        if ($item.PSIsContainer -and $item.Name -eq $KeepVersion) { continue }
        try { Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop }
        catch { & $Log "AVERTISSEMENT: ancienne version de $Name non supprimee ($($item.Name)) : $($_.Exception.Message)" }
    }
}

function Start-BundledPackageInstallAsync {
    <#
    .SYNOPSIS
        Lance Install-BundledPackage dans un runspace (la fenetre reste reactive pendant
        l'extraction de ~260 Mo). Retourne @{ Ps; Handle; Sync } ; Sync contient
        Step, Percent, Messages (liste), Cancel (a mettre a $true pour arreter).
    #>
    param([Parameter(Mandatory)] [string]$DependenciesPath, [Parameter(Mandatory)] [string]$Name)
    $sync = [hashtable]::Synchronized(@{
        Step = 'Join'; Percent = 0; Cancel = $false
        Messages = [System.Collections.ArrayList]::Synchronized([System.Collections.ArrayList]::new())
    })
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($CoreFile, $DependenciesPath, $Name, $Sync)
        . $CoreFile
        $psd1 = Install-BundledPackage -DependenciesPath $DependenciesPath -Name $Name `
            -Log { param($Message) [void]$Sync.Messages.Add("$Message") } `
            -Progress { param($Step, $Percent) $Sync.Step = $Step; $Sync.Percent = $Percent } `
            -CancelRequested { [bool]$Sync.Cancel }
        # Premier lancement : lecture des DLL neuves (analyse antivirus + cache disque)
        $warmClock = [System.Diagnostics.Stopwatch]::StartNew()
        $n = Invoke-BundledModuleWarmup -Path (Split-Path -Parent $psd1) `
            -Progress { param($Step, $Percent) $Sync.Step = $Step; $Sync.Percent = $Percent } `
            -CancelRequested { [bool]$Sync.Cancel }
        [void]$Sync.Messages.Add(("Paquet {0} : prechauffage de {1} fichier(s) en {2:N1} s" -f $Name, $n, $warmClock.Elapsed.TotalSeconds))
        $psd1
    }).AddArgument($PSCommandPath).AddArgument($DependenciesPath).AddArgument($Name).AddArgument($sync)
    return [pscustomobject]@{ Ps = $ps; Handle = $ps.BeginInvoke(); Sync = $sync }
}

function Split-BundledPackage {
    <#
    .SYNOPSIS
        Copie un .nupkg dans $Destination, en morceaux de $PartSize octets s'il est plus
        gros. Retourne les noms des fichiers crees, dans l'ordre.
        Nommage : <base>.nupkg (un seul fichier) ou <base>.nupkg.part01, .part02...
    #>
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [string]$Destination,
        [Parameter(Mandatory)] [string]$BaseName,
        [long]$PartSize = $script:BundledPartSize
    )
    if ($PartSize -le 0) { throw 'Taille de morceau invalide.' }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    $length = (Get-Item -LiteralPath $Path).Length
    if ($length -le $PartSize) {
        $name = "$BaseName.nupkg"
        Copy-Item -LiteralPath $Path -Destination (Join-Path $Destination $name) -Force
        return , [string[]]@($name)
    }
    $names = [System.Collections.Generic.List[string]]::new()
    $in = [System.IO.File]::OpenRead($Path)
    $buffer = New-Object byte[] (1MB)
    try {
        $index = 0
        while ($in.Position -lt $length) {
            $index++
            $name = '{0}.nupkg.part{1:D2}' -f $BaseName, $index
            $out = [System.IO.File]::Create((Join-Path $Destination $name))
            try {
                $left = [math]::Min($PartSize, $length - $in.Position)
                while ($left -gt 0) {
                    $n = $in.Read($buffer, 0, [int][math]::Min($buffer.Length, $left))
                    if ($n -le 0) { break }
                    $out.Write($buffer, 0, $n)
                    $left -= $n
                }
            }
            finally { $out.Dispose() }
            $names.Add($name)
        }
    }
    finally { $in.Dispose() }
    return , [string[]]$names.ToArray()
}

function ConvertTo-BundledPackageManifestJson {
    <#
    .SYNOPSIS
        Pure : texte JSON du manifeste (paquets tries par nom, pour des differences git lisibles).
    #>
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Packages)
    $items = @($Packages | Sort-Object Name | ForEach-Object {
        [ordered]@{ name = "$($_.Name)"; version = "$($_.Version)"; sha512 = "$($_.Sha512)"
                    size = [long]$_.Size; parts = [string[]]@($_.Parts) }
    })
    $doc = [ordered]@{
        schemaVersion = 1
        comment       = 'Genere par tools/Update-BundledModules.ps1. sha512 = PackageHash de PowerShell Gallery (base64).'
        packages      = $items
    }
    return ($doc | ConvertTo-Json -Depth 5)
}

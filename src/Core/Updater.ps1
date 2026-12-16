<#
.SYNOPSIS
    Applique une mise a jour de Milestone XTool apres que le processus principal a quitte.
    Lance par Start-ToolkitUpdater (UpdateCheck.ps1), depuis une COPIE placee dans le
    dossier temporaire : ne pas executer directement.
.PARAMETER Target
    Dossier racine de l'installation a mettre a jour.
.PARAMETER Source
    Dossier contenant les nouveaux fichiers extraits depuis l'archive GitHub (deja verifiee).
.PARAMETER Launcher
    Chemin du fichier .bat a relancer apres la mise a jour.
.PARAMETER ParentPid
    Processus de l'application : on attend qu'il soit VRAIMENT termine avant de copier
    (sinon des fichiers encore ouverts feraient echouer la copie a moitie).
.PARAMETER WorkDir
    Dossier temporaire de la mise a jour (archive extraite) : toujours supprime a la fin.
.NOTES
    Charge en dot-source (". Updater.ps1"), le script ne fait que definir ses fonctions
    (utilise par les tests).
#>
param(
    [string]$Target,
    [string]$Source,
    [string]$Launcher,
    [int]$ParentPid = 0,
    [string]$WorkDir,
    [int]$TimeoutSec = 60
)

# Dossiers jamais sauvegardes, jamais ecrases, jamais supprimes (donnees utilisateur /
# volumineux). UserData/ (parametres, prereglages) n'est jamais livre dans une archive.
$script:UpdaterExcludeDirs = @('Dependencies', 'Output', 'Logs', 'UserData', '.git')
# Exception : Dependencies/packages (paquets des modules embarques, livres avec l'outil)
# est remplace EN MIROIR (anciens morceaux supprimes). Les modules deja decompresses
# (Dependencies/<Nom>/<Version>/) ne sont jamais touches : le chargeur redecompresse
# seulement si la version du manifeste a change.
$script:UpdaterMirrorDirs = @('Dependencies/packages')
$script:UpdaterLog = Join-Path ([System.IO.Path]::GetTempPath()) 'MilestoneXToolUpdate_error.txt'

function Write-UpdErr([string]$m) {
    try { "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $m" | Out-File -FilePath $script:UpdaterLog -Encoding UTF8 -Append }
    catch { Write-Verbose "Journal de mise a jour indisponible : $_" }
}

function Wait-ToolkitExit {
    <#
    .SYNOPSIS
        Attend la fin du processus $ProcessId (max $TimeoutSec). $true s'il est termine.
    #>
    param([int]$ProcessId, [int]$TimeoutSec = 60)
    if ($ProcessId -le 0) { return $true }
    try { Wait-Process -Id $ProcessId -Timeout $TimeoutSec -ErrorAction Stop }
    catch { Write-Verbose "Wait-Process : $_" }   # deja termine, ou delai depasse (verifie ci-dessous)
    return (-not (Get-Process -Id $ProcessId -ErrorAction SilentlyContinue))
}

function Get-UpdaterItems {
    # Elements de premier niveau concernes par la mise a jour (hors dossiers exclus)
    param([Parameter(Mandatory)] [string]$Path)
    return @(Get-ChildItem -LiteralPath $Path -Force | Where-Object { $_.Name -notin $script:UpdaterExcludeDirs })
}

function Get-RelativeFileList {
    # Liste des fichiers (chemins relatifs) sous les elements concernes
    param([Parameter(Mandatory)] [string]$Path)
    $root = (Resolve-Path -LiteralPath $Path).ProviderPath.TrimEnd('\', '/')
    $list = foreach ($item in (Get-UpdaterItems -Path $Path)) {
        if ($item.PSIsContainer) { Get-ChildItem -LiteralPath $item.FullName -Recurse -Force -File }
        else { $item }
    }
    return @($list | ForEach-Object { $_.FullName.Substring($root.Length + 1) })
}

function Copy-MirrorDir {
    # Remplace $To/<rel> par $From/<rel> (copie exacte). Rien a copier : $To/<rel> est laisse tel quel.
    param([Parameter(Mandatory)] [string]$From, [Parameter(Mandatory)] [string]$To, [Parameter(Mandatory)] [string]$Relative)
    $src = Join-Path $From $Relative
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { return }
    $dst = Join-Path $To $Relative
    if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction Stop }
    $parent = Split-Path -Parent $dst
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -Path $parent -ItemType Directory -Force -ErrorAction Stop | Out-Null }
    Copy-Item -LiteralPath $src -Destination $parent -Recurse -Force -ErrorAction Stop
}

function Backup-ToolkitFiles {
    <#
    .SYNOPSIS
        Copie le code actuel (et les paquets embarques) dans $BackupDir. Leve une exception en cas d'echec.
    #>
    param([Parameter(Mandatory)] [string]$Target, [Parameter(Mandatory)] [string]$BackupDir)
    New-Item -Path $BackupDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
    Get-UpdaterItems -Path $Target | Copy-Item -Destination $BackupDir -Recurse -Force -ErrorAction Stop
    foreach ($rel in $script:UpdaterMirrorDirs) { Copy-MirrorDir -From $Target -To $BackupDir -Relative $rel }
}

function Copy-UpdateFiles {
    # Copie les nouveaux fichiers (les dossiers exclus de l'archive ne sont jamais copies,
    # sauf les paquets embarques, remplaces en miroir)
    param([Parameter(Mandatory)] [string]$Source, [Parameter(Mandatory)] [string]$Target)
    Get-UpdaterItems -Path $Source | Copy-Item -Destination $Target -Recurse -Force -ErrorAction Stop
    foreach ($rel in $script:UpdaterMirrorDirs) { Copy-MirrorDir -From $Source -To $Target -Relative $rel }
}

function Restore-ToolkitFiles {
    <#
    .SYNOPSIS
        Remet $Target EXACTEMENT dans l'etat sauvegarde : supprime les fichiers et
        dossiers ajoutes par la mise a jour ratee, puis recopie la sauvegarde.
        Les dossiers exclus (UserData, Logs...) ne sont pas touches.
    #>
    param([Parameter(Mandatory)] [string]$Target, [Parameter(Mandatory)] [string]$BackupDir)
    $known = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($f in (Get-RelativeFileList -Path $BackupDir)) { [void]$known.Add($f) }

    # 1. Fichiers ajoutes par la nouvelle version
    foreach ($f in (Get-RelativeFileList -Path $Target)) {
        if (-not $known.Contains($f)) { Remove-Item -LiteralPath (Join-Path $Target $f) -Force -ErrorAction Stop }
    }
    # 2. Dossiers ajoutes (devenus vides), du plus profond au moins profond
    $backupDirs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $bRoot = (Resolve-Path -LiteralPath $BackupDir).ProviderPath.TrimEnd('\', '/')
    foreach ($item in (Get-UpdaterItems -Path $BackupDir | Where-Object PSIsContainer)) {
        [void]$backupDirs.Add($item.Name)
        Get-ChildItem -LiteralPath $item.FullName -Recurse -Force -Directory |
            ForEach-Object { [void]$backupDirs.Add($_.FullName.Substring($bRoot.Length + 1)) }
    }
    $tRoot = (Resolve-Path -LiteralPath $Target).ProviderPath.TrimEnd('\', '/')
    $targetDirs = foreach ($item in (Get-UpdaterItems -Path $Target | Where-Object PSIsContainer)) {
        $item
        Get-ChildItem -LiteralPath $item.FullName -Recurse -Force -Directory
    }
    $targetDirs | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
        if (-not $backupDirs.Contains($_.FullName.Substring($tRoot.Length + 1))) {
            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop
        }
    }
    # 3. Paquets embarques d'origine (miroir), puis le reste du contenu d'origine
    foreach ($rel in $script:UpdaterMirrorDirs) {
        if (Test-Path -LiteralPath (Join-Path $BackupDir $rel)) { Copy-MirrorDir -From $BackupDir -To $Target -Relative $rel }
        else { Remove-Item -LiteralPath (Join-Path $Target $rel) -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Get-ChildItem -LiteralPath $BackupDir -Force | Where-Object { $_.Name -ne 'Dependencies' } |
        Copy-Item -Destination $Target -Recurse -Force -ErrorAction Stop
}

function Get-UpdaterVersion {
    # Version lue dans <dossier>/src/Version.ps1 ($null si illisible)
    param([string]$Root)
    try {
        $c = Get-Content -LiteralPath (Join-Path $Root 'src\Version.ps1') -Raw -ErrorAction Stop
        if ($c -match "(?m)^[\s\uFEFF]*\`$script:AppVersion\s*=\s*['""]([0-9]+(\.[0-9]+){1,3})['""]") { return $Matches[1] }
    }
    catch { Write-Verbose "Version illisible dans $Root : $_" }
    return $null
}

function Get-VersionedFolderName {
    <#
    .SYNOPSIS
        Pure (5.7.1) : nouveau nom du dossier d'installation apres une mise a jour.
        "MilestoneXTool-5.7.1" passe de 5.7.1 a 5.8.0 -> "MilestoneXTool-5.8.0".
        $null si le nom du dossier ne se termine pas par "-<ancienne version>" (ou
        "-v<ancienne version>") : un dossier nomme autrement par l'utilisateur n'est
        jamais renomme.
    #>
    param([string]$Name, [string]$OldVersion, [string]$NewVersion)
    if (-not $Name -or -not $OldVersion -or -not $NewVersion -or $OldVersion -eq $NewVersion) { return $null }
    $m = [regex]::Match($Name, '^(?<base>.+?)(?<sep>[-_ ]v?)' + [regex]::Escape($OldVersion) + '$', 'IgnoreCase')
    if (-not $m.Success) { return $null }
    return $m.Groups['base'].Value + $m.Groups['sep'].Value + $NewVersion
}

function Rename-VersionedFolder {
    <#
    .SYNOPSIS
        Renomme le dossier d'installation pour qu'il porte la nouvelle version.
        Retourne le chemin final (inchange si rien a faire ou si le renommage echoue :
        dossier ouvert dans une autre fenetre, nom deja pris...). Jamais bloquant.
    #>
    param([Parameter(Mandatory)] [string]$Target, [string]$OldVersion, [string]$NewVersion)
    $full = [System.IO.Path]::GetFullPath($Target).TrimEnd('\', '/')
    $newName = Get-VersionedFolderName -Name (Split-Path -Leaf $full) -OldVersion $OldVersion -NewVersion $NewVersion
    if (-not $newName) { return $full }
    $dest = Join-Path (Split-Path -Parent $full) $newName
    if (Test-Path -LiteralPath $dest) {
        Write-UpdErr "Dossier non renomme : '$dest' existe deja."
        return $full
    }
    try {
        Rename-Item -LiteralPath $full -NewName $newName -ErrorAction Stop
        Write-UpdErr "Dossier renomme : '$full' -> '$dest'."
        return $dest
    }
    catch {
        Write-UpdErr "Dossier non renomme (ouvert ailleurs ?) : $_"
        return $full
    }
}

function Invoke-ToolkitUpdate {
    <#
    .SYNOPSIS
        Deroule la mise a jour. Retourne 'Updated' | 'RolledBack' | 'Aborted' | 'Failed'.
        'Aborted' = rien n'a ete modifie ; 'Failed' = restauration ratee (sauvegarde conservee).
    #>
    param(
        [Parameter(Mandatory)] [string]$Target,
        [Parameter(Mandatory)] [string]$Source,
        [int]$ParentPid = 0,
        [int]$TimeoutSec = 60,
        [string]$BackupDir = (Join-Path ([System.IO.Path]::GetTempPath()) ("MilestoneXToolBackup_{0}" -f [guid]::NewGuid().ToString('N')))
    )

    if (-not (Wait-ToolkitExit -ProcessId $ParentPid -TimeoutSec $TimeoutSec)) {
        Write-UpdErr "L'application (processus $ParentPid) tourne encore apres $TimeoutSec s : mise a jour abandonnee, aucun fichier modifie."
        return 'Aborted'
    }
    if (-not (Test-Path -LiteralPath $Source) -or -not (Test-Path -LiteralPath $Target)) {
        Write-UpdErr "Dossier introuvable (source : $Source / cible : $Target) : mise a jour abandonnee."
        return 'Aborted'
    }

    # Sans sauvegarde, pas de retour arriere possible : on n'ecrase rien.
    try { Backup-ToolkitFiles -Target $Target -BackupDir $BackupDir }
    catch {
        Write-UpdErr "Sauvegarde impossible, mise a jour abandonnee (aucun fichier modifie) : $_"
        Remove-Item -LiteralPath $BackupDir -Recurse -Force -ErrorAction SilentlyContinue
        return 'Aborted'
    }

    try {
        Copy-UpdateFiles -Source $Source -Target $Target
        # Les nouveaux fichiers peuvent porter le "Mark of the Web" : on supprime le temoin
        # pour que le .bat les debloque au prochain lancement.
        Remove-Item -LiteralPath (Join-Path $Target '.unblocked') -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $BackupDir -Recurse -Force -ErrorAction SilentlyContinue
        return 'Updated'
    }
    catch {
        Write-UpdErr "Echec de la copie des fichiers de mise a jour : $_"
        try {
            Restore-ToolkitFiles -Target $Target -BackupDir $BackupDir
            Write-UpdErr 'Restauration de la version precedente reussie.'
            Remove-Item -LiteralPath $BackupDir -Recurse -Force -ErrorAction SilentlyContinue
            return 'RolledBack'
        }
        catch {
            # Seul cas ou un dossier temporaire est garde : c'est la seule copie de l'ancienne version
            Write-UpdErr "ECHEC CRITIQUE de la restauration : $_ (sauvegarde conservee dans $BackupDir)"
            return 'Failed'
        }
    }
}

# --- Execution (pas en dot-source)
if ($MyInvocation.InvocationName -ne '.') {
    if (-not $Target -or -not $Source -or -not $Launcher) {
        Write-UpdErr 'Parametres manquants (Target, Source, Launcher) : mise a jour abandonnee.'
        exit 2
    }
    # Le dossier courant ne doit pas etre celui de l'outil : sinon il ne pourrait pas
    # etre renomme a la fin.
    try { Set-Location -LiteralPath ([System.IO.Path]::GetTempPath()) } catch { Write-Verbose "$_" }
    $oldVersion = Get-UpdaterVersion -Root $Target
    $result = 'Failed'
    try { $result = Invoke-ToolkitUpdate -Target $Target -Source $Source -ParentPid $ParentPid -TimeoutSec $TimeoutSec }
    catch { Write-UpdErr "Erreur inattendue de la mise a jour : $_" }
    finally {
        # Toujours : l'archive extraite (et cette copie de l'updater) ne servent plus
        if ($WorkDir -and (Test-Path -LiteralPath $WorkDir)) {
            Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Write-UpdErr "Mise a jour terminee : $result"
    # 'Aborted' a cause du processus encore actif : l'application tourne toujours, pas de relance
    $stillRunning = $ParentPid -gt 0 -and (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)
    if ($result -eq 'Updated' -and -not $stillRunning) {
        # 5.7.1 : le dossier "MilestoneXTool-<version>" suit la version installee
        $newRoot = Rename-VersionedFolder -Target $Target -OldVersion $oldVersion -NewVersion (Get-UpdaterVersion -Root $Target)
        # Lanceur : le nom actuel, sinon le nom d'avant, sinon le premier .bat du dossier
        # (au cas ou le lanceur serait renomme dans une version future)
        $found = $null
        foreach ($n in @('MilestoneXTool.bat', (Split-Path -Leaf $Launcher))) {
            $p = Join-Path $newRoot $n
            if (Test-Path -LiteralPath $p -PathType Leaf) { $found = $p; break }
        }
        if (-not $found) {
            $found = Get-ChildItem -LiteralPath $newRoot -Filter '*.bat' -File -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty FullName
        }
        if ($found) { $Launcher = $found }
    }
    if (-not $stillRunning -and (Test-Path -LiteralPath $Launcher)) {
        Start-Process -FilePath $Launcher -WorkingDirectory (Split-Path -Parent $Launcher)
    }
}

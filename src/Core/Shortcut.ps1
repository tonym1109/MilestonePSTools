<#
.SYNOPSIS
    Raccourci Windows "MilestoneXTool" (avec l'icone de l'outil).
.DESCRIPTION
    Un raccourci (.lnk) contient des chemins COMPLETS (C:\...\MilestoneXTool-5.8.0\...) :
    un raccourci tout fait livre dans le depot ne marcherait sur aucun autre poste.
    L'outil le cree donc lui-meme, a chaque demarrage :
      - dans son propre dossier : toujours (cree ou remis a jour) ;
      - sur le Bureau : seulement a la demande (Parametres > A propos), puis remis a jour
        a chaque demarrage. Utile apres une mise a jour : le dossier est renomme avec la
        nouvelle version et l'ancien chemin n'existe plus.
    Le lanceur .bat ne peut pas porter d'icone lui-meme (limite de Windows) : le raccourci
    sert a cela.
    Fonctions pures (testees) : Get-ToolkitShortcutSpec, Test-ToolkitShortcutCurrent,
    Test-ToolkitShortcutAdoptable. Le reste passe par l'objet COM WScript.Shell (Windows).
#>

$script:ToolkitShortcutName  = 'MilestoneXTool.lnk'
$script:ToolkitLauncherName  = 'MilestoneXTool.bat'
$script:ToolkitIconRelative  = @('src', 'UI', 'Assets', 'MilestoneXTool.ico')

function Get-ToolkitIconPath {
    param([Parameter(Mandatory)] [string]$AppRoot)
    # [IO.Path]::Combine plutot que Join-Path : ne verifie pas que le lecteur existe
    $parts = @($AppRoot.TrimEnd('\', '/')) + $script:ToolkitIconRelative
    return [System.IO.Path]::Combine([string[]]$parts)
}

function Get-ToolkitShortcutSpec {
    <#
    .SYNOPSIS
        Pure : ce que doit contenir le raccourci pour ce dossier d'installation.
        WindowStyle 7 = fenetre reduite : la console du lanceur ne fait qu'apparaitre
        dans la barre des taches au lieu de s'ouvrir au milieu de l'ecran.
    #>
    param([Parameter(Mandatory)] [string]$AppRoot)
    $root = $AppRoot.TrimEnd('\', '/')
    [pscustomobject]@{
        TargetPath       = [System.IO.Path]::Combine($root, $script:ToolkitLauncherName)
        WorkingDirectory = $root
        IconLocation     = (Get-ToolkitIconPath -AppRoot $root) + ',0'
        WindowStyle      = 7
        Description      = 'Milestone XTool'
    }
}

function Test-ToolkitShortcutCurrent {
    <#
    .SYNOPSIS
        Pure : le raccourci existant est-il deja a jour ? (comparaison sans tenir
        compte des majuscules, comme Windows pour les chemins)
    #>
    param($Current, [Parameter(Mandatory)] $Spec)
    if (-not $Current) { return $false }
    foreach ($p in 'TargetPath', 'WorkingDirectory', 'IconLocation') {
        if ("$($Current.$p)" -ne "$($Spec.$p)") { return $false }
    }
    return $true
}

function Test-ToolkitShortcutAdoptable {
    <#
    .SYNOPSIS
        Pure : peut-on remettre a jour ce raccourci du Bureau ?
        Oui s'il vise deja ce dossier, ou s'il vise un lanceur MilestoneXTool.bat qui
        n'existe plus (dossier renomme par une mise a jour, ou deplace).
        Jamais s'il vise une AUTRE installation toujours presente sur le poste,
        ni un autre programme qui porterait le meme nom de raccourci.
    #>
    param(
        [string]$CurrentTarget,
        [Parameter(Mandatory)] $Spec,
        [scriptblock]$Exists = { param($p) Test-Path -LiteralPath $p -PathType Leaf }
    )
    if (-not $CurrentTarget) { return $false }
    $leaf = @($CurrentTarget -split '[\\/]')[-1]
    if ($leaf -ne $script:ToolkitLauncherName) { return $false }
    if ($CurrentTarget -eq $Spec.TargetPath) { return $true }
    return -not (& $Exists $CurrentTarget)
}

function Test-ToolkitShortcutSupported {
    return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
}

function Get-ToolkitDesktopShortcutPath {
    $desktop = [Environment]::GetFolderPath('Desktop')   # suit la redirection OneDrive
    if (-not $desktop) { return $null }
    return (Join-Path $desktop $script:ToolkitShortcutName)
}

function Read-ToolkitShortcut {
    # Contenu d'un raccourci existant ($null s'il n'existe pas)
    param([Parameter(Mandatory)] [string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Path)
    [pscustomobject]@{
        TargetPath       = $lnk.TargetPath
        WorkingDirectory = $lnk.WorkingDirectory
        IconLocation     = $lnk.IconLocation
    }
}

function Write-ToolkitShortcut {
    param([Parameter(Mandatory)] [string]$Path, [Parameter(Mandatory)] $Spec)
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Path)
    $lnk.TargetPath       = $Spec.TargetPath
    $lnk.WorkingDirectory = $Spec.WorkingDirectory
    $lnk.IconLocation     = $Spec.IconLocation
    $lnk.WindowStyle      = $Spec.WindowStyle
    $lnk.Description      = $Spec.Description
    $lnk.Save()
}

function Update-ToolkitShortcuts {
    <#
    .SYNOPSIS
        Au demarrage : cree ou remet a jour le raccourci du dossier de l'outil, et celui
        du Bureau s'il existe deja. Ne touche a rien si tout est deja a jour.
        Retourne la liste des raccourcis ecrits (pour le journal).
    #>
    param([Parameter(Mandatory)] [string]$AppRoot)
    $written = @()
    if (-not (Test-ToolkitShortcutSupported)) { return $written }
    $spec = Get-ToolkitShortcutSpec -AppRoot $AppRoot
    if (-not (Test-Path -LiteralPath $spec.TargetPath -PathType Leaf)) { return $written }

    $local = [System.IO.Path]::Combine($spec.WorkingDirectory, $script:ToolkitShortcutName)
    if (-not (Test-ToolkitShortcutCurrent -Current (Read-ToolkitShortcut -Path $local) -Spec $spec)) {
        Write-ToolkitShortcut -Path $local -Spec $spec
        $written += $local
    }

    $desk = Get-ToolkitDesktopShortcutPath
    if ($desk) {
        $cur = Read-ToolkitShortcut -Path $desk
        if ($cur -and -not (Test-ToolkitShortcutCurrent -Current $cur -Spec $spec) -and
            (Test-ToolkitShortcutAdoptable -CurrentTarget $cur.TargetPath -Spec $spec)) {
            Write-ToolkitShortcut -Path $desk -Spec $spec
            $written += $desk
        }
    }
    return $written
}

function New-ToolkitDesktopShortcut {
    <#
    .SYNOPSIS
        Cree (ou remplace) le raccourci "MilestoneXTool" sur le Bureau, a la demande.
        Retourne son chemin.
    #>
    param([Parameter(Mandatory)] [string]$AppRoot)
    if (-not (Test-ToolkitShortcutSupported)) { throw 'Raccourcis disponibles uniquement sous Windows.' }
    $desk = Get-ToolkitDesktopShortcutPath
    if (-not $desk) { throw 'Bureau introuvable.' }
    Write-ToolkitShortcut -Path $desk -Spec (Get-ToolkitShortcutSpec -AppRoot $AppRoot)
    return $desk
}

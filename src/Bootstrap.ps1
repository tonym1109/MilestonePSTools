<#
.SYNOPSIS
    Bootstrap interne de Milestone XTool. Appele par 'MilestoneXTool.bat'.
    Ne pas executer directement : utiliser le fichier .bat a la racine du projet.
#>

#Requires -Version 5.1

# Version centrale — source unique dans src/Version.ps1
. (Join-Path $PSScriptRoot 'Version.ps1')

# Applique TLS 1.2 des le debut du processus — requis par PowerShell Gallery.
# PowerShell 5.1 utilise TLS 1.0 par defaut, ce qui bloque Install-Module / Save-Module.
[Net.ServicePointManager]::SecurityProtocol =
    [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# Force Bypass au niveau du processus (complementaire au flag de la ligne de commande)
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction SilentlyContinue

# $PSScriptRoot = .../src/  =>  AppRoot = parent = racine du projet
$AppRoot = if ($PSScriptRoot) {
    Split-Path -Parent $PSScriptRoot
} else {
    Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
}


# Journal des le demarrage : une erreur avant l'ouverture de la fenetre principale
# est ainsi conservee dans Logs/ (et donc dans le pack diagnostic).
. (Join-Path $PSScriptRoot 'Core/Write-ActivityLog.ps1')
$script:ToolkitLogDirectory = Join-Path $AppRoot 'Logs'

# Masquage console via helper partage (Hide-Console / Show-Console)
. (Join-Path $PSScriptRoot 'Core/ConsoleWindow.ps1')
Hide-Console

# Affiche une erreur fatale de maniere VISIBLE. La console etant masquee,
# un simple Read-Host resterait invisible et l'app semblerait se figer. On privilegie
# une MessageBox WPF ; en dernier recours on reaffiche la console.
function Show-FatalError {
    param([string]$Message)
    try {
        Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
        [System.Windows.MessageBox]::Show($Message, 'Milestone XTool', 'OK', 'Error') | Out-Null
    }
    catch {
        Show-Console
        Write-Host $Message -ForegroundColor Red
        Read-Host 'Appuyez sur Entree pour quitter'
    }
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    Show-FatalError "Milestone XTool requires Windows."
    exit 1
}

try {
    foreach ($core in @('RequiredModules', 'Initialize-Modules', 'UpdateCheck', 'ServerConnection',
                        'Settings', 'UiHelpers', 'Show-Launcher', 'Shortcut')) {
        . (Join-Path $AppRoot "src/Core/$core.ps1")
    }

    # Parametres utilisateur (UserData/settings.json, migres depuis l'ancien config.json)
    $script:Settings = Read-ToolkitSettings -AppRoot $AppRoot

    # Premier lancement : langue deduite de celle de Windows (modifiable dans la fenetre
    # de demarrage), memorisee pour les demarrages suivants. Plus de fenetre de choix.
    if (-not $script:Settings.language) {
        $script:Settings.language = Resolve-DefaultLanguage
        try { $script:Settings = Save-ToolkitSettings -AppRoot $AppRoot -Settings $script:Settings }
        catch { Write-Verbose "Langue non memorisee : $_" }
    }
    $script:Lang = $script:Settings.language
    . (Join-Path $AppRoot "src/Lang/$script:Lang.ps1")

    # Raccourci "MilestoneXTool" avec l'icone : cree dans le dossier de l'outil, et remis a
    # jour (dossier renomme apres une mise a jour, outil deplace) ici et sur le Bureau.
    try {
        foreach ($lnk in @(Update-ToolkitShortcuts -AppRoot $AppRoot)) { Write-ActivityLog "Raccourci mis a jour : $lnk" -Level 'INFO' }
    }
    catch { Write-ActivityLog "Raccourci non mis a jour : $($_.Exception.Message)" -Level 'WARN' }

    # UNE seule fenetre : verifications, mise a jour (en fond) puis connexion.
    # Au retour, les modules sont charges et la connexion est etablie.
    $launch = Show-Launcher -AppRoot $AppRoot -Settings $script:Settings
}
catch {
    Write-ToolkitErrorLog $_ -Context 'Demarrage (fenetre de demarrage)'
    Show-FatalError "Startup error: $_`n`nLogs: $script:ToolkitLogDirectory"
    exit 1
}

# Fenetre fermee sans connexion : ce n'est pas une erreur
if ($launch.Result -ne 'connected') { exit 0 }
$script:Lang          = $launch.Lang
$script:PendingUpdate = $launch.PendingUpdate

try {
    # -Preconnected : modules deja charges et serveur deja connecte par le Launcher.
    # -PendingUpdate : mise a jour detectee en arriere-plan, proposee dans la fenetre principale.
    & (Join-Path $AppRoot 'src/App.ps1') -RootPath $AppRoot -Lang $script:Lang `
        -Preconnected -PendingUpdate $script:PendingUpdate
}
catch {
    Write-ToolkitErrorLog $_ -Context 'Erreur fatale (application)'
    Show-FatalError "Fatal error: $_`n`n$($_.ScriptStackTrace)`n`nLogs: $script:ToolkitLogDirectory"
    exit 1
}

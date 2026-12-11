<#
.SYNOPSIS
    Bootstrap interne de Milestone Toolkit. Appele par 'Demarrer Milestone Toolkit.bat'.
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
        [System.Windows.MessageBox]::Show($Message, 'Milestone Toolkit', 'OK', 'Error') | Out-Null
    }
    catch {
        Show-Console
        Write-Host $Message -ForegroundColor Red
        Read-Host 'Appuyez sur Entree pour quitter'
    }
}

if ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
    Show-FatalError "Milestone Toolkit requires Windows."
    exit 1
}

try {
    . (Join-Path $AppRoot 'src/Core/RequiredModules.ps1')
    . (Join-Path $AppRoot 'src/Core/Show-LanguagePicker.ps1')
    . (Join-Path $AppRoot 'src/Core/Show-StartupCheck.ps1')

    # Parametres utilisateur (UserData/settings.json, migres depuis l'ancien config.json)
    . (Join-Path $AppRoot 'src/Core/Settings.ps1')
    $script:Settings = Read-ToolkitSettings -AppRoot $AppRoot
    $script:Lang     = $script:Settings.language

    # Premier lancement : choix de la langue, memorise pour les demarrages suivants
    if (-not $script:Lang) {
        $script:Lang = Show-LanguagePicker
        $script:Settings.language = $script:Lang
        try { $script:Settings = Save-ToolkitSettings -AppRoot $AppRoot -Settings $script:Settings }
        catch { Write-Verbose "Langue non memorisee : $_" }
    }

    . (Join-Path $AppRoot "src/Lang/$script:Lang.ps1")

    $shouldContinue = Show-StartupCheck -AppRoot $AppRoot -Settings $script:Settings
}
catch {
    Write-ToolkitErrorLog $_ -Context 'Demarrage (verifications, langue)'
    Show-FatalError "Startup error: $_`n`nLogs: $script:ToolkitLogDirectory"
    exit 1
}

if (-not $shouldContinue) { exit 0 }

try {
    & (Join-Path $AppRoot 'src/App.ps1') -RootPath $AppRoot -Lang $script:Lang
}
catch {
    Write-ToolkitErrorLog $_ -Context 'Erreur fatale (application)'
    Show-FatalError "Fatal error: $_`n`n$($_.ScriptStackTrace)`n`nLogs: $script:ToolkitLogDirectory"
    exit 1
}

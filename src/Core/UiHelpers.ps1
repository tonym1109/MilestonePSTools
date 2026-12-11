<#
.SYNOPSIS
    Fonctions utilitaires d'interface (WPF) partagees par toutes les fenetres.
.DESCRIPTION
    - Import-ToolkitWindow : charge une fenetre XAML, lui applique le theme commun
      (src/UI/Theme.xaml) et retourne tous ses controles nommes (x:Name).
    - Show-ToolkitMessage / Read-ToolkitInput : boites de dialogue simples.
    - Open-ToolkitPath : ouvre un fichier ou un dossier dans l'Explorateur Windows.
#>

$script:UiPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'UI'

function Get-XamlControlNames {
    <#
    .SYNOPSIS
        Liste les x:Name declares dans un texte XAML (fonction pure, testee).
    #>
    param([Parameter(Mandatory)] [string]$Xaml)
    $names = [regex]::Matches($Xaml, '\bx:Name\s*=\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
    @($names | Select-Object -Unique)
}

function Import-ToolkitWindow {
    <#
    .SYNOPSIS
        Charge une fenetre XAML avec le theme commun.
    .PARAMETER Name
        Nom du fichier dans src/UI sans extension (ex. 'MainWindow').
    .OUTPUTS
        @{ Window = <Window>; Controls = @{ NomDuControle = <objet> ... } }
    #>
    param([Parameter(Mandatory)] [string]$Name)

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase -ErrorAction SilentlyContinue

    $xaml   = Get-Content -LiteralPath (Join-Path $script:UiPath "$Name.xaml") -Raw -Encoding UTF8
    $reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
    $window = [System.Windows.Markup.XamlReader]::Load($reader)

    # Le theme est relu pour chaque fenetre : un ResourceDictionary WPF ne peut pas
    # appartenir a plusieurs arbres sans precautions ; le cout est negligeable.
    $themeXaml   = Get-Content -LiteralPath (Join-Path $script:UiPath 'Theme.xaml') -Raw -Encoding UTF8
    $themeReader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($themeXaml))
    $theme       = [System.Windows.Markup.XamlReader]::Load($themeReader)
    $window.Resources.MergedDictionaries.Add($theme)

    $controls = @{}
    foreach ($n in (Get-XamlControlNames -Xaml $xaml)) { $controls[$n] = $window.FindName($n) }

    return @{ Window = $window; Controls = $controls }
}

function Show-ToolkitMessage {
    param(
        [Parameter(Mandatory)] [string]$Text,
        [string]$Title = 'Milestone Toolkit',
        [ValidateSet('OK', 'OKCancel', 'YesNo')] [string]$Buttons = 'OK',
        [ValidateSet('None', 'Information', 'Warning', 'Error', 'Question')] [string]$Icon = 'Information'
    )
    [System.Windows.MessageBox]::Show($Text, $Title, $Buttons, $Icon)
}

function Read-ToolkitInput {
    <#
    .SYNOPSIS
        Demande un texte a l'utilisateur. Retourne $null si annule ou vide.
    #>
    param(
        [Parameter(Mandatory)] [string]$Prompt,
        [string]$Title = 'Milestone Toolkit',
        [string]$Default = ''
    )
    Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue
    $value = [Microsoft.VisualBasic.Interaction]::InputBox($Prompt, $Title, $Default)
    if ([string]::IsNullOrWhiteSpace($value)) { return $null }
    return $value.Trim()
}

function Open-ToolkitPath {
    <#
    .SYNOPSIS
        Ouvre un fichier (application associee) ou un dossier (Explorateur).
        Retourne $true si l'ouverture a ete lancee.
    #>
    param([Parameter(Mandatory)] [string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    Start-Process -FilePath $Path | Out-Null
    return $true
}

function Register-ActionOutput {
    <#
    .SYNOPSIS
        Memorise le fichier ou dossier produit par l'action en cours. A la fin de
        l'action, le bouton "Ouvrir le resultat" de la barre de statut l'ouvrira.
    .DESCRIPTION
        Fonctionne dans les deux fils : dans le runspace d'arriere-plan, $script:TaskSync
        (objet partage) existe et la fenetre y relira le chemin a la fin de la tache.
    #>
    param([Parameter(Mandatory)] [string]$Path)
    $script:LastActionOutput = $Path
    if ($script:TaskSync) { $script:TaskSync.LastActionOutput = $Path }
}

function Confirm-ServerChange {
    <#
    .SYNOPSIS
        Garde-fou des actions qui MODIFIENT le serveur Milestone.
        Retourne $true si l'action peut ecrire sur le serveur.
    .DESCRIPTION
        - Mode simulation actif : retourne $false sans rien demander (l'action
          journalise alors ce qu'elle AURAIT fait).
        - Sinon : demande une confirmation explicite decrivant l'impact.
          Si l'utilisateur refuse, leve une exception d'annulation.
    #>
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [string]$Message
    )
    if ($Config.simulationMode) { return $false }
    $answer = Show-ToolkitMessage -Text $Message -Title $script:T.SF_ConfirmTitle -Buttons YesNo -Icon Warning
    if ("$answer" -ne 'Yes') { throw [System.OperationCanceledException]::new($script:T.SF_UserCancelled) }
    return $true
}

function New-SolidBrush {
    param([Parameter(Mandatory)] [string]$Hex)
    $brush = [System.Windows.Media.SolidColorBrush]([System.Windows.Media.ColorConverter]::ConvertFromString($Hex))
    $brush.Freeze()
    return $brush
}

function Update-UiNow {
    <#
    .SYNOPSIS
        Laisse WPF redessiner l'interface et traiter les clics en attente.
        Utile seulement en mode classique (actions sur le fil de l'interface) : sans
        cet appel regulier, la fenetre semblerait figee et Annuler ne reagirait pas.
        Appele depuis le fil d'arriere-plan, il ne fait rien d'utile ni de nuisible.
    #>
    [System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
        [System.Windows.Threading.DispatcherPriority]::Background, [Action]{})
}

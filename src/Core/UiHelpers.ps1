<#
.SYNOPSIS
    Fonctions utilitaires d'interface (WPF) partagees par toutes les fenetres.
.DESCRIPTION
    - Import-ToolkitWindow : charge une fenetre XAML, lui applique le theme commun
      (src/UI/Theme.xaml) et retourne tous ses controles nommes (x:Name).
    - Show-ToolkitDialog / Show-ToolkitMessage / Show-ToolkitError / Read-ToolkitInput :
      boites de dialogue claires, toujours rattachees a la fenetre principale.
    - Get-SafeWindowPlacement : position de fenetre memorisee, ramenee a l'ecran.
    - Invoke-ToolkitTaskbarFlash : fait clignoter le bouton de la barre des taches.
    - Open-ToolkitPath : ouvre un fichier ou un dossier dans l'Explorateur Windows.
#>

$script:UiPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'UI'
$script:ToolkitWindowIconPath = Join-Path (Join-Path $script:UiPath 'Assets') 'MilestoneXTool.ico'

function Set-ToolkitWindowIcon {
    <#
    .SYNOPSIS
        Icone de l'outil dans le coin de la fenetre et dans la barre des taches
        (sinon Windows affiche celle de PowerShell). Le fichier .ico contient
        plusieurs tailles : Windows choisit la plus nette pour chaque usage.
    #>
    param($Window)
    if (-not ($Window -is [System.Windows.Window])) { return }
    if (-not (Test-Path -LiteralPath $script:ToolkitWindowIconPath -PathType Leaf)) { return }
    try {
        $Window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create(
            [Uri]::new($script:ToolkitWindowIconPath),
            [System.Windows.Media.Imaging.BitmapCreateOptions]::None,
            [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    }
    catch { Write-Verbose "Icone de fenetre non chargee : $_" }
}

function Get-XamlControlNames {
    <#
    .SYNOPSIS
        Liste les x:Name declares dans un texte XAML (fonction pure, testee).
    #>
    param([Parameter(Mandatory)] [string]$Xaml)
    $names = [regex]::Matches($Xaml, '\bx:Name\s*=\s*"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
    @($names | Select-Object -Unique)
}

function ConvertTo-XamlText {
    <#
    .SYNOPSIS
        Protege un texte avant de l'inserer dans du XAML ecrit "a la main" (attribut
        Text="..."). Sans cela, un & ou un guillemet dans une traduction casserait le
        chargement de la fenetre. Fonction pure, testee.
    #>
    param([AllowEmptyString()] [AllowNull()] [string]$Text)
    return [System.Security.SecurityElement]::Escape("$Text")
}

function Import-ToolkitXaml {
    <#
    .SYNOPSIS
        Charge une fenetre depuis un texte XAML et lui applique le theme commun.
        Utilise par Import-ToolkitWindow (fichiers src/UI) et par les boites de
        dialogue construites dans le code (export Excel, alarmes, confirmations).
    .OUTPUTS
        @{ Window = <Window>; Controls = @{ NomDuControle = <objet> ... } }
    #>
    param([Parameter(Mandatory)] [string]$Xaml)

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase -ErrorAction SilentlyContinue

    $reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($Xaml))
    $window = [System.Windows.Markup.XamlReader]::Load($reader)

    # Le theme est relu pour chaque fenetre : un ResourceDictionary WPF ne peut pas
    # appartenir a plusieurs arbres sans precautions ; le cout est negligeable.
    $themeXaml   = Get-Content -LiteralPath (Join-Path $script:UiPath 'Theme.xaml') -Raw -Encoding UTF8
    $themeReader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($themeXaml))
    $theme       = [System.Windows.Markup.XamlReader]::Load($themeReader)
    $window.Resources.MergedDictionaries.Add($theme)
    Set-ToolkitWindowIcon -Window $window

    $controls = @{}
    foreach ($n in (Get-XamlControlNames -Xaml $Xaml)) { $controls[$n] = $window.FindName($n) }

    return @{ Window = $window; Controls = $controls }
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
    $xaml = Get-Content -LiteralPath (Join-Path $script:UiPath "$Name.xaml") -Raw -Encoding UTF8
    return Import-ToolkitXaml -Xaml $xaml
}

# ------------------------------------------------------------------
# Fenetre "proprietaire" des boites de dialogue
# ------------------------------------------------------------------
# Une boite de dialogue SANS proprietaire peut s'ouvrir DERRIERE la fenetre
# principale : l'utilisateur croit alors que l'outil est bloque.
#   - $script:ToolkitDialogOwner : fenetre WPF du fil courant (Launcher ou fenetre principale)
#   - $script:ToolkitOwnerHandle : handle Windows de la fenetre principale, transmis au
#     fil d'arriere-plan (une fenetre WPF ne peut pas etre partagee entre deux fils,
#     mais un handle Windows si).

function Get-ToolkitWorkArea {
    # Zone utile de l'ecran principal (sans la barre des taches), en unites WPF
    [System.Windows.SystemParameters]::WorkArea
}

function Set-ToolkitDialogOwner {
    <#
    .SYNOPSIS
        Rattache une boite de dialogue a la fenetre principale (jamais derriere elle)
        et limite sa taille a la zone utile de l'ecran (petits ecrans, zoom 125 %).
    #>
    param(
        [Parameter(Mandatory)] [System.Windows.Window]$Window,
        [System.Windows.Window]$Owner
    )
    try {
        $area = Get-ToolkitWorkArea
        $Window.MaxHeight = $area.Height
        $Window.MaxWidth  = $area.Width
    }
    catch { Write-Verbose "Zone d'ecran illisible : $_" }

    if (-not $Owner) { $Owner = $script:ToolkitDialogOwner }
    try {
        if ($Owner -and $Owner.Dispatcher.CheckAccess() -and $Owner.IsVisible) {
            $Window.Owner = $Owner
            $Window.WindowStartupLocation = 'CenterOwner'
            return
        }
        if ($script:ToolkitOwnerHandle) {
            $helper = [System.Windows.Interop.WindowInteropHelper]::new($Window)
            $helper.Owner = [IntPtr][long]$script:ToolkitOwnerHandle
            $Window.WindowStartupLocation = 'CenterOwner'
            return
        }
    }
    catch { Write-Verbose "Proprietaire de la boite de dialogue non defini : $_" }
    # Aucune fenetre proprietaire (ex. echec de connexion au demarrage) : bouton dans la
    # barre des taches pour que la boite reste retrouvable si elle passe en arriere-plan
    $Window.WindowStartupLocation = 'CenterScreen'
    $Window.ShowInTaskbar = $true
}

# ------------------------------------------------------------------
# Boites de dialogue (style clair, remplacent MessageBox et InputBox)
# ------------------------------------------------------------------
$script:ToolkitDialogXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Milestone XTool" Width="480" SizeToContent="Height" ResizeMode="NoResize"
        ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        Background="{DynamicResource LCard}" Foreground="{DynamicResource LText}"
        FontFamily="Segoe UI Variable, Segoe UI" FontSize="14">
    <DockPanel>
        <Border DockPanel.Dock="Bottom" Background="{DynamicResource LFooter}" BorderBrush="{DynamicResource LBorder}"
                BorderThickness="0,1,0,0" Padding="20,12">
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="BtnConfirm" Style="{DynamicResource LPrimaryButton}" MinHeight="36" MinWidth="100" Padding="18,0"/>
                <Button x:Name="BtnCancel" Style="{DynamicResource LSecondaryButton}" MinHeight="36" MinWidth="100" Margin="8,0,0,0"/>
            </StackPanel>
        </Border>
        <ScrollViewer VerticalScrollBarVisibility="Auto">
            <Grid Margin="24,20,24,18">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Grid x:Name="IconHost" Width="32" Height="32" VerticalAlignment="Top" Margin="0,0,16,0">
                    <Ellipse x:Name="IconDisc" Width="32" Height="32" Fill="{DynamicResource LAccent}"/>
                    <TextBlock x:Name="IconGlyph" Text="i" FontSize="18" FontWeight="Bold" Foreground="#FFFFFF"
                               HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Grid>
                <StackPanel Grid.Column="1">
                    <TextBlock x:Name="TxtHeading" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap"
                               Margin="0,0,0,8" Visibility="Collapsed"/>
                    <TextBlock x:Name="TxtMessage" TextWrapping="Wrap" Foreground="{DynamicResource LText}"/>
                    <TextBox x:Name="TxtInput" Style="{DynamicResource LTextBox}" Margin="0,12,0,0" Visibility="Collapsed"
                             AutomationProperties.LabeledBy="{Binding ElementName=TxtMessage}"/>
                    <Expander x:Name="ExpDetails" Margin="0,12,0,0" Visibility="Collapsed" Foreground="{DynamicResource LTextSoft}">
                        <TextBox x:Name="TxtDetails" IsReadOnly="True" TextWrapping="Wrap" MaxHeight="200"
                                 VerticalScrollBarVisibility="Auto" Margin="0,6,0,0" Padding="6"
                                 FontFamily="Cascadia Code, Consolas" FontSize="12"
                                 Background="{DynamicResource LBg}" BorderBrush="{DynamicResource LBorder}"
                                 Foreground="{DynamicResource LText}"/>
                    </Expander>
                </StackPanel>
            </Grid>
        </ScrollViewer>
    </DockPanel>
</Window>
'@

function Get-ToolkitText {
    # Texte traduit avec repli (une boite de dialogue peut s'ouvrir avant le chargement de la langue)
    param([string]$Key, [string]$Fallback)
    $strings = $script:T
    if ($strings -and $strings[$Key]) { return $strings[$Key] }
    return $Fallback
}

function Show-ToolkitDialog {
    <#
    .SYNOPSIS
        Boite de dialogue claire, rattachee a la fenetre principale.
    .PARAMETER ConfirmLabel / CancelLabel
        Libelles EXPLICITES des boutons ("Creer les 12 groupes" / "Annuler") : un
        "Oui / Non" oblige a relire la question, un verbe d'action non.
        Sans CancelLabel, un seul bouton est affiche.
    .PARAMETER Destructive
        Action difficile a annuler : bouton rouge, et c'est "Annuler" qui a le focus
        et reagit a Entree (une frappe machinale ne declenche rien). Echap annule.
    .PARAMETER Details
        Texte technique (message d'erreur brut) replie sous "Voir les details".
    .PARAMETER WithInput
        Affiche un champ de saisie (remplace l'ancienne InputBox).
    .OUTPUTS
        @{ Confirmed = [bool]; Input = [string] }
    #>
    param(
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Text,
        [string]$Title = 'Milestone XTool',
        [string]$Heading,
        [ValidateSet('None', 'Information', 'Warning', 'Error', 'Question')] [string]$Icon = 'Information',
        [string]$ConfirmLabel,
        [string]$CancelLabel,
        [switch]$Destructive,
        [string]$Details,
        [switch]$WithInput,
        [string]$InputDefault = '',
        [System.Windows.Window]$Owner
    )
    if (-not $ConfirmLabel) { $ConfirmLabel = Get-ToolkitText 'UI_Ok' 'OK' }

    try {
        $ui  = Import-ToolkitXaml -Xaml $script:ToolkitDialogXaml
        $dlg = $ui.Window
        $d   = $ui.Controls
    }
    catch {
        # Repli : l'ancienne boite Windows (moins jolie, mais l'utilisateur obtient sa reponse)
        Write-Verbose "Boite de dialogue WPF indisponible : $_"
        if ($WithInput) {
            Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue
            $v = [Microsoft.VisualBasic.Interaction]::InputBox($Text, $Title, $InputDefault)
            return @{ Confirmed = -not [string]::IsNullOrWhiteSpace($v); Input = "$v".Trim() }
        }
        $full = if ($Details) { "$Text`n`n$Details" } else { $Text }
        $btn  = if ($CancelLabel) { 'OKCancel' } else { 'OK' }
        $r = [System.Windows.MessageBox]::Show($full, $Title, $btn, $(if ($Icon -eq 'None') { 'None' } else { $Icon }))
        return @{ Confirmed = ("$r" -eq 'OK'); Input = '' }
    }

    $dlg.Title = $Title
    $d.TxtMessage.Text = $Text
    if ($Heading) { $d.TxtHeading.Text = $Heading; $d.TxtHeading.Visibility = 'Visible' }

    # Icone : pastille de couleur + symbole (pas de son ni d'image externe)
    $iconSpec = @{
        Information = @('LAccent', 'i'); Question = @('LAccent', '?')
        Warning     = @('LAmberText', '!'); Error = @('LError', 'X')
    }
    if ($Icon -eq 'None') { $d.IconHost.Visibility = 'Collapsed' }
    else {
        $d.IconDisc.SetResourceReference([System.Windows.Shapes.Shape]::FillProperty, $iconSpec[$Icon][0])
        $d.IconGlyph.Text = $iconSpec[$Icon][1]
    }

    $d.BtnConfirm.Content = $ConfirmLabel
    if ($CancelLabel) { $d.BtnCancel.Content = $CancelLabel }
    else { $d.BtnCancel.Visibility = 'Collapsed' }

    if ($Destructive -and $CancelLabel) {
        $d.BtnConfirm.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'LDangerButton')
        $d.BtnCancel.IsDefault = $true
        $d.BtnCancel.IsCancel  = $true
        $focus = $d.BtnCancel
    }
    else {
        $d.BtnConfirm.IsDefault = $true
        if ($CancelLabel) { $d.BtnCancel.IsCancel = $true } else { $d.BtnConfirm.IsCancel = $true }
        $focus = $d.BtnConfirm
    }

    if ($WithInput) {
        $d.TxtInput.Visibility = 'Visible'
        $d.TxtInput.Text = $InputDefault
        $d.TxtInput.SelectAll()
        $focus = $d.TxtInput
    }
    if ($Details) {
        $d.ExpDetails.Header = Get-ToolkitText 'UI_Details' 'Details'
        $d.TxtDetails.Text = $Details
        $d.ExpDetails.Visibility = 'Visible'
    }

    $d.BtnConfirm.Add_Click({ $dlg.DialogResult = $true })
    $d.BtnCancel.Add_Click({ $dlg.DialogResult = $false })
    $dlg.Add_ContentRendered({ [void]$focus.Focus() })

    Set-ToolkitDialogOwner -Window $dlg -Owner $Owner
    $ok = ($dlg.ShowDialog() -eq $true)
    # Un seul bouton : fermer la fenetre (Echap, croix) vaut "OK"
    if (-not $CancelLabel) { $ok = $true }
    return @{ Confirmed = $ok; Input = "$($d.TxtInput.Text)".Trim() }
}

function Show-ToolkitMessage {
    <#
    .SYNOPSIS
        Message ou question (compatible avec l'ancienne MessageBox).
    .OUTPUTS
        'OK' | 'Cancel' | 'Yes' | 'No' (meme texte que l'ancienne MessageBox).
    .PARAMETER ConfirmLabel / CancelLabel
        Libelles explicites (recommande). A defaut : OK / Annuler / Oui / Non.
    #>
    param(
        [Parameter(Mandatory)] [string]$Text,
        [string]$Title = 'Milestone XTool',
        [ValidateSet('OK', 'OKCancel', 'YesNo')] [string]$Buttons = 'OK',
        [ValidateSet('None', 'Information', 'Warning', 'Error', 'Question')] [string]$Icon = 'Information',
        [string]$ConfirmLabel,
        [string]$CancelLabel,
        [switch]$Destructive,
        [string]$Details,
        [System.Windows.Window]$Owner
    )
    $yes = 'OK'; $no = 'Cancel'
    switch ($Buttons) {
        'YesNo' {
            $yes = 'Yes'; $no = 'No'
            if (-not $ConfirmLabel) { $ConfirmLabel = Get-ToolkitText 'UI_Yes' 'Yes' }
            if (-not $CancelLabel)  { $CancelLabel  = Get-ToolkitText 'UI_No' 'No' }
        }
        'OKCancel' {
            if (-not $ConfirmLabel) { $ConfirmLabel = Get-ToolkitText 'UI_Ok' 'OK' }
            if (-not $CancelLabel)  { $CancelLabel  = Get-ToolkitText 'UI_Cancel' 'Cancel' }
        }
        default { $CancelLabel = $null }
    }
    $r = Show-ToolkitDialog -Text $Text -Title $Title -Icon $Icon -ConfirmLabel $ConfirmLabel -CancelLabel $CancelLabel `
        -Destructive:$Destructive -Details $Details -Owner $Owner
    if ($r.Confirmed) { return $yes }
    return $no
}

function Show-ToolkitError {
    <#
    .SYNOPSIS
        Erreur montree a l'utilisateur : une phrase simple et traduite, le message
        technique brut replie sous "Voir les details" (utile au support, sans effrayer).
    #>
    param(
        [Parameter(Mandatory)] [string]$Message,
        [string]$Details,
        [string]$Title = 'Milestone XTool',
        [System.Windows.Window]$Owner
    )
    Show-ToolkitDialog -Text $Message -Title $Title -Icon Error -Details $Details -Owner $Owner `
        -ConfirmLabel (Get-ToolkitText 'UI_Close' 'Close') | Out-Null
}

function Read-ToolkitInput {
    <#
    .SYNOPSIS
        Demande un texte a l'utilisateur. Retourne $null si annule ou vide.
    #>
    param(
        [Parameter(Mandatory)] [string]$Prompt,
        [string]$Title = 'Milestone XTool',
        [string]$Default = '',
        [string]$ConfirmLabel,
        [string]$CancelLabel,
        [System.Windows.Window]$Owner
    )
    if (-not $ConfirmLabel) { $ConfirmLabel = Get-ToolkitText 'UI_Ok' 'OK' }
    if (-not $CancelLabel)  { $CancelLabel  = Get-ToolkitText 'UI_Cancel' 'Cancel' }
    $r = Show-ToolkitDialog -Text $Prompt -Title $Title -Icon None -WithInput -InputDefault $Default `
        -ConfirmLabel $ConfirmLabel -CancelLabel $CancelLabel -Owner $Owner
    if (-not $r.Confirmed -or [string]::IsNullOrWhiteSpace($r.Input)) { return $null }
    return $r.Input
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
        [Parameter(Mandatory)] [string]$Message,
        # Libelle du bouton de confirmation, ex. "Creer les 12 groupes" (sinon "Modifier le serveur")
        [string]$ConfirmLabel
    )
    if ($Config.simulationMode) { return $false }
    if (-not $ConfirmLabel) { $ConfirmLabel = $script:T.SF_BtnConfirm }
    # Destructive : "Annuler" a le focus, Entree ou Echap n'ecrivent rien sur le serveur
    $r = Show-ToolkitDialog -Text $Message -Title $script:T.SF_ConfirmTitle -Icon Warning -Destructive `
        -ConfirmLabel $ConfirmLabel -CancelLabel $script:T.UI_Cancel
    if (-not $r.Confirmed) { throw [System.OperationCanceledException]::new($script:T.SF_UserCancelled) }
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
        IMPORTANT : [void] devant Invoke. Cette methode .NET renvoie $null, que PowerShell
        ecrirait dans la sortie de la fonction appelante (v5.4.2 : une "erreur" fantome
        faisait charger les modules du PC au premier lancement).
    #>
    [void][System.Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke(
        [System.Windows.Threading.DispatcherPriority]::Background, [Action]{})
}

function Invoke-ToolkitTaskbarFlash {
    <#
    .SYNOPSIS
        Fait clignoter le bouton de la fenetre dans la barre des taches quand une tache
        se termine alors que l'utilisateur travaille dans une autre application.
        Sans effet si la fenetre est deja active. Ne leve jamais d'exception.
    #>
    param([System.Windows.Window]$Window)
    try {
        if (-not $Window -or $Window.IsActive) { return }
        if (-not ('MilestoneXTool.TaskbarFlash' -as [type])) {
            Add-Type -Namespace 'MilestoneXTool' -Name 'TaskbarFlash' -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }
[DllImport("user32.dll")] public static extern bool FlashWindowEx(ref FLASHWINFO pwfi);
public static void Flash(IntPtr hwnd) {
    FLASHWINFO f = new FLASHWINFO();
    f.cbSize = (uint)Marshal.SizeOf(typeof(FLASHWINFO));
    f.hwnd = hwnd;
    f.dwFlags = 3 | 12;   // FLASHW_ALL | FLASHW_TIMERNOFG : clignote jusqu'au retour sur la fenetre
    f.uCount = 5;
    f.dwTimeout = 0;
    FlashWindowEx(ref f);
}
'@ -ErrorAction Stop
        }
        $hwnd = [System.Windows.Interop.WindowInteropHelper]::new($Window).Handle
        if ($hwnd -ne [IntPtr]::Zero) { [MilestoneXTool.TaskbarFlash]::Flash($hwnd) }
    }
    catch { Write-Verbose "Clignotement de la barre des taches impossible : $_" }
}

function Get-SafeWindowPlacement {
    <#
    .SYNOPSIS
        Calcule ou replacer la fenetre principale a partir de la position memorisee.
        Fonction pure (testee) : les zones d'ecran sont fournies par l'appelant.
    .DESCRIPTION
        La position memorisee peut etre hors de l'ecran (second ecran debranche,
        resolution changee, zoom Windows modifie). On verifie que la barre de titre
        tombe sur un ecran ; sinon la fenetre est centree sur le premier ecran.
        La taille est toujours ramenee a la zone utile de l'ecran choisi.
    .PARAMETER Saved
        @{ left; top; width; height; maximized } (parametre 'window' des reglages).
    .PARAMETER WorkAreas
        Zones utiles des ecrans : objets avec Left, Top, Width, Height (ecran principal en premier).
    .OUTPUTS
        @{ Left; Top; Width; Height; Maximized } ou $null (rien de memorise, ou aucun ecran).
    #>
    param(
        [System.Collections.IDictionary]$Saved,
        [object[]]$WorkAreas
    )
    $areas = @($WorkAreas | Where-Object { $_ -and $_.Width -gt 0 -and $_.Height -gt 0 })
    if (-not $Saved -or $areas.Count -eq 0) { return $null }
    $w = [double]$Saved.width; $h = [double]$Saved.height
    if ($w -le 0 -or $h -le 0) { return $null }
    $left = [double]$Saved.left; $top = [double]$Saved.top

    # Ecran contenant une partie "saisissable" de la barre de titre (120 x 30 px)
    $target = $null
    foreach ($a in $areas) {
        $ix = [Math]::Min($left + $w, $a.Left + $a.Width) - [Math]::Max($left, $a.Left)
        $iy = [Math]::Min($top + 30, $a.Top + $a.Height) - [Math]::Max($top, $a.Top)
        if ($ix -ge 120 -and $iy -ge 30) { $target = $a; break }
    }
    $offScreen = ($null -eq $target)
    if ($offScreen) { $target = $areas[0] }

    $w = [Math]::Min($w, [double]$target.Width)
    $h = [Math]::Min($h, [double]$target.Height)
    if ($offScreen) {
        $left = $target.Left + ($target.Width - $w) / 2
        $top  = $target.Top + ($target.Height - $h) / 2
    }
    else {
        # Entierement visible : on rentre ce qui depasse
        $left = [Math]::Max([double]$target.Left, [Math]::Min($left, $target.Left + $target.Width - $w))
        $top  = [Math]::Max([double]$target.Top, [Math]::Min($top, $target.Top + $target.Height - $h))
    }
    return @{ Left = $left; Top = $top; Width = $w; Height = $h; Maximized = [bool]$Saved.maximized }
}

function Get-ToolkitScreenWorkAreas {
    <#
    .SYNOPSIS
        Zones utiles de tous les ecrans, en unites WPF (ecran principal en premier).
        Les coordonnees Windows Forms sont en pixels : on les divise par l'echelle
        d'affichage (125 % = 1.25) pour obtenir les memes unites que Window.Left/Top.
    #>
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
    $screens = @([System.Windows.Forms.Screen]::AllScreens | Sort-Object { -not $_.Primary })
    $primaryPx = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width
    $scale = if ($primaryPx -gt 0) { $primaryPx / [System.Windows.SystemParameters]::PrimaryScreenWidth } else { 1 }
    if ($scale -le 0) { $scale = 1 }
    foreach ($s in $screens) {
        $r = $s.WorkingArea
        [pscustomobject]@{ Left = $r.X / $scale; Top = $r.Y / $scale; Width = $r.Width / $scale; Height = $r.Height / $scale }
    }
}

<#
.SYNOPSIS
    Lit les dossiers camera existants (groupes de cameras, imbriques) et exporte la
    liste des cameras qu'ils contiennent. LECTURE SEULE : rien n'est ecrit sur le serveur.
.DESCRIPTION
    1. Lecture de l'arborescence des groupes de cameras (Get-VmsDeviceGroup) et de leurs
       membres (Get-VmsDeviceGroupMember, cameras desactivees comprises).
    2. Fenetre de choix : dossiers a cocher, option "Inclure les sous-dossiers".
    3. Modele, IP et serveur d'enregistrement via le materiel (lecture legere, comme
       "Groupes par modele" : pas de Get-VmsCameraReport, beaucoup trop lourd ici).
    4. Export CSV (+ Excel : une feuille par dossier de premier niveau et "Toutes").
    Une camera presente dans plusieurs dossiers apparait une fois par dossier.
#>

# Separateur affiche entre les niveaux du chemin ("Site A / Batiment 1")
$script:CameraGroupPathSeparator = ' / '

# ------------------------------------------------------------------
# FONCTIONS PURES (testees dans tests/CameraGroupContent.Tests.ps1)
# ------------------------------------------------------------------

function Get-CameraGroupNodeCameraIds {
    <#
    .SYNOPSIS
        Pure : identifiants DISTINCTS des cameras d'un dossier (et de ses sous-dossiers
        avec -IncludeSubgroups). Une camera rangee a deux niveaux ne compte qu'une fois.
    #>
    param([Parameter(Mandatory)] $Node, [switch]$IncludeSubgroups)
    $ids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $pending = [System.Collections.Generic.Stack[object]]::new()
    $pending.Push($Node)
    while ($pending.Count -gt 0) {
        $n = $pending.Pop()
        foreach ($cam in @($n.Members)) { if ($cam) { [void]$ids.Add("$($cam.Id)") } }
        if ($IncludeSubgroups) { foreach ($c in @($n.Children)) { if ($c) { $pending.Push($c) } } }
    }
    return , $ids
}

function Read-CameraGroupTree {
    <#
    .SYNOPSIS
        Construit l'arborescence des dossiers camera. Les acces au serveur passent par
        deux blocs de code (remplaces par des faux dans les tests) :
          GetChildren { param($Parent) }  -> sous-groupes ($null = dossiers de premier niveau)
          GetMembers  { param($Group) }   -> cameras du groupe
    .DESCRIPTION
        Sortie : les noeuds racines. Chaque noeud : Key (unique), Name, Path ("A / B"),
        Depth, TopKey/TopName (dossier de premier niveau), Group (objet Milestone),
        Members, Children, DirectCount, TotalCount (avec sous-dossiers), Error.
        Un dossier illisible n'arrete pas la lecture : son erreur est notee (Error).
        La lecture des dossiers de premier niveau, elle, doit reussir (sinon exception).
    #>
    param(
        [Parameter(Mandatory)] [scriptblock]$GetChildren,
        [Parameter(Mandatory)] [scriptblock]$GetMembers,
        [scriptblock]$Cancel = { $false },
        [scriptblock]$ReportProgress = {},
        [string]$Separator = $script:CameraGroupPathSeparator,
        # Garde-fou contre une boucle (arborescence anormale)
        [int]$MaxDepth = 64
    )
    if (-not $Separator) { $Separator = ' / ' }
    $state = @{ Next = 0 }
    $all = [System.Collections.Generic.List[object]]::new()

    function New-CgNode([object]$Group, [object]$Parent) {
        $state.Next++
        $name = "$($Group.Name)"
        $node = [pscustomobject]@{
            Key         = "g$($state.Next)"
            Name        = $name
            Path        = if ($Parent) { $Parent.Path + $Separator + $name } else { $name }
            Depth       = if ($Parent) { $Parent.Depth + 1 } else { 0 }
            TopKey      = if ($Parent) { $Parent.TopKey } else { "g$($state.Next)" }
            TopName     = if ($Parent) { $Parent.TopName } else { $name }
            Group       = $Group
            Members     = @()
            Children    = [System.Collections.Generic.List[object]]::new()
            DirectCount = 0
            TotalCount  = 0
            Error       = ''
        }
        try { $node.Members = @(& $GetMembers $Group | Where-Object { $null -ne $_ }) }
        catch { $node.Error = "$($_.Exception.Message)" }
        $all.Add($node)
        return $node
    }

    function Add-CgChildren([object]$ParentNode) {
        if ($ParentNode.Depth -ge $MaxDepth -or (& $Cancel)) { return }
        try { $groups = @(& $GetChildren $ParentNode.Group | Where-Object { $null -ne $_ }) }
        catch {
            if (-not $ParentNode.Error) { $ParentNode.Error = "$($_.Exception.Message)" }
            return
        }
        # Ordre alphabetique, comme dans le Management Client
        foreach ($g in @($groups | Sort-Object -Property { "$($_.Name)" })) {
            $child = New-CgNode $g $ParentNode
            $ParentNode.Children.Add($child)
            Add-CgChildren $child
        }
    }

    $roots = [System.Collections.Generic.List[object]]::new()
    $topGroups = @(& $GetChildren $null | Where-Object { $null -ne $_ } | Sort-Object -Property { "$($_.Name)" })
    $i = 0
    foreach ($g in $topGroups) {
        if (& $Cancel) { break }
        $i++
        $root = New-CgNode $g $null
        $roots.Add($root)
        Add-CgChildren $root
        & $ReportProgress $i $topGroups.Count
    }

    foreach ($n in $all) {
        $n.DirectCount = (Get-CameraGroupNodeCameraIds -Node $n).Count
        $n.TotalCount  = (Get-CameraGroupNodeCameraIds -Node $n -IncludeSubgroups).Count
    }
    return $roots.ToArray()
}

function Get-CameraGroupFlatList {
    # Pure : tous les noeuds, dans l'ordre d'affichage (parent puis ses enfants)
    param([object[]]$Roots = @())
    $list = [System.Collections.Generic.List[object]]::new()
    $pending = [System.Collections.Generic.Stack[object]]::new()
    for ($i = $Roots.Count - 1; $i -ge 0; $i--) { if ($Roots[$i]) { $pending.Push($Roots[$i]) } }
    while ($pending.Count -gt 0) {
        $n = $pending.Pop()
        $list.Add($n)
        $kids = @($n.Children)
        for ($i = $kids.Count - 1; $i -ge 0; $i--) { if ($kids[$i]) { $pending.Push($kids[$i]) } }
    }
    return $list.ToArray()
}

function Resolve-CameraGroupExportList {
    <#
    .SYNOPSIS
        Pure : dossiers a exporter, dans l'ordre d'affichage et sans doublon.
        Avec -IncludeSubgroups, un dossier coche entraine tous ses sous-dossiers
        (chaque camera garde le chemin du dossier ou elle est rangee).
    #>
    param([object[]]$Roots = @(), [string[]]$SelectedKeys = @(), [switch]$IncludeSubgroups)
    $selected = [System.Collections.Generic.HashSet[string]]::new([string[]]@($SelectedKeys | Where-Object { $_ }))
    $taken = [System.Collections.Generic.HashSet[string]]::new()
    $result = [System.Collections.Generic.List[object]]::new()
    # Pile de paires (noeud, herite de la selection du parent)
    $pending = [System.Collections.Generic.Stack[object]]::new()
    for ($i = $Roots.Count - 1; $i -ge 0; $i--) { if ($Roots[$i]) { $pending.Push(@($Roots[$i], $false)) } }
    while ($pending.Count -gt 0) {
        $pair = $pending.Pop()
        $n = $pair[0]
        $take = $selected.Contains("$($n.Key)") -or [bool]$pair[1]
        if ($take -and $taken.Add("$($n.Key)")) { $result.Add($n) }
        $kids = @($n.Children)
        for ($i = $kids.Count - 1; $i -ge 0; $i--) {
            if ($kids[$i]) { $pending.Push(@($kids[$i], ($take -and [bool]$IncludeSubgroups))) }
        }
    }
    return $result.ToArray()
}

function Test-CameraGroupNodeMatch {
    # Pure : $true si le chemin du dossier, ou celui d'un de ses sous-dossiers, contient le texte
    param([Parameter(Mandatory)] $Node, [AllowEmptyString()] [string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $true }
    $t = $Text.Trim()
    foreach ($n in @(Get-CameraGroupFlatList -Roots @($Node))) {
        if ("$($n.Name)".IndexOf($t, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    }
    return $false
}

function Format-CameraGroupNodeLabel {
    # Pure : "Nom (12)" ou, s'il y a des sous-dossiers, "Nom (12, 40 avec les sous-dossiers)"
    param([Parameter(Mandatory)] $Node)
    if (@($Node.Children).Count -gt 0) {
        return ($script:T.CG_NodeLabelSub -f $Node.Name, $Node.DirectCount, $Node.TotalCount)
    }
    return ($script:T.CG_NodeLabel -f $Node.Name, $Node.DirectCount)
}

function Get-HardwareIpAddress {
    # Pure : adresse IPv4 extraite de l'adresse du materiel (http://10.0.0.5:80/), sinon nom d'hote
    param([AllowEmptyString()] [AllowNull()] [string]$Address)
    if ([string]::IsNullOrWhiteSpace($Address)) { return '' }
    if ($Address -match '([0-9]{1,3}(?:\.[0-9]{1,3}){3})') { return $Matches[1] }
    $uri = $null
    if ([System.Uri]::TryCreate($Address, [System.UriKind]::Absolute, [ref]$uri) -and $uri.Host) { return $uri.Host }
    return $Address
}

function New-CameraHardwareMap {
    <#
    .SYNOPSIS
        Pure : chemin du materiel -> Model, Ip, Recorder. Une camera retrouve son
        materiel par camera.ParentItemPath = materiel.Path, et le materiel son serveur
        par materiel.ParentItemPath = serveur.Path.
    #>
    param([object[]]$Hardware = @(), [object[]]$Recorders = @())
    $rsName = @{}
    foreach ($rs in $Recorders) { if ($rs) { $rsName["$($rs.Path)"] = "$($rs.Name)" } }
    $map = @{}
    foreach ($hw in $Hardware) {
        if (-not $hw) { continue }
        $rec = $rsName["$($hw.ParentItemPath)"]
        $map["$($hw.Path)"] = [pscustomobject]@{
            Model    = "$($hw.Model)"
            Ip       = Get-HardwareIpAddress -Address "$($hw.Address)"
            Recorder = if ($rec) { $rec } else { '' }
        }
    }
    return $map
}

function New-CameraGroupContentRow {
    # Pure : une ligne du rapport (en-tetes traduits, dans l'ordre des colonnes)
    param([string]$Path, [Parameter(Mandatory)] $Camera, $Hardware)
    $enabledProp = $Camera.PSObject.Properties['Enabled']
    $enabled = if (-not $enabledProp) { '' } elseif ([bool]$enabledProp.Value) { $script:T.CG_Yes } else { $script:T.CG_No }
    $row = [ordered]@{}
    $row[$script:T.CG_ColPath]     = $Path
    $row[$script:T.CG_ColCamera]   = "$($Camera.Name)"
    $row[$script:T.CG_ColEnabled]  = $enabled
    $row[$script:T.CG_ColModel]    = if ($Hardware) { "$($Hardware.Model)" } else { '' }
    $row[$script:T.CG_ColIp]       = if ($Hardware) { "$($Hardware.Ip)" } else { '' }
    $row[$script:T.CG_ColRecorder] = if ($Hardware) { "$($Hardware.Recorder)" } else { '' }
    $row[$script:T.CG_ColId]       = "$($Camera.Id)"
    return [pscustomobject]$row
}

function New-CameraGroupContentReport {
    <#
    .SYNOPSIS
        Pure : lignes du rapport (une par camera et par dossier), regroupees aussi par
        dossier de premier niveau (feuilles Excel), et compteurs.
    .OUTPUTS
        Rows, Sheets (ordonne : TopKey -> @{ Name; Rows }), DistinctCount (cameras
        distinctes), MultiGroupCount (cameras dans plusieurs dossiers),
        MissingHardwareCount (cameras dont le materiel est introuvable).
    #>
    param([object[]]$Nodes = @(), [hashtable]$HardwareMap = @{})
    $rows   = [System.Collections.Generic.List[object]]::new()
    $sheets = [ordered]@{}
    $perCam = @{}
    $noHw   = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($n in $Nodes) {
        if (-not $n) { continue }
        foreach ($cam in @($n.Members)) {
            if (-not $cam) { continue }
            $id = "$($cam.Id)"
            $hw = $HardwareMap["$($cam.ParentItemPath)"]
            $row = New-CameraGroupContentRow -Path $n.Path -Camera $cam -Hardware $hw
            $rows.Add($row)
            if (-not $sheets.Contains("$($n.TopKey)")) {
                $sheets["$($n.TopKey)"] = @{ Name = "$($n.TopName)"; Rows = [System.Collections.Generic.List[object]]::new() }
            }
            $sheets["$($n.TopKey)"].Rows.Add($row)
            $perCam[$id] = 1 + [int]$perCam[$id]
            if (-not $hw) { [void]$noHw.Add($id) }
        }
    }
    return [pscustomobject]@{
        Rows                 = $rows.ToArray()
        Sheets               = $sheets
        DistinctCount        = $perCam.Count
        MultiGroupCount      = @($perCam.Values | Where-Object { $_ -gt 1 }).Count
        MissingHardwareCount = $noHw.Count
    }
}

function Get-ExcelSheetName {
    <#
    .SYNOPSIS
        Pure : nom de feuille Excel valide et unique (31 caracteres maximum, sans
        [ ] : * ? / \, insensible a la casse). Ajoute " (2)", " (3)"... si deja pris.
    #>
    param(
        [AllowEmptyString()] [AllowNull()] [string]$Name,
        [System.Collections.Generic.HashSet[string]]$Used,
        [string]$Fallback = 'Feuille'
    )
    $n = ("$Name" -replace '[\[\]:\*\?/\\]', '_').Trim().Trim("'").Trim()
    if (-not $n) { $n = $Fallback }
    if ($n.Length -gt 31) { $n = $n.Substring(0, 31).TrimEnd() }
    $candidate = $n
    $i = 2
    while ($Used -and $Used.Contains($candidate)) {
        $suffix = " ($i)"
        $base = if ($n.Length + $suffix.Length -gt 31) { $n.Substring(0, 31 - $suffix.Length).TrimEnd() } else { $n }
        $candidate = "$base$suffix"
        $i++
    }
    if ($Used) { [void]$Used.Add($candidate) }
    return $candidate
}

function Get-CameraGroupExcelSheets {
    # Pure : feuilles a ecrire ("Toutes" d'abord, puis un dossier de premier niveau par feuille)
    param([Parameter(Mandatory)] $Report, [string]$AllName = 'Toutes', [string]$Fallback = 'Feuille')
    $used = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $list = [System.Collections.Generic.List[object]]::new()
    $list.Add(@{ Name = (Get-ExcelSheetName -Name $AllName -Used $used -Fallback $Fallback); Rows = @($Report.Rows) })
    foreach ($key in $Report.Sheets.Keys) {
        $s = $Report.Sheets[$key]
        if ($s.Rows.Count -eq 0) { continue }
        $list.Add(@{ Name = (Get-ExcelSheetName -Name $s.Name -Used $used -Fallback $Fallback); Rows = $s.Rows.ToArray() })
    }
    return $list.ToArray()
}

# ------------------------------------------------------------------
# FENETRE DE CHOIX DES DOSSIERS
# ------------------------------------------------------------------

function Show-CameraGroupSelector {
    <#
    .SYNOPSIS
        Fenetre claire (styles L* du theme) : arborescence des dossiers a cocher.
        Retourne @{ Keys = [string[]]; IncludeSubgroups = [bool] } ou $null (annule).
    #>
    param([Parameter(Mandatory)] [object[]]$Roots)

    # Textes proteges pour le XAML (un & ou un guillemet casserait le chargement)
    $t = @{}
    foreach ($k in @('CG_DialogTitle', 'CG_DialogIntro', 'CG_Search', 'CG_ChkSubfolders', 'CG_SubfoldersHint',
                     'EH_BtnSelectAll', 'EH_BtnDeselAll', 'CG_BtnExport', 'UI_Cancel')) {
        $t[$k] = ConvertTo-XamlText $script:T[$k]
    }

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$($t.CG_DialogTitle)"
        Width="640" Height="640" MinWidth="480" MinHeight="420" ShowInTaskbar="False"
        WindowStartupLocation="CenterOwner"
        Background="{DynamicResource LContent}" Foreground="{DynamicResource LText}"
        FontFamily="Segoe UI Variable, Segoe UI" FontSize="14">
    <DockPanel>
        <Border DockPanel.Dock="Bottom" Background="{DynamicResource LFooter}" BorderBrush="{DynamicResource LBorder}"
                BorderThickness="0,1,0,0" Padding="20,12">
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="BtnExport" Content="$($t.CG_BtnExport)" IsDefault="True" MinWidth="110"
                        Style="{DynamicResource LPrimaryButton}" MinHeight="36" Margin="0,0,8,0"/>
                <Button x:Name="BtnCancel" Content="$($t.UI_Cancel)" IsCancel="True" MinWidth="110"
                        Style="{DynamicResource LSecondaryButton}" MinHeight="36"/>
            </StackPanel>
        </Border>
        <DockPanel Margin="20,16,20,16">
            <TextBlock DockPanel.Dock="Top" Text="$($t.CG_DialogIntro)" TextWrapping="Wrap" Margin="0,0,0,10"/>
            <StackPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                <TextBlock x:Name="LblSearch" Text="$($t.CG_Search)" Style="{DynamicResource LFieldLabel}"/>
                <TextBox x:Name="TxtSearch" Style="{DynamicResource LTextBox}"
                         AutomationProperties.LabeledBy="{Binding ElementName=LblSearch}"/>
            </StackPanel>
            <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                    <Button x:Name="BtnSelectAll" Content="$($t.EH_BtnSelectAll)" Style="{DynamicResource LLinkButton}"
                            VerticalAlignment="Center" Margin="0,0,14,0"/>
                    <Button x:Name="BtnDeselectAll" Content="$($t.EH_BtnDeselAll)" Style="{DynamicResource LLinkButton}"
                            VerticalAlignment="Center"/>
                </StackPanel>
                <CheckBox x:Name="ChkSubfolders" Content="$($t.CG_ChkSubfolders)" IsChecked="True" VerticalAlignment="Center"/>
            </DockPanel>
            <TextBlock DockPanel.Dock="Top" Text="$($t.CG_SubfoldersHint)" Style="{DynamicResource LHint}" Margin="0,0,0,8"/>
            <Border Style="{DynamicResource LCardBorder}" Padding="6">
                <TreeView x:Name="TreeGroups" BorderThickness="0" Background="Transparent"
                          AutomationProperties.Name="$($t.CG_DialogTitle)"/>
            </Border>
        </DockPanel>
    </DockPanel>
</Window>
"@

    $window = (Import-ToolkitXaml -Xaml $xaml).Window
    # Toujours devant la fenetre principale (aussi depuis le fil d'arriere-plan)
    Set-ToolkitDialogOwner -Window $window

    $tree      = $window.FindName('TreeGroups')
    $txtSearch = $window.FindName('TxtSearch')
    $chkSub    = $window.FindName('ChkSubfolders')
    # Style clair des cases : le theme est fusionne apres le chargement du XAML
    $chkSub.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'LCheckBox')

    $entries = [System.Collections.Generic.List[object]]::new()

    function Add-CgTreeItem($Collection, $Node) {
        $chk = [System.Windows.Controls.CheckBox]::new()
        $chk.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'LCheckBox')
        $chk.Margin = [System.Windows.Thickness]::new(0, 2, 0, 2)
        # TextBlock et non texte brut : un "_" dans un nom de dossier serait pris pour un raccourci clavier
        $label = [System.Windows.Controls.TextBlock]::new()
        $label.Text = Format-CameraGroupNodeLabel -Node $Node
        $chk.Content = $label
        $chk.Tag = $Node.Key
        [System.Windows.Automation.AutomationProperties]::SetName($chk, $Node.Path)
        $item = [System.Windows.Controls.TreeViewItem]::new()
        $item.Header = $chk
        $item.Tag = $Node
        $item.IsExpanded = ($Node.Depth -eq 0)
        [void]$Collection.Add($item)
        $entries.Add([pscustomobject]@{ Item = $item; Check = $chk; Node = $Node })
        foreach ($child in $Node.Children) { Add-CgTreeItem $item.Items $child }
    }
    foreach ($root in $Roots) { Add-CgTreeItem $tree.Items $root }

    # Filtre : un dossier reste visible s'il correspond, ou si un sous-dossier correspond
    $txtSearch.Add_TextChanged({
        $text = $txtSearch.Text
        foreach ($e in $entries) {
            $match = Test-CameraGroupNodeMatch -Node $e.Node -Text $text
            $e.Item.Visibility = if ($match) { 'Visible' } else { 'Collapsed' }
            if (-not [string]::IsNullOrWhiteSpace($text) -and $match) { $e.Item.IsExpanded = $true }
        }
    })

    # Tout cocher / decocher : seulement les dossiers visibles (respecte la recherche)
    $window.FindName('BtnSelectAll').Add_Click({
        foreach ($e in $entries) { if ($e.Item.Visibility -eq 'Visible') { $e.Check.IsChecked = $true } }
    })
    $window.FindName('BtnDeselectAll').Add_Click({
        foreach ($e in $entries) { if ($e.Item.Visibility -eq 'Visible') { $e.Check.IsChecked = $false } }
    })

    $window.FindName('BtnExport').Add_Click({
        $keys = @($entries | Where-Object { $_.Check.IsChecked -eq $true } | ForEach-Object { "$($_.Node.Key)" })
        if ($keys.Count -eq 0) {
            Show-ToolkitMessage -Text $script:T.CG_NoSelection -Title $script:T.CG_NoSelectionTitle -Icon Warning -Owner $window | Out-Null
            return
        }
        $window.Tag = @{ Keys = [string[]]$keys; IncludeSubgroups = ($chkSub.IsChecked -eq $true) }
        $window.DialogResult = $true
    })

    [void]$txtSearch.Focus()
    if ($window.ShowDialog() -eq $true) { return $window.Tag }
    return $null
}

# ------------------------------------------------------------------
# LECTURES SERVEUR ET EXPORT
# ------------------------------------------------------------------

function Get-CameraGroupHardwareMap {
    <#
    .SYNOPSIS
        Materiel de chaque serveur d'enregistrement (actif et desactive) -> carte
        modele / IP / serveur. Lecture seule : un serveur illisible est signale et
        ses cameras gardent des colonnes vides (le rapport reste utile).
    #>
    param([scriptblock]$Log, [scriptblock]$Cancel = { $false }, [scriptblock]$ReportProgress = {})
    try {
        $recorders = @(Measure-VmsCall 'Dossiers cameras / Get-VmsRecordingServer' { Get-VmsRecordingServer -ErrorAction Stop })
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Dossiers cameras / serveurs d enregistrement' -Level 'WARN'
        & $Log ($script:T.CG_LogHardwareError -f $_.Exception.Message)
        return @{}
    }
    $hardware = [System.Collections.Generic.List[object]]::new()
    $i = 0
    foreach ($rs in $recorders) {
        if (& $Cancel) { break }
        $i++
        try {
            foreach ($hw in @(Measure-VmsCall "Dossiers cameras / Get-VmsHardware ($($rs.Name))" { Get-VmsHardwareCompat -RecordingServer $rs -ErrorAction Stop })) {
                $hardware.Add($hw)
            }
        }
        catch {
            Write-ToolkitErrorLog $_ -Context "Dossiers cameras / materiel de $($rs.Name)" -Level 'WARN'
            & $Log ($script:T.CG_LogRecorderError -f $rs.Name, $_.Exception.Message)
        }
        & $ReportProgress $i $recorders.Count
    }
    return (New-CameraHardwareMap -Hardware $hardware.ToArray() -Recorders $recorders)
}

function Get-CameraGroupExcelModulePath {
    # Chemin d'import d'ImportExcel (module charge, sinon installe) ; '' si absent.
    # Pas de telechargement ici : le CSV contient deja toutes les donnees.
    $p = Get-ToolkitImportExcelPath
    if ($p) { return $p }
    return ''
}

function Export-CameraGroupContentExcel {
    <#
    .SYNOPSIS
        Ecrit le classeur dans un processus PowerShell separe : Export-Excel dans le
        processus WPF + MilestonePSTools provoque des erreurs EPPlus (voir
        Export-HardwareReport). Retourne $true si le fichier a ete cree.
    #>
    param([Parameter(Mandatory)] [object[]]$Sheets, [Parameter(Mandatory)] [string]$Path,
          [Parameter(Mandatory)] [string]$ModulePath, [scriptblock]$Log)
    $workDir = New-ToolkitTempFolder
    try {
        $json = Join-Path $workDir 'groupes-data.json'
        $ps1  = Join-Path $workDir 'groupes-excel.ps1'
        $payload = @{
            XlsxPath = $Path
            ImExPath = $ModulePath
            Sheets   = @($Sheets | ForEach-Object { @{ Name = $_.Name; Rows = @($_.Rows) } })
        }
        $payload | ConvertTo-Json -Depth 5 | Set-Content -Path $json -Encoding UTF8
        $spScript = @'
param([string]$J)
$ErrorActionPreference = 'Stop'
try {
    $d = Get-Content -LiteralPath $J -Raw -Encoding UTF8 | ConvertFrom-Json
    Import-Module $d.ImExPath -Force
    $pkg = $null
    foreach ($s in @($d.Sheets)) {
        $rows = @($s.Rows)
        if ($rows.Count -eq 0) { continue }
        if ($null -eq $pkg) {
            $pkg = $rows | Export-Excel -Path $d.XlsxPath -WorksheetName $s.Name -AutoSize -AutoFilter -BoldTopRow -FreezeTopRow -PassThru
        } else {
            $pkg = $rows | Export-Excel -ExcelPackage $pkg -WorksheetName $s.Name -AutoSize -AutoFilter -BoldTopRow -FreezeTopRow -PassThru
        }
    }
    if ($null -ne $pkg) { $pkg.Save(); $pkg.Dispose() }
    exit 0
}
catch { [Console]::Error.WriteLine("$_"); exit 1 }
'@
        Set-Content -Path $ps1 -Value $spScript -Encoding UTF8
        if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop }
        # Chemins entre guillemets : un %TEMP% avec un espace cassait l'appel
        $proc = Start-Process -FilePath 'powershell.exe' `
            -ArgumentList '-ExecutionPolicy', 'Bypass', '-NonInteractive', '-NoProfile', '-File', "`"$ps1`"", "`"$json`"" `
            -Wait -PassThru -WindowStyle Hidden
        if ($proc.ExitCode -ne 0) {
            & $Log ($script:T.CG_LogExcelError -f "code $($proc.ExitCode)")
            return $false
        }
        return (Test-Path -LiteralPath $Path)
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Dossiers cameras / export Excel' -Level 'WARN'
        & $Log ($script:T.CG_LogExcelError -f $_.Exception.Message)
        return $false
    }
    finally { [void](Remove-ToolkitTempFolder -Path $workDir) }
}

function Get-CameraGroupContent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {}
    )

    $cgTotalWatch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        Invoke-CameraGroupContentCore -Config $Config -Log $Log -Cancel $Cancel -ReportProgress $ReportProgress
    }
    finally {
        Write-ActivityLog ("Dossiers cameras : duree totale {0:N1} s" -f $cgTotalWatch.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
}

function Invoke-CameraGroupContentCore {
    param(
        [hashtable]$Config,
        [scriptblock]$Log,
        [scriptblock]$Cancel,
        [scriptblock]$ReportProgress
    )

    # 1. Arborescence des dossiers et leurs cameras (desactivees comprises)
    & $Log $script:T.CG_LogReading
    # Pas de Clear-VmsCache automatique (il viderait le cache des autres actions) : on le signale
    Write-ActivityLog 'Dossiers cameras : lecture via le cache MilestonePSTools ; un dossier modifie dans le Management Client pendant la session peut ne pas apparaitre (reconnexion ou Clear-VmsCache)' -Level 'DEBUG'
    try {
        $roots = @(Measure-VmsCall 'Dossiers cameras / arborescence et membres' {
            Read-CameraGroupTree -Cancel $Cancel -ReportProgress $ReportProgress -GetChildren {
                param($Parent)
                if ($null -eq $Parent) { Get-VmsDeviceGroup -Type Camera -ErrorAction Stop }
                else { Get-VmsDeviceGroup -ParentGroup $Parent -Type Camera -ErrorAction Stop }
            } -GetMembers {
                param($Group)
                # -EnableFilter All (si le module le connait) : cameras desactivees comprises
                $p = Get-VmsEnableFilterAllParameters -Command 'Get-VmsDeviceGroupMember'
                Get-VmsDeviceGroupMember -Group $Group @p -ErrorAction Stop
            }
        })
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Dossiers cameras / lecture' -Level 'WARN'
        & $Log ($script:T.CG_LogReadError -f $_.Exception.Message)
        return
    }
    if (& $Cancel) { & $Log $script:T.CG_LogStopped; return }

    $flat = @(Get-CameraGroupFlatList -Roots $roots)
    if ($flat.Count -eq 0) { & $Log $script:T.CG_LogNoGroup; return }
    & $Log ($script:T.CG_LogTreeRead -f $flat.Count)
    foreach ($n in $flat) {
        if ($n.Error) { & $Log ($script:T.CG_LogGroupError -f $n.Path, $n.Error) }
    }

    # 2. Choix des dossiers
    $choice = Invoke-ToolkitUiRequest -Command 'Show-CameraGroupSelector' -Arguments @{ Roots = $roots }
    if ($null -eq $choice) { & $Log $script:T.CG_LogCancelled; return }
    $nodes = @(Resolve-CameraGroupExportList -Roots $roots -SelectedKeys $choice.Keys -IncludeSubgroups:([bool]$choice.IncludeSubgroups))
    Write-ActivityLog ("Dossiers cameras : {0} dossier(s) coche(s), {1} exporte(s), sous-dossiers {2}" -f `
        @($choice.Keys).Count, $nodes.Count, [bool]$choice.IncludeSubgroups) -Level 'DEBUG'

    # 3. Modele / IP / serveur (lecture legere du materiel)
    & $Log $script:T.CG_LogHardware
    $hwMap = Get-CameraGroupHardwareMap -Log $Log -Cancel $Cancel -ReportProgress $ReportProgress
    if (& $Cancel) { & $Log $script:T.CG_LogStopped; return }

    # 4. Lignes et compteurs
    $report = New-CameraGroupContentReport -Nodes $nodes -HardwareMap $hwMap
    foreach ($row in $report.Rows) {
        Write-ActivityLog ($script:T.CG_LogCameraRow -f $row.($script:T.CG_ColPath), $row.($script:T.CG_ColCamera), $row.($script:T.CG_ColId)) -Level 'DEBUG'
    }
    & $Log ($script:T.CG_LogSummary -f $nodes.Count, $report.Rows.Count, $report.DistinctCount)
    if ($report.MultiGroupCount -gt 0) { & $Log ($script:T.CG_LogMultiGroup -f $report.MultiGroupCount) }
    if ($report.MissingHardwareCount -gt 0 -and $hwMap.Count -gt 0) { & $Log ($script:T.CG_LogNoHardware -f $report.MissingHardwareCount) }
    if ($report.Rows.Count -eq 0) { & $Log $script:T.CG_LogNoCamera; return }

    # 5. Formats choisis (Parametres) : CSV, Excel (une feuille par dossier), puis HTML
    # en dernier : c'est lui que "Ouvrir le resultat" ouvre.
    $formats = Get-ToolkitReportFormats -Config $Config
    if ($formats.Csv) {
        $csvPath = New-OutputFilePath -Directory $Config.outputDirectory `
            -FileName $script:T.CG_CsvFileName -Timestamp:([bool]$Config.timestampFiles)
        try {
            $report.Rows | Export-Csv -Path $csvPath -NoTypeInformation `
                -Encoding $Config.csvEncoding -Delimiter $Config.csvDelimiter
            & $Log ($script:T.CG_LogCsv -f $csvPath)
            Register-ActionOutput -Path $csvPath
        }
        catch { & $Log ($script:T.Err_ExportCsv -f $_) }
    }

    if (& $Cancel) { & $Log $script:T.CG_LogStopped; return }
    $sheets = Get-CameraGroupExcelSheets -Report $report -AllName $script:T.CG_SheetAll -Fallback $script:T.CG_SheetFallback
    if ($formats.Xlsx) {
        $modulePath = Get-CameraGroupExcelModulePath
        if (-not $modulePath) { & $Log $script:T.CG_LogNoExcel }
        else {
            $xlsxPath = New-OutputFilePath -Directory $Config.outputDirectory `
                -FileName $script:T.CG_XlsxFileName -Timestamp:([bool]$Config.timestampFiles)
            $ok = Measure-VmsCall 'Dossiers cameras / classeur Excel' {
                Export-CameraGroupContentExcel -Sheets $sheets -Path $xlsxPath -ModulePath $modulePath -Log $Log
            }
            if ($ok) {
                & $Log ($script:T.CG_LogXlsx -f $xlsxPath)
                Register-ActionOutput -Path $xlsxPath
            }
        }
    }
    if ($formats.Html) {
        # Une section par dossier de premier niveau (la feuille "Toutes" ferait doublon),
        # sauf s'il n'y a qu'un dossier : la liste complete suffit.
        $perFolder = @($sheets | Select-Object -Skip 1)
        $sections = if ($perFolder.Count -gt 1) {
            @($perFolder | ForEach-Object { [pscustomobject]@{ Title = $_.Name; Rows = @($_.Rows); Severity = @(); Note = '' } })
        } else {
            @([pscustomobject]@{ Title = $script:T.Act_GroupContent; Rows = @($report.Rows); Severity = @(); Note = '' })
        }
        $kpis = @(
            [pscustomobject]@{ Label = $script:T.HR_KpiFolders;  Value = "$($nodes.Count)"; Tone = '' }
            [pscustomobject]@{ Label = $script:T.HR_KpiCameras;  Value = "$($report.DistinctCount)"; Tone = '' }
            [pscustomobject]@{ Label = $script:T.HR_KpiMultiGroup; Value = "$($report.MultiGroupCount)"; Tone = $(if ($report.MultiGroupCount) { 'warn' } else { '' }) }
        )
        $htmlFile = [System.IO.Path]::ChangeExtension($script:T.CG_CsvFileName, '.html')
        $formatsHtmlOnly = @{} + $Config
        $formatsHtmlOnly.reportCsv = $false; $formatsHtmlOnly.reportXlsx = $false; $formatsHtmlOnly.reportHtml = $true
        Export-ToolkitReport -Config $formatsHtmlOnly -Title $script:T.Act_GroupContent -FileName $htmlFile `
            -Sections $sections -Kpis $kpis -Log $Log | Out-Null
    }
}


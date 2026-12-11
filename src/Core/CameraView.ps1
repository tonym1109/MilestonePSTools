<#
.SYNOPSIS
    Vue "Cameras" : construit les lignes du tableau et les filtre a partir des donnees
    du tableau de bord (src/Actions/Get-DashboardData.ps1).
.DESCRIPTION
    Fonctions PURES (aucune dependance a WPF ni a Milestone) : testees avec des donnees
    fictives dans tests/CameraView.Tests.ps1. Les champs Model, RecordingServer et
    Address de Cameras sont facultatifs : une ancienne collecte ou un echec partiel
    donne simplement des cellules vides.
#>

function Get-CameraStateKey {
    # Etat affiche : desactivee prime ; sans etat temps reel connu = Unknown
    param($Camera, [hashtable]$StateById)
    if (-not $Camera.Enabled) { return 'Disabled' }
    $key = "$($Camera.Id)".ToLowerInvariant()
    if (-not $StateById.ContainsKey($key)) { return 'Unknown' }
    if ($StateById[$key] -eq 'Responding') { return 'Online' }
    return 'Offline'
}

function Get-CameraViewRows {
    <#
    .SYNOPSIS
        Une ligne par camera : Name, StateKey (Online/Offline/Disabled/Unknown), StateText,
        StateColor, Model, Server, Address, RetentionDays, RetentionText, FirstRecording,
        LastRecording, Id. Triees : hors ligne d'abord, puis par nom.
    .PARAMETER Data
        Objet de Get-DashboardData (Cameras, States, Retention).
    .PARAMETER Strings
        Dictionnaire de langue ($script:T) : cles CV_State*. Facultatif.
    #>
    param(
        [Parameter(Mandatory)] $Data,
        [hashtable]$Strings = @{}
    )
    $stateById = @{}
    foreach ($s in @($Data.States | Where-Object { $_ })) {
        if ($s.Id) { $stateById["$($s.Id)".ToLowerInvariant()] = "$($s.State)" }
    }
    $retById = @{}
    if ($null -ne $Data.Retention) {
        foreach ($r in @($Data.Retention | Where-Object { $_ })) { $retById["$($r.Id)".ToLowerInvariant()] = $r }
    }
    $color = @{ Online = '#0F7B0F'; Offline = '#A4262C'; Disabled = '#5C6370'; Unknown = '#9A5B00' }
    $order = @{ Offline = 0; Unknown = 1; Online = 2; Disabled = 3 }

    $rows = foreach ($cam in @($Data.Cameras | Where-Object { $_ })) {
        $state = Get-CameraStateKey -Camera $cam -StateById $stateById
        $label = $Strings["CV_State$state"]
        if (-not $label) { $label = $state }

        $days = $null; $first = $null; $last = $null
        $r = $retById["$($cam.Id)".ToLowerInvariant()]
        if ($r -and $r.Begin -and $r.End) {
            $first = [datetime]$r.Begin; $last = [datetime]$r.End
            $days = [Math]::Round(($last - $first).TotalDays, 1)
        }
        [pscustomobject]@{
            Id             = "$($cam.Id)"
            Name           = "$($cam.Name)"
            StateKey       = $state
            StateText      = $label
            StateColor     = $color[$state]
            SortRank       = $order[$state]
            Model          = "$($cam.Model)"
            Server         = "$($cam.RecordingServer)"
            Address        = "$($cam.Address)"
            RetentionDays  = $days
            RetentionText  = if ($null -ne $days) { "$days j" } else { '-' }
            FirstRecording = $first
            LastRecording  = $last
        }
    }
    @($rows | Sort-Object SortRank, Name)
}

function Select-CameraViewRows {
    <#
    .SYNOPSIS
        Filtre les lignes : Filter = All / Offline / Disabled ; Text = recherche libre
        (sans casse) dans le nom, le modele, l'adresse IP et le serveur.
    #>
    param(
        [AllowNull()] [object[]]$Rows,
        [ValidateSet('All', 'Offline', 'Disabled')] [string]$Filter = 'All',
        [string]$Text = ''
    )
    $needle = "$Text".Trim()
    @($Rows | Where-Object { $_ } | Where-Object {
        $row = $_   # dans un switch, $_ designerait la valeur testee et non la ligne
        $okState = switch ($Filter) {
            'Offline'  { $row.StateKey -eq 'Offline' }
            'Disabled' { $row.StateKey -eq 'Disabled' }
            default    { $true }
        }
        $okState -and ($needle -eq '' -or
            $row.Name.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $row.Model.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $row.Address.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $row.Server.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    })
}

function Get-CameraViewCounts {
    # Compteurs des pastilles de filtre et du badge de navigation
    param([AllowNull()] [object[]]$Rows)
    $all = @($Rows | Where-Object { $_ })
    [pscustomobject]@{
        All      = $all.Count
        Offline  = @($all | Where-Object StateKey -eq 'Offline').Count
        Disabled = @($all | Where-Object StateKey -eq 'Disabled').Count
    }
}

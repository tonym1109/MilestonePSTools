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
    $sourceById = @{}
    foreach ($s in @($Data.States | Where-Object { $_ })) {
        if (-not $s.Id) { continue }
        $k = "$($s.Id)".ToLowerInvariant()
        $stateById[$k] = "$($s.State)"
        if ($s.PSObject.Properties['Source'] -and $s.Source -eq 'Recorder') { $sourceById[$k] = $s }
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
        # Etat lu sur le serveur d'enregistrement (absente de l'Event Server) : precise
        $src = $sourceById["$($cam.Id)".ToLowerInvariant()]
        $fromRecorder = ($state -in @('Online', 'Offline')) -and $null -ne $src
        $recordingNow = $null
        if ($fromRecorder -and $src.PSObject.Properties['Recording']) { $recordingNow = [bool]$src.Recording }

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
            FromRecorder   = $fromRecorder
            RecordingNow   = $recordingNow
            SortRank       = $order[$state]
            Model          = "$($cam.Model)"
            Server         = "$($cam.RecordingServer)"
            Address        = "$($cam.Address)"
            Mac            = $(if ($cam.PSObject.Properties['Mac']) { "$($cam.Mac)" } else { '' })
            HardwareName   = $(if ($cam.PSObject.Properties['HardwareName']) { "$($cam.HardwareName)" } else { '' })
            HardwareId     = $(if ($cam.PSObject.Properties['HardwareId']) { "$($cam.HardwareId)" } else { '' })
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
        Filtre les lignes : Filter = All (cameras ACTIVES) / Online / Offline / Unknown /
        Disabled / Recorder (etat lu sur le serveur d'enregistrement) ; Text =
        recherche libre (sans casse) dans le nom, le modele, l'adresse IP, la MAC et le serveur.
    #>
    param(
        [AllowNull()] [object[]]$Rows,
        [ValidateSet('All', 'Online', 'Offline', 'Unknown', 'Disabled', 'Recorder')] [string]$Filter = 'All',
        [string]$Text = ''
    )
    $needle = "$Text".Trim()
    @($Rows | Where-Object { $_ } | Where-Object {
        $row = $_   # dans un switch, $_ designerait la valeur testee et non la ligne
        $okState = switch ($Filter) {
            'Online'   { $row.StateKey -eq 'Online' }
            'Offline'  { $row.StateKey -eq 'Offline' }
            'Unknown'  { $row.StateKey -eq 'Unknown' }
            'Disabled' { $row.StateKey -eq 'Disabled' }
            'Recorder' { $row.PSObject.Properties['FromRecorder'] -and $row.FromRecorder }
            default    { $row.StateKey -ne 'Disabled' }
        }
        $okState -and ($needle -eq '' -or
            $row.Name.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $row.Model.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $row.Address.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            "$($row.Mac)".IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
            $row.Server.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    })
}

function Get-CameraViewCounts {
    # Compteurs des pastilles de filtre et du badge de navigation
    param([AllowNull()] [object[]]$Rows)
    $all = @($Rows | Where-Object { $_ })
    [pscustomobject]@{
        All      = @($all | Where-Object StateKey -ne 'Disabled').Count
        Online   = @($all | Where-Object StateKey -eq 'Online').Count
        Offline  = @($all | Where-Object StateKey -eq 'Offline').Count
        Unknown  = @($all | Where-Object StateKey -eq 'Unknown').Count
        Disabled = @($all | Where-Object StateKey -eq 'Disabled').Count
    }
}

function ConvertTo-CameraExportRows {
    <#
    .SYNOPSIS
        Pure : lignes du CSV "Exporter la liste" (page Cameras), en-tetes traduits.
    #>
    param([AllowNull()] [object[]]$Rows, [hashtable]$Strings = @{})
    $h = { param($k, $d) if ($Strings[$k]) { $Strings[$k] } else { $d } }
    foreach ($r in @($Rows | Where-Object { $_ })) {
        $o = [ordered]@{}
        $o[(& $h 'CV_ColName' 'Camera')]          = $r.Name
        $o[(& $h 'CV_ColState' 'Etat')]           = $r.StateText
        $o[(& $h 'CV_ColModel' 'Modele')]         = $r.Model
        $o[(& $h 'CV_Address' 'Adresse IP')]      = $r.Address
        $o[(& $h 'CV_Mac' 'Adresse MAC')]         = $r.Mac
        $o[(& $h 'CV_Hardware' 'Peripherique')]        = $r.HardwareName
        $o[(& $h 'CV_ColServer' 'Serveur')]       = $r.Server
        $o[(& $h 'CV_ColRetention' 'Retention')]  = if ($null -ne $r.RetentionDays) { $r.RetentionDays } else { '' }
        [pscustomobject]$o
    }
}

function Get-DeviceStateKey {
    <#
    .SYNOPSIS
        Pure : etat d'un peripherique d'apres l'etat de ses cameras.
          Disabled  : peripherique desactive
          NoCamera  : actif mais aucune camera active
          Offline   : toutes ses cameras actives sont hors ligne
          Partial   : une partie de ses cameras est hors ligne
          Unknown   : aucune hors ligne, mais au moins une a l'etat inconnu
          Online    : toutes en ligne
    #>
    param([bool]$Enabled = $true, [AllowEmptyCollection()] [string[]]$CameraStates = @())
    if (-not $Enabled) { return 'Disabled' }
    $active = @($CameraStates | Where-Object { $_ -and $_ -ne 'Disabled' })
    if ($active.Count -eq 0) { return 'NoCamera' }
    $off = @($active | Where-Object { $_ -eq 'Offline' }).Count
    if ($off -eq $active.Count) { return 'Offline' }
    if ($off -gt 0) { return 'Partial' }
    if (@($active | Where-Object { $_ -eq 'Unknown' }).Count -gt 0) { return 'Unknown' }
    return 'Online'
}

function Get-DeviceViewRows {
    <#
    .SYNOPSIS
        Pure : une ligne par peripherique (materiel Milestone : le boitier reseau qui a
        une adresse IP et porte une ou plusieurs cameras). Name, StateKey, StateText,
        StateColor, SortRank, Model, Address, Mac, Server, Enabled, CameraCount,
        CamerasText, Cameras (lignes de Get-CameraViewRows). Triees : problemes d'abord.
    .PARAMETER Data
        Objet de Get-DashboardData (Hardware : Id, Name, Enabled, Model, Address, Server, Mac).
    .PARAMETER CameraRows
        Lignes de Get-CameraViewRows (pour l'etat de chaque camera).
    #>
    param(
        [Parameter(Mandatory)] $Data,
        [AllowEmptyCollection()] [object[]]$CameraRows = @(),
        [hashtable]$Strings = @{}
    )
    $camsByHw = @{}
    foreach ($c in @($CameraRows | Where-Object { $_ -and $_.PSObject.Properties['HardwareId'] -and $_.HardwareId })) {
        $k = "$($c.HardwareId)".ToLowerInvariant()
        if (-not $camsByHw.ContainsKey($k)) { $camsByHw[$k] = [System.Collections.Generic.List[object]]::new() }
        $camsByHw[$k].Add($c)
    }
    $color = @{ Online = '#0F7B0F'; Offline = '#A4262C'; Partial = '#C2410C'; Unknown = '#9A5B00'; Disabled = '#5C6370'; NoCamera = '#5C6370' }
    $order = @{ Offline = 0; Partial = 1; Unknown = 2; Online = 3; NoCamera = 4; Disabled = 5 }
    $rows = foreach ($hw in @($Data.Hardware | Where-Object { $_ })) {
        $cams = @()
        $list = $camsByHw["$($hw.Id)".ToLowerInvariant()]
        if ($list) { $cams = @($list | Sort-Object Name) }
        $enabled = if ($hw.PSObject.Properties['Enabled'] -and $null -ne $hw.Enabled) { [bool]$hw.Enabled } else { $true }
        $state = Get-DeviceStateKey -Enabled $enabled -CameraStates @($cams | ForEach-Object { "$($_.StateKey)" })
        $label = $Strings["DV_State$state"]
        if (-not $label) { $label = $state }
        $activeCams = @($cams | Where-Object { $_.StateKey -ne 'Disabled' })
        [pscustomobject]@{
            Id          = "$($hw.Id)"
            Name        = "$($hw.Name)"
            StateKey    = $state
            StateText   = $label
            StateColor  = $color[$state]
            SortRank    = $order[$state]
            Enabled     = $enabled
            Model       = "$($hw.Model)"
            Address     = "$($hw.Address)"
            Mac         = $(if ($hw.PSObject.Properties['Mac']) { "$($hw.Mac)" } else { '' })
            Server      = $(if ($hw.PSObject.Properties['Server']) { "$($hw.Server)" } else { '' })
            CameraCount = $cams.Count
            CameraText  = $(if ($activeCams.Count -ne $cams.Count) { '{0} / {1}' -f $activeCams.Count, $cams.Count } else { "$($cams.Count)" })
            CamerasText = (@($cams | ForEach-Object { $_.Name }) -join ', ')
            Cameras     = $cams
        }
    }
    @($rows | Sort-Object SortRank, Name)
}

function Select-DeviceViewRows {
    <#
    .SYNOPSIS
        Pure : filtre les peripheriques avec les memes pastilles que les cameras :
        All = actifs ; Offline = hors ligne ou partiellement ; Disabled = desactives ou
        sans camera active. Recherche : nom, modele, IP, MAC, serveur, noms des cameras.
    #>
    param(
        [AllowNull()] [object[]]$Rows,
        [ValidateSet('All', 'Online', 'Offline', 'Unknown', 'Disabled', 'Recorder')] [string]$Filter = 'All',
        [string]$Text = ''
    )
    $needle = "$Text".Trim()
    @($Rows | Where-Object { $_ } | Where-Object {
        $row = $_
        $okState = switch ($Filter) {
            'Online'   { $row.StateKey -eq 'Online' }
            'Offline'  { $row.StateKey -in @('Offline', 'Partial') }
            'Unknown'  { $row.StateKey -eq 'Unknown' }
            'Disabled' { $row.StateKey -in @('Disabled', 'NoCamera') }
            'Recorder' { @($row.Cameras | Where-Object { $_.PSObject.Properties['FromRecorder'] -and $_.FromRecorder }).Count -gt 0 }
            default    { $row.StateKey -notin @('Disabled', 'NoCamera') }
        }
        $okText = $needle -eq ''
        if (-not $okText) {
            $hits = @(@($row.Name, $row.Model, $row.Address, $row.Mac, $row.Server, $row.CamerasText) |
                Where-Object { "$_".IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
            $okText = $hits.Count -gt 0
        }
        $okState -and $okText
    })
}

function Get-DeviceViewCounts {
    # Compteurs des pastilles quand la vue Peripheriques est affichee
    param([AllowNull()] [object[]]$Rows)
    $all = @($Rows | Where-Object { $_ })
    [pscustomobject]@{
        All      = @($all | Where-Object { $_.StateKey -notin @('Disabled', 'NoCamera') }).Count
        Online   = @($all | Where-Object StateKey -eq 'Online').Count
        Offline  = @($all | Where-Object { $_.StateKey -in @('Offline', 'Partial') }).Count
        Unknown  = @($all | Where-Object StateKey -eq 'Unknown').Count
        Disabled = @($all | Where-Object { $_.StateKey -in @('Disabled', 'NoCamera') }).Count
    }
}

function ConvertTo-DeviceExportRows {
    <#
    .SYNOPSIS
        Pure : lignes de "Exporter la liste" quand la vue Peripheriques est affichee.
    #>
    param([AllowNull()] [object[]]$Rows, [hashtable]$Strings = @{})
    $h = { param($k, $d) if ($Strings[$k]) { $Strings[$k] } else { $d } }
    foreach ($r in @($Rows | Where-Object { $_ })) {
        $o = [ordered]@{}
        $o[(& $h 'DV_ColName' 'Peripherique')]   = $r.Name
        $o[(& $h 'CV_ColState' 'Etat')]          = $r.StateText
        $o[(& $h 'CV_ColModel' 'Modele')]        = $r.Model
        $o[(& $h 'CV_Address' 'Adresse IP')]     = $r.Address
        $o[(& $h 'CV_Mac' 'Adresse MAC')]        = $r.Mac
        $o[(& $h 'CV_ColServer' 'Serveur')]      = $r.Server
        $o[(& $h 'DV_ColCameras' 'Cameras')]     = $r.CameraText
        $o[(& $h 'DV_CameraNames' 'Noms des cameras')] = $r.CamerasText
        [pscustomobject]$o
    }
}

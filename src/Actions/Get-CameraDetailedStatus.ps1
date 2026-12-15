<#
.SYNOPSIS
    Etat detaille des cameras, demande DIRECTEMENT a chaque serveur d'enregistrement
    (Get-VmsDeviceStatus). Lecture seule.
.DESCRIPTION
    Differences avec "Etat des caméras" (Get-ItemState, via l'Event Server) :
      - on sait si la camera ENREGISTRE en ce moment, si elle detecte du MOUVEMENT ;
      - on distingue "boitier injoignable" (le materiel ne repond pas sur le reseau) et
        "camera sans flux" (le boitier repond mais ce canal ne transmet pas) : le mot
        "hors ligne" seul est ambigu (vocabulaire officiel, CONTEXT.md du module) ;
      - erreurs d'ecriture des enregistrements (base saturee, ecriture impossible).
    Un serveur d'enregistrement qui ne repond pas n'arrete pas l'analyse des autres.

    Regle "boitier injoignable" : le serveur signale ErrorNoConnection par canal. Si TOUS
    les canaux camera d'un meme materiel sont sans connexion, c'est le boitier qui ne
    repond pas ; si un autre canal du meme boitier fonctionne, c'est ce canal seul qui
    ne transmet pas. Sans information sur le materiel, on ne tranche pas (libelle explicite).
#>

# Categories qui sont un probleme (ligne rouge) ou a verifier (ligne orange)
$script:CdsErrorCategories = @('HardwareUnreachable', 'NotStreaming', 'NoConnection', 'NotLicensed', 'RecorderUnavailable')
$script:CdsWarnCategories  = @('NotStarted', 'StorageIssue', 'Unknown')
# Au-dela, les problemes ne sont plus detailles dans la fenetre (ils restent dans le CSV)
$script:CdsMaxProblemLines = 100

function Get-CdsFlag {
    # Pure : valeur booleenne d'une propriete (absente ou vide => $false)
    param($InputObject, [string]$Name)
    if ($null -eq $InputObject) { return $false }
    $p = $InputObject.PSObject.Properties[$Name]
    if (-not $p -or $null -eq $p.Value) { return $false }
    return [bool]$p.Value
}

function ConvertTo-CameraStatusEntry {
    <#
    .SYNOPSIS
        Pure : ramene un statut du serveur d'enregistrement (VmsStreamDeviceStatus de
        Get-VmsDeviceStatus, ou element de CameraDeviceStatusArray de
        Get-CurrentDeviceStatus) a un objet simple, independant des types Milestone.
    #>
    param([Parameter(Mandatory)] $Status, [string]$RecorderName = '')
    $id = ''
    $idProp = $Status.PSObject.Properties['DeviceId']
    if ($idProp -and $null -ne $idProp.Value) { $id = "$($idProp.Value)".ToLowerInvariant() }
    $name = ''
    $nameProp = $Status.PSObject.Properties['DeviceName']
    if ($nameProp -and $nameProp.Value) { $name = "$($nameProp.Value)" }
    $rec = $RecorderName
    $recProp = $Status.PSObject.Properties['RecorderName']
    if ($recProp -and $recProp.Value) { $rec = "$($recProp.Value)" }
    $time = $null
    $timeProp = $Status.PSObject.Properties['Time']
    if ($timeProp -and $timeProp.Value -is [datetime] -and $timeProp.Value -ne [datetime]::MinValue) { $time = $timeProp.Value }
    [pscustomobject]@{
        DeviceId           = $id
        DeviceName         = $name
        RecorderName       = $rec
        Started            = Get-CdsFlag $Status 'Started'
        Error              = Get-CdsFlag $Status 'Error'
        ErrorNoConnection  = Get-CdsFlag $Status 'ErrorNoConnection'
        ErrorNotLicensed   = Get-CdsFlag $Status 'ErrorNotLicensed'
        ErrorOverflow      = Get-CdsFlag $Status 'ErrorOverflow'
        ErrorWritingGop    = Get-CdsFlag $Status 'ErrorWritingGop'
        DbRepairInProgress = Get-CdsFlag $Status 'DbRepairInProgress'
        DbMoveInProgress   = Get-CdsFlag $Status 'DbMoveInProgress'
        Recording          = Get-CdsFlag $Status 'Recording'
        Motion             = Get-CdsFlag $Status 'Motion'
        Time               = $time
    }
}

function Get-CameraStatusCategory {
    <#
    .SYNOPSIS
        Pure : categorie d'une camera d'apres son statut (objet de ConvertTo-CameraStatusEntry).
    .OUTPUTS
        Unknown | NotLicensed | NoConnection | NotStreaming | NotStarted | StorageIssue | Ok
        NoConnection est affine ensuite par Resolve-CameraHardwareReachability.
    #>
    param([Parameter(Mandatory)] $Entry)
    # Identifiant vide : le serveur n'a pas encore charge la camera (note de Get-VmsDeviceStatus)
    if (-not $Entry.DeviceId -or $Entry.DeviceId -eq [guid]::Empty.ToString()) { return 'Unknown' }
    if ($Entry.ErrorNotLicensed)  { return 'NotLicensed' }
    if ($Entry.ErrorNoConnection) { return 'NoConnection' }
    if ($Entry.Error)             { return 'NotStreaming' }
    if (-not $Entry.Started)      { return 'NotStarted' }
    # DbMoveInProgress (archivage en cours) est normal : ce n'est pas un probleme
    if ($Entry.ErrorOverflow -or $Entry.ErrorWritingGop -or $Entry.DbRepairInProgress) { return 'StorageIssue' }
    return 'Ok'
}

function Get-CameraStatusSeverity {
    # Pure : 'error' (ligne rouge), 'warn' (orange) ou '' (pas de probleme)
    param([string]$Category)
    if ($Category -in $script:CdsErrorCategories) { return 'error' }
    if ($Category -in $script:CdsWarnCategories)  { return 'warn' }
    return ''
}

function Get-CameraStatusFlagText {
    <#
    .SYNOPSIS
        Pure : indicateurs bruts signales par le serveur, en texte lisible (colonne Details).
    #>
    param([Parameter(Mandatory)] $Entry)
    $flags = [System.Collections.Generic.List[string]]::new()
    foreach ($pair in @(
            @('Error', 'CDS_FlagError'), @('ErrorNoConnection', 'CDS_FlagNoConnection'),
            @('ErrorNotLicensed', 'CDS_FlagNotLicensed'), @('ErrorOverflow', 'CDS_FlagOverflow'),
            @('ErrorWritingGop', 'CDS_FlagWritingGop'), @('DbRepairInProgress', 'CDS_FlagDbRepair'),
            @('DbMoveInProgress', 'CDS_FlagDbMove'))) {
        if ($Entry.($pair[0])) { $flags.Add($script:T[$pair[1]]) }
    }
    if ($Entry.DeviceId -and -not $Entry.Started) { $flags.Add($script:T.CDS_FlagNotStarted) }
    return ($flags -join ', ')
}

function Resolve-CameraHardwareReachability {
    <#
    .SYNOPSIS
        Pure : remplace la categorie NoConnection par HardwareUnreachable (tous les canaux
        camera du boitier sans connexion) ou NotStreaming (un autre canal du meme boitier
        fonctionne). Sans cle de materiel (HardwareKey vide), NoConnection est conserve.
    .NOTES
        Modifie les objets recus (propriete Category) et les renvoie.
    #>
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Rows)
    $byHw = @{}
    foreach ($r in $Rows) {
        if (-not $r.HardwareKey -or $r.Category -eq 'RecorderUnavailable') { continue }
        if (-not $byHw.ContainsKey($r.HardwareKey)) { $byHw[$r.HardwareKey] = [System.Collections.Generic.List[object]]::new() }
        $byHw[$r.HardwareKey].Add($r)
    }
    foreach ($r in $Rows) {
        if ($r.Category -ne 'NoConnection' -or -not $r.HardwareKey) { continue }
        $siblings = $byHw[$r.HardwareKey]
        $allDown = @($siblings | Where-Object { $_.Category -notin 'NoConnection', 'HardwareUnreachable' }).Count -eq 0
        $r.Category = if ($allDown) { 'HardwareUnreachable' } else { 'NotStreaming' }
    }
    return $Rows
}

function New-CameraDetailedStatusRow {
    <#
    .SYNOPSIS
        Pure : ligne interne (non traduite) pour une camera. Camera et Hardware sont
        facultatifs (infos legeres : nom, modele, adresse).
    #>
    param(
        $Entry,
        $Camera,
        $Hardware,
        [string]$RecorderName = '',
        [string]$Category = ''
    )
    $name = ''
    if ($Camera -and $Camera.Name) { $name = "$($Camera.Name)" }
    elseif ($Entry -and $Entry.DeviceName) { $name = $Entry.DeviceName }
    elseif ($Entry) { $name = $Entry.DeviceId }
    if (-not $Category) { $Category = if ($Entry) { Get-CameraStatusCategory -Entry $Entry } else { 'Unknown' } }
    $hwKey = ''
    if ($Camera) {
        $p = $Camera.PSObject.Properties['ParentItemPath']
        if ($p -and $p.Value) { $hwKey = "$($p.Value)" }
    }
    [pscustomobject]@{
        Name         = $name
        Category     = $Category
        Recording    = if ($Entry) { [bool]$Entry.Recording } else { $null }
        Motion       = if ($Entry) { [bool]$Entry.Motion } else { $null }
        Flags        = if ($Entry) { Get-CameraStatusFlagText -Entry $Entry } else { '' }
        Recorder     = if ($Entry -and $Entry.RecorderName) { $Entry.RecorderName } else { $RecorderName }
        HardwareKey  = $hwKey
        HardwareName = if ($Hardware) { "$($Hardware.Name)" } else { '' }
        Model        = if ($Hardware) { "$($Hardware.Model)" } else { '' }
        Address      = if ($Hardware) { "$($Hardware.Address)" } else { '' }
        Time         = if ($Entry -and $Entry.Time) { $Entry.Time } else { $null }
    }
}

function ConvertTo-CameraDetailedStatusCsvRow {
    # Pure : ligne traduite pour le CSV / l'Excel
    param([Parameter(Mandatory)] $Row)
    $yesNo = { param($v) if ($null -eq $v) { '' } elseif ($v) { $script:T.CDS_Yes } else { $script:T.CDS_No } }
    [pscustomobject]@{
        ($script:T.CDS_ColCamera)    = $Row.Name
        ($script:T.CDS_ColStatus)    = $script:T["CDS_Cat$($Row.Category)"]
        ($script:T.CDS_ColRecording) = & $yesNo $Row.Recording
        ($script:T.CDS_ColMotion)    = & $yesNo $Row.Motion
        ($script:T.CDS_ColDetails)   = $Row.Flags
        ($script:T.CDS_ColRecorder)  = $Row.Recorder
        ($script:T.CDS_ColHardware)  = $Row.HardwareName
        ($script:T.CDS_ColModel)     = $Row.Model
        ($script:T.CDS_ColAddress)   = $Row.Address
        ($script:T.CDS_ColTime)      = if ($Row.Time) { ([datetime]$Row.Time).ToLocalTime().ToString('dd/MM/yyyy HH:mm:ss') } else { '' }
    }
}

function Get-CameraDetailedStatusSummary {
    # Pure : compteurs pour le resume
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Rows)
    $s = [ordered]@{ Total = $Rows.Count; Ok = 0; Problems = 0; ToCheck = 0; HardwareUnreachable = 0
                     NotStreaming = 0; RecorderUnavailable = 0; NotRecording = 0 }
    foreach ($r in $Rows) {
        switch (Get-CameraStatusSeverity -Category $r.Category) {
            'error' { $s.Problems++ }
            'warn'  { $s.ToCheck++ }
            default { $s.Ok++ }
        }
        if ($r.Category -eq 'HardwareUnreachable') { $s.HardwareUnreachable++ }
        if ($r.Category -in 'NotStreaming', 'NoConnection') { $s.NotStreaming++ }
        if ($r.Category -eq 'RecorderUnavailable') { $s.RecorderUnavailable++ }
        if ($r.Recording -eq $false) { $s.NotRecording++ }
    }
    return [pscustomobject]$s
}

function Get-RecorderCameraStatus {
    <#
    .SYNOPSIS
        Statuts camera d'UN serveur d'enregistrement : Get-VmsDeviceStatus si present,
        sinon Get-CurrentDeviceStatus (statuts bruts). Leve une exception si le serveur
        ne repond pas (l'appelant journalise et continue avec les autres).
    #>
    param([Parameter(Mandatory)] $RecordingServer)
    if (Get-Command Get-VmsDeviceStatus -ErrorAction SilentlyContinue) {
        return @(Get-VmsDeviceStatus -RecordingServerId $RecordingServer.Id -DeviceType Camera -ErrorAction Stop)
    }
    $res = @(Get-CurrentDeviceStatus -RecordingServerId $RecordingServer.Id -DeviceType Camera -ErrorAction Stop)
    return @($res | ForEach-Object { @($_.CurrentDeviceStatus.CameraDeviceStatusArray) } | Where-Object { $_ })
}

function Get-CameraDetailedStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {}
    )
    $cdsWatch = [System.Diagnostics.Stopwatch]::StartNew()
    try { Invoke-CameraDetailedStatusCore -Config $Config -Log $Log -Cancel $Cancel -ReportProgress $ReportProgress }
    finally {
        Write-ActivityLog ("Etat detaille : duree totale {0:N1} s" -f $cdsWatch.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
}

function Invoke-CameraDetailedStatusCore {
    param([hashtable]$Config, [scriptblock]$Log, [scriptblock]$Cancel, [scriptblock]$ReportProgress)

    & $Log $script:T.CDS_LogStart
    if (-not (Get-Command Get-VmsDeviceStatus -ErrorAction SilentlyContinue) -and
        -not (Get-Command Get-CurrentDeviceStatus -ErrorAction SilentlyContinue)) {
        & $Log $script:T.CDS_LogNoCommand
        return
    }
    try { $recorders = @(Measure-VmsCall 'Etat detaille / Get-VmsRecordingServer' { Get-VmsRecordingServer -ErrorAction Stop }) }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Etat detaille / serveurs d enregistrement'
        & $Log ($script:T.CDS_LogError -f $_.Exception.Message)
        return
    }

    # Cameras actives (nom, materiel parent) : facultatif, sert au modele / a l'adresse
    $camById = @{}
    try {
        foreach ($cam in @(Measure-VmsCall 'Etat detaille / Get-VmsCamera' { Get-VmsCamera -ErrorAction Stop })) {
            $camById["$($cam.Id)".ToLowerInvariant()] = $cam
        }
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Etat detaille / liste des cameras' -Level 'WARN'
        & $Log ($script:T.CDS_LogNoCameraMap -f $_.Exception.Message)
    }

    $rows  = [System.Collections.Generic.List[object]]::new()
    $total = $recorders.Count
    $i     = 0
    foreach ($rs in $recorders) {
        if (& $Cancel) { & $Log ($script:T.CDS_LogCancelled -f $i, $total); return }
        $i++
        & $ReportProgress $i $total

        # Carte legere du materiel de CE serveur (modele, adresse). Lue dans la
        # configuration du serveur de gestion : disponible meme si l'enregistreur est arrete.
        $hwByPath = @{}
        try {
            foreach ($hw in @(Measure-VmsCall "Etat detaille / Get-VmsHardware ($($rs.Name))" { Get-VmsHardwareCompat -RecordingServer $rs -ErrorAction Stop })) {
                $hwByPath["$($hw.Path)"] = [pscustomobject]@{ Name = "$($hw.Name)"; Model = "$($hw.Model)"; Address = "$($hw.Address)" }
            }
        }
        catch { Write-ActivityLog ("Etat detaille : materiel indisponible pour '{0}' : {1}" -f $rs.Name, $_.Exception.Message) -Level 'DEBUG' }

        try {
            $statuses = @(Measure-VmsCall "Etat detaille / statut ($($rs.Name))" { Get-RecorderCameraStatus -RecordingServer $rs })
        }
        catch {
            # Un serveur injoignable : on le signale et on passe au suivant
            Write-ToolkitErrorLog $_ -Context "Etat detaille / serveur d'enregistrement $($rs.Name)" -Level 'WARN'
            & $Log ($script:T.CDS_LogRecorderFailed -f $rs.Name, $_.Exception.Message)
            foreach ($cam in $camById.Values) {
                $hw = $hwByPath["$($cam.ParentItemPath)"]
                if ($hw) { $rows.Add((New-CameraDetailedStatusRow -Camera $cam -Hardware $hw -RecorderName "$($rs.Name)" -Category 'RecorderUnavailable')) }
            }
            continue
        }

        foreach ($st in $statuses) {
            $entry = ConvertTo-CameraStatusEntry -Status $st -RecorderName "$($rs.Name)"
            $cam = if ($entry.DeviceId) { $camById[$entry.DeviceId] } else { $null }
            $hw  = if ($cam) { $hwByPath["$($cam.ParentItemPath)"] } else { $null }
            $rows.Add((New-CameraDetailedStatusRow -Entry $entry -Camera $cam -Hardware $hw -RecorderName "$($rs.Name)"))
        }
        Write-ActivityLog ("Etat detaille : {0} camera(s) sur '{1}'" -f $statuses.Count, $rs.Name) -Level 'DEBUG'
    }

    $all = @(Resolve-CameraHardwareReachability -Rows $rows.ToArray())
    $problemLines = 0
    foreach ($r in $all) {
        $label = $script:T["CDS_Cat$($r.Category)"]
        if (Get-CameraStatusSeverity -Category $r.Category) {
            $problemLines++
            if ($problemLines -le $script:CdsMaxProblemLines) { & $Log ($script:T.CDS_LogProblem -f $r.Name, $label, $r.Recorder) }
        }
        # Une ligne par camera : journal detaille seulement
        Write-ActivityLog ("Etat detaille : {0} / {1} / enregistre={2} / mouvement={3} / {4}" -f $r.Name, $r.Category, $r.Recording, $r.Motion, $r.Flags) -Level 'DEBUG'
    }
    if ($problemLines -gt $script:CdsMaxProblemLines) {
        & $Log ($script:T.CDS_LogMoreProblems -f ($problemLines - $script:CdsMaxProblemLines))
    }

    $sum = Get-CameraDetailedStatusSummary -Rows $all
    & $Log ($script:T.CDS_LogSummary -f $sum.Total, $sum.Ok, $sum.Problems, $sum.ToCheck)
    if ($sum.Problems -gt 0) {
        & $Log ($script:T.CDS_LogSummaryDetail -f $sum.HardwareUnreachable, $sum.NotStreaming, $sum.RecorderUnavailable)
    }
    if ($sum.NotRecording -gt 0) { & $Log ($script:T.CDS_LogNotRecording -f $sum.NotRecording) }

    if ($all.Count -gt 0 -and -not (& $Cancel)) {
        # Problemes en tete du fichier : c'est ce que le technicien lit en premier
        $order = @{ 'error' = 0; 'warn' = 1; '' = 2 }
        $sorted = @($all | Sort-Object @{ Expression = { $order[(Get-CameraStatusSeverity -Category $_.Category)] } }, Recorder, Name)
        $csvRows  = @($sorted | ForEach-Object { ConvertTo-CameraDetailedStatusCsvRow -Row $_ })
        $severity = @($sorted | ForEach-Object { Get-CameraStatusSeverity -Category $_.Category })
        Export-ToolkitReportTable -Config $Config -Rows $csvRows -FileName $script:T.CDS_FileName `
            -Severity $severity -SheetName $script:T.CDS_SheetName -Title $script:T.Act_DetailedStatus -Log $Log
    }
}

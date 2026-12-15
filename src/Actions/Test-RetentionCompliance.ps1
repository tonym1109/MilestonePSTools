<#
.SYNOPSIS
    Controle de la retention : pour chaque camera active, les images disponibles
    remontent-elles assez loin ? Lecture seule.
.DESCRIPTION
    Exigence (jours) : la retention configuree du stockage de la camera (direct +
    archives, comme Get-VmsStorageRetention), ou le reglage "retentionRequiredDays"
    s'il est superieur a 0 (ex. obligation legale de 30 jours).
    Disponible : age du plus ancien enregistrement (Get-PlaybackInfo, un seul appel pour
    toutes les cameras ; parallele du module au-dela de 60 cameras).

    Verrous de preuve (Evidence Locks) : une sequence verrouillee n'est pas supprimee a
    la fin de la retention. Le plus ancien enregistrement peut donc etre un extrait
    verrouille, plus vieux que le reste : la camera parait conforme alors que sa
    retention reelle est plus courte. Ces cameras sont signalees (colonne Remarque) ;
    MilestonePSTools 25.2.61+ calcule la retention reelle dans
    Get-VmsCameraReport -IncludeRetentionInfo (beaucoup plus long).
#>

# Marge (jours) : la suppression des vieilles images se fait par blocs et un
# enregistrement commence a une sequence, quelques heures d'ecart ne sont pas un defaut
$script:RetentionToleranceDays = 0.5
$script:RcMaxProblemLines = 100

function Get-StorageRetentionInfo {
    <#
    .SYNOPSIS
        Pure : retention d'un stockage, archives comprises (meme calcul que
        Get-VmsStorageRetention : la plus longue des durees du direct et des archives).
    .OUTPUTS
        @{ LiveDays; TotalDays; ArchiveCount }
    #>
    param([Parameter(Mandatory)] $Storage)
    $live = 0
    $p = $Storage.PSObject.Properties['RetainMinutes']
    if ($p -and $null -ne $p.Value) { $live = [double]$p.Value }
    $max = $live
    $archives = @()
    $folder = $Storage.PSObject.Properties['ArchiveStorageFolder']
    if ($folder -and $folder.Value) { $archives = @($folder.Value.ArchiveStorages | Where-Object { $_ }) }
    foreach ($a in $archives) {
        if ($null -ne $a.RetainMinutes -and [double]$a.RetainMinutes -gt $max) { $max = [double]$a.RetainMinutes }
    }
    [pscustomobject]@{
        LiveDays     = [math]::Round($live / 1440, 2)
        TotalDays    = [math]::Round($max / 1440, 2)
        ArchiveCount = $archives.Count
    }
}

function Get-RetentionRequiredDaysSetting {
    <#
    .SYNOPSIS
        Pure : exigence choisie par l'utilisateur (0 = retention configuree), lue dans
        Config puis dans les parametres de l'application. Valeur invalide => 0.
    #>
    param([System.Collections.IDictionary]$Config, [System.Collections.IDictionary]$Settings)
    $value = $null
    if ($Config -and $Config.Contains('retentionRequiredDays')) { $value = $Config['retentionRequiredDays'] }
    elseif ($Settings -and $Settings.Contains('retentionRequiredDays')) { $value = $Settings['retentionRequiredDays'] }
    $n = 0
    if (-not [int]::TryParse("$value", [ref]$n) -or $n -lt 0) { return 0 }
    return $n
}

function Get-RetentionCompliance {
    <#
    .SYNOPSIS
        Pure : statut de conformite d'une camera.
    .PARAMETER ConfiguredDays
        Retention configuree du stockage ($null si inconnue).
    .PARAMETER OverrideDays
        Exigence de l'utilisateur ; 0 = utiliser la retention configuree.
    .PARAMETER Begin
        Plus ancien enregistrement (UTC), $null si aucun.
    .OUTPUTS
        @{ Status = Compliant|Insufficient|NoRecording|Unknown; RequiredDays; RequiredSource =
           Configured|Setting|''; ActualDays; MissingDays }
    #>
    param(
        $ConfiguredDays,
        [int]$OverrideDays = 0,
        $Begin,
        [datetime]$Now = [datetime]::UtcNow,
        [double]$ToleranceDays = $script:RetentionToleranceDays
    )
    $required = $null; $source = ''
    if ($OverrideDays -gt 0) { $required = [double]$OverrideDays; $source = 'Setting' }
    elseif ($null -ne $ConfiguredDays -and [double]$ConfiguredDays -gt 0) { $required = [double]$ConfiguredDays; $source = 'Configured' }

    $actual = $null
    if ($Begin) {
        $b = [datetime]$Begin
        if ($b.Kind -eq [DateTimeKind]::Local) { $b = $b.ToUniversalTime() }
        # [double]0 (et non 0) : sinon PowerShell choisit Max(int, int) et tronque les decimales
        $actual = [math]::Max([double]0, [math]::Round(($Now - $b).TotalDays, 2))
    }
    $status = 'Unknown'; $missing = $null
    if ($null -eq $actual) { $status = 'NoRecording' }
    elseif ($null -ne $required) {
        if ($actual + $ToleranceDays -ge $required) { $status = 'Compliant'; $missing = 0 }
        else { $status = 'Insufficient'; $missing = [int][math]::Ceiling($required - $actual) }
    }
    [pscustomobject]@{
        Status         = $status
        RequiredDays   = $required
        RequiredSource = $source
        ActualDays     = $actual
        MissingDays    = $missing
    }
}

function Get-RetentionSeverity {
    # Pure : 'error' (ligne rouge), 'warn' (orange) ou ''
    param([string]$Status)
    switch ($Status) {
        'Insufficient' { return 'error' }
        'NoRecording'  { return 'error' }
        'Unknown'      { return 'warn' }
        default        { return '' }
    }
}

function New-RetentionComplianceRow {
    <#
    .SYNOPSIS
        Pure : ligne interne (non traduite) d'une camera. Storage = objet de
        Get-StorageRetentionInfo enrichi de Name / Recorder ($null si introuvable).
        Playback = objet de Get-PlaybackInfo (Begin/End UTC) ou $null.
    #>
    param(
        [Parameter(Mandatory)] [string]$CameraName,
        $Storage,
        $Playback,
        [int]$OverrideDays = 0,
        $HasEvidenceLock = $null,
        [datetime]$Now = [datetime]::UtcNow
    )
    $configured = if ($Storage) { $Storage.TotalDays } else { $null }
    $begin = if ($Playback -and $Playback.Begin) { $Playback.Begin } else { $null }
    $c = Get-RetentionCompliance -ConfiguredDays $configured -OverrideDays $OverrideDays -Begin $begin -Now $Now
    [pscustomobject]@{
        Name            = $CameraName
        Status          = $c.Status
        RequiredDays    = $c.RequiredDays
        RequiredSource  = $c.RequiredSource
        ActualDays      = $c.ActualDays
        MissingDays     = $c.MissingDays
        Begin           = $begin
        End             = if ($Playback -and $Playback.End) { $Playback.End } else { $null }
        ConfiguredDays  = $configured
        LiveDays        = if ($Storage) { $Storage.LiveDays } else { $null }
        ArchiveCount    = if ($Storage) { $Storage.ArchiveCount } else { $null }
        StorageName     = if ($Storage) { "$($Storage.Name)" } else { '' }
        Recorder        = if ($Storage) { "$($Storage.Recorder)" } else { '' }
        HasEvidenceLock = $HasEvidenceLock
    }
}

function ConvertTo-RetentionCsvRow {
    # Pure : ligne traduite pour le CSV / l'Excel
    param([Parameter(Mandatory)] $Row)
    $fmtDate = { param($d) if ($d) { ([datetime]$d).ToLocalTime().ToString('dd/MM/yyyy HH:mm') } else { '' } }
    $fmtNum  = { param($n) if ($null -eq $n) { '' } else { ([double]$n).ToString('0.##') } }
    $lock = if ($null -eq $Row.HasEvidenceLock) { '' } elseif ($Row.HasEvidenceLock) { $script:T.RC_Yes } else { $script:T.RC_No }
    $note = ''
    if ($Row.HasEvidenceLock -and $Row.Status -eq 'Compliant') { $note = $script:T.RC_NoteEvidenceLock }
    elseif ($Row.Status -eq 'Unknown') { $note = $script:T.RC_NoteNoStorage }
    [pscustomobject]@{
        ($script:T.RC_ColCamera)     = $Row.Name
        ($script:T.RC_ColStatus)     = $script:T["RC_Status$($Row.Status)"]
        ($script:T.RC_ColRequired)   = & $fmtNum $Row.RequiredDays
        ($script:T.RC_ColSource)     = if ($Row.RequiredSource) { $script:T["RC_Source$($Row.RequiredSource)"] } else { '' }
        ($script:T.RC_ColActual)     = & $fmtNum $Row.ActualDays
        ($script:T.RC_ColMissing)    = if ($Row.MissingDays) { "$($Row.MissingDays)" } else { '' }
        ($script:T.RC_ColOldest)     = & $fmtDate $Row.Begin
        ($script:T.RC_ColNewest)     = & $fmtDate $Row.End
        ($script:T.RC_ColConfigured) = & $fmtNum $Row.ConfiguredDays
        ($script:T.RC_ColLive)       = & $fmtNum $Row.LiveDays
        ($script:T.RC_ColArchives)   = if ($null -eq $Row.ArchiveCount) { '' } else { "$($Row.ArchiveCount)" }
        ($script:T.RC_ColStorage)    = $Row.StorageName
        ($script:T.RC_ColRecorder)   = $Row.Recorder
        ($script:T.RC_ColEvidence)   = $lock
        ($script:T.RC_ColNote)       = $note
    }
}

function Get-RetentionComplianceSummary {
    # Pure : compteurs par statut
    param([Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Rows)
    $s = [ordered]@{ Total = $Rows.Count; Compliant = 0; Insufficient = 0; NoRecording = 0; Unknown = 0; EvidenceLocked = 0 }
    foreach ($r in $Rows) {
        if ($s.Contains($r.Status)) { $s[$r.Status]++ }
        if ($r.HasEvidenceLock) { $s.EvidenceLocked++ }
    }
    return [pscustomobject]$s
}

function Get-EvidenceLockedDeviceIds {
    <#
    .SYNOPSIS
        Identifiants (minuscules) des cameras qui ont au moins un verrou de preuve.
        $null si l'information est indisponible (commande absente, fonction non licenciee,
        droits insuffisants) : la colonne reste alors vide, sans bloquer le controle.
    #>
    if (-not (Get-Command Get-EvidenceLock -ErrorAction SilentlyContinue)) { return $null }
    try {
        $set = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($lock in @(Measure-VmsCall 'Retention / Get-EvidenceLock' { Get-EvidenceLock -ErrorAction Stop })) {
            foreach ($id in @($lock.DeviceIds)) { if ($id) { [void]$set.Add("$id") } }
        }
        return , $set
    }
    catch {
        Write-ActivityLog "Retention : verrous de preuve indisponibles : $($_.Exception.Message)" -Level 'DEBUG'
        return $null
    }
}

function Test-RetentionCompliance {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {}
    )
    $rcWatch = [System.Diagnostics.Stopwatch]::StartNew()
    try { Invoke-RetentionComplianceCore -Config $Config -Log $Log -Cancel $Cancel -ReportProgress $ReportProgress }
    finally {
        Write-ActivityLog ("Retention : duree totale {0:N1} s" -f $rcWatch.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
}

function Invoke-RetentionComplianceCore {
    param([hashtable]$Config, [scriptblock]$Log, [scriptblock]$Cancel, [scriptblock]$ReportProgress)

    $override = Get-RetentionRequiredDaysSetting -Config $Config -Settings $script:Settings
    if ($override -gt 0) { & $Log ($script:T.RC_LogRequiredSetting -f $override) }
    else { & $Log $script:T.RC_LogRequiredConfigured }

    try {
        $recorders = @(Measure-VmsCall 'Retention / Get-VmsRecordingServer' { Get-VmsRecordingServer -ErrorAction Stop })
        $cameras   = @(Measure-VmsCall 'Retention / Get-VmsCamera' { Get-VmsCamera -ErrorAction Stop } | Where-Object { $_.Enabled })
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Retention / lecture de la configuration'
        & $Log ($script:T.RC_LogError -f $_.Exception.Message)
        return
    }
    & $Log ($script:T.RC_LogFound -f $cameras.Count, $recorders.Count)
    if ($cameras.Count -eq 0) { return }

    # Etapes de progression : un stockage par serveur, la lecture des dates, la synthese
    $steps = $recorders.Count + 2
    $step  = 0

    # Stockages de chaque serveur : un serveur en echec n'empeche pas les autres
    $storageByPath = @{}
    $useCmd = [bool](Get-Command Get-VmsStorageRetention -ErrorAction SilentlyContinue)
    foreach ($rs in $recorders) {
        if (& $Cancel) { & $Log $script:T.RC_LogCancelled; return }
        $step++; & $ReportProgress $step $steps
        try {
            foreach ($st in @(Measure-VmsCall "Retention / Get-VmsStorage ($($rs.Name))" { Get-VmsStorage -RecordingServer $rs -ErrorAction Stop })) {
                $info = Get-StorageRetentionInfo -Storage $st
                if ($useCmd) {
                    # Commande officielle (meme calcul) : suit une evolution future du module
                    try { $info.TotalDays = [math]::Round((Get-VmsStorageRetention -Storage $st -ErrorAction Stop).TotalDays, 2) }
                    catch { Write-ActivityLog "Get-VmsStorageRetention ($($st.Name)) : $($_.Exception.Message)" -Level 'DEBUG' }
                }
                $info | Add-Member -NotePropertyName Name -NotePropertyValue "$($st.Name)"
                $info | Add-Member -NotePropertyName Recorder -NotePropertyValue "$($rs.Name)"
                $storageByPath["$($st.Path)"] = $info
                Write-ActivityLog ("Retention : stockage '{0}' ({1}) : direct {2} j, total {3} j, {4} archive(s)" -f $st.Name, $rs.Name, $info.LiveDays, $info.TotalDays, $info.ArchiveCount) -Level 'DEBUG'
            }
        }
        catch {
            Write-ToolkitErrorLog $_ -Context "Retention / stockages de $($rs.Name)" -Level 'WARN'
            & $Log ($script:T.RC_LogStorageFailed -f $rs.Name, $_.Exception.Message)
        }
    }

    # Plus ancien / plus recent enregistrement de toutes les cameras en un appel
    if (& $Cancel) { & $Log $script:T.RC_LogCancelled; return }
    $step++; & $ReportProgress $step $steps
    & $Log $script:T.RC_LogPlayback
    $pbByPath = @{}
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        foreach ($pb in @(Get-ToolkitPlaybackInfo -Cameras $cameras -Log $Log)) { if ($pb.Path) { $pbByPath["$($pb.Path)"] = $pb } }
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Retention / Get-PlaybackInfo'
        & $Log ($script:T.RC_LogError -f $_.Exception.Message)
        return
    }
    Write-ToolkitPhaseDuration -Action 'Retention' -Phase 'Get-PlaybackInfo' -Stopwatch $clock -Count $pbByPath.Count
    if (& $Cancel) { & $Log $script:T.RC_LogCancelled; return }

    $locked = Get-EvidenceLockedDeviceIds

    $now  = [datetime]::UtcNow
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($cam in $cameras) {
        $storage = $storageByPath["$($cam.RecordingStorage)"]
        $hasLock = if ($null -eq $locked) { $null } else { $locked.Contains("$($cam.Id)") }
        $row = New-RetentionComplianceRow -CameraName "$($cam.Name)" -Storage $storage -Playback $pbByPath["$($cam.Path)"] `
            -OverrideDays $override -HasEvidenceLock $hasLock -Now $now
        $rows.Add($row)
        # Une ligne par camera : journal detaille seulement
        Write-ActivityLog ("Retention : {0} / {1} / exige={2} / disponible={3}" -f $row.Name, $row.Status, $row.RequiredDays, $row.ActualDays) -Level 'DEBUG'
    }
    $step++; & $ReportProgress $step $steps

    $problemLines = 0
    foreach ($r in $rows) {
        if (-not (Get-RetentionSeverity -Status $r.Status)) { continue }
        $problemLines++
        if ($problemLines -gt $script:RcMaxProblemLines) { continue }
        switch ($r.Status) {
            'Insufficient' { & $Log ($script:T.RC_LogInsufficient -f $r.Name, $r.ActualDays, $r.RequiredDays, $r.MissingDays) }
            'NoRecording'  { & $Log ($script:T.RC_LogNoRecording -f $r.Name) }
            default        { & $Log ($script:T.RC_LogUnknown -f $r.Name) }
        }
    }
    if ($problemLines -gt $script:RcMaxProblemLines) { & $Log ($script:T.RC_LogMoreProblems -f ($problemLines - $script:RcMaxProblemLines)) }

    $sum = Get-RetentionComplianceSummary -Rows $rows.ToArray()
    & $Log ($script:T.RC_LogSummary -f $sum.Compliant, $sum.Insufficient, $sum.NoRecording, $sum.Unknown, $sum.Total)
    if ($sum.EvidenceLocked -gt 0) { & $Log ($script:T.RC_LogEvidenceLocks -f $sum.EvidenceLocked) }

    if ($rows.Count -gt 0 -and -not (& $Cancel)) {
        # Problemes en tete du fichier
        $order  = @{ 'error' = 0; 'warn' = 1; '' = 2 }
        $sorted = @($rows | Sort-Object @{ Expression = { $order[(Get-RetentionSeverity -Status $_.Status)] } }, Name)
        $csvRows  = @($sorted | ForEach-Object { ConvertTo-RetentionCsvRow -Row $_ })
        $severity = @($sorted | ForEach-Object { Get-RetentionSeverity -Status $_.Status })
        Export-ToolkitReportTable -Config $Config -Rows $csvRows -FileName $script:T.RC_FileName `
            -Severity $severity -SheetName $script:T.RC_SheetName -Title $script:T.Act_Retention -Log $Log
    }
}

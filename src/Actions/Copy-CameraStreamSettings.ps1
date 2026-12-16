<#
.SYNOPSIS
    Copie les parametres de flux d'une camera modele vers d'autres cameras.
.DESCRIPTION
    ACTION QUI MODIFIE LE SERVEUR : protegee par Confirm-ServerChange.
      - Mode simulation : calcule et rapporte ce qui serait change, sans rien ecrire.
      - Sinon : confirmation explicite (nombre de cameras et de reglages), puis ecriture.
    Etapes :
      1. lecture des flux du modele et de chaque camera cible (Get-VmsCameraStream) ;
      2. plan par camera (src/Core/StreamCopy.ps1) : seuls les reglages presents sur la
         cible et dont la valeur y est permise sont envoyes ;
      3. ecriture (Set-VmsCameraStream), puis RELECTURE pour verifier que la camera a
         bien garde la valeur (un pilote peut refuser ou arrondir) ;
      4. rapport (HTML par defaut) : avant -> apres, ignore, erreur.
    Changer un flux redemarre ce flux : image et enregistrement de la camera coupes
    quelques secondes (dit dans la confirmation).
#>
function Copy-CameraStreamSettings {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {},
        [Parameter(Mandatory)] [string]$SourceId,
        [Parameter(Mandatory)] [string[]]$TargetIds,
        [bool]$CopySettings = $true,
        [bool]$CopyLayout = $true
    )
    $T = $script:T
    if (-not ($CopySettings -or $CopyLayout)) { & $Log $T.SC_LogNothingChosen; return }

    # 1. Modele
    & $Log $T.SC_LogReadSource
    try {
        $source = Get-VmsCamera -Id ([guid]$SourceId) -ErrorAction Stop
        $sourceStreams = @(Measure-VmsCall 'Flux / lecture modele' { Get-VmsCameraStream -Camera $source -ErrorAction Stop })
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Copie des flux / lecture de la camera modele' -Level 'WARN'
        & $Log ($T.SC_LogSourceError -f $_.Exception.Message)
        return
    }
    $sourceModel = Get-StreamCopyCameraModel -Camera $source
    & $Log ($T.SC_LogSource -f $source.Name, $sourceModel, $sourceStreams.Count)

    # 2. Plan pour chaque cible (lecture seule)
    $ids = @($TargetIds | Where-Object { $_ -and $_ -ne $SourceId } | Select-Object -Unique)
    $results = [System.Collections.Generic.List[object]]::new()
    $i = 0
    foreach ($id in $ids) {
        if (& $Cancel) { & $Log $T.SC_LogCancelled; return }
        $i++
        & $ReportProgress $i ($ids.Count * 2)
        $r = [pscustomobject]@{ CameraId = $id; CameraName = $id; Model = ''; Camera = $null; Entries = @(); Error = '' }
        try {
            $cam = Get-VmsCamera -Id ([guid]$id) -ErrorAction Stop
            $r.Camera = $cam; $r.CameraName = "$($cam.Name)"; $r.Model = Get-StreamCopyCameraModel -Camera $cam
            $targetStreams = @(Measure-VmsCall 'Flux / lecture cible' { Get-VmsCameraStream -Camera $cam -ErrorAction Stop })
            $r.Entries = @(Get-StreamCopyPlan -SourceStreams $sourceStreams -TargetStreams $targetStreams -CopySettings $CopySettings -CopyLayout $CopyLayout)
            $s = Get-StreamCopySummary -Entries $r.Entries
            & $Log ($T.SC_LogPlan -f $r.CameraName, $s.Change, $s.Skipped)
        }
        catch {
            $r.Error = $_.Exception.Message
            & $Log ($T.SC_LogReadError -f $r.CameraName, $r.Error)
        }
        $results.Add($r)
    }

    $all = @($results | ForEach-Object { @($_.Entries) })
    $sum = Get-StreamCopySummary -Entries $all
    $camsToChange = @($results | Where-Object { @($_.Entries | Where-Object Status -eq 'Change').Count -gt 0 })

    # 3. Ecriture (apres confirmation), ou simulation
    $write = $false
    if ($camsToChange.Count -gt 0) {
        $write = Confirm-ServerChange -Config $Config `
            -Message ($T.SC_Confirm -f $source.Name, $camsToChange.Count, $sum.Change, $sum.Skipped) `
            -ConfirmLabel ($T.SC_BtnConfirm -f $camsToChange.Count)
    }
    else { & $Log $T.SC_LogNothingToDo }

    $done = 0
    foreach ($r in $camsToChange) {
        if (& $Cancel) { & $Log $T.SC_LogCancelled; break }
        $done++
        & $ReportProgress ($ids.Count + $done) ($ids.Count * 2)
        if (-not $write) {
            foreach ($e in @($r.Entries | Where-Object Status -eq 'Change')) { $e.Status = 'Simulated' }
            & $Log ($T.SF_Simulated -f ($T.SC_SimCamera -f $r.CameraName, @($r.Entries | Where-Object Status -eq 'Simulated').Count))
            continue
        }
        & $Log ($T.SC_LogApplying -f $r.CameraName)
        try { Invoke-StreamCopyApply -Camera $r.Camera -Entries $r.Entries }
        catch {
            $r.Error = $_.Exception.Message
            Write-ToolkitErrorLog $_ -Context "Copie des flux / $($r.CameraName)" -Level 'WARN'
        }
        $ok  = @($r.Entries | Where-Object Status -eq 'Applied').Count
        $err = @($r.Entries | Where-Object Status -eq 'Error').Count
        if ($err -or $r.Error) { & $Log ($T.SC_LogCameraErrors -f $r.CameraName, $ok, ($err + [int][bool]$r.Error)) }
        else { & $Log ($T.SC_LogCameraDone -f $r.CameraName, $ok) }
    }

    # 4. Rapport
    $report = ConvertTo-StreamCopyReportRows -Results $results -Strings $T
    $applied = @($all | Where-Object { $_.Status -in 'Applied', 'Simulated' }).Count
    $errors  = @($all | Where-Object Status -eq 'Error').Count + @($results | Where-Object { $_.Error }).Count
    $kpis = @(
        [pscustomobject]@{ Label = $T.SC_KpiCameras; Value = "$($ids.Count)"; Tone = '' }
        [pscustomobject]@{ Label = $(if ($write) { $T.SC_KpiApplied } else { $T.SC_KpiSimulated }); Value = "$applied"; Tone = '' }
        [pscustomobject]@{ Label = $T.SC_KpiSkipped; Value = "$($sum.Skipped)"; Tone = $(if ($sum.Skipped) { 'warn' } else { '' }) }
        [pscustomobject]@{ Label = $T.SC_KpiErrors; Value = "$errors"; Tone = $(if ($errors) { 'error' } else { '' }) }
    )
    $subtitle = $T.SC_ReportSub -f $source.Name, $sourceModel
    if (-not $write -and $camsToChange.Count -gt 0) { $subtitle += ' - ' + $T.SC_ReportSimulation }
    $note = $T.SC_ReportNote -f $sum.Same
    $rows = @($report.Rows)
    if ($rows.Count -eq 0) { $rows = @([pscustomobject]@{ ($T.SC_ColResult) = $T.SC_NothingChanged }) }
    Export-ToolkitReport -Config $Config -Title $T.SC_ReportTitle -FileName $T.SC_FileName -Subtitle $subtitle -Kpis $kpis -Log $Log `
        -Sections @([pscustomobject]@{ Title = $T.SC_ReportTitle; Rows = $rows; Severity = @($report.Severity); Note = $note }) | Out-Null

    if ($write) { & $Log ($T.SC_LogDone -f $applied, $errors) } elseif ($camsToChange.Count) { & $Log $T.SF_SimDone }
}

function Get-StreamCopyCameraModel {
    # Modele du peripherique de la camera (le nom du modele est porte par le materiel)
    param($Camera)
    try {
        $hw = $Camera | Get-VmsParentItem -ErrorAction Stop
        if ($hw -and $hw.Model) { return "$($hw.Model)" }
    }
    catch { Write-Verbose "Modele de $($Camera.Name) illisible : $_" }
    return ''
}

function Invoke-StreamCopyApply {
    <#
    .SYNOPSIS
        Applique les entrees "Change" d'UNE camera, puis relit ses flux pour marquer
        chaque entree Applied (valeur gardee) ou Error (refusee / modifiee par la camera).
    #>
    param($Camera, [object[]]$Entries)
    $changes = @($Entries | Where-Object Status -eq 'Change')

    # Reglages : un appel par flux ; s'il echoue, reglage par reglage (codec et resolution
    # d'abord : d'eux dependent souvent les autres valeurs permises).
    $priority = @('Codec', 'Resolution', 'FPS', 'Framerate')
    foreach ($group in @($changes | Where-Object Part -eq 'Settings' | Group-Object Stream)) {
        $stream = Get-VmsCameraStream -Camera $Camera -Name $group.Name -ErrorAction Stop | Select-Object -First 1
        $h = @{}
        foreach ($e in $group.Group) { $h[$e.Setting] = $e.After }
        try { Measure-VmsCall 'Flux / ecriture reglages' { $stream | Set-VmsCameraStream -Settings $h -ErrorAction Stop -WarningAction SilentlyContinue -Confirm:$false } }
        catch {
            Write-ActivityLog "Copie des flux : ecriture groupee refusee sur '$($Camera.Name)' / $($group.Name), reprise reglage par reglage : $($_.Exception.Message)" -Level 'DEBUG'
            $ordered = @($group.Group | Sort-Object { $ix = [array]::IndexOf($priority, $_.Setting); if ($ix -lt 0) { 99 } else { $ix } })
            foreach ($e in $ordered) {
                try {
                    $s = Get-VmsCameraStream -Camera $Camera -Name $group.Name -ErrorAction Stop | Select-Object -First 1
                    $s | Set-VmsCameraStream -Settings @{ $e.Setting = $e.After } -ErrorAction Stop -WarningAction SilentlyContinue -Confirm:$false
                }
                catch { $e.Status = 'Error'; $e.Reason = $_.Exception.Message }
            }
        }
    }

    # Organisation : flux a activer ou modifier d'abord, desactivations en dernier
    $layout = @($changes | Where-Object Part -eq 'Layout' | Group-Object Stream)
    $disable = @($layout | Where-Object { (Get-StreamLayoutParameters -Entries $_.Group).Disabled })
    $first = @($layout | Where-Object { -not (Get-StreamLayoutParameters -Entries $_.Group).Disabled })
    foreach ($group in @($first + $disable)) {
        $p = Get-StreamLayoutParameters -Entries $group.Group
        if (-not $p) { continue }
        try {
            $s = Get-VmsCameraStream -Camera $Camera -Name $group.Name -ErrorAction Stop | Select-Object -First 1
            Measure-VmsCall 'Flux / ecriture organisation' { $s | Set-VmsCameraStream @p -ErrorAction Stop -WarningAction SilentlyContinue -Confirm:$false }
        }
        catch { foreach ($e in $group.Group) { $e.Status = 'Error'; $e.Reason = $_.Exception.Message } }
    }

    # Relecture : la camera a-t-elle garde les valeurs ?
    $after = @(Get-VmsCameraStream -Camera $Camera -ErrorAction Stop)
    foreach ($e in @($changes | Where-Object Status -eq 'Change')) {
        $s = Find-StreamByName -Streams $after -Name $e.Stream
        $now = if (-not $s) { $null }
               elseif ($e.Part -eq 'Settings') { Get-StreamSettingValue $s.Settings $e.Setting }
               else { Get-StreamLayoutValue $s $e.Setting }
        if ($null -ne $now -and (Test-StreamValueEqual $now $e.After)) { $e.Status = 'Applied' }
        else {
            $e.Status = 'Error'
            $e.Reason = $script:T.SC_ReasonNotKept -f $(if ($null -eq $now) { '?' } else { ConvertTo-StreamDisplayValue $now $script:T })
        }
    }
}

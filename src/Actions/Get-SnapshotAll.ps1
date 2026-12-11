function Get-SnapshotAll {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {},
        [Parameter()] [nullable[datetime]]$SnapshotTime = $null
    )

    $snapshotDir = Join-Path $Config.outputDirectory 'Snapshots'
    if (-not (Test-Path $snapshotDir)) {
        New-Item -Path $snapshotDir -ItemType Directory -Force | Out-Null
    }
    Register-ActionOutput -Path $snapshotDir

    & $Log $script:T.SA_LogCams
    # Cameras actives seulement (comportement par defaut de Get-VmsCamera) ; une camera
    # desactivee qui passerait quand meme est ignoree plus bas.
    $cameras = @(Get-VmsCamera)
    $total   = $cameras.Count
    & $Log ($script:T.SA_LogFound -f $total)

    if ($SnapshotTime) { & $Log ($script:T.SA_LogHistorique -f $SnapshotTime.ToString('dd/MM/yyyy HH:mm')) }

    $behavior = if ($SnapshotTime) { 'GetNearest' } else { 'GetEnd' }
    $quality  = $Config.snapshotQuality

    # Image "live" : une camera hors ligne n'a pas d'image recente, inutile d'attendre
    # (etat connu en un seul appel). En mode historique, l'enregistrement reste lisible.
    $stateById = if ($SnapshotTime) { $null } else { Get-CameraStateMap }
    # Delai par camera, si la version de Get-Snapshot le permet
    $timeoutParams = Get-SnapshotTimeoutParameter -Parameters (Get-Command Get-Snapshot -ErrorAction SilentlyContinue).Parameters

    # Horodatage dans le nom : une nouvelle capture n'ecrase pas la precedente
    $stamp = '_' + $(if ($SnapshotTime) { $SnapshotTime } else { Get-Date }).ToString('yyyy-MM-dd_HH-mm-ss')

    $received = 0
    $errors   = 0
    $skipped  = 0

    for ($i = 0; $i -lt $cameras.Count; $i++) {
        $cam = $cameras[$i]

        # Annulation verifiee entre chaque camera
        if (& $Cancel) { & $Log $script:T.SA_LogCancelled ; break }

        $skip = Get-SnapshotSkipReason -Camera $cam -StateById $stateById -SkipOffline
        if ($skip) {
            $skipped++
            & $Log ($script:T.SNAP_LogSkipped -f $cam.Name, $(if ($skip -eq 'Offline') { $script:T.SNAP_Offline } else { $script:T.SNAP_Disabled }))
            & $ReportProgress ($i + 1) $total
            continue
        }

        # Nom de fichier = nom + Id court : deux cameras homonymes (sites multi-serveurs)
        # ne s'ecrasent plus l'une l'autre.
        $snapParams = @{
            Behavior = $behavior
            Quality  = $quality
            Save     = $true
            Path     = $snapshotDir
            FileName = (Get-CameraFileName -Name $cam.Name -Id "$($cam.Id)" -Suffix $stamp)
        }
        if ($SnapshotTime) { $snapParams['Time'] = $SnapshotTime }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $cam | Get-Snapshot @snapParams @timeoutParams -ErrorAction Stop | Out-Null
            $received++
            & $Log ($script:T.SA_LogOk -f $received, $total, $cam.Name)
        } catch {
            $errors++
            & $Log ($script:T.SA_LogError -f $cam.Name, $_)
        }
        if ($sw.Elapsed.TotalSeconds -ge $script:SnapshotTimeoutSeconds) {
            Write-ActivityLog ("Capture lente : '{0}' ({1:N0} s)" -f $cam.Name, $sw.Elapsed.TotalSeconds) -Level 'WARN'
        }

        & $ReportProgress ($i + 1) $total
    }
    if ($skipped -gt 0) { & $Log ($script:T.SNAP_LogSkippedTotal -f $skipped) }

    $msg = if ($errors -gt 0) { $script:T.SA_LogDoneErr -f $received, $errors, $snapshotDir }
           else                { $script:T.SA_LogDone    -f $received, $snapshotDir }
    & $Log $msg
}

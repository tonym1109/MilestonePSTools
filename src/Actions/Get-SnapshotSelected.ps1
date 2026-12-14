function Get-SnapshotSelected {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [nullable[datetime]]$SnapshotTime = $null
    )

    & $Log $script:T.SS_LogOpening

    # Select-Camera peut renvoyer plusieurs cameras (selection multiple) : on les
    # traite toutes, plusieurs a la fois (parametre "parallelism").
    $cameras = @(Select-Camera | Where-Object { $_ })
    if ($cameras.Count -eq 0) {
        & $Log $script:T.SS_LogNone
        return
    }

    if (& $Cancel) { return }

    $snapshotDir = Join-Path $Config.outputDirectory 'Snapshots'
    if (-not (Test-Path $snapshotDir)) {
        New-Item -Path $snapshotDir -ItemType Directory -Force | Out-Null
    }
    Register-ActionOutput -Path $snapshotDir

    if ($SnapshotTime) { & $Log ($script:T.SS_LogHistorique -f $SnapshotTime.ToString('dd/MM/yyyy HH:mm')) }

    # Nom + Id court + horodatage : pas d'ecrasement entre homonymes ni entre captures
    $stamp = '_' + $(if ($SnapshotTime) { $SnapshotTime } else { Get-Date }).ToString('yyyy-MM-dd_HH-mm-ss')
    $snap = @{
        Behavior = if ($SnapshotTime) { 'GetNearest' } else { 'GetEnd' }
        Quality  = $Config.snapshotQuality
    }
    if ($SnapshotTime) { $snap['Timestamp'] = $SnapshotTime }
    $timeoutParams = Get-SnapshotTimeoutParameter -Parameters (Get-Command Get-Snapshot -ErrorAction SilentlyContinue).Parameters
    foreach ($k in $timeoutParams.Keys) { $snap[$k] = $timeoutParams[$k] }

    $work = foreach ($camera in $cameras) {
        & $Log ($script:T.SS_LogCapturing -f $camera.Name)
        @{ Camera = $camera; Recorder = ''; FileName = (Get-CameraFileName -Name $camera.Name -Id "$($camera.Id)" -Suffix $stamp) }
    }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $onResult = {
        param($r)
        if ((Get-SnapshotResultStatus $r) -eq 'Ok') { & $Log ($script:T.SS_LogSaved -f $snapshotDir) }
        else { & $Log ($script:T.SS_LogError -f $r.Item.Camera.Name, $(if ($r.Error) { $r.Error } else { 'N/A' })) }
    }
    Invoke-ToolkitParallel -InputObject @($work) -ScriptBlock (Get-SnapshotWorkScript) `
        -Arguments @{ Mode = 'Save'; Folder = $snapshotDir; Snap = $snap; Tracker = $null } `
        -ThrottleLimit (Get-ToolkitParallelism -Config $Config) -Modules (Get-ToolkitParallelModulePath) `
        -Cancel $Cancel -OnResult $onResult -Name 'Capture selection' | Out-Null
    Write-ToolkitPhaseDuration -Action 'Capture selection' -Phase 'total' -Stopwatch $clock -Count $cameras.Count
}

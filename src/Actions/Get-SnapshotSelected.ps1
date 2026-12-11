function Get-SnapshotSelected {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [nullable[datetime]]$SnapshotTime = $null
    )

    & $Log $script:T.SS_LogOpening

    $camera = Select-Camera
    if (-not $camera) {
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
    & $Log ($script:T.SS_LogCapturing -f $camera.Name)

    # Nom + Id court + horodatage : pas d'ecrasement entre homonymes ni entre captures
    $stamp = '_' + $(if ($SnapshotTime) { $SnapshotTime } else { Get-Date }).ToString('yyyy-MM-dd_HH-mm-ss')
    $snapParams = @{
        Behavior = if ($SnapshotTime) { 'GetNearest' } else { 'GetEnd' }
        Quality  = $Config.snapshotQuality
        Save     = $true
        Path     = $snapshotDir
        FileName = (Get-CameraFileName -Name $camera.Name -Id "$($camera.Id)" -Suffix $stamp)
    }
    if ($SnapshotTime) { $snapParams['Time'] = $SnapshotTime }
    $timeoutParams = Get-SnapshotTimeoutParameter -Parameters (Get-Command Get-Snapshot -ErrorAction SilentlyContinue).Parameters

    try {
        $camera | Get-Snapshot @snapParams @timeoutParams -ErrorAction Stop | Out-Null
        & $Log ($script:T.SS_LogSaved -f $snapshotDir)
    }
    catch {
        & $Log ($script:T.SS_LogError -f $camera.Name, $_)
    }
}

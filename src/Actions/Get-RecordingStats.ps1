function Get-RecordingStats {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {}
    )

    $endTime   = (Get-Date).Date
    $startTime = $endTime.AddDays(-7)
    & $Log ($script:T.RS_LogPeriod -f $startTime.ToString('dd/MM/yyyy'), $endTime.ToString('dd/MM/yyyy'))

    & $Log $script:T.RS_LogCams
    $cameras = @(Get-VmsCamera)
    $total   = $cameras.Count
    & $Log ($script:T.RS_LogFound -f $total)

    # Statistiques video : UN SEUL appel groupe (parallelise par serveur d'enregistrement)
    # au lieu d'un appel reseau par camera. NOTE : l'ancien code "$cam | Get-VideoDeviceStatistics"
    # liait l'Id de la camera au parametre RecordingServerId => aucun resultat, colonnes
    # FPS/Bitrate/Resolution toujours 'N/A'. Le lookup par DeviceId corrige ce bug.
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $vidStatsLookup = [System.Collections.Generic.Dictionary[string, object]]::new(
        [System.StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($rsResult in @(Get-VideoDeviceStatistics -ErrorAction Stop)) {
            foreach ($dev in @($rsResult.VideoDeviceStatistics)) {
                if ($dev -and $dev.DeviceId) { $vidStatsLookup[$dev.DeviceId.ToString()] = $dev }
            }
        }
        & $Log ($script:T.RS_LogLiveOk -f $vidStatsLookup.Count)
    }
    catch { & $Log ($script:T.RS_LogLiveWarn -f $_) }

    Write-ToolkitPhaseDuration -Action 'Statistiques' -Phase 'collecte live' -Stopwatch $clock -Count $vidStatsLookup.Count

    # Statistiques d'enregistrement et de mouvement : c'etait l'action la plus lente
    # (2 appels sequentiels par camera). Get-CameraRecordingStats accepte une LISTE
    # d'Id et les traite en parallele : on l'appelle par lots (annulation et progression
    # restent possibles entre deux lots). Repli camera par camera (en parallele) si la
    # version du module ne le permet pas.
    $clock   = [System.Diagnostics.Stopwatch]::StartNew()
    $stats   = Get-RecordingStatsMap -Cameras $cameras -StartTime $startTime -EndTime $endTime `
        -Parallelism (Get-ToolkitParallelism -Config $Config) -Log $Log -Cancel $Cancel -ReportProgress $ReportProgress
    Write-ToolkitPhaseDuration -Action 'Statistiques' -Phase 'enregistrement + mouvement' -Stopwatch $clock -Count $stats.Done

    $rows  = [System.Collections.Generic.List[PSCustomObject]]::new()
    $count = 0

    foreach ($cam in $cameras) {
        # Annulation pendant la collecte : on s'arrete aux cameras deja traitees
        if ($count -ge $stats.Done) { & $Log ($script:T.RS_LogCancelled -f $count, $total) ; break }
        $count++
        $key = "$($cam.Id)".ToLowerInvariant()
        # Une ligne par camera : journal detaille seulement (la fenetre recoit un resume)
        Write-ActivityLog ($script:T.RS_LogProgress -f $count, $total, $cam.Name) -Level 'DEBUG'

        $row = [PSCustomObject]@{
            ($script:T.RS_CsvNom)     = $cam.Name
            ($script:T.RS_CsvActive)  = $cam.Enabled
            ($script:T.RS_CsvSeqRec)  = 'N/A'
            ($script:T.RS_CsvPctRec)  = 'N/A'
            ($script:T.RS_CsvTimeRec) = 'N/A'
            ($script:T.RS_CsvSeqMot)  = 'N/A'
            ($script:T.RS_CsvPctMot)  = 'N/A'
            ($script:T.RS_CsvFps)     = 'N/A'
            ($script:T.RS_CsvBitrate) = 'N/A'
            ($script:T.RS_CsvRes)     = 'N/A'
        }

        $rs = $stats.Rec[$key]
        if ($rs) {
            $pct = if ($null -ne $rs.PercentRecorded) { "$([math]::Round($rs.PercentRecorded, 1)) %" } else { 'N/A' }
            $dur = if ($null -ne $rs.TimeRecorded) {
                $ts = [TimeSpan]$rs.TimeRecorded
                if ([int]$ts.TotalDays -gt 0) { $script:T.RS_DurDays -f [int]$ts.TotalDays, $ts.Hours, $ts.Minutes }
                else                          { $script:T.RS_DurHours -f $ts.Hours, $ts.Minutes }
            } else { 'N/A' }

            $row.($script:T.RS_CsvSeqRec)  = $rs.SequenceCount
            $row.($script:T.RS_CsvPctRec)  = $pct
            $row.($script:T.RS_CsvTimeRec) = $dur
            Write-ActivityLog ($script:T.RS_LogRec -f $rs.SequenceCount, $pct, $dur) -Level 'DEBUG'
        }
        elseif ($stats.RecError.ContainsKey($key)) { & $Log ($script:T.RS_LogRecWarnCam -f $cam.Name, $stats.RecError[$key]) }

        $ms = $stats.Mot[$key]
        if ($ms) {
            $motPct = if ($null -ne $ms.PercentRecorded) { "$([math]::Round($ms.PercentRecorded, 1)) %" } else { 'N/A' }
            $row.($script:T.RS_CsvSeqMot) = $ms.SequenceCount
            $row.($script:T.RS_CsvPctMot) = $motPct
            Write-ActivityLog ($script:T.RS_LogMot -f $ms.SequenceCount, $motPct) -Level 'DEBUG'
        }
        elseif ($stats.MotError.ContainsKey($key)) { & $Log ($script:T.RS_LogMotWarnCam -f $cam.Name, $stats.MotError[$key]) }

        $dev = $null
        if ($vidStatsLookup.TryGetValue([string]$cam.Id, [ref]$dev) -and $dev) {
            # Flux d'enregistrement en priorite, sinon flux live par defaut, sinon le premier
            $streams = @($dev.VideoStreamStatisticsArray)
            $vs = $streams | Where-Object { $_.RecordingStream }    | Select-Object -First 1
            if (-not $vs) { $vs = $streams | Where-Object { $_.LiveStreamDefault } | Select-Object -First 1 }
            if (-not $vs) { $vs = $streams | Select-Object -First 1 }
            if ($vs) {
                $fps = [math]::Round($vs.FPS, 1)
                $bps = [math]::Round($vs.BPS / 1000, 0)
                $res = if ($vs.ImageResolution) { "$($vs.ImageResolution.Width)x$($vs.ImageResolution.Height)" } else { 'N/A' }
                $row.($script:T.RS_CsvFps)     = $fps
                $row.($script:T.RS_CsvBitrate) = $bps
                $row.($script:T.RS_CsvRes)     = $res
                Write-ActivityLog ($script:T.RS_LogLive -f $fps, $bps, $res) -Level 'DEBUG'
            }
        }

        $rows.Add($row)
    }

    if ($rows.Count -gt 0 -and -not (& $Cancel)) {
        $csvPath = New-OutputFilePath -Directory $Config.outputDirectory `
            -FileName $script:T.RS_CsvFileName -Timestamp:([bool]$Config.timestampFiles)
        try {
            $rows | Export-Csv -Path $csvPath -NoTypeInformation `
                -Encoding $Config.csvEncoding -Delimiter $Config.csvDelimiter
            & $Log ($script:T.RS_LogExported -f $csvPath)
            Register-ActionOutput -Path $csvPath
        }
        catch { & $Log ($script:T.Err_ExportCsv -f $_) }
    }
    & $Log ($script:T.RS_LogSummary -f $rows.Count, $total)
}

function Get-RecordingStatsMap {
    <#
    .SYNOPSIS
        Statistiques d'enregistrement ET de mouvement de toutes les cameras.
    .OUTPUTS
        @{ Rec = @{ id -> stats }; Mot = @{ id -> stats }; RecError = @{ id -> message };
           MotError = @{ id -> message }; Done = nombre de cameras traitees (dans l'ordre) }
        Les cles sont les Id en minuscules.
    #>
    param(
        [object[]]$Cameras,
        [datetime]$StartTime,
        [datetime]$EndTime,
        [int]$Parallelism = 4,
        [scriptblock]$Log = {},
        [scriptblock]$Cancel = { $false },
        [scriptblock]$ReportProgress = {}
    )
    $out   = @{ Rec = @{}; Mot = @{}; RecError = @{}; MotError = @{}; Done = 0 }
    $cams  = @($Cameras)
    $total = $cams.Count
    if ($total -eq 0) { return $out }

    $cmd     = Get-Command Get-CameraRecordingStats -ErrorAction Stop
    $idParam = $cmd.Parameters['Id']
    $batchOk = $idParam -and $idParam.ParameterType.IsArray
    $modules = Get-ToolkitParallelModulePath

    if ($batchOk) {
        # Un seul pool pour tous les lots (sinon le module en cree un par appel, et chaque
        # runspace recharge MilestonePSTools) ; parametre -RunspacePool verifie a l'execution.
        $pool = $null
        $poolPrm = @{}
        if (@($cmd.Parameters.Keys) -contains 'RunspacePool') {
            try {
                $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
                if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') {
                    try { $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass } catch { Write-Verbose "$_" }
                }
                if (@($modules).Count -gt 0) { $iss.ImportPSModule([string[]]$modules) }
                $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Max(1, $Parallelism), $iss, $Host)
                $pool.Open()
                $poolPrm['RunspacePool'] = $pool
            }
            catch {
                Write-ActivityLog "Statistiques : pool partage indisponible, le module cree le sien : $($_.Exception.Message)" -Level 'DEBUG'
                $pool = $null
            }
        }
        try {
            $batches = Split-ToolkitBatch -InputObject $cams -Size (Get-ToolkitBatchSize -Count $total -Parallelism $Parallelism -Min 20)
            foreach ($batch in $batches) {
                if (& $Cancel) { break }
                $ids = [guid[]]@($batch | ForEach-Object { [guid]"$($_.Id)" })
                foreach ($type in 'RecordingSequence', 'MotionSequence') {
                    $statErrors = $null
                    $res = @(Get-CameraRecordingStats -Id $ids -StartTime $StartTime -EndTime $EndTime -SequenceType $type `
                        @poolPrm -ErrorAction SilentlyContinue -ErrorVariable statErrors)
                    # Aucun resultat et erreur de module/connexion : l'appel groupe ne marche
                    # pas ici (une camera injoignable, elle, donne une erreur sans tout bloquer)
                    if ($res.Count -eq 0 -and @($statErrors).Count -gt 0 -and
                        (Test-ToolkitParallelFallbackError @($statErrors)[0])) { throw @($statErrors)[0] }
                    $map = if ($type -eq 'RecordingSequence') { $out.Rec } else { $out.Mot }
                    $errMap = if ($type -eq 'RecordingSequence') { $out.RecError } else { $out.MotError }
                    foreach ($r in $res) {
                        $idProp = $r.PSObject.Properties['DeviceId']
                        if (-not $idProp) { continue }
                        $k = "$($idProp.Value)".ToLowerInvariant()
                        if ($r.RecordingStats) { $map[$k] = $r.RecordingStats }
                    }
                    # Camera sans resultat dans un lot qui a signale des erreurs : erreur
                    # (le module ne dit pas quelle camera a echoue ; on cite la premiere erreur)
                    if (@($statErrors).Count -gt 0) {
                        foreach ($c in $batch) {
                            $k = "$($c.Id)".ToLowerInvariant()
                            if (-not $map.ContainsKey($k)) { $errMap[$k] = "$(@($statErrors)[0])" }
                        }
                        foreach ($e in @($statErrors)) { Write-ActivityLog "Get-CameraRecordingStats ($type) : $e" -Level 'DEBUG' }
                    }
                }
                $out.Done += $batch.Count
                & $ReportProgress $out.Done $total
                if (Test-ToolkitProgressStep -Done $out.Done -Total $total) {
                    & $Log ($script:T.PAR_LogProgress -f $out.Done, $total, [int](100 * $out.Done / $total))
                }
            }
            return $out
        }
        catch {
            # Appel groupe impossible : repli camera par camera pour celles qui restent
            Write-ActivityLog "Statistiques : appel groupe impossible, repli camera par camera : $($_.Exception.Message)" -Level 'WARN'
        }
        finally {
            if ($pool) {
                try { $pool.Close() } catch { Write-Verbose "$_" }
                try { $pool.Dispose() } catch { Write-Verbose "$_" }
            }
        }
    }

    # Repli : 2 appels par camera, plusieurs cameras a la fois
    $rest = @($cams | Select-Object -Skip $out.Done)
    $work = {
        param($Item, $Shared)
        $o = @{ Rec = $null; Mot = $null; RecError = $null; MotError = $null }
        try {
            $o.Rec = (Get-CameraRecordingStats -Id $Item -StartTime $Shared.Start -EndTime $Shared.End `
                -SequenceType RecordingSequence -ErrorAction Stop).RecordingStats
        } catch { $o.RecError = "$_" }
        try {
            $o.Mot = (Get-CameraRecordingStats -Id $Item -StartTime $Shared.Start -EndTime $Shared.End `
                -SequenceType MotionSequence -ErrorAction Stop).RecordingStats
        } catch { $o.MotError = "$_" }
        [pscustomobject]$o
    }
    $baseDone = $out.Done
    $onResult = {
        param($r)
        $k = "$($r.Item)".ToLowerInvariant()
        $o = $r.Result
        if ($r.Error) { $out.RecError[$k] = $r.Error; $out.MotError[$k] = $r.Error }
        elseif ($o) {
            if ($o.Rec) { $out.Rec[$k] = $o.Rec } elseif ($o.RecError) { $out.RecError[$k] = $o.RecError }
            if ($o.Mot) { $out.Mot[$k] = $o.Mot } elseif ($o.MotError) { $out.MotError[$k] = $o.MotError }
        }
    }
    $onProgress = {
        param($done, $count)
        & $ReportProgress ($baseDone + $done) $total
        if (Test-ToolkitProgressStep -Done ($baseDone + $done) -Total $total) {
            & $Log ($script:T.PAR_LogProgress -f ($baseDone + $done), $total, [int](100 * ($baseDone + $done) / $total))
        }
    }
    $results = @(Invoke-ToolkitParallel -InputObject @($rest | ForEach-Object { "$($_.Id)" }) -ScriptBlock $work `
        -Arguments @{ Start = $StartTime; End = $EndTime } -ThrottleLimit $Parallelism -Modules $modules `
        -Cancel $Cancel -OnResult $onResult -OnProgress $onProgress -Name 'Statistiques')
    # Les resultats sont dans l'ordre : "Done" = cameras consecutives traitees
    $n = 0
    foreach ($r in $results) { if ($r.Index -ne $n) { break }; $n++ }
    $out.Done = $baseDone + $n
    return $out
}

function Get-CameraStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {}
    )

    & $Log $script:T.CS_LogQuerying
    $csTotalWatch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        Invoke-CameraStatusCore -Config $Config -Log $Log -Cancel $Cancel -ReportProgress $ReportProgress
    }
    finally {
        Write-ActivityLog ("Etat des cameras : duree totale {0:N1} s" -f $csTotalWatch.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
}

function Get-CameraStatusName {
    <#
    .SYNOPSIS
        Pure : nom a afficher pour un etat. Get-ItemState ajoute Name (25.2.38+) ;
        "Not available" ou absent => identifiant de la camera.
    #>
    param([Parameter(Mandatory)] $State)
    $prop = $State.PSObject.Properties['Name']
    if ($prop -and $prop.Value -and "$($prop.Value)" -ne 'Not available') { return "$($prop.Value)" }
    $idProp = $State.PSObject.Properties['Id']
    if ($idProp -and $idProp.Value) { return "$($idProp.Value)" }
    return "$($State.FQID.ObjectId)"
}

function Test-ProgressDue {
    <#
    .SYNOPSIS
        Pure : $true s'il faut signaler la progression a cet element (environ Steps fois
        au total, toujours au premier et au dernier).
    #>
    param([int]$Current, [int]$Total, [int]$Steps = 200)
    if ($Total -le $Steps -or $Current -le 1 -or $Current -ge $Total) { return $true }
    $every = [Math]::Max(1, [int][Math]::Floor($Total / $Steps))
    return ($Current % $every -eq 0)
}

function Invoke-CameraStatusCore {
    param(
        [hashtable]$Config,
        [scriptblock]$Log,
        [scriptblock]$Cancel,
        [scriptblock]$ReportProgress
    )

    try {
        # -Timeout (25.2.38+) : pas de blocage d'une minute si l'Event Server ne repond pas
        $states = @(Measure-VmsCall 'Etat des cameras / Get-ItemState' { Get-VmsItemStateCompat -CamerasOnly -ErrorAction Stop })
    }
    catch {
        & $Log ($script:T.CS_LogError -f $_)
        return
    }

    $total    = $states.Count
    & $Log ($script:T.CS_LogFound -f $total)

    $rows     = [System.Collections.Generic.List[PSCustomObject]]::new()
    $ok       = 0
    $ko       = 0
    $count    = 0
    $disabled = 0

    foreach ($state in $states) {
        if (& $Cancel) { & $Log ($script:T.CS_LogCancelled -f $count, $total) ; break }

        $count++
        # Progression limitee a ~200 mises a jour : chaque appel rafraichit l'interface
        if (Test-ProgressDue -Current $count -Total $total) { & $ReportProgress $count $total }

        $name = Get-CameraStatusName -State $state

        switch ($state.State) {
            # Camera OK : journal detaille seulement. Avec des milliers de cameras, une ligne
            # par camera noie le journal de l'interface (les problemes restent visibles, la
            # liste complete est dans le CSV).
            'Responding' { $ok++ ; Write-ActivityLog ($script:T.CS_LogOk -f $name).Trim() -Level 'DEBUG' }
            'Disabled'   { $disabled++ }
            default      { $ko++ ; & $Log ($script:T.CS_LogErr -f $name, $state.State) }
        }

        if ($state.State -ne 'Disabled') {
            $rows.Add([PSCustomObject]@{
                ($script:T.CS_CsvNom)  = $name
                ($script:T.CS_CsvEtat) = if ($state.State -eq 'Responding') { $script:T.CS_CsvOk } else { $state.State }
                ($script:T.CS_CsvType) = $state.ItemType
            })
        }
    }

    if ($disabled -gt 0) { & $Log ($script:T.CS_LogDisabled -f $disabled) }

    if ($ko -gt 0) {
        & $Log ($script:T.CS_LogKo -f $ko, ($total - $disabled))
    }
    else {
        & $Log ($script:T.CS_LogAllOk -f $ok)
    }

    if ($rows.Count -gt 0 -and -not (& $Cancel)) {
        $csvPath = New-OutputFilePath -Directory $Config.outputDirectory `
            -FileName $script:T.CS_CsvFileName -Timestamp:([bool]$Config.timestampFiles)
        try {
            $rows | Export-Csv -Path $csvPath -NoTypeInformation `
                -Encoding $Config.csvEncoding -Delimiter $Config.csvDelimiter
            & $Log ($script:T.CS_LogExported -f $csvPath)
            Register-ActionOutput -Path $csvPath
        }
        catch { & $Log ($script:T.Err_ExportCsv -f $_) }
    }
}

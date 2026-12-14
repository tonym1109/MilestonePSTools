<#
.SYNOPSIS
    Cree dans Milestone des groupes de cameras classes par modele.
.DESCRIPTION
    ACTION QUI MODIFIE LE SERVEUR : protegee par Confirm-ServerChange.
      - Mode simulation : journalise ce qui serait cree, sans rien ecrire.
      - Sinon : demande une confirmation decrivant l'impact avant d'ecrire.
#>

function ConvertTo-CameraModelList {
    <#
    .SYNOPSIS
        Pure : associe chaque camera au modele de son materiel (camera.ParentItemPath =
        materiel.Path). Sortie : Id, Name, Model ('' si le materiel est inconnu).
    #>
    param([object[]]$Cameras = @(), [object[]]$Hardware = @())
    $modelByPath = @{}
    foreach ($hw in $Hardware) { if ($hw) { $modelByPath["$($hw.Path)"] = "$($hw.Model)" } }
    foreach ($cam in $Cameras) {
        if (-not $cam) { continue }
        $model = $modelByPath["$($cam.ParentItemPath)"]
        [pscustomobject]@{ Id = "$($cam.Id)"; Name = $cam.Name; Model = if ($model) { $model } else { '' } }
    }
}

function Get-CameraModelList {
    <#
    .SYNOPSIS
        Cameras et modeles, en lecture legere : serveurs d'enregistrement -> materiel
        (modele) et cameras. Remplace Get-VmsCameraReport, qui lit aussi flux, etats,
        reglages... uniquement pour en extraire le modele.
    .DESCRIPTION
        Un serveur d'enregistrement illisible fait ECHOUER la lecture (pas de repli) :
        ses cameras seraient sinon rangees a tort dans le groupe "Inconnu".
    #>
    $hardware = [System.Collections.Generic.List[object]]::new()
    $recorders = @(Measure-VmsCall 'Groupes par modele / Get-VmsRecordingServer' { Get-VmsRecordingServer -ErrorAction Stop })
    foreach ($rs in $recorders) {
        foreach ($hw in @(Measure-VmsCall "Groupes par modele / Get-VmsHardware ($($rs.Name))" { Get-VmsHardwareCompat -RecordingServer $rs -ErrorAction Stop })) {
            $hardware.Add($hw)
        }
    }
    # Cameras ACTIVES uniquement (comportement historique de l'action) : on ne modifie pas
    # les groupes de cameras desactivees sans que l'utilisateur l'ait demande.
    $cameras = @(Measure-VmsCall 'Groupes par modele / Get-VmsCamera' { Get-VmsCamera -ErrorAction Stop })
    return @(ConvertTo-CameraModelList -Cameras $cameras -Hardware $hardware.ToArray())
}

function Add-CameraGroupMember {
    # Ajout en UN appel si -DeviceId accepte un tableau (documente : [guid[]]), sinon camera par camera
    param([Parameter(Mandatory)] $Group, [Parameter(Mandatory)] [object[]]$Cameras)
    if ($Cameras.Count -eq 0) { return }
    if (Test-VmsParameterIsArray -Command 'Add-VmsDeviceGroupMember' -Parameter 'DeviceId') {
        [guid[]]$ids = @($Cameras | ForEach-Object { [guid]"$($_.Id)" })
        Add-VmsDeviceGroupMember -Group $Group -DeviceId $ids -ErrorAction Stop
    }
    else {
        foreach ($camera in $Cameras) {
            Add-VmsDeviceGroupMember -Group $Group -DeviceId $camera.Id -ErrorAction Stop
        }
    }
}

function Set-CameraGroupByModel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {}
    )

    $gmTotalWatch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        Invoke-CameraGroupByModelCore -Config $Config -Log $Log -Cancel $Cancel -ReportProgress $ReportProgress
    }
    finally {
        Write-ActivityLog ("Groupes par modele : duree totale {0:N1} s" -f $gmTotalWatch.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
}

function Invoke-CameraGroupByModelCore {
    param(
        [hashtable]$Config,
        [scriptblock]$Log,
        [scriptblock]$Cancel,
        [scriptblock]$ReportProgress
    )

    $parentFolderName = $script:T.GM_ParentFolder

    & $Log $script:T.GM_LogRetrieving
    try { $cameras = @(Get-CameraModelList) }
    catch {
        # Rien n'a ete ecrit : on s'arrete plutot que de ranger des cameras sans modele
        Write-ToolkitErrorLog $_ -Context 'Groupes par modele / lecture des cameras' -Level 'WARN'
        & $Log ($script:T.GM_LogReadError -f $_.Exception.Message)
        return
    }
    & $Log ($script:T.GM_LogFound -f $cameras.Count)

    $camerasByModel = @($cameras | Group-Object -Property Model)
    $total          = $camerasByModel.Count
    & $Log ($script:T.GM_LogModels -f $total)

    # Garde-fou : confirmation (ou simulation) AVANT toute ecriture
    $write = Confirm-ServerChange -Config $Config `
        -Message ($script:T.SF_GroupConfirm -f $parentFolderName, $total, $cameras.Count) `
        -ConfirmLabel ($script:T.SF_BtnGroupConfirm -f $total)

    # Lecture seule : le dossier parent existe-t-il deja ?
    $parentFolder = Get-VmsDeviceGroup -Name $parentFolderName -ErrorAction SilentlyContinue
    if (-not $parentFolder -and $write) {
        $parentFolder = New-VmsDeviceGroup -Name $parentFolderName
        & $Log ($script:T.GM_LogParentCreated -f $parentFolderName)
    }

    $done = 0
    foreach ($group in $camerasByModel) {
        if (& $Cancel) { & $Log ($script:T.GM_LogCancelled -f $done, $total) ; break }

        $done++
        & $ReportProgress $done $total

        $model = if ([string]::IsNullOrWhiteSpace($group.Name)) { $script:T.GM_Unknown } else { $group.Name }

        try {
            $deviceGroup = $null
            if ($parentFolder) {
                $deviceGroup = Get-VmsDeviceGroup -ParentGroup $parentFolder -Name $model -ErrorAction SilentlyContinue
            }

            $existingIds = [System.Collections.Generic.HashSet[string]]::new(
                [System.StringComparer]::OrdinalIgnoreCase)
            if ($deviceGroup) {
                Get-VmsDeviceGroupMember -Group $deviceGroup -ErrorAction SilentlyContinue |
                    ForEach-Object { $existingIds.Add($_.Id) | Out-Null }
            }
            $toAdd = @($group.Group | Where-Object { -not $existingIds.Contains($_.Id) })

            if (-not $write) {
                & $Log ($script:T.SF_Simulated -f ($script:T.SF_SimGroup -f $model, $toAdd.Count))
                continue
            }

            if (-not $deviceGroup) {
                $deviceGroup = New-VmsDeviceGroup -ParentGroup $parentFolder -Name $model -ErrorAction Stop
            }
            Measure-VmsCall "Groupes par modele / ajout ($model)" { Add-CameraGroupMember -Group $deviceGroup -Cameras $toAdd }

            & $Log ($script:T.GM_LogModel -f $model, $group.Count)
        }
        catch {
            & $Log ($script:T.GM_LogModelError -f $model, $_.Exception.Message)
        }
    }

    if (& $Cancel) { return }
    if ($write) { & $Log $script:T.GM_LogDone } else { & $Log $script:T.SF_SimDone }
}

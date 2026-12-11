<#
.SYNOPSIS
    Cree dans Milestone des groupes de cameras classes par modele.
.DESCRIPTION
    ACTION QUI MODIFIE LE SERVEUR : protegee par Confirm-ServerChange.
      - Mode simulation : journalise ce qui serait cree, sans rien ecrire.
      - Sinon : demande une confirmation decrivant l'impact avant d'ecrire.
#>

function Set-CameraGroupByModel {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [Parameter()] [scriptblock]$Cancel = { $false },
        [Parameter()] [scriptblock]$ReportProgress = {}
    )

    $parentFolderName = $script:T.GM_ParentFolder

    & $Log $script:T.GM_LogRetrieving
    $cameras = @(Get-VmsCameraReport)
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
            foreach ($camera in $toAdd) {
                Add-VmsDeviceGroupMember -Group $deviceGroup -DeviceId $camera.Id -ErrorAction Stop
            }

            & $Log ($script:T.GM_LogModel -f $model, $group.Count)
        }
        catch {
            & $Log ($script:T.GM_LogModelError -f $model, $_.Exception.Message)
        }
    }

    if (& $Cancel) { return }
    if ($write) { & $Log $script:T.GM_LogDone } else { & $Log $script:T.SF_SimDone }
}

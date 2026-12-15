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

function ConvertTo-DeviceGroupName {
    <#
    .SYNOPSIS
        Pure : nom de groupe Milestone pour un modele. Espaces en trop retires (le
        serveur les supprime, la recherche ne retrouvait alors plus le groupe), "/" et
        "\" remplaces (separateurs de chemin de groupe), caracteres de controle retires.
        Vide => $Fallback.
    #>
    param([AllowNull()] [string]$Model, [string]$Fallback = 'Inconnu')
    $n = "$Model" -replace '[\x00-\x1F]', ' ' -replace '[\\/]', '-' -replace '\s+', ' '
    $n = $n.Trim()
    if (-not $n) { return $Fallback }
    return $n
}

function Find-DeviceGroupByName {
    <#
    .SYNOPSIS
        Pure : groupe dont le nom est EXACTEMENT $Name (sans tenir compte de la casse ni
        des espaces autour). Get-VmsDeviceGroup -Name compare avec -like : un modele
        contenant [ ] * ou ? n'etait jamais retrouve, d'ou "A device group with the
        name ... already exist" a la creation (v5.5.x).
    #>
    param([AllowNull()] [object[]]$Groups, [string]$Name)
    $want = "$Name".Trim()
    foreach ($g in @($Groups | Where-Object { $_ })) {
        if ([string]::Equals("$($g.Name)".Trim(), $want, [StringComparison]::OrdinalIgnoreCase)) { return $g }
    }
    return $null
}

function Get-DeviceGroupChildren {
    # Sous-groupes cameras d'un groupe, relus sur le serveur si -Refresh (cache vide)
    param([Parameter(Mandatory)] $ParentGroup, [switch]$Refresh)
    $folder = $ParentGroup.CameraGroupFolder
    if ($Refresh) { try { $folder.ClearChildrenCache() } catch { Write-ActivityLog "Groupes par modele : cache non vide : $($_.Exception.Message)" -Level 'DEBUG' } }
    return @($folder.CameraGroups | Where-Object { $_ })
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

    # Regroupement sur le NOM DE GROUPE final (espaces, "/", casse) : deux variantes
    # d'ecriture du meme modele vont dans le meme groupe au lieu de se gener.
    $camerasByModel = @($cameras | Group-Object -Property { (ConvertTo-DeviceGroupName -Model $_.Model -Fallback $script:T.GM_Unknown).ToLowerInvariant() })
    $total          = $camerasByModel.Count
    & $Log ($script:T.GM_LogModels -f $total)

    # Garde-fou : confirmation (ou simulation) AVANT toute ecriture
    $write = Confirm-ServerChange -Config $Config `
        -Message ($script:T.SF_GroupConfirm -f $parentFolderName, $total, $cameras.Count) `
        -ConfirmLabel ($script:T.SF_BtnGroupConfirm -f $total)

    # Lecture seule : le dossier parent existe-t-il deja ?
    $parentFolder = Find-DeviceGroupByName -Groups @(Get-VmsDeviceGroup -ErrorAction SilentlyContinue) -Name $parentFolderName
    if (-not $parentFolder -and $write) {
        $parentFolder = New-VmsDeviceGroup -Name $parentFolderName
        & $Log ($script:T.GM_LogParentCreated -f $parentFolderName)
    }

    # Sous-groupes existants lus UNE fois, compares par nom exact (voir Find-DeviceGroupByName)
    $children = @()
    if ($parentFolder) { $children = @(Get-DeviceGroupChildren -ParentGroup $parentFolder) }

    $done = 0
    foreach ($group in $camerasByModel) {
        if (& $Cancel) { & $Log ($script:T.GM_LogCancelled -f $done, $total) ; break }

        $done++
        & $ReportProgress $done $total

        $model = ConvertTo-DeviceGroupName -Model "$(@($group.Group)[0].Model)" -Fallback $script:T.GM_Unknown

        try {
            $deviceGroup = Find-DeviceGroupByName -Groups $children -Name $model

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
                try {
                    $deviceGroup = New-VmsDeviceGroup -ParentGroup $parentFolder -Name $model -ErrorAction Stop
                }
                catch {
                    # Le serveur dit qu'il existe deja (cree entre-temps, ou nom compare
                    # autrement par le serveur) : on relit les sous-groupes et on l'utilise.
                    $children = @(Get-DeviceGroupChildren -ParentGroup $parentFolder -Refresh)
                    $deviceGroup = Find-DeviceGroupByName -Groups $children -Name $model
                    if (-not $deviceGroup) { throw }
                    Write-ActivityLog "Groupes par modele : groupe '$model' deja present, reutilise" -Level 'DEBUG'
                }
                if ($deviceGroup -and -not (Find-DeviceGroupByName -Groups $children -Name $model)) { $children += $deviceGroup }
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

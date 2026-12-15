<#
.SYNOPSIS
    Collecte, sur le serveur Milestone, les donnees brutes du tableau de bord sante.
.DESCRIPTION
    Chaque section est collectee independamment dans son propre try/catch : si une
    section echoue (droits insuffisants, delai depasse, version de SDK...), elle est
    signalee dans Errors et les autres sections restent disponibles.

    Le resultat est analyse par Get-HealthSummary (src/Core/HealthSummary.ps1).
    Les objets retournes sont volontairement simples (Id, Name...) : l'analyse ne
    depend pas des types Milestone, ce qui permet de la tester sans serveur.
#>

function Get-DashboardData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [scriptblock]$Log,
        [switch]$IncludeRetention,
        [switch]$IncludeMac,
        [scriptblock]$Cancel = { $false },
        [scriptblock]$ReportProgress = {}
    )

    $errors = [System.Collections.Generic.List[object]]::new()
    $data = [pscustomobject]@{
        CollectedAt      = Get-Date
        ServerName       = ''
        Cameras          = @()
        Hardware         = @()
        States           = @()
        RecordingServers = @()
        Licenses         = @()
        LicenseDetails   = @()
        LicenseInfo      = $null
        LicenseOverview  = @()
        Retention        = $null
        Errors           = $errors
    }

    $steps = 4 + [int][bool]$IncludeRetention + [int][bool]$IncludeMac
    $script:_DB_Cams = @()

    # Execute une section ; en cas d'echec, journalise et continue.
    $runSection = {
        param([string]$Label, [scriptblock]$Body)
        $script:_DB_Step++
        & $ReportProgress $script:_DB_Step $steps
        & $Log ($script:T.DB_LogStep -f $Label)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try { & $Body }
        catch {
            $msg = $_.Exception.Message
            $errors.Add([pscustomobject]@{ Section = $Label; Message = $msg })
            Write-ToolkitErrorLog $_ -Context "Tableau de bord / $Label" -Level 'WARN'
            & $Log ($script:T.DB_LogSectionErr -f $Label, $msg)
        }
        Write-ActivityLog ("Tableau de bord / {0} : {1:N1} s" -f $Label, $sw.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
    $script:_DB_Step = 0
    # Duree totale (DEBUG) : ecrite meme si la collecte s'arrete en cours (annulation)
    $dbTotalWatch = [System.Diagnostics.Stopwatch]::StartNew()
    try {

        # --- Serveur de gestion (nom affiche dans le rapport)
        try { $data.ServerName = "$((Get-VmsManagementServer -ErrorAction Stop).Name)" }
        catch { Write-ActivityLog "Tableau de bord : nom du serveur de gestion indisponible : $($_.Exception.Message)" -Level 'DEBUG' }

        # --- Serveurs d'enregistrement : lus UNE seule fois, reutilises pour le materiel
        # (section Cameras) et pour la section Serveurs (un appel serveur de moins).
        $script:_DB_Recorders = $null
        $script:_DB_RecordersError = $null
        try { $script:_DB_Recorders = @(Measure-VmsCall 'Tableau de bord / Get-VmsRecordingServer' { Get-VmsRecordingServer -ErrorAction Stop }) }
        catch { $script:_DB_RecordersError = $_ }

        # --- Cameras (toutes, y compris desactivees)
        $vmsCameras = @()
        & $runSection $script:T.DB_SectionCameras {
            # Toutes les cameras : par defaut Get-VmsCamera ne renvoie que les cameras actives
            $script:_DB_Cams = @(Measure-VmsCall 'Tableau de bord / Get-VmsCamera' { Get-VmsCameraAllCompat -ErrorAction Stop })
            # Modele, adresse et serveur d'enregistrement : facultatifs (vue Cameras). Un echec
            # ici ne doit pas faire echouer la collecte des cameras.
            $hwByPath = @{}
            $script:_DB_HwCount = @{}
            if ($null -ne $script:_DB_Recorders) {
                foreach ($rs in $script:_DB_Recorders) {
                    # Un try/catch PAR serveur : un serveur injoignable (site distant, VPN coupe)
                    # ne doit pas vider les details des cameras de tous les autres serveurs.
                    # Materiel desactive inclus (25.2.21+ le filtre par defaut) : une camera
                    # desactivee garde ainsi son modele et son adresse.
                    try {
                        $hwWatch = [System.Diagnostics.Stopwatch]::StartNew()
                        $hwList = @(Measure-VmsCall "Tableau de bord / Get-VmsHardware ($($rs.Name))" { Get-VmsHardwareCompat -RecordingServer $rs -ErrorAction Stop })
                        foreach ($hw in $hwList) {
                            $hwByPath["$($hw.Path)"] = [pscustomobject]@{
                                Id = "$($hw.Id)"; Name = "$($hw.Name)"; Enabled = if ($null -ne $hw.Enabled) { [bool]$hw.Enabled } else { $true }
                                Model = "$($hw.Model)"; Address = "$($hw.Address)"; Server = "$($rs.Name)"; ServerId = "$($rs.Id)"; Mac = ''
                            }
                        }
                        $script:_DB_HwCount["$($rs.Id)"] = $hwList.Count
                        # Une ligne par serveur : on voit l'analyse avancer sur un site a plusieurs serveurs
                        & $Log ($script:T.DB_LogRecorderHw -f $rs.Name, $hwList.Count, (Format-ToolkitDuration $hwWatch.Elapsed.TotalSeconds))
                    }
                    catch {
                        Write-ActivityLog ("Tableau de bord : details materiel indisponibles pour le serveur d'enregistrement '{0}' : {1}" -f $rs.Name, $_.Exception.Message) -Level 'WARN'
                    }
                }
            }
            else {
                Write-ActivityLog ("Tableau de bord / details materiel : serveurs d'enregistrement indisponibles : {0}" -f $script:_DB_RecordersError.Exception.Message) -Level 'WARN'
            }
            $data.Cameras = @($script:_DB_Cams | ForEach-Object {
                $hw = $hwByPath["$($_.ParentItemPath)"]
                [pscustomobject]@{
                    Id = "$($_.Id)"; Name = $_.Name; Enabled = [bool]$_.Enabled
                    Model = if ($hw) { $hw.Model } else { '' }
                    Address = if ($hw) { $hw.Address } else { '' }
                    RecordingServer = if ($hw) { $hw.Server } else { '' }
                    RecordingServerId = if ($hw) { $hw.ServerId } else { '' }
                    HardwareId = if ($hw) { $hw.Id } else { '' }
                    HardwareName = if ($hw) { $hw.Name } else { '' }
                    Mac = ''
                }
            })
            # Boitiers (materiel) : base de la carte "Materiel" et des statistiques par modele
            $data.Hardware = @($hwByPath.Values | Sort-Object Name)
        }
        if (& $Cancel) { return $data }

        # --- Adresses MAC (optionnel) : un appel par boitier ACTIF, plusieurs a la fois
        if ($IncludeMac) {
            & $runSection $script:T.DB_SectionMac {
                $macById = Get-DashboardHardwareMac -Hardware @($data.Hardware | Where-Object { $_.Enabled }) -Log $Log -Cancel $Cancel
                foreach ($h in $data.Hardware) { if ($macById.ContainsKey($h.Id)) { $h.Mac = $macById[$h.Id] } }
                foreach ($c in $data.Cameras) { if ($c.HardwareId -and $macById.ContainsKey($c.HardwareId)) { $c.Mac = $macById[$c.HardwareId] } }
            }
        }
        $vmsCameras = @($script:_DB_Cams | Where-Object { $_ })
        if (& $Cancel) { return $data }

        # --- Etat temps reel (Event Server) : delai limite si le module le permet (25.2.38+).
        # UN seul appel pour tout (cameras ET serveurs d'enregistrement) : les etats sont
        # ensuite retrouves par identifiant (Get-HealthSummary).
        & $runSection $script:T.DB_SectionStates {
            # Module ancien (< 25.2.38) : pas de delai limite, on previent dans le journal
            if (-not (Test-VmsCommandParameter -Command 'Get-ItemState' -Parameter 'Timeout')) { & $Log ("AVERTISSEMENT: " + $script:T.DB_OldItemStateModule) }
            $data.States = @(Measure-VmsCall 'Tableau de bord / Get-ItemState' { Get-VmsItemStateCompat -ErrorAction Stop } | ForEach-Object {
                [pscustomobject]@{ Id = "$($_.FQID.ObjectId)"; State = "$($_.State)"; Source = 'EventServer' }
            })
        }
        if (& $Cancel) { return $data }

        # --- Cameras actives absentes de l'Event Server : on demande leur etat a LEUR
        # serveur d'enregistrement (meme source que "Etat detaille"), au lieu d'afficher
        # "Etat inconnu" alors que la camera fonctionne (constat sur site, v5.5.2).
        $data.States = @($data.States) + @(Get-DashboardRecorderStates -Data $data -Recorders $script:_DB_Recorders -Log $Log -Cancel $Cancel)
        if (& $Cancel) { return $data }

        # --- Serveurs d'enregistrement (deja lus plus haut ; l'erreur eventuelle est signalee ici)
        & $runSection $script:T.DB_SectionServers {
            if ($null -eq $script:_DB_Recorders) { throw $script:_DB_RecordersError }
            $data.RecordingServers = @(foreach ($rs in $script:_DB_Recorders) {
                if (& $Cancel) { break }
                [pscustomobject]@{
                    Id            = "$($rs.Id)"
                    Name          = "$($rs.Name)"
                    HostName      = "$($rs.HostName)"
                    Enabled       = if ($null -ne $rs.Enabled) { [bool]$rs.Enabled } else { $true }
                    HardwareCount = if ($script:_DB_HwCount.ContainsKey("$($rs.Id)")) { [int]$script:_DB_HwCount["$($rs.Id)"] } else { $null }
                    Storages      = @(Get-DashboardRecorderStorage -RecordingServer $rs -Log $Log)
                }
            })
        }
        if (& $Cancel) { return $data }

        # --- Licences (noms Vms depuis 25.1.39, repli sur les anciens noms)
        & $runSection $script:T.DB_SectionLicenses {
            $data.Licenses = @(Measure-VmsCall 'Tableau de bord / licences' { Get-VmsLicensedProductsCompat -ErrorAction Stop } | ForEach-Object {
                [pscustomobject]@{
                    Name = $_.DisplayName; ExpirationDate = $_.ExpirationDate; Slc = "$($_.Slc)"
                    CarePlus = $_.CarePlus; CarePremium = $_.CarePremium
                }
            })
            # Detail facultatif : son absence ne doit pas faire perdre la liste des produits
            try {
                $data.LicenseDetails = @(Measure-VmsCall 'Tableau de bord / details licences' { Get-VmsLicenseDetailsCompat -ErrorAction SilentlyContinue } | ForEach-Object {
                    [pscustomobject]@{
                        LicenseType = $_.LicenseType; Activated = $_.Activated
                        InGrace = $_.InGrace; NotLicensed = $_.NotLicensed
                        GraceExpired = $_.GraceExpired; ChangesWithoutActivation = "$($_.ChangesWithoutActivation)"
                    }
                })
            }
            catch { Write-ActivityLog "Tableau de bord : details de licence indisponibles : $($_.Exception.Message)" -Level 'DEBUG' }
            # Produit principal et niveau Care (facultatif, VMS 2020 R2+)
            try {
                $info = @(Measure-VmsCall 'Tableau de bord / informations licence' { Get-VmsLicenseInfoCompat -ErrorAction Stop }) | Select-Object -First 1
                if ($info) {
                    $data.LicenseInfo = [pscustomobject]@{
                        DisplayName = "$($info.DisplayName)"; Slc = "$($info.Slc)"; Sku = "$($info.Sku)"
                        CareLevel = "$($info.CareLevel)"; CareId = "$($info.CareId)"
                    }
                }
            }
            catch { Write-ActivityLog "Tableau de bord : informations de licence indisponibles : $($_.Exception.Message)" -Level 'DEBUG' }
            # Utilisation par type de licence ("369 out of 6000"), facultatif
            try {
                $data.LicenseOverview = @(Measure-VmsCall 'Tableau de bord / vue d ensemble licences' { Get-VmsLicenseOverviewCompat -ErrorAction Stop } | ForEach-Object {
                    [pscustomobject]@{ LicenseType = "$($_.LicenseType)"; Activated = "$($_.Activated)" }
                })
            }
            catch { Write-ActivityLog "Tableau de bord : vue d'ensemble des licences indisponible : $($_.Exception.Message)" -Level 'DEBUG' }
        }
        if (& $Cancel) { return $data }

        # --- Retention (optionnelle : interroge chaque camera, plus long)
        if ($IncludeRetention) {
            & $runSection $script:T.DB_SectionRetention {
                $enabledCams = @($vmsCameras | Where-Object { $_.Enabled })
                $idByPath = @{}
                foreach ($c in $enabledCams) { $idByPath[$c.Path] = "$($c.Id)" }
                $data.Retention = @()
                if ($enabledCams.Count -gt 0) {
                    # Un seul appel avec tous les chemins : le parallelisme du module est vraiment
                    # utilise (en pipeline, il traitait les cameras une par une)
                    $data.Retention = @(Measure-VmsCall 'Tableau de bord / Get-PlaybackInfo' { Get-ToolkitPlaybackInfo -Cameras $enabledCams -Log $Log } | ForEach-Object {
                        [pscustomobject]@{
                            Id    = $idByPath[$_.Path]
                            Begin = if ($_.Begin) { $_.Begin.ToLocalTime() } else { $null }
                            End   = if ($_.End)   { $_.End.ToLocalTime() }   else { $null }
                        }
                    })
                }
            }
        }

        & $ReportProgress $steps $steps
        return $data
    }
    finally {
        Write-ActivityLog ("Tableau de bord : duree totale {0:N1} s" -f $dbTotalWatch.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
}

function ConvertTo-DashboardRecorderState {
    <#
    .SYNOPSIS
        Pure : etat "Event Server" equivalent a une categorie de "Etat detaille".
        Ok / StorageIssue = la camera repond ; NoConnection / NotStreaming / NotLicensed /
        HardwareUnreachable = elle ne repond pas ; NotStarted / Unknown = on ne sait pas ($null).
    #>
    param([string]$Category)
    if ($Category -in @('Ok', 'StorageIssue')) { return 'Responding' }
    if ($Category -in @('NoConnection', 'NotStreaming', 'NotLicensed', 'HardwareUnreachable')) { return 'NotResponding' }
    return $null
}

function Get-DashboardMissingStateCameras {
    <#
    .SYNOPSIS
        Pure : cameras ACTIVES sans etat dans Data.States, par Id de serveur d'enregistrement.
    #>
    param([Parameter(Mandatory)] $Data)
    $known = @{}
    foreach ($s in @($Data.States | Where-Object { $_ -and $_.Id })) { $known["$($s.Id)".ToLowerInvariant()] = $true }
    $byRecorder = @{}
    foreach ($c in @($Data.Cameras | Where-Object { $_ -and $_.Enabled })) {
        if ($known.ContainsKey("$($c.Id)".ToLowerInvariant())) { continue }
        $rid = "$($c.RecordingServerId)".ToLowerInvariant()
        if (-not $rid) { continue }
        if (-not $byRecorder.ContainsKey($rid)) { $byRecorder[$rid] = [System.Collections.Generic.List[object]]::new() }
        $byRecorder[$rid].Add($c)
    }
    return $byRecorder
}

function Get-DashboardRecorderStates {
    <#
    .SYNOPSIS
        Etat des cameras actives que l'Event Server n'a pas signalees, demande aux seuls
        serveurs d'enregistrement concernes. Renvoie des objets @{ Id; State; Source =
        'Recorder' }. Un serveur qui ne repond pas laisse ses cameras "inconnues".
    #>
    param($Data, [object[]]$Recorders, [scriptblock]$Log = {}, [scriptblock]$Cancel = { $false })
    $missing = Get-DashboardMissingStateCameras -Data $Data
    if ($missing.Count -eq 0 -or -not $Recorders) { return @() }
    $count = 0; foreach ($v in $missing.Values) { $count += $v.Count }
    & $Log ($script:T.DB_LogRecorderFallback -f $count)
    $found = 0
    $out = foreach ($rs in @($Recorders | Where-Object { $_ -and $missing.ContainsKey("$($_.Id)".ToLowerInvariant()) })) {
        if (& $Cancel) { break }
        $want = @{}
        foreach ($c in $missing["$($rs.Id)".ToLowerInvariant()]) { $want["$($c.Id)".ToLowerInvariant()] = $true }
        try {
            $statuses = @(Measure-VmsCall "Tableau de bord / statut ($($rs.Name))" { Get-RecorderCameraStatus -RecordingServer $rs })
            foreach ($st in $statuses) {
                $entry = ConvertTo-CameraStatusEntry -Status $st -RecorderName "$($rs.Name)"
                if (-not $want.ContainsKey($entry.DeviceId)) { continue }
                $state = ConvertTo-DashboardRecorderState (Get-CameraStatusCategory -Entry $entry)
                if (-not $state) { continue }
                $found++
                [pscustomobject]@{ Id = $entry.DeviceId; State = $state; Source = 'Recorder'; Recording = [bool]$entry.Recording }
            }
        }
        catch {
            Write-ActivityLog ("Tableau de bord : etat des cameras du serveur '{0}' indisponible : {1}" -f $rs.Name, $_.Exception.Message) -Level 'WARN'
        }
    }
    & $Log ($script:T.DB_LogRecorderFallbackDone -f $found, $count)
    return @($out)
}

function Get-DashboardHardwareMac {
    <#
    .SYNOPSIS
        Adresse MAC de chaque boitier (Get-HardwareSetting), plusieurs boitiers a la fois.
        Retourne @{ <Id du boitier> = 'AA:BB:...' }. Un boitier qui ne repond pas est
        simplement absent du resultat (l'analyse continue).
    #>
    param(
        [AllowEmptyCollection()] [object[]]$Hardware,
        [Parameter(Mandatory)] [scriptblock]$Log,
        [scriptblock]$Cancel = { $false }
    )
    $result = @{}
    $list = @($Hardware | Where-Object { $_ -and $_.Id })
    if ($list.Count -eq 0) { return $result }
    # Bloc AUTONOME (execute dans le pool de runspaces) : voir src/Core/ParallelRunner.ps1
    $work = {
        param($Item, $Shared)
        [void]$Shared
        $hw = Get-VmsHardware -Id $Item -ErrorAction Stop
        "$((Get-HardwareSetting -Hardware $hw -ErrorAction Stop).MacAddress)"
    }
    $total = $list.Count
    $stats = @{ Failed = 0 }
    $onResult = {
        param($r)
        if ($r.Error) { $stats.Failed++; Write-ActivityLog ("Tableau de bord : MAC du boitier {0} indisponible : {1}" -f $r.Item, $r.Error) -Level 'DEBUG' }
        elseif ("$($r.Result)".Trim()) { $result["$($r.Item)"] = (ConvertTo-ToolkitMacText "$($r.Result)") }
    }
    $onProgress = {
        param($done, $count)
        if (Test-ToolkitProgressStep -Done $done -Total $count) {
            Write-ToolkitItemProgress ($script:T.DB_LogMacProgress -f $done, $count) -Log $Log
        }
    }
    $null = Invoke-ToolkitParallel -InputObject @($list | ForEach-Object { "$($_.Id)" }) -ScriptBlock $work `
        -ThrottleLimit (Get-ToolkitParallelism) -Modules (Get-ToolkitParallelModulePath) `
        -Cancel $Cancel -OnResult $onResult -OnProgress $onProgress -Name 'Adresses MAC'
    & $Log ($script:T.DB_LogMacDone -f $result.Count, $total)
    if ($stats.Failed -gt 0) { & $Log ("AVERTISSEMENT: " + ($script:T.DB_LogMacFailed -f $stats.Failed)) }
    return $result
}

function ConvertTo-ToolkitMacText {
    # Pure : "00408CFA1234" ou "00-40-8c-fa-12-34" -> "00:40:8C:FA:12:34" (inchange si autre format)
    param([string]$Value)
    $hex = ("$Value" -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    if ($hex.Length -ne 12) { return "$Value".Trim() }
    return (($hex -split '(..)' | Where-Object { $_ }) -join ':')
}

function Get-DashboardRecorderStorage {
    <#
    .SYNOPSIS
        Stockages d'un serveur d'enregistrement : taille maximale, retention configuree et
        espace utilise (en Mo). Au mieux : un serveur injoignable donne une liste vide
        (journalisee), une valeur illisible donne $null (affichee "inconnu").
    .NOTES
        Espace utilise : methode ReadStorageInformation() du MIP SDK (guide officiel
        MilestonePSTools "working-with-storage"). MaxSize et UsedSpace sont en Mo.
    #>
    param([Parameter(Mandatory)] $RecordingServer, [scriptblock]$Log = {})
    $list = [System.Collections.Generic.List[object]]::new()
    try {
        $storages = @(Measure-VmsCall "Tableau de bord / Get-VmsStorage ($($RecordingServer.Name))" { Get-VmsStorage -RecordingServer $RecordingServer -ErrorAction Stop })
    }
    catch {
        Write-ActivityLog ("Tableau de bord : stockages indisponibles pour '{0}' : {1}" -f $RecordingServer.Name, $_.Exception.Message) -Level 'WARN'
        return @()
    }
    foreach ($st in $storages) {
        $used = $null; $retention = $null; $archives = 0
        try {
            $info = $st.ReadStorageInformation()
            $v = $info.GetProperty('UsedSpace') -as [double]
            if ($null -ne $v) { $used = $v }
        }
        catch { Write-ActivityLog ("Stockage '{0}' ({1}) : espace utilise illisible : {2}" -f $st.Name, $RecordingServer.Name, $_.Exception.Message) -Level 'DEBUG' }
        try { $retention = ($st | Get-VmsStorageRetention -ErrorAction Stop).TotalDays }
        catch { Write-ActivityLog ("Stockage '{0}' : retention illisible : {1}" -f $st.Name, $_.Exception.Message) -Level 'DEBUG' }
        try { $archives = @($st | Get-VmsArchiveStorage -ErrorAction Stop).Count }
        catch { Write-ActivityLog ("Stockage '{0}' : archives illisibles : {1}" -f $st.Name, $_.Exception.Message) -Level 'DEBUG' }
        $list.Add([pscustomobject]@{
            Name          = "$($st.Name)"
            IsDefault     = [bool]$st.IsDefault
            MaxSizeMB     = ($st.MaxSize -as [double])
            UsedMB        = $used
            RetentionDays = $retention
            Archives      = $archives
        })
    }
    & $Log ($script:T.DB_LogRecorderStorage -f $RecordingServer.Name, $list.Count)
    return $list.ToArray()
}

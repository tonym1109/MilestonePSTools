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
        [scriptblock]$Cancel = { $false },
        [scriptblock]$ReportProgress = {}
    )

    $errors = [System.Collections.Generic.List[object]]::new()
    $data = [pscustomobject]@{
        CollectedAt      = Get-Date
        ServerName       = ''
        Cameras          = @()
        States           = @()
        RecordingServers = @()
        Licenses         = @()
        LicenseDetails   = @()
        Retention        = $null
        Errors           = $errors
    }

    $steps = if ($IncludeRetention) { 5 } else { 4 }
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

    # --- Serveur de gestion (nom affiche dans le rapport)
    try { $data.ServerName = "$((Get-VmsManagementServer -ErrorAction Stop).Name)" }
    catch { Write-ActivityLog "Tableau de bord : nom du serveur de gestion indisponible : $($_.Exception.Message)" -Level 'DEBUG' }

    # --- Cameras (toutes, y compris desactivees)
    $vmsCameras = @()
    & $runSection $script:T.DB_SectionCameras {
        # -EnableFilter All : par defaut Get-VmsCamera ne renvoie que les cameras actives.
        # Repli sans le parametre pour les anciennes versions du module.
        try   { $script:_DB_Cams = @(Get-VmsCamera -EnableFilter All -ErrorAction Stop) }
        catch [System.Management.Automation.ParameterBindingException] {
            $script:_DB_Cams = @(Get-VmsCamera -ErrorAction Stop)
        }
        # Modele, adresse et serveur d'enregistrement : facultatifs (vue Cameras). Un echec
        # ici ne doit pas faire echouer la collecte des cameras.
        $hwByPath = @{}
        try {
            foreach ($rs in @(Get-VmsRecordingServer -ErrorAction Stop)) {
                # Un try/catch PAR serveur : un serveur injoignable (site distant, VPN coupe)
                # ne doit pas vider les details des cameras de tous les autres serveurs.
                try {
                    foreach ($hw in @(Get-VmsHardware -RecordingServer $rs -ErrorAction Stop)) {
                        $hwByPath["$($hw.Path)"] = [pscustomobject]@{ Model = "$($hw.Model)"; Address = "$($hw.Address)"; Server = "$($rs.Name)" }
                    }
                }
                catch {
                    Write-ActivityLog ("Tableau de bord : details materiel indisponibles pour le serveur d'enregistrement '{0}' : {1}" -f $rs.Name, $_.Exception.Message) -Level 'WARN'
                }
            }
        }
        catch { Write-ToolkitErrorLog $_ -Context 'Tableau de bord / details materiel' -Level 'WARN' }
        $data.Cameras = @($script:_DB_Cams | ForEach-Object {
            $hw = $hwByPath["$($_.ParentItemPath)"]
            [pscustomobject]@{
                Id = "$($_.Id)"; Name = $_.Name; Enabled = [bool]$_.Enabled
                Model = if ($hw) { $hw.Model } else { '' }
                Address = if ($hw) { $hw.Address } else { '' }
                RecordingServer = if ($hw) { $hw.Server } else { '' }
            }
        })
    }
    $vmsCameras = @($script:_DB_Cams | Where-Object { $_ })
    if (& $Cancel) { return $data }

    # --- Etat temps reel (Event Server)
    & $runSection $script:T.DB_SectionStates {
        $data.States = @(Get-ItemState -CamerasOnly -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{ Id = "$($_.FQID.ObjectId)"; State = "$($_.State)" }
        })
    }
    if (& $Cancel) { return $data }

    # --- Serveurs d'enregistrement
    & $runSection $script:T.DB_SectionServers {
        $data.RecordingServers = @(Get-VmsRecordingServer -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{ Name = $_.Name }
        })
    }
    if (& $Cancel) { return $data }

    # --- Licences
    & $runSection $script:T.DB_SectionLicenses {
        $data.Licenses = @(Get-LicensedProducts -ErrorAction Stop | ForEach-Object {
            [pscustomobject]@{ Name = $_.DisplayName; ExpirationDate = $_.ExpirationDate }
        })
        $data.LicenseDetails = @(Get-LicenseDetails -ErrorAction SilentlyContinue | ForEach-Object {
            [pscustomobject]@{
                LicenseType = $_.LicenseType; Activated = $_.Activated
                InGrace = $_.InGrace; NotLicensed = $_.NotLicensed
            }
        })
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
                $data.Retention = @($enabledCams | Get-PlaybackInfo -Parallel -ErrorAction Stop | ForEach-Object {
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

<#
.SYNOPSIS
    Analyse de sante du parc video : transforme les donnees brutes collectees sur le
    serveur (voir src/Actions/Get-DashboardData.ps1) en indicateurs et en
    "points d'attention" classes par gravite.
.DESCRIPTION
    Fonctions PURES : aucune dependance a Milestone ni a WPF. On peut donc les tester
    avec des donnees fictives (tests/HealthSummary.Tests.ps1).

    Les messages ne sont PAS rediges ici : chaque point d'attention porte une cle de
    traduction (MessageKey) et ses arguments (Args). L'interface les traduit dans la
    langue choisie. Ainsi l'analyse reste independante de la langue.
#>

# Ordre de tri des gravites (la plus grave d'abord)
$script:SeverityRank = @{ Critical = 0; Warning = 1; Info = 2 }

function New-HealthIssue {
    param(
        [Parameter(Mandatory)] [ValidateSet('Critical', 'Warning', 'Info')] [string]$Severity,
        [Parameter(Mandatory)] [string]$Category,
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Subject,
        [Parameter(Mandatory)] [string]$MessageKey,
        [object[]]$MessageArgs = @(),
        # Filtre de la page Cameras ouvert par le lien "Voir la liste" (Offline, Unknown...)
        [string]$Filter = ''
    )
    [pscustomobject]@{
        Severity   = $Severity
        Category   = $Category
        Subject    = $Subject
        MessageKey = $MessageKey
        Args       = $MessageArgs
        Filter     = $Filter
    }
}

function Format-HealthNameList {
    # Pure : "A, B, C (+4)" : les premiers noms d'une liste, puis le nombre restant
    param([AllowEmptyCollection()] [string[]]$Names = @(), [int]$Max = 3)
    $list = @($Names | Where-Object { $_ })
    if ($list.Count -le $Max) { return ($list -join ', ') }
    return ('{0} (+{1})' -f (($list | Select-Object -First $Max) -join ', '), ($list.Count - $Max))
}

function ConvertTo-HealthDate {
    <#
    .SYNOPSIS
        Pure : date d'une licence ou d'un contrat Care ; $null si absente, perpetuelle
        ("N/A", "Unrestricted") ou illisible.
    #>
    param([AllowNull()] $Raw)
    if ($null -eq $Raw -or "$Raw".Trim() -in @('', 'N/A', 'Unrestricted')) { return $null }
    if ($Raw -is [datetime]) { return $Raw }
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParse("$Raw", [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref]$parsed)) { return $parsed }
    return $null
}

function ConvertFrom-LicenseUsageText {
    <#
    .SYNOPSIS
        Pure : "369 out of 6000" -> @{ Used = 369; Total = 6000 } (Total $null si absent).
    #>
    param([AllowNull()] [AllowEmptyString()] [string]$Text)
    $m = [regex]::Matches("$Text", '\d+')
    $used  = if ($m.Count -ge 1) { [int]$m[0].Value } else { $null }
    $total = if ($m.Count -ge 2) { [int]$m[1].Value } else { $null }
    return @{ Used = $used; Total = $total }
}

function Get-RecorderStateKind {
    <#
    .SYNOPSIS
        Pure : etat Event Server d'un serveur ("Server Responding", "Server Not Responding"...)
        -> Online / Offline / Unknown.
    #>
    param([AllowNull()] [AllowEmptyString()] [string]$State)
    if (-not $State) { return 'Unknown' }
    if ($State -match '(?i)not\s*responding|stopped|error|offline|disconnected') { return 'Offline' }
    if ($State -match '(?i)responding|running|online|started') { return 'Online' }
    return 'Unknown'
}

function Format-StorageSize {
    <#
    .SYNOPSIS
        Pure : taille en Mo -> texte lisible ("350 Go", "1,2 To"). Unites de $Strings
        (UNIT_GB / UNIT_TB), "?" si inconnue.
    #>
    param([AllowNull()] $MB, [hashtable]$Strings = @{})
    if ($null -eq $MB -or "$MB" -eq '') { return '?' }
    $gb = [double]$MB / 1024
    $unitGb = if ($Strings['UNIT_GB']) { $Strings['UNIT_GB'] } else { 'GB' }
    $unitTb = if ($Strings['UNIT_TB']) { $Strings['UNIT_TB'] } else { 'TB' }
    if ($gb -ge 1024) { return ('{0:N1} {1}' -f ($gb / 1024), $unitTb) }
    return ('{0:N0} {1}' -f $gb, $unitGb)
}

function Format-RecorderStorageLine {
    <#
    .SYNOPSIS
        Pure : "Local default (par defaut) : 1,2 To / 2,0 To - retention 30 j + 1 archive(s)".
    #>
    param([Parameter(Mandatory)] $Storage, [hashtable]$Strings = @{})
    $name = "$($Storage.Name)"
    if ($Storage.IsDefault -and $Strings['HS_StorageDefault']) { $name += ' ' + $Strings['HS_StorageDefault'] }
    $used = Format-StorageSize $Storage.UsedMB -Strings $Strings
    $max  = Format-StorageSize $Storage.MaxSizeMB -Strings $Strings
    $ret  = if ($null -ne $Storage.RetentionDays) { [Math]::Round([double]$Storage.RetentionDays, 1) } else { '?' }
    $tpl  = if ($Strings['HS_StorageLine']) { $Strings['HS_StorageLine'] } else { '{0}: {1} / {2} - {3} d' }
    $line = $tpl -f $name, $used, $max, $ret
    if ($Storage.Archives -gt 0 -and $Strings['HS_StorageArchives']) { $line += ' ' + ($Strings['HS_StorageArchives'] -f $Storage.Archives) }
    return $line
}

function Get-StorageUsagePercent {
    <# .SYNOPSIS Pure : occupation d'un stockage en % (0-100), $null si inconnue. #>
    param([Parameter(Mandatory)] $Storage)
    if ($null -eq $Storage.UsedMB -or -not ($Storage.MaxSizeMB -gt 0)) { return $null }
    return [Math]::Min(100, [Math]::Round(100.0 * [double]$Storage.UsedMB / [double]$Storage.MaxSizeMB))
}

function Get-RecorderHealthRows {
    <#
    .SYNOPSIS
        Pure : une ligne par serveur d'enregistrement (etat, cameras, materiel, stockages,
        retention minimale observee) a partir des donnees de Get-DashboardData.
    #>
    param([Parameter(Mandatory)] $Data, [datetime]$Now = (Get-Date))
    $stateById = @{}
    foreach ($st in @($Data.States | Where-Object { $_ })) {
        if ($st.Id) { $stateById["$($st.Id)".ToLowerInvariant()] = "$($st.State)" }
    }
    $retById = @{}
    foreach ($r in @($Data.Retention | Where-Object { $_ })) {
        if ($r.Id -and $r.Begin -and $r.End) { $retById["$($r.Id)".ToLowerInvariant()] = ([datetime]$r.End - [datetime]$r.Begin).TotalDays }
    }
    $cameras = @($Data.Cameras | Where-Object { $_ })
    foreach ($rs in @($Data.RecordingServers | Where-Object { $_ })) {
        $rsId = "$($rs.Id)".ToLowerInvariant()
        # Cameras du serveur : par identifiant si connu, sinon par nom
        $cams = @($cameras | Where-Object {
            ($rsId -and $_.PSObject.Properties['RecordingServerId'] -and "$($_.RecordingServerId)".ToLowerInvariant() -eq $rsId) -or
            (-not ($_.PSObject.Properties['RecordingServerId'] -and $_.RecordingServerId) -and $_.RecordingServer -and $_.RecordingServer -eq $rs.Name)
        })
        $enabled = @($cams | Where-Object { $_.Enabled })
        $online = 0; $offline = 0
        $retDays = [System.Collections.Generic.List[double]]::new()
        foreach ($c in $enabled) {
            $k = "$($c.Id)".ToLowerInvariant()
            if ($stateById.ContainsKey($k)) { if ($stateById[$k] -eq 'Responding') { $online++ } else { $offline++ } }
            if ($retById.ContainsKey($k)) { $retDays.Add($retById[$k]) }
        }
        $enabledFlag = if ($rs.PSObject.Properties['Enabled'] -and $null -ne $rs.Enabled) { [bool]$rs.Enabled } else { $true }
        $state = if (-not $enabledFlag) { 'Disabled' }
                 elseif ($rsId -and $stateById.ContainsKey($rsId)) { Get-RecorderStateKind $stateById[$rsId] }
                 else { 'Unknown' }
        [pscustomobject]@{
            Id             = "$($rs.Id)"
            Name           = "$($rs.Name)"
            HostName       = if ($rs.PSObject.Properties['HostName']) { "$($rs.HostName)" } else { '' }
            State          = $state
            CamerasTotal   = $cams.Count
            CamerasEnabled = $enabled.Count
            CamerasOnline  = $online
            CamerasOffline = $offline
            HardwareCount  = if ($rs.PSObject.Properties['HardwareCount']) { $rs.HardwareCount } else { $null }
            Storages       = @(if ($rs.PSObject.Properties['Storages']) { @($rs.Storages | Where-Object { $_ }) })
            MinRetentionDays = if ($retDays.Count) { [Math]::Round(($retDays | Measure-Object -Minimum).Minimum, 1) } else { $null }
        }
    }
}

function Get-LicenseHealthInfo {
    <#
    .SYNOPSIS
        Pure : detail des licences (produit, Care, utilisation par type, produits).
    #>
    param([Parameter(Mandatory)] $Data, [datetime]$Now = (Get-Date))
    $detailsByType = @{}
    foreach ($d in @($Data.LicenseDetails | Where-Object { $_ })) { $detailsByType["$($d.LicenseType)"] = $d }

    $types = [System.Collections.Generic.List[object]]::new()
    $seen = @{}
    $addType = {
        param([string]$Type, $Overview, $Detail)
        $u = if ($Overview) { ConvertFrom-LicenseUsageText "$($Overview.Activated)" } else { @{ Used = $null; Total = $null } }
        $toInt = { param($v) $n = 0; if ([int]::TryParse("$v", [ref]$n)) { $n } else { $null } }
        $pct = if ($null -ne $u.Used -and $u.Total -gt 0) { [Math]::Round(100.0 * $u.Used / $u.Total) } else { $null }
        $types.Add([pscustomobject]@{
            LicenseType  = $Type
            Used         = $u.Used
            Total        = $u.Total
            Percent      = $pct
            Activated    = if ($Detail) { & $toInt $Detail.Activated } else { $null }
            InGrace      = if ($Detail) { & $toInt $Detail.InGrace } else { $null }
            GraceExpired = if ($Detail -and $Detail.PSObject.Properties['GraceExpired']) { & $toInt $Detail.GraceExpired } else { $null }
            NotLicensed  = if ($Detail) { & $toInt $Detail.NotLicensed } else { $null }
            Changes      = if ($Detail -and $Detail.PSObject.Properties['ChangesWithoutActivation']) { "$($Detail.ChangesWithoutActivation)" } else { '' }
        })
        $seen[$Type] = $true
    }
    foreach ($o in @($Data.LicenseOverview | Where-Object { $_ })) { & $addType "$($o.LicenseType)" $o $detailsByType["$($o.LicenseType)"] }
    foreach ($k in $detailsByType.Keys) { if (-not $seen.ContainsKey($k)) { & $addType $k $null $detailsByType[$k] } }

    # Fin du contrat Care : date la plus proche parmi les produits (Care Plus ou Premium)
    $careEnd = $null
    $products = @(foreach ($p in @($Data.Licenses | Where-Object { $_ })) {
        $cp = if ($p.PSObject.Properties['CarePlus']) { ConvertTo-HealthDate $p.CarePlus } else { $null }
        $cr = if ($p.PSObject.Properties['CarePremium']) { ConvertTo-HealthDate $p.CarePremium } else { $null }
        foreach ($d in @($cp, $cr)) { if ($d -and (-not $careEnd -or $d -lt $careEnd)) { $careEnd = $d } }
        $exp = ConvertTo-HealthDate $p.ExpirationDate
        [pscustomobject]@{
            Name       = "$($p.Name)"
            Slc        = if ($p.PSObject.Properties['Slc']) { "$($p.Slc)" } else { '' }
            Expiration = $exp
            DaysLeft   = if ($exp) { [int][Math]::Floor(($exp.Date - $Now.Date).TotalDays) } else { $null }
            CareEnd    = if ($cp) { $cp } else { $cr }
        }
    })
    $info = $Data.LicenseInfo
    [pscustomobject]@{
        Product   = if ($info) { "$($info.DisplayName)" } else { '' }
        Slc       = if ($info) { "$($info.Slc)" } else { '' }
        Sku       = if ($info) { "$($info.Sku)" } else { '' }
        CareLevel = if ($info) { "$($info.CareLevel)" } else { '' }
        CareEnd   = $careEnd
        CareDaysLeft = if ($careEnd) { [int][Math]::Floor(($careEnd.Date - $Now.Date).TotalDays) } else { $null }
        Types     = $types.ToArray()
        Products  = $products
    }
}

function Get-HardwareStats {
    <#
    .SYNOPSIS
        Pure : boitiers (materiel) et statistiques par modele, pour la carte "Materiel".
        Seuls les boitiers ACTIFS et leurs cameras actives sont comptes par modele.
    .PARAMETER Data
        Hardware : @{ Id; Name; Enabled; Model; Address; Server; Mac }
        Cameras  : @{ Id; Enabled; HardwareId }
    .PARAMETER StateById
        Etat temps reel par Id de camera (minuscules) : 'Responding' = en ligne.
    .OUTPUTS
        @{ Total; Enabled; Disabled; ModelCount; Models = @{ Model; Hardware; Cameras;
           Online; Offline; Unknown; Servers } (du plus repandu au moins repandu) }
    #>
    param([Parameter(Mandatory)] $Data, [hashtable]$StateById = @{})
    $all = @($Data.Hardware | Where-Object { $_ })
    $enabledHw = @($all | Where-Object { $_.Enabled })
    $camsByHw = @{}
    foreach ($c in @($Data.Cameras | Where-Object { $_ -and $_.Enabled -and $_.HardwareId })) {
        $k = "$($c.HardwareId)".ToLowerInvariant()
        if (-not $camsByHw.ContainsKey($k)) { $camsByHw[$k] = [System.Collections.Generic.List[object]]::new() }
        $camsByHw[$k].Add($c)
    }
    $models = foreach ($g in @($enabledHw | Group-Object { if ("$($_.Model)".Trim()) { "$($_.Model)".Trim() } else { '?' } })) {
        $cams = @(foreach ($h in $g.Group) { $list = $camsByHw["$($h.Id)".ToLowerInvariant()]; if ($list) { $list } })
        $on = 0; $off = 0; $unk = 0
        foreach ($c in $cams) {
            $k = "$($c.Id)".ToLowerInvariant()
            if (-not $StateById.ContainsKey($k)) { $unk++ }
            elseif ($StateById[$k] -eq 'Responding') { $on++ }
            else { $off++ }
        }
        [pscustomobject]@{
            Model    = $g.Name
            Hardware = $g.Count
            Cameras  = $cams.Count
            Online   = $on
            Offline  = $off
            Unknown  = $unk
            Servers  = @($g.Group | ForEach-Object { "$($_.Server)" } | Where-Object { $_ } | Sort-Object -Unique)
        }
    }
    $sorted = @($models | Sort-Object @{ Expression = 'Hardware'; Descending = $true }, Model)
    [pscustomobject]@{
        Total      = $all.Count
        Enabled    = $enabledHw.Count
        Disabled   = $all.Count - $enabledHw.Count
        ModelCount = $sorted.Count
        Models     = $sorted
    }
}

function Get-HealthSummary {
    <#
    .PARAMETER Data
        Objet produit par Get-DashboardData (ou fictif dans les tests) :
          Cameras          : @{ Id; Name; Enabled }
          States           : @{ Id; State }               (etat temps reel)
          RecordingServers : @{ Id; Name; HostName; Enabled; HardwareCount; Storages }
          Licenses         : @{ Name; ExpirationDate; Slc; CarePlus; CarePremium } ($null/'N/A' = perpetuelle)
          LicenseDetails   : @{ LicenseType; Activated; InGrace; GraceExpired; NotLicensed; ChangesWithoutActivation }
          LicenseInfo      : @{ DisplayName; Slc; Sku; CareLevel; CareId } (facultatif)
          LicenseOverview  : @{ LicenseType; Activated = "369 out of 6000" } (facultatif)
          Retention        : @{ Id; Begin; End } ou $null si non analysee
          Errors           : @{ Section; Message }
    .PARAMETER Thresholds
        @{ licenseWarningDays; retentionWarningDays }
    #>
    param(
        [Parameter(Mandatory)] $Data,
        [System.Collections.IDictionary]$Thresholds = @{ licenseWarningDays = 30; retentionWarningDays = 7 },
        [datetime]$Now = (Get-Date)
    )

    $issues = [System.Collections.Generic.List[object]]::new()

    # ------------------------------------------------------------------ cameras
    $cameras  = @($Data.Cameras | Where-Object { $_ })
    $enabled  = @($cameras | Where-Object { $_.Enabled })
    $stateById = @{}
    foreach ($s in @($Data.States | Where-Object { $_ })) {
        if ($s.Id) { $stateById["$($s.Id)".ToLowerInvariant()] = "$($s.State)" }
    }

    # Etats lus sur le serveur d'enregistrement (camera absente de l'Event Server)
    $fromRecorder = @{}
    foreach ($s in @($Data.States | Where-Object { $_ -and $_.Id -and $_.PSObject.Properties['Source'] -and $_.Source -eq 'Recorder' })) {
        $fromRecorder["$($s.Id)".ToLowerInvariant()] = $s
    }

    $online = 0; $offline = 0; $unknown = 0
    $unknownNames = [System.Collections.Generic.List[string]]::new()
    $recorderNames = [System.Collections.Generic.List[string]]::new()
    $notRecording = 0
    foreach ($cam in $enabled) {
        $key = "$($cam.Id)".ToLowerInvariant()
        if (-not $stateById.ContainsKey($key)) { $unknown++; $unknownNames.Add("$($cam.Name)"); continue }
        if ($fromRecorder.ContainsKey($key)) {
            $recorderNames.Add("$($cam.Name)")
            $rp = $fromRecorder[$key].PSObject.Properties['Recording']
            if ($rp -and -not $rp.Value) { $notRecording++ }
        }
        $state = $stateById[$key]
        if ($state -eq 'Responding') { $online++ }
        else {
            $offline++
            $issues.Add((New-HealthIssue -Severity Critical -Category 'Camera' -Subject $cam.Name `
                -MessageKey 'HS_CamNotResponding' -MessageArgs @($state) -Filter 'Offline'))
        }
    }
    # Un seul point par cas (il peut y avoir des centaines de cameras si l'Event Server
    # ne repond pas) : le sujet donne les premiers noms, le lien ouvre la liste filtree.
    if ($unknown -gt 0) {
        $issues.Add((New-HealthIssue -Severity Warning -Category 'Camera' -Subject (Format-HealthNameList $unknownNames) `
            -MessageKey 'HS_CamUnknown' -MessageArgs @($unknown) -Filter 'Unknown'))
    }
    if ($recorderNames.Count -gt 0) {
        $issues.Add((New-HealthIssue -Severity Info -Category 'Camera' -Subject (Format-HealthNameList $recorderNames) `
            -MessageKey 'HS_CamFromRecorder' -MessageArgs @($recorderNames.Count, $notRecording) -Filter 'Recorder'))
    }

    # ------------------------------------------------------------------ licences
    $licWarnDays = [int]$Thresholds.licenseWarningDays
    $licExpired = 0; $licSoon = 0
    foreach ($lic in @($Data.Licenses | Where-Object { $_ })) {
        $raw = $lic.ExpirationDate
        if ($null -eq $raw -or "$raw" -in @('', 'N/A', 'Unrestricted')) { continue }
        $exp = $null
        if ($raw -is [datetime]) { $exp = $raw }
        else {
            $parsed = [datetime]::MinValue
            if ([datetime]::TryParse("$raw", [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::None, [ref]$parsed)) { $exp = $parsed }
        }
        if (-not $exp) { continue }

        $days = [int][Math]::Floor(($exp.Date - $Now.Date).TotalDays)
        if ($days -lt 0) {
            $licExpired++
            $issues.Add((New-HealthIssue -Severity Critical -Category 'License' -Subject $lic.Name `
                -MessageKey 'HS_LicExpired' -MessageArgs @($exp.ToString('dd/MM/yyyy'))))
        }
        elseif ($days -le $licWarnDays) {
            $licSoon++
            $issues.Add((New-HealthIssue -Severity Warning -Category 'License' -Subject $lic.Name `
                -MessageKey 'HS_LicExpiresSoon' -MessageArgs @($exp.ToString('dd/MM/yyyy'), $days)))
        }
    }

    $inGrace = 0; $notLicensed = 0
    foreach ($d in @($Data.LicenseDetails | Where-Object { $_ })) {
        $g = 0; $n = 0
        [void][int]::TryParse("$($d.InGrace)", [ref]$g)
        [void][int]::TryParse("$($d.NotLicensed)", [ref]$n)
        $inGrace += $g; $notLicensed += $n
        if ($n -gt 0) {
            $issues.Add((New-HealthIssue -Severity Critical -Category 'License' -Subject "$($d.LicenseType)" `
                -MessageKey 'HS_LicNotLicensed' -MessageArgs @($n)))
        }
        if ($g -gt 0) {
            $issues.Add((New-HealthIssue -Severity Warning -Category 'License' -Subject "$($d.LicenseType)" `
                -MessageKey 'HS_LicInGrace' -MessageArgs @($g)))
        }
    }

    # ------------------------------------------------------------------ serveurs
    $recorders = @(Get-RecorderHealthRows -Data $Data -Now $Now)
    foreach ($r in $recorders) {
        if ($r.State -eq 'Offline') {
            $issues.Add((New-HealthIssue -Severity Critical -Category 'Server' -Subject $r.Name `
                -MessageKey 'HS_SrvNotResponding' -MessageArgs @($r.CamerasEnabled)))
        }
        elseif ($r.State -eq 'Disabled') {
            $issues.Add((New-HealthIssue -Severity Info -Category 'Server' -Subject $r.Name -MessageKey 'HS_SrvDisabled'))
        }
    }

    # ------------------------------------------------------------------ licences (detail)
    $licenseInfo = Get-LicenseHealthInfo -Data $Data -Now $Now
    foreach ($t in $licenseInfo.Types) {
        if ($t.GraceExpired -gt 0) {
            $issues.Add((New-HealthIssue -Severity Critical -Category 'License' -Subject $t.LicenseType `
                -MessageKey 'HS_LicGraceExpired' -MessageArgs @($t.GraceExpired)))
        }
        if ($null -ne $t.Percent -and $t.Percent -ge 90) {
            $issues.Add((New-HealthIssue -Severity Warning -Category 'License' -Subject $t.LicenseType `
                -MessageKey 'HS_LicUsageHigh' -MessageArgs @($t.Used, $t.Total, $t.Percent)))
        }
    }
    if ($null -ne $licenseInfo.CareDaysLeft -and $licenseInfo.CareDaysLeft -le $licWarnDays) {
        $careSubject = if ($licenseInfo.Product) { $licenseInfo.Product } else { 'Care' }
        $issues.Add((New-HealthIssue -Severity Info -Category 'License' -Subject $careSubject `
            -MessageKey 'HS_CareEnding' -MessageArgs @($licenseInfo.CareEnd.ToString('dd/MM/yyyy'), $licenseInfo.CareDaysLeft)))
    }

    # ------------------------------------------------------------------ retention
    $retention = $null
    if ($null -ne $Data.Retention) {
        $retWarnDays = [int]$Thresholds.retentionWarningDays
        $nameById = @{}
        foreach ($cam in $enabled) { $nameById["$($cam.Id)".ToLowerInvariant()] = $cam.Name }

        $daysList = [System.Collections.Generic.List[double]]::new()
        $noRec = 0; $short = 0; $stale = 0
        foreach ($r in @($Data.Retention | Where-Object { $_ })) {
            $key = "$($r.Id)".ToLowerInvariant()
            if (-not $nameById.ContainsKey($key)) { continue }   # camera desactivee : ignoree
            $name = $nameById[$key]

            if (-not $r.Begin -or -not $r.End) {
                $noRec++
                $issues.Add((New-HealthIssue -Severity Warning -Category 'Retention' -Subject $name `
                    -MessageKey 'HS_RetNoRecording'))
                continue
            }
            $days = ([datetime]$r.End - [datetime]$r.Begin).TotalDays
            $daysList.Add($days)
            if ($days -lt $retWarnDays) {
                $short++
                $issues.Add((New-HealthIssue -Severity Warning -Category 'Retention' -Subject $name `
                    -MessageKey 'HS_RetShort' -MessageArgs @([Math]::Round($days, 1), $retWarnDays)))
            }
            $hoursSinceLast = ($Now - [datetime]$r.End).TotalHours
            if ($hoursSinceLast -gt 24) {
                $stale++
                # Info et non Warning : une camera en detection de mouvement dans une zone
                # calme peut legitimement ne rien enregistrer pendant 24 h.
                $issues.Add((New-HealthIssue -Severity Info -Category 'Retention' -Subject $name `
                    -MessageKey 'HS_RetStale' -MessageArgs @([int]$hoursSinceLast)))
            }
        }

        $retention = [pscustomobject]@{
            Analyzed    = $daysList.Count + $noRec
            NoRecording = $noRec
            Short       = $short
            Stale       = $stale
            MinDays     = if ($daysList.Count) { [Math]::Round(($daysList | Measure-Object -Minimum).Minimum, 1) } else { $null }
            AvgDays     = if ($daysList.Count) { [Math]::Round(($daysList | Measure-Object -Average).Average, 1) } else { $null }
        }
    }

    # ------------------------------------------------------------------ collecte
    foreach ($e in @($Data.Errors | Where-Object { $_ })) {
        $issues.Add((New-HealthIssue -Severity Info -Category 'Collect' -Subject "$($e.Section)" `
            -MessageKey 'HS_SectionUnavailable' -MessageArgs @("$($e.Message)")))
    }

    $sorted = @($issues | Sort-Object @{ Expression = { $script:SeverityRank[$_.Severity] } }, Category, Subject)

    $status = if (@($sorted | Where-Object Severity -eq 'Critical').Count) { 'Critical' }
              elseif (@($sorted | Where-Object Severity -eq 'Warning').Count) { 'Warning' }
              else { 'OK' }

    [pscustomobject]@{
        Status  = $status
        Cameras = [pscustomobject]@{
            Total    = $cameras.Count
            Enabled  = $enabled.Count
            Disabled = $cameras.Count - $enabled.Count
            Online   = $online
            Offline  = $offline
            Unknown  = $unknown
        }
        RecordingServers = @($Data.RecordingServers | Where-Object { $_ }).Count
        Hardware         = $(if ($Data.PSObject.Properties['Hardware']) { Get-HardwareStats -Data $Data -StateById $stateById } else { $null })
        Recorders        = $recorders
        RecordersOffline = @($recorders | Where-Object { $_.State -eq 'Offline' }).Count
        LicenseInfo      = $licenseInfo
        Licenses = [pscustomobject]@{
            Products     = @($Data.Licenses | Where-Object { $_ }).Count
            Expired      = $licExpired
            ExpiringSoon = $licSoon
            InGrace      = $inGrace
            NotLicensed  = $notLicensed
        }
        Retention = $retention
        Issues    = $sorted
    }
}

function Format-HealthIssue {
    <#
    .SYNOPSIS
        Traduit un point d'attention en texte, avec le dictionnaire de langue fourni.
    #>
    param(
        [Parameter(Mandatory)] $Issue,
        [Parameter(Mandatory)] [hashtable]$Strings
    )
    $template = $Strings[$Issue.MessageKey]
    if (-not $template) { return $Issue.MessageKey }
    try { return ($template -f @($Issue.Args)) } catch { return $template }
}

function Get-HealthAdvice {
    <#
    .SYNOPSIS
        Conseil pour un point d'attention : cle HS_Advice_<cle du message sans "HS_">
        (ex. HS_CamNotResponding -> HS_Advice_CamNotResponding). Chaine vide si aucun.
    #>
    param(
        [Parameter(Mandatory)] $Issue,
        [Parameter(Mandatory)] [hashtable]$Strings
    )
    $short = "$($Issue.MessageKey)" -replace '^HS_', ''
    $advice = $Strings["HS_Advice_$short"]
    if ($advice) { return "$advice" }
    return ''
}

function Get-LicenseMinDays {
    <#
    .SYNOPSIS
        Nombre de jours avant la prochaine expiration de licence (negatif si deja
        expiree). $null si aucune licence n'a de date d'expiration (perpetuelles).
    #>
    param(
        [Parameter(Mandatory)] $Data,
        [datetime]$Now = (Get-Date)
    )
    $min = $null
    foreach ($lic in @($Data.Licenses | Where-Object { $_ })) {
        $raw = $lic.ExpirationDate
        if ($null -eq $raw -or "$raw" -in @('', 'N/A', 'Unrestricted')) { continue }
        $exp = $null
        if ($raw -is [datetime]) { $exp = $raw }
        else {
            $parsed = [datetime]::MinValue
            if ([datetime]::TryParse("$raw", [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::None, [ref]$parsed)) { $exp = $parsed }
        }
        if (-not $exp) { continue }
        $days = [int][Math]::Floor(($exp.Date - $Now.Date).TotalDays)
        if ($null -eq $min -or $days -lt $min) { $min = $days }
    }
    return $min
}

function ConvertTo-HtmlText {
    param([AllowNull()] $Value)
    [System.Net.WebUtility]::HtmlEncode("$Value")
}

function ConvertTo-HealthReportHtml {
    <#
    .SYNOPSIS
        Produit un rapport de sante HTML autonome (lisible dans un navigateur,
        imprimable en PDF) a partir d'un resume Get-HealthSummary.
    #>
    param(
        [Parameter(Mandatory)] $Summary,
        [Parameter(Mandatory)] [hashtable]$Strings,
        [string]$ServerName = '',
        [string]$CompanyName = '',
        [string]$AppVersion = '',
        [datetime]$GeneratedAt = (Get-Date)
    )

    $e = { param($v) ConvertTo-HtmlText $v }
    $statusLabel = $Strings["HS_Status$($Summary.Status)"]
    $statusColor = @{ OK = '#2e7d32'; Warning = '#ef6c00'; Critical = '#c62828' }[$Summary.Status]
    $sevColor    = @{ Critical = '#c62828'; Warning = '#ef6c00'; Info = '#546e7a' }

    $c = $Summary.Cameras
    $cards = @(
        @{ T = $Strings.HS_CardCameras;  V = "$($c.Online) / $($c.Enabled)"; S = ($Strings.HS_CardCamerasSub -f $c.Disabled) }
        @{ T = $Strings.HS_CardOffline;  V = "$($c.Offline)";                S = ($Strings.HS_CardOfflineSub -f $c.Unknown) }
        @{ T = $Strings.HS_CardServers;  V = "$($Summary.RecordingServers)"; S = '' }
        @{ T = $Strings.HS_CardLicenses; V = "$($Summary.Licenses.Expired + $Summary.Licenses.ExpiringSoon)"; S = $Strings.HS_CardLicensesSub }
    )
    if ($Summary.Retention) {
        $minTxt = if ($null -ne $Summary.Retention.MinDays) { "$($Summary.Retention.MinDays) j" } else { '-' }
        $cards += @{ T = $Strings.HS_CardRetention; V = $minTxt; S = ($Strings.HS_CardRetentionSub -f $Summary.Retention.AvgDays) }
    }

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append(@"
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>$(& $e $Strings.HS_ReportTitle)</title>
<style>
 body{font-family:'Segoe UI',Arial,sans-serif;margin:32px;color:#1f2937}
 h1{margin:0 0 4px;font-size:24px} .meta{color:#6b7280;font-size:13px;margin-bottom:20px}
 .status{display:inline-block;padding:6px 14px;border-radius:14px;color:#fff;font-weight:600;background:$statusColor}
 .cards{display:flex;flex-wrap:wrap;gap:12px;margin:20px 0}
 .card{border:1px solid #e5e7eb;border-radius:8px;padding:14px 18px;min-width:150px}
 .card .t{font-size:12px;color:#6b7280;text-transform:uppercase} .card .v{font-size:26px;font-weight:700}
 .card .s{font-size:12px;color:#6b7280}
 table{border-collapse:collapse;width:100%;font-size:13px} th,td{border-bottom:1px solid #e5e7eb;padding:7px 8px;text-align:left}
 th{background:#f3f4f6} .sev{font-weight:600}
 footer{margin-top:28px;color:#9ca3af;font-size:11px}
</style></head><body>
<h1>$(& $e $Strings.HS_ReportTitle)</h1>
<div class="meta">$(& $e $CompanyName) $(if ($CompanyName -and $ServerName) { '&middot;' }) $(& $e $ServerName) &middot; $(& $e $GeneratedAt.ToString('dd/MM/yyyy HH:mm'))</div>
<span class="status">$(& $e $statusLabel)</span>
<div class="cards">
"@)
    foreach ($card in $cards) {
        [void]$sb.Append("<div class='card'><div class='t'>$(& $e $card.T)</div><div class='v'>$(& $e $card.V)</div><div class='s'>$(& $e $card.S)</div></div>`n")
    }
    [void]$sb.Append("</div>`n<h2>$(& $e $Strings.HS_IssuesTitle)</h2>`n")

    if (@($Summary.Issues).Count -eq 0) {
        [void]$sb.Append("<p>$(& $e $Strings.HS_NoIssues)</p>`n")
    }
    else {
        [void]$sb.Append("<table><tr><th>$(& $e $Strings.HS_ColSeverity)</th><th>$(& $e $Strings.HS_ColCategory)</th><th>$(& $e $Strings.HS_ColSubject)</th><th>$(& $e $Strings.HS_ColDetail)</th></tr>`n")
        foreach ($i in $Summary.Issues) {
            $sevTxt = $Strings["HS_Sev$($i.Severity)"]
            $catTxt = $Strings["HS_Cat$($i.Category)"]
            [void]$sb.Append("<tr><td class='sev' style='color:$($sevColor[$i.Severity])'>$(& $e $sevTxt)</td><td>$(& $e $catTxt)</td><td>$(& $e $i.Subject)</td><td>$(& $e (Format-HealthIssue -Issue $i -Strings $Strings))</td></tr>`n")
        }
        [void]$sb.Append("</table>`n")
    }
    # ------------------------------------------------------------- serveurs d'enregistrement
    $recorders = @($Summary.PSObject.Properties['Recorders'] | ForEach-Object { $_.Value } | Where-Object { $_ })
    if ($recorders.Count) {
        $stateColor = @{ Online = '#2e7d32'; Offline = '#c62828'; Disabled = '#6b7280'; Unknown = '#ef6c00' }
        [void]$sb.Append("<h2>$(& $e $Strings.HS_SectionServers)</h2>`n<table><tr><th>$(& $e $Strings.HS_ColServer)</th><th>$(& $e $Strings.HS_ColState)</th><th>$(& $e $Strings.HS_ColCameras)</th><th>$(& $e $Strings.HS_ColHardware)</th><th>$(& $e $Strings.HS_ColStorage)</th><th>$(& $e $Strings.HS_ColRetention)</th></tr>`n")
        foreach ($r in $recorders) {
            $stores = (@($r.Storages) | ForEach-Object { & $e (Format-RecorderStorageLine -Storage $_ -Strings $Strings) }) -join '<br>'
            $hw  = if ($null -ne $r.HardwareCount) { "$($r.HardwareCount)" } else { '-' }
            $ret = if ($null -ne $r.MinRetentionDays) { "$($r.MinRetentionDays) j" } else { '-' }
            [void]$sb.Append("<tr><td><b>$(& $e $r.Name)</b><br><span style='color:#6b7280'>$(& $e $r.HostName)</span></td><td style='color:$($stateColor[$r.State]);font-weight:600'>$(& $e $Strings["HS_SrvState_$($r.State)"])</td><td>$($r.CamerasOnline) / $($r.CamerasEnabled)</td><td>$hw</td><td>$stores</td><td>$ret</td></tr>`n")
        }
        [void]$sb.Append("</table>`n")
    }

    # ------------------------------------------------------------- materiel par modele
    $hwStats = if ($Summary.PSObject.Properties['Hardware']) { $Summary.Hardware } else { $null }
    if ($hwStats -and @($hwStats.Models).Count) {
        [void]$sb.Append("<h2>$(& $e $Strings.HS_SectionHardware)</h2>`n<p>$(& $e ($Strings.HS_HardwareSummary -f $hwStats.Enabled, $hwStats.ModelCount, $hwStats.Disabled))</p>`n")
        [void]$sb.Append("<table><tr><th>$(& $e $Strings.HS_ColModel)</th><th>$(& $e $Strings.HS_ColHardware)</th><th>$(& $e $Strings.HS_ColCameras)</th><th>$(& $e $Strings.HS_ColOffline)</th><th>$(& $e $Strings.HS_ColServer)</th></tr>`n")
        foreach ($m in $hwStats.Models) {
            $offCol = if ($m.Offline -gt 0) { '#c62828' } else { 'inherit' }
            [void]$sb.Append("<tr><td>$(& $e $m.Model)</td><td>$($m.Hardware)</td><td>$($m.Online) / $($m.Cameras)</td><td style='color:$offCol'>$($m.Offline)</td><td>$(& $e ($m.Servers -join ', '))</td></tr>`n")
        }
        [void]$sb.Append("</table>`n")
    }

    # ------------------------------------------------------------- licences
    $li = if ($Summary.PSObject.Properties['LicenseInfo']) { $Summary.LicenseInfo } else { $null }
    if ($li -and ($li.Product -or @($li.Types).Count -or @($li.Products).Count)) {
        [void]$sb.Append("<h2>$(& $e $Strings.HS_SectionLicenses)</h2>`n")
        $head = @()
        if ($li.Product) { $head += "<b>$(& $e $li.Product)</b>" }
        if ($li.Slc)     { $head += "SLC $(& $e $li.Slc)" }
        if ($li.CareLevel) {
            $careTxt = "Care $(& $e $li.CareLevel)"
            if ($li.CareEnd) { $careTxt += ' &middot; ' + (& $e ($Strings.HS_CareUntil -f $li.CareEnd.ToString('dd/MM/yyyy'))) }
            $head += $careTxt
        }
        if ($head.Count) { [void]$sb.Append("<p>$($head -join ' &middot; ')</p>`n") }
        if (@($li.Types).Count) {
            [void]$sb.Append("<table><tr><th>$(& $e $Strings.HS_ColLicType)</th><th>$(& $e $Strings.HS_ColUsage)</th><th>$(& $e $Strings.HS_ColInGrace)</th><th>$(& $e $Strings.HS_ColNotLicensed)</th><th>$(& $e $Strings.HS_ColChanges)</th></tr>`n")
            foreach ($t in $li.Types) {
                $usage = if ($null -ne $t.Total) { "$($t.Used) / $($t.Total)" + $(if ($null -ne $t.Percent) { " ($($t.Percent) %)" }) } elseif ($null -ne $t.Activated) { "$($t.Activated)" } else { '-' }
                $col = if ($t.Percent -ge 90) { '#c62828' } elseif ($t.Percent -ge 75) { '#ef6c00' } else { 'inherit' }
                $fmt = { param($v) if ($null -ne $v) { "$v" } else { '-' } }
                [void]$sb.Append("<tr><td>$(& $e $t.LicenseType)</td><td style='color:$col'>$(& $e $usage)</td><td>$(& $fmt $t.InGrace)</td><td>$(& $fmt $t.NotLicensed)</td><td>$(& $e $(if ($t.Changes) { $t.Changes } else { '-' }))</td></tr>`n")
            }
            [void]$sb.Append("</table>`n")
        }
        if (@($li.Products).Count) {
            [void]$sb.Append("<table style='margin-top:12px'><tr><th>$(& $e $Strings.HS_ColProduct)</th><th>$(& $e $Strings.HS_ColExpiration)</th></tr>`n")
            foreach ($p in $li.Products) {
                $exp = if ($p.Expiration) { $p.Expiration.ToString('dd/MM/yyyy') } else { $Strings.HS_Perpetual }
                [void]$sb.Append("<tr><td>$(& $e $p.Name)</td><td>$(& $e $exp)</td></tr>`n")
            }
            [void]$sb.Append("</table>`n")
        }
    }

    [void]$sb.Append("<footer>Milestone Toolkit $(& $e $AppVersion)</footer></body></html>")
    return $sb.ToString()
}

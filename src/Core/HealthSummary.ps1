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
        [object[]]$MessageArgs = @()
    )
    [pscustomobject]@{
        Severity   = $Severity
        Category   = $Category
        Subject    = $Subject
        MessageKey = $MessageKey
        Args       = $MessageArgs
    }
}

function Get-HealthSummary {
    <#
    .PARAMETER Data
        Objet produit par Get-DashboardData (ou fictif dans les tests) :
          Cameras          : @{ Id; Name; Enabled }
          States           : @{ Id; State }               (etat temps reel)
          RecordingServers : @{ Name }
          Licenses         : @{ Name; ExpirationDate }    ($null/'N/A' = perpetuelle)
          LicenseDetails   : @{ LicenseType; Activated; InGrace; NotLicensed }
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

    $online = 0; $offline = 0; $unknown = 0
    foreach ($cam in $enabled) {
        $key = "$($cam.Id)".ToLowerInvariant()
        if (-not $stateById.ContainsKey($key)) { $unknown++; continue }
        $state = $stateById[$key]
        if ($state -eq 'Responding') { $online++ }
        else {
            $offline++
            $issues.Add((New-HealthIssue -Severity Critical -Category 'Camera' -Subject $cam.Name `
                -MessageKey 'HS_CamNotResponding' -MessageArgs @($state)))
        }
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
    [void]$sb.Append("<footer>Milestone Toolkit $(& $e $AppVersion)</footer></body></html>")
    return $sb.ToString()
}

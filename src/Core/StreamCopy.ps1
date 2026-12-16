<#
.SYNOPSIS
    Copie des parametres de flux d'une camera modele vers d'autres cameras : calcul
    de ce qui change (fonctions pures, sans serveur, testees par Pester).
.DESCRIPTION
    Un "flux" est decrit comme Get-VmsCameraStream le renvoie (VmsCameraStreamConfig) :
      Name, DisplayName, Enabled, LiveMode, LiveDefault, RecordingTrack, PlaybackDefault,
      Settings (reglage -> valeur affichee) et ValueTypeInfo (reglage -> valeurs permises).
    Deux parties, copiables separement :
      - "Reglages"     : codec, resolution, images/s, debit... (onglet Parametres)
      - "Organisation" : flux actifs, flux du direct, flux enregistre... (onglet Flux)
    Les flux se correspondent par leur nom ("Video stream 1"). Un reglage qui n'existe
    pas sur la camera cible, ou dont la valeur n'y est pas permise, est ignore et
    explique : rien n'est envoye au serveur sans etre accepte par la camera cible.
#>

# Reglages propres a chaque camera : jamais copies (adresses multicast uniques,
# identifiant interne du flux, stockage embarque).
$script:StreamCopyExcludedPattern = '^(StreamReferenceId|Multicast.*|EdgeStorage.*|.*Password.*|.*UserName.*)$'

# Proprietes de l'onglet Flux, dans l'ordre d'affichage du rapport
$script:StreamLayoutProperties = @('Enabled', 'DisplayName', 'LiveMode', 'LiveDefault', 'RecordingTrack', 'PlaybackDefault')

function Test-StreamSettingExcluded {
    param([string]$Name)
    return ("$Name" -match $script:StreamCopyExcludedPattern)
}

function Get-StreamTypeInfoEntries {
    # ValueTypeInfo d'un reglage : liste d'objets Name/Value (enumeration) ou MinValue/MaxValue/StepSize (plage)
    param($TypeInfo, [string]$Name)
    if ($null -eq $TypeInfo) { return @() }
    $entry = $null
    if ($TypeInfo -is [System.Collections.IDictionary]) {
        if ($TypeInfo.Contains($Name)) { $entry = $TypeInfo[$Name] }
    }
    elseif ($TypeInfo.PSObject.Properties[$Name]) { $entry = $TypeInfo.$Name }
    return @(@($entry) | Where-Object { $null -ne $_ })
}

function ConvertTo-StreamNumber {
    param($Value)
    $n = 0.0
    $ok = [double]::TryParse(("$Value" -replace ',', '.').Trim(), [System.Globalization.NumberStyles]::Float,
        [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)
    if ($ok) { return $n }
    return $null
}

function Test-StreamSettingValue {
    <#
    .SYNOPSIS
        La valeur $Value est-elle permise par les informations de type $Entries
        (ValueTypeInfo d'UN reglage de la camera cible) ?
        Retourne @{ Ok = $true|$false; Value = valeur a envoyer; Reason = explication }.
    .DESCRIPTION
        - Plage (MinValue / MaxValue, StepSize facultatif) : nombre dans la plage.
        - Enumeration (liste de Name / Value) : la valeur doit etre l'un des noms
          affiches (casse ignoree) ; le nom exact de la camera cible est renvoye.
        - Aucune information : valeur acceptee telle quelle (le serveur tranchera).
    #>
    param($Value, [object[]]$Entries)
    $list = @($Entries | Where-Object { $null -ne $_ })
    if ($list.Count -eq 0) { return @{ Ok = $true; Value = $Value; Reason = '' } }

    $names = @($list | ForEach-Object { "$($_.Name)" })
    $limitNames = @('MinValue', 'MaxValue', 'StepSize', 'MinLength', 'MaxLength')
    $isRange = @($names | Where-Object { $_ -in 'MinValue', 'MaxValue' }).Count -gt 0 -and
               @($names | Where-Object { $_ -notin $limitNames }).Count -eq 0
    if ($isRange) {
        $get = { param($k) $e = @($list | Where-Object { "$($_.Name)" -eq $k }) | Select-Object -First 1; if ($e) { ConvertTo-StreamNumber $e.Value } else { $null } }
        $min = & $get 'MinValue'; $max = & $get 'MaxValue'
        $num = ConvertTo-StreamNumber $Value
        if ($null -eq $num) { return @{ Ok = $false; Value = $Value; Reason = 'NotNumber' } }
        if (($null -ne $min -and $num -lt $min) -or ($null -ne $max -and $num -gt $max)) {
            return @{ Ok = $false; Value = $Value; Reason = 'OutOfRange'; Min = $min; Max = $max }
        }
        return @{ Ok = $true; Value = $Value; Reason = '' }
    }

    # Enumeration : nom affiche (Management Client) ou, a defaut, valeur interne
    $match = @($list | Where-Object { "$($_.Name)" -ieq "$Value" }) | Select-Object -First 1
    if ($match) { return @{ Ok = $true; Value = "$($match.Name)"; Reason = '' } }
    $match = @($list | Where-Object { "$($_.Value)" -ieq "$Value" }) | Select-Object -First 1
    if ($match) { return @{ Ok = $true; Value = "$($match.Name)"; Reason = '' } }
    return @{ Ok = $false; Value = $Value; Reason = 'NotAllowed' }
}

function Test-StreamValueEqual {
    # Meme valeur ? Nombres compares numeriquement ("10" = "10.0"), textes sans casse
    param($A, $B)
    $na = ConvertTo-StreamNumber $A; $nb = ConvertTo-StreamNumber $B
    if ($null -ne $na -and $null -ne $nb) { return ($na -eq $nb) }
    return ("$A".Trim() -ieq "$B".Trim())
}

function Get-StreamSettingValue {
    param($Settings, [string]$Name)
    if ($null -eq $Settings) { return $null }
    if ($Settings -is [System.Collections.IDictionary]) { if ($Settings.Contains($Name)) { return $Settings[$Name] } ; return $null }
    if ($Settings.PSObject.Properties[$Name]) { return $Settings.$Name }
    return $null
}

function Test-StreamSettingPresent {
    param($Settings, [string]$Name)
    if ($null -eq $Settings) { return $false }
    if ($Settings -is [System.Collections.IDictionary]) { return $Settings.Contains($Name) }
    return [bool]$Settings.PSObject.Properties[$Name]
}

function Get-StreamSettingNames {
    param($Settings)
    if ($null -eq $Settings) { return @() }
    if ($Settings -is [System.Collections.IDictionary]) { return @($Settings.Keys | ForEach-Object { "$_" } | Sort-Object) }
    return @($Settings.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object)
}

function Find-StreamByName {
    param([object[]]$Streams, [string]$Name)
    return (@($Streams | Where-Object { $_ -and "$($_.Name)" -ieq "$Name" }) | Select-Object -First 1)
}

function New-StreamCopyEntry {
    param([string]$Part, [string]$Stream, [string]$Setting, $Before, $After, [string]$Status, [string]$Reason = '')
    [pscustomobject]@{
        Part = $Part; Stream = $Stream; Setting = $Setting
        Before = $(if ($null -eq $Before) { '' } else { "$Before" })
        After  = $(if ($null -eq $After) { '' } else { "$After" })
        Status = $Status; Reason = $Reason
    }
}

function Get-StreamSettingsPlan {
    <#
    .SYNOPSIS
        Reglages des flux : pour chaque flux du modele et chaque reglage, ce qui
        changera sur la camera cible.
    .OUTPUTS
        Entrees (New-StreamCopyEntry, Part = 'Settings') avec Status :
          Change      : valeur a envoyer (After)
          Same        : deja identique, rien a faire
          Excluded    : reglage propre a chaque camera, jamais copie
          Unsupported : flux ou reglage absent de la camera cible
          Invalid     : valeur non permise par la camera cible (Reason : NotAllowed, OutOfRange, NotNumber)
    #>
    param([object[]]$SourceStreams, [object[]]$TargetStreams)
    foreach ($src in @($SourceStreams | Where-Object { $_ })) {
        $tgt = Find-StreamByName -Streams $TargetStreams -Name $src.Name
        foreach ($name in (Get-StreamSettingNames $src.Settings)) {
            $value = Get-StreamSettingValue $src.Settings $name
            if (Test-StreamSettingExcluded $name) {
                New-StreamCopyEntry 'Settings' $src.Name $name $null $value 'Excluded'
                continue
            }
            if (-not $tgt) { New-StreamCopyEntry 'Settings' $src.Name $name $null $value 'Unsupported' 'NoStream'; continue }
            if (-not (Test-StreamSettingPresent $tgt.Settings $name)) {
                New-StreamCopyEntry 'Settings' $src.Name $name $null $value 'Unsupported' 'NoSetting'
                continue
            }
            $before = Get-StreamSettingValue $tgt.Settings $name
            if (Test-StreamValueEqual $before $value) { New-StreamCopyEntry 'Settings' $src.Name $name $before $value 'Same'; continue }
            $check = Test-StreamSettingValue -Value $value -Entries (Get-StreamTypeInfoEntries $tgt.ValueTypeInfo $name)
            if (-not $check.Ok) { New-StreamCopyEntry 'Settings' $src.Name $name $before $value 'Invalid' $check.Reason; continue }
            New-StreamCopyEntry 'Settings' $src.Name $name $before $check.Value 'Change'
        }
    }
}

function Get-StreamLayoutValue {
    param($Stream, [string]$Property)
    switch ($Property) {
        'Enabled'         { return [bool]$Stream.Enabled }
        'LiveDefault'     { return [bool]$Stream.LiveDefault }
        'PlaybackDefault' { return [bool]$Stream.PlaybackDefault }
        'RecordingTrack'  { $v = "$($Stream.RecordingTrack)"; if ($v) { return $v } ; return 'None' }
        default           { return "$($Stream.$Property)" }
    }
}

function Get-StreamLayoutPlan {
    <#
    .SYNOPSIS
        Organisation des flux (onglet Flux) : quels flux sont actifs, lequel sert au
        direct, lequel est enregistre, mode du direct, nom affiche.
    .DESCRIPTION
        Flux actif sur le modele : ses proprietes sont recopiees sur le flux de meme nom.
        Flux inactif sur le modele mais actif sur la cible : il est desactive (en dernier,
        une fois les autres flux en place). Les flux de la cible absents du modele ne
        sont pas touches.
    .OUTPUTS
        Entrees (Part = 'Layout') : Change, Same ou Unsupported (flux absent de la cible).
    #>
    param([object[]]$SourceStreams, [object[]]$TargetStreams)
    foreach ($src in @($SourceStreams | Where-Object { $_ })) {
        $tgt = Find-StreamByName -Streams $TargetStreams -Name $src.Name
        if (-not [bool]$src.Enabled) {
            if ($tgt -and [bool]$tgt.Enabled) { New-StreamCopyEntry 'Layout' $src.Name 'Enabled' $true $false 'Change' }
            continue
        }
        if (-not $tgt) { New-StreamCopyEntry 'Layout' $src.Name 'Enabled' $null $true 'Unsupported' 'NoStream'; continue }
        foreach ($p in $script:StreamLayoutProperties) {
            $want = Get-StreamLayoutValue $src $p
            $have = Get-StreamLayoutValue $tgt $p
            # Flux par defaut (direct / lecture) : seul "oui" se pose ; le "non" vient tout
            # seul quand un autre flux devient le flux par defaut.
            if ($p -in 'LiveDefault', 'PlaybackDefault' -and -not $want) {
                if ($have) { New-StreamCopyEntry 'Layout' $src.Name $p $have $want 'Same' 'Automatic' }
                continue
            }
            if ($p -eq 'DisplayName' -and -not "$want") { continue }
            $status = if (Test-StreamValueEqual $have $want) { 'Same' } else { 'Change' }
            New-StreamCopyEntry 'Layout' $src.Name $p $have $want $status
        }
    }
}

function Get-StreamCopyPlan {
    <#
    .SYNOPSIS
        Plan complet pour UNE camera cible : reglages puis organisation, selon les choix.
    #>
    param([object[]]$SourceStreams, [object[]]$TargetStreams, [bool]$CopySettings = $true, [bool]$CopyLayout = $true)
    $out = [System.Collections.Generic.List[object]]::new()
    if ($CopySettings) { foreach ($e in @(Get-StreamSettingsPlan -SourceStreams $SourceStreams -TargetStreams $TargetStreams)) { $out.Add($e) } }
    if ($CopyLayout)   { foreach ($e in @(Get-StreamLayoutPlan -SourceStreams $SourceStreams -TargetStreams $TargetStreams)) { $out.Add($e) } }
    return $out.ToArray()
}

function Get-StreamLayoutParameters {
    <#
    .SYNOPSIS
        Parametres de Set-VmsCameraStream pour UN flux, a partir des entrees "Layout"
        a appliquer (Status Change) sur ce flux. $null si rien a faire.
        Un flux a desactiver renvoie @{ Disabled = $true } (applique en dernier).
    #>
    param([object[]]$Entries)
    $changes = @($Entries | Where-Object { $_.Part -eq 'Layout' -and $_.Status -eq 'Change' })
    if ($changes.Count -eq 0) { return $null }
    $p = @{}
    foreach ($e in $changes) {
        switch ($e.Setting) {
            'Enabled'         { if ($e.After -eq 'False') { return @{ Disabled = $true } } }
            'DisplayName'     { $p['DisplayName'] = $e.After }
            'LiveMode'        { $p['LiveMode'] = $e.After }
            'RecordingTrack'  { $p['RecordingTrack'] = $e.After }
            'LiveDefault'     { if ($e.After -eq 'True') { $p['LiveDefault'] = $true } }
            'PlaybackDefault' { if ($e.After -eq 'True') { $p['PlaybackDefault'] = $true } }
        }
    }
    # Flux a activer sans autre propriete : le mode du direct suffit a l'ajouter a l'onglet Flux
    if ($p.Count -eq 0) { $p['LiveMode'] = 'WhenNeeded' }
    return $p
}

function Get-StreamCopySummary {
    # Compteurs d'un plan (toutes cameras) : a changer, identiques, ignores
    param([object[]]$Entries)
    $all = @($Entries | Where-Object { $_ })
    [pscustomobject]@{
        Change  = @($all | Where-Object Status -eq 'Change').Count
        Same    = @($all | Where-Object Status -eq 'Same').Count
        Skipped = @($all | Where-Object { $_.Status -in 'Unsupported', 'Invalid' }).Count
    }
}

function Get-StreamCopyReasonText {
    param([object]$Entry, [hashtable]$Strings)
    $key = switch ($Entry.Status) {
        'Unsupported' { if ($Entry.Reason -eq 'NoStream') { 'SC_ReasonNoStream' } else { 'SC_ReasonNoSetting' } }
        'Invalid'     { if ($Entry.Reason -eq 'OutOfRange') { 'SC_ReasonRange' } else { 'SC_ReasonNotAllowed' } }
        'Error'       { '' }
        default       { '' }
    }
    if ($Entry.Status -eq 'Error') { return "$($Entry.Reason)" }
    if ($key -and $Strings -and $Strings[$key]) { return $Strings[$key] }
    return "$($Entry.Reason)"
}

function ConvertTo-StreamCopyReportRows {
    <#
    .SYNOPSIS
        Lignes du rapport : une par reglage modifie, ignore ou en erreur (les valeurs
        deja identiques et les reglages exclus ne sont pas listees, elles sont comptees).
        Retourne @{ Rows; Severity }.
    #>
    param([object[]]$Results, [hashtable]$Strings)
    $T = $Strings
    $rows = [System.Collections.Generic.List[object]]::new()
    $sev  = [System.Collections.Generic.List[string]]::new()
    foreach ($r in @($Results | Where-Object { $_ })) {
        foreach ($e in @($r.Entries | Where-Object { $_.Status -notin 'Same', 'Excluded' })) {
            $statusText = switch ($e.Status) {
                'Applied'     { $T.SC_StApplied }
                'Simulated'   { $T.SC_StSimulated }
                'Error'       { $T.SC_StError }
                'Unsupported' { $T.SC_StSkipped }
                'Invalid'     { $T.SC_StSkipped }
                default       { "$($e.Status)" }
            }
            $part = if ($e.Part -eq 'Layout') { $T.SC_PartLayout } else { $T.SC_PartSettings }
            $setting = if ($e.Part -eq 'Layout' -and $T["SC_Layout_$($e.Setting)"]) { $T["SC_Layout_$($e.Setting)"] } else { $e.Setting }
            $rows.Add([pscustomobject][ordered]@{
                ($T.SC_ColCamera)  = $r.CameraName
                ($T.SC_ColModel)   = $r.Model
                ($T.SC_ColStream)  = $e.Stream
                ($T.SC_ColPart)    = $part
                ($T.SC_ColSetting) = $setting
                ($T.SC_ColBefore)  = (ConvertTo-StreamDisplayValue $e.Before $T)
                ($T.SC_ColAfter)   = (ConvertTo-StreamDisplayValue $e.After $T)
                ($T.SC_ColResult)  = $statusText
                ($T.SC_ColDetail)  = (Get-StreamCopyReasonText -Entry $e -Strings $T)
            })
            $sev.Add($(switch ($e.Status) { 'Error' { 'error' } 'Unsupported' { 'warn' } 'Invalid' { 'warn' } default { '' } }))
        }
        if ($r.Error) {
            $rows.Add([pscustomobject][ordered]@{
                ($T.SC_ColCamera) = $r.CameraName; ($T.SC_ColModel) = $r.Model; ($T.SC_ColStream) = ''
                ($T.SC_ColPart) = ''; ($T.SC_ColSetting) = ''; ($T.SC_ColBefore) = ''; ($T.SC_ColAfter) = ''
                ($T.SC_ColResult) = $T.SC_StError; ($T.SC_ColDetail) = "$($r.Error)"
            })
            $sev.Add('error')
        }
    }
    return @{ Rows = $rows.ToArray(); Severity = $sev.ToArray() }
}

function ConvertTo-StreamDisplayValue {
    param($Value, [hashtable]$Strings)
    switch ("$Value") {
        'True'  { return $Strings.SC_Yes }
        'False' { return $Strings.SC_No }
        default { return "$Value" }
    }
}

<#
.SYNOPSIS
    Outils de diagnostic : description de l'environnement, en-tete de session dans
    le journal, anonymisation et "pack diagnostic" (archive .zip a envoyer pour analyse).
.DESCRIPTION
    Le pack diagnostic contient :
      - environnement.txt : versions (application, PowerShell, Windows, modules) ;
      - parametres.json   : les parametres de l'application (aucun mot de passe) ;
      - les journaux des derniers jours (et les transcriptions du mode detaille).
    Avant d'etre mis dans l'archive, tous les textes sont ANONYMISES : nom du poste,
    nom de l'utilisateur, nom du serveur Milestone et adresses IP sont remplaces par
    des reperes ([POSTE], [UTILISATEUR], [SERVEUR], [IP1], [IP2]...). Les fichiers
    d'origine dans Logs/ ne sont pas modifies.
#>

function Get-ToolkitEnvironmentInfo {
    <#
    .SYNOPSIS
        Retourne un dictionnaire ordonne decrivant l'environnement d'execution.
    #>
    param(
        [string]$AppVersion = $script:AppVersion,
        [string]$Lang
    )

    $info = [ordered]@{}
    $info['Application']      = "Milestone Toolkit v$AppVersion"
    $info['Date']             = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss zzz')
    $info['Session']          = $script:LogSessionId
    $info['PowerShell']       = "$($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))"
    $info['CLR']              = "$([System.Environment]::Version)"
    $info['Systeme']          = "$([System.Environment]::OSVersion.VersionString)"
    $info['Processus 64 bits'] = [System.Environment]::Is64BitProcess
    $info['Culture']          = "$([System.Globalization.CultureInfo]::CurrentCulture.Name) / interface $([System.Globalization.CultureInfo]::CurrentUICulture.Name)"
    if ($Lang) { $info['Langue application'] = $Lang }

    try {
        $caption = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).Caption
        if ($caption) { $info['Windows'] = "$caption" }
    }
    catch { Write-Verbose "Get-CimInstance indisponible : $_" }

    foreach ($m in 'MilestonePSTools', 'MipSdkRedist', 'ImportExcel') {
        $loaded = Get-Module -Name $m | Select-Object -First 1
        if ($loaded) { $info["Module $m"] = "$($loaded.Version) (charge)"; continue }
        $avail = Get-Module -Name $m -ListAvailable -ErrorAction SilentlyContinue |
            Sort-Object Version -Descending | Select-Object -First 1
        $info["Module $m"] = if ($avail) { "$($avail.Version) (installe, non charge)" } else { 'absent' }
    }
    return $info
}

function Format-EnvironmentInfo {
    param([Parameter(Mandatory)] [System.Collections.IDictionary]$Info)
    $width = ($Info.Keys | ForEach-Object { "$_".Length } | Measure-Object -Maximum).Maximum
    return (($Info.Keys | ForEach-Object { "{0} : {1}" -f "$_".PadRight($width), $Info[$_] }) -join "`n")
}

function Write-LogSessionHeader {
    <#
    .SYNOPSIS
        Ecrit en tete de session dans le journal : versions et parametres. C'est la
        premiere chose a lire pour comprendre un probleme signale.
    #>
    param(
        [System.Collections.IDictionary]$Info = (Get-ToolkitEnvironmentInfo),
        [hashtable]$Settings
    )
    $text = "===== DEMARRAGE DE SESSION =====`n" + (Format-EnvironmentInfo -Info $Info)
    if ($Settings) {
        $json = ConvertTo-Json -InputObject $Settings -Depth 5 -Compress
        $text += "`nParametres : $json"
    }
    Write-ActivityLog -Message $text -Level 'INFO'
}

function Protect-DiagnosticText {
    <#
    .SYNOPSIS
        Anonymise un texte : remplace les valeurs sensibles par des reperes et les
        adresses IPv4 par [IP1], [IP2]... (la meme adresse garde le meme repere,
        ce qui permet encore de suivre un equipement d'une ligne a l'autre).
    .PARAMETER Replacements
        Dictionnaire valeur sensible -> repere, ex. @{ 'SRV-VMS01' = '[SERVEUR]' }.
    .PARAMETER IpMap
        Table partagee entre plusieurs fichiers pour garder des reperes coherents.
    #>
    param(
        [Parameter(Mandatory)] [AllowEmptyString()] [string]$Text,
        [hashtable]$Replacements = @{},
        [hashtable]$IpMap = @{}
    )
    $out = $Text
    # Les valeurs les plus longues d'abord : "SRV-VMS01.domaine.local" avant "SRV-VMS01"
    foreach ($key in ($Replacements.Keys | Where-Object { "$_".Length -ge 3 } | Sort-Object { "$_".Length } -Descending)) {
        $out = [regex]::Replace($out, [regex]::Escape("$key"), $Replacements[$key].Replace('$', '$$'),
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    $ipPattern = '(?<![\w.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\w.])'
    $out = [regex]::Replace($out, $ipPattern, {
        param($m)
        $ip = $m.Value
        # Adresses sans information sensible : laissees telles quelles
        if ($ip -in '127.0.0.1', '0.0.0.0', '255.255.255.255') { return $ip }
        if (-not $IpMap.ContainsKey($ip)) { $IpMap[$ip] = "[IP$($IpMap.Count + 1)]" }
        return $IpMap[$ip]
    })
    return $out
}

function Get-DiagnosticReplacements {
    <#
    .SYNOPSIS
        Construit la liste des valeurs a masquer : poste, utilisateur, domaine, serveur.
    #>
    param([string[]]$ServerNames = @())
    $map = @{}
    $add = { param($value, $tag) if ($value -and "$value".Trim().Length -ge 3) { $map["$value".Trim()] = $tag } }
    # Domaine d'abord : sur un poste hors domaine, Windows renvoie le nom du poste
    # comme domaine, et le repere [POSTE] (ecrit ensuite) doit l'emporter.
    & $add ([System.Environment]::UserDomainName) '[DOMAINE]'
    & $add ([System.Environment]::MachineName) '[POSTE]'
    & $add ([System.Environment]::UserName) '[UTILISATEUR]'
    foreach ($s in $ServerNames) {
        if (-not $s) { continue }
        & $add $s '[SERVEUR]'
        # Nom court sans le domaine : "srv01.corp.local" -> "srv01"
        $short = ("$s" -replace '^[a-z]+://', '').Split('.')[0].Split(':')[0]
        if ($short -notmatch '^\d+$') { & $add $short '[SERVEUR]' }
    }
    return $map
}

function New-DiagnosticPackage {
    <#
    .SYNOPSIS
        Cree l'archive Diagnostic_AAAA-MM-JJ_HHmm.zip et retourne son chemin.
    .PARAMETER Days
        Nombre de jours de journaux a inclure.
    .PARAMETER NoAnonymize
        Ne pas anonymiser (deconseille : a reserver a un usage interne).
    #>
    param(
        [Parameter(Mandatory)] [string]$LogDirectory,
        [Parameter(Mandatory)] [string]$OutputDirectory,
        [hashtable]$Settings,
        [System.Collections.IDictionary]$EnvironmentInfo = (Get-ToolkitEnvironmentInfo),
        [string[]]$ServerNames = @(),
        [string]$Notes,
        [int]$Days = 7,
        [switch]$NoAnonymize
    )

    $stamp   = Get-Date -Format 'yyyy-MM-dd_HHmm'
    $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("MilestoneToolkit_diag_" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -Path $workDir -ItemType Directory -Force | Out-Null

    $replacements = if ($NoAnonymize) { @{} } else { Get-DiagnosticReplacements -ServerNames $ServerNames }
    $ipMap = @{}
    $utf8  = [System.Text.UTF8Encoding]::new($true)   # BOM : lisible dans le Bloc-notes
    $protect = {
        param([string]$t)
        if ($NoAnonymize) { return $t }
        return Protect-DiagnosticText -Text $t -Replacements $replacements -IpMap $ipMap
    }

    try {
        # 1. Environnement
        $envText = Format-EnvironmentInfo -Info $EnvironmentInfo
        if ($Notes) { $envText += "`n`nRemarques :`n$Notes" }
        $envText += "`n`nAnonymise : $(-not $NoAnonymize)"
        [System.IO.File]::WriteAllText((Join-Path $workDir 'environnement.txt'), (& $protect $envText), $utf8)

        # 2. Parametres
        if ($Settings) {
            $json = ConvertTo-Json -InputObject $Settings -Depth 5
            [System.IO.File]::WriteAllText((Join-Path $workDir 'parametres.json'), (& $protect $json), $utf8)
        }

        # 3. Journaux recents
        $copied = 0
        if (Test-Path -LiteralPath $LogDirectory) {
            $limit = (Get-Date).Date.AddDays(-[Math]::Max(0, $Days - 1))
            $logs = Get-ChildItem -LiteralPath $LogDirectory -File -ErrorAction SilentlyContinue |
                Where-Object { ($_.Name -like 'MilestoneToolkit_*.log' -or $_.Name -like 'Transcript_*.txt') -and $_.LastWriteTime -ge $limit } |
                Sort-Object Name
            $logDir = Join-Path $workDir 'journaux'
            New-Item -Path $logDir -ItemType Directory -Force | Out-Null
            foreach ($f in $logs) {
                # FileShare.ReadWrite : le journal du jour est encore ouvert en ecriture
                $fs = [System.IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite')
                try {
                    $reader = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8)
                    $content = $reader.ReadToEnd()
                    $reader.Dispose()
                }
                finally { $fs.Dispose() }
                [System.IO.File]::WriteAllText((Join-Path $logDir $f.Name), (& $protect $content), $utf8)
                $copied++
            }
        }

        # 4. Archive
        if (-not (Test-Path -LiteralPath $OutputDirectory)) {
            New-Item -Path $OutputDirectory -ItemType Directory -Force | Out-Null
        }
        $zip = Join-Path $OutputDirectory "Diagnostic_$stamp.zip"
        if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
        Compress-Archive -Path (Join-Path $workDir '*') -DestinationPath $zip -ErrorAction Stop

        return [pscustomobject]@{ Path = $zip; LogFiles = $copied; Anonymized = (-not $NoAnonymize) }
    }
    finally {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

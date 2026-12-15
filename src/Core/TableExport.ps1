<#
.SYNOPSIS
    Export d'un tableau de resultats en CSV et, si ImportExcel est present, en Excel
    avec les lignes a probleme colorees (rouge = probleme, orange = a verifier).
.DESCRIPTION
    Pourquoi un sous-processus pour l'Excel : Export-Excel lance dans le processus de
    l'outil (WPF + MilestonePSTools charges) provoque des erreurs internes d'EPPlus
    (voir Export-HardwareReport). Comme l'inventaire, on ecrit les donnees dans un
    JSON et un PowerShell propre construit le fichier.
    L'Excel est un bonus : s'il echoue, le CSV reste le resultat de reference.
#>

# Couleurs des lignes par gravite (fond, texte) : memes teintes que la mise en forme
# conditionnelle standard d'Excel, lisibles a l'impression
$script:ToolkitXlsxSeverityColors = @{
    error = @{ Bg = @(255, 199, 206); Fg = @(156, 0, 6) }
    warn  = @{ Bg = @(255, 235, 156); Fg = @(156, 87, 0) }
}

function Get-ToolkitImportExcelPath {
    <#
    .SYNOPSIS
        Chemin a passer a Import-Module dans le sous-processus Excel : le MANIFESTE
        (...\ImportExcel.psd1) du module charge ou installe, sinon $null.
        Aucun telechargement ici : l'Excel de ces rapports est facultatif.
    .NOTES
        Surtout pas le dossier du module : celui fourni avec l'outil est range dans
        Dependencies\ImportExcel\7.8.10, et "Import-Module <dossier 7.8.10>" cherche un
        fichier "7.8.10.psd1" (erreur "aucun fichier de module valide", v5.5.0).
    #>
    $m = Get-Module -Name ImportExcel | Select-Object -First 1
    if (-not $m) { $m = Get-Module -ListAvailable -Name ImportExcel | Sort-Object Version -Descending | Select-Object -First 1 }
    if (-not $m) { return $null }
    return (Get-ToolkitModuleManifestPath -Module $m)
}

function Get-ToolkitModuleManifestPath {
    <#
    .SYNOPSIS
        Pure (lecture disque) : manifeste <ModuleBase>\<Nom>.psd1 s'il existe, sinon le
        fichier du module ($Module.Path), sinon le dossier en dernier recours.
    #>
    param([Parameter(Mandatory)] $Module)
    $psd1 = Join-Path "$($Module.ModuleBase)" ("{0}.psd1" -f $Module.Name)
    if (Test-Path -LiteralPath $psd1 -PathType Leaf) { return $psd1 }
    if ($Module.Path -and (Test-Path -LiteralPath "$($Module.Path)" -PathType Leaf)) { return "$($Module.Path)" }
    return "$($Module.ModuleBase)"
}

function ConvertTo-ToolkitXlsxPayload {
    <#
    .SYNOPSIS
        Pure : prepare les donnees envoyees au sous-processus Excel. Chaque ligne devient
        une liste de textes dans l'ordre des colonnes ; Severity indique la couleur
        ('error', 'warn' ou vide) de chaque ligne.
    #>
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Rows,
        [AllowEmptyCollection()] [string[]]$Severity = @(),
        [string]$SheetName = 'Rapport',
        [string]$XlsxPath = '',
        [string]$ModulePath = ''
    )
    $headers = @()
    if ($Rows.Count -gt 0) { $headers = @($Rows[0].PSObject.Properties | ForEach-Object { $_.Name }) }
    $data = [System.Collections.Generic.List[object]]::new()
    foreach ($r in $Rows) {
        $values = @(foreach ($h in $headers) { $v = $r.$h; if ($null -eq $v) { '' } else { "$v" } })
        $data.Add($values)
    }
    $sev = @(for ($i = 0; $i -lt $Rows.Count; $i++) { if ($i -lt $Severity.Count -and $Severity[$i]) { "$($Severity[$i])" } else { '' } })
    # Excel limite le nom d'onglet a 31 caracteres et refuse certains signes
    $sheet = ($SheetName -replace '[\[\]\*\?/\\:]', ' ').Trim()
    if ($sheet.Length -gt 31) { $sheet = $sheet.Substring(0, 31) }
    if (-not $sheet) { $sheet = 'Rapport' }
    return [pscustomobject]@{
        XlsxPath   = $XlsxPath
        ModulePath = $ModulePath
        SheetName  = $sheet
        Headers    = $headers
        Rows       = $data.ToArray()
        Severity   = $sev
        Colors     = $script:ToolkitXlsxSeverityColors
    }
}

# Script du sous-processus (texte : il s'execute dans un autre powershell.exe)
$script:ToolkitXlsxBuilder = @'
param([string]$J, [string]$E)
$ErrorActionPreference = 'Stop'
try {
    $d = Get-Content -LiteralPath $J -Raw -Encoding UTF8 | ConvertFrom-Json
    Import-Module $d.ModulePath -Force
    Add-Type -AssemblyName System.Drawing
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($values in $d.Rows) {
        $o = [ordered]@{}
        for ($i = 0; $i -lt $d.Headers.Count; $i++) { $o[$d.Headers[$i]] = [string]@($values)[$i] }
        $list.Add([pscustomobject]$o)
    }
    $pkg = $list.ToArray() | Export-Excel -Path $d.XlsxPath -WorksheetName $d.SheetName -AutoSize -AutoFilter -BoldTopRow -FreezeTopRow -PassThru
    $ws = $pkg.Workbook.Worksheets[$d.SheetName]
    $lastCol = $d.Headers.Count
    for ($r = 0; $r -lt $d.Severity.Count; $r++) {
        $sev = [string]$d.Severity[$r]
        if (-not $sev) { continue }
        $col = $d.Colors.$sev
        if (-not $col) { continue }
        $row = $r + 2
        $rng = $ws.Cells[$row, 1, $row, $lastCol]
        $rng.Style.Fill.PatternType = [OfficeOpenXml.Style.ExcelFillStyle]::Solid
        $rng.Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb($col.Bg[0], $col.Bg[1], $col.Bg[2]))
        $rng.Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb($col.Fg[0], $col.Fg[1], $col.Fg[2]))
    }
    $pkg.Save(); $pkg.Dispose()
    exit 0
}
catch {
    $why = '{0} (ligne {1})' -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber
    if ($E) { try { Set-Content -LiteralPath $E -Value $why -Encoding UTF8 } catch { [Console]::Error.WriteLine($why) } }
    else { [Console]::Error.WriteLine($why) }
    exit 1
}
finally { Remove-Item -LiteralPath $J -Force -ErrorAction SilentlyContinue }
'@

function Export-ToolkitXlsx {
    <#
    .SYNOPSIS
        Ecrit Rows dans un fichier Excel colore selon Severity. Renvoie $true si le fichier
        a ete cree ; $false si ImportExcel est absent (cas normal, signale en DEBUG) ou si
        la creation a echoue (signale dans le journal de l'action).
    #>
    param(
        [Parameter(Mandatory)] [object[]]$Rows,
        [Parameter(Mandatory)] [string]$Path,
        [string[]]$Severity = @(),
        [string]$SheetName = 'Rapport',
        [scriptblock]$Log = {}
    )
    if ([System.Environment]::OSVersion.Platform -ne 'Win32NT') { return $false }
    $modulePath = Get-ToolkitImportExcelPath
    if (-not $modulePath) {
        Write-ActivityLog "Export Excel ignore : module ImportExcel absent (le CSV suffit)" -Level 'DEBUG'
        return $false
    }
    $workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_xlsx_" + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -Path $workDir -ItemType Directory -Force | Out-Null
        $payload = ConvertTo-ToolkitXlsxPayload -Rows $Rows -Severity $Severity -SheetName $SheetName `
            -XlsxPath $Path -ModulePath $modulePath
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $res = Invoke-ToolkitXlsxProcess -ScriptText $script:ToolkitXlsxBuilder -Payload $payload -WorkDir $workDir -OutputPath $Path
        Write-ActivityLog ("Duree / Export Excel : {0:N2} s" -f $sw.Elapsed.TotalSeconds) -Level 'DEBUG'
        if ($res.Ok) { return $true }
        & $Log ($script:T.TX_LogXlsxFailed -f $res.Error)
        return $false
    }
    catch {
        Write-ToolkitErrorLog $_ -Context 'Export Excel' -Level 'WARN'
        & $Log ($script:T.TX_LogXlsxFailed -f $_.Exception.Message)
        return $false
    }
    finally { Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue }
}

function Export-ToolkitReportTable {
    <#
    .SYNOPSIS
        CSV (toujours) + Excel colore (si possible) dans le dossier de sortie. Le chemin
        enregistre pour "Ouvrir le resultat" est l'Excel s'il existe, sinon le CSV.
    #>
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [object[]]$Rows,
        [Parameter(Mandatory)] [string]$FileName,
        [string[]]$Severity = @(),
        [string]$SheetName = 'Rapport',
        [scriptblock]$Log = {}
    )
    $csvPath = New-OutputFilePath -Directory $Config.outputDirectory -FileName $FileName -Timestamp:([bool]$Config.timestampFiles)
    try {
        $Rows | Export-Csv -Path $csvPath -NoTypeInformation -Encoding $Config.csvEncoding -Delimiter $Config.csvDelimiter
        & $Log ($script:T.TX_LogCsvSaved -f $csvPath)
        Register-ActionOutput -Path $csvPath
    }
    catch {
        & $Log ($script:T.Err_ExportCsv -f $_)
        return
    }
    $xlsxPath = [System.IO.Path]::ChangeExtension($csvPath, '.xlsx')
    if (Export-ToolkitXlsx -Rows $Rows -Path $xlsxPath -Severity $Severity -SheetName $SheetName -Log $Log) {
        & $Log ($script:T.TX_LogXlsxSaved -f $xlsxPath)
        Register-ActionOutput -Path $xlsxPath
    }
}

function Get-ToolkitUniqueHeader {
    <#
    .SYNOPSIS
        Pure : rend les en-tetes de colonnes uniques, sans tenir compte de la casse
        ("Flux", "flux" -> "Flux", "flux (2)"). Export-Excel et les tables [ordered]
        refusent deux colonnes du meme nom.
    #>
    param([AllowEmptyCollection()] [string[]]$Header = @())
    $seen = @{}
    foreach ($h in $Header) {
        $name = if ("$h".Trim()) { "$h".Trim() } else { 'Colonne' }
        $candidate = $name
        $n = 1
        while ($seen.ContainsKey($candidate.ToLowerInvariant())) { $n++; $candidate = "$name ($n)" }
        $seen[$candidate.ToLowerInvariant()] = $true
        $candidate
    }
}

function Read-ToolkitXlsxProcessError {
    <#
    .SYNOPSIS
        Raison d'un echec du sous-processus Excel : contenu du fichier d'erreur s'il
        existe, sinon "code N".
    #>
    param([string]$ErrorFile, [int]$ExitCode)
    if ($ErrorFile -and (Test-Path -LiteralPath $ErrorFile)) {
        $txt = (Get-Content -LiteralPath $ErrorFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)
        if ("$txt".Trim()) { return "$txt".Trim() }
    }
    return "code $ExitCode"
}

function Invoke-ToolkitXlsxProcess {
    <#
    .SYNOPSIS
        Lance un script de construction Excel dans un powershell.exe separe (voir l'en-tete
        de ce fichier) et renvoie @{ Ok; Error }. Le script recoit le JSON des donnees et
        le chemin d'un fichier ou ecrire la raison d'un echec.
    #>
    param(
        [Parameter(Mandatory)] [string]$ScriptText,
        [Parameter(Mandatory)] $Payload,
        [Parameter(Mandatory)] [string]$WorkDir,
        [Parameter(Mandatory)] [string]$OutputPath,
        [string]$PowerShellPath = 'powershell.exe'
    )
    $json = Join-Path $WorkDir ('data_' + [guid]::NewGuid().ToString('N') + '.json')
    $ps1  = Join-Path $WorkDir 'xlsx-build.ps1'
    $err  = "$json.err"
    Set-Content -LiteralPath $json -Value ($Payload | ConvertTo-Json -Depth 6 -Compress) -Encoding UTF8
    Set-Content -LiteralPath $ps1 -Value $ScriptText -Encoding UTF8
    if (Test-Path -LiteralPath $OutputPath) { Remove-Item -LiteralPath $OutputPath -Force -ErrorAction Stop }
    # Chemins entre guillemets : un dossier temporaire avec espace casserait l'appel
    $proc = Start-Process -FilePath $PowerShellPath `
        -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-NonInteractive', '-File', "`"$ps1`"", "`"$json`"", "`"$err`"" `
        -Wait -PassThru -WindowStyle Hidden
    if ($proc.ExitCode -eq 0 -and (Test-Path -LiteralPath $OutputPath)) {
        return [pscustomobject]@{ Ok = $true; Error = '' }
    }
    $why = Read-ToolkitXlsxProcessError -ErrorFile $err -ExitCode $proc.ExitCode
    Write-ActivityLog "Sous-processus Excel en echec : $why" -Level 'WARN'
    return [pscustomobject]@{ Ok = $false; Error = $why }
}

function Export-ToolkitInventoryCsv {
    <#
    .SYNOPSIS
        CSV de l'inventaire (secours toujours ecrit a cote de l'Excel). Colonnes d'images :
        omises si ImageFolder est vide (elles sont dans l'Excel) ; sinon chaque image est
        copiee dans ImageFolder et la cellule donne son chemin relatif.
    .PARAMETER Rows
        Une ligne par camera : proprietes = noms des colonnes (Name), plus __Snap,
        __SnapJ7, __RefImg pour les chemins des images.
    #>
    param(
        [Parameter(Mandatory)] [object[]]$Columns,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Rows,
        [Parameter(Mandatory)] [string]$Path,
        [string]$Delimiter = ';',
        [string]$Encoding = 'UTF8',
        [string]$ImageFolder = ''
    )
    $imageKey = @{ Snapshot = '__Snap'; SnapshotJ7 = '__SnapJ7'; ImagesRef = '__RefImg' }
    $cols = @($Columns | Where-Object { $ImageFolder -or -not $imageKey.ContainsKey($_.Name) })
    if ($ImageFolder -and -not (Test-Path -LiteralPath $ImageFolder)) { New-Item -Path $ImageFolder -ItemType Directory -Force | Out-Null }
    $folderName = if ($ImageFolder) { Split-Path -Leaf $ImageFolder } else { '' }
    $i = 0
    $out = foreach ($r in $Rows) {
        $i++
        $o = [ordered]@{}
        foreach ($c in $cols) {
            if ($imageKey.ContainsKey($c.Name)) {
                $src = "$($r.($imageKey[$c.Name]))"
                $o[$c.Header] = ''
                if ($src -and (Test-Path -LiteralPath $src)) {
                    $safe = ("{0:000}_{1}_{2}" -f $i, ("$($r.Nom)" -replace '[\\/:*?"<>|]', '_'), $c.Name) + [System.IO.Path]::GetExtension($src)
                    Copy-Item -LiteralPath $src -Destination (Join-Path $ImageFolder $safe) -Force
                    $o[$c.Header] = Join-Path $folderName $safe
                }
            }
            else {
                $v = $r.($c.Name)
                $o[$c.Header] = if ($null -eq $v) { '' } else { "$v" }
            }
        }
        [pscustomobject]$o
    }
    @($out) | Export-Csv -LiteralPath $Path -NoTypeInformation -Delimiter $Delimiter -Encoding $Encoding
}

# Script du sous-processus de l'inventaire materiel (feuilles par paquets de cameras,
# en-tetes colores, lignes alternees, images dans les cellules)
$script:ToolkitInventoryXlsxBuilder = @'
param([string]$J, [string]$E)
try {
    $d = Get-Content -LiteralPath $J -Raw -Encoding UTF8 | ConvertFrom-Json
    Import-Module $d.ImExPath -Force -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing
    # Lettre de colonne Excel (1 -> A, 27 -> AA) ; calcul en entiers
    function cc([int]$n){ $s='';$t=$n;while($t -gt 0){$t--;$s=[string][char](65 + ($t % 26))+$s;$t=[int][Math]::Floor($t / 26)};$s }
    $light  = [System.Drawing.Color]::FromArgb(221,235,247)
    $dark   = [System.Drawing.Color]::FromArgb(189,215,238)
    $bs     = [OfficeOpenXml.Style.ExcelBorderStyle]::Thin
    $nbCols = $d.Columns.Count
    $lastCol = cc $nbCols
    $total  = $d.Cameras.Count
    $rpp    = [int]$d.RowsPerPage
    $chunk  = if ($rpp -gt 0) { $rpp } else { [Math]::Max(1,$total) }
    $pkg    = $null
    $start  = 0

    while ($start -lt $total) {
        $end   = [Math]::Min($start + $chunk, $total)
        $cams  = @($d.Cameras[$start..($end-1)])
        $sname = if ($rpp -gt 0) { "$($d.SheetBase) $($start+1)-$end" } else { $d.SheetBase }

        $rowList = [System.Collections.Generic.List[pscustomobject]]::new()
        foreach ($cam in $cams) {
            $row = [ordered]@{}
            foreach ($col in $d.Columns) {
                $row[$col.Header] = if ($col.Name -notin @('Snapshot','SnapshotJ7','ImagesRef')) { [string]$cam.($col.Name) } else { '' }
            }
            $rowList.Add([pscustomobject]$row)
        }
        $rows = $rowList.ToArray()

        if ($null -eq $pkg) {
            $pkg = $rows | Export-Excel -Path $d.XlsxPath -WorksheetName $sname -AutoSize -AutoFilter -BoldTopRow -PassThru
        } else {
            $pkg = $rows | Export-Excel -ExcelPackage $pkg -WorksheetName $sname -AutoSize -AutoFilter -BoldTopRow -PassThru
        }
        $ws = $pkg.Workbook.Worksheets[$pkg.Workbook.Worksheets.Count]
        if (-not $ws) { $start += $chunk; continue }

        $nbR = $end - $start
        $lrow = $nbR + 1

        # Couleurs en-tetes
        for ($ci = 0; $ci -lt $d.Columns.Count; $ci++) {
            $grp = $d.GroupColors.($d.Columns[$ci].Group)
            $bgH=[int]$grp.Bg; $fgH=[int]$grp.Fg
            $bgC=[System.Drawing.Color]::FromArgb($bgH -band 0xFF,($bgH -shr 8) -band 0xFF,($bgH -shr 16) -band 0xFF)
            $fgC=[System.Drawing.Color]::FromArgb($fgH -band 0xFF,($fgH -shr 8) -band 0xFF,($fgH -shr 16) -band 0xFF)
            $a = "$(cc ($ci+1))1"
            try { Set-ExcelRange -Worksheet $ws -Range $ws.Cells[$a] -BackgroundColor $bgC -FontColor $fgC } catch { Write-Verbose "En-tete $a : $_" }
        }

        # Lignes alternees
        for ($r = 2; $r -le $lrow; $r++) {
            $bg = if ($r % 2 -eq 0) { $light } else { $dark }
            $ws.Cells["A${r}:${lastCol}${r}"].Style.Fill.PatternType = [OfficeOpenXml.Style.ExcelFillStyle]::Solid
            $ws.Cells["A${r}:${lastCol}${r}"].Style.Fill.BackgroundColor.SetColor($bg)
        }

        # Bordures
        $ws.Cells["A1:${lastCol}${lrow}"].Style.Border.Top.Style    = $bs
        $ws.Cells["A1:${lastCol}${lrow}"].Style.Border.Bottom.Style = $bs
        $ws.Cells["A1:${lastCol}${lrow}"].Style.Border.Left.Style   = $bs
        $ws.Cells["A1:${lastCol}${lrow}"].Style.Border.Right.Style  = $bs

        # Snapshots — largeur colonne en characterWidth EPPlus (≈ 7px/char a 96dpi)
        # 194px / 7 ≈ 27.7 → 28. Hauteur en points : 90pt * 1.333 ≈ 120px > 118px image.
        foreach ($sd in @(
            @{ Col=[int]$d.RefImgCol; Key='__RefImg' }
            @{ Col=[int]$d.SnapJ7Col; Key='__SnapJ7' }
            @{ Col=[int]$d.SnapCol;   Key='__Snap'   }
        )) {
            if ($sd.Col -gt 0) {
                $ws.Column($sd.Col).Width = 28
                $ec = $sd.Col - 1
                for ($i = 0; $i -lt $cams.Count; $i++) {
                    $wsRow = $i + 2
                    if ($ws.Row($wsRow).Height -lt 90) { $ws.Row($wsRow).Height = 90 }
                    $sf = [string]($cams[$i].($sd.Key))
                    if ($sf -and (Test-Path $sf)) {
                        try {
                            $img = [System.Drawing.Image]::FromFile($sf)
                            $pic = $ws.Drawings.AddPicture([guid]::NewGuid().ToString(),$img)
                            $pic.SetPosition($wsRow-1, 2, $ec, 2)
                            $pic.SetSize(190, 114)
                            $img.Dispose()
                        } catch { Write-Verbose "Image $sf : $_" }
                    }
                }
            }
        }
        $start += $chunk
    }
    if ($null -eq $pkg) { throw 'Aucune feuille creee (liste de cameras vide ?)' }
    $pkg.Save(); $pkg.Dispose()
    exit 0
}
catch {
    # Raison de l'echec relue par l'outil et affichee dans le journal
    $why = '{0} (ligne {1})' -f $_.Exception.Message, $_.InvocationInfo.ScriptLineNumber
    try { Set-Content -LiteralPath $E -Value $why -Encoding UTF8 } catch { [Console]::Error.WriteLine($why) }
    exit 2
}
finally { Remove-Item -LiteralPath $J -Force -ErrorAction SilentlyContinue }
'@

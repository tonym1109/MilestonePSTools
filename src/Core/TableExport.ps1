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
        Dossier du module ImportExcel s'il est deja charge ou installe, sinon $null.
        Aucun telechargement ici : l'Excel de ces rapports est facultatif.
    #>
    $m = Get-Module -Name ImportExcel | Select-Object -First 1
    if (-not $m) { $m = Get-Module -ListAvailable -Name ImportExcel | Sort-Object Version -Descending | Select-Object -First 1 }
    if ($m) { return $m.ModuleBase }
    return $null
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
param([string]$J)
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
catch { [Console]::Error.WriteLine("$_"); exit 1 }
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
        $json = Join-Path $workDir 'data.json'
        $ps1  = Join-Path $workDir 'build.ps1'
        Set-Content -LiteralPath $json -Value ($payload | ConvertTo-Json -Depth 6 -Compress) -Encoding UTF8
        Set-Content -LiteralPath $ps1 -Value $script:ToolkitXlsxBuilder -Encoding UTF8
        if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop }
        # Chemins entre guillemets : un dossier temporaire avec espace casserait l'appel
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $proc = Start-Process -FilePath 'powershell.exe' `
            -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-NonInteractive', '-File', "`"$ps1`"", "`"$json`"" `
            -Wait -PassThru -WindowStyle Hidden
        Write-ActivityLog ("Duree / Export Excel : {0:N2} s" -f $sw.Elapsed.TotalSeconds) -Level 'DEBUG'
        if ($proc.ExitCode -eq 0 -and (Test-Path -LiteralPath $Path)) { return $true }
        & $Log ($script:T.TX_LogXlsxFailed -f "code $($proc.ExitCode)")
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

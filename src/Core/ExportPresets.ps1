<#
.SYNOPSIS
    Prereglages (presets) de l'export Hardware : selections de colonnes nommees.
.DESCRIPTION
    - Prereglages INTEGRES : livres avec l'application, non modifiables.
    - Prereglages UTILISATEUR : enregistres dans UserData/presets/export.json.

    SECURITE : la colonne "MotDePasse" n'est JAMAIS enregistree dans un prereglage.
    Exporter des mots de passe doit rester un choix delibere, refait a chaque export.

    Fonctions pures (sans WPF ni Milestone) : couvertes par tests/ExportPresets.Tests.ps1.
#>

function Get-ExportColumnKeys {
    <#
    .SYNOPSIS
        Liste canonique des colonnes de l'export Hardware, dans l'ordre d'affichage.
    #>
    @(
        'Nom', 'Fabricant', 'Modele', 'IP', 'MAC', 'Firmware', 'ServeurRec', 'Utilisateur', 'MotDePasse',
        'CodecEnreg', 'ResolutionEnreg', 'FPSEnreg', 'CodecLive', 'ResolutionLive', 'FPSLive', 'FluxSupp',
        'Retention', 'ImagesRef', 'SnapshotJ7', 'Snapshot'
    )
}

function Get-BuiltInExportPresets {
    @(
        [pscustomobject]@{
            Id = 'builtin:standard'; NameKey = 'EP_PresetStandard'; BuiltIn = $true; RowsPerPage = 0
            Columns = @('Nom','Fabricant','Modele','IP','ResolutionEnreg','FPSEnreg','Retention','SnapshotJ7','Snapshot')
        }
        [pscustomobject]@{
            Id = 'builtin:inventory'; NameKey = 'EP_PresetInventory'; BuiltIn = $true; RowsPerPage = 0
            Columns = @('Nom','Fabricant','Modele','IP','MAC','Firmware','ServeurRec')
        }
        [pscustomobject]@{
            Id = 'builtin:streams'; NameKey = 'EP_PresetStreams'; BuiltIn = $true; RowsPerPage = 0
            Columns = @('Nom','Modele','CodecEnreg','ResolutionEnreg','FPSEnreg','CodecLive','ResolutionLive','FPSLive','FluxSupp')
        }
        [pscustomobject]@{
            Id = 'builtin:full'; NameKey = 'EP_PresetFull'; BuiltIn = $true; RowsPerPage = 0
            Columns = @(Get-ExportColumnKeys | Where-Object { $_ -notin 'MotDePasse', 'ImagesRef' })
        }
    )
}

function Get-ExportPresetFile {
    param([Parameter(Mandatory)] [string]$AppRoot)
    Join-Path (Join-Path (Join-Path $AppRoot 'UserData') 'presets') 'export.json'
}

function Get-CleanPresetColumns {
    <#
    .SYNOPSIS
        Ne garde que les colonnes connues, sans doublon, dans l'ordre canonique,
        et retire toujours le mot de passe.
    #>
    param([string[]]$Columns)
    $wanted = @($Columns)
    @(Get-ExportColumnKeys | Where-Object { $_ -ne 'MotDePasse' -and $wanted -contains $_ })
}

function Get-UserExportPresets {
    param([Parameter(Mandatory)] [string]$AppRoot)

    $path = Get-ExportPresetFile -AppRoot $AppRoot
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    }
    catch { return @() }

    # Aplatit d'un niveau : PowerShell 5.1 renvoie parfois le tableau JSON comme un seul objet,
    # et les fichiers ecrits par la v5.0.0 pouvaient contenir un tableau imbrique [[...]].
    $items = @($raw | ForEach-Object { $_ } | ForEach-Object { $_ })
    $result = foreach ($p in $items) {
        $name = "$($p.name)".Trim()
        if (-not $name) { continue }
        $cols = Get-CleanPresetColumns -Columns @($p.columns)
        if ($cols.Count -eq 0) { continue }
        $rpp = 0
        [void][int]::TryParse("$($p.rowsPerPage)", [ref]$rpp)
        [pscustomobject]@{
            Id = "user:$name"; Name = $name; BuiltIn = $false
            RowsPerPage = [Math]::Max(0, $rpp); Columns = $cols
        }
    }
    return @($result)
}

function Write-UserExportPresets {
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Presets
    )
    $path = Get-ExportPresetFile -AppRoot $AppRoot
    $dir  = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
    $data = @($Presets | ForEach-Object {
        [ordered]@{ name = $_.Name; columns = @($_.Columns); rowsPerPage = [int]$_.RowsPerPage }
    })
    # -InputObject (sans pipeline) : un tableau reste un tableau JSON, meme avec 0 ou 1 element.
    # Ne PAS ajouter de virgule devant : sous PowerShell 5.1 cela produit [[...]] (tableau imbrique).
    $json = ConvertTo-Json -InputObject $data -Depth 5
    [System.IO.File]::WriteAllText($path, $json, [System.Text.UTF8Encoding]::new($false))
}

function Save-UserExportPreset {
    <#
    .SYNOPSIS
        Cree ou remplace (meme nom, casse ignoree) un prereglage utilisateur.
    #>
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [string]$Name,
        [Parameter(Mandatory)] [string[]]$Columns,
        [int]$RowsPerPage = 0
    )
    $clean = "$Name".Trim()
    if (-not $clean) { throw 'Nom de prereglage vide.' }
    if ($clean.Length -gt 50) { $clean = $clean.Substring(0, 50) }

    $cols = Get-CleanPresetColumns -Columns $Columns
    if ($cols.Count -eq 0) { throw 'Aucune colonne valide dans le prereglage.' }

    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($p in (Get-UserExportPresets -AppRoot $AppRoot)) {
        if ($p.Name -ne $clean) { $list.Add($p) }   # -ne est insensible a la casse
    }
    $list.Add([pscustomobject]@{ Name = $clean; Columns = $cols; RowsPerPage = [Math]::Max(0, $RowsPerPage) })
    Write-UserExportPresets -AppRoot $AppRoot -Presets $list.ToArray()
    return "user:$clean"
}

function Remove-UserExportPreset {
    param(
        [Parameter(Mandatory)] [string]$AppRoot,
        [Parameter(Mandatory)] [string]$Name
    )
    $kept = @(Get-UserExportPresets -AppRoot $AppRoot | Where-Object { $_.Name -ne $Name })
    Write-UserExportPresets -AppRoot $AppRoot -Presets $kept
}

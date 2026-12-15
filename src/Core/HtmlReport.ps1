<#
.SYNOPSIS
    Rapports HTML "livrables client" : un fichier unique, autonome (styles, script et
    images inclus), lisible dans n'importe quel navigateur et imprimable en PDF.
.DESCRIPTION
    Format par defaut de toutes les actions qui produisent un tableau. Excel et CSV
    restent disponibles en option (Parametres > Formats des rapports).

    Fonctions PURES (texte en entree, texte en sortie) sauf Export-ToolkitReport et
    ConvertTo-ToolkitImageDataUri (lecture de fichiers) : testees sans Milestone.

    Contenu d'un rapport :
      - en-tete : titre, societe, serveur, date ;
      - cartes de synthese (nombre de lignes, problemes, a verifier...) ;
      - une ou plusieurs sections, chacune avec un tableau : tri en cliquant sur une
        colonne, recherche, case "problemes uniquement", lignes colorees par gravite ;
      - pied de page : outil et version.
    A l'impression, les commandes (recherche, cases) disparaissent et les en-tetes de
    tableau se repetent sur chaque page.
#>

function ConvertTo-ToolkitHtmlText {
    # Pure : texte echappe pour le HTML (jamais de balise venant des donnees). Seuls les
    # caracteres speciaux du HTML sont remplaces : les accents restent lisibles dans le
    # fichier (WebUtility.HtmlEncode les transforme en &#233;).
    param([AllowNull()] $Value)
    "$Value".Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;').Replace("'", '&#39;')
}

function Get-ToolkitReportFormats {
    <#
    .SYNOPSIS
        Pure : formats a produire d'apres la configuration (reportHtml, reportXlsx,
        reportCsv). Aucun format coche (ou ancienne configuration) => HTML seul.
    #>
    param([System.Collections.IDictionary]$Config = @{})
    $get = { param($k, $d) if ($Config -and $Config.Contains($k) -and $null -ne $Config[$k]) { [bool]$Config[$k] } else { $d } }
    $f = [pscustomobject]@{
        Html = & $get 'reportHtml' $true
        Xlsx = & $get 'reportXlsx' $false
        Csv  = & $get 'reportCsv'  $false
    }
    if (-not ($f.Html -or $f.Xlsx -or $f.Csv)) { $f.Html = $true }
    return $f
}

function Get-ToolkitReportSummary {
    <#
    .SYNOPSIS
        Pure : cartes de synthese par defaut d'un rapport : nombre de lignes, puis
        problemes et points a verifier si les lignes ont une gravite.
    #>
    param([AllowEmptyCollection()] [object[]]$Sections = @(), [hashtable]$Strings = @{})
    $rows = 0; $err = 0; $warn = 0; $hasSev = $false
    foreach ($s in @($Sections | Where-Object { $_ })) {
        $rows += @($s.Rows | Where-Object { $_ }).Count
        foreach ($v in @($s.Severity)) {
            if ($v -eq 'error') { $err++; $hasSev = $true }
            elseif ($v -eq 'warn') { $warn++; $hasSev = $true }
        }
        if (@($s.Severity).Count) { $hasSev = $true }
    }
    $t = { param($k, $d) if ($Strings[$k]) { $Strings[$k] } else { $d } }
    $cards = [System.Collections.Generic.List[object]]::new()
    $cards.Add([pscustomobject]@{ Label = (& $t 'HR_KpiRows' 'Lignes'); Value = "$rows"; Tone = '' })
    if ($hasSev) {
        $cards.Add([pscustomobject]@{ Label = (& $t 'HR_KpiErrors' 'Problemes'); Value = "$err"; Tone = $(if ($err) { 'error' } else { 'ok' }) })
        $cards.Add([pscustomobject]@{ Label = (& $t 'HR_KpiWarnings' 'A verifier'); Value = "$warn"; Tone = $(if ($warn) { 'warn' } else { 'ok' }) })
    }
    return $cards.ToArray()
}

function ConvertTo-ToolkitHtmlTable {
    <#
    .SYNOPSIS
        Pure : tableau HTML d'une liste d'objets (une colonne par propriete).
          - valeur "data:image/..." : affichee comme image (clic = agrandir) ;
          - colonne de -Sensitive (ex. mot de passe) : masquee, revelee par une case ;
          - texte long : la cellule passe a la ligne, sinon une ligne par camera.
        Severity : 'error' / 'warn' / '' par ligne (meme ordre que Rows).
        Chaque cellule porte la classe c<N> : le choix des colonnes les masque par CSS.
    #>
    param(
        [AllowEmptyCollection()] [object[]]$Rows = @(),
        [AllowEmptyCollection()] [string[]]$Severity = @(),
        [AllowEmptyCollection()] [string[]]$Sensitive = @(),
        [string]$Id = 't1'
    )
    $e = { param($v) ConvertTo-ToolkitHtmlText $v }
    $list = @($Rows | Where-Object { $null -ne $_ })
    if ($list.Count -eq 0) { return '' }
    $headers = @($list[0].PSObject.Properties | ForEach-Object { $_.Name })
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("<div class=""tw""><table id=""$(& $e $Id)""><thead><tr>")
    for ($i = 0; $i -lt $headers.Count; $i++) {
        [void]$sb.Append("<th class=""c$i"" data-c=""$i"">$(& $e $headers[$i])</th>")
    }
    [void]$sb.Append("</tr></thead><tbody>`n")
    for ($r = 0; $r -lt $list.Count; $r++) {
        $sev = if ($r -lt $Severity.Count) { "$($Severity[$r])" } else { '' }
        $cls = if ($sev -in @('error', 'warn')) { " class=""$sev""" } else { '' }
        [void]$sb.Append("<tr$cls>")
        for ($i = 0; $i -lt $headers.Count; $i++) {
            $h = $headers[$i]
            $v = $list[$r].$h
            $txt = if ($null -eq $v) { '' } else { "$v" }
            if ($txt.StartsWith('data:image/')) {
                # Pas d'echappement du contenu base64 (caracteres surs), mais l'attribut est borne
                $safe = $txt -replace '[^A-Za-z0-9+/=:;,._-]', ''
                [void]$sb.Append("<td class=""c$i img""><img src=""$safe"" alt="""" loading=""lazy""></td>")
            }
            elseif ($txt -and $Sensitive -contains $h) {
                [void]$sb.Append("<td class=""c$i""><span class=""pw"" data-v=""$(& $e $txt)"">&#8226;&#8226;&#8226;&#8226;&#8226;&#8226;</span></td>")
            }
            elseif ($txt.Length -gt 60) {
                [void]$sb.Append("<td class=""c$i long"">$(& $e $txt)</td>")
            }
            else {
                [void]$sb.Append("<td class=""c$i"">$(& $e $txt)</td>")
            }
        }
        [void]$sb.Append("</tr>`n")
    }
    [void]$sb.Append("</tbody></table></div>`n")
    return $sb.ToString()
}

# Feuille de style des rapports (sobre, imprimable, lisible en noir et blanc).
# Tableaux : hauteur limitee a l'ecran, donc barre de defilement horizontale toujours
# visible en bas ; en-tete et premiere colonne figes pendant le defilement.
$script:ToolkitHtmlReportCss = @'
:root{--ink:#1f2937;--muted:#6b7280;--line:#e5e7eb;--soft:#f3f5f8;--accent:#1d4ed8;--err:#b91c1c;--errbg:#fde8e8;--warn:#9a5b00;--warnbg:#fff4d6;--ok:#15803d}
*{box-sizing:border-box}
html,body{margin:0}
body{font-family:'Segoe UI',Arial,sans-serif;color:var(--ink);background:#f7f8fa;font-size:13px}
header{background:#1f2a37;color:#fff;padding:22px 28px 18px}
header .co{font-size:12px;letter-spacing:.08em;text-transform:uppercase;color:#cbd5e1}
header h1{margin:4px 0 6px;font-size:23px;font-weight:600}
header .meta{color:#cbd5e1;font-size:12.5px}
header .sub{margin-top:8px;color:#e5e7eb;font-size:13px}
main{padding:18px 28px 24px}
.cards{display:flex;flex-wrap:wrap;gap:12px;margin:0 0 16px}
.card{border:1px solid var(--line);border-left:4px solid var(--accent);border-radius:6px;padding:9px 16px;min-width:140px;background:#fff}
.card .l{font-size:11px;color:var(--muted);text-transform:uppercase;letter-spacing:.04em}
.card .v{font-size:23px;font-weight:700;margin-top:2px}
.card.error{border-left-color:var(--err)} .card.error .v{color:var(--err)}
.card.warn{border-left-color:#d97706} .card.warn .v{color:var(--warn)}
.card.ok{border-left-color:var(--ok)} .card.ok .v{color:var(--ok)}
.tools{position:sticky;top:0;z-index:5;display:flex;flex-wrap:wrap;align-items:center;gap:10px 16px;margin:0 -28px 12px;padding:10px 28px;background:#f7f8fa;border-bottom:1px solid var(--line)}
.tools input[type=search]{padding:7px 10px;border:1px solid #cfd4dc;border-radius:5px;min-width:260px;font:inherit;background:#fff}
.tools label{color:var(--muted);cursor:pointer;white-space:nowrap}
.tools button{font:inherit;padding:6px 12px;border:1px solid #cfd4dc;border-radius:5px;background:#fff;cursor:pointer}
.tools button:hover{border-color:var(--accent);color:var(--accent)}
.legend{color:var(--muted);font-size:12px}
.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;margin:0 4px 0 10px;vertical-align:-1px}
.colmenu{position:relative}
.colmenu .list{display:none;position:absolute;top:34px;left:0;z-index:20;background:#fff;border:1px solid var(--line);border-radius:6px;box-shadow:0 8px 24px #0002;padding:8px 12px;max-height:60vh;overflow:auto;min-width:220px}
.colmenu.open .list{display:block}
.colmenu .list label{display:block;padding:3px 0;color:var(--ink)}
section{margin:0 0 24px}
section h2{font-size:16px;margin:0 0 8px}
section .note{color:var(--muted);margin:4px 0 10px}
section .count{color:var(--muted);font-weight:400;font-size:13px;margin-left:6px}
.tw{overflow:auto;max-height:calc(100vh - 70px);border:1px solid var(--line);border-radius:6px;background:#fff}
table{border-collapse:separate;border-spacing:0;min-width:100%}
th{position:sticky;top:0;z-index:2;background:var(--soft);text-align:left;font-weight:600;padding:8px 10px;border-bottom:1px solid #d6dae1;white-space:nowrap;cursor:pointer;user-select:none}
th:hover{color:var(--accent)} th.asc:after{content:' \25B2';font-size:9px} th.desc:after{content:' \25BC';font-size:9px}
td{padding:6px 10px;border-bottom:1px solid var(--line);vertical-align:middle;white-space:nowrap;background:#fff}
td.long{white-space:normal;min-width:260px;max-width:460px}
th:first-child,td:first-child{position:sticky;left:0;z-index:1;box-shadow:inset -1px 0 0 var(--line)}
th:first-child{z-index:3}
tbody tr:nth-child(even) td{background:#fafbfc}
tbody tr:hover td{background:#eef4ff}
tr.error td{background:var(--errbg)!important;color:var(--err)} tr.warn td{background:var(--warnbg)!important;color:var(--warn)}
td.img{padding:4px 6px}
td.img img{width:180px;max-width:none;border-radius:3px;display:block;cursor:zoom-in}
.pw{font-family:Consolas,monospace;letter-spacing:1px;color:var(--muted)}
.empty{color:var(--muted);padding:12px 0}
#zoom{display:none;position:fixed;inset:0;z-index:50;background:#000c;align-items:center;justify-content:center;cursor:zoom-out}
#zoom.on{display:flex} #zoom img{max-width:92vw;max-height:92vh;border-radius:4px;background:#fff}
footer{color:#9ca3af;font-size:11px;padding:0 28px 22px}
@page{size:landscape;margin:10mm}
@media print{
 body{background:#fff;font-size:10.5px}
 header{background:#fff;color:var(--ink);border-bottom:2px solid var(--ink);padding:0 0 8px}
 header .co,header .meta,header .sub{color:var(--muted)}
 main{padding:10px 0} footer{padding:0} .tools,#zoom{display:none!important}
 .tw{overflow:visible;max-height:none;border:none} th,td:first-child,th:first-child{position:static;box-shadow:none}
 td{white-space:normal} td.img img{width:120px}
 thead{display:table-header-group} tr{page-break-inside:avoid}
 tr.error td,tr.warn td,.card,th{-webkit-print-color-adjust:exact;print-color-adjust:exact}
 tr[hidden]{display:none}
}
'@

# Tri (clic sur un en-tete), recherche, "problemes uniquement", choix des colonnes,
# mots de passe a reveler, agrandissement des images : sans dependance externe
$script:ToolkitHtmlReportJs = @'
(function(){
 function num(t){var s=t.replace(/\s/g,'').replace(',','.');return /^-?\d+(\.\d+)?$/.test(s)?parseFloat(s):null}
 function key(t){var m=/^(\d{2})\/(\d{2})\/(\d{4})(?: (\d{2}):(\d{2}))?/.exec(t);if(m)return m[3]+m[2]+m[1]+(m[4]||'00')+(m[5]||'00');return null}
 document.querySelectorAll('th[data-c]').forEach(function(th){th.addEventListener('click',function(){
  var tb=th.closest('table').tBodies[0],c=+th.dataset.c,asc=!th.classList.contains('asc');
  th.parentNode.querySelectorAll('th').forEach(function(h){h.classList.remove('asc','desc')});th.classList.add(asc?'asc':'desc');
  var rows=Array.prototype.slice.call(tb.rows);
  rows.sort(function(a,b){var x=a.cells[c].textContent.trim(),y=b.cells[c].textContent.trim(),nx=num(x),ny=num(y);
   var r;if(nx!==null&&ny!==null)r=nx-ny;else{var kx=key(x),ky=key(y);r=(kx&&ky)?(kx<ky?-1:kx>ky?1:0):x.localeCompare(y,undefined,{numeric:true,sensitivity:'base'})}
   return asc?r:-r});
  rows.forEach(function(r){tb.appendChild(r)})})});
 var q=document.getElementById('q'),p=document.getElementById('p');
 function apply(){var v=q?q.value.toLowerCase():'',only=p&&p.checked;
  document.querySelectorAll('tbody tr').forEach(function(r){var ok=(!v||r.textContent.toLowerCase().indexOf(v)>=0)&&(!only||r.classList.contains('error')||r.classList.contains('warn'));r.hidden=!ok});
  document.querySelectorAll('section').forEach(function(s){var n=s.querySelectorAll('tbody tr:not([hidden])').length,c=s.querySelector('.count');if(c)c.textContent='('+n+')'})}
 if(q)q.addEventListener('input',apply);if(p)p.addEventListener('change',apply);
 var pw=document.getElementById('pw');
 if(pw)pw.addEventListener('change',function(){document.querySelectorAll('.pw').forEach(function(s){s.textContent=pw.checked?s.dataset.v:'••••••'})});
 var hide=document.createElement('style');document.head.appendChild(hide);
 var menu=document.getElementById('cols');
 if(menu){var list=menu.querySelector('.list'),first=document.querySelector('table');
  if(first){first.querySelectorAll('th').forEach(function(th){var l=document.createElement('label'),cb=document.createElement('input');cb.type='checkbox';cb.checked=true;cb.dataset.c=th.dataset.c;
   l.appendChild(cb);l.appendChild(document.createTextNode(' '+th.textContent));list.appendChild(l);
   cb.addEventListener('change',function(){var off=[];list.querySelectorAll('input').forEach(function(x){if(!x.checked)off.push('.c'+x.dataset.c)});hide.textContent=off.length?off.join(',')+'{display:none}':''})})}
  menu.querySelector('button').addEventListener('click',function(ev){ev.stopPropagation();menu.classList.toggle('open')});
  list.addEventListener('click',function(ev){ev.stopPropagation()});
  document.addEventListener('click',function(){menu.classList.remove('open')})}
 var z=document.getElementById('zoom');
 if(z){document.querySelectorAll('td.img img').forEach(function(i){i.addEventListener('click',function(){z.querySelector('img').src=i.src;z.classList.add('on')})});
  z.addEventListener('click',function(){z.classList.remove('on')})}
})();
'@

function New-ToolkitHtmlReport {
    <#
    .SYNOPSIS
        Pure : document HTML complet d'un rapport.
    .PARAMETER Sections
        @{ Title; Rows; Severity (facultatif); Note (facultatif); Sensitive (en-tetes des
        colonnes a masquer, facultatif) } : un tableau par section.
    .PARAMETER Kpis
        Cartes de synthese @{ Label; Value; Tone = ok|warn|error|'' }. Absent : calculees
        par Get-ToolkitReportSummary.
    #>
    param(
        [Parameter(Mandatory)] [string]$Title,
        [AllowEmptyCollection()] [object[]]$Sections = @(),
        [AllowEmptyCollection()] [object[]]$Kpis = $null,
        [string]$Subtitle = '',
        [string]$CompanyName = '',
        [string]$ServerName = '',
        [string]$AppVersion = '',
        [datetime]$GeneratedAt = (Get-Date),
        [hashtable]$Strings = @{}
    )
    $e = { param($v) ConvertTo-ToolkitHtmlText $v }
    $t = { param($k, $d) if ($Strings[$k]) { $Strings[$k] } else { $d } }
    $secs = @($Sections | Where-Object { $_ })
    if ($null -eq $Kpis) { $Kpis = @(Get-ToolkitReportSummary -Sections $secs -Strings $Strings) }
    $hasSev = @($secs | Where-Object { @($_.Severity | Where-Object { $_ }).Count }).Count -gt 0
    $hasPw  = @($secs | Where-Object { @($_.Sensitive | Where-Object { $_ }).Count }).Count -gt 0
    $hasImg = $false
    foreach ($s in $secs) {
        foreach ($r in @($s.Rows | Where-Object { $_ })) {
            foreach ($p in $r.PSObject.Properties) { if ("$($p.Value)".StartsWith('data:image/')) { $hasImg = $true; break } }
            if ($hasImg) { break }
        }
        if ($hasImg) { break }
    }

    $meta = @()
    if ($ServerName) { $meta += (& $t 'HR_Server' 'Serveur') + ' ' + (& $e $ServerName) }
    $meta += (& $e ((& $t 'HR_GeneratedAt' 'Genere le {0}') -f $GeneratedAt.ToString('dd/MM/yyyy HH:mm')))

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("<!DOCTYPE html>`n<html lang=""fr""><head><meta charset=""utf-8""><meta name=""viewport"" content=""width=device-width,initial-scale=1"">")
    [void]$sb.Append("<title>$(& $e $Title)</title><style>$($script:ToolkitHtmlReportCss)</style></head><body>`n<header>")
    if ($CompanyName) { [void]$sb.Append("<div class=""co"">$(& $e $CompanyName)</div>") }
    [void]$sb.Append("<h1>$(& $e $Title)</h1><div class=""meta"">$($meta -join ' &middot; ')</div>")
    if ($Subtitle) { [void]$sb.Append("<div class=""sub"">$(& $e $Subtitle)</div>") }
    [void]$sb.Append("</header>`n<main>`n<div class=""cards"">")
    foreach ($k in @($Kpis | Where-Object { $_ })) {
        $tone = if ("$($k.Tone)" -in @('ok', 'warn', 'error')) { " $($k.Tone)" } else { '' }
        [void]$sb.Append("<div class=""card$tone""><div class=""l"">$(& $e $k.Label)</div><div class=""v"">$(& $e $k.Value)</div></div>")
    }
    [void]$sb.Append("</div>`n<div class=""tools""><input type=""search"" id=""q"" placeholder=""$(& $e (& $t 'HR_Search' 'Rechercher...'))"">")
    # Choix des colonnes (premier tableau du rapport) : utile pour les inventaires larges
    [void]$sb.Append("<div class=""colmenu"" id=""cols""><button type=""button"">$(& $e (& $t 'HR_Columns' 'Colonnes')) &#9662;</button><div class=""list""></div></div>")
    if ($hasSev) {
        [void]$sb.Append("<label><input type=""checkbox"" id=""p""> $(& $e (& $t 'HR_OnlyIssues' 'Problemes uniquement'))</label>")
    }
    if ($hasPw) {
        [void]$sb.Append("<label><input type=""checkbox"" id=""pw""> $(& $e (& $t 'HR_ShowPasswords' 'Afficher les mots de passe'))</label>")
    }
    [void]$sb.Append("<button type=""button"" onclick=""window.print()"">$(& $e (& $t 'HR_Print' 'Imprimer / PDF'))</button>")
    if ($hasSev) {
        [void]$sb.Append("<span class=""legend""><i style=""background:#fde8e8;border:1px solid #b91c1c""></i>$(& $e (& $t 'HR_LegendError' 'Probleme'))<i style=""background:#fff4d6;border:1px solid #d97706""></i>$(& $e (& $t 'HR_LegendWarn' 'A verifier'))</span>")
    }
    [void]$sb.Append("</div>`n")
    $n = 0
    foreach ($s in $secs) {
        $n++
        $rows = @($s.Rows | Where-Object { $null -ne $_ })
        [void]$sb.Append("<section><h2>$(& $e $s.Title)<span class=""count"">($($rows.Count))</span></h2>")
        if ($s.Note) { [void]$sb.Append("<p class=""note"">$(& $e $s.Note)</p>") }
        if ($rows.Count -eq 0) { [void]$sb.Append("<p class=""empty"">$(& $e (& $t 'HR_NoRows' 'Aucune donnee.'))</p>") }
        else { [void]$sb.Append((ConvertTo-ToolkitHtmlTable -Rows $rows -Severity @($s.Severity) -Sensitive @($s.Sensitive | Where-Object { $_ }) -Id "t$n")) }
        [void]$sb.Append("</section>`n")
    }
    $foot = 'Milestone Toolkit'
    if ($AppVersion) { $foot += " $AppVersion" }
    if ($hasImg) { [void]$sb.Append("<div id=""zoom""><img alt=""""></div>") }
    [void]$sb.Append("</main>`n<footer>$(& $e $foot)</footer>`n<script>$($script:ToolkitHtmlReportJs)</script>`n</body></html>")
    return $sb.ToString()
}

function ConvertTo-ToolkitImageDataUri {
    <#
    .SYNOPSIS
        Image incluse dans le HTML (data:image/...;base64). Sous Windows, reduite a
        MaxWidth pixels en JPEG : un inventaire de plusieurs centaines de captures reste
        un fichier raisonnable. Fichier absent ou illisible => ''.
    #>
    param([string]$Path, [int]$MaxWidth = 480)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    try {
        if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') {
            Add-Type -AssemblyName System.Drawing -ErrorAction Stop
            $img = [System.Drawing.Image]::FromFile($Path)
            try {
                $w = [Math]::Min($MaxWidth, $img.Width)
                $h = [int][Math]::Max(1, [Math]::Round($img.Height * $w / [double]$img.Width))
                $bmp = New-Object System.Drawing.Bitmap $w, $h
                try {
                    $g = [System.Drawing.Graphics]::FromImage($bmp)
                    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                    $g.DrawImage($img, 0, 0, $w, $h)
                    $g.Dispose()
                    $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
                    $ep = New-Object System.Drawing.Imaging.EncoderParameters 1
                    $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), ([long]80)
                    $ms = New-Object System.IO.MemoryStream
                    $bmp.Save($ms, $codec, $ep)
                    return 'data:image/jpeg;base64,' + [Convert]::ToBase64String($ms.ToArray())
                }
                finally { $bmp.Dispose() }
            }
            finally { $img.Dispose() }
        }
        $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
        $mime = @{ '.png' = 'image/png'; '.gif' = 'image/gif'; '.bmp' = 'image/bmp' }[$ext]
        if (-not $mime) { $mime = 'image/jpeg' }
        return "data:$mime;base64," + [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($Path))
    }
    catch {
        Write-ActivityLog "Image non incluse dans le rapport HTML ($Path) : $($_.Exception.Message)" -Level 'DEBUG'
        return ''
    }
}

function Get-ToolkitReportServerName {
    # Nom du serveur de gestion pour l'en-tete des rapports ('' si indisponible)
    try { return "$((Get-VmsManagementServer -ErrorAction Stop).Name)" }
    catch { return '' }
}

function Export-ToolkitReport {
    <#
    .SYNOPSIS
        Ecrit un rapport dans les formats choisis (Parametres) : HTML (defaut), Excel,
        CSV. Le fichier ouvert par "Ouvrir le resultat" est le HTML s'il est produit,
        sinon l'Excel, sinon le CSV. Renvoie la liste des fichiers ecrits.
    .PARAMETER Sections
        @{ Title; Rows; Severity; Note }. Excel : une feuille par section ; CSV : la
        premiere section seulement si elle est seule, sinon toutes les lignes avec une
        colonne "Section".
    #>
    param(
        [Parameter(Mandatory)] [hashtable]$Config,
        [Parameter(Mandatory)] [string]$Title,
        [Parameter(Mandatory)] [string]$FileName,
        [Parameter(Mandatory)] [AllowEmptyCollection()] [object[]]$Sections,
        [AllowEmptyCollection()] [object[]]$Kpis = $null,
        [string]$Subtitle = '',
        [scriptblock]$Log = {}
    )
    $formats = Get-ToolkitReportFormats -Config $Config
    $base = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
    $htmlPath = New-OutputFilePath -Directory $Config.outputDirectory -FileName "$base.html" -Timestamp:([bool]$Config.timestampFiles)
    $written = [System.Collections.Generic.List[string]]::new()
    $secs = @($Sections | Where-Object { $_ })

    if ($formats.Csv) {
        $csvPath = [System.IO.Path]::ChangeExtension($htmlPath, '.csv')
        try {
            $csvRows = if ($secs.Count -le 1) { @($secs | ForEach-Object { @($_.Rows) }) }
                       else { @(ConvertTo-ToolkitSectionRows -Sections $secs -Strings $script:T) }
            $enc = if ($Config.csvEncoding) { "$($Config.csvEncoding)" } else { 'UTF8' }
            $del = if ($Config.csvDelimiter) { "$($Config.csvDelimiter)" } else { ';' }
            $csvRows | Export-Csv -Path $csvPath -NoTypeInformation -Encoding $enc -Delimiter $del
            & $Log ($script:T.TX_LogCsvSaved -f $csvPath)
            Register-ActionOutput -Path $csvPath
            $written.Add($csvPath)
        }
        catch { & $Log ($script:T.Err_ExportCsv -f $_) }
    }
    if ($formats.Xlsx) {
        $xlsxPath = [System.IO.Path]::ChangeExtension($htmlPath, '.xlsx')
        $ok = if ($secs.Count -le 1) {
            Export-ToolkitXlsx -Rows @($secs | ForEach-Object { @($_.Rows) }) -Path $xlsxPath -Severity @($secs | ForEach-Object { @($_.Severity) }) -SheetName $Title -Log $Log
        } else {
            Export-ToolkitXlsx -Rows @(ConvertTo-ToolkitSectionRows -Sections $secs -Strings $script:T) -Path $xlsxPath -Severity @($secs | ForEach-Object { $s = $_; @(for ($i = 0; $i -lt @($s.Rows).Count; $i++) { if ($i -lt @($s.Severity).Count) { "$(@($s.Severity)[$i])" } else { '' } }) }) -SheetName $Title -Log $Log
        }
        if ($ok) {
            & $Log ($script:T.TX_LogXlsxSaved -f $xlsxPath)
            Register-ActionOutput -Path $xlsxPath
            $written.Add($xlsxPath)
        }
        elseif (-not $formats.Html -and -not $formats.Csv) {
            # Excel seul demande mais impossible : HTML de secours, pour ne pas repartir sans rien
            & $Log $script:T.HR_LogXlsxFallback
            $formats.Html = $true
        }
    }
    if ($formats.Html) {
        try {
            $html = New-ToolkitHtmlReport -Title $Title -Subtitle $Subtitle -Sections $secs -Kpis $Kpis `
                -CompanyName "$($Config.companyName)" -ServerName (Get-ToolkitReportServerName) `
                -AppVersion "$($Config.appVersion)" -Strings $script:T
            [System.IO.File]::WriteAllText($htmlPath, $html, [System.Text.UTF8Encoding]::new($true))
            & $Log ($script:T.HR_LogSaved -f $htmlPath)
            Register-ActionOutput -Path $htmlPath
            $written.Add($htmlPath)
        }
        catch {
            Write-ToolkitErrorLog $_ -Context 'Rapport HTML' -Level 'WARN'
            & $Log ($script:T.HR_LogFailed -f $_.Exception.Message)
        }
    }
    return $written.ToArray()
}

function ConvertTo-ToolkitSectionRows {
    <#
    .SYNOPSIS
        Pure : lignes de plusieurs sections a plat (CSV / Excel d'une seule feuille),
        avec une premiere colonne "Section". Colonnes : union de toutes les sections.
    #>
    param([AllowEmptyCollection()] [object[]]$Sections = @(), [hashtable]$Strings = @{})
    $colName = if ($Strings['HR_ColSection']) { $Strings['HR_ColSection'] } else { 'Section' }
    $headers = [System.Collections.Generic.List[string]]::new()
    foreach ($s in @($Sections | Where-Object { $_ })) {
        foreach ($r in @($s.Rows | Where-Object { $_ } | Select-Object -First 1)) {
            foreach ($p in $r.PSObject.Properties) { if (-not $headers.Contains($p.Name)) { $headers.Add($p.Name) } }
        }
    }
    foreach ($s in @($Sections | Where-Object { $_ })) {
        foreach ($r in @($s.Rows | Where-Object { $_ })) {
            $o = [ordered]@{ $colName = "$($s.Title)" }
            foreach ($h in $headers) { $o[$h] = if ($r.PSObject.Properties[$h]) { $r.$h } else { '' } }
            [pscustomobject]$o
        }
    }
}

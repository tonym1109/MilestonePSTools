<#
.SYNOPSIS
    Systeme de journalisation centralise (fichiers Logs/MilestoneXTool_AAAA-MM-JJ.log).
    Avant la 5.7.3 : MilestoneToolkit_AAAA-MM-JJ.log (encore lus et purges, voir Test-ToolkitLogFileName).
.DESCRIPTION
    Format d'une ligne :
        2026-12-11 14:30:05.123 [INFO ] [a1b2c3] Message
    - la date complete et les millisecondes permettent de mesurer des durees ;
    - [a1b2c3] identifie la session (un lancement de l'application) : si deux
      instances tournent en meme temps, leurs lignes restent distinguables ;
    - un message sur plusieurs lignes (detail d'erreur) est indente pour rester lisible.

    Niveau DEBUG : ecrit seulement si le "journal detaille" est active dans les
    Parametres ($script:LogDebugEnabled).
#>

if (-not $script:LogSessionId) {
    $script:LogSessionId = ([guid]::NewGuid().ToString('N')).Substring(0, 6)
}
if ($null -eq $script:LogDebugEnabled) { $script:LogDebugEnabled = $false }

function Write-ActivityLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)]
        [AllowEmptyString()]
        [string]$Message,

        [Parameter()]
        [ValidateSet('INFO', 'WARN', 'ERROR', 'SUCCESS', 'DEBUG')]
        [string]$Level = 'INFO',

        [Parameter()]
        [string]$LogDirectory = $script:ToolkitLogDirectory,

        [Parameter()]
        [scriptblock]$UICallback
    )

    if ($Level -eq 'DEBUG' -and -not $script:LogDebugEnabled) { return }

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'
    $prefix    = '{0} [{1,-5}] [{2}] ' -f $timestamp, $Level, $script:LogSessionId
    # Lignes suivantes d'un message multi-lignes : indentees sous la premiere
    $indent    = ' ' * $prefix.Length
    $body      = ($Message -replace "`r", '') -replace "`n", "`n$indent"
    $logLine   = "$prefix$body"

    if ($LogDirectory) {
        try {
            if (-not (Test-Path -LiteralPath $LogDirectory)) {
                New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null
            }
            $logFile   = Join-Path $LogDirectory ("MilestoneXTool_{0}.log" -f (Get-Date -Format 'yyyy-MM-dd'))
            $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
            # Deux fils (fenetre + taches en arriere-plan) ecrivent dans le meme fichier :
            # si l'autre fil l'a ouvert a cet instant, on reessaie brievement.
            for ($try = 1; $try -le 5; $try++) {
                try { [System.IO.File]::AppendAllText($logFile, "$logLine`r`n", $utf8NoBom); break }
                catch [System.IO.IOException] {
                    if ($try -eq 5) { throw }
                    Start-Sleep -Milliseconds (10 * $try)
                }
            }
        }
        catch {
            # Le journal ne doit jamais faire planter l'application (disque plein, droits...)
            Write-Verbose "Ecriture du journal impossible : $_"
        }
    }

    if ($UICallback) { & $UICallback $logLine }
}

function Format-ErrorDetail {
    <#
    .SYNOPSIS
        Transforme une erreur PowerShell en texte detaille pour le diagnostic :
        type d'exception, message, exceptions internes, commande et ligne en cause,
        pile d'appels des scripts.
    .EXAMPLE
        try { ... } catch { Write-ActivityLog (Format-ErrorDetail $_) -Level ERROR }
    #>
    param(
        [Parameter(Mandatory, Position = 0)] $ErrorRecord,
        [string]$Context
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    if ($Context) { $lines.Add("Contexte    : $Context") }

    $ex = if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) { $ErrorRecord.Exception }
          elseif ($ErrorRecord -is [System.Exception]) { $ErrorRecord }
          else { $null }

    if ($ex) {
        $lines.Add("Exception   : $($ex.GetType().FullName)")
        $lines.Add("Message     : $($ex.Message)")
        $inner = $ex.InnerException
        $depth = 0
        while ($inner -and $depth -lt 5) {
            $lines.Add("  Interne   : $($inner.GetType().FullName) : $($inner.Message)")
            $inner = $inner.InnerException
            $depth++
        }
    }
    else { $lines.Add("Message     : $ErrorRecord") }

    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) {
        $lines.Add("Categorie   : $($ErrorRecord.CategoryInfo.Category) ($($ErrorRecord.FullyQualifiedErrorId))")
        $inv = $ErrorRecord.InvocationInfo
        if ($inv) {
            if ($inv.MyCommand) { $lines.Add("Commande    : $($inv.MyCommand.Name)") }
            if ($inv.ScriptName) {
                $lines.Add("Emplacement : $(Split-Path -Leaf $inv.ScriptName):$($inv.ScriptLineNumber)")
            }
            if ($inv.Line) { $lines.Add("Ligne       : $($inv.Line.Trim())") }
        }
        if ($ErrorRecord.ScriptStackTrace) {
            $lines.Add('Pile d''appels :')
            foreach ($frame in ($ErrorRecord.ScriptStackTrace -split "`r?`n")) {
                # Chemins raccourcis : seul le nom du fichier est utile
                $lines.Add('  ' + ($frame -replace '[A-Za-z]:\\[^:]*\\([^\\:]+\.ps1)', '$1' -replace '/[^:]*/([^/:]+\.ps1)', '$1'))
            }
        }
    }
    return ($lines -join "`n")
}

function Write-ToolkitErrorLog {
    <#
    .SYNOPSIS
        Ecrit le detail complet d'une erreur dans le fichier journal (pas a l'ecran).
        A appeler dans un bloc catch : Write-ToolkitErrorLog $_ -Context 'Export Excel'
    #>
    param(
        [Parameter(Mandatory, Position = 0)] $ErrorRecord,
        [string]$Context,
        [ValidateSet('ERROR', 'WARN', 'DEBUG')] [string]$Level = 'ERROR'
    )
    $script:LastLoggedError = $ErrorRecord
    Write-ActivityLog -Message ("Detail technique :`n" + (Format-ErrorDetail $ErrorRecord -Context $Context)) -Level $Level
}

<#
.SYNOPSIS
    Supprime les anciens fichiers de log. A appeler une fois au demarrage.
.PARAMETER LogDirectory
    Dossier des logs.
.PARAMETER RetentionDays
    Age maximal (jours) au-dela duquel un log est supprime. Defaut : 30.
#>
function Test-ToolkitLogFileName {
    # Pure : fichier journal de l'outil ? (nom actuel, ancien nom d'avant la 5.7.3, transcription)
    param([string]$Name)
    return ($Name -like 'MilestoneXTool_*.log' -or $Name -like 'MilestoneToolkit_*.log' -or $Name -like 'Transcript_*.txt')
}

function Remove-OldLogs {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string]$LogDirectory,
        [Parameter()] [int]$RetentionDays = 30
    )
    if (-not (Test-Path $LogDirectory)) { return }
    $limit = (Get-Date).AddDays(-$RetentionDays)
    Get-ChildItem -Path $LogDirectory -File -ErrorAction SilentlyContinue |
        Where-Object { Test-ToolkitLogFileName $_.Name } |
        Where-Object { $_.LastWriteTime -lt $limit } |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

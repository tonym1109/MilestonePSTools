<#
.SYNOPSIS
    Execution en parallele (plusieurs cameras a la fois) pour les actions longues :
    captures d'images, statistiques d'enregistrement, lecture des flux.
.DESCRIPTION
    Pourquoi : sur un gros site (des centaines de cameras), chaque appel au serveur
    attend sa reponse avant de passer a la camera suivante. Interroger 4 cameras en
    meme temps divise le temps total d'autant (le serveur n'est pas le facteur limitant).

    Meme modele que MilestonePSTools lui-meme (classe LocalJobRunner, utilisee par
    Get-VmsCameraReport et Get-PlaybackInfo -Parallel) : un "pool" de runspaces dans
    le MEME processus, qui importe le module. La connexion MIP SDK est globale au
    processus : les runspaces du pool la voient sans se reconnecter.

    Regles pour le bloc de code passe a Invoke-ToolkitParallel :
      - il recoit (element, arguments partages) ;
      - il doit etre AUTONOME : dans le pool, les fonctions de l'outil et $script:T
        n'existent pas (seulement les modules importes) ;
      - une erreur est capturee dans le resultat (jamais d'exception pour un element).

    Repli : si le pool ne peut pas etre cree, ou si le premier element echoue pour une
    raison de module/connexion, tout est execute dans le runspace courant (une ligne
    WARN dans le journal, une seule fois).
#>

$script:ParallelismDefault = 4
$script:ParallelismMin     = 1
$script:ParallelismMax     = 16

# Enveloppe executee pour CHAQUE element (dans le pool ou ici) : mesure la duree et
# capture l'erreur. Texte (et non bloc de code) : un bloc de code appartient au
# runspace qui l'a cree et ne doit pas etre execute dans un autre.
$script:ToolkitParallelWrapper = @'
param([string]$ToolkitCode, $ToolkitItem, $ToolkitShared)
$ErrorActionPreference = 'Stop'
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$res = $null; $err = $null
try {
    $res = & ([scriptblock]::Create($ToolkitCode)) $ToolkitItem $ToolkitShared
}
catch { $err = $_ }
[pscustomobject]@{ Result = $res; ErrorRecord = $err; Seconds = $sw.Elapsed.TotalSeconds }
'@

# Pool partage : cree une fois (premiere action en parallele), puis reutilise par toutes
# les actions. Chaque fil du pool importe MilestonePSTools (module lourd : plusieurs
# secondes, davantage au premier lancement) ; avant la 5.3.2 ce cout etait paye a CHAQUE
# action. Reinitialise si les modules ou le nombre de fils changent.
$script:ToolkitSharedPool = $null

function Get-ToolkitSharedPoolKey {
    # Pure : identifie la configuration d'un pool (modules + nombre de fils)
    param([AllowNull()] [AllowEmptyCollection()] [string[]]$Modules, [int]$ThrottleLimit)
    return ('{0}|{1}' -f $ThrottleLimit, ((@($Modules | Where-Object { $_ }) | Sort-Object) -join ';'))
}

function New-ToolkitRunspacePool {
    # Cree et ouvre un pool dont chaque fil importe les modules donnes
    param([AllowNull()] [AllowEmptyCollection()] [string[]]$Modules, [int]$ThrottleLimit)
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') {
        # Meme politique que le reste de l'application (sinon import du module refuse)
        try { $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass } catch { Write-Verbose "$_" }
    }
    $mods = @($Modules | Where-Object { $_ })
    if ($mods.Count -gt 0) { $iss.ImportPSModule([string[]]$mods) }
    $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Max(1, $ThrottleLimit), $iss, $Host)
    $pool.Open()
    return $pool
}

function Get-ToolkitSharedPool {
    <#
    .SYNOPSIS
        Retourne le pool partage (le cree si besoin). @{ Pool; Fresh = $true s'il vient
        d'etre cree }. Leve une exception si la creation echoue.
    #>
    param([AllowNull()] [AllowEmptyCollection()] [string[]]$Modules, [int]$ThrottleLimit,
          [scriptblock]$Factory = { param($m, $t) New-ToolkitRunspacePool -Modules $m -ThrottleLimit $t })
    $key = Get-ToolkitSharedPoolKey -Modules $Modules -ThrottleLimit $ThrottleLimit
    $cur = $script:ToolkitSharedPool
    if ($cur -and $cur.Key -eq $key -and "$($cur.Pool.RunspacePoolStateInfo.State)" -eq 'Opened') {
        return @{ Pool = $cur.Pool; Fresh = $false }
    }
    Close-ToolkitSharedPool
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    if ($script:ReportStep -and $script:T -and $script:T['PAR_LogPrepare']) {
        try { & $script:ReportStep ($script:T['PAR_LogPrepare'] -f $ThrottleLimit) } catch { Write-Verbose "$_" }
    }
    try { $pool = & $Factory $Modules $ThrottleLimit }
    finally { if ($script:ReportStep) { try { & $script:ReportStep $null } catch { Write-Verbose "$_" } } }
    $script:ToolkitSharedPool = @{ Pool = $pool; Key = $key }
    if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) {
        Write-ActivityLog ("Traitement parallele : pool de {0} fil(s) ouvert en {1:N1} s" -f $ThrottleLimit, $clock.Elapsed.TotalSeconds) -Level 'INFO'
    }
    return @{ Pool = $pool; Fresh = $true }
}

function Close-ToolkitSharedPool {
    # Ferme le pool partage (changement de reglage, pool casse, fin de session)
    $cur = $script:ToolkitSharedPool
    $script:ToolkitSharedPool = $null
    if (-not $cur -or -not $cur.Pool) { return }
    try { $cur.Pool.Close() } catch { Write-Verbose "$_" }
    try { $cur.Pool.Dispose() } catch { Write-Verbose "$_" }
}

function Get-ToolkitParallelism {
    <#
    .SYNOPSIS
        Nombre de cameras traitees en meme temps (parametre "parallelism", 1 a 16).
        Lit $Config.parallelism, sinon les parametres de l'application, sinon 4.
    #>
    param([System.Collections.IDictionary]$Config)
    $value = $null
    if ($Config -and $Config.Contains('parallelism')) { $value = $Config['parallelism'] }
    elseif ($script:Settings -and $script:Settings -is [System.Collections.IDictionary] -and $script:Settings.Contains('parallelism')) {
        $value = $script:Settings['parallelism']
    }
    $n = 0
    if (-not [int]::TryParse("$value", [ref]$n)) { return $script:ParallelismDefault }
    return [Math]::Min($script:ParallelismMax, [Math]::Max($script:ParallelismMin, $n))
}

function Get-ToolkitParallelModulePath {
    <#
    .SYNOPSIS
        Chemins des modules a importer dans les runspaces du pool : MilestonePSTools
        (et ses dependances) tels que charges ici. Vide si le module n'est pas charge.
    #>
    param([string[]]$Name = @('MilestonePSTools'))
    $loaded = @($Name | Where-Object { Get-Module -Name $_ })
    if ($loaded.Count -eq 0) { return @() }
    if (Get-Command Get-ToolkitModuleImportPath -ErrorAction SilentlyContinue) {
        return @(Get-ToolkitModuleImportPath -Name $loaded)
    }
    return @($loaded | ForEach-Object { (Get-Module -Name $_ | Select-Object -First 1).Path })
}

function Test-ToolkitParallelFallbackError {
    <#
    .SYNOPSIS
        $true si l'erreur montre que le pool ne peut pas travailler (commande inconnue,
        module absent, connexion Milestone invisible) : on repasse alors en sequentiel.
        Une erreur "normale" (camera injoignable...) retourne $false.
    #>
    param([AllowNull()] $ErrorRecord)
    if ($null -eq $ErrorRecord) { return $false }
    $ex = if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) { $ErrorRecord.Exception } else { $ErrorRecord }
    if ($ex -is [System.Management.Automation.CommandNotFoundException]) { return $true }
    $msg = if ($ex -is [System.Exception]) { $ex.Message } else { "$ErrorRecord" }
    return [bool]($msg -match '(?i)is not recognized|n''est pas reconnu|not connected|no connection to|Connect-(ManagementServer|Vms)|not logged|LoginSettings|Assert-VmsRequirementsMet|module could not be loaded')
}

function Test-ToolkitProgressStep {
    <#
    .SYNOPSIS
        $true quand $Done franchit un palier de $StepPercent % (et au dernier element) :
        sert a resumer l'avancement dans le journal sans une ligne par camera.
    .EXAMPLE
        Test-ToolkitProgressStep -Done 10 -Total 100   -> $true (10 %)
        Test-ToolkitProgressStep -Done 11 -Total 100   -> $false
    #>
    param([int]$Done, [int]$Total, [int]$StepPercent = 10)
    if ($Total -le 0 -or $Done -le 0) { return $false }
    if ($Done -ge $Total) { return $true }
    if ($StepPercent -le 0) { $StepPercent = 10 }
    $steps = [Math]::Max(1, [int][Math]::Floor(100 / $StepPercent))
    $now   = [Math]::Floor(($Done * $steps) / $Total)
    $prev  = [Math]::Floor((($Done - 1) * $steps) / $Total)
    return $now -gt $prev
}

function Write-ToolkitPhaseDuration {
    <#
    .SYNOPSIS
        Journalise (niveau DEBUG) la duree d'une etape : sert a mesurer les gains sur
        un vrai site sans encombrer le journal de la fenetre.
    #>
    param([string]$Action, [string]$Phase, [System.Diagnostics.Stopwatch]$Stopwatch, [int]$Count = -1)
    if (-not $Stopwatch) { return }
    $suffix = if ($Count -ge 0) { " ($Count elements)" } else { '' }
    if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) {
        Write-ActivityLog ("Duree {0} / {1} : {2:N1} s{3}" -f $Action, $Phase, $Stopwatch.Elapsed.TotalSeconds, $suffix) -Level 'DEBUG'
    }
}

function New-ToolkitParallelResult {
    param($Item, [int]$Index, $Raw, $ErrorRecord)
    $res = $null; $seconds = 0.0
    if ($Raw) {
        $res = $Raw.Result
        $seconds = [double]$Raw.Seconds
        if (-not $ErrorRecord) { $ErrorRecord = $Raw.ErrorRecord }
    }
    $msg = $null
    if ($ErrorRecord) {
        $msg = if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) { "$($ErrorRecord.Exception.Message)" }
               elseif ($ErrorRecord -is [System.Exception]) { $ErrorRecord.Message } else { "$ErrorRecord" }
        if (-not $msg) { $msg = "$ErrorRecord" }
    }
    [pscustomobject]@{
        Index       = $Index
        Item        = $Item
        Result      = $res
        Error       = $msg
        ErrorRecord = $ErrorRecord
        Seconds     = $seconds
    }
}

function Invoke-ToolkitParallel {
    <#
    .SYNOPSIS
        Execute $ScriptBlock pour chaque element de $InputObject, $ThrottleLimit a la fois.
    .PARAMETER ScriptBlock
        Bloc AUTONOME : param($Item, $Shared). Voir l'en-tete du fichier.
    .PARAMETER Arguments
        Donnees partagees passees a chaque appel (2e parametre). Lecture seule de
        preference : elles sont vues en meme temps par plusieurs fils.
    .PARAMETER Cancel
        Verifie entre deux resultats : s'il retourne $true, le travail en attente est arrete.
    .PARAMETER OnResult
        Appele ICI (jamais dans le pool) pour chaque resultat, des son arrivee :
        param($Result). Permet de journaliser et de tenir des compteurs sans concurrence.
    .PARAMETER OnProgress
        Appele apres chaque resultat : param($Done, $Total).
    .PARAMETER Modules
        Chemins des modules a importer dans le pool (Get-ToolkitParallelModulePath).
    .PARAMETER MinParallelItems
        En dessous de ce nombre d'elements, execution sequentielle (ouvrir un pool et
        importer le module prend quelques secondes : inutile pour 2 cameras).
    .NOTES
        OnResult / OnProgress sont executes DANS cette fonction (portee dynamique) : pour
        modifier un compteur de l'appelant, utiliser une table (@{ Ok = 0 }) et non
        "$compteur++" (qui creerait une copie locale). Les variables internes portent le
        prefixe $tp pour ne pas masquer celles de l'appelant.
    .OUTPUTS
        Un objet par element traite (ordre d'origine) : Index, Item, Result, Error
        (message ou $null), ErrorRecord, Seconds. Les elements non traites (annulation)
        sont absents.
    #>
    param(
        [AllowNull()] [AllowEmptyCollection()] [object[]]$InputObject,
        [Parameter(Mandatory)] [scriptblock]$ScriptBlock,
        [int]$ThrottleLimit = $script:ParallelismDefault,
        [scriptblock]$Cancel = { $false },
        [scriptblock]$OnResult,
        [scriptblock]$OnProgress,
        [AllowNull()] [AllowEmptyCollection()] [string[]]$Modules = @(),
        [AllowNull()] $Arguments = $null,
        [int]$MinParallelItems = 8,
        [string]$Name = 'parallele'
    )

    $tpItems   = @($InputObject)
    $tpTotal   = $tpItems.Count
    $tpResults = New-Object 'object[]' $tpTotal
    $tpState   = @{ Done = 0 }
    if ($tpTotal -eq 0) { return @() }
    $tpCode    = $ScriptBlock.ToString()
    $tpThrottle = [Math]::Min($script:ParallelismMax, [Math]::Max(1, $ThrottleLimit))

    # Enregistre un resultat (toujours dans CE runspace : pas d'acces concurrent)
    $tpComplete = {
        param($tpR)
        $tpResults[$tpR.Index] = $tpR
        $tpState.Done++
        if ($OnResult)   { & $OnResult $tpR }
        if ($OnProgress) { & $OnProgress $tpState.Done $tpTotal }
    }

    $tpRunSequential = {
        param([int]$From)
        $tpWrapper = [scriptblock]::Create($script:ToolkitParallelWrapper)
        for ($tpI = $From; $tpI -lt $tpTotal; $tpI++) {
            if (& $Cancel) { break }
            $tpRaw = $null; $tpEr = $null
            try { $tpRaw = & $tpWrapper $tpCode $tpItems[$tpI] $Arguments } catch { $tpEr = $_ }
            & $tpComplete (New-ToolkitParallelResult -Item $tpItems[$tpI] -Index $tpI -Raw $tpRaw -ErrorRecord $tpEr)
        }
    }

    $tpClock = [System.Diagnostics.Stopwatch]::StartNew()
    # Peu d'elements : traitement direct (ouvrir un pool coute plus cher que le gain)
    if ($tpThrottle -le 1 -or $tpTotal -lt [Math]::Max(2, $MinParallelItems)) {
        & $tpRunSequential 0
        Write-ToolkitParallelDebug ("{0} : {1} element(s) en sequentiel, {2:N1} s" -f $Name, $tpTotal, $tpClock.Elapsed.TotalSeconds)
        return @($tpResults | Where-Object { $null -ne $_ })
    }

    $tpPool = $null
    $tpFresh = $false
    $tpJobs = [System.Collections.Generic.List[object]]::new()
    $tpFallback = $null
    try {
        try {
            $tpShared = Get-ToolkitSharedPool -Modules $Modules -ThrottleLimit $tpThrottle
            $tpPool = $tpShared.Pool
            $tpFresh = $tpShared.Fresh
        }
        catch { $tpFallback = "pool indisponible : $($_.Exception.Message)" }

        $tpStart = {
            param([int]$Index)
            $tpPs = [powershell]::Create()
            $tpPs.RunspacePool = $tpPool
            [void]$tpPs.AddScript($script:ToolkitParallelWrapper).AddArgument($tpCode).AddArgument($tpItems[$Index]).AddArgument($Arguments)
            $tpJob = @{ Index = $Index; Ps = $tpPs; Handle = $tpPs.BeginInvoke() }
            $tpJobs.Add($tpJob)
            return $tpJob
        }
        $tpReceive = {
            param($tpJob)
            $tpRaw = $null; $tpEr = $null
            try {
                $tpOut = $tpJob.Ps.EndInvoke($tpJob.Handle)
                if ($tpOut -and $tpOut.Count -gt 0) { $tpRaw = $tpOut[0] }
                elseif ($tpJob.Ps.Streams.Error.Count -gt 0) { $tpEr = $tpJob.Ps.Streams.Error[0] }
            }
            catch {
                $tpEr = if ($_.Exception.InnerException) { $_.Exception.InnerException } else { $_.Exception }
            }
            [void]$tpJobs.Remove($tpJob)
            try { $tpJob.Ps.Dispose() } catch { Write-Verbose "$_" }
            return (New-ToolkitParallelResult -Item $tpItems[$tpJob.Index] -Index $tpJob.Index -Raw $tpRaw -ErrorRecord $tpEr)
        }

        $tpNext = 0
        if (-not $tpFallback -and $tpFresh) {
            # Pool tout neuf : premier element seul, pour prouver que le pool voit le module
            # et la connexion avant d'y envoyer tout le reste (pool deja eprouve : inutile).
            $tpProbe = & $tpStart 0
            while (-not $tpProbe.Handle.IsCompleted) {
                if (& $Cancel) { break }
                Start-Sleep -Milliseconds 50
            }
            if ($tpProbe.Handle.IsCompleted) {
                $tpFirst = & $tpReceive $tpProbe
                if ($tpFirst.Error -and (Test-ToolkitParallelFallbackError $tpFirst.ErrorRecord)) {
                    $tpFallback = "premier element en echec : $($tpFirst.Error)"
                }
                else { & $tpComplete $tpFirst; $tpNext = 1 }
            }
        }

        if ($tpFallback) {
            # Repli : une seule ligne WARN, puis tout dans le runspace courant
            if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) {
                Write-ActivityLog ("Execution en parallele impossible ({0}) : traitement sequentiel. {1}" -f $Name, $tpFallback) -Level 'WARN'
            }
            if ($tpPool) { Close-ToolkitSharedPool; $tpPool = $null }
            & $tpRunSequential 0
            return @($tpResults | Where-Object { $null -ne $_ })
        }

        # Le pool met lui-meme en file d'attente au-dela de $tpThrottle elements en cours
        if (-not (& $Cancel)) {
            for ($tpI = $tpNext; $tpI -lt $tpTotal; $tpI++) { [void](& $tpStart $tpI) }
        }
        while ($tpJobs.Count -gt 0) {
            if (& $Cancel) { break }
            $tpDoneJobs = @($tpJobs | Where-Object { $_.Handle.IsCompleted })
            if ($tpDoneJobs.Count -eq 0) { Start-Sleep -Milliseconds 50; continue }
            foreach ($tpJ in $tpDoneJobs) { & $tpComplete (& $tpReceive $tpJ) }
        }
        Write-ToolkitParallelDebug ("{0} : {1} element(s), {2} a la fois, {3:N1} s" -f $Name, $tpState.Done, $tpThrottle, $tpClock.Elapsed.TotalSeconds)
    }
    finally {
        # Annulation ou erreur : arret du travail en attente (les elements pas encore
        # demarres s'arretent tout de suite ; une capture en cours finit son delai).
        foreach ($tpJ in @($tpJobs)) {
            try { [void]$tpJ.Ps.BeginStop($null, $null) } catch { Write-Verbose "$_" }
        }
        foreach ($tpJ in @($tpJobs)) {
            try { $tpJ.Ps.Dispose() } catch { Write-Verbose "$_" }
        }
        # Le pool partage reste ouvert pour l'action suivante. Exception : travail
        # interrompu (annulation) avec des fils encore occupes -> pool ferme, recree au besoin.
        if ($tpPool -and $tpJobs.Count -gt 0) { Close-ToolkitSharedPool }
    }
    return @($tpResults | Where-Object { $null -ne $_ })
}

function Write-ToolkitParallelDebug {
    # Journal DEBUG, sans echec si Write-ActivityLog n'est pas charge (tests)
    param([string]$Message)
    if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) { Write-ActivityLog $Message -Level 'DEBUG' }
}

# ============================================================
# Appels Milestone groupes (utilises par plusieurs actions)
# ============================================================

function Split-ToolkitBatch {
    <#
    .SYNOPSIS
        Decoupe une liste en lots d'au plus $Size elements (le dernier peut etre plus petit).
        Retourne une liste de tableaux (jamais "deroulee" par PowerShell).
    #>
    param([AllowNull()] [AllowEmptyCollection()] [object[]]$InputObject, [int]$Size = 50)
    $all   = @($InputObject)
    $out   = [System.Collections.Generic.List[object]]::new()
    if ($Size -lt 1) { $Size = 1 }
    for ($i = 0; $i -lt $all.Count; $i += $Size) {
        $end = [Math]::Min($all.Count, $i + $Size) - 1
        $out.Add([object[]]$all[$i..$end])
    }
    return , $out.ToArray()
}

function Get-ToolkitBatchSize {
    <#
    .SYNOPSIS
        Taille de lot : environ 4 lots par fil (annulation et progression restent fluides),
        au moins $Min elements par lot (chaque lot a un petit cout fixe).
    #>
    param([int]$Count, [int]$Parallelism, [int]$Min = 10)
    if ($Count -le 0) { return $Min }
    $p = [Math]::Max(1, $Parallelism)
    return [int][Math]::Max($Min, [Math]::Ceiling($Count / ($p * 4)))
}

function Get-ToolkitCameraStream {
    <#
    .SYNOPSIS
        Flux actives (Get-VmsCameraStream -Enabled) de toutes les cameras, par lots
        traites en parallele : Get-VmsCameraStream interroge le serveur camera par camera.
    .DESCRIPTION
        Leve une exception si TOUS les lots echouent (meme comportement qu'avant pour
        l'appelant) ; un lot en echec isole est seulement journalise.
    #>
    param(
        [object[]]$Cameras,
        [int]$Parallelism = $script:ParallelismDefault,
        [scriptblock]$Cancel = { $false }
    )
    $cams = @($Cameras | Where-Object { $_ })
    if ($cams.Count -eq 0) { return @() }
    $useParam = @((Get-Command Get-VmsCameraStream -ErrorAction Stop).Parameters.Keys) -contains 'Camera'
    $batches  = Split-ToolkitBatch -InputObject $cams -Size (Get-ToolkitBatchSize -Count $cams.Count -Parallelism $Parallelism)
    $work = if ($useParam) {
        { param($Item, $Shared) Get-VmsCameraStream -Camera $Item -Enabled -ErrorAction Stop }
    } else {
        { param($Item, $Shared) $Item | Get-VmsCameraStream -Enabled -ErrorAction Stop }
    }
    $results = @(Invoke-ToolkitParallel -InputObject $batches -ScriptBlock $work -ThrottleLimit $Parallelism `
        -Modules (Get-ToolkitParallelModulePath) -Cancel $Cancel -Name 'Flux video')
    $failed = @($results | Where-Object { $_.Error })
    if ($results.Count -gt 0 -and $failed.Count -eq $results.Count) { throw $failed[0].Error }
    foreach ($f in $failed) {
        if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) {
            Write-ActivityLog ("Flux video : lot de {0} camera(s) en echec : {1}" -f @($f.Item).Count, $f.Error) -Level 'WARN'
        }
    }
    $streams = [System.Collections.Generic.List[object]]::new()
    foreach ($r in $results) { foreach ($s in @($r.Result)) { if ($null -ne $s) { $streams.Add($s) } } }
    return $streams.ToArray()
}

function Get-ToolkitPlaybackInfo {
    <#
    .SYNOPSIS
        Premier/dernier enregistrement de toutes les cameras (Get-PlaybackInfo) en UN appel.
    .DESCRIPTION
        Pourquoi : "$cameras | Get-PlaybackInfo -Parallel" traite chaque camera recue par
        le pipeline separement ; le module ignore alors -Parallel (moins de 60 elements a
        la fois) et interroge les cameras une par une. Passer tous les chemins d'un coup
        (-Path) active vraiment le parallelisme du module au-dela de 60 cameras.
        Une erreur sur une camera ne fait plus perdre les autres : elle est journalisee.
        Leve une exception si AUCUNE camera n'a repondu et qu'il y a eu des erreurs.
    #>
    param([object[]]$Cameras, [scriptblock]$Log)
    $cams = @($Cameras | Where-Object { $_ })
    if ($cams.Count -eq 0) { return @() }
    $names  = @((Get-Command Get-PlaybackInfo -ErrorAction Stop).Parameters.Keys)
    $common = @{ ErrorAction = 'SilentlyContinue'; ErrorVariable = 'pbErrors'; WarningAction = 'SilentlyContinue' }
    # Le module avertit (et ignore -Parallel) en dessous de 61 elements
    if ($names -contains 'Parallel' -and $cams.Count -gt 60) { $common['Parallel'] = $true }
    $paths = @($cams | ForEach-Object { "$($_.Path)" } | Where-Object { $_ })
    $pbErrors = $null
    $out = if ($names -contains 'Path' -and $paths.Count -eq $cams.Count) {
        @(Get-PlaybackInfo -Path $paths @common)
    } else {
        @($cams | Get-PlaybackInfo @common)
    }
    $errs = @($pbErrors | Where-Object { $_ })
    if ($errs.Count -gt 0) {
        if ($out.Count -eq 0) { throw $errs[0] }
        foreach ($e in $errs) {
            if (Get-Command Write-ActivityLog -ErrorAction SilentlyContinue) { Write-ActivityLog "Get-PlaybackInfo : $e" -Level 'DEBUG' }
        }
        if ($Log) { & $Log ($script:T.PAR_LogPartialErrors -f 'Get-PlaybackInfo', $errs.Count, "$($errs[0])") }
    }
    return $out
}

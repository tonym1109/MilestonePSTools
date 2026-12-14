<#
.SYNOPSIS
    Compatibilite entre versions de MilestonePSTools (voir docs/MilestonePSTools-changelog.md).
.DESCRIPTION
    Le module renomme ou enrichit regulierement ses commandes :
      - 25.1.39 : Get-LicensedProducts -> Get-VmsLicensedProducts, Get-LicenseDetails ->
        Get-VmsLicenseDetails (l'ancien nom reste un alias qui affiche un avertissement) ;
      - 25.2.38 : Get-ItemState accepte -Timeout (sinon blocage d'1 min si l'Event Server
        ne repond pas) ;
      - 25.2.21 : Get-VmsHardware ne renvoie plus que le materiel ACTIVE par defaut
        (-EnableFilter All pour tout avoir).
    Ces fonctions appellent le nom moderne / le parametre moderne quand il existe, et
    reprennent l'ancien comportement sinon. Les verifications (Get-Command) sont mises en
    cache : elles ne coutent qu'une fois par session (ou par moteur d'arriere-plan).
#>

# Delai maximal d'attente de l'Event Server pour Get-ItemState (secondes).
# Le module attend 60 s par defaut : trop long quand l'Event Server est arrete.
$script:VmsItemStateTimeoutSeconds = 30

# Recherche d'une commande : remplacable dans les tests par une fausse table de commandes.
$script:VmsCompatCommandLookup = { param([string]$Name) Get-Command -Name $Name -ErrorAction SilentlyContinue | Select-Object -First 1 }
$script:VmsCompatCache = @{}

function Reset-VmsCompatCache {
    # A appeler si le module est recharge (ou dans les tests)
    $script:VmsCompatCache = @{}
}

function Get-VmsCompatCommandInfo {
    # Commande trouvee ($null sinon), via la table injectable
    param([Parameter(Mandatory)] [string]$Name)
    return (& $script:VmsCompatCommandLookup $Name)
}

function Resolve-VmsCommandName {
    <#
    .SYNOPSIS
        Premier nom disponible parmi Candidates (du plus recent au plus ancien).
    .DESCRIPTION
        Un ALIAS n'est retenu qu'en dernier recours : dans les versions recentes, les
        anciens noms sont des alias qui affichent un avertissement d'obsolescence.
        Seul un resultat positif est mis en cache (le module peut etre charge plus tard).
    #>
    param([Parameter(Mandatory)] [string[]]$Candidates)
    $key = 'cmd|' + ($Candidates -join '|')
    if ($script:VmsCompatCache.ContainsKey($key)) { return $script:VmsCompatCache[$key] }

    $found = $null
    $aliasFallback = $null
    foreach ($name in $Candidates) {
        $cmd = Get-VmsCompatCommandInfo -Name $name
        if (-not $cmd) { continue }
        if ("$($cmd.CommandType)" -eq 'Alias') {
            if (-not $aliasFallback) { $aliasFallback = $name }
            continue
        }
        $found = $name
        break
    }
    if (-not $found) { $found = $aliasFallback }
    if (-not $found) { throw "Commande introuvable : $($Candidates -join ' / '). Le module MilestonePSTools est-il charge ?" }
    $script:VmsCompatCache[$key] = $found
    return $found
}

function Test-VmsCommandParameter {
    <#
    .SYNOPSIS
        $true si la commande existe et accepte ce parametre (resultat mis en cache).
    #>
    param([Parameter(Mandatory)] [string]$Command, [Parameter(Mandatory)] [string]$Parameter)
    $key = "param|$Command|$Parameter"
    if ($script:VmsCompatCache.ContainsKey($key)) { return $script:VmsCompatCache[$key] }
    $cmd = Get-VmsCompatCommandInfo -Name $Command
    if (-not $cmd) { return $false }   # pas de cache : le module n'est peut-etre pas encore charge
    $ok = [bool]($cmd.Parameters -and $cmd.Parameters.ContainsKey($Parameter))
    $script:VmsCompatCache[$key] = $ok
    return $ok
}

function Test-VmsParameterIsArray {
    <#
    .SYNOPSIS
        $true si le parametre accepte un tableau (ex. -DeviceId [guid[]]) : permet
        d'envoyer plusieurs elements en un seul appel au serveur.
    #>
    param([Parameter(Mandatory)] [string]$Command, [Parameter(Mandatory)] [string]$Parameter)
    $key = "array|$Command|$Parameter"
    if ($script:VmsCompatCache.ContainsKey($key)) { return $script:VmsCompatCache[$key] }
    if (-not (Test-VmsCommandParameter -Command $Command -Parameter $Parameter)) { return $false }
    $type = (Get-VmsCompatCommandInfo -Name $Command).Parameters[$Parameter].ParameterType
    $ok = [bool]($type -and $type.IsArray)
    $script:VmsCompatCache[$key] = $ok
    return $ok
}

function Get-VmsItemStateParameters {
    <#
    .SYNOPSIS
        Parametres a passer a Get-ItemState : -Timeout seulement si le module le connait (25.2.38+).
    #>
    param([switch]$CamerasOnly, [int]$TimeoutSeconds = $script:VmsItemStateTimeoutSeconds)
    $p = @{}
    if ($CamerasOnly) { $p['CamerasOnly'] = $true }
    if ($TimeoutSeconds -gt 0 -and (Test-VmsCommandParameter -Command 'Get-ItemState' -Parameter 'Timeout')) {
        $p['Timeout'] = [timespan]::FromSeconds($TimeoutSeconds)
    }
    return $p
}

function Get-VmsEnableFilterAllParameters {
    # @{ EnableFilter = 'All' } si la commande le supporte, sinon table vide (ancien comportement)
    param([Parameter(Mandatory)] [string]$Command)
    $p = @{}
    if (Test-VmsCommandParameter -Command $Command -Parameter 'EnableFilter') { $p['EnableFilter'] = 'All' }
    return $p
}

function Get-VmsLicensedProductsCompat {
    [CmdletBinding()]
    param()
    $name = Resolve-VmsCommandName -Candidates @('Get-VmsLicensedProducts', 'Get-LicensedProducts')
    & $name -ErrorAction $ErrorActionPreference
}

function Get-VmsLicenseDetailsCompat {
    [CmdletBinding()]
    param()
    $name = Resolve-VmsCommandName -Candidates @('Get-VmsLicenseDetails', 'Get-LicenseDetails')
    & $name -ErrorAction $ErrorActionPreference
}

function Get-VmsLicenseInfoCompat {
    # Produit principal, SLC, niveau Care (Get-VmsLicenseInfo ; ancien nom Get-LicenseInfo)
    [CmdletBinding()]
    param()
    $name = Resolve-VmsCommandName -Candidates @('Get-VmsLicenseInfo', 'Get-LicenseInfo')
    & $name -ErrorAction $ErrorActionPreference
}

function Get-VmsLicenseOverviewCompat {
    # Utilisation par type de licence (Get-VmsLicenseOverview ; ancien nom Get-LicenseOverview)
    [CmdletBinding()]
    param()
    $name = Resolve-VmsCommandName -Candidates @('Get-VmsLicenseOverview', 'Get-LicenseOverview')
    & $name -ErrorAction $ErrorActionPreference
}

function Get-VmsItemStateCompat {
    [CmdletBinding()]
    param([switch]$CamerasOnly, [int]$TimeoutSeconds = $script:VmsItemStateTimeoutSeconds)
    $p = Get-VmsItemStateParameters -CamerasOnly:$CamerasOnly -TimeoutSeconds $TimeoutSeconds
    Get-ItemState @p -ErrorAction $ErrorActionPreference
}

function Get-VmsHardwareCompat {
    <#
    .SYNOPSIS
        Materiel d'un serveur d'enregistrement, y compris le materiel DESACTIVE
        (25.2.21+ ne renvoie que l'active par defaut).
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] $RecordingServer)
    $p = Get-VmsEnableFilterAllParameters -Command 'Get-VmsHardware'
    Get-VmsHardware -RecordingServer $RecordingServer @p -ErrorAction $ErrorActionPreference
}

function Get-VmsCameraAllCompat {
    # Toutes les cameras, actives et desactivees (Get-VmsCamera ne renvoie que les actives par defaut)
    [CmdletBinding()]
    param()
    $p = Get-VmsEnableFilterAllParameters -Command 'Get-VmsCamera'
    Get-VmsCamera @p -ErrorAction $ErrorActionPreference
}

function Measure-VmsCall {
    <#
    .SYNOPSIS
        Execute un appel au serveur et journalise sa duree (niveau DEBUG) : le pack
        diagnostic montre ainsi ou passe le temps. Renvoie la sortie de l'appel ;
        une exception remonte normalement a l'appelant.
    .NOTES
        Noms de parametres volontairement uniques : le bloc s'execute dans la portee de
        cette fonction et ne doit pas masquer une variable de l'appelant ($Label...).
    #>
    param(
        [Parameter(Mandatory, Position = 0)] [string]$VmsCallLabel,
        [Parameter(Mandatory, Position = 1)] [scriptblock]$VmsCallBody
    )
    # Suivi en direct : le panneau "Taches en cours" affiche l'appel en attente et depuis quand
    $vmsCallStep = $null
    if ($script:ReportStep) {
        $vmsCallFormat = if ($script:T -and $script:T['TK_StepServerCall']) { $script:T['TK_StepServerCall'] } else { '{0}' }
        $vmsCallStep = $vmsCallFormat -f $VmsCallLabel
        try { & $script:ReportStep $vmsCallStep } catch { Write-Verbose "$_" }
    }
    $vmsCallWatch = [System.Diagnostics.Stopwatch]::StartNew()
    try { & $VmsCallBody }
    finally {
        if ($vmsCallStep) { try { & $script:ReportStep $null } catch { Write-Verbose "$_" } }
        Write-ActivityLog ("Duree / {0} : {1:N2} s" -f $VmsCallLabel, $vmsCallWatch.Elapsed.TotalSeconds) -Level 'DEBUG'
    }
}

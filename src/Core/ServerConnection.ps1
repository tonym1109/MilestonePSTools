<#
.SYNOPSIS
    Connexion au serveur Milestone depuis la fenetre de demarrage (Show-Launcher).
.DESCRIPTION
    Get-ConnectParameters est PURE (testee) : elle construit les parametres de
    Connect-ManagementServer selon le mode d'authentification.
    Connect-ToolkitServer fait l'appel reel (necessite le module MilestonePSTools).
    Aucun mot de passe n'est ecrit sur disque ni dans le journal.
#>

function Get-ConnectParameters {
    <#
    .SYNOPSIS
        Construit la table de parametres (splatting) pour Connect-ManagementServer.
        windows      : compte Windows courant (aucun identifiant)
        windowsOther : autre compte Windows (-Credential)
        basic        : utilisateur Milestone (-Credential -BasicUser)
    #>
    param(
        [Parameter(Mandatory)] [string]$ServerUri,
        [ValidateSet('windows', 'windowsOther', 'basic')] [string]$AuthMode = 'windows',
        [System.Management.Automation.PSCredential]$Credential
    )
    $p = @{ ServerAddress = $ServerUri; AcceptEula = $true; Force = $true }
    if ($AuthMode -ne 'windows') {
        if (-not $Credential) { throw 'Identifiants requis pour ce mode de connexion.' }
        $p.Credential = $Credential
        if ($AuthMode -eq 'basic') { $p.BasicUser = $true }
    }
    return $p
}

function Connect-ToolkitServer {
    <#
    .SYNOPSIS
        Se connecte et retourne @{ ServerName; Version }. Leve une exception en cas d'echec.
    #>
    param(
        [Parameter(Mandatory)] [string]$ServerUri,
        [string]$AuthMode = 'windows',
        [System.Management.Automation.PSCredential]$Credential
    )
    $params = Get-ConnectParameters -ServerUri $ServerUri -AuthMode $AuthMode -Credential $Credential
    Connect-ManagementServer @params -ErrorAction Stop

    $info = @{ ServerName = ''; Version = '' }
    try {
        $ms = Get-VmsManagementServer -ErrorAction Stop
        $info.ServerName = "$($ms.Name)"
        $info.Version    = "$($ms.Version)"
    }
    catch { Write-ToolkitErrorLog $_ -Context 'Lecture du serveur de gestion' -Level 'WARN' }
    return $info
}

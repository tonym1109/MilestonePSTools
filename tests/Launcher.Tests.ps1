# Tests de la logique pure du demarrage : parametres de connexion et mises a jour.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\ServerConnection.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\UpdateCheck.ps1')
    $script:secure = ConvertTo-SecureString 'x' -AsPlainText -Force
    $script:cred   = [System.Management.Automation.PSCredential]::new('DOM\tech', $script:secure)
}

Describe 'Get-ConnectParameters' {
    It 'compte Windows courant : aucun identifiant' {
        $p = Get-ConnectParameters -ServerUri 'http://srv01' -AuthMode windows
        $p.ServerAddress | Should -Be 'http://srv01'
        $p.AcceptEula | Should -BeTrue
        $p.Force      | Should -BeTrue
        $p.ContainsKey('Credential') | Should -BeFalse
        $p.ContainsKey('BasicUser')  | Should -BeFalse
    }
    It 'autre compte Windows : -Credential sans -BasicUser' {
        $p = Get-ConnectParameters -ServerUri 'http://srv01' -AuthMode windowsOther -Credential $script:cred
        $p.Credential.UserName | Should -Be 'DOM\tech'
        $p.ContainsKey('BasicUser') | Should -BeFalse
    }
    It 'utilisateur Milestone : -Credential et -BasicUser' {
        $p = Get-ConnectParameters -ServerUri 'http://srv01' -AuthMode basic -Credential $script:cred
        $p.BasicUser | Should -BeTrue
        $p.Credential | Should -Not -BeNullOrEmpty
    }
    It 'exige des identifiants hors compte Windows courant' {
        { Get-ConnectParameters -ServerUri 'http://srv01' -AuthMode basic } | Should -Throw
    }
    It 'ne laisse aucun mot de passe en clair dans les parametres' {
        $p = Get-ConnectParameters -ServerUri 'http://srv01' -AuthMode basic -Credential $script:cred
        ($p.Values | Where-Object { $_ -is [string] }) -contains 'x' | Should -BeFalse
    }
}

Describe 'Test-UpdateAvailable' {
    It 'detecte une version plus recente' {
        Test-UpdateAvailable -RemoteTag 'v5.1.0' -CurrentVersion '5.0.0' | Should -BeTrue
        Test-UpdateAvailable -RemoteTag '5.0.1'  -CurrentVersion '5.0.0' | Should -BeTrue
    }
    It 'ignore une version identique ou plus ancienne' {
        Test-UpdateAvailable -RemoteTag 'v5.0.0' -CurrentVersion '5.0.0' | Should -BeFalse
        Test-UpdateAvailable -RemoteTag 'v4.9.11' -CurrentVersion '5.0.0' | Should -BeFalse
    }
    It 'ne plante pas sur une etiquette illisible' {
        Test-UpdateAvailable -RemoteTag 'nightly' -CurrentVersion '5.0.0' | Should -BeFalse
        Test-UpdateAvailable -RemoteTag '' -CurrentVersion '5.0.0' | Should -BeFalse
    }
}

Describe 'Test-TrustedUpdateUrl' {
    It 'accepte l archive GitHub du depot de confiance' {
        Test-TrustedUpdateUrl -Url 'https://api.github.com/repos/tonym1109/MilestonePSTools/zipball/v5.1.0' | Should -BeTrue
    }
    It 'refuse un autre depot, un autre hote ou http' {
        Test-TrustedUpdateUrl -Url 'https://api.github.com/repos/autre/depot/zipball/v1' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://evil.example.com/repos/tonym1109/MilestonePSTools/zipball/v1' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'http://api.github.com/repos/tonym1109/MilestonePSTools/zipball/v1' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'pas une url' | Should -BeFalse
    }
}

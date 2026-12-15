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

Describe 'Verification de mise a jour par la branche main (lien de telechargement)' {
    It 'lit la version dans le contenu de Version.ps1 (avec ou sans BOM)' {
        Get-ToolkitVersionFromScript -Content "<# x #>`r`n`$script:AppVersion = '5.3.1'`r`n" | Should -Be '5.3.1'
        Get-ToolkitVersionFromScript -Content ([char]0xFEFF + "`$script:AppVersion = `"6.0`"") | Should -Be '6.0'
    }
    It 'retourne null pour un contenu vide, sans version ou invalide' {
        Get-ToolkitVersionFromScript -Content '' | Should -BeNullOrEmpty
        Get-ToolkitVersionFromScript -Content '<html>404</html>' | Should -BeNullOrEmpty
        Get-ToolkitVersionFromScript -Content "`$script:AppVersion = 'nightly'" | Should -BeNullOrEmpty
    }
    It 'propose la version superieure avec des liens GitHub fixes (https, depot de confiance)' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.4.0'" -CurrentVersion '5.3.1'
        $r.Status | Should -Be 'Available'
        $r.Update.Version | Should -Be '5.4.0'
        $r.Update.DownloadUrl | Should -Be 'https://github.com/tonym1109/MilestonePSTools/archive/refs/heads/main.zip'
        $r.Update.NotesUrl | Should -Be 'https://github.com/tonym1109/MilestonePSTools/blob/main/CHANGELOG.md'
        $r.Update.ContainsKey('ZipUrl') | Should -BeFalse
    }
    It 'a jour si la version distante est egale ou inferieure ; erreur si illisible' {
        (New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.3.1'" -CurrentVersion '5.3.1').Status | Should -Be 'UpToDate'
        (New-ToolkitUpdateCheckResult -RemoteContent "`$script:AppVersion = '5.2.0'" -CurrentVersion '5.3.1').Status | Should -Be 'UpToDate'
        (New-ToolkitUpdateCheckResult -RemoteContent $null -CurrentVersion '5.3.1').Status | Should -Be 'Error'
    }
    It 'lit la branche main (version livrable) sur raw.githubusercontent.com' {
        (Get-ToolkitUpdateLinks).VersionUrl | Should -Be 'https://raw.githubusercontent.com/tonym1109/MilestonePSTools/main/src/Version.ps1'
    }
    It 'installation directe activee (toujours apres confirmation)' {
        $script:UpdateAutoInstall | Should -BeTrue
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
    It 'accepte la redirection codeload et github.com du meme depot, casse ignoree' {
        Test-TrustedUpdateUrl -Url 'https://codeload.github.com/tonym1109/MilestonePSTools/legacy.zip/refs/tags/v5.1.0' | Should -BeTrue
        Test-TrustedUpdateUrl -Url 'https://github.com/TonyM1109/milestonepstools/archive/v5.1.0.zip' | Should -BeTrue
        Test-TrustedUpdateUrl -Url 'https://API.GitHub.com/repos/tonym1109/MilestonePSTools/zipball/v5.1.0' | Should -BeTrue
    }
    It 'refuse un chemin non ancre sur le depot' {
        Test-TrustedUpdateUrl -Url 'https://api.github.com/x/repos/tonym1109/MilestonePSTools/zipball/v1' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://api.github.com/tonym1109/MilestonePSTools/zipball/v1' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://codeload.github.com/repos/tonym1109/MilestonePSTools/x' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://github.com/tonym1109/MilestonePSTools-evil/archive/v1.zip' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://github.com/evil/x/../../tonym1109/MilestonePSTools/a' | Should -BeTrue -Because 'chemin normalise'
        Test-TrustedUpdateUrl -Url 'https://github.com/tonym1109/MilestonePSTools/../../evil/x/a.zip' | Should -BeFalse
    }
    It 'refuse les hotes ressemblants, sous-domaines, ports et identifiants' {
        Test-TrustedUpdateUrl -Url 'https://evilgithub.com/tonym1109/MilestonePSTools/a' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://github.com.evil.com/tonym1109/MilestonePSTools/a' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://evil.github.com/tonym1109/MilestonePSTools/a' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://objects.githubusercontent.com/tonym1109/MilestonePSTools/a' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://github.com:8443/tonym1109/MilestonePSTools/a' | Should -BeFalse
        Test-TrustedUpdateUrl -Url 'https://user@github.com/tonym1109/MilestonePSTools/a' | Should -BeFalse
    }
}

Describe 'Get-UpdateExpectedHash' {
    It 'lit la ligne sha256 des notes de release' {
        $h = 'ab' * 32
        Get-UpdateExpectedHash -Notes "Nouveautes`n`nsha256: $h`n" | Should -Be $h.ToUpperInvariant()
        Get-UpdateExpectedHash -Notes "SHA256 = $($h.ToUpperInvariant())" | Should -Be $h.ToUpperInvariant()
    }
    It 'retourne null sans empreinte ou avec une empreinte invalide' {
        Get-UpdateExpectedHash -Notes 'Pas d empreinte' | Should -BeNullOrEmpty
        Get-UpdateExpectedHash -Notes 'sha256: 1234' | Should -BeNullOrEmpty
        Get-UpdateExpectedHash -Notes '' | Should -BeNullOrEmpty
        Get-UpdateExpectedHash -Notes "texte sha256: $('a' * 64)" | Should -BeNullOrEmpty -Because 'la ligne doit commencer par sha256'
    }
}

Describe 'Get-ToolkitUpdatePackage' {
    BeforeAll {
        $script:T = @{
            SC_AppUpdateUntrusted = 'non fiable {0}'; SC_AppUpdateNoHash = 'PAS DE SHA256'
            SC_AppUpdateBadHash = 'mauvais hash {0} {1}'; SC_AppUpdateBadLayout = 'structure {0}'
        }
        $script:goodUrl = 'https://api.github.com/repos/tonym1109/MilestonePSTools/zipball/v9.0.0'
    }
    It 'refuse l installation si les notes n ont pas de SHA256 (aucun telechargement)' {
        Mock Save-TrustedUpdateArchive { throw 'ne doit pas etre appele' }
        { Get-ToolkitUpdatePackage -Update @{ ZipUrl = $script:goodUrl; Notes = 'rien' } } | Should -Throw 'PAS DE SHA256'
        Should -Invoke Save-TrustedUpdateArchive -Times 0
    }
    It 'refuse une source non fiable' {
        { Get-ToolkitUpdatePackage -Update @{ ZipUrl = 'https://evil.com/x.zip'; Notes = "sha256: $('a' * 64)" } } |
            Should -Throw 'non fiable*'
    }
    It 'refuse une empreinte differente et supprime le dossier temporaire' {
        Mock Save-TrustedUpdateArchive { Set-Content -LiteralPath $OutFile -Value 'contenu' }
        $before = @(Get-ChildItem ([System.IO.Path]::GetTempPath()) -Filter 'MilestoneToolkitUpdate_*' -Directory).Count
        { Get-ToolkitUpdatePackage -Update @{ ZipUrl = $script:goodUrl; Notes = "sha256: $('0' * 64)" } } |
            Should -Throw 'mauvais hash*'
        @(Get-ChildItem ([System.IO.Path]::GetTempPath()) -Filter 'MilestoneToolkitUpdate_*' -Directory).Count | Should -Be $before
    }
    It 'accepte une archive conforme et refuse une archive sans la structure attendue' {
        $build = {
            param([string[]]$Files)
            $dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $root = Join-Path $dir 'tonym1109-MilestonePSTools-abc123'
            foreach ($f in $Files) {
                $p = Join-Path $root $f
                New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null
                Set-Content -LiteralPath $p -Value 'x'
            }
            $zip = "$dir.zip"
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [System.IO.Compression.ZipFile]::CreateFromDirectory($dir, $zip)
            return $zip
        }
        $full = @('src/App.ps1', 'src/Version.ps1', 'src/Bootstrap.ps1', 'src/Core/Updater.ps1', 'Demarrer Milestone Toolkit.bat')
        $script:zipSource = & $build $full
        Mock Save-TrustedUpdateArchive { Copy-Item -LiteralPath $script:zipSource -Destination $OutFile }
        $hash = (Get-FileHash $script:zipSource -Algorithm SHA256).Hash.ToLowerInvariant()
        $pkg = Get-ToolkitUpdatePackage -Update @{ ZipUrl = $script:goodUrl; Notes = "sha256: $hash" }
        try {
            Test-Path (Join-Path $pkg.SourceRoot 'src/App.ps1') | Should -BeTrue
            $pkg.SourceRoot | Should -Match 'tonym1109-MilestonePSTools-abc123$'
        }
        finally { Remove-ToolkitUpdatePackage -Package $pkg }
        Test-Path $pkg.WorkDir | Should -BeFalse

        $script:zipSource = & $build @('README.md', 'src/App.ps1')
        $hash = (Get-FileHash $script:zipSource -Algorithm SHA256).Hash
        { Get-ToolkitUpdatePackage -Update @{ ZipUrl = $script:goodUrl; Notes = "sha256: $hash" } } |
            Should -Throw 'structure*src/Version.ps1*'
    }
}

Describe 'Test-UpdateArchiveLayout' {
    It 'liste les fichiers manquants' {
        $root = Join-Path $TestDrive 'layout'
        New-Item -ItemType Directory -Path (Join-Path $root 'src') -Force | Out-Null
        Set-Content (Join-Path $root 'src/App.ps1') 'x'
        $missing = Test-UpdateArchiveLayout -Root $root
        $missing | Should -Contain 'src/Version.ps1'
        $missing | Should -Not -Contain 'src/App.ps1'
    }
}

Describe 'Start-ToolkitUpdatePackageAsync' {
    It 'prepare la mise a jour hors du fil de la fenetre et remonte l erreur d origine' {
        $script:T = @{ SC_AppUpdateUntrusted = 'Source refusee : {0}' }
        $job = Start-ToolkitUpdatePackageAsync -Update @{ ZipUrl = 'https://evil.example.com/x.zip'; Notes = '' }
        $script:waits = 0
        { Wait-ToolkitUpdatePackage -Job $job -OnWait { $script:waits++ } } | Should -Throw '*Source refusee : https://evil.example.com/x.zip*'
    }
}

# Tests v5.5.2 : telechargement de la mise a jour directe fiable (fichier joint a la
# release, redirections verifiees, tentatives avec reprise, progression).

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\UpdateCheck.ps1')
    function Import-FunctionFromFile {
        param([string]$Path, [string[]]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $Name }, $true) |
            ForEach-Object { $_.Extent.Text }
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'App.ps1') -Name 'Format-UpdateDownloadProgress')) {
        . ([scriptblock]::Create($t))
    }
    $script:Repo = 'tonym1109/MilestonePSTools'
    $script:ZipHash   = 'a' * 64
    $script:AssetHash = 'b' * 64
    $script:Content = "`$script:AppVersion = '5.5.3'"
    function New-Rel([bool]$Asset, [bool]$AssetLine) {
        $body = "Notes`n`nsha256: $($script:ZipHash)"
        if ($AssetLine) { $body += "`nsha256-asset: $($script:AssetHash)" }
        [pscustomobject]@{
            tag_name = 'v5.5.3'
            zipball_url = "https://api.github.com/repos/$($script:Repo)/zipball/v5.5.3"
            body = $body
            assets = @(if ($Asset) { [pscustomobject]@{ name = 'MilestoneToolkit-5.5.3.zip' } })
        }
    }
}

Describe 'Verification : fichier joint a la release' {
    It 'fichier joint + sha256-asset : lien releases/download et empreinte du fichier' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent $script:Content -CurrentVersion '5.5.2' -Release (New-Rel $true $true)
        $r.Update.ZipUrl | Should -Be "https://github.com/$($script:Repo)/releases/download/v5.5.3/MilestoneToolkit-5.5.3.zip"
        Get-ToolkitUpdateHash -Update $r.Update | Should -Be $script:AssetHash.ToUpperInvariant()
        Test-ToolkitUpdateInstallable -Update $r.Update | Should -BeTrue
    }
    It 'sans fichier joint : zipball et empreinte sha256 (comme avant)' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent $script:Content -CurrentVersion '5.5.2' -Release (New-Rel $false $false)
        $r.Update.ZipUrl | Should -Match '/zipball/v5\.5\.3$'
        Get-ToolkitUpdateHash -Update $r.Update | Should -Be $script:ZipHash.ToUpperInvariant()
    }
    It 'sha256-asset annonce mais fichier absent : zipball' {
        $r = New-ToolkitUpdateCheckResult -RemoteContent $script:Content -CurrentVersion '5.5.2' -Release (New-Rel $false $true)
        $r.Update.ZipUrl | Should -Match '/zipball/'
        Get-ToolkitUpdateHash -Update $r.Update | Should -Be $script:ZipHash.ToUpperInvariant()
    }
    It 'les deux lignes d empreinte ne se confondent pas (versions deja installees)' {
        $notes = "x`nsha256: $($script:ZipHash)`nsha256-asset: $($script:AssetHash)"
        Get-UpdateExpectedHash -Notes $notes | Should -Be $script:ZipHash.ToUpperInvariant()
        Get-UpdateAssetHash -Notes $notes | Should -Be $script:AssetHash.ToUpperInvariant()
        Get-UpdateExpectedHash -Notes "sha256-asset: $($script:AssetHash)" | Should -BeNullOrEmpty
    }
    It 'ancienne mise a jour sans champ Hash : empreinte lue dans les notes' {
        Get-ToolkitUpdateHash -Update @{ Notes = "sha256: $($script:ZipHash)" } | Should -Be $script:ZipHash.ToUpperInvariant()
        Get-ToolkitUpdateHash -Update $null | Should -BeNullOrEmpty
    }
}

Describe 'Test-TrustedUpdateRedirect' {
    BeforeAll { $script:Start = "https://github.com/$($script:Repo)/releases/download/v5.5.3/MilestoneToolkit-5.5.3.zip" }
    It 'accepte l hote de fichiers GitHub en redirection depuis un fichier joint de notre depot' {
        Test-TrustedUpdateRedirect -Url 'https://release-assets.githubusercontent.com/github-production-release-asset/1?sig=x' -StartUrl $script:Start | Should -BeTrue
        Test-TrustedUpdateRedirect -Url 'https://objects.githubusercontent.com/x' -StartUrl $script:Start | Should -BeTrue
    }
    It 'refuse cet hote comme adresse de depart' {
        Test-TrustedUpdateUrl -Url 'https://release-assets.githubusercontent.com/x' | Should -BeFalse
    }
    It 'refuse depuis un zipball, un autre depot, http ou un autre hote' {
        $zip = "https://api.github.com/repos/$($script:Repo)/zipball/v5.5.3"
        Test-TrustedUpdateRedirect -Url 'https://release-assets.githubusercontent.com/x' -StartUrl $zip | Should -BeFalse
        Test-TrustedUpdateRedirect -Url 'https://release-assets.githubusercontent.com/x' -StartUrl 'https://github.com/evil/repo/releases/download/v1/x.zip' | Should -BeFalse
        Test-TrustedUpdateRedirect -Url 'http://release-assets.githubusercontent.com/x' -StartUrl $script:Start | Should -BeFalse
        Test-TrustedUpdateRedirect -Url 'https://release-assets.githubusercontent.com.evil.com/x' -StartUrl $script:Start | Should -BeFalse
    }
    It 'accepte toujours une adresse ancree sur le depot' {
        Test-TrustedUpdateRedirect -Url "https://codeload.github.com/$($script:Repo)/legacy.zip/v5.5.3" -StartUrl 'x' | Should -BeTrue
    }
}

Describe 'Get-UpdateResumeMode' {
    It 'reprise, recommencement, fichier deja complet, echec' {
        Get-UpdateResumeMode -StatusCode 206 -ExistingBytes 100 | Should -Be 'Append'
        Get-UpdateResumeMode -StatusCode 200 -ExistingBytes 100 | Should -Be 'Restart'
        Get-UpdateResumeMode -StatusCode 200 -ExistingBytes 0   | Should -Be 'Restart'
        Get-UpdateResumeMode -StatusCode 416 -ExistingBytes 100 | Should -Be 'Complete'
        Get-UpdateResumeMode -StatusCode 206 -ExistingBytes 0   | Should -Be 'Fail'
        Get-UpdateResumeMode -StatusCode 404 -ExistingBytes 0   | Should -Be 'Fail'
    }
}

Describe 'Save-TrustedUpdateArchive : tentatives' {
    BeforeAll {
        $script:Zip = "https://api.github.com/repos/$($script:Repo)/zipball/v5.5.3"
        $script:Out = Join-Path ([System.IO.Path]::GetTempPath()) ("upd_{0}.zip" -f [guid]::NewGuid().ToString('N'))
    }
    It 'reessaie apres une coupure puis reussit' {
        $script:calls = 0
        Mock Invoke-TrustedUpdateDownloadOnce { $script:calls++; if ($script:calls -lt 3) { throw 'connexion fermee par l hote distant' }; $true }
        { Save-TrustedUpdateArchive -Url $script:Zip -OutFile $script:Out -Pause { } } | Should -Not -Throw
        $script:calls | Should -Be 3
    }
    It 'apres toutes les tentatives : message avec tentatives, Mo recus et erreur' {
        Mock Invoke-TrustedUpdateDownloadOnce { $Progress.Received = 5MB; $Progress.Host = 'codeload.github.com'; throw 'coupure' }
        $err = $null
        try { Save-TrustedUpdateArchive -Url $script:Zip -OutFile $script:Out -Attempts 3 -Pause { } } catch { $err = $_.Exception.Message }
        $err | Should -Match '3 tentative'
        $err | Should -Match '5 Mo'
        $err | Should -Match 'codeload\.github\.com'
        $err | Should -Match 'coupure'
        Should -Invoke Invoke-TrustedUpdateDownloadOnce -Times 3 -Exactly
    }
    It 'adresse de depart non fiable : refus immediat, sans tentative' {
        Mock Invoke-TrustedUpdateDownloadOnce { $true }
        { Save-TrustedUpdateArchive -Url 'https://evil.example.com/x.zip' -OutFile $script:Out -Pause { } } | Should -Throw '*evil.example.com*'
        Should -Invoke Invoke-TrustedUpdateDownloadOnce -Times 0 -Exactly
    }
}

Describe 'Progression du telechargement' {
    It 'Mo recus / total, sans total, ou texte d attente' {
        Format-UpdateDownloadProgress -Progress @{ Received = 45MB; Total = 118MB } | Should -Be 'Téléchargement : 45 / 118 Mo'
        Format-UpdateDownloadProgress -Progress @{ Received = 12MB; Total = 0 } | Should -Be 'Téléchargement : 12 Mo'
        Format-UpdateDownloadProgress -Progress @{ Received = 0; Total = 0 } | Should -Be $script:T.UP_Downloading
        Format-UpdateDownloadProgress -Progress $null | Should -Be $script:T.UP_Downloading
    }
    It 'la preparation asynchrone expose une table de progression' {
        $job = Start-ToolkitUpdatePackageAsync -Update @{ ZipUrl = 'https://evil.example.com/x.zip'; Notes = '' }
        $job.Progress | Should -Not -BeNullOrEmpty
        $job.Progress.IsSynchronized | Should -BeTrue
        { Wait-ToolkitUpdatePackage -Job $job } | Should -Throw
    }
}

Describe 'Publication : fichier joint par le workflow' {
    It 'le workflow joint MilestoneToolkit-<version>.zip et publie sha256-asset' {
        $wf = Get-Content (Join-Path $script:SrcPath '..\.github\workflows\release-sha256.yml') -Raw
        $wf | Should -Match 'gh release upload'
        $wf | Should -Match 'MilestoneToolkit-\$VER\.zip'
        $wf | Should -Match 'sha256-asset: %s'
    }
}

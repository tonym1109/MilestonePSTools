# Tests de l'analyse de sante (src/Core/HealthSummary.ps1) avec des donnees fictives.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\HealthSummary.ps1')
    $script:Version = '0.0.0'
    . (Join-Path $PSScriptRoot '..\src\Lang\fr.ps1')

    $script:Now = [datetime]'2026-12-11 12:00'

    function New-FakeData {
        [pscustomobject]@{
            Cameras = @(
                [pscustomobject]@{ Id = 'A'; Name = 'Cam Entree';  Enabled = $true }
                [pscustomobject]@{ Id = 'B'; Name = 'Cam Parking'; Enabled = $true }
                [pscustomobject]@{ Id = 'C'; Name = 'Cam Stock';   Enabled = $true }
                [pscustomobject]@{ Id = 'D'; Name = 'Cam HS';      Enabled = $false }
            )
            States = @(
                [pscustomobject]@{ Id = 'a'; State = 'Responding' }
                [pscustomobject]@{ Id = 'B'; State = 'NotResponding' }
                [pscustomobject]@{ Id = 'D'; State = 'Disabled' }
            )
            RecordingServers = @([pscustomobject]@{ Name = 'RS1' }, [pscustomobject]@{ Name = 'RS2' })
            Licenses = @(
                [pscustomobject]@{ Name = 'XProtect Corporate'; ExpirationDate = 'N/A' }
                [pscustomobject]@{ Name = 'Care Plus'; ExpirationDate = '2026-12-20' }
                [pscustomobject]@{ Name = 'Ancien';    ExpirationDate = [datetime]'2026-01-01' }
            )
            LicenseDetails = @([pscustomobject]@{ LicenseType = 'Device'; Activated = 10; InGrace = 2; NotLicensed = 0 })
            Retention = @(
                [pscustomobject]@{ Id = 'A'; Begin = $script:Now.AddDays(-30); End = $script:Now.AddMinutes(-5) }
                [pscustomobject]@{ Id = 'B'; Begin = $script:Now.AddDays(-3);  End = $script:Now.AddDays(-2) }
                [pscustomobject]@{ Id = 'C'; Begin = $null; End = $null }
                [pscustomobject]@{ Id = 'D'; Begin = $null; End = $null }
            )
            Errors = @()
        }
    }
}

Describe 'Get-HealthSummary' {
    BeforeAll { $script:s = Get-HealthSummary -Data (New-FakeData) -Now $script:Now }

    It 'compte les cameras (desactivees exclues de l etat)' {
        $s.Cameras.Total    | Should -Be 4
        $s.Cameras.Enabled  | Should -Be 3
        $s.Cameras.Disabled | Should -Be 1
        $s.Cameras.Online   | Should -Be 1   # comparaison d Id insensible a la casse
        $s.Cameras.Offline  | Should -Be 1
        $s.Cameras.Unknown  | Should -Be 1
    }
    It 'detecte la camera hors ligne en critique' {
        $i = $s.Issues | Where-Object { $_.Subject -eq 'Cam Parking' -and $_.MessageKey -eq 'HS_CamNotResponding' }
        $i.Severity | Should -Be 'Critical'
    }
    It 'detecte les licences expirees et proches de l expiration' {
        $s.Licenses.Expired      | Should -Be 1
        $s.Licenses.ExpiringSoon | Should -Be 1
        $s.Licenses.InGrace      | Should -Be 2
    }
    It 'analyse la retention en ignorant les cameras desactivees' {
        $s.Retention.Analyzed    | Should -Be 3
        $s.Retention.NoRecording | Should -Be 1
        $s.Retention.Short       | Should -Be 1
        $s.Retention.Stale       | Should -Be 1
        $s.Retention.MinDays     | Should -Be 1
    }
    It 'trie les points d attention du plus grave au moins grave' {
        $s.Issues[0].Severity  | Should -Be 'Critical'
        $s.Issues[-1].Severity | Should -Be 'Info'
    }
    It 'donne un statut global critique' {
        $s.Status | Should -Be 'Critical'
    }
}

Describe 'Cas limites' {
    It 'parc vide : statut OK, aucune erreur' {
        $s = Get-HealthSummary -Data ([pscustomobject]@{ Cameras = @(); States = @(); Retention = $null })
        $s.Status        | Should -Be 'OK'
        $s.Retention     | Should -BeNullOrEmpty
        @($s.Issues).Count | Should -Be 0
    }
    It 'une section en echec devient une information, pas un plantage' {
        $s = Get-HealthSummary -Data ([pscustomobject]@{ Errors = @([pscustomobject]@{ Section = 'Licences'; Message = 'timeout' }) })
        $s.Issues[0].Severity | Should -Be 'Info'
        $s.Status | Should -Be 'OK'
    }
}

Describe 'Traductions et rapport HTML' {
    BeforeAll { $script:s = Get-HealthSummary -Data (New-FakeData) -Now $script:Now }

    It 'chaque point d attention a un texte traduit' {
        foreach ($i in $s.Issues) {
            $script:T.ContainsKey($i.MessageKey) | Should -BeTrue -Because $i.MessageKey
        }
    }
    It 'le rapport HTML echappe les caracteres speciaux' {
        $data = New-FakeData
        $data.Cameras[1].Name = '<script>alert(1)</script>'
        $sum  = Get-HealthSummary -Data $data -Now $script:Now
        $html = ConvertTo-HealthReportHtml -Summary $sum -Strings $script:T -ServerName 'srv' -GeneratedAt $script:Now
        $html | Should -Not -Match '<script>alert'
        $html | Should -Match '&lt;script&gt;'
    }
}

Describe 'Conseils et echeance des licences' {
    It 'chaque type de point d attention a un conseil dans les deux langues' {
        $keys = @('HS_CamNotResponding','HS_LicExpired','HS_LicExpiresSoon','HS_LicNotLicensed','HS_LicInGrace',
                  'HS_RetNoRecording','HS_RetShort','HS_RetStale','HS_SectionUnavailable')
        $en = @{}
        $script:AppVersion = '0.0.0'
        $saved = $script:T
        . (Join-Path $PSScriptRoot '..\src\Lang\en.ps1'); $en = $script:T
        $script:T = $saved
        foreach ($k in $keys) {
            $issue = [pscustomobject]@{ MessageKey = $k }
            (Get-HealthAdvice -Issue $issue -Strings $script:T) | Should -Not -BeNullOrEmpty -Because "fr $k"
            (Get-HealthAdvice -Issue $issue -Strings $en)       | Should -Not -BeNullOrEmpty -Because "en $k"
        }
    }
    It 'cle inconnue : conseil vide' {
        Get-HealthAdvice -Issue ([pscustomobject]@{ MessageKey = 'HS_Inconnue' }) -Strings $script:T | Should -Be ''
    }
    It 'jours avant la prochaine expiration (negatif si expiree, null si perpetuelles)' {
        $d = [pscustomobject]@{ Licenses = @(
            [pscustomobject]@{ Name = 'A'; ExpirationDate = '2027-12-31' }
            [pscustomobject]@{ Name = 'B'; ExpirationDate = [datetime]'2026-12-23' }
            [pscustomobject]@{ Name = 'C'; ExpirationDate = 'N/A' }) }
        Get-LicenseMinDays -Data $d -Now $script:Now | Should -Be 12
        Get-LicenseMinDays -Data ([pscustomobject]@{ Licenses = @([pscustomobject]@{ Name = 'X'; ExpirationDate = '2026-12-01' }) }) -Now $script:Now | Should -Be -10
        Get-LicenseMinDays -Data ([pscustomobject]@{ Licenses = @([pscustomobject]@{ Name = 'X'; ExpirationDate = 'N/A' }) }) -Now $script:Now | Should -BeNullOrEmpty
        Get-LicenseMinDays -Data ([pscustomobject]@{ Licenses = @() }) -Now $script:Now | Should -BeNullOrEmpty
    }
}

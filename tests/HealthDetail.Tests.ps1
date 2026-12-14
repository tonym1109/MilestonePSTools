# Tests du detail de l'accueil (v5.4.0) : serveurs d'enregistrement et licences,
# avec des donnees fictives (aucun serveur Milestone necessaire).

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\HealthSummary.ps1')
    $script:Version = '0.0.0'
    . (Join-Path $PSScriptRoot '..\src\Lang\fr.ps1')

    $script:Now = [datetime]'2026-12-11 12:00'

    function New-DetailData {
        [pscustomobject]@{
            Cameras = @(
                [pscustomobject]@{ Id = 'c1'; Name = 'Cam 1'; Enabled = $true;  RecordingServer = 'RS-A'; RecordingServerId = 'RSA' }
                [pscustomobject]@{ Id = 'c2'; Name = 'Cam 2'; Enabled = $true;  RecordingServer = 'RS-A'; RecordingServerId = 'rsa' }
                [pscustomobject]@{ Id = 'c3'; Name = 'Cam 3'; Enabled = $false; RecordingServer = 'RS-A'; RecordingServerId = 'rsa' }
                [pscustomobject]@{ Id = 'c4'; Name = 'Cam 4'; Enabled = $true;  RecordingServer = 'RS-B'; RecordingServerId = 'rsb' }
                [pscustomobject]@{ Id = 'c5'; Name = 'Cam 5'; Enabled = $true;  RecordingServer = 'RS-C' }
            )
            States = @(
                [pscustomobject]@{ Id = 'c1'; State = 'Responding' }
                [pscustomobject]@{ Id = 'c2'; State = 'NotResponding' }
                [pscustomobject]@{ Id = 'c4'; State = 'Responding' }
                [pscustomobject]@{ Id = 'RSA'; State = 'Server Responding' }
                [pscustomobject]@{ Id = 'rsb'; State = 'Server Not Responding' }
            )
            RecordingServers = @(
                [pscustomobject]@{ Id = 'rsa'; Name = 'RS-A'; HostName = 'rs-a.local'; Enabled = $true; HardwareCount = 2
                    Storages = @([pscustomobject]@{ Name = 'Local'; IsDefault = $true; MaxSizeMB = 2097152; UsedMB = 1048576; RetentionDays = 30; Archives = 1 }) }
                [pscustomobject]@{ Id = 'rsb'; Name = 'RS-B'; HostName = 'rs-b.local'; Enabled = $true; HardwareCount = 1; Storages = @() }
                [pscustomobject]@{ Id = 'rsc'; Name = 'RS-C'; HostName = 'rs-c.local'; Enabled = $false; HardwareCount = $null; Storages = @() }
            )
            Licenses = @(
                [pscustomobject]@{ Name = 'XProtect Corporate'; ExpirationDate = 'N/A'; Slc = 'M01-C01'; CarePlus = '2026-12-31'; CarePremium = 'N/A' }
                [pscustomobject]@{ Name = 'Essai';              ExpirationDate = '2027-06-01'; Slc = ''; CarePlus = 'Unrestricted'; CarePremium = '' }
            )
            LicenseDetails = @(
                [pscustomobject]@{ LicenseType = 'Hardware Device'; Activated = '95'; InGrace = '0'; GraceExpired = '2'; NotLicensed = '0'; ChangesWithoutActivation = '3 out of 10' }
            )
            LicenseInfo = [pscustomobject]@{ DisplayName = 'XProtect Corporate 2025 R1'; Slc = 'M01-C01'; Sku = 'XPCO'; CareLevel = 'Plus'; CareId = '' }
            LicenseOverview = @(
                [pscustomobject]@{ LicenseType = 'Hardware Device'; Activated = '95 out of 100' }
                [pscustomobject]@{ LicenseType = 'Milestone Interconnect Camera'; Activated = 'N/A' }
            )
            Retention = @(
                [pscustomobject]@{ Id = 'c1'; Begin = $script:Now.AddDays(-20); End = $script:Now }
                [pscustomobject]@{ Id = 'c2'; Begin = $script:Now.AddDays(-12.5); End = $script:Now }
            )
            Errors = @()
        }
    }
}

Describe 'Fonctions utilitaires' {
    It 'convertit "369 out of 6000"' {
        $u = ConvertFrom-LicenseUsageText '369 out of 6000'
        $u.Used  | Should -Be 369
        $u.Total | Should -Be 6000
    }
    It 'accepte un texte sans total ou vide' {
        (ConvertFrom-LicenseUsageText '12').Total | Should -BeNullOrEmpty
        (ConvertFrom-LicenseUsageText 'N/A').Used  | Should -BeNullOrEmpty
        (ConvertFrom-LicenseUsageText '').Used     | Should -BeNullOrEmpty
    }
    It 'classe les etats des serveurs' {
        Get-RecorderStateKind 'Server Responding'     | Should -Be 'Online'
        Get-RecorderStateKind 'Server Not Responding' | Should -Be 'Offline'
        Get-RecorderStateKind ''                      | Should -Be 'Unknown'
        Get-RecorderStateKind 'Bizarre'               | Should -Be 'Unknown'
    }
    It 'lit les dates de licence' {
        ConvertTo-HealthDate 'N/A'          | Should -BeNullOrEmpty
        ConvertTo-HealthDate 'Unrestricted' | Should -BeNullOrEmpty
        (ConvertTo-HealthDate '2027-01-15').Year | Should -Be 2027
    }
    It 'formate les tailles de stockage' {
        Format-StorageSize $null -Strings $script:T | Should -Be '?'
        Format-StorageSize 512000 -Strings $script:T | Should -Match 'Go$'
        Format-StorageSize 2097152 -Strings $script:T | Should -Match 'To$'
    }
    It 'calcule l''occupation d''un stockage' {
        Get-StorageUsagePercent ([pscustomobject]@{ UsedMB = 50; MaxSizeMB = 200 }) | Should -Be 25
        Get-StorageUsagePercent ([pscustomobject]@{ UsedMB = $null; MaxSizeMB = 200 }) | Should -BeNullOrEmpty
        Get-StorageUsagePercent ([pscustomobject]@{ UsedMB = 10; MaxSizeMB = 0 }) | Should -BeNullOrEmpty
    }
    It 'decrit une ligne de stockage' {
        $st = [pscustomobject]@{ Name = 'Local'; IsDefault = $true; MaxSizeMB = 2097152; UsedMB = 1048576; RetentionDays = 30; Archives = 1 }
        $line = Format-RecorderStorageLine -Storage $st -Strings $script:T
        $line | Should -Match 'Local \(par défaut\)'
        $line | Should -Match '30 j'
        $line | Should -Match '1 archive'
    }
}

Describe 'Get-RecorderHealthRows' {
    BeforeAll { $script:Rows = @(Get-RecorderHealthRows -Data (New-DetailData) -Now $script:Now) }

    It 'produit une ligne par serveur' { $script:Rows.Count | Should -Be 3 }
    It 'donne l''etat de chaque serveur' {
        ($script:Rows | Where-Object Name -eq 'RS-A').State | Should -Be 'Online'
        ($script:Rows | Where-Object Name -eq 'RS-B').State | Should -Be 'Offline'
        ($script:Rows | Where-Object Name -eq 'RS-C').State | Should -Be 'Disabled'
    }
    It 'compte les cameras par serveur (identifiant, sans casse)' {
        $a = $script:Rows | Where-Object Name -eq 'RS-A'
        $a.CamerasTotal   | Should -Be 3
        $a.CamerasEnabled | Should -Be 2
        $a.CamerasOnline  | Should -Be 1
        $a.CamerasOffline | Should -Be 1
    }
    It 'retrouve les cameras par nom de serveur si l''identifiant manque' {
        ($script:Rows | Where-Object Name -eq 'RS-C').CamerasTotal | Should -Be 1
    }
    It 'garde boitiers, stockages et retention minimale' {
        $a = $script:Rows | Where-Object Name -eq 'RS-A'
        $a.HardwareCount    | Should -Be 2
        @($a.Storages).Count | Should -Be 1
        $a.MinRetentionDays | Should -Be 12.5
        ($script:Rows | Where-Object Name -eq 'RS-B').MinRetentionDays | Should -BeNullOrEmpty
    }
    It 'accepte des serveurs anciens (nom seul)' {
        $old = [pscustomobject]@{ Cameras = @(); States = @(); RecordingServers = @([pscustomobject]@{ Name = 'RS1' }) }
        $r = @(Get-RecorderHealthRows -Data $old)
        $r.Count | Should -Be 1
        $r[0].State | Should -Be 'Unknown'
        @($r[0].Storages).Count | Should -Be 0
    }
}

Describe 'Get-LicenseHealthInfo' {
    BeforeAll { $script:Li = Get-LicenseHealthInfo -Data (New-DetailData) -Now $script:Now }

    It 'reprend le produit, le SLC et le niveau Care' {
        $script:Li.Product   | Should -Be 'XProtect Corporate 2025 R1'
        $script:Li.Slc       | Should -Be 'M01-C01'
        $script:Li.CareLevel | Should -Be 'Plus'
    }
    It 'calcule la fin du Care' {
        $script:Li.CareEnd.ToString('yyyy-MM-dd') | Should -Be '2026-12-31'
        $script:Li.CareDaysLeft | Should -Be 20
    }
    It 'donne l''utilisation par type de licence' {
        $hw = $script:Li.Types | Where-Object LicenseType -eq 'Hardware Device'
        $hw.Used    | Should -Be 95
        $hw.Total   | Should -Be 100
        $hw.Percent | Should -Be 95
        $hw.GraceExpired | Should -Be 2
        $hw.Changes | Should -Be '3 out of 10'
        ($script:Li.Types | Where-Object LicenseType -like 'Milestone*').Percent | Should -BeNullOrEmpty
    }
    It 'liste les produits avec leur expiration' {
        @($script:Li.Products).Count | Should -Be 2
        ($script:Li.Products | Where-Object Name -eq 'Essai').DaysLeft | Should -BeGreaterThan 100
        ($script:Li.Products | Where-Object Name -like 'XProtect*').Expiration | Should -BeNullOrEmpty
    }
    It 'reste vide sans donnees de licence' {
        $li = Get-LicenseHealthInfo -Data ([pscustomobject]@{ Licenses = @() })
        $li.Product | Should -Be ''
        @($li.Types).Count | Should -Be 0
    }
}

Describe 'Nouveaux points d''attention' {
    BeforeAll {
        $script:S = Get-HealthSummary -Data (New-DetailData) -Now $script:Now -Thresholds @{ licenseWarningDays = 30; retentionWarningDays = 7 }
    }
    It 'signale le serveur qui ne repond pas (critique)' {
        $i = $script:S.Issues | Where-Object MessageKey -eq 'HS_SrvNotResponding'
        $i.Subject  | Should -Be 'RS-B'
        $i.Severity | Should -Be 'Critical'
        $i.Category | Should -Be 'Server'
    }
    It 'signale le serveur desactive (info)' {
        ($script:S.Issues | Where-Object MessageKey -eq 'HS_SrvDisabled').Severity | Should -Be 'Info'
    }
    It 'signale la grace expiree et l''utilisation >= 90 %' {
        ($script:S.Issues | Where-Object MessageKey -eq 'HS_LicGraceExpired').Severity | Should -Be 'Critical'
        ($script:S.Issues | Where-Object MessageKey -eq 'HS_LicUsageHigh').Severity    | Should -Be 'Warning'
    }
    It 'signale la fin proche du Care (info)' {
        ($script:S.Issues | Where-Object MessageKey -eq 'HS_CareEnding').Severity | Should -Be 'Info'
    }
    It 'expose les lignes serveurs et le detail licences' {
        $script:S.RecordingServers | Should -Be 3
        @($script:S.Recorders).Count | Should -Be 3
        $script:S.RecordersOffline | Should -Be 1
        $script:S.LicenseInfo.Product | Should -Not -BeNullOrEmpty
    }
    It 'ne compte pas les etats des serveurs comme des cameras' {
        $script:S.Cameras.Online  | Should -Be 2
        $script:S.Cameras.Offline | Should -Be 1
        $script:S.Cameras.Unknown | Should -Be 1
    }
    It 'a un texte et un conseil pour chaque nouveau point' {
        foreach ($i in $script:S.Issues | Where-Object { $_.Category -in 'Server', 'License' }) {
            $script:T[$i.MessageKey] | Should -Not -BeNullOrEmpty
            Get-HealthAdvice -Issue $i -Strings $script:T | Should -Not -BeNullOrEmpty
            Format-HealthIssue -Issue $i -Strings $script:T | Should -Not -Match '\{\d\}'
        }
        $script:T['HS_CatServer'] | Should -Not -BeNullOrEmpty
    }
}

Describe 'Rapport HTML' {
    It 'contient les sections serveurs et licences' {
        $s = Get-HealthSummary -Data (New-DetailData) -Now $script:Now
        $html = ConvertTo-HealthReportHtml -Summary $s -Strings $script:T -GeneratedAt $script:Now
        $html | Should -Match ([regex]::Escape([System.Net.WebUtility]::HtmlEncode($script:T.HS_SectionServers)))
        $html | Should -Match ([regex]::Escape([System.Net.WebUtility]::HtmlEncode($script:T.HS_SectionLicenses)))
        $html | Should -Match 'rs-a\.local'
        $html | Should -Match '95 / 100 \(95 %\)'
        $html | Should -Match 'XProtect Corporate 2025 R1'
    }
    It 'reste valide avec un resume ancien (sans detail)' {
        $old = [pscustomobject]@{
            Status = 'OK'; RecordingServers = 1; Issues = @(); Retention = $null
            Cameras  = [pscustomobject]@{ Online = 1; Enabled = 1; Disabled = 0; Offline = 0; Unknown = 0 }
            Licenses = [pscustomobject]@{ Expired = 0; ExpiringSoon = 0 }
        }
        { ConvertTo-HealthReportHtml -Summary $old -Strings $script:T } | Should -Not -Throw
    }
}

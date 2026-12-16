# Tests v5.7.0 : copie des parametres de flux d'une camera modele vers d'autres cameras
# (fonctions pures de src/Core/StreamCopy.ps1, textes et noms de controles XAML).

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\StreamCopy.ps1')

    function New-TestStream {
        param([string]$Name, [hashtable]$Settings = @{}, [hashtable]$TypeInfo = @{}, [bool]$Enabled = $true,
              [string]$LiveMode = 'WhenNeeded', [bool]$LiveDefault = $false, [string]$RecordingTrack = 'None',
              [bool]$PlaybackDefault = $false, [string]$DisplayName = '')
        [pscustomobject]@{
            Name = $Name; DisplayName = $(if ($DisplayName) { $DisplayName } else { $Name }); Enabled = $Enabled
            LiveMode = $LiveMode; LiveDefault = $LiveDefault; RecordingTrack = $RecordingTrack
            PlaybackDefault = $PlaybackDefault; Settings = $Settings; ValueTypeInfo = $TypeInfo
        }
    }
    function New-Enum { param([string[]]$Names) @($Names | ForEach-Object { [pscustomobject]@{ Name = $_; Value = "raw_$_" } }) }
    function New-Range { param($Min, $Max) @([pscustomobject]@{ Name = 'MinValue'; Value = "$Min" }, [pscustomobject]@{ Name = 'MaxValue'; Value = "$Max" }) }
}

Describe 'Test-StreamSettingValue' {
    It 'plage : accepte dans les limites, refuse hors limites et non numerique' {
        (Test-StreamSettingValue -Value '15' -Entries (New-Range 1 30)).Ok | Should -BeTrue
        (Test-StreamSettingValue -Value '60' -Entries (New-Range 1 30)).Reason | Should -Be 'OutOfRange'
        (Test-StreamSettingValue -Value 'abc' -Entries (New-Range 1 30)).Reason | Should -Be 'NotNumber'
        (Test-StreamSettingValue -Value '12,5' -Entries (New-Range 1 30)).Ok | Should -BeTrue
    }
    It 'enumeration : nom sans casse, renvoie le nom exact de la cible' {
        $r = Test-StreamSettingValue -Value 'h.264' -Entries (New-Enum 'H.264', 'H.265')
        $r.Ok | Should -BeTrue
        $r.Value | Should -Be 'H.264'
    }
    It 'enumeration : accepte la valeur interne, refuse une valeur absente' {
        (Test-StreamSettingValue -Value 'raw_H.265' -Entries (New-Enum 'H.264', 'H.265')).Value | Should -Be 'H.265'
        (Test-StreamSettingValue -Value 'MJPEG' -Entries (New-Enum 'H.264', 'H.265')).Reason | Should -Be 'NotAllowed'
    }
    It 'sans information de type : accepte' {
        (Test-StreamSettingValue -Value 'x' -Entries @()).Ok | Should -BeTrue
    }
}

Describe 'Exclusions et comparaisons' {
    It 'ne copie jamais les reglages propres a chaque camera' {
        foreach ($n in 'StreamReferenceId', 'MulticastAddress', 'EdgeStorageEnabled', 'RtspPassword', 'StreamUserName') {
            Test-StreamSettingExcluded $n | Should -BeTrue -Because $n
        }
        Test-StreamSettingExcluded 'Codec' | Should -BeFalse
    }
    It 'compare les nombres numeriquement et les textes sans casse' {
        Test-StreamValueEqual '10' '10.0' | Should -BeTrue
        Test-StreamValueEqual 'H.264' 'h.264' | Should -BeTrue
        Test-StreamValueEqual '10' '12' | Should -BeFalse
    }
}

Describe 'Get-StreamSettingsPlan' {
    BeforeAll {
        $script:Src = @(New-TestStream 'Video stream 1' -Settings @{ Codec = 'H.265'; FPS = '25'; Resolution = '3840x2160'; Gop = '50'; MulticastAddress = '239.0.0.1' })
        $script:Tgt = @(New-TestStream 'Video stream 1' -Settings @{ Codec = 'H.264'; FPS = '25'; Resolution = '1920x1080'; MulticastAddress = '239.0.0.9' } -TypeInfo @{
            Codec = (New-Enum 'H.264', 'H.265'); Resolution = (New-Enum '1920x1080', '1280x720'); FPS = (New-Range 1 30) })
        $script:Plan = @(Get-StreamSettingsPlan -SourceStreams $script:Src -TargetStreams $script:Tgt)
        $script:By = @{}; foreach ($e in $script:Plan) { $script:By[$e.Setting] = $e }
    }
    It 'Change quand la valeur differe et est permise' {
        $script:By.Codec.Status | Should -Be 'Change'
        $script:By.Codec.Before | Should -Be 'H.264'
        $script:By.Codec.After | Should -Be 'H.265'
    }
    It 'Same quand la valeur est deja identique' { $script:By.FPS.Status | Should -Be 'Same' }
    It 'Invalid quand la cible ne propose pas la valeur' {
        $script:By.Resolution.Status | Should -Be 'Invalid'
        $script:By.Resolution.Reason | Should -Be 'NotAllowed'
    }
    It 'Unsupported quand la cible n a pas le reglage' {
        $script:By.Gop.Status | Should -Be 'Unsupported'
        $script:By.Gop.Reason | Should -Be 'NoSetting'
    }
    It 'Excluded pour l adresse multicast' { $script:By.MulticastAddress.Status | Should -Be 'Excluded' }
    It 'Unsupported NoStream quand le flux manque sur la cible' {
        $p = @(Get-StreamSettingsPlan -SourceStreams @(New-TestStream 'Video stream 2' -Settings @{ Codec = 'H.264' }) -TargetStreams $script:Tgt)
        $p[0].Status | Should -Be 'Unsupported'
        $p[0].Reason | Should -Be 'NoStream'
    }
}

Describe 'Get-StreamLayoutPlan et Get-StreamLayoutParameters' {
    It 'recopie le flux du direct et le flux enregistre' {
        $src = @(New-TestStream 'S1' -LiveDefault $true -RecordingTrack 'Primary' -LiveMode 'Always')
        $tgt = @(New-TestStream 'S1' -LiveDefault $false -RecordingTrack 'None' -LiveMode 'WhenNeeded')
        $plan = @(Get-StreamLayoutPlan -SourceStreams $src -TargetStreams $tgt)
        $changes = @($plan | Where-Object Status -eq 'Change' | ForEach-Object Setting)
        $changes | Should -Contain 'LiveDefault'
        $changes | Should -Contain 'RecordingTrack'
        $changes | Should -Contain 'LiveMode'
        $p = Get-StreamLayoutParameters -Entries $plan
        $p.LiveDefault | Should -BeTrue
        $p.RecordingTrack | Should -Be 'Primary'
        $p.LiveMode | Should -Be 'Always'
    }
    It 'desactive un flux inactif sur le modele mais actif sur la cible' {
        $plan = @(Get-StreamLayoutPlan -SourceStreams @(New-TestStream 'S2' -Enabled $false) -TargetStreams @(New-TestStream 'S2' -Enabled $true))
        $plan.Count | Should -Be 1
        $plan[0].Setting | Should -Be 'Enabled'
        (Get-StreamLayoutParameters -Entries $plan).Disabled | Should -BeTrue
    }
    It 'ne pose jamais "non" pour le flux par defaut (vient tout seul)' {
        $plan = @(Get-StreamLayoutPlan -SourceStreams @(New-TestStream 'S1' -LiveDefault $false) -TargetStreams @(New-TestStream 'S1' -LiveDefault $true))
        @($plan | Where-Object { $_.Setting -eq 'LiveDefault' -and $_.Status -eq 'Change' }).Count | Should -Be 0
    }
    It 'flux actif absent de la cible : Unsupported' {
        $plan = @(Get-StreamLayoutPlan -SourceStreams @(New-TestStream 'S3') -TargetStreams @(New-TestStream 'S1'))
        $plan[0].Status | Should -Be 'Unsupported'
    }
    It 'rien a faire : $null' { Get-StreamLayoutParameters -Entries @() | Should -BeNullOrEmpty }
    It 'Get-StreamCopyPlan respecte les cases cochees' {
        $src = @(New-TestStream 'S1' -Settings @{ Codec = 'H.265' } -LiveMode 'Always')
        $tgt = @(New-TestStream 'S1' -Settings @{ Codec = 'H.264' })
        @(Get-StreamCopyPlan -SourceStreams $src -TargetStreams $tgt -CopySettings $true -CopyLayout $false | Where-Object Part -eq 'Layout').Count | Should -Be 0
        @(Get-StreamCopyPlan -SourceStreams $src -TargetStreams $tgt -CopySettings $false -CopyLayout $true | Where-Object Part -eq 'Settings').Count | Should -Be 0
    }
}

Describe 'Rapport de copie' {
    It 'liste les reglages modifies ou ignores, pas les identiques, avec la gravite' {
        $entries = @(
            New-StreamCopyEntry 'Settings' 'S1' 'Codec' 'H.264' 'H.265' 'Applied'
            New-StreamCopyEntry 'Settings' 'S1' 'FPS' '25' '25' 'Same'
            New-StreamCopyEntry 'Settings' 'S1' 'Gop' $null '50' 'Unsupported' 'NoSetting'
            New-StreamCopyEntry 'Layout' 'S1' 'LiveDefault' $false $true 'Error' 'boom'
        )
        $res = @([pscustomobject]@{ CameraName = 'Cam A'; Model = 'AXIS P3245'; Entries = $entries; Error = $null })
        $r = ConvertTo-StreamCopyReportRows -Results $res -Strings $script:T
        $r.Rows.Count | Should -Be 3
        $r.Severity | Should -Be @('', 'warn', 'error')
        $r.Rows[1].($script:T.SC_ColDetail) | Should -Be $script:T.SC_ReasonNoSetting
        $r.Rows[2].($script:T.SC_ColSetting) | Should -Be $script:T.SC_Layout_LiveDefault
        $r.Rows[2].($script:T.SC_ColBefore) | Should -Be $script:T.SC_No
    }
    It 'camera illisible : une ligne en erreur' {
        $r = ConvertTo-StreamCopyReportRows -Results @([pscustomobject]@{ CameraName = 'Cam B'; Model = ''; Entries = @(); Error = 'timeout' }) -Strings $script:T
        $r.Rows.Count | Should -Be 1
        $r.Severity[0] | Should -Be 'error'
    }
    It 'compteurs du plan' {
        $s = Get-StreamCopySummary -Entries @(
            New-StreamCopyEntry 'Settings' 'S1' 'A' 1 2 'Change'
            New-StreamCopyEntry 'Settings' 'S1' 'B' 1 1 'Same'
            New-StreamCopyEntry 'Settings' 'S1' 'C' 1 2 'Invalid' 'NotAllowed')
        $s.Change | Should -Be 1; $s.Same | Should -Be 1; $s.Skipped | Should -Be 1
    }
}

Describe 'Integration v5.7.0' {
    It 'toutes les cles SC_ existent en anglais' {
        $fr = $script:T.Clone()
        . (Join-Path $script:SrcPath 'Lang\en.ps1')
        foreach ($k in @($fr.Keys | Where-Object { "$_" -like 'SC_*' })) { $script:T.ContainsKey($k) | Should -BeTrue -Because $k }
        . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    }
    It 'la fenetre principale contient les controles de la copie des flux' {
        [xml]$x = Get-Content -Raw -Encoding UTF8 (Join-Path $script:SrcPath 'UI\MainWindow.xaml')
        $names = @($x.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') })
        foreach ($n in 'StreamCopyBar', 'StreamCopyText', 'StreamCopyHint', 'ChkStreamSettings', 'ChkStreamLayout', 'BtnStreamApply', 'BtnStreamCancel', 'BtnDetStreamSource', 'BtnStreamCopy') {
            $names | Should -Contain $n
        }
    }
    It 'la copie des flux est chargee dans le moteur d arriere-plan' {
        $app = Get-Content -Raw (Join-Path $script:SrcPath 'App.ps1')
        $app | Should -Match "'StreamCopy'"
        $app | Should -Match "'Copy-CameraStreamSettings'"
    }
}

Describe 'Icones de copie des fiches (v5.7.0)' {
    BeforeAll {
        [xml]$script:X = Get-Content -Raw -Encoding UTF8 (Join-Path $script:SrcPath 'UI\MainWindow.xaml')
        $script:Ns = 'http://schemas.microsoft.com/winfx/2006/xaml'
        $script:Named = @{}
        foreach ($n in $script:X.SelectNodes('//*')) { $v = $n.GetAttribute('Name', $script:Ns); if ($v) { $script:Named[$v] = $n } }
    }
    It 'chaque valeur des fiches a son icone, qui vise un texte existant' {
        foreach ($n in 'DetName', 'DetModel', 'DetServer', 'DetAddress', 'DetMac', 'DetHardware', 'DetRetention', 'DetFirst', 'DetLast',
                       'DevName', 'DevModel', 'DevServer', 'DevAddress', 'DevMac') {
            $script:Named.ContainsKey("Cp$n") | Should -BeTrue -Because $n
            $script:Named["Cp$n"].GetAttribute('Tag') | Should -Be $n
            $script:Named.ContainsKey($n) | Should -BeTrue
        }
    }
    It 'les anciens boutons Copier sont retires' {
        $script:Named.ContainsKey('BtnDetCopy') | Should -BeFalse
        $script:Named.ContainsKey('BtnDevCopy') | Should -BeFalse
        Get-Content -Raw (Join-Path $script:SrcPath 'App.ps1') | Should -Not -Match 'BtnDetCopy|BtnDevCopy'
    }
    It 'le style LCopyIcon existe dans le theme' {
        Get-Content -Raw -Encoding UTF8 (Join-Path $script:SrcPath 'UI\Theme.xaml') | Should -Match 'x:Key="LCopyIcon"'
    }
}

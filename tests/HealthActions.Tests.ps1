# Tests des fonctions pures des actions "Etat detaille des cameras" et "Controle de
# la retention" (et de la preparation de l'export Excel). Aucun serveur Milestone :
# les statuts, stockages et dates sont de faux objets.

BeforeAll {
    $src = Join-Path $PSScriptRoot '..\src'
    $script:AppVersion = '0.0.0'
    . (Join-Path $src 'Lang\fr.ps1')
    . (Join-Path $src 'Core\Write-ActivityLog.ps1')
    . (Join-Path $src 'Core\TableExport.ps1')
    . (Join-Path $src 'Actions\Get-CameraDetailedStatus.ps1')
    . (Join-Path $src 'Actions\Test-RetentionCompliance.ps1')

    function New-FakeStatus([hashtable]$Override = @{}) {
        $h = [ordered]@{
            DeviceId = [guid]'11111111-1111-1111-1111-111111111111'; DeviceName = 'Cam 1'; RecorderName = 'RS1'
            Started = $true; Error = $false; ErrorNoConnection = $false; ErrorNotLicensed = $false
            ErrorOverflow = $false; ErrorWritingGop = $false; DbRepairInProgress = $false; DbMoveInProgress = $false
            Recording = $true; Motion = $false; Time = [datetime]'2026-12-14T10:00:00'
        }
        foreach ($k in $Override.Keys) { $h[$k] = $Override[$k] }
        [pscustomobject]$h
    }
    function Get-Cat([hashtable]$Override) { Get-CameraStatusCategory -Entry (ConvertTo-CameraStatusEntry -Status (New-FakeStatus $Override)) }
}

Describe 'Etat detaille : classification' {
    It 'camera qui transmet => Ok' { Get-Cat @{} | Should -Be 'Ok' }
    It 'archivage en cours seul => Ok (normal)' { Get-Cat @{ DbMoveInProgress = $true } | Should -Be 'Ok' }
    It 'pas de connexion => NoConnection (affine ensuite)' { Get-Cat @{ ErrorNoConnection = $true; Error = $true } | Should -Be 'NoConnection' }
    It 'erreur sans perte de connexion => NotStreaming' { Get-Cat @{ Error = $true } | Should -Be 'NotStreaming' }
    It 'non licenciee prioritaire' { Get-Cat @{ ErrorNotLicensed = $true; ErrorNoConnection = $true } | Should -Be 'NotLicensed' }
    It 'non demarree => NotStarted' { Get-Cat @{ Started = $false } | Should -Be 'NotStarted' }
    It 'erreur d ecriture => StorageIssue' { Get-Cat @{ ErrorWritingGop = $true } | Should -Be 'StorageIssue' }
    It 'identifiant vide => Unknown' { Get-Cat @{ DeviceId = [guid]::Empty } | Should -Be 'Unknown' }
    It 'statut sans proprietes (ancien module) => Unknown sans erreur' {
        Get-CameraStatusCategory -Entry (ConvertTo-CameraStatusEntry -Status ([pscustomobject]@{ Foo = 1 })) | Should -Be 'Unknown'
    }
    It 'gravites' {
        Get-CameraStatusSeverity 'HardwareUnreachable' | Should -Be 'error'
        Get-CameraStatusSeverity 'RecorderUnavailable' | Should -Be 'error'
        Get-CameraStatusSeverity 'StorageIssue' | Should -Be 'warn'
        Get-CameraStatusSeverity 'Ok' | Should -Be ''
    }
    It 'texte des indicateurs' {
        $e = ConvertTo-CameraStatusEntry -Status (New-FakeStatus @{ Error = $true; ErrorNoConnection = $true })
        Get-CameraStatusFlagText -Entry $e | Should -Be ($script:T.CDS_FlagError + ', ' + $script:T.CDS_FlagNoConnection)
        Get-CameraStatusFlagText -Entry (ConvertTo-CameraStatusEntry -Status (New-FakeStatus)) | Should -Be ''
    }
}

Describe 'Etat detaille : boitier injoignable ou camera sans flux' {
    BeforeAll {
        function New-R([string]$Hw, [string]$Cat) { [pscustomobject]@{ HardwareKey = $Hw; Category = $Cat } }
    }
    It 'tous les canaux du boitier sans connexion => HardwareUnreachable' {
        $rows = @((New-R 'Hardware[a]' 'NoConnection'), (New-R 'Hardware[a]' 'NoConnection'))
        $out = Resolve-CameraHardwareReachability -Rows $rows
        @($out | Where-Object Category -eq 'HardwareUnreachable').Count | Should -Be 2
    }
    It 'un autre canal du boitier fonctionne => NotStreaming' {
        $rows = @((New-R 'Hardware[a]' 'NoConnection'), (New-R 'Hardware[a]' 'Ok'))
        $out = Resolve-CameraHardwareReachability -Rows $rows
        $out[0].Category | Should -Be 'NotStreaming'
        $out[1].Category | Should -Be 'Ok'
    }
    It 'materiel inconnu => NoConnection conserve (libelle explicite)' {
        $out = Resolve-CameraHardwareReachability -Rows @((New-R '' 'NoConnection'))
        $out[0].Category | Should -Be 'NoConnection'
    }
    It 'chaque categorie a un libelle en francais et en anglais' {
        $cats = @('Ok', 'HardwareUnreachable', 'NotStreaming', 'NoConnection', 'NotLicensed', 'NotStarted', 'StorageIssue', 'Unknown', 'RecorderUnavailable')
        $fr = $script:T.Clone()
        . (Join-Path $PSScriptRoot '..\src\Lang\en.ps1')
        $en = $script:T.Clone()
        . (Join-Path $PSScriptRoot '..\src\Lang\fr.ps1')
        foreach ($c in $cats) { $fr["CDS_Cat$c"] | Should -Not -BeNullOrEmpty; $en["CDS_Cat$c"] | Should -Not -BeNullOrEmpty }
        foreach ($c in 'Compliant', 'Insufficient', 'NoRecording', 'Unknown') { $fr["RC_Status$c"] | Should -Not -BeNullOrEmpty; $en["RC_Status$c"] | Should -Not -BeNullOrEmpty }
        foreach ($c in 'Configured', 'Setting') { $fr["RC_Source$c"] | Should -Not -BeNullOrEmpty; $en["RC_Source$c"] | Should -Not -BeNullOrEmpty }
    }
}

Describe 'Etat detaille : lignes et resume' {
    It 'construit une ligne avec modele et adresse' {
        $e = ConvertTo-CameraStatusEntry -Status (New-FakeStatus)
        $cam = [pscustomobject]@{ Name = 'Entree'; ParentItemPath = 'Hardware[x]' }
        $hw = [pscustomobject]@{ Name = 'Axis 1'; Model = 'P1375'; Address = 'http://10.0.0.5/' }
        $r = New-CameraDetailedStatusRow -Entry $e -Camera $cam -Hardware $hw
        $r.Name | Should -Be 'Entree'
        $r.HardwareKey | Should -Be 'Hardware[x]'
        $r.Model | Should -Be 'P1375'
        $r.Recorder | Should -Be 'RS1'
        $csv = ConvertTo-CameraDetailedStatusCsvRow -Row $r
        $csv.($script:T.CDS_ColStatus) | Should -Be $script:T.CDS_CatOk
        $csv.($script:T.CDS_ColRecording) | Should -Be $script:T.CDS_Yes
        $csv.($script:T.CDS_ColAddress) | Should -Be 'http://10.0.0.5/'
    }
    It 'serveur injoignable : ligne sans statut' {
        $r = New-CameraDetailedStatusRow -Camera ([pscustomobject]@{ Name = 'C'; ParentItemPath = 'H' }) -RecorderName 'RS2' -Category 'RecorderUnavailable'
        $r.Recording | Should -BeNullOrEmpty
        (ConvertTo-CameraDetailedStatusCsvRow -Row $r).($script:T.CDS_ColRecording) | Should -Be ''
        $r.Recorder | Should -Be 'RS2'
    }
    It 'resume' {
        $rows = @(
            [pscustomobject]@{ Category = 'Ok'; Recording = $true }
            [pscustomobject]@{ Category = 'Ok'; Recording = $false }
            [pscustomobject]@{ Category = 'HardwareUnreachable'; Recording = $false }
            [pscustomobject]@{ Category = 'StorageIssue'; Recording = $true }
            [pscustomobject]@{ Category = 'RecorderUnavailable'; Recording = $null }
        )
        $s = Get-CameraDetailedStatusSummary -Rows $rows
        $s.Total | Should -Be 5
        $s.Ok | Should -Be 2
        $s.Problems | Should -Be 2
        $s.ToCheck | Should -Be 1
        $s.HardwareUnreachable | Should -Be 1
        $s.NotRecording | Should -Be 2
    }
}

Describe 'Retention : stockage et reglage' {
    It 'retention = la plus longue du direct et des archives' {
        $st = [pscustomobject]@{ RetainMinutes = 1440 * 7; ArchiveStorageFolder = [pscustomobject]@{
                ArchiveStorages = @([pscustomobject]@{ RetainMinutes = 1440 * 30 }, [pscustomobject]@{ RetainMinutes = 1440 * 14 }) } }
        $i = Get-StorageRetentionInfo -Storage $st
        $i.LiveDays | Should -Be 7
        $i.TotalDays | Should -Be 30
        $i.ArchiveCount | Should -Be 2
    }
    It 'sans archive' {
        $i = Get-StorageRetentionInfo -Storage ([pscustomobject]@{ RetainMinutes = 1440 * 10 })
        $i.TotalDays | Should -Be 10
        $i.ArchiveCount | Should -Be 0
    }
    It 'reglage : Config puis Settings, invalide => 0' {
        Get-RetentionRequiredDaysSetting -Config @{ retentionRequiredDays = 30 } -Settings @{ retentionRequiredDays = 10 } | Should -Be 30
        Get-RetentionRequiredDaysSetting -Config @{} -Settings @{ retentionRequiredDays = 10 } | Should -Be 10
        Get-RetentionRequiredDaysSetting -Config @{ retentionRequiredDays = 'abc' } | Should -Be 0
        Get-RetentionRequiredDaysSetting -Config @{ retentionRequiredDays = -5 } | Should -Be 0
        Get-RetentionRequiredDaysSetting | Should -Be 0
    }
}

Describe 'Retention : conformite' {
    BeforeAll { $script:Now = [datetime]::SpecifyKind([datetime]'2026-12-14T12:00:00', 'Utc') }
    It 'conforme' {
        $c = Get-RetentionCompliance -ConfiguredDays 30 -Begin $script:Now.AddDays(-31) -Now $script:Now
        $c.Status | Should -Be 'Compliant'
        $c.RequiredSource | Should -Be 'Configured'
        $c.MissingDays | Should -Be 0
    }
    It 'tolerance d une demi-journee' {
        (Get-RetentionCompliance -ConfiguredDays 30 -Begin $script:Now.AddDays(-29.7) -Now $script:Now).Status | Should -Be 'Compliant'
    }
    It 'insuffisante avec jours manquants' {
        $c = Get-RetentionCompliance -ConfiguredDays 30 -Begin $script:Now.AddDays(-12.4) -Now $script:Now
        $c.Status | Should -Be 'Insufficient'
        $c.ActualDays | Should -Be 12.4
        $c.MissingDays | Should -Be 18
    }
    It 'le reglage remplace la retention configuree' {
        $c = Get-RetentionCompliance -ConfiguredDays 30 -OverrideDays 60 -Begin $script:Now.AddDays(-31) -Now $script:Now
        $c.Status | Should -Be 'Insufficient'
        $c.RequiredDays | Should -Be 60
        $c.RequiredSource | Should -Be 'Setting'
        $c.MissingDays | Should -Be 29
    }
    It 'aucun enregistrement' {
        (Get-RetentionCompliance -ConfiguredDays 30 -Begin $null -Now $script:Now).Status | Should -Be 'NoRecording'
    }
    It 'exigence inconnue (stockage introuvable, pas de reglage)' {
        (Get-RetentionCompliance -ConfiguredDays $null -Begin $script:Now.AddDays(-3) -Now $script:Now).Status | Should -Be 'Unknown'
    }
    It 'ligne et ligne CSV, avec verrou de preuve' {
        $st = [pscustomobject]@{ LiveDays = 7; TotalDays = 30; ArchiveCount = 1; Name = 'Local'; Recorder = 'RS1' }
        $pb = [pscustomobject]@{ Begin = $script:Now.AddDays(-40); End = $script:Now.AddMinutes(-1); Path = 'Camera[x]' }
        $r = New-RetentionComplianceRow -CameraName 'Parking' -Storage $st -Playback $pb -HasEvidenceLock $true -Now $script:Now
        $r.Status | Should -Be 'Compliant'
        $r.Recorder | Should -Be 'RS1'
        $csv = ConvertTo-RetentionCsvRow -Row $r
        $csv.($script:T.RC_ColStatus) | Should -Be $script:T.RC_StatusCompliant
        $csv.($script:T.RC_ColEvidence) | Should -Be $script:T.RC_Yes
        $csv.($script:T.RC_ColNote) | Should -Be $script:T.RC_NoteEvidenceLock
        $csv.($script:T.RC_ColConfigured) | Should -Be '30'
    }
    It 'ligne sans stockage ni enregistrement' {
        $r = New-RetentionComplianceRow -CameraName 'X' -Storage $null -Playback $null -Now $script:Now
        $r.Status | Should -Be 'NoRecording'
        (ConvertTo-RetentionCsvRow -Row $r).($script:T.RC_ColEvidence) | Should -Be ''
    }
    It 'resume et gravites' {
        $rows = @(
            [pscustomobject]@{ Status = 'Compliant'; HasEvidenceLock = $true }
            [pscustomobject]@{ Status = 'Insufficient'; HasEvidenceLock = $false }
            [pscustomobject]@{ Status = 'NoRecording'; HasEvidenceLock = $null }
        )
        $s = Get-RetentionComplianceSummary -Rows $rows
        $s.Compliant | Should -Be 1
        $s.Insufficient | Should -Be 1
        $s.NoRecording | Should -Be 1
        $s.EvidenceLocked | Should -Be 1
        Get-RetentionSeverity 'Insufficient' | Should -Be 'error'
        Get-RetentionSeverity 'Unknown' | Should -Be 'warn'
        Get-RetentionSeverity 'Compliant' | Should -Be ''
    }
}

Describe 'Export Excel : preparation des donnees' {
    It 'colonnes dans l ordre, valeurs en texte, gravite par ligne' {
        $rows = @([pscustomobject]@{ A = 1; B = $null }, [pscustomobject]@{ A = 'x'; B = 'y' })
        $p = ConvertTo-ToolkitXlsxPayload -Rows $rows -Severity @('error') -SheetName 'Etat: detaille [test] avec un nom bien trop long'
        $p.Headers | Should -Be @('A', 'B')
        $p.Rows[0] | Should -Be @('1', '')
        $p.Severity | Should -Be @('error', '')
        $p.SheetName.Length | Should -BeLessOrEqual 31
        $p.SheetName | Should -Not -Match '[\[\]:]'
    }
    It 'tableau vide' {
        $p = ConvertTo-ToolkitXlsxPayload -Rows @()
        @($p.Headers).Count | Should -Be 0
    }
}

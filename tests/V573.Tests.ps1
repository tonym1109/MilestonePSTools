# Tests v5.7.3 : nettoyage apres le renommage (noms internes MilestoneXTool_*), sans rien
# perdre de ce qui a ete ecrit sous l'ancien nom (journaux, serveurs memorises, compte rendu
# de mise a jour).

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    $script:RootPath = Split-Path $script:SrcPath -Parent
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\Settings.ps1')
    . (Join-Path $script:SrcPath 'Core\Write-ActivityLog.ps1')
    . (Join-Path $script:SrcPath 'Core\UpdateCheck.ps1')
}

Describe 'Journaux : nouveau nom, anciens fichiers toujours geres' {
    It 'reconnait les deux noms' {
        Test-ToolkitLogFileName 'MilestoneXTool_2026-12-16.log' | Should -BeTrue
        Test-ToolkitLogFileName 'MilestoneToolkit_2026-12-01.log' | Should -BeTrue
        Test-ToolkitLogFileName 'Transcript_x.txt' | Should -BeTrue
        Test-ToolkitLogFileName 'autre.log' | Should -BeFalse
    }
    It 'purge aussi les vieux journaux a l ancien nom' {
        $d = Join-Path $TestDrive 'logs'; New-Item -ItemType Directory $d | Out-Null
        $old = Join-Path $d 'MilestoneToolkit_2000-01-01.log'; Set-Content $old 'x'
        (Get-Item $old).LastWriteTime = (Get-Date).AddDays(-60)
        $keep = Join-Path $d 'MilestoneToolkit_recent.log'; Set-Content $keep 'x'
        Remove-OldLogs -LogDirectory $d -RetentionDays 30
        Test-Path $old | Should -BeFalse
        Test-Path $keep | Should -BeTrue
    }
}

Describe 'Serveurs memorises dans le profil Windows' {
    BeforeAll {
        $script:Base = Join-Path $TestDrive 'appdata'
        $script:OldFile = Get-SharedServerHistoryPath -BaseDirectory $script:Base -Legacy
        New-Item -ItemType Directory (Split-Path $script:OldFile) -Force | Out-Null
        '{"servers":["https://ancien.local"]}' | Set-Content $script:OldFile -Encoding UTF8
        $script:SavedAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = $script:Base
    }
    AfterAll { $env:LOCALAPPDATA = $script:SavedAppData }
    It 'nouveau dossier MilestoneXTool' {
        Get-SharedServerHistoryPath -BaseDirectory $TestDrive | Should -Match 'MilestoneXTool[\\/]recent-servers\.json$'
    }
    It 'lit l ancien fichier tant que le nouveau n existe pas' {
        @(Read-SharedServerHistory) | Should -Contain 'https://ancien.local'
    }
    It 'le premier enregistrement garde la liste existante' {
        Save-SharedServerHistory -Server 'https://nouveau.local'
        $new = Get-SharedServerHistoryPath
        Test-Path $new | Should -BeTrue
        $list = @(Read-SharedServerHistory)
        $list | Should -Contain 'https://nouveau.local'
        $list | Should -Contain 'https://ancien.local'
        Test-Path $script:OldFile | Should -BeTrue -Because 'l ancien fichier n est jamais supprime'
    }
}

Describe 'Compte rendu de mise a jour' {
    It 'lit le compte rendu ecrit sous l ancien nom par l updater d une version precedente' {
        $tmp = [System.IO.Path]::GetTempPath()
        $old = Join-Path $tmp 'MilestoneToolkitUpdate_error.txt'
        $new = Join-Path $tmp 'MilestoneXToolUpdate_error.txt'
        Remove-Item $new -ErrorAction SilentlyContinue
        Set-Content $old 'Mise a jour terminee : Updated'
        try { (Get-ToolkitUpdaterReport).Result | Should -Be 'Updated' }
        finally { Remove-Item $old, $new -ErrorAction SilentlyContinue }
        Test-Path $old | Should -BeFalse
    }
}

Describe 'Plus de trace de l ancien nom dans le code' {
    It 'MilestoneToolkit seulement la ou la compatibilite l exige' {
        $allowed = @('UpdateCheck.ps1', 'Settings.ps1', 'Write-ActivityLog.ps1', 'Bootstrap.ps1')
        $hits = Get-ChildItem $script:SrcPath -Recurse -File -Include *.ps1, *.xaml |
            Where-Object { $_.Name -notin $allowed } | Select-String -Pattern 'MilestoneToolkit|Milestone Toolkit' -SimpleMatch:$false
        @($hits | ForEach-Object { "$($_.Filename):$($_.LineNumber)" }) | Should -BeNullOrEmpty
    }
    It 'Updater.ps1 utilise les nouveaux noms' {
        Get-Content -Raw (Join-Path $script:SrcPath 'Core\Updater.ps1') | Should -Not -Match 'MilestoneToolkit'
    }
}

Describe 'release-files.txt' {
    It 'sans BOM (le script de publication lit la premiere ligne telle quelle)' {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:RootPath 'release-files.txt'))
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse
    }
}

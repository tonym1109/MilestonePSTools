# Tests de l'updater (src/Core/Updater.ps1) : attente du processus, sauvegarde et
# restauration EXACTE en cas d'echec. Charge en dot-source : rien n'est execute.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\Updater.ps1')
    $script:UpdaterLog = Join-Path $TestDrive 'updater.log'

    function New-TestTree {
        param([string]$Root, [hashtable]$Files)
        foreach ($k in $Files.Keys) {
            $p = Join-Path $Root $k
            New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null
            Set-Content -LiteralPath $p -Value $Files[$k] -NoNewline
        }
    }
    function Get-TreeState {
        param([string]$Root)
        $rootFull = (Resolve-Path $Root).ProviderPath
        $h = [ordered]@{}
        Get-ChildItem -LiteralPath $Root -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $rel = $_.FullName.Substring($rootFull.Length + 1) -replace '\\', '/'
            $h[$rel] = if ($_.PSIsContainer) { '<dir>' } else { Get-Content -LiteralPath $_.FullName -Raw }
        }
        return ($h.Keys | ForEach-Object { "$_=$($h[$_])" }) -join '|'
    }
}

Describe 'Wait-ToolkitExit' {
    It 'retourne vrai sans processus a attendre ou si le processus est deja termine' {
        Wait-ToolkitExit -ProcessId 0 | Should -BeTrue
        Mock Wait-Process { throw 'introuvable' }
        Mock Get-Process { $null }
        Wait-ToolkitExit -ProcessId 999999 -TimeoutSec 1 | Should -BeTrue
    }
    It 'retourne faux si le processus tourne encore apres le delai' {
        Wait-ToolkitExit -ProcessId $PID -TimeoutSec 1 | Should -BeFalse
    }
}

Describe 'Invoke-ToolkitUpdate' {
    BeforeEach {
        $script:target = Join-Path $TestDrive ("target_" + [guid]::NewGuid().ToString('N'))
        $script:source = Join-Path $TestDrive ("source_" + [guid]::NewGuid().ToString('N'))
        $script:backup = Join-Path $TestDrive ("backup_" + [guid]::NewGuid().ToString('N'))
        New-TestTree -Root $script:target -Files @{
            'src/App.ps1' = 'ancien app'; 'src/Core/Old.ps1' = 'ancien'; 'README.md' = 'lisez-moi'
            'UserData/settings.json' = 'reglages'; 'Logs/a.log' = 'journal'; '.unblocked' = ''
        }
        New-TestTree -Root $script:source -Files @{
            'src/App.ps1' = 'nouvel app'; 'src/Core/New.ps1' = 'nouveau'; 'src/Nouveau/x.ps1' = 'x'
            'Ajout.txt' = 'ajout'; 'Logs/.gitkeep' = ''
        }
    }
    It 'met a jour sans toucher aux donnees utilisateur et supprime la sauvegarde' {
        $r = Invoke-ToolkitUpdate -Target $script:target -Source $script:source -BackupDir $script:backup
        $r | Should -Be 'Updated'
        Get-Content (Join-Path $script:target 'src/App.ps1') -Raw | Should -Be 'nouvel app'
        Test-Path (Join-Path $script:target 'src/Core/New.ps1') | Should -BeTrue
        Get-Content (Join-Path $script:target 'UserData/settings.json') -Raw | Should -Be 'reglages'
        Test-Path (Join-Path $script:target 'Logs/.gitkeep') | Should -BeFalse -Because 'dossiers exclus jamais copies'
        Test-Path (Join-Path $script:target '.unblocked') | Should -BeFalse
        Test-Path $script:backup | Should -BeFalse
    }
    It 'restaure exactement l etat precedent si la copie echoue (fichiers ajoutes supprimes)' {
        $before = Get-TreeState $script:target
        # Copie partielle puis echec : simule un fichier verrouille en cours de route
        Mock Copy-UpdateFiles {
            Copy-Item -Path (Join-Path $Source 'src') -Destination $Target -Recurse -Force
            Copy-Item -LiteralPath (Join-Path $Source 'Ajout.txt') -Destination $Target
            throw 'fichier verrouille'
        }
        $r = Invoke-ToolkitUpdate -Target $script:target -Source $script:source -BackupDir $script:backup
        $r | Should -Be 'RolledBack'
        Get-TreeState $script:target | Should -Be $before
        Test-Path $script:backup | Should -BeFalse
    }
    It 'abandonne sans rien modifier si l application tourne encore' {
        $before = Get-TreeState $script:target
        Mock Wait-ToolkitExit { $false }
        Invoke-ToolkitUpdate -Target $script:target -Source $script:source -ParentPid 1234 -BackupDir $script:backup |
            Should -Be 'Aborted'
        Get-TreeState $script:target | Should -Be $before
        Test-Path $script:backup | Should -BeFalse
    }
    It 'abandonne sans rien modifier si la sauvegarde est impossible' {
        $before = Get-TreeState $script:target
        Mock Backup-ToolkitFiles { throw 'disque plein' }
        Invoke-ToolkitUpdate -Target $script:target -Source $script:source -BackupDir $script:backup | Should -Be 'Aborted'
        Get-TreeState $script:target | Should -Be $before
    }
    It 'conserve la sauvegarde si la restauration echoue' {
        Mock Copy-UpdateFiles { throw 'echec copie' }
        Mock Restore-ToolkitFiles { throw 'echec restauration' }
        Invoke-ToolkitUpdate -Target $script:target -Source $script:source -BackupDir $script:backup | Should -Be 'Failed'
        Test-Path (Join-Path $script:backup 'src/App.ps1') | Should -BeTrue
    }
}

Describe 'Invoke-ToolkitUpdate : modules embarques' {
    BeforeEach {
        $script:target = Join-Path $TestDrive ("target_" + [guid]::NewGuid().ToString('N'))
        $script:source = Join-Path $TestDrive ("source_" + [guid]::NewGuid().ToString('N'))
        $script:backup = Join-Path $TestDrive ("backup_" + [guid]::NewGuid().ToString('N'))
        New-TestTree -Root $script:target -Files @{
            'src/App.ps1' = 'ancien app'
            'Dependencies/packages/manifest.json' = 'v1'
            'Dependencies/packages/mod.1.0.nupkg.part01' = 'ancien morceau'
            'Dependencies/MilestonePSTools/1.0/MilestonePSTools.psd1' = 'module decompresse'
        }
        New-TestTree -Root $script:source -Files @{
            'src/App.ps1' = 'nouvel app'
            'Dependencies/packages/manifest.json' = 'v2'
            'Dependencies/packages/mod.2.0.nupkg.part01' = 'nouveau morceau'
        }
    }
    It 'remplace les paquets en miroir sans toucher aux modules decompresses' {
        Invoke-ToolkitUpdate -Target $script:target -Source $script:source -BackupDir $script:backup | Should -Be 'Updated'
        Get-Content (Join-Path $script:target 'Dependencies/packages/manifest.json') -Raw | Should -Be 'v2'
        Test-Path (Join-Path $script:target 'Dependencies/packages/mod.2.0.nupkg.part01') | Should -BeTrue
        Test-Path (Join-Path $script:target 'Dependencies/packages/mod.1.0.nupkg.part01') | Should -BeFalse -Because 'anciens morceaux supprimes'
        Get-Content (Join-Path $script:target 'Dependencies/MilestonePSTools/1.0/MilestonePSTools.psd1') -Raw |
            Should -Be 'module decompresse'
    }
    It 'restaure les anciens paquets si la copie echoue' {
        $before = Get-TreeState $script:target
        Mock Copy-UpdateFiles {
            Copy-MirrorDir -From $Source -To $Target -Relative 'Dependencies/packages'
            throw 'fichier verrouille'
        }
        Invoke-ToolkitUpdate -Target $script:target -Source $script:source -BackupDir $script:backup | Should -Be 'RolledBack'
        Get-TreeState $script:target | Should -Be $before
    }
    It 'archive sans paquets : les paquets en place sont conserves' {
        Remove-Item (Join-Path $script:source 'Dependencies') -Recurse -Force
        Invoke-ToolkitUpdate -Target $script:target -Source $script:source -BackupDir $script:backup | Should -Be 'Updated'
        Get-Content (Join-Path $script:target 'Dependencies/packages/manifest.json') -Raw | Should -Be 'v1'
    }
}

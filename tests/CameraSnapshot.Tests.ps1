# Tests des outils de capture (src/Core/CameraSnapshot.ps1) : cle de camera, noms de
# fichiers, dossier temporaire, delai par camera, cameras ignorees, serveurs lents.

BeforeAll {
    . (Join-Path $PSScriptRoot '..\src\Core\Write-ActivityLog.ps1')
    . (Join-Path $PSScriptRoot '..\src\Core\CameraSnapshot.ps1')
    $script:Root = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_tests_" + [guid]::NewGuid())
    New-Item -Path $script:Root -ItemType Directory -Force | Out-Null
}
AfterAll {
    Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Cle de camera' {
    It 'utilise l Id en minuscules' {
        Get-CameraKey ([pscustomobject]@{ Id = 'ABCDEF12-0000-0000-0000-000000000001'; Name = 'Cam' }) |
            Should -Be 'abcdef12-0000-0000-0000-000000000001'
    }
    It 'accepte CameraId (ligne de rapport)' {
        Get-CameraKey ([pscustomobject]@{ CameraId = 'AA-BB'; Name = 'Cam' }) | Should -Be 'aa-bb'
    }
    It 'retombe sur le nom sans Id' {
        Get-CameraKey ([pscustomobject]@{ Name = 'Cam 1' }) | Should -Be 'Cam 1'
        Get-CameraKey ([pscustomobject]@{ Id = ''; Name = 'Cam 2' }) | Should -Be 'Cam 2'
        Get-CameraKey $null | Should -Be ''
    }
    It 'distingue deux cameras homonymes' {
        $a = [pscustomobject]@{ Id = [guid]::NewGuid(); Name = 'Entree' }
        $b = [pscustomobject]@{ Id = [guid]::NewGuid(); Name = 'Entree' }
        Get-CameraKey $a | Should -Not -Be (Get-CameraKey $b)
    }
}

Describe 'Noms de fichiers' {
    It 'ajoute un suffixe court de l Id' {
        Get-CameraFileName -Name 'Entree' -Id '3F2A9C1E-1111-2222-3333-444455556666' | Should -Be 'Entree_3f2a9c1e.jpg'
    }
    It 'donne deux noms differents a deux homonymes' {
        $n1 = Get-CameraFileName -Name 'Parking' -Id '11111111-0000-0000-0000-000000000000'
        $n2 = Get-CameraFileName -Name 'Parking' -Id '22222222-0000-0000-0000-000000000000'
        $n1 | Should -Not -Be $n2
    }
    It 'remplace les caracteres interdits' {
        $n = Get-CameraFileName -Name 'A/B:C*D?"E<F>G|H\I' -Id ''
        $n | Should -Be 'A_B_C_D__E_F_G_H_I.jpg'
    }
    It 'refuse un nom vide ou termine par un point' {
        Get-CameraFileName -Name '' -Id '' | Should -Be 'camera.jpg'
        Get-CameraFileName -Name 'Cam. ' -Id '' | Should -Be 'Cam.jpg'
    }
    It 'borne la longueur du nom' {
        (ConvertTo-SafeFileName ('x' * 300)).Length | Should -Be 80
    }
    It 'conserve le separateur du suffixe' {
        Get-CameraFileName -Name 'PTZ' -Id 'abcdef0123' -Suffix ' -- Porte/Nord' | Should -Be 'PTZ_abcdef01 -- Porte_Nord.jpg'
        Get-CameraFileName -Name 'Cam' -Id '' -Suffix '_2026-01-31_08-00-00' | Should -Be 'Cam_2026-01-31_08-00-00.jpg'
    }
}

Describe 'Dossier temporaire dedie' {
    It 'cree un dossier unique au nom de l application' {
        $a = New-ToolkitTempFolder -Root $script:Root
        $b = New-ToolkitTempFolder -Root $script:Root
        $a | Should -Not -Be $b
        Test-Path -LiteralPath $a | Should -BeTrue
        Split-Path $a -Leaf | Should -BeLike 'MilestoneToolkit_*'
    }
    It 'supprime le dossier et son contenu' {
        $d = New-ToolkitTempFolder -Root $script:Root
        New-Item -Path (Join-Path $d 'live') -ItemType Directory | Out-Null
        Set-Content -Path (Join-Path $d 'live/cam.jpg') -Value 'x'
        Set-Content -Path (Join-Path $d 'excel-data.json') -Value '{"Password":"secret"}'
        Remove-ToolkitTempFolder -Path $d | Should -BeTrue
        Test-Path -LiteralPath $d | Should -BeFalse
    }
    It 'fonctionne avec un chemin contenant des espaces' {
        $spaced = Join-Path $script:Root 'Jean Dupont'
        New-Item -Path $spaced -ItemType Directory -Force | Out-Null
        $d = New-ToolkitTempFolder -Root $spaced
        Test-Path -LiteralPath $d | Should -BeTrue
        Remove-ToolkitTempFolder -Path $d | Should -BeTrue
    }
    It 'refuse de supprimer un dossier qui n est pas le sien' {
        $other = Join-Path $script:Root 'Documents'
        New-Item -Path $other -ItemType Directory -Force | Out-Null
        Remove-ToolkitTempFolder -Path $other | Should -BeFalse
        Test-Path -LiteralPath $other | Should -BeTrue
    }
    It 'accepte un chemin vide ou deja supprime' {
        Remove-ToolkitTempFolder -Path '' | Should -BeTrue
        Remove-ToolkitTempFolder -Path (Join-Path $script:Root 'MilestoneToolkit_absent') | Should -BeTrue
    }
}

Describe 'Delai par camera' {
    It 'utilise -Timeout si Get-Snapshot l accepte (TimeSpan)' {
        $p = @{ Timeout = [pscustomobject]@{ ParameterType = [timespan] } }
        $r = Get-SnapshotTimeoutParameter -Parameters $p -TimeoutSeconds 20
        $r.Timeout | Should -Be ([timespan]::FromSeconds(20))
    }
    It 'n ajoute rien si le module ne propose pas de delai' {
        (Get-SnapshotTimeoutParameter -Parameters @{ Quality = [pscustomobject]@{ ParameterType = [int] } }).Count | Should -Be 0
        (Get-SnapshotTimeoutParameter -Parameters $null).Count | Should -Be 0
    }
    It 'lit le vrai dictionnaire de parametres de Get-Command' {
        function Get-FakeSnapshot { param([timespan]$Timeout, [int]$Quality) }
        $r = Get-SnapshotTimeoutParameter -Parameters (Get-Command Get-FakeSnapshot).Parameters -TimeoutSeconds 7
        $r.Timeout | Should -Be ([timespan]::FromSeconds(7))
        (Get-SnapshotTimeoutParameter -Parameters (Get-Command Get-ChildItem).Parameters).Count | Should -Be 0
    }
    It 'n invente pas d unite pour un -Timeout numerique' {
        $p = @{ Timeout = [pscustomobject]@{ ParameterType = [int] } }
        (Get-SnapshotTimeoutParameter -Parameters $p).Count | Should -Be 0
    }
    It 'utilise LiveTimeoutMS en mode live seulement' {
        $p = @{ LiveTimeoutMS = [pscustomobject]@{ ParameterType = [int] } }
        (Get-SnapshotTimeoutParameter -Parameters $p -TimeoutSeconds 5 -Live).LiveTimeoutMS | Should -Be 5000
        (Get-SnapshotTimeoutParameter -Parameters $p -TimeoutSeconds 5).Count | Should -Be 0
    }
}

Describe 'Cameras ignorees' {
    BeforeAll {
        $script:States = @{ 'aaaa' = 'Responding'; 'bbbb' = 'NotResponding' }
    }
    It 'ignore une camera desactivee' {
        Get-SnapshotSkipReason -Camera ([pscustomobject]@{ Id = 'aaaa'; Enabled = $false }) | Should -Be 'Disabled'
    }
    It 'capture une camera active sans etat connu' {
        Get-SnapshotSkipReason -Camera ([pscustomobject]@{ Id = 'cccc'; Enabled = $true }) -StateById $script:States -SkipOffline | Should -Be ''
        Get-SnapshotSkipReason -Camera ([pscustomobject]@{ Id = 'cccc' }) | Should -Be ''
    }
    It 'ignore une camera hors ligne seulement pour une image live' {
        $cam = [pscustomobject]@{ Id = 'BBBB'; Enabled = $true }
        Get-SnapshotSkipReason -Camera $cam -StateById $script:States -SkipOffline | Should -Be 'Offline'
        Get-SnapshotSkipReason -Camera $cam -StateById $script:States | Should -Be ''
    }
    It 'capture une camera en ligne' {
        Get-SnapshotSkipReason -Camera ([pscustomobject]@{ Id = 'aaaa'; Enabled = $true }) -StateById $script:States -SkipOffline | Should -Be ''
    }
}

Describe 'Serveurs d enregistrement sans reponse' {
    It 'bloque un serveur apres N cameras trop lentes d affilee' {
        $t = New-SnapshotRecorderTracker -MaxSlow 3 -TimeoutSeconds 10
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 12 -Success $false | Should -BeFalse
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 12 -Success $false | Should -BeFalse
        Test-SnapshotRecorderBlocked -Tracker $t -Recorder 'RS1' | Should -BeFalse
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 12 -Success $false | Should -BeTrue
        Test-SnapshotRecorderBlocked -Tracker $t -Recorder 'RS1' | Should -BeTrue
        Test-SnapshotRecorderBlocked -Tracker $t -Recorder 'RS2' | Should -BeFalse
        # deja bloque : pas de second signalement
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 12 -Success $false | Should -BeFalse
    }
    It 'remet le compteur a zero apres une reussite ou une erreur rapide' {
        $t = New-SnapshotRecorderTracker -MaxSlow 2 -TimeoutSeconds 10
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 12 -Success $false | Out-Null
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 1 -Success $true | Out-Null
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 12 -Success $false | Should -BeFalse
        Add-SnapshotRecorderResult -Tracker $t -Recorder 'RS1' -ElapsedSeconds 2 -Success $false | Out-Null
        Test-SnapshotRecorderBlocked -Tracker $t -Recorder 'RS1' | Should -BeFalse
    }
    It 'ne bloque jamais un serveur inconnu' {
        $t = New-SnapshotRecorderTracker -MaxSlow 1 -TimeoutSeconds 1
        Add-SnapshotRecorderResult -Tracker $t -Recorder '' -ElapsedSeconds 99 -Success $false | Should -BeFalse
        Test-SnapshotRecorderBlocked -Tracker $t -Recorder '' | Should -BeFalse
    }
}

Describe 'Correspondance rapport / cameras' {
    BeforeAll {
        $script:Cams = @(
            [pscustomobject]@{ Id = '11111111-aaaa'; Name = 'Entree' }
            [pscustomobject]@{ Id = '22222222-bbbb'; Name = 'Entree' }
            [pscustomobject]@{ Id = '33333333-cccc'; Name = 'Parking' }
        )
        $script:Resolver = New-CameraKeyResolver -Cameras $script:Cams
    }
    It 'retrouve chaque homonyme par son Id' {
        Resolve-CameraKey -Resolver $script:Resolver -Camera ([pscustomobject]@{ Id = '22222222-BBBB'; Name = 'Entree' }) |
            Should -Be '22222222-bbbb'
    }
    It 'retombe sur un nom unique si la ligne n a pas d Id' {
        Resolve-CameraKey -Resolver $script:Resolver -Camera ([pscustomobject]@{ Name = 'Parking' }) | Should -Be '33333333-cccc'
    }
    It 'ne devine jamais entre deux homonymes sans Id' {
        Resolve-CameraKey -Resolver $script:Resolver -Camera ([pscustomobject]@{ Name = 'Entree' }) | Should -Be 'Entree'
    }
}

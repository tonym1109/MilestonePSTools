# Tests de fonctions pures sans test dedie jusque-la :
# Settings.ps1 (helpers), HealthSummary.ps1, CameraView.ps1, ExportPresets.ps1, New-BulkAlarm.ps1.

BeforeAll {
    $src = Join-Path $PSScriptRoot '..\src'
    . (Join-Path $src 'Core\Settings.ps1')
    . (Join-Path $src 'Core\HealthSummary.ps1')
    . (Join-Path $src 'Core\CameraView.ps1')
    . (Join-Path $src 'Core\ExportPresets.ps1')
    . (Join-Path $src 'Core\Write-ActivityLog.ps1')
    # On ne teste que Get-AlarmGuid / Get-NormGuid : extraction par AST pour ne pas
    # executer le reste de New-BulkAlarm.ps1 (WPF, serveur...).
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $src 'Actions\New-BulkAlarm.ps1'), [ref]$null, [ref]$null)
    $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
                   $n.Name -in @('Get-AlarmGuid', 'Get-NormGuid') }, $true) |
        ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
}

Describe 'ConvertTo-HtmlText (anti-injection)' {
    It 'neutralise une balise script' {
        $r = ConvertTo-HtmlText '<script>alert(1)</script>'
        $r | Should -Not -Match '<script'
        $r | Should -Be '&lt;script&gt;alert(1)&lt;/script&gt;'
    }
    It 'encode les guillemets et l esperluette' {
        ConvertTo-HtmlText '"a" & ''b''' | Should -Be '&quot;a&quot; &amp; &#39;b&#39;'
    }
    It 'ne double pas l encodage a la premiere passe' {
        ConvertTo-HtmlText '&lt;' | Should -Be '&amp;lt;'
    }
    It 'gere null et nombres' {
        ConvertTo-HtmlText $null | Should -Be ''
        ConvertTo-HtmlText 42 | Should -Be '42'
    }
    It 'neutralise un attribut qui s ouvre' {
        ConvertTo-HtmlText '" onmouseover="x' | Should -Not -Match '"'
    }
}

Describe 'ConvertTo-SafeInt / ConvertTo-SafeBool' {
    It 'borne et applique la valeur par defaut' {
        ConvertTo-SafeInt 500 -Default 5 -Min 1 -Max 100 | Should -Be 100
        ConvertTo-SafeInt -9  -Default 5 -Min 1 -Max 100 | Should -Be 1
        ConvertTo-SafeInt 'abc' -Default 5 -Min 1 -Max 100 | Should -Be 5
        ConvertTo-SafeInt $null -Default 7 -Min 1 -Max 100 | Should -Be 7
        ConvertTo-SafeInt '42' -Default 5 -Min 1 -Max 100 | Should -Be 42
    }
    It 'comprend les booleens texte' {
        foreach ($t in 'true', '1', 'OUI', 'Yes') { ConvertTo-SafeBool $t -Default $false | Should -BeTrue }
        foreach ($f in 'false', '0', 'non', 'No') { ConvertTo-SafeBool $f -Default $true | Should -BeFalse }
        ConvertTo-SafeBool 'peut-etre' -Default $true | Should -BeTrue
        ConvertTo-SafeBool $false -Default $true | Should -BeFalse
    }
}

Describe 'Merge-Settings' {
    It 'ignore les cles inconnues et garde les valeurs par defaut manquantes' {
        $base = [ordered]@{ a = 1; b = [ordered]@{ c = 2; d = 3 } }
        $r = Merge-Settings -Base $base -Override @{ a = 9; inconnue = 1; b = @{ c = 5 } }
        $r.a | Should -Be 9
        $r.b.c | Should -Be 5
        $r.b.d | Should -Be 3
        $r.Contains('inconnue') | Should -BeFalse
    }
    It 'tolere une section remplacee par un non-dictionnaire' {
        $r = Merge-Settings -Base ([ordered]@{ b = [ordered]@{ c = 2 } }) -Override @{ b = 'oups' }
        $r.b.c | Should -Be 2
    }
    It 'sans Override retourne la base et ne la partage pas' {
        $base = [ordered]@{ b = [ordered]@{ c = 2 } }
        $r = Merge-Settings -Base $base
        $r.b.c = 99
        $base.b.c | Should -Be 2
    }
}

Describe 'ConvertTo-Hashtable' {
    It 'convertit recursivement un objet JSON et garde les tableaux' {
        $o = '{"a":{"b":1},"l":[1,2],"s":"x"}' | ConvertFrom-Json
        $h = ConvertTo-Hashtable $o
        $h.a.b | Should -Be 1
        @($h.l).Count | Should -Be 2
        $h.s | Should -Be 'x'
    }
}

Describe 'ConvertTo-RecentServerList' {
    It 'nettoie, dedoublonne (casse ignoree) et limite a 10' {
        $r = @(ConvertTo-RecentServerList -Servers @('A', 'a', ' ', '', 'B'))
        $r | Should -Be @('A', 'B')
        @(ConvertTo-RecentServerList -Servers (1..30 | ForEach-Object { "srv$_" })).Count | Should -Be 10
    }
    It 'accepte un simple texte' {
        @(ConvertTo-RecentServerList -Servers 'srv01') | Should -Be @('srv01')
    }
}

Describe 'Resolve-OutputDirectory' {
    It 'laisse un chemin absolu et ancre un chemin relatif sur AppRoot' {
        $root = [System.IO.Path]::GetTempPath()
        Resolve-OutputDirectory -AppRoot $root -Path $root | Should -Be $root
        Resolve-OutputDirectory -AppRoot $root -Path './Output' |
            Should -Be ([System.IO.Path]::GetFullPath((Join-Path $root 'Output')))
    }
}

Describe 'Read-JsonFile / Write-JsonFile' {
    BeforeEach {
        $script:d = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_" + [guid]::NewGuid().ToString('N'))
    }
    AfterEach { Remove-Item $script:d -Recurse -Force -ErrorAction SilentlyContinue }
    It 'fait un aller-retour sans fichier temporaire residuel' {
        $p = Join-Path $script:d 'x\t.json'
        Write-JsonFile -Path $p -Data ([ordered]@{ k = 'v'; n = 3 })
        (Read-JsonFile -Path $p).k | Should -Be 'v'
        Test-Path "$p.tmp" | Should -BeFalse
    }
    It 'retourne null pour un fichier absent, vide ou corrompu' {
        Read-JsonFile -Path (Join-Path $script:d 'nope.json') | Should -BeNullOrEmpty
        New-Item -ItemType Directory $script:d | Out-Null
        $bad = Join-Path $script:d 'bad.json'
        Set-Content $bad '{ pas du json'
        Read-JsonFile -Path $bad | Should -BeNullOrEmpty
        Set-Content $bad '   '
        Read-JsonFile -Path $bad | Should -BeNullOrEmpty
    }
}

Describe 'Format-HealthIssue / New-HealthIssue' {
    It 'formate avec les arguments' {
        $i = New-HealthIssue -Severity Warning -Category Cam -Subject 'c1' -MessageKey 'K' -MessageArgs @('x', 3)
        Format-HealthIssue -Issue $i -Strings @{ K = '{0} a {1} jours' } | Should -Be 'x a 3 jours'
    }
    It 'retourne la cle si le texte manque' {
        $i = New-HealthIssue -Severity Info -Category Cam -Subject '' -MessageKey 'INCONNU'
        Format-HealthIssue -Issue $i -Strings @{} | Should -Be 'INCONNU'
    }
    It 'refuse une severite invalide' {
        { New-HealthIssue -Severity Bof -Category C -Subject '' -MessageKey 'K' } | Should -Throw
    }
}

Describe 'Get-CameraStateKey' {
    It 'desactivee prime, puis Unknown / Online / Offline' {
        $st = @{ 'aaa' = 'Responding'; 'bbb' = 'NotResponding' }
        Get-CameraStateKey -Camera @{ Enabled = $false; Id = 'AAA' } -StateById $st | Should -Be 'Disabled'
        Get-CameraStateKey -Camera @{ Enabled = $true; Id = 'AAA' } -StateById $st | Should -Be 'Online'
        Get-CameraStateKey -Camera @{ Enabled = $true; Id = 'BBB' } -StateById $st | Should -Be 'Offline'
        Get-CameraStateKey -Camera @{ Enabled = $true; Id = 'ZZZ' } -StateById $st | Should -Be 'Unknown'
    }
}

Describe 'Get-CleanPresetColumns' {
    It 'retire inconnues, doublons et mot de passe, dans l ordre canonique' {
        $keys = Get-ExportColumnKeys
        $r = @(Get-CleanPresetColumns -Columns @($keys[1], 'Bidon', $keys[0], $keys[1], 'MotDePasse'))
        $r | Should -Be @($keys[0], $keys[1])
    }
}

Describe 'Get-AlarmGuid / Get-NormGuid' {
    It 'extrait un GUID d un texte ou d un objet (Id puis Path)' {
        $g = '1eacbcad-d566-4375-834b-cfbe3d937caa'
        Get-AlarmGuid "Folder[$g]" | Should -Be $g
        Get-AlarmGuid ([pscustomobject]@{ Id = ''; Path = "X[$g]" }) | Should -Be $g
        Get-AlarmGuid 'pas de guid' | Should -Be ''
    }
    It 'normalise en minuscules sans accolades' {
        Get-NormGuid '{1EACBCAD-D566-4375-834B-CFBE3D937CAA}' | Should -Be '1eacbcad-d566-4375-834b-cfbe3d937caa'
        Get-NormGuid 'PasUnGuid' | Should -Be 'pasunguid'
    }
}

Describe 'Remove-OldLogs' {
    It 'supprime seulement les vieux journaux du Toolkit' {
        $d = Join-Path ([System.IO.Path]::GetTempPath()) ("mt_" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $d | Out-Null
        try {
            $old = Join-Path $d 'MilestoneToolkit_2020-01-01.log'; $new = Join-Path $d 'MilestoneToolkit_2099-01-01.log'
            $other = Join-Path $d 'autre.txt'
            foreach ($f in $old, $new, $other) { Set-Content $f 'x' }
            foreach ($f in $old, $other) { (Get-Item $f).LastWriteTime = (Get-Date).AddDays(-90) }
            Remove-OldLogs -LogDirectory $d -RetentionDays 30
            Test-Path $old | Should -BeFalse
            Test-Path $new | Should -BeTrue
            Test-Path $other | Should -BeTrue
        } finally { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

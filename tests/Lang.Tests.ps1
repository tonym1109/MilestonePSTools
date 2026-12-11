# Encodage des fichiers de langue.
# PowerShell 5.1 lit un .ps1 sans BOM comme du texte "ANSI" : les accents du francais
# deviendraient illisibles (Ã©). fr.ps1 peut donc contenir des accents a condition
# d'etre en UTF-8 AVEC BOM et sans octet invalide. en.ps1 reste en ASCII pur.

BeforeDiscovery {
    $script:LangDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Lang'
}

BeforeAll {
    $script:LangDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Lang'
    function Test-HasBom([byte[]]$Bytes) {
        $Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF
    }
}

Describe 'Encodage des fichiers de langue' {
    It 'fr.ps1 est en UTF-8 avec BOM' {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:LangDir 'fr.ps1'))
        Test-HasBom $bytes | Should -BeTrue
    }
    It 'fr.ps1 ne contient aucune sequence UTF-8 invalide' {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:LangDir 'fr.ps1'))
        $strict = [System.Text.UTF8Encoding]::new($true, $true)   # leve une exception sur octet invalide
        { $strict.GetString($bytes, 3, $bytes.Length - 3) } | Should -Not -Throw
    }
    It 'fr.ps1 ne contient pas de texte deja abime (double encodage)' {
        $text = [System.IO.File]::ReadAllText((Join-Path $script:LangDir 'fr.ps1'), [System.Text.Encoding]::UTF8)
        $text | Should -Not -Match ([string][char]0x00C3)
    }
    It 'en.ps1 est en ASCII pur' {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:LangDir 'en.ps1'))
        $start = if (Test-HasBom $bytes) { 3 } else { 0 }
        $nonAscii = @($bytes[$start..($bytes.Length - 1)] | Where-Object { $_ -gt 127 })
        $nonAscii.Count | Should -Be 0
    }
}

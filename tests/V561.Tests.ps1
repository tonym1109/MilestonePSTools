# Tests v5.6.1 : rapport HTML (defilement, colonnes, mots de passe masques), format choisi
# dans la fenetre d'export, serveur pre-rempli dans la fenetre de connexion.

BeforeAll {
    $script:SrcPath = (Resolve-Path (Join-Path $PSScriptRoot '..\src')).Path
    . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    . (Join-Path $script:SrcPath 'Core\Settings.ps1')
    . (Join-Path $script:SrcPath 'Core\HtmlReport.ps1')
    function Import-FunctionFromFile {
        param([string]$Path, [string[]]$Name)
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
        $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $Name }, $true) |
            ForEach-Object { $_.Extent.Text }
    }
    foreach ($t in @(Import-FunctionFromFile -Path (Join-Path $script:SrcPath 'Actions\Export-HardwareReport.ps1') -Name 'ConvertTo-InventoryHtml')) {
        . ([scriptblock]::Create($t))
    }
}

Describe 'Rapport HTML v5.6.1' {
    BeforeAll {
        $script:Rows = @(
            [pscustomobject]@{ Nom = 'Cam1'; 'Mot de passe' = 'S3cret<1>'; Note = ('x' * 80) }
            [pscustomobject]@{ Nom = 'Cam2'; 'Mot de passe' = ''; Note = 'court' }
        )
    }
    It 'masque les colonnes sensibles (valeur gardee pour le bouton Afficher)' {
        $t = ConvertTo-ToolkitHtmlTable -Rows $script:Rows -Sensitive @('Mot de passe')
        $t | Should -Match '<span class="pw" data-v="S3cret&lt;1&gt;">'
        $t | Should -Not -Match '>S3cret'
    }
    It 'numerote les colonnes (choix des colonnes) et laisse les textes longs revenir a la ligne' {
        $t = ConvertTo-ToolkitHtmlTable -Rows $script:Rows
        $t | Should -Match '<th class="c0"'
        $t | Should -Match 'class="c2 long"'
    }
    It 'page complete : defilement, colonnes, impression, bouton mots de passe' {
        $html = New-ToolkitHtmlReport -Title 'Inventaire' -Strings $script:T -Sections @(
            [pscustomobject]@{ Title = ''; Rows = $script:Rows; Sensitive = @('Mot de passe') })
        $html | Should -Match '\.tw\{overflow:auto'
        $html | Should -Match 'id="cols"'
        $html | Should -Match 'id="pw"'
        $html | Should -Match 'window\.print\(\)'
        $html | Should -Match ([regex]::Escape($script:T.HR_Columns))
        $html | Should -Not -Match 'id="zoom"'
    }
    It 'sans colonne sensible : pas de bouton mots de passe' {
        $html = New-ToolkitHtmlReport -Title 'X' -Strings $script:T -Sections @([pscustomobject]@{ Title = ''; Rows = @([pscustomobject]@{ A = 1 }) })
        $html | Should -Not -Match 'id="pw"'
    }
    It 'inventaire : mot de passe masque et visionneuse pour les captures' {
        $cols = @([pscustomobject]@{ Name = 'Nom'; Header = 'Nom' },
                  [pscustomobject]@{ Name = 'MotDePasse'; Header = 'Mot de passe' },
                  [pscustomobject]@{ Name = 'Snapshot'; Header = 'Capture' })
        $rows = @([pscustomobject]@{ Nom = 'Cam1'; MotDePasse = 'abc'; __Snap = 'x.jpg' })
        $html = ConvertTo-InventoryHtml -Columns $cols -Rows $rows -Title 'Inventaire' -Strings $script:T `
            -ImageConverter { param($p) if ($p) { 'data:image/jpeg;base64,QUJD' } else { '' } }
        $html | Should -Match 'class="pw" data-v="abc"'
        $html | Should -Match 'id="zoom"'
    }
    It 'en-tetes lisibles dans l''inventaire' {
        $script:T.XL_ServeurRec | Should -Be "Serveur d'enregistrement"
        $script:T.XL_MotDePasse | Should -Be 'Mot de passe'
    }
}

Describe 'Fenetre de connexion : serveur pre-rempli' {
    It 'localhost quand aucun serveur n''est connu' {
        $c = Get-LauncherServerChoice -LastServer '' -Recent @() -Shared @()
        $c.Text | Should -Be 'localhost'
        $c.Items | Should -Be @('localhost')
    }
    It 'serveurs de l''outil puis historique partage, sans doublon' {
        $c = Get-LauncherServerChoice -LastServer '' -Recent @('srvA') -Shared @('SRVA', 'srvB')
        $c.Items | Should -Be @('srvA', 'srvB')
        $c.Text | Should -Be 'srvA'
    }
    It 'le dernier serveur reste prioritaire' {
        (Get-LauncherServerChoice -LastServer 'srvZ' -Recent @('srvA') -Shared @()).Text | Should -Be 'srvZ'
    }
    It 'historique partage : ecrit puis relu, le plus recent en premier' {
        $p = Join-Path $TestDrive 'MT\recent-servers.json'
        Save-SharedServerHistory -Server 'srv1' -Path $p
        Save-SharedServerHistory -Server 'srv2' -Path $p
        Save-SharedServerHistory -Server 'SRV1' -Path $p
        @(Read-SharedServerHistory -Path $p) | Should -Be @('SRV1', 'srv2')
    }
    It 'historique partage abime : liste vide sans erreur' {
        $p = Join-Path $TestDrive 'bad.json'
        Set-Content -LiteralPath $p -Value '{pas du json'
        @(Read-SharedServerHistory -Path $p).Count | Should -Be 0
    }
    It 'adresse retenue apres le dialogue Milestone' {
        ConvertFrom-LoginUri -Uri 'http://srv01/' | Should -Be 'srv01'
        ConvertFrom-LoginUri -Uri 'https://srv01/' | Should -Be 'https://srv01'
        ConvertFrom-LoginUri -Uri 'http://srv01:8080/' | Should -Be 'http://srv01:8080'
        ConvertFrom-LoginUri -Uri ([uri]'http://10.0.0.5') | Should -Be '10.0.0.5'
        ConvertFrom-LoginUri -Uri 'pas une adresse' | Should -Be ''
    }
}

Describe 'Format choisi au lancement de l''export' {
    BeforeAll {
        $script:Xp = Get-Content -Raw -LiteralPath (Join-Path $script:SrcPath 'Actions\Export-HardwareReport.ps1')
        $script:Mw = Get-Content -Raw -LiteralPath (Join-Path $script:SrcPath 'UI\MainWindow.xaml')
    }
    It 'la fenetre des colonnes propose HTML, Excel et CSV' {
        foreach ($n in 'ChkFmtHtml', 'ChkFmtXlsx', 'ChkFmtCsv') { $script:Xp | Should -Match "x:Name=""$n""" }
        $script:Xp | Should -Match 'Formats\s*=\s*\$fmt'
        $script:Xp | Should -Match '\$exportConfig\.Formats'
    }
    It 'la page Exports propose aussi le format' {
        foreach ($n in 'ChkFmtHtml', 'ChkFmtXlsx', 'ChkFmtCsv', 'LblReportFmtHeader') { $script:Mw | Should -Match "x:Name=""$n""" }
    }
    It 'les nouvelles cles existent en anglais' {
        $script:T = $null
        . (Join-Path $script:SrcPath 'Lang\en.ps1')
        foreach ($k in 'RF_Title', 'RF_Header', 'RF_Html', 'RF_Hint', 'RF_NoneChecked', 'HR_Columns', 'HR_ShowPasswords', 'HR_Print') {
            $script:T[$k] | Should -Not -BeNullOrEmpty
        }
        . (Join-Path $script:SrcPath 'Lang\fr.ps1')
    }
}

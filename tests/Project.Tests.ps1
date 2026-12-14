# Tests de coherence de l'ensemble du projet.
# Ils ne lancent pas l'application (il faudrait Windows + un serveur Milestone) mais
# detectent les erreurs les plus courantes AVANT qu'un utilisateur ne les rencontre :
#   - erreur de syntaxe dans un script
#   - texte traduit manquant dans une langue
#   - controle utilise dans le code mais absent de la fenetre XAML
#   - style ou couleur utilise mais absent du theme
# Sous Windows (CI GitHub), les fenetres sont en plus reellement chargees par WPF.

BeforeDiscovery {
    $root = Split-Path -Parent $PSScriptRoot
    $script:ScriptFiles = Get-ChildItem (Join-Path $root 'src'), $root -Filter *.ps1 -File -Recurse |
        Where-Object { $_.FullName -notmatch '[\\/](Dependencies|Output)[\\/]' } |
        ForEach-Object { @{ Path = $_.FullName; Name = $_.FullName.Substring($root.Length + 1) } } |
        Sort-Object { $_.Name } -Unique
    $script:XamlFiles = Get-ChildItem (Join-Path $root 'src/UI') -Filter *.xaml |
        ForEach-Object { @{ Path = $_.FullName; Name = $_.Name } }
    $script:IsWin = [System.Environment]::OSVersion.Platform -eq 'Win32NT'
}

BeforeAll {
    $script:Root = Split-Path -Parent $PSScriptRoot
    $script:Src  = Join-Path $script:Root 'src'

    function Get-LangKeys([string]$File) {
        $script:AppVersion = '0.0.0'
        . $File
        return @($script:T.Keys)
    }
    $script:FrKeys = Get-LangKeys (Join-Path $script:Src 'Lang/fr.ps1')
    $script:EnKeys = Get-LangKeys (Join-Path $script:Src 'Lang/en.ps1')

    $script:AllCode = (Get-ChildItem $script:Src -Filter *.ps1 -Recurse | ForEach-Object {
        Get-Content $_.FullName -Raw }) -join "`n"
}

Describe 'Syntaxe des scripts' {
    It '<Name> ne contient aucune erreur de syntaxe' -ForEach $script:ScriptFiles {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
    }
    It '<Name> est encode en UTF-8 avec BOM s il contient des caracteres non ASCII (PowerShell 5.1)' -ForEach $script:ScriptFiles {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        $nonAscii = @($bytes | Where-Object { $_ -gt 127 }).Count -gt 0
        ($hasBom -or -not $nonAscii) | Should -BeTrue
    }
}

Describe 'Traductions' {
    It 'le francais et l anglais ont exactement les memes cles' {
        $onlyFr = @($script:FrKeys | Where-Object { $_ -notin $script:EnKeys })
        $onlyEn = @($script:EnKeys | Where-Object { $_ -notin $script:FrKeys })
        $onlyFr | Should -BeNullOrEmpty -Because 'ces cles manquent dans en.ps1'
        $onlyEn | Should -BeNullOrEmpty -Because 'ces cles manquent dans fr.ps1'
    }
    It 'chaque cle $script:T.Xxx utilisee dans le code existe' {
        $used = [regex]::Matches($script:AllCode, '\$script:T\.([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value }
        $missing = @($used | Select-Object -Unique | Where-Object { $_ -notin $script:FrKeys })
        $missing | Should -BeNullOrEmpty
    }
    It 'chaque cle citee entre apostrophes (TT_, Act_, MW_, EP_...) existe' {
        $quoted = [regex]::Matches($script:AllCode, "'((?:TT|Act|MW|EP|HS|DB|ST|SF|CN|LN|SC)_[A-Za-z0-9_]+)'") |
            ForEach-Object { $_.Groups[1].Value }
        $missing = @($quoted | Select-Object -Unique | Where-Object { $_ -notin $script:FrKeys })
        $missing | Should -BeNullOrEmpty
    }
    It 'les cles construites dynamiquement existent (statuts, gravites, categories)' {
        $dynamic = @('OK','Warning','Critical' | ForEach-Object { "HS_Status$_" }) +
                   @('Critical','Warning','Info' | ForEach-Object { "HS_Sev$_" }) +
                   @('Camera','License','Retention','Collect' | ForEach-Object { "HS_Cat$_" })
        $missing = @($dynamic | Where-Object { $_ -notin $script:FrKeys })
        $missing | Should -BeNullOrEmpty
    }
    It 'aucune cle n est definie deux fois dans un fichier de langue' {
        foreach ($f in 'fr.ps1', 'en.ps1') {
            $text = Get-Content (Join-Path $script:Src "Lang/$f") -Raw
            $keys = [regex]::Matches($text, '(?m)^\s+([A-Za-z0-9_]+)\s*=') | ForEach-Object { $_.Groups[1].Value }
            $dups = @($keys | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name)
            $dups | Should -BeNullOrEmpty -Because $f
        }
    }
}

Describe 'Fenetres XAML' {
    BeforeAll {
        . (Join-Path $script:Src 'Core/UiHelpers.ps1')
        $themeText = Get-Content (Join-Path $script:Src 'UI/Theme.xaml') -Raw
        $script:ThemeKeys = [regex]::Matches($themeText, 'x:Key="([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
    }

    It '<Name> est un XML valide' -ForEach $script:XamlFiles {
        { [xml](Get-Content $Path -Raw) } | Should -Not -Throw
    }
    It '<Name> : chaque {DynamicResource} existe dans Theme.xaml' -ForEach $script:XamlFiles {
        $text = Get-Content $Path -Raw
        $refs = [regex]::Matches($text, '\{DynamicResource\s+([A-Za-z0-9_]+)\}') | ForEach-Object { $_.Groups[1].Value }
        $missing = @($refs | Select-Object -Unique | Where-Object { $_ -notin $script:ThemeKeys })
        $missing | Should -BeNullOrEmpty
    }
    It 'Accueil : aucun texte nomme ne peut etre coupe net (retour a la ligne ou points de suspension)' {
        [xml]$x = Get-Content (Join-Path $script:Src 'UI/MainWindow.xaml') -Raw
        $nsm = [System.Xml.XmlNamespaceManager]::new($x.NameTable)
        $nsm.AddNamespace('w', 'http://schemas.microsoft.com/winfx/2006/xaml/presentation')
        $nsm.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
        $pageHome = $x.SelectSingleNode("//*[@x:Name='PageHome']", $nsm)
        # Valeurs courtes (chiffres, pastilles) : exemptees
        $exempt = '^(Kpi\dValue|Kpi\dSub|RingPct|RingSub|DbStatusText|TagTile.+)$'
        $bad = @($pageHome.SelectNodes('.//w:TextBlock[@x:Name]', $nsm) | Where-Object {
            $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') -notmatch $exempt -and
            -not $_.GetAttribute('TextWrapping') -and -not $_.GetAttribute('TextTrimming')
        } | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') })
        $bad | Should -BeNullOrEmpty
    }
    It 'App.ps1 : chaque controle $C.Xxx existe dans MainWindow.xaml' {
        $names = Get-XamlControlNames -Xaml (Get-Content (Join-Path $script:Src 'UI/MainWindow.xaml') -Raw)
        $code  = Get-Content (Join-Path $script:Src 'App.ps1') -Raw
        $used  = [regex]::Matches($code, '\$C\.([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value }
        $used += [regex]::Matches($code, "(?:Btn|Txt)\s*=\s*'([A-Za-z0-9_]+)'") | ForEach-Object { $_.Groups[1].Value }
        $missing = @($used | Select-Object -Unique | Where-Object { $_ -notin $names })
        $missing | Should -BeNullOrEmpty
    }
    It 'Show-SettingsWindow : chaque controle $c.Xxx existe dans SettingsWindow.xaml' {
        $names = Get-XamlControlNames -Xaml (Get-Content (Join-Path $script:Src 'UI/SettingsWindow.xaml') -Raw)
        $code  = Get-Content (Join-Path $script:Src 'Core/Show-SettingsWindow.ps1') -Raw
        $used  = [regex]::Matches($code, '\$c\.([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value }
        $missing = @($used | Select-Object -Unique | Where-Object { $_ -cnotin $names })
        $missing | Should -BeNullOrEmpty
    }

    It 'Show-Launcher : chaque controle $c.Xxx / $c[Xxx] existe dans Launcher.xaml' {
        $names = Get-XamlControlNames -Xaml (Get-Content (Join-Path $script:Src 'UI/Launcher.xaml') -Raw)
        $code  = Get-Content (Join-Path $script:Src 'Core/Show-Launcher.ps1') -Raw
        $used  = [regex]::Matches($code, '\$c\.([A-Za-z0-9_]+)') | ForEach-Object { $_.Groups[1].Value }
        $used += [regex]::Matches($code, "'((?:Cbo|Rb|Chk|Btn|Txt|Brd|Panel)[A-Za-z0-9_]*)'") | ForEach-Object { $_.Groups[1].Value }
        $missing = @($used | Select-Object -Unique | Where-Object { $_ -cnotin $names })
        $missing | Should -BeNullOrEmpty
    }
    It 'Show-Launcher : chaque brosse L* utilisee existe dans Theme.xaml' {
        $code = Get-Content (Join-Path $script:Src 'Core/Show-Launcher.ps1') -Raw
        $used = [regex]::Matches($code, "Get-LauncherBrush '([A-Za-z]+)'") | ForEach-Object { $_.Groups[1].Value }
        $missing = @($used | Select-Object -Unique | Where-Object { $_ -notin $script:ThemeKeys })
        $missing | Should -BeNullOrEmpty
    }
    It 'les cles du theme sont uniques (un doublon x:Key fait echouer le chargement WPF)' {
        $dups = @($script:ThemeKeys | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name)
        $dups | Should -BeNullOrEmpty
    }

    Context 'Chargement reel par WPF (Windows uniquement)' -Skip:(-not $script:IsWin) {
        It '<_> se charge avec le theme' -ForEach @('MainWindow', 'SettingsWindow', 'Launcher') {
            $ui = Import-ToolkitWindow -Name $_
            $ui.Window | Should -Not -BeNullOrEmpty
            foreach ($k in $ui.Controls.Keys) { ($null -ne $ui.Controls[$k]) | Should -BeTrue -Because $k }
            $ui.Window.Close()
        }
    }
}

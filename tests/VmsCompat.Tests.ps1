# Tests de la compatibilite entre versions de MilestonePSTools (src/Core/VmsCompat.ps1)
# et des fonctions pures des actions "legeres". Aucune commande Milestone n'est appelee :
# une fausse table de commandes remplace Get-Command.

BeforeAll {
    $src = Join-Path $PSScriptRoot '..\src'
    . (Join-Path $src 'Core\Write-ActivityLog.ps1')
    . (Join-Path $src 'Core\VmsCompat.ps1')
    . (Join-Path $src 'Actions\Get-CameraStatus.ps1')
    . (Join-Path $src 'Actions\Set-CameraGroupByModel.ps1')

    # Fausse commande : nom, type, et parametres (nom -> type)
    function New-FakeCommand([string]$Name, [string]$Type = 'Cmdlet', [hashtable]$Params = @{}) {
        $p = @{}
        foreach ($k in $Params.Keys) { $p[$k] = [pscustomobject]@{ ParameterType = $Params[$k] } }
        [pscustomobject]@{ Name = $Name; CommandType = $Type; Parameters = $p }
    }
    function Set-FakeCommandTable([hashtable]$Table) {
        $script:FakeTable = $Table
        $script:LookupCount = 0
        $script:VmsCompatCommandLookup = { param($Name) $script:LookupCount++; $script:FakeTable[$Name] }
        Reset-VmsCompatCache
    }
}

Describe 'Resolve-VmsCommandName' {
    It 'prefere le nom Vms quand il existe' {
        Set-FakeCommandTable @{
            'Get-VmsLicensedProducts' = (New-FakeCommand 'Get-VmsLicensedProducts' 'Function')
            'Get-LicensedProducts'    = (New-FakeCommand 'Get-LicensedProducts' 'Alias')
        }
        Resolve-VmsCommandName -Candidates 'Get-VmsLicensedProducts', 'Get-LicensedProducts' | Should -Be 'Get-VmsLicensedProducts'
    }
    It 'revient a l ancien nom sur un module ancien' {
        Set-FakeCommandTable @{ 'Get-LicensedProducts' = (New-FakeCommand 'Get-LicensedProducts') }
        Resolve-VmsCommandName -Candidates 'Get-VmsLicensedProducts', 'Get-LicensedProducts' | Should -Be 'Get-LicensedProducts'
    }
    It 'ne retient un alias qu en dernier recours' {
        Set-FakeCommandTable @{
            'Get-A' = (New-FakeCommand 'Get-A' 'Alias')
            'Get-B' = (New-FakeCommand 'Get-B' 'Cmdlet')
        }
        Resolve-VmsCommandName -Candidates 'Get-A', 'Get-B' | Should -Be 'Get-B'
        Reset-VmsCompatCache
        $script:FakeTable.Remove('Get-B')
        Resolve-VmsCommandName -Candidates 'Get-A', 'Get-B' | Should -Be 'Get-A'
    }
    It 'met le resultat en cache' {
        Set-FakeCommandTable @{ 'Get-VmsLicenseDetails' = (New-FakeCommand 'Get-VmsLicenseDetails') }
        Resolve-VmsCommandName -Candidates 'Get-VmsLicenseDetails', 'Get-LicenseDetails' | Out-Null
        $n = $script:LookupCount
        Resolve-VmsCommandName -Candidates 'Get-VmsLicenseDetails', 'Get-LicenseDetails' | Should -Be 'Get-VmsLicenseDetails'
        $script:LookupCount | Should -Be $n
    }
    It 'leve une erreur claire si aucune commande n existe' {
        Set-FakeCommandTable @{}
        { Resolve-VmsCommandName -Candidates 'Get-X', 'Get-Y' } | Should -Throw '*Get-X / Get-Y*'
    }
}

Describe 'Test-VmsCommandParameter' {
    It 'detecte un parametre present ou absent et met en cache' {
        Set-FakeCommandTable @{ 'Get-ItemState' = (New-FakeCommand 'Get-ItemState' -Params @{ CamerasOnly = [switch]; Timeout = [timespan] }) }
        Test-VmsCommandParameter -Command 'Get-ItemState' -Parameter 'Timeout' | Should -BeTrue
        Test-VmsCommandParameter -Command 'Get-ItemState' -Parameter 'Inconnu' | Should -BeFalse
        $n = $script:LookupCount
        Test-VmsCommandParameter -Command 'Get-ItemState' -Parameter 'Timeout' | Should -BeTrue
        $script:LookupCount | Should -Be $n
    }
    It 'renvoie faux sans mettre en cache si la commande est absente' {
        Set-FakeCommandTable @{}
        Test-VmsCommandParameter -Command 'Get-ItemState' -Parameter 'Timeout' | Should -BeFalse
        $script:FakeTable['Get-ItemState'] = New-FakeCommand 'Get-ItemState' -Params @{ Timeout = [timespan] }
        Test-VmsCommandParameter -Command 'Get-ItemState' -Parameter 'Timeout' | Should -BeTrue
    }
}

Describe 'Test-VmsParameterIsArray' {
    It 'reconnait un parametre tableau' {
        Set-FakeCommandTable @{ 'Add-VmsDeviceGroupMember' = (New-FakeCommand 'Add-VmsDeviceGroupMember' -Params @{ DeviceId = [guid[]] }) }
        Test-VmsParameterIsArray -Command 'Add-VmsDeviceGroupMember' -Parameter 'DeviceId' | Should -BeTrue
    }
    It 'refuse un parametre simple ou absent' {
        Set-FakeCommandTable @{ 'Add-VmsDeviceGroupMember' = (New-FakeCommand 'Add-VmsDeviceGroupMember' -Params @{ DeviceId = [guid] }) }
        Test-VmsParameterIsArray -Command 'Add-VmsDeviceGroupMember' -Parameter 'DeviceId' | Should -BeFalse
        Test-VmsParameterIsArray -Command 'Add-VmsDeviceGroupMember' -Parameter 'Autre' | Should -BeFalse
    }
}

Describe 'Get-VmsItemStateParameters' {
    It 'ajoute -Timeout quand le module le supporte' {
        Set-FakeCommandTable @{ 'Get-ItemState' = (New-FakeCommand 'Get-ItemState' -Params @{ CamerasOnly = [switch]; Timeout = [timespan] }) }
        $p = Get-VmsItemStateParameters -CamerasOnly -TimeoutSeconds 30
        $p.CamerasOnly | Should -BeTrue
        $p.Timeout | Should -Be ([timespan]::FromSeconds(30))
    }
    It 'garde l ancien appel sur un module sans -Timeout' {
        Set-FakeCommandTable @{ 'Get-ItemState' = (New-FakeCommand 'Get-ItemState' -Params @{ CamerasOnly = [switch] }) }
        $p = Get-VmsItemStateParameters -CamerasOnly
        $p.ContainsKey('Timeout') | Should -BeFalse
        $p.CamerasOnly | Should -BeTrue
    }
    It 'utilise la constante par defaut' {
        Set-FakeCommandTable @{ 'Get-ItemState' = (New-FakeCommand 'Get-ItemState' -Params @{ Timeout = [timespan] }) }
        (Get-VmsItemStateParameters).Timeout.TotalSeconds | Should -Be $script:VmsItemStateTimeoutSeconds
    }
}

Describe 'Get-VmsEnableFilterAllParameters' {
    It 'demande tout le materiel si -EnableFilter existe (25.2.21+)' {
        Set-FakeCommandTable @{ 'Get-VmsHardware' = (New-FakeCommand 'Get-VmsHardware' -Params @{ EnableFilter = [string]; RecordingServer = [object] }) }
        (Get-VmsEnableFilterAllParameters -Command 'Get-VmsHardware').EnableFilter | Should -Be 'All'
    }
    It 'ne passe rien sur un module ancien' {
        Set-FakeCommandTable @{ 'Get-VmsHardware' = (New-FakeCommand 'Get-VmsHardware' -Params @{ RecordingServer = [object] }) }
        (Get-VmsEnableFilterAllParameters -Command 'Get-VmsHardware').Count | Should -Be 0
    }
}

Describe 'Measure-VmsCall' {
    It 'renvoie la sortie et journalise la duree en DEBUG' {
        Mock Write-ActivityLog {}
        $r = @(Measure-VmsCall 'Test' { 1; 2; 3 })
        $r.Count | Should -Be 3
        Should -Invoke Write-ActivityLog -Times 1 -ParameterFilter { $Level -eq 'DEBUG' -and $Message -like 'Duree / Test*' }
    }
    It 'journalise meme en cas d erreur et laisse remonter l exception' {
        Mock Write-ActivityLog {}
        { Measure-VmsCall 'Echec' { throw 'boom' } } | Should -Throw 'boom'
        Should -Invoke Write-ActivityLog -Times 1
    }
    It 'voit les variables de l appelant' {
        Mock Write-ActivityLog {}
        $Label = 'appelant'
        Measure-VmsCall 'X' { $Label } | Should -Be 'appelant'
    }
}

Describe 'ConvertTo-CameraModelList' {
    It 'associe le modele du materiel parent et garde Id, Name, Model' {
        $hw = @(
            [pscustomobject]@{ Path = 'Hardware[h1]'; Model = 'AXIS P1375' },
            [pscustomobject]@{ Path = 'Hardware[h2]'; Model = 'Bosch X' }
        )
        $cams = @(
            [pscustomobject]@{ Id = 'c1'; Name = 'Quai'; ParentItemPath = 'Hardware[h1]' },
            [pscustomobject]@{ Id = 'c2'; Name = 'Hall'; ParentItemPath = 'Hardware[h2]' },
            [pscustomobject]@{ Id = 'c3'; Name = 'Orphelin'; ParentItemPath = 'Hardware[h9]' }
        )
        $r = @(ConvertTo-CameraModelList -Cameras $cams -Hardware $hw)
        $r.Count | Should -Be 3
        ($r | Where-Object Id -eq 'c1').Model | Should -Be 'AXIS P1375'
        ($r | Where-Object Id -eq 'c2').Name | Should -Be 'Hall'
        ($r | Where-Object Id -eq 'c3').Model | Should -Be ''
        @($r[0].PSObject.Properties.Name) | Should -Be @('Id', 'Name', 'Model')
    }
    It 'renvoie une liste vide sans camera' {
        @(ConvertTo-CameraModelList -Cameras @() -Hardware @()).Count | Should -Be 0
    }
}

Describe 'Get-CameraStatusName' {
    It 'utilise le nom natif quand il est present' {
        Get-CameraStatusName -State ([pscustomobject]@{ Name = 'Quai'; FQID = [pscustomobject]@{ ObjectId = 'g1' } }) | Should -Be 'Quai'
    }
    It 'revient a l identifiant si le nom est indisponible ou absent' {
        Get-CameraStatusName -State ([pscustomobject]@{ Name = 'Not available'; FQID = [pscustomobject]@{ ObjectId = 'g1' } }) | Should -Be 'g1'
        Get-CameraStatusName -State ([pscustomobject]@{ FQID = [pscustomobject]@{ ObjectId = 'g2' } }) | Should -Be 'g2'
    }
}

Describe 'Test-ProgressDue' {
    It 'signale tout quand il y a peu d elements' {
        @(1..50 | Where-Object { Test-ProgressDue -Current $_ -Total 50 }).Count | Should -Be 50
    }
    It 'limite le nombre de mises a jour avec des milliers de cameras' {
        $n = @(1..5000 | Where-Object { Test-ProgressDue -Current $_ -Total 5000 }).Count
        $n | Should -BeLessOrEqual 202
        Test-ProgressDue -Current 1 -Total 5000 | Should -BeTrue
        Test-ProgressDue -Current 5000 -Total 5000 | Should -BeTrue
    }
}

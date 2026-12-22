BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-Item -ItemType Directory -Force -Path $script:Collectors | Out-Null
    Copy-Item -LiteralPath (Join-Path $script:RealCollectors '_common.ps1') -Destination $script:Collectors
    # Recolector que pregunta a "AWS" (simulado) y escribe con que credenciales entro.
    Set-Content -LiteralPath (Join-Path $script:Collectors 'account-probe.ps1') -Encoding ASCII -Value @'
param([hashtable]$Parameters = @{}, [string]$OutputDirectory, [datetime]$Now = (Get-Date), [scriptblock]$AwsInvoker, [switch]$Describe)
if ($Describe) { return [pscustomobject]@{ Name = 'account-probe'; Version = '1.0.0'; RequiredPermissions = @('ec2:DescribeKeyPairs') } }
. (Join-Path $PSScriptRoot '_common.ps1')
$r = Invoke-CollectorAws -Invoker $AwsInvoker -Service 'ec2' -Operation 'describe-key-pairs' -Region 'us-east-1' -AwsProfile $Parameters['awsProfile']
[IO.File]::WriteAllText((Join-Path $OutputDirectory 'who.txt'), ('key=' + $r.KeyPairs[0].KeyName + ' account=' + $Parameters['accountId']))
[pscustomobject]@{ Summary = 'probe'; Findings = 0; FindingItems = @(); Metrics = @{ coveragePct = 100 } }
'@
    $script:Fake = {
        param($Service, $Operation, $Arguments, $Region, $AwsProfile)
        $script:Calls += , @($Service, $Operation, $Arguments, $AwsProfile)
        if ($Service -eq 'sts' -and $Operation -eq 'assume-role') {
            $acct = ($Arguments['role-arn'] -split ':')[4]
            return [pscustomobject]@{ Credentials = [pscustomobject]@{ AccessKeyId = "FAKEKEY-$acct"; SecretAccessKey = 'secret'; SessionToken = 'token' } }
        }
        if ($Service -eq 'ec2') { return [pscustomobject]@{ KeyPairs = @([pscustomobject]@{ KeyName = $env:AWS_ACCESS_KEY_ID }) } }
        throw "sin respuesta para $Service/$Operation"
    }
    function New-AccountCalendar {
        param([string]$Name, $Accounts = 'all', [hashtable]$Settings = @{})
        $cal = Join-Path $script:Dir ($Name + '.json')
        $s = @{ collectorsPath = $script:Collectors; accountsFile = ($Name + '-accounts.json'); assumeRole = @{ roleName = 'EvidenceReader'; externalIdEnv = 'CEE_TEST_EXTERNAL_ID' } }
        foreach ($k in $Settings.Keys) { $s[$k] = $Settings[$k] }
        $ctl = @{ id = 'ACC-1'; name = 'sonda'; frequency = 'mensual'; day = 1; collector = 'account-probe'; accounts = $Accounts
            verdict = @{ rules = @(@{ type = 'maxFindings'; value = 0 }) } }
        [IO.File]::WriteAllText($cal, (@{ settings = $s; controls = @($ctl) } | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
        return $cal
    }
    $script:OrgResponse = [pscustomobject]@{ Accounts = @(
            [pscustomobject]@{ Id = '222222222222'; Name = 'acme-prod'; Status = 'ACTIVE' }
            [pscustomobject]@{ Id = '111111111111'; Name = 'acme-management'; Status = 'ACTIVE' }
            [pscustomobject]@{ Id = '333333333333'; Name = 'acme-old'; Status = 'SUSPENDED' }
            [pscustomobject]@{ Id = '444444444444'; Name = 'acme-sandbox-ana'; Status = 'ACTIVE' }
        ) }
    $script:OrgInvoker = { param($Service, $Operation, $Arguments, $Region, $AwsProfile) if ("$Service/$Operation" -ne 'organizations/list-accounts') { throw 'operacion inesperada' }; $script:OrgResponse }
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Descubrimiento de cuentas (AWS Organizations)' {
    It 'escribe solo las cuentas ACTIVE ordenadas, con filtros por id y por nombre' {
        $out = Join-Path $script:Dir 'accounts.json'
        $r = @(Sync-EvidenceAccount -OutFile $out -AwsInvoker $script:OrgInvoker -ExcludeNamePattern 'acme-sandbox-*')
        $r.id | Should -Be @('111111111111', '222222222222')
        $j = [IO.File]::ReadAllText($out) | ConvertFrom-Json
        $j.source | Should -Be 'organizations:ListAccounts'
        @($j.accounts).Count | Should -Be 2
        @(Sync-EvidenceAccount -OutFile $out -AwsInvoker $script:OrgInvoker -Exclude '111111111111' -ExcludeNamePattern 'acme-sandbox-*').id | Should -Be @('222222222222')
        @(Sync-EvidenceAccount -OutFile $out -AwsInvoker $script:OrgInvoker -Include '444444444444').id | Should -Be @('444444444444')
    }
    It 'usa settings.accountsFile del calendario cuando no se indica -OutFile' {
        $cal = New-AccountCalendar -Name 'sync'
        Sync-EvidenceAccount -CalendarPath $cal -AwsInvoker $script:OrgInvoker | Out-Null
        Test-Path (Join-Path $script:Dir 'sync-accounts.json') | Should -BeTrue
    }
    It 'sin acceso a AWS (CEE_NO_AWS=1) la llamada real a Organizations esta bloqueada' {
        { Sync-EvidenceAccount -OutFile (Join-Path $script:Dir 'x.json') } | Should -Throw '*deshabilitadas*'
    }
}

Describe 'Calendario multi-cuenta' {
    It 'accounts = all se expande a un control por cuenta' {
        $cal = New-AccountCalendar -Name 'expand'
        Sync-EvidenceAccount -CalendarPath $cal -AwsInvoker $script:OrgInvoker -ExcludeNamePattern 'acme-sandbox-*' | Out-Null
        $c = Get-EvidenceCalendar -Path $cal
        $c.Controls.Count | Should -Be 2
        $c.Controls.Id | Should -Be @('ACC-1.111111111111', 'ACC-1.222222222222')
        $c.Controls[0].BaseId | Should -Be 'ACC-1'
        $c.Controls[0].AccountId | Should -Be '111111111111'
        $c.Controls[0].Name | Should -Be 'sonda [acme-management]'
        $c.Controls[1].Parameters['accountId'] | Should -Be '222222222222'
    }
    It 'acepta una lista explicita de cuentas y valida el formato' {
        $c = Get-EvidenceCalendar -Path (New-AccountCalendar -Name 'lista' -Accounts @('123456789012'))
        $c.Controls.Id | Should -Be @('ACC-1.123456789012')
        { Get-EvidenceCalendar -Path (New-AccountCalendar -Name 'mala' -Accounts @('12345')) } | Should -Throw '*12 dígitos*'
    }
    It 'accounts = all sin archivo de cuentas da un error claro' {
        { Get-EvidenceCalendar -Path (New-AccountCalendar -Name 'sinarchivo') } | Should -Throw '*Sync-EvidenceAccount*'
    }
    It 'config.psd1 junto al calendario pisa settings y se puede ignorar de git' {
        $cal = New-AccountCalendar -Name 'conpsd1' -Accounts @('123456789012')
        Set-Content -LiteralPath (Join-Path $script:Dir 'config.psd1') -Encoding UTF8 -Value "@{ organization = 'Acme Corp'; assumeRole = @{ roleName = 'OtroRol' } }"
        try {
            $c = Get-EvidenceCalendar -Path $cal
            $c.Settings['organization'] | Should -Be 'Acme Corp'
            $c.Settings['assumeRole']['roleName'] | Should -Be 'OtroRol'
        } finally { Remove-Item -LiteralPath (Join-Path $script:Dir 'config.psd1') -Force }
        (Get-Content -LiteralPath (Join-Path $script:RepoRoot '.gitignore') -Raw) | Should -Match '(?m)^/config\.psd1$'
    }
    It 'config.example.psd1 es valido, ficticio y trae lo necesario' {
        $c = Import-PowerShellDataFile -LiteralPath (Join-Path $script:RepoRoot 'config.example.psd1')
        $c.organization | Should -Be 'Acme Corp'
        $c.assumeRole.roleName | Should -Be 'EvidenceReader'
        $c.assumeRole.externalIdEnv | Should -Not -BeNullOrEmpty
        $c.timestamp.enabled | Should -BeFalse
        $c.s3Lock.enabled | Should -BeFalse
    }
}

Describe 'assume-role por cuenta' {
    BeforeEach { $script:Calls = @(); $env:CEE_TEST_EXTERNAL_ID = 'externo-0123456789abcdef' }
    AfterEach { Remove-Item Env:CEE_TEST_EXTERNAL_ID -ErrorAction SilentlyContinue }

    It 'asume el rol en cada cuenta con el ExternalId y corre el recolector con esas credenciales' {
        $cal = New-AccountCalendar -Name 'e2e'
        Sync-EvidenceAccount -CalendarPath $cal -AwsInvoker $script:OrgInvoker -ExcludeNamePattern 'acme-sandbox-*' | Out-Null
        $root = Join-Path $script:Dir 'e2e-root'
        $res = @(Invoke-EvidenceRun -CalendarPath $cal -Root $root -Date ([datetime]'2026-10-01') -AwsInvoker $script:Fake)
        @($res | Where-Object Result -eq 'OK').Count | Should -Be 2
        $assumes = @($script:Calls | Where-Object { $_[1] -eq 'assume-role' })
        $assumes.Count | Should -Be 2
        $assumes[0][2]['role-arn'] | Should -Be 'arn:aws:iam::111111111111:role/EvidenceReader'
        $assumes[0][2]['external-id'] | Should -Be 'externo-0123456789abcdef'
        $who = Get-Content -LiteralPath (Join-Path $root 'evidence/ACC-1.222222222222/2026-10-01/who.txt') -Raw
        $who | Should -Be 'key=FAKEKEY-222222222222 account=222222222222'
        # una evidencia por cuenta, con su cuenta en el manifiesto y la cadena intacta
        $m = [IO.File]::ReadAllText((Join-Path $root 'evidence/ACC-1.111111111111/2026-10-01/manifest.json')) | ConvertFrom-Json
        $m.accountId | Should -Be '111111111111'
        $m.baseControlId | Should -Be 'ACC-1'
        (Test-EvidenceChain -Root $root).Status | Should -Be 'Valid'
        (Get-EvidenceVerdict -CalendarPath $cal -Root $root -Date ([datetime]'2026-10-01')).Status | Should -Be @('Cumple', 'Cumple')
    }
    It 'las credenciales temporales no quedan en el entorno del proceso' {
        $env:AWS_ACCESS_KEY_ID | Should -BeNullOrEmpty
        $env:AWS_SESSION_TOKEN | Should -BeNullOrEmpty
    }
    It 'sin ExternalId el control queda FAILED con un mensaje claro (y no llama a AWS)' {
        Remove-Item Env:CEE_TEST_EXTERNAL_ID -ErrorAction SilentlyContinue
        $cal = New-AccountCalendar -Name 'sinext' -Accounts @('123456789012')
        $root = Join-Path $script:Dir 'sinext-root'
        $res = @(Invoke-EvidenceRun -CalendarPath $cal -Root $root -Date ([datetime]'2026-10-01') -AwsInvoker $script:Fake)
        $res[0].Result | Should -Be 'FAILED'
        $res[0].Error | Should -BeLike '*ExternalId*'
        @($script:Calls).Count | Should -Be 0
    }
    It 'un control sin cuentas sigue usando las credenciales actuales (sin assume-role)' {
        $cal = Join-Path $script:Dir 'solo.json'
        New-TestCalendar -Path $cal -CollectorsPath $script:Collectors -Controls @(@{ id = 'S-1'; name = 'solo'; frequency = 'mensual'; day = 1; collector = 'account-probe' })
        $env:AWS_ACCESS_KEY_ID = 'FAKEKEY-actual'
        try { Invoke-EvidenceRun -CalendarPath $cal -Root (Join-Path $script:Dir 'solo-root') -Date ([datetime]'2026-10-01') -AwsInvoker $script:Fake | Out-Null }
        finally { Remove-Item Env:AWS_ACCESS_KEY_ID }
        @($script:Calls | Where-Object { $_[1] -eq 'assume-role' }).Count | Should -Be 0
        (Get-Content -LiteralPath (Join-Path $script:Dir 'solo-root/evidence/S-1/2026-10-01/who.txt') -Raw) | Should -Be 'key=FAKEKEY-actual account='
    }
}

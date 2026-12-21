BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Now = ([datetime]'2026-10-02T12:00:00Z').ToUniversalTime()
    function Get-Out { param([string]$Name) $d = Join-Path $script:Dir ($Name + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6)); New-Item -ItemType Directory -Force -Path $d | Out-Null; return $d }
    function Get-CsvRows { param([string]$Path) return @(Import-Csv -LiteralPath $Path) }
    function ConvertTo-B64 { param([string]$Text) return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Text)) }
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Collector plugin interface' {
    It '<Name> describes itself (-Describe) without needing AWS' -ForEach @(
        @{ Name = 'iam-unused-credentials' }
        @{ Name = 'backup-verification' }
        @{ Name = 'ec2-keypairs-inventory' }
    ) {
        $d = & (Join-Path $script:RealCollectors ($Name + '.ps1')) -Describe
        $d.Name | Should -Be $Name
        $d.Version | Should -Match '^\d+\.\d+\.\d+$'
        @($d.RequiredPermissions).Count | Should -BeGreaterThan 0
    }
}

Describe 'AWS layer is read-only and can be blocked' {
    BeforeAll { . (Join-Path $script:RealCollectors '_common.ps1') }

    It 'allows <Op>: <Expected>' -ForEach @(
        @{ Op = 'describe-instances'; Expected = $true }
        @{ Op = 'list-backup-jobs'; Expected = $true }
        @{ Op = 'get-credential-report'; Expected = $true }
        @{ Op = 'generate-credential-report'; Expected = $true }
        @{ Op = 'terminate-instances'; Expected = $false }
        @{ Op = 'delete-user'; Expected = $false }
        @{ Op = 'put-bucket-policy'; Expected = $false }
        @{ Op = 'describe-instances; rm'; Expected = $false }
    ) {
        Test-AwsReadOnlyOperation -Operation $Op | Should -Be $Expected
    }

    It 'refuses a write operation even through a custom invoker' {
        $calls = New-Object System.Collections.ArrayList
        $fake = New-FakeAws -Responses @{} -Calls $calls
        { Invoke-CollectorAws -Invoker $fake -Service 'ec2' -Operation 'terminate-instances' } | Should -Throw '*not read-only*'
        $calls.Count | Should -Be 0
    }

    It 'the default CLI layer is blocked while CEE_NO_AWS=1' {
        $env:CEE_NO_AWS | Should -Be '1'
        { Invoke-EvidenceAwsCli -Service 'iam' -Operation 'get-credential-report' } | Should -Throw '*disabled*'
    }

    It 'the isolated environment has no AWS profile variables' {
        $env:AWS_PROFILE | Should -BeNullOrEmpty
        $env:AWS_DEFAULT_PROFILE | Should -BeNullOrEmpty
    }

    It 'converts ISO strings, DateTime and epoch numbers to UTC' {
        (ConvertTo-CollectorDate '2026-10-01T10:00:00.000000-06:00').ToString('o') | Should -BeLike '2026-10-01T16:00:00*'
        (ConvertTo-CollectorDate ([datetime]'2026-10-01T10:00:00Z')).Hour | Should -Be 10
        (ConvertTo-CollectorDate 1790000000).Year | Should -Be 2026
        ConvertTo-CollectorDate 'N/A' | Should -BeNullOrEmpty
        ConvertTo-CollectorDate 'no_information' | Should -BeNullOrEmpty
    }
}

Describe 'Collector iam-unused-credentials (simulated credential report)' {
    BeforeAll {
        $d = { param([int]$ago) $script:Now.AddDays(-$ago).ToString('yyyy-MM-ddTHH:mm:ssZ') }
        $hdr = 'user,arn,user_creation_time,password_enabled,password_last_used,password_last_changed,access_key_1_active,access_key_1_last_rotated,access_key_1_last_used_date,access_key_2_active,access_key_2_last_rotated,access_key_2_last_used_date'
        $rows = @(
            $hdr
            "<root_account>,root,$(& $d 900),not_supported,$(& $d 400),not_supported,false,N/A,N/A,false,N/A,N/A"
            "alice,a,$(& $d 500),true,$(& $d 200),$(& $d 300),true,$(& $d 100),$(& $d 10),false,N/A,N/A"
            "bob,b,$(& $d 300),false,N/A,N/A,true,$(& $d 250),N/A,false,N/A,N/A"
            "carol,c,$(& $d 20),true,N/A,$(& $d 20),false,N/A,N/A,false,N/A,N/A"
            "dave,d,$(& $d 700),false,N/A,N/A,true,$(& $d 600),$(& $d 5),true,$(& $d 400),$(& $d 120)"
            "erin,e,$(& $d 40),true,$(& $d 91),$(& $d 40),false,N/A,N/A,false,N/A,N/A"
        )
        $script:Csv = ($rows -join "`n") + "`n"
        $script:Calls = New-Object System.Collections.ArrayList
        $script:Aws = New-FakeAws -Calls $script:Calls -Responses @{
            'iam/generate-credential-report' = '{ "State": "COMPLETE" }'
            'iam/get-credential-report'      = ('{ "Content": "' + (ConvertTo-B64 $script:Csv) + '", "ReportFormat": "text/csv" }')
        }
        $script:Out = Get-Out 'iam'
        $script:Res = & (Join-Path $script:RealCollectors 'iam-unused-credentials.ps1') -Parameters @{ maxAgeDays = 90 } -OutputDirectory $script:Out -Now $script:Now -AwsInvoker $script:Aws
        $script:Rows = Get-CsvRows (Join-Path $script:Out 'iam-unused-credentials.csv')
    }

    It 'finds exactly the credentials unused for more than N days' {
        $keys = $script:Rows | ForEach-Object { '{0}:{1}' -f $_.User, $_.Credential }
        ($keys | Sort-Object) | Should -Be @('alice:console-password', 'bob:access-key-1', 'dave:access-key-2', 'erin:console-password')
        $script:Res.Findings | Should -Be 4
    }

    It 'measures never-used credentials from creation or rotation, and skips young ones and the root account' {
        $bob = $script:Rows | Where-Object User -eq 'bob'
        $bob.LastUsed | Should -Be 'never'
        $bob.Reason | Should -Match 'never used'
        $script:Rows.User | Should -Not -Contain 'carol'
        $script:Rows.User | Should -Not -Contain '<root_account>'
    }

    It 'uses only read-only AWS operations and writes the raw report as evidence' {
        ($script:Calls | ForEach-Object Operation | Sort-Object -Unique) | Should -Be @('generate-credential-report', 'get-credential-report')
        Test-Path (Join-Path $script:Out 'credential-report.raw.csv') | Should -BeTrue
        Test-Path (Join-Path $script:Out 'summary.md') | Should -BeTrue
        $script:Res.Summary | Should -Match '4 unused credential'
    }

    It 'can include the root account' {
        $o = Get-Out 'iam-root'
        [void](& (Join-Path $script:RealCollectors 'iam-unused-credentials.ps1') -Parameters @{ maxAgeDays = 90; includeRoot = $true } -OutputDirectory $o -Now $script:Now -AwsInvoker $script:Aws)
        # root has no password/keys enabled in the simulated report, so nothing changes, but it is reviewed
        (Get-Content -LiteralPath (Join-Path $o 'summary.md') -Raw) | Should -Match 'Users reviewed: 6'
    }
}

Describe 'Collector backup-verification (simulated AWS Backup)' {
    BeforeAll {
        $iso = { param([double]$hoursAgo) $script:Now.AddHours(-$hoursAgo).ToString('yyyy-MM-ddTHH:mm:ssZ') }
        $script:Calls = New-Object System.Collections.ArrayList
        $protected = '{ "ProtectedResources": [' +
        '{ "ResourceArn": "res/volume/vol-fresh", "ResourceType": "EBS", "LastBackupTime": "' + (& $iso 10) + '" },' +
        '{ "ResourceArn": "res/db/orders-db", "ResourceType": "RDS", "LastBackupTime": "' + (& $iso 100) + '" },' +
        '{ "ResourceArn": "res/table/audit", "ResourceType": "DynamoDB" }' +
        '] }'
        $jobs = '{ "BackupJobs": [' +
        '{ "BackupJobId": "job-1", "ResourceArn": "res/db/orders-db", "ResourceType": "RDS", "State": "FAILED", "StatusMessage": "Access denied | retry", "CreationDate": "2026-09-14T03:00:00Z", "BackupVaultName": "main" },' +
        '{ "BackupJobId": "job-2", "ResourceArn": "res/volume/vol-fresh", "ResourceType": "EBS", "State": "FAILED", "StatusMessage": "Timeout", "CreationDate": 1790000000, "BackupVaultName": "main" }' +
        '] }'
        $script:Aws = New-FakeAws -Calls $script:Calls -Responses @{ 'backup/list-protected-resources' = $protected; 'backup/list-backup-jobs' = $jobs }
        $script:Out = Get-Out 'backup'
        $script:Res = & (Join-Path $script:RealCollectors 'backup-verification.ps1') -Parameters @{ month = 'previous'; maxAgeHours = 48 } -OutputDirectory $script:Out -Now $script:Now -AwsInvoker $script:Aws
        $script:Points = Get-CsvRows (Join-Path $script:Out 'backup-last-recovery-points.csv')
        $script:Failed = Get-CsvRows (Join-Path $script:Out 'backup-failed-jobs.csv')
    }

    It 'classifies the latest recovery point of each resource' {
        ($script:Points | Where-Object Resource -eq 'vol-fresh').Status | Should -Be 'OK'
        ($script:Points | Where-Object Resource -eq 'orders-db').Status | Should -Be 'STALE'
        ($script:Points | Where-Object Resource -eq 'audit').Status | Should -Be 'NO_BACKUP'
        [double]($script:Points | Where-Object Resource -eq 'orders-db').AgeHours | Should -Be 100
    }

    It 'asks only for FAILED jobs inside the previous month window' {
        $call = $script:Calls | Where-Object Operation -eq 'list-backup-jobs'
        $call.Arguments['by-state'] | Should -Be 'FAILED'
        $call.Arguments['by-created-after'] | Should -Be '2026-09-01T00:00:00Z'
        $call.Arguments['by-created-before'] | Should -Be '2026-10-01T00:00:00Z'
    }

    It 'records the failed jobs and counts the findings' {
        $script:Failed.Count | Should -Be 2
        ($script:Failed | Where-Object JobId -eq 'job-1').Message | Should -Be 'Access denied | retry'
        $script:Res.Findings | Should -Be 4
        $script:Res.Summary | Should -Match '2 failed job'
        (Get-Content -LiteralPath (Join-Path $script:Out 'summary.md') -Raw) | Should -Match 'Access denied \\\| retry'
    }

    It 'uses only read-only operations' {
        ($script:Calls | ForEach-Object Operation | Sort-Object -Unique) | Should -Be @('list-backup-jobs', 'list-protected-resources')
    }

    It 'rejects an invalid month parameter' {
        { & (Join-Path $script:RealCollectors 'backup-verification.ps1') -Parameters @{ month = 'someday' } -OutputDirectory (Get-Out 'bad') -Now $script:Now -AwsInvoker $script:Aws } | Should -Throw '*Invalid*month*'
    }

    It 'writes headers even when there is nothing to report' {
        $empty = New-FakeAws -Calls (New-Object System.Collections.ArrayList) -Responses @{ 'backup/list-protected-resources' = '{ "ProtectedResources": [] }'; 'backup/list-backup-jobs' = '{ "BackupJobs": [] }' }
        $o = Get-Out 'backup-empty'
        $r = & (Join-Path $script:RealCollectors 'backup-verification.ps1') -Parameters @{} -OutputDirectory $o -Now $script:Now -AwsInvoker $empty
        $r.Findings | Should -Be 0
        (Get-Content -LiteralPath (Join-Path $o 'backup-failed-jobs.csv') -TotalCount 1) | Should -Match 'JobId'
    }
}

Describe 'Collector ec2-keypairs-inventory (simulated EC2)' {
    BeforeAll {
        $script:Calls = New-Object System.Collections.ArrayList
        $kp1 = '{ "KeyPairs": [' +
        '{ "KeyName": "old-in-use", "KeyPairId": "key-1", "KeyType": "rsa", "CreateTime": "2024-01-10T00:00:00Z" },' +
        '{ "KeyName": "old-unused", "KeyPairId": "key-2", "KeyType": "rsa", "CreateTime": "2023-05-01T00:00:00Z" },' +
        '{ "KeyName": "new-key", "KeyPairId": "key-3", "KeyType": "ed25519", "CreateTime": "2026-08-01T00:00:00Z" },' +
        '{ "KeyName": "no-date", "KeyPairId": "key-4" }' +
        '] }'
        $inst1 = '{ "Reservations": [ { "Instances": [ { "InstanceId": "i-1", "KeyName": "old-in-use" }, { "InstanceId": "i-2", "KeyName": "old-in-use" }, { "InstanceId": "i-3", "KeyName": "new-key" }, { "InstanceId": "i-4" } ] } ] }'
        $script:Aws = New-FakeAws -Calls $script:Calls -Responses @{
            'ec2/describe-key-pairs/region-a'  = $kp1
            'ec2/describe-instances/region-a'  = $inst1
            'ec2/describe-key-pairs/region-b'  = { throw 'UnauthorizedOperation' }
            'ec2/describe-instances/region-b'  = '{ "Reservations": [] }'
        }
        $script:Out = Get-Out 'keys'
        $script:Res = & (Join-Path $script:RealCollectors 'ec2-keypairs-inventory.ps1') -Parameters @{ regions = @('region-a', 'region-b'); maxAgeDays = 365 } -OutputDirectory $script:Out -Now $script:Now -AwsInvoker $script:Aws
        $script:Rows = Get-CsvRows (Join-Path $script:Out 'ec2-keypairs.csv')
    }

    It 'flags old keys in use (ROTATE) and old keys nobody uses (ORPHAN_CANDIDATE)' {
        ($script:Rows | Where-Object KeyName -eq 'old-in-use').Status | Should -Be 'ROTATE'
        ($script:Rows | Where-Object KeyName -eq 'old-in-use').InstancesUsing | Should -Be '2'
        ($script:Rows | Where-Object KeyName -eq 'old-unused').Status | Should -Be 'ORPHAN_CANDIDATE'
        ($script:Rows | Where-Object KeyName -eq 'new-key').Status | Should -Be 'OK'
        ($script:Rows | Where-Object KeyName -eq 'no-date').Status | Should -Be 'UNKNOWN_AGE'
    }

    It 'keeps going when one region fails and records the error' {
        $e = $script:Rows | Where-Object Status -eq 'ERROR'
        $e.Region | Should -Be 'region-b'
        $e.Detail | Should -Match 'UnauthorizedOperation'
        $script:Res.Findings | Should -Be 3
        $script:Res.Summary | Should -Match '1 region error'
    }

    It 'fails when every region fails' {
        $bad = New-FakeAws -Calls (New-Object System.Collections.ArrayList) -Responses @{ 'ec2/describe-key-pairs' = { throw 'boom' } }
        { & (Join-Path $script:RealCollectors 'ec2-keypairs-inventory.ps1') -Parameters @{ regions = @('x') } -OutputDirectory (Get-Out 'keys-bad') -Now $script:Now -AwsInvoker $bad } | Should -Throw '*Every region failed*'
    }

    It 'uses only read-only operations' {
        ($script:Calls | ForEach-Object Operation | Sort-Object -Unique) | Should -Be @('describe-instances', 'describe-key-pairs')
    }
}

Describe 'Real collectors through the engine (no AWS)' {
    It 'Invoke-EvidenceRun seals the output of a real collector fed by a fake AWS layer' {
        $calls = New-Object System.Collections.ArrayList
        $aws = New-FakeAws -Calls $calls -Responses @{
            'ec2/describe-key-pairs'  = '{ "KeyPairs": [ { "KeyName": "k", "KeyPairId": "key-9", "CreateTime": "2020-01-01T00:00:00Z" } ] }'
            'ec2/describe-instances'  = '{ "Reservations": [] }'
        }
        $cal = Join-Path $script:Dir 'real.json'
        New-TestCalendar -Path $cal -CollectorsPath $script:RealCollectors -Controls @(
            @{ id = 'CTRL-K'; name = 'Keys'; frequency = 'mensual'; day = 1; collector = 'ec2-keypairs-inventory'; parameters = @{ regions = @('region-a') } }
        )
        $root = Join-Path $script:Dir 'real-root'
        $r = @(Invoke-EvidenceRun -CalendarPath $cal -Root $root -Date ([datetime]'2026-10-01') -AwsInvoker $aws)
        $r[0].Result | Should -Be 'OK'
        (@(Test-EvidenceIntegrity -Root $root)[0]).Status | Should -Be 'Valid'
        $m = Get-Content -LiteralPath (Join-Path $root 'evidence/CTRL-K/2026-10-01/manifest.json') -Raw | ConvertFrom-Json
        $m.collector.name | Should -Be 'ec2-keypairs-inventory'
        $m.findings | Should -Be 1
    }
}

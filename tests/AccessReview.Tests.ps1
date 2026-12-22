BeforeDiscovery { $script:IsWin = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) }
BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:ExampleConfig = Join-Path $script:RepoRoot 'access-review.example.json'
    $script:ExampleInputs = Join-Path $script:RepoRoot 'examples/access-review/inputs'
    $script:ExamplePrevious = Join-Path $script:RepoRoot 'examples/access-review/previous-findings-2026-Q4.csv'
    $script:IsWin = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)

    # A small folder of exports. Every file name is deliberately meaningless: detection is by columns.
    function New-ArInputs {
        param([string]$Name, [hashtable]$Files)
        $d = Join-Path $script:Dir ($Name + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
        New-Item -ItemType Directory -Force -Path $d | Out-Null
        foreach ($k in $Files.Keys) { [IO.File]::WriteAllText((Join-Path $d $k), ($Files[$k].Trim() + "`n"), (New-Object System.Text.UTF8Encoding($false))) }
        return $d
    }
    function New-ArConfigFile {
        param([string]$Name = 'cfg', [scriptblock]$Edit)
        $cfg = Get-Content -LiteralPath $script:ExampleConfig -Raw | ConvertFrom-Json
        if ($Edit) { & $Edit $cfg }
        $p = Join-Path $script:Dir ($Name + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) + '.json')
        [IO.File]::WriteAllText($p, ($cfg | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))
        return $p
    }
    function Get-Rules { param($Findings) return @($Findings | ForEach-Object { $_.Rule + '/' + $_.System }) }
    function Get-Sha { param([string]$Path) return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }

    $script:Registry = @'
person,status,access
Alice Example,active,"Directory: Admin; Code: Member"
Bob Builder,active,"Directory: User; Code: Owner"
Frank Former,terminated,"Directory: User; Code: Member"
'@
    $script:Directory = @'
upn,display_name,mfa_status,blocked,admin_role,last_sign_in,type,owner
alice.example@example.com,Alice Example,enabled,false,Global administrator,2027-02-14,user,
bob.builder@example.com,Bob Builder,enabled,false,,2027-02-10,user,
frank.former@example.com,Frank Former,enabled,false,,2027-02-10,user,
'@
    $script:Code = @'
login,name,role,tfa_enabled
aliceex,Alice Example,Member,true
bobbuilds,Bob Builder,Owner,true
'@
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Access review: calendar' {
    It 'cycles of 2027 start on the first Monday of Feb/May/Aug/Nov and are due 10 business days later' {
        $c = @(Get-AccessReviewCalendar -ConfigPath $script:ExampleConfig -Year 2027)
        $c.Count | Should -Be 4
        ($c | ForEach-Object { $_.Start.ToString('yyyy-MM-dd') }) | Should -Be @('2027-02-01', '2027-05-03', '2027-08-02', '2027-11-01')
        ($c | ForEach-Object { $_.Due.ToString('yyyy-MM-dd') }) | Should -Be @('2027-02-15', '2027-05-17', '2027-08-16', '2027-11-15')
        ($c | ForEach-Object { $_.Period }) | Should -Be @('2027-Q1', '2027-Q2', '2027-Q3', '2027-Q4')
        ($c | ForEach-Object { [string]$_.Start.DayOfWeek } | Sort-Object -Unique) | Should -Be 'Monday'
    }

    It 'business days skip weekends and the configured holidays' -ForEach @(
        @{ From = '2027-02-05'; Days = 1; Expected = '2027-02-08'; Holidays = @() }
        @{ From = '2027-02-01'; Days = 10; Expected = '2027-02-15'; Holidays = @() }
        @{ From = '2027-02-01'; Days = 10; Expected = '2027-02-16'; Holidays = @('2027-02-10') }
        @{ From = '2027-02-06'; Days = 1; Expected = '2027-02-08'; Holidays = @() }
    ) {
        InModuleScope ComplianceEvidence -Parameters @{ From = $From; Days = $Days; Expected = $Expected; Holidays = $Holidays } {
            $h = @($Holidays | ForEach-Object { [datetime]$_ })
            (Add-ArBusinessDays -Date ([datetime]$From) -Days $Days -Holidays $h).ToString('yyyy-MM-dd') | Should -Be $Expected
        }
    }

    It 'holidays from the configuration move the due date (JSON dates parse on 5.1 and 7)' {
        $p = New-ArConfigFile -Edit { param($c) $c.calendar.holidays = @('2027-02-10', '2027-02-11') }
        $c = @(Get-AccessReviewCalendar -ConfigPath $p -Year 2027)
        $c[0].Due.ToString('yyyy-MM-dd') | Should -Be '2027-02-17'
        $c[1].Due.ToString('yyyy-MM-dd') | Should -Be '2027-05-17'
        $s = Start-AccessReview -ConfigPath $p -Root (Join-Path $script:Dir 'hol-root') -Date ([datetime]'2027-02-01') -DryRun
        $s.Due.ToString('yyyy-MM-dd') | Should -Be '2027-02-17'
    }

    It 'with -Date returns the next cycle on or after that date, rolling into the next year' {
        (Get-AccessReviewCalendar -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-02-02')).Period | Should -Be '2027-Q2'
        (Get-AccessReviewCalendar -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-02-01')).Period | Should -Be '2027-Q1'
        (Get-AccessReviewCalendar -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-11-02')).Start.ToString('yyyy-MM-dd') | Should -Be '2028-02-07'
    }

    It 'rejects an invalid configuration: <Case>' -ForEach @(
        @{ Case = 'duplicate owner'; Msg = '*Duplicate owner*'; Edit = { param($c) $c.owners += $c.owners[0] } }
        @{ Case = 'unknown system type'; Msg = '*unknown type*'; Edit = { param($c) $c.systems[0].type = 'mainframe' } }
        @{ Case = 'two systems of one type'; Msg = '*already used*'; Edit = { param($c) $c.systems[1].type = 'directory' } }
        @{ Case = 'system owner not in owners'; Msg = "*'owner' must be*"; Edit = { param($c) $c.systems[0].owner = 'nobody' } }
        @{ Case = 'bad month'; Msg = '*not a month*'; Edit = { param($c) $c.calendar.months = @(2, 13) } }
        @{ Case = 'bad provider'; Msg = '*provider must be*'; Edit = { param($c) $c.channel.provider = 'Pigeon' } }
    ) {
        $p = New-ArConfigFile -Edit $Edit
        { Get-AccessReviewCalendar -ConfigPath $p -Year 2027 } | Should -Throw $Msg
    }
}

Describe 'Access review: detection of exports by columns' {
    It 'recognises <Kind> by its columns, whatever the file is called' -ForEach @(
        @{ Kind = 'registry'; Header = 'person,status,access' }
        @{ Kind = 'directory'; Header = 'UPN,Display_Name,MFA_Status' }
        @{ Kind = 'code'; Header = 'login,tfa_enabled' }
        @{ Kind = 'tickets'; Header = 'email,user_status,last_seen_wiki' }
        @{ Kind = 'edge'; Header = 'email,super_admin,two_factor' }
        @{ Kind = 'cloud'; Header = 'person,type,account,privileged' }
        @{ Kind = 'root'; Header = 'account,AccountMFAEnabled,AccountAccessKeysPresent' }
    ) {
        $d = New-ArInputs -Name 'detect' -Files @{ 'meaningless-name.csv' = $Header }
        $f = @(Find-AccessReviewExport -Path $d)
        $f.Count | Should -Be 1
        $f[0].Kind | Should -Be $Kind
        $f[0].Status | Should -Be 'OK'
    }

    It 'a CSV with unknown columns is UNRECOGNIZED, and attachments, replies and notes are classified' {
        $d = New-ArInputs -Name 'classify' -Files @{
            'whatever.csv' = "a,b,c`n1,2,3"
            'screenshot.png' = 'x'; 'reply.eml' = 'x'; 'notes.md' = '# notes'; 'data.bin' = 'x'
        }
        $by = @{}; foreach ($x in @(Find-AccessReviewExport -Path $d)) { $by[$x.Name] = $x }
        $by['whatever.csv'].Status | Should -Be 'UNRECOGNIZED'
        $by['screenshot.png'].Kind | Should -Be 'attachment'
        $by['reply.eml'].Kind | Should -Be 'reply'
        $by['notes.md'].Kind | Should -Be 'note'
        $by['data.bin'].Status | Should -Be 'UNRECOGNIZED'
    }

    It 'skips what the tool generates itself (findings, manifests, person map)' {
        $d = New-ArInputs -Name 'skip' -Files @{ 'findings.csv' = 'x'; 'manifest.json' = '{}'; 'person-map.csv' = 'pattern,directory'; 'directory.csv' = 'upn,mfa_status' }
        @(Find-AccessReviewExport -Path $d | ForEach-Object Name) | Should -Be @('directory.csv')
    }

    It 'reads a UTF-8 file with BOM and recognises a header-only CSV' {
        $d = Join-Path $script:Dir ('bom-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
        New-Item -ItemType Directory -Force -Path $d | Out-Null
        [IO.File]::WriteAllText((Join-Path $d 'x.csv'), "login,tfa_enabled`n", (New-Object System.Text.UTF8Encoding($true)))
        (Find-AccessReviewExport -Path $d)[0].Kind | Should -Be 'code'
    }

    It 'when several files have the same columns the newest (by date in the name) wins' {
        InModuleScope ComplianceEvidence -Parameters @{ D = (New-ArInputs -Name 'newest' -Files @{
                    'dir-2027-01-01.csv' = "upn,mfa_status`nold@example.com,enabled"
                    'dir-2027-02-01.csv' = "upn,mfa_status`nnew@example.com,enabled"
                }); Cfg = $script:ExampleConfig } {
            $cfg = Read-ArConfig -Path $Cfg
            $data = Import-ArData -Path $D -Config $cfg -Today ([datetime]'2027-02-15')
            $data.Sources['directory'].File | Should -Be 'dir-2027-02-01.csv'
            $data.Sources['directory'].Others | Should -Be @('dir-2027-01-01.csv')
            @($data.Accounts).Id | Should -Be @('new@example.com')
        }
    }
}

Describe 'Access review: matching people to accounts' {
    It 'matches by name tokens and leaves an ambiguous or unknown account unmatched' {
        $d = New-ArInputs -Name 'match' -Files @{
            'r.csv' = "person,status,access`nAlice Example,active,Directory: User`nAlice Example Jr,active,Directory: User"
            'd.csv' = "upn,mfa_status,display_name`nalice.example@example.com,enabled,Alice Example`nzed.nobody@example.com,enabled,Zed Nobody"
        }
        $f = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-02-15'))
        # alice.example matches BOTH persons (tokens alice+example are in both names): ambiguous, so it is not assigned
        (Get-Rules $f) | Should -Contain 'NOT_IN_REGISTRY/directory'
        ($f | Where-Object { $_.Rule -eq 'NOT_IN_REGISTRY' }).Subjects | Should -Contain 'alice.example@example.com'
        ($f | Where-Object { $_.Rule -eq 'NOT_IN_REGISTRY' }).Subjects | Should -Contain 'zed.nobody@example.com'
    }

    It 'the person map overrides the automatic match and "-" means "no account"' {
        $d = New-ArInputs -Name 'map' -Files @{
            'r.csv' = "person,status,access`nRobert Smith,terminated,Code: Member"
            'c.csv' = "login,name,role,tfa_enabled`nbobby99,,Member,true"
        }
        $without = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-02-15'))
        (Get-Rules $without) | Should -Not -Contain 'TERMINATED_ACTIVE/code'
        $map = Join-Path $d 'person-map.csv'
        [IO.File]::WriteAllText($map, "pattern,code`n^Robert,bobby99`n", (New-Object System.Text.UTF8Encoding($false)))
        $with = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-02-15') -PersonMap $map)
        (Get-Rules $with) | Should -Contain 'TERMINATED_ACTIVE/code'
        [IO.File]::WriteAllText($map, "pattern,code`n^Robert,-`n", (New-Object System.Text.UTF8Encoding($false)))
        $none = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-02-15') -PersonMap $map)
        (Get-Rules $none) | Should -Not -Contain 'TERMINATED_ACTIVE/code'
    }
}

Describe 'Access review: findings rules' {
    BeforeAll {
        $script:Day = [datetime]'2027-02-15'
        $script:Findings = @(Get-AccessReviewFinding -Path $script:ExampleInputs -ConfigPath $script:ExampleConfig -Date $script:Day)
        $script:Rules = Get-Rules $script:Findings
    }

    It '<Rule> fires with severity <Severity> for <Subject>' -ForEach @(
        @{ Rule = 'TERMINATED_ACTIVE/directory'; Severity = 'Critical'; Subject = 'frank.former@example.com' }
        @{ Rule = 'TERMINATED_ACTIVE/code'; Severity = 'Critical'; Subject = 'frankf' }
        @{ Rule = 'ROOT_NO_MFA/cloud'; Severity = 'Critical'; Subject = 'prod' }
        @{ Rule = 'ROOT_ACCESS_KEY/cloud'; Severity = 'Critical'; Subject = 'prod' }
        @{ Rule = 'NO_MFA/directory'; Severity = 'High'; Subject = 'carol.compliance@example.com' }
        @{ Rule = 'NO_MFA/code'; Severity = 'High'; Subject = 'davedev' }
        @{ Rule = 'NO_MFA/edge'; Severity = 'High'; Subject = 'bob.builder@example.com' }
        @{ Rule = 'NO_MFA/cloud'; Severity = 'High'; Subject = 'iam:prod:old-contractor' }
        @{ Rule = 'ADMIN_DIRECT_NOT_REGISTERED/cloud'; Severity = 'High'; Subject = 'dave devops' }
        @{ Rule = 'PRIVILEGED_SERVICE_NO_OWNER/cloud'; Severity = 'High'; Subject = 'iam:prod:legacy-deploy' }
        @{ Rule = 'NOT_IN_REGISTRY/directory'; Severity = 'Medium'; Subject = 'mallory.unknown@example.com' }
        @{ Rule = 'NOT_IN_REGISTRY/code'; Severity = 'Medium'; Subject = 'random-contrib' }
        @{ Rule = 'ADMIN_NOT_REGISTERED/tickets'; Severity = 'Medium'; Subject = 'bob.builder@example.com' }
        @{ Rule = 'ACCESS_NOT_REGISTERED/edge'; Severity = 'Medium'; Subject = 'bob.builder@example.com' }
        @{ Rule = 'ADMIN_UNUSED/tickets'; Severity = 'Medium'; Subject = 'heidi.hansen@example.com' }
        @{ Rule = 'SERVICE_NO_OWNER/directory'; Severity = 'Medium'; Subject = 'svc-mailer@example.com' }
        @{ Rule = 'SERVICE_UNUSED/cloud'; Severity = 'Medium'; Subject = 'iam:prod:legacy-deploy' }
        @{ Rule = 'UNUSED_STALE/directory'; Severity = 'Low'; Subject = 'erin.engineer@example.com' }
        @{ Rule = 'LEGACY_DOMAIN/directory'; Severity = 'Low'; Subject = 'grace.gamma@example.net' }
    ) {
        $f = @($script:Findings | Where-Object { ($_.Rule + '/' + $_.System) -eq $Rule })
        $f.Count | Should -Be 1
        $f[0].Severity | Should -Be $Severity
        $f[0].Subjects | Should -Contain $Subject
        $f[0].Action | Should -Not -BeNullOrEmpty
        $f[0].Owner | Should -Not -BeNullOrEmpty
    }

    It 'does not flag what is fine: an admin the registry records, an owned service account, active people with MFA' {
        $all = ($script:Findings | ForEach-Object { $_.Subjects }) -join ' '
        ($script:Findings | Where-Object { $_.Rule -eq 'ADMIN_NOT_REGISTERED' -and $_.System -eq 'directory' }) | Should -BeNullOrEmpty
        $all | Should -Not -Match 'ci-runner'
        ($script:Findings | Where-Object { $_.Rule -eq 'NO_MFA' }).Subjects | Should -Not -Contain 'alice.example@example.com'
    }

    It 'a terminated person is reported once per system as TERMINATED_ACTIVE, not also as no MFA / unused' {
        $frank = @($script:Findings | Where-Object { $_.Subjects -contains 'frank.former@example.com' -or $_.Subjects -contains 'frankf' })
        @($frank | Where-Object { $_.Rule -ne 'TERMINATED_ACTIVE' }) | Should -BeNullOrEmpty
    }

    It 'orders by severity and numbers the ids by quarter' {
        $script:Findings[0].Id | Should -Be 'Q1-001'
        $rank = @{ Critical = 1; High = 2; Medium = 3; Low = 4; Limitation = 5 }
        $r = @($script:Findings | ForEach-Object { $rank[$_.Severity] })
        $r | Should -Be @($r | Sort-Object)
        @($script:Findings | ForEach-Object Id | Sort-Object -Unique).Count | Should -Be $script:Findings.Count
    }

    It 'inactivity threshold: 90 days is fine, 91 is a finding, "never seen" is a finding' {
        $mk = { param($lastSignIn) "upn,mfa_status,last_sign_in`nalice.example@example.com,enabled,$lastSignIn" }
        $cases = @{ '2026-11-17' = $false; '2026-11-16' = $true; '' = $true }   # 2027-02-15 minus 90 d = 2026-11-17
        foreach ($k in $cases.Keys) {
            $d = New-ArInputs -Name 'idle' -Files @{ 'r.csv' = "person,status,access`nAlice Example,active,Directory: User"; 'd.csv' = (& $mk $k) }
            $f = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date $script:Day)
            [bool]((Get-Rules $f) -contains 'UNUSED_STALE/directory') | Should -Be $cases[$k] -Because "last sign in '$k'"
        }
    }

    It 'without the registry it says so (NO EVIDENCE) and runs only the rules that need none' {
        $d = New-ArInputs -Name 'noreg' -Files @{ 'd.csv' = "upn,mfa_status,last_sign_in`nalice.example@example.com,disabled,2027-02-14" }
        $f = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date $script:Day)
        (Get-Rules $f) | Should -Contain 'NO_EVIDENCE/registry'
        (Get-Rules $f) | Should -Contain 'NO_MFA/directory'
        (Get-Rules $f) | Should -Not -Contain 'NOT_IN_REGISTRY/directory'
        ($f | Where-Object { $_.Rule -eq 'NO_EVIDENCE' -and $_.System -eq 'registry' }).Severity | Should -Be 'Limitation'
    }

    It 'a system with no export is a Limitation and never a pass; verdict NO EVIDENCE' {
        $d = New-ArInputs -Name 'miss' -Files @{ 'r.csv' = $script:Registry; 'd.csv' = $script:Directory }
        $rule = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date $script:Day | Where-Object { $_.Rule -eq 'NO_EVIDENCE' })
        ($rule | ForEach-Object System | Sort-Object) | Should -Be @('cloud', 'code', 'edge', 'tickets')
        $r = Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $d -Root (Join-Path $script:Dir 'miss-root') -Date $script:Day -DryRun
        ($r.Verdicts | Where-Object System -eq 'code').Verdict | Should -Be 'NO EVIDENCE'
        ($r.Verdicts | Where-Object System -eq 'directory').Verdict | Should -Not -Be 'NO EVIDENCE'
    }

    It 'an unrecognised file and a missing root summary are reported as limitations' {
        $d = New-ArInputs -Name 'unrec' -Files @{ 'r.csv' = $script:Registry; 'c.csv' = "login,name,role,tfa_enabled`nx,,Member,true"; 'weird.csv' = "foo,bar`n1,2"
            'cloud.csv' = "person,type,account,privileged`nAlice Example,SSO,prod,no" }
        $f = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date $script:Day)
        (Get-Rules $f) | Should -Contain 'UNRECOGNIZED_FILE/files'
        (Get-Rules $f) | Should -Contain 'NO_ROOT_SUMMARY/cloud'
    }

    It 'legacy and non-corporate domains are reported; no domain list = no domain rule' {
        $d = New-ArInputs -Name 'dom' -Files @{ 'd.csv' = "upn,mfa_status`nold.user@example.net,enabled`nfar.user@other.org,enabled`nok.user@example.com,enabled" }
        $f = @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date $script:Day | Where-Object { $_.Rule -eq 'LEGACY_DOMAIN' })
        $f.Count | Should -Be 1
        $f[0].Subjects | Should -Be @('old.user@example.net', 'far.user@other.org')
        $p = New-ArConfigFile -Edit { param($c) $c.rules.corporateDomains = @(); $c.rules.legacyDomains = @() }
        @(Get-AccessReviewFinding -Path $d -ConfigPath $p -Date $script:Day | Where-Object { $_.Rule -eq 'LEGACY_DOMAIN' }) | Should -BeNullOrEmpty
    }

    It 'a different inactivity threshold in the configuration is honoured' {
        $d = New-ArInputs -Name 'th' -Files @{ 'r.csv' = "person,status,access`nAlice Example,active,Directory: User"; 'd.csv' = "upn,mfa_status,last_sign_in`nalice.example@example.com,enabled,2027-01-10" }
        @(Get-AccessReviewFinding -Path $d -ConfigPath $script:ExampleConfig -Date $script:Day | Where-Object Rule -eq 'UNUSED_STALE') | Should -BeNullOrEmpty
        $p = New-ArConfigFile -Edit { param($c) $c.rules.staleDays = 30 }
        @(Get-AccessReviewFinding -Path $d -ConfigPath $p -Date $script:Day | Where-Object Rule -eq 'UNUSED_STALE').Count | Should -Be 1
    }
}

Describe 'Access review: follow-up of the previous cycle' {
    It 'Persists / Corrected / Not verifiable depending on the current findings and the evidence available' {
        InModuleScope ComplianceEvidence {
            $prev = @(
                [pscustomobject]@{ Id = 'Q4-001'; Severity = 'Critical'; Rule = 'TERMINATED_ACTIVE'; System = 'directory'; Subjects = 'a@example.com; b@example.com' }
                [pscustomobject]@{ Id = 'Q4-002'; Severity = 'High'; Rule = 'NO_MFA'; System = 'code'; Subjects = 'x' }
                [pscustomobject]@{ Id = 'Q4-003'; Severity = 'Medium'; Rule = 'NOT_IN_REGISTRY'; System = 'tickets'; Subjects = 'h@example.com' }
                [pscustomobject]@{ Id = 'Q4-004'; Severity = 'Critical'; Rule = 'ROOT_NO_MFA'; System = 'cloud'; Subjects = 'prod' }
                [pscustomobject]@{ Id = 'Q4-005'; Severity = 'Low'; Rule = 'INVENTED_RULE'; System = 'cloud'; Subjects = '' }
                [pscustomobject]@{ Id = 'Q4-006'; Severity = 'Medium'; Rule = 'NOT_IN_REGISTRY'; System = 'edge'; Subjects = '' }
            )
            $cur = @(
                [pscustomobject]@{ Id = 'Q1-001'; Rule = 'TERMINATED_ACTIVE'; System = 'directory'; Subjects = @('b@example.com', 'c@example.com') }
                [pscustomobject]@{ Id = 'Q1-002'; Rule = 'NOT_IN_REGISTRY'; System = 'tickets'; Subjects = @('other@example.com') }
                [pscustomobject]@{ Id = 'Q1-003'; Rule = 'NOT_IN_REGISTRY'; System = 'edge'; Subjects = @('anyone') }
            )
            $avail = @{ registry = $true; directory = $true; code = $false; tickets = $true; root = $false; cloud = $true; edge = $true }
            $f = @(Get-ArFollowUp -Previous $prev -Current $cur -Available $avail -DateText '2027-02-15')
            $by = @{}; foreach ($x in $f) { $by[$x.PreviousId] = $x }
            $by['Q4-001'].Status | Should -Be 'Persists'
            $by['Q4-001'].Detail | Should -Match 'Still present: b@example.com'
            $by['Q4-001'].Detail | Should -Match 'No longer present: a@example.com'
            $by['Q4-001'].Related | Should -Be 'Q1-001'
            $by['Q4-002'].Status | Should -Be 'Not verifiable with this data'
            $by['Q4-003'].Status | Should -Be 'Corrected (verified 2027-02-15)'
            $by['Q4-004'].Status | Should -Be 'Not verifiable with this data'
            $by['Q4-005'].Status | Should -Be 'Not verifiable with this data'
            $by['Q4-006'].Status | Should -Be 'Persists'
        }
    }

    It 'Complete-AccessReview follows up a previous findings.csv and finds it by itself in the next cycle' {
        $root = Join-Path $script:Dir 'follow-root'
        $r1 = Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $script:ExampleInputs -Root $root -Date ([datetime]'2027-02-15')
        $r1.Previous | Should -BeNullOrEmpty
        # same period again: it must NOT follow itself up
        $r1b = Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $script:ExampleInputs -Root $root -Date ([datetime]'2027-02-16')
        $r1b.Previous | Should -BeNullOrEmpty
        # next quarter: takes the latest closed cycle of another period
        $r2 = Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $script:ExampleInputs -Root $root -Date ([datetime]'2027-05-17')
        $r2.Previous | Should -Match '2027-02-16'
        @($r2.FollowUp).Count | Should -Be @($r1b.Findings).Count
        @($r2.FollowUp | Where-Object Status -eq 'Persists').Count | Should -BeGreaterThan 10
    }
}

Describe 'Access review: close phase and the SHA-256 seal' {
    BeforeAll {
        $script:Root = Join-Path $script:Dir 'close-root'
        $script:Close = Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $script:ExampleInputs -Root $script:Root -Date ([datetime]'2027-02-15') -Previous $script:ExamplePrevious
    }

    It 'writes the report files and archives the received files without touching the input' {
        foreach ($f in 'findings.csv', 'followup.csv', 'cross-check.csv', 'accounts-normalized.csv', 'summary.md', 'manifest.json', 'responses/registry-2027-02-01.csv') {
            Test-Path (Join-Path $script:Close.Folder $f) | Should -BeTrue -Because $f
        }
        $script:Close.Folder | Should -Match '2027-02-15$'
        # the archived copy is byte-identical to the input
        (Get-Sha -Path (Join-Path $script:Close.Folder 'responses/directory-users-2027-02-01.csv')) | Should -Be (Get-Sha -Path (Join-Path $script:ExampleInputs 'directory-users-2027-02-01.csv'))
        @(Get-ChildItem -LiteralPath $script:ExampleInputs -Recurse -File).Count | Should -Be 7
    }

    It 'findings.csv has empty Status / ClosedOn / ClosureEvidence for the people who close them' {
        $rows = @(Import-Csv -LiteralPath (Join-Path $script:Close.Folder 'findings.csv'))
        $rows.Count | Should -Be @($script:Close.Findings).Count
        ($rows[0].PSObject.Properties.Name -join ',') | Should -Be 'Id,Severity,Rule,System,Subjects,Finding,Action,Owner,Source,Status,ClosedOn,ClosureEvidence'
        @($rows | Where-Object { $_.Status -or $_.ClosedOn -or $_.ClosureEvidence }) | Should -BeNullOrEmpty
    }

    It 'the manifest lists every file with its real SHA-256 and the engine verifies it as Valid' {
        $m = Get-Content -LiteralPath (Join-Path $script:Close.Folder 'manifest.json') -Raw | ConvertFrom-Json
        $m.controlId | Should -Be 'ACCESS-REVIEW'
        $m.phase | Should -Be 'close'
        $m.period | Should -Be '2027-Q1'
        $m.result | Should -Be 'OK'
        $disk = @(Get-ChildItem -LiteralPath $script:Close.Folder -Recurse -File | Where-Object Name -ne 'manifest.json')
        @($m.files).Count | Should -Be $disk.Count
        foreach ($f in $m.files) { (Get-Sha -Path (Join-Path $script:Close.Folder $f.path)) | Should -Be $f.sha256 }
        $script:Close.Manifest.Sha256 | Should -Be (Get-Sha -Path (Join-Path $script:Close.Folder 'manifest.json'))
        (Test-EvidenceIntegrity -Path $script:Close.Folder).Status | Should -Be 'Valid'
    }

    It 'editing a sealed file is detected, and the index sees the control' {
        $copy = Join-Path $script:Dir 'tamper-copy'
        Copy-Item -LiteralPath $script:Close.Folder -Destination $copy -Recurse
        Add-Content -LiteralPath (Join-Path $copy 'findings.csv') -Value 'tampered'
        $r = Test-EvidenceIntegrity -Path $copy
        $r.Status | Should -Be 'Tampered'
        ($r.Details -join ' ') | Should -Match 'MODIFIED findings.csv'
        $idx = @(New-EvidenceIndex -Root $script:Root -Format Json)
        ($idx | Where-Object { $_.controlId -eq 'ACCESS-REVIEW' -and $_.date -eq '2027-02-15' }).integrity | Should -Be 'Valid'
    }

    It 'a repeat the same day gets its own folder and never rewrites the sealed one' {
        $before = Get-Sha -Path (Join-Path $script:Close.Folder 'manifest.json')
        $again = Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $script:ExampleInputs -Root $script:Root -Date ([datetime]'2027-02-15') -Previous $script:ExamplePrevious
        $again.Folder | Should -Match '2027-02-15_2$'
        (Get-Sha -Path (Join-Path $script:Close.Folder 'manifest.json')) | Should -Be $before
        (Test-EvidenceIntegrity -Path $script:Close.Folder).Status | Should -Be 'Valid'
    }

    It 'the summary has a verdict per system, the findings and the follow-up' {
        $md = Get-Content -LiteralPath (Join-Path $script:Close.Folder 'summary.md') -Raw
        $md | Should -Match '## Verdict by system'
        $md | Should -Match '\*\*NON-COMPLIANT\*\*'
        $md | Should -Match 'TERMINATED_ACTIVE'
        $md | Should -Match '## Follow-up of the previous cycle'
        $md | Should -Match 'Corrected \(verified 2027-02-15\)'
        ($script:Close.Verdicts | Where-Object System -eq 'registry').Verdict | Should -Be 'REFERENCE'
    }

    It 'the follow-up of the example previous cycle matches what the data says' {
        $by = @{}; foreach ($x in $script:Close.FollowUp) { $by[$x.PreviousId] = $x }
        $by['Q4-001'].Status | Should -Be 'Persists'                  # frank.former is still active
        $by['Q4-002'].Status | Should -Be 'Corrected (verified 2027-02-15)'   # staging root now has MFA
        $by['Q4-003'].Status | Should -Be 'Persists'                  # davedev still has no 2FA
        $by['Q4-004'].Status | Should -Be 'Persists'                  # heidi.hansen still unmatched
        $by['Q4-006'].Status | Should -Be 'Corrected (verified 2027-02-15)'   # the edge export arrived
    }

    It '-DryRun evaluates and writes nothing' {
        $root = Join-Path $script:Dir 'dry-root'
        $r = Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $script:ExampleInputs -Root $root -Date ([datetime]'2027-02-15') -DryRun
        @($r.Findings).Count | Should -BeGreaterThan 10
        $r.Folder | Should -BeNullOrEmpty
        Test-Path $root | Should -BeFalse
    }

    It 'refuses an input folder that contains the evidence root' {
        $outer = Join-Path $script:Dir 'outer'
        New-Item -ItemType Directory -Force -Path $outer | Out-Null
        { Complete-AccessReview -ConfigPath $script:ExampleConfig -InputPath $outer -Root (Join-Path $outer 'evidence-root') -Date ([datetime]'2027-02-15') } | Should -Throw '*inside the input folder*'
    }
}

Describe 'Access review: start phase (requests)' {
    It 'File provider: one request per owner as Markdown, sealed, with the due date in business days' {
        $root = Join-Path $script:Dir 'start-file'
        $s = Start-AccessReview -ConfigPath $script:ExampleConfig -Root $root -Date ([datetime]'2027-02-01') -Provider File
        $s.Period | Should -Be '2027-Q1'
        $s.Due.ToString('yyyy-MM-dd') | Should -Be '2027-02-15'
        @($s.Requests).Count | Should -Be 4
        @($s.Requests | Where-Object Status -ne 'Created') | Should -BeNullOrEmpty
        foreach ($o in 'alice', 'bob', 'carol', 'dave') { Test-Path (Join-Path $s.Folder "requests/$o.md") | Should -BeTrue }
        Test-Path (Join-Path $s.Folder 'requests/alice.eml') | Should -BeFalse
        (Get-Content -LiteralPath (Join-Path $s.Folder 'requests/alice.md') -Raw) | Should -Match 'reply by 2027-02-15'
        (Get-Content -LiteralPath (Join-Path $s.Folder 'requests/carol.md') -Raw) | Should -Match 'person, status, access'
        (Test-EvidenceIntegrity -Path $s.Folder).Status | Should -Be 'Valid'
    }

    It 'Eml provider writes a draft-style .eml (X-Unsent) and never anything that sends' {
        $root = Join-Path $script:Dir 'start-eml'
        $s = Start-AccessReview -ConfigPath $script:ExampleConfig -Root $root -Date ([datetime]'2027-02-01') -Provider Eml
        $eml = Get-Content -LiteralPath (Join-Path $s.Folder 'requests/bob.eml') -Raw
        $eml | Should -Match 'To: bob@example.com'
        $eml | Should -Match 'X-Unsent: 1'
        $eml | Should -Match 'Subject: Access review 2027-Q1 - request for user lists - Ticketing suite / Source hosting'
        $eml | Should -Match 'MIME-Version: 1.0'
        (Test-EvidenceIntegrity -Path $s.Folder).Status | Should -Be 'Valid'
    }

    It 'Outlook provider only ever saves a DRAFT (mocked: no COM here)' {
        $root = Join-Path $script:Dir 'start-ol'
        Mock -ModuleName ComplianceEvidence Send-CeeOutlookMessage { }
        $s = Start-AccessReview -ConfigPath $script:ExampleConfig -Root $root -Date ([datetime]'2027-02-01') -Provider Outlook
        Should -Invoke -ModuleName ComplianceEvidence Send-CeeOutlookMessage -Times 4 -Exactly -ParameterFilter { $Mode -eq 'Draft' }
        Should -Invoke -ModuleName ComplianceEvidence Send-CeeOutlookMessage -Times 0 -Exactly -ParameterFilter { $Mode -eq 'Send' }
        @($s.Requests | Where-Object Status -eq 'Draft').Count | Should -Be 4
    }

    It 'Outlook provider fails cleanly outside Windows and still leaves the Markdown evidence' -Skip:$script:IsWin {
        $s = Start-AccessReview -ConfigPath $script:ExampleConfig -Root (Join-Path $script:Dir 'start-ol-linux') -Date ([datetime]'2027-02-01') -Provider Outlook
        @($s.Requests | Where-Object { $_.Status -like 'FAILED*only works on Windows*' }).Count | Should -Be 4
        Test-Path (Join-Path $s.Folder 'requests/alice.md') | Should -BeTrue
    }

    It 'is idempotent per period: a second start skips owners already requested; -Force repeats' {
        $root = Join-Path $script:Dir 'start-idem'
        $a = Start-AccessReview -ConfigPath $script:ExampleConfig -Root $root -Date ([datetime]'2027-02-01') -Provider File
        $b = Start-AccessReview -ConfigPath $script:ExampleConfig -Root $root -Date ([datetime]'2027-02-02') -Provider File
        $b.Folder | Should -BeNullOrEmpty
        @($b.Requests | Where-Object { $_.Status -like 'Skipped*' }).Count | Should -Be 4
        $c = Start-AccessReview -ConfigPath $script:ExampleConfig -Root $root -Date ([datetime]'2027-02-02') -Provider File -Force
        @($c.Requests | Where-Object Status -eq 'Created').Count | Should -Be 4
        @(Get-ChildItem -LiteralPath (Join-Path $root 'evidence/ACCESS-REVIEW') -Directory).Count | Should -Be 2
    }

    It '-DryRun writes nothing' {
        $root = Join-Path $script:Dir 'start-dry'
        $s = Start-AccessReview -ConfigPath $script:ExampleConfig -Root $root -Date ([datetime]'2027-02-01') -DryRun
        @($s.Requests).Count | Should -Be 4
        Test-Path $root | Should -BeFalse
    }
}

Describe 'Access review: AWS IAM collector (offline)' {
    BeforeAll {
        $script:Collector = Join-Path $script:RealCollectors 'access-review-aws-iam.ps1'
        $csv = @(
            'user,arn,user_creation_time,password_enabled,password_last_used,password_last_changed,mfa_active,access_key_1_active,access_key_1_last_rotated,access_key_1_last_used_date,access_key_2_active,access_key_2_last_rotated,access_key_2_last_used_date'
            '<root_account>,root,2025-01-01T00:00:00Z,not_supported,2027-01-01T00:00:00Z,not_supported,false,false,N/A,N/A,false,N/A,N/A'
            'alice,user/alice,2025-01-01T00:00:00Z,true,2027-02-10T00:00:00Z,2026-12-01T00:00:00Z,true,false,N/A,N/A,false,N/A,N/A'
            'deploy-bot,user/deploy-bot,2025-01-01T00:00:00Z,false,N/A,N/A,false,true,2025-01-01T00:00:00Z,2026-06-01T00:00:00Z,false,N/A,N/A'
            'contractor,user/contractor,2027-01-20T00:00:00Z,true,N/A,2027-01-20T00:00:00Z,false,false,N/A,N/A,false,N/A,N/A'
        ) -join "`n"
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($csv))
        $script:Calls = New-Object System.Collections.ArrayList
        $calls = $script:Calls
        $script:Fake = {
            param($Service, $Operation, $Arguments, $Region, $AwsProfile)
            [void]$calls.Add("$Service/$Operation")
            switch ("$Service/$Operation") {
                'iam/generate-credential-report' { return [pscustomobject]@{ State = 'COMPLETE' } }
                'iam/get-credential-report' { return [pscustomobject]@{ Content = $b64 } }
                'iam/list-attached-user-policies' {
                    if ($Arguments['user-name'] -eq 'deploy-bot') { return ('{ "AttachedPolicies": [ { "PolicyName": "AdministratorAccess" } ] }' | ConvertFrom-Json) }
                    return ('{ "AttachedPolicies": [] }' | ConvertFrom-Json)
                }
                'iam/list-user-tags' {
                    if ($Arguments['user-name'] -eq 'alice') { return ('{ "Tags": [ { "Key": "owner", "Value": "alice.example" } ] }' | ConvertFrom-Json) }
                    return ('{ "Tags": [] }' | ConvertFrom-Json)
                }
                'iam/get-account-summary' { return ('{ "SummaryMap": { "AccountMFAEnabled": 0, "AccountAccessKeysPresent": 1 } }' | ConvertFrom-Json) }
                default { throw "FakeAws: no response for $Service/$Operation" }
            }
        }.GetNewClosure()
        $script:Out = Join-Path $script:Dir 'collector-out'
        New-Item -ItemType Directory -Force -Path $script:Out | Out-Null
        $script:CollectorResult = & $script:Collector -Parameters @{ accountName = 'prod' } -OutputDirectory $script:Out -Now ([datetime]'2027-02-15T00:00:00Z') -AwsInvoker $script:Fake
    }

    It 'describes itself and asks only for read permissions' {
        $d = & $script:Collector -Describe
        $d.Name | Should -Be 'access-review-aws-iam'
        @($d.RequiredPermissions | Where-Object { $_ -notmatch '^iam:(Get|List|Generate)' }) | Should -BeNullOrEmpty
    }

    It 'only calls read-only operations' {
        @($script:Calls | ForEach-Object { ($_ -split '/')[1] } | Sort-Object -Unique) | Should -Be @('generate-credential-report', 'get-account-summary', 'get-credential-report', 'list-attached-user-policies', 'list-user-tags')
    }

    It 'writes the cloud and root exports with the right values' {
        $rows = @(Import-Csv -LiteralPath (Join-Path $script:Out 'cloud-iam-users.csv'))
        $rows.Count | Should -Be 3
        $by = @{}; foreach ($r in $rows) { $by[$r.person] = $r }
        $by['alice'].console | Should -Be 'yes'; $by['alice'].mfa | Should -Be 'yes'; $by['alice'].owner | Should -Be 'alice.example'
        $by['alice'].last_used | Should -Be '2027-02-10'; $by['alice'].days_unused | Should -Be '5'
        $by['deploy-bot'].privileged | Should -Be 'yes'; $by['deploy-bot'].active_keys | Should -Be '1'; $by['deploy-bot'].days_unused | Should -Be '259'
        $by['contractor'].console | Should -Be 'yes'; $by['contractor'].mfa | Should -Be 'no'
        $by['contractor'].last_used | Should -BeNullOrEmpty; $by['contractor'].days_unused | Should -Be '26'   # never used: measured from creation
        $root = @(Import-Csv -LiteralPath (Join-Path $script:Out 'root-summary.csv'))[0]
        $root.AccountMFAEnabled | Should -Be '0'; $root.AccountAccessKeysPresent | Should -Be '1'; $root.account | Should -Be 'prod'
        $script:CollectorResult.Findings | Should -Be 4   # 1 console without MFA + 1 privileged + 2 root issues
    }

    It 'its files are detected by columns and feed the rules end to end' {
        $kinds = @{}; foreach ($f in @(Find-AccessReviewExport -Path $script:Out)) { $kinds[$f.Name] = $f.Kind }
        $kinds['cloud-iam-users.csv'] | Should -Be 'cloud'
        $kinds['root-summary.csv'] | Should -Be 'root'
        $f = @(Get-AccessReviewFinding -Path $script:Out -ConfigPath $script:ExampleConfig -Date ([datetime]'2027-02-15'))
        (Get-Rules $f) | Should -Contain 'ROOT_NO_MFA/cloud'
        (Get-Rules $f) | Should -Contain 'ROOT_ACCESS_KEY/cloud'
        (Get-Rules $f) | Should -Contain 'NO_MFA/cloud'
        (Get-Rules $f) | Should -Contain 'SERVICE_NO_OWNER/cloud'
        # deploy-bot is privileged and has no owner; contractor has none either
        ($f | Where-Object { $_.Rule -eq 'PRIVILEGED_SERVICE_NO_OWNER' }).Subjects | Should -Contain 'iam:prod:deploy-bot'
    }

    It 'Start-AccessReview -CollectAws gathers the exports into the input folder' {
        $in = Join-Path $script:Dir 'collect-in'
        $s = Start-AccessReview -ConfigPath $script:ExampleConfig -Root (Join-Path $script:Dir 'collect-root') -Date ([datetime]'2027-02-01') -Provider File -CollectAws -InputPath $in -AwsInvoker $script:Fake
        $s.Collected | Should -Match '^OK:'
        Test-Path (Join-Path $in 'aws-2027-02-01/cloud-iam-users.csv') | Should -BeTrue
        Test-Path (Join-Path $in 'aws-2027-02-01/root-summary.csv') | Should -BeTrue
    }
}

Describe 'Access review: demo and committed sample' {
    It 'the demo runs offline: start, close, integrity and index' {
        $out = Join-Path $script:Dir 'ar-demo'
        & (Join-Path $script:RepoRoot 'examples/access-review/Invoke-AccessReviewDemo.ps1') -OutDir $out -Quiet
        $checks = @(Test-EvidenceIntegrity -Root (Join-Path $out 'data'))
        $checks.Count | Should -Be 2
        @($checks | Where-Object Status -ne 'Valid').Count | Should -Be 0
        Test-Path (Join-Path $out 'data/index/index.md') | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $out 'demo-transcript.txt') -Raw) | Should -Match 'Tampered'
    }

    It 'the demo refuses to wipe a folder it did not create' {
        $other = Join-Path $script:Dir 'ar-not-mine'
        New-Item -ItemType Directory -Force -Path $other | Out-Null
        Set-Content -LiteralPath (Join-Path $other 'precious.txt') -Value 'keep me'
        { & (Join-Path $script:RepoRoot 'examples/access-review/Invoke-AccessReviewDemo.ps1') -OutDir $other -Quiet } | Should -Throw '*not created by this demo*'
        Test-Path (Join-Path $other 'precious.txt') | Should -BeTrue
    }

    It 'the committed sample output still verifies (hashes and manifests intact)' {
        $sample = Join-Path $script:RepoRoot 'examples/access-review/sample-output/data'
        Test-Path $sample | Should -BeTrue
        $checks = @(Test-EvidenceIntegrity -Root $sample)
        $checks.Count | Should -Be 2
        @($checks | Where-Object Status -ne 'Valid').Count | Should -Be 0
    }

    It 'the example data is fictional: only example domains and no 12-digit numbers' {
        $text = (Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'examples/access-review') -Recurse -File | Where-Object { $_.Extension -in '.csv', '.md', '.json', '.txt', '.eml' } |
                ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
        $text += (Get-Content -LiteralPath $script:ExampleConfig -Raw)
        $domains = [regex]::Matches($text, '@([A-Za-z0-9.-]+\.[A-Za-z]{2,})') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique
        @($domains | Where-Object { $_ -notin 'example.com', 'example.net' }) | Should -BeNullOrEmpty
        $text | Should -Not -Match '\b\d{12}\b'
    }
}

Describe 'Access review: entry script' {
    BeforeAll { $script:Exe = (Get-Process -Id $PID).Path; $script:Entry = Join-Path $script:RepoRoot 'scripts/Invoke-AccessReview.ps1' }

    It 'prints the calendar and exits 0' {
        $out = & $script:Exe -NoProfile -NonInteractive -File $script:Entry -Phase Calendar -Config $script:ExampleConfig -Year 2027 | Out-String
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match '2027-02-01 Mon'
    }

    It 'exits 3 on an invalid configuration' {
        $bad = New-ArConfigFile -Edit { param($c) $c.channel.provider = 'Pigeon' }
        $null = & $script:Exe -NoProfile -NonInteractive -File $script:Entry -Phase Calendar -Config $bad 2>&1
        $LASTEXITCODE | Should -Be 3
    }

    It 'Close without -InputPath exits 1 and writes nothing' {
        $root = Join-Path $script:Dir 'entry-root'
        $null = & $script:Exe -NoProfile -NonInteractive -File $script:Entry -Phase Close -Config $script:ExampleConfig -Root $root 2>&1
        $LASTEXITCODE | Should -Be 1
        Test-Path $root | Should -BeFalse
    }

    It 'Start -DryRun exits 0 and writes nothing' {
        $root = Join-Path $script:Dir 'entry-root2'
        $null = & $script:Exe -NoProfile -NonInteractive -File $script:Entry -Phase Start -Config $script:ExampleConfig -Root $root -Date 2027-02-01 -DryRun 2>&1
        $LASTEXITCODE | Should -Be 0
        Test-Path $root | Should -BeFalse
    }
}

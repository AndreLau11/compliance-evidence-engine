BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Coll = Join-Path $script:Dir 'collectors'
    New-FakeCollectors -Dir $script:Coll
    $script:Cal = Join-Path $script:Dir 'controls.json'
    New-TestCalendar -Path $script:Cal -CollectorsPath $script:Coll -Controls @(
        @{ id = 'M01'; name = 'Monthly day 1'; owner = 'Team A'; frequency = 'mensual'; day = 1; collector = 'ok-collector' }
        @{ id = 'M20'; name = 'Monthly day 20'; owner = 'Team B'; frequency = 'mensual'; day = 20; collector = 'ok-collector' }
    )
    $script:Root = Join-Path $script:Dir 'data'
    [void](Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01'))
    $script:Today = [datetime]'2026-10-21'
    $script:Status = @(Get-EvidenceStatus -CalendarPath $script:Cal -Root $script:Root -Date $script:Today)
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Send-EvidenceNotification: File provider' {
    It 'writes the message with the overdue and upcoming controls' {
        $n = Send-EvidenceNotification -Status $script:Status -Root $script:Root -Date $script:Today -To 'team@example.com'
        $n.Provider | Should -Be 'File'
        $n.Delivered | Should -BeTrue
        $n.Subject | Should -Match '1 overdue'
        Test-Path $n.Path | Should -BeTrue
        $text = Get-Content -LiteralPath $n.Path -Raw
        $text | Should -Match 'To: team@example.com'
        $text | Should -Match 'OVERDUE'
        $text | Should -Match 'M20 Monthly day 20'
        $text | Should -Match 'UPCOMING'
    }

    It 'sends nothing when there is nothing to report, unless -Always' {
        $quiet = @([pscustomobject]@{ ControlId = 'Q'; Name = 'Quiet'; Status = 'UpToDate'; LastResult = 'OK'; UpcomingSoon = $false; Attempts = 1; Owner = '' })
        Send-EvidenceNotification -Status $quiet -Root $script:Root -Date ([datetime]'2026-10-02') | Should -BeNullOrEmpty
        (Send-EvidenceNotification -Status $quiet -Root $script:Root -Date ([datetime]'2026-10-02') -Always).Delivered | Should -BeTrue
    }

    It 'accepts an explicit subject and body' {
        $n = Send-EvidenceNotification -Subject 'Hello' -Body 'World' -Root $script:Root
        (Get-Content -LiteralPath $n.Path -Raw) | Should -Match 'World'
    }

    It 'requires a subject and body (or a status)' {
        { Send-EvidenceNotification -Root $script:Root } | Should -Throw '*Pass -Status*'
    }
}

Describe 'Send-EvidenceNotification: pluggable providers (mocked)' {
    BeforeAll {
        Mock Send-CeeSmtpMessage {} -ModuleName ComplianceEvidence
        Mock Send-CeeOutlookMessage {} -ModuleName ComplianceEvidence
    }

    It 'Smtp hands the message to the SMTP provider and never touches Outlook' {
        $n = Send-EvidenceNotification -Status $script:Status -Date $script:Today -Provider Smtp -SmtpServer 'smtp.example.com' -SmtpPort 587 -UseSsl -To 'a@example.com', 'b@example.com' -From 'noreply@example.com'
        $n.Provider | Should -Be 'Smtp'
        Should -Invoke Send-CeeSmtpMessage -ModuleName ComplianceEvidence -Times 1 -Exactly -ParameterFilter {
            $Server -eq 'smtp.example.com' -and $Port -eq 587 -and $UseSsl -and $From -eq 'noreply@example.com' -and $To.Count -eq 2 -and $Subject -match 'overdue'
        }
        Should -Invoke Send-CeeOutlookMessage -ModuleName ComplianceEvidence -Times 0 -Exactly
    }

    It 'Smtp needs a server' {
        { Send-EvidenceNotification -Subject 's' -Body 'b' -Provider Smtp } | Should -Throw '*SmtpServer*'
    }

    It 'Outlook saves a DRAFT by default and only sends when asked' {
        [void](Send-EvidenceNotification -Subject 's' -Body 'b' -Provider Outlook)
        Should -Invoke Send-CeeOutlookMessage -ModuleName ComplianceEvidence -Times 1 -Exactly -ParameterFilter { $Mode -eq 'Draft' }
        [void](Send-EvidenceNotification -Subject 's' -Body 'b' -Provider Outlook -OutlookMode Send)
        Should -Invoke Send-CeeOutlookMessage -ModuleName ComplianceEvidence -Times 1 -Exactly -ParameterFilter { $Mode -eq 'Send' }
    }

    It 'Custom runs your own scriptblock' {
        $script:Got = $null
        $sb = { param($To, $Subject, $Body) $script:Got = "$Subject|$Body|$($To -join ',')" }
        [void](Send-EvidenceNotification -Subject 'S1' -Body 'B1' -To 'x@example.com' -Provider Custom -CustomProvider $sb)
        $script:Got | Should -Be 'S1|B1|x@example.com'
        { Send-EvidenceNotification -Subject 's' -Body 'b' -Provider Custom } | Should -Throw '*CustomProvider*'
    }
}

Describe 'Outlook provider off Windows' {
    It 'fails with a clear message instead of trying COM' {
        Mock Test-CeeWindows { $false } -ModuleName ComplianceEvidence
        { Send-EvidenceNotification -Subject 's' -Body 'b' -Provider Outlook } | Should -Throw '*only works on Windows*'
    }
}

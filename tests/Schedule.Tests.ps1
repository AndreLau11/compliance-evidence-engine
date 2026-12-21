BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Cal = Join-Path $script:Dir 'controls.json'
    New-TestCalendar -Path $script:Cal -Controls @(
        @{ id = 'D'; name = 'daily'; frequency = 'diaria'; collector = 'x' }
        @{ id = 'W1'; name = 'weekly monday'; frequency = 'semanal'; day = 'monday'; collector = 'x' }
        @{ id = 'W2'; name = 'weekly thursday'; frequency = 'weekly'; day = 4; collector = 'x' }
        @{ id = 'M1'; name = 'monthly 1'; frequency = 'mensual'; day = 1; collector = 'x' }
        @{ id = 'M2'; name = 'monthly last'; frequency = 'mensual'; day = 'last'; collector = 'x' }
        @{ id = 'Q'; name = 'quarterly'; frequency = 'trimestral'; day = 5; month = 2; collector = 'x' }
        @{ id = 'A'; name = 'annual'; frequency = 'anual'; day = 1; month = 12; collector = 'x' }
        @{ id = 'OFF'; name = 'off'; frequency = 'diaria'; collector = 'x'; enabled = $false }
    )
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Install-EvidenceSchedule -WhatIf' {
    BeforeAll {
        # Never touch the real scheduler: everything that registers is mocked, and we also count real tasks before/after.
        Mock Register-CeeTask {} -ModuleName ComplianceEvidence
        Mock Unregister-CeeTask {} -ModuleName ComplianceEvidence
        $script:RealBefore = -1
        if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) {
            try { $script:RealBefore = @(Get-ScheduledTask -TaskPath '\ComplianceEvidence\' -ErrorAction SilentlyContinue).Count } catch { $script:RealBefore = -1 }
        }
        $script:Plan = @(Install-EvidenceSchedule -CalendarPath $script:Cal -Root (Join-Path $script:Dir 'data') -WhatIf -IncludeNotify -Date ([datetime]'2026-10-01'))
    }

    It 'registers nothing' {
        Should -Invoke Register-CeeTask -ModuleName ComplianceEvidence -Times 0 -Exactly
        $script:Plan | ForEach-Object { $_.Action | Should -Be 'WhatIf' }
        if ($script:RealBefore -ge 0) {
            @(Get-ScheduledTask -TaskPath '\ComplianceEvidence\' -ErrorAction SilentlyContinue).Count | Should -Be $script:RealBefore
        }
    }

    It 'derives one task per frequency in the calendar, plus retry and notify' {
        ($script:Plan.TaskName | Sort-Object) | Should -Be @('Evidence-Annual', 'Evidence-Daily', 'Evidence-Monthly', 'Evidence-Notify', 'Evidence-Quarterly', 'Evidence-Retry', 'Evidence-Weekly')
    }

    It 'every task XML is well formed and runs the entry script with the right mode' {
        foreach ($p in $script:Plan) {
            $xml = [xml]$p.Xml
            $xml.Task.Actions.Exec.Command | Should -Not -BeNullOrEmpty
            $p.Arguments | Should -Match 'Invoke-Evidence\.ps1'
            $p.Arguments | Should -Match '-Mode (Run|Retry|Notify)'
        }
        ($script:Plan | Where-Object TaskName -eq 'Evidence-Weekly').Arguments | Should -Match '-Frequency Weekly'
        ($script:Plan | Where-Object TaskName -eq 'Evidence-Retry').Arguments | Should -Match '-LockWaitSeconds 3600'
    }

    It 'builds triggers from the days and months of the controls' {
        $weekly = [xml](($script:Plan | Where-Object TaskName -eq 'Evidence-Weekly').Xml)
        $days = $weekly.Task.Triggers.CalendarTrigger.ScheduleByWeek.DaysOfWeek.ChildNodes.LocalName
        ($days | Sort-Object) | Should -Be @('Monday', 'Thursday')

        $monthly = [xml](($script:Plan | Where-Object TaskName -eq 'Evidence-Monthly').Xml)
        $d = $monthly.Task.Triggers.CalendarTrigger.ScheduleByMonth.DaysOfMonth.ChildNodes | ForEach-Object { $_.InnerText }
        ($d | Sort-Object) | Should -Be @('1', 'Last')

        $quarterly = [xml](($script:Plan | Where-Object TaskName -eq 'Evidence-Quarterly').Xml)
        $m = $quarterly.Task.Triggers.CalendarTrigger.ScheduleByMonth.Months.ChildNodes.LocalName
        ($m | Sort-Object) | Should -Be @('August', 'February', 'May', 'November')

        $annual = [xml](($script:Plan | Where-Object TaskName -eq 'Evidence-Annual').Xml)
        $annual.Task.Triggers.CalendarTrigger.ScheduleByMonth.Months.ChildNodes.LocalName | Should -Be 'December'
    }

    It 'uses the requested times and does not create a task for disabled-only frequencies' {
        $plan = @(Install-EvidenceSchedule -CalendarPath $script:Cal -Root (Join-Path $script:Dir 'data') -WhatIf -RunAt '06:30' -RetryAt '12:15' -Date ([datetime]'2026-10-01'))
        ($plan | Where-Object TaskName -eq 'Evidence-Daily').Xml | Should -Match '2026-10-01T06:30:00'
        ($plan | Where-Object TaskName -eq 'Evidence-Retry').Xml | Should -Match '2026-10-01T12:15:00'
        $plan.TaskName | Should -Not -Contain 'Evidence-Notify'
        Should -Invoke Register-CeeTask -ModuleName ComplianceEvidence -Times 0 -Exactly
    }

    It 'rejects an invalid time' {
        { Install-EvidenceSchedule -CalendarPath $script:Cal -WhatIf -RunAt '25:99' } | Should -Throw '*Invalid time*'
    }

    It '-Uninstall -WhatIf removes nothing' {
        $r = @(Install-EvidenceSchedule -CalendarPath $script:Cal -Uninstall -WhatIf)
        $r.Count | Should -BeGreaterThan 3
        Should -Invoke Unregister-CeeTask -ModuleName ComplianceEvidence -Times 0 -Exactly
    }
}

Describe 'Install-EvidenceSchedule (registration path, with the scheduler mocked)' {
    BeforeAll {
        Mock Register-CeeTask {} -ModuleName ComplianceEvidence
        Mock Unregister-CeeTask {} -ModuleName ComplianceEvidence
        Mock Test-CeeWindows { $true } -ModuleName ComplianceEvidence
    }

    It 'calls the registration wrapper once per planned task, under the requested folder' {
        $r = @(Install-EvidenceSchedule -CalendarPath $script:Cal -Root (Join-Path $script:Dir 'data') -TaskPath 'Custom' -Confirm:$false)
        $r.Count | Should -Be 6
        ($r | ForEach-Object Action | Sort-Object -Unique) | Should -Be 'Registered'
        Should -Invoke Register-CeeTask -ModuleName ComplianceEvidence -Times 6 -Exactly -ParameterFilter { $TaskPath -eq '\Custom\' }
    }

    It 'unregisters every known task name with -Uninstall' {
        [void](Install-EvidenceSchedule -CalendarPath $script:Cal -Uninstall -Confirm:$false)
        Should -Invoke Unregister-CeeTask -ModuleName ComplianceEvidence -Times 7 -Exactly
    }
}

Describe 'Install-EvidenceSchedule on a non-Windows host' {
    BeforeAll {
        Mock Register-CeeTask {} -ModuleName ComplianceEvidence
        Mock Test-CeeWindows { $false } -ModuleName ComplianceEvidence
    }

    It 'refuses to register but -WhatIf still works' {
        { Install-EvidenceSchedule -CalendarPath $script:Cal -Confirm:$false } | Should -Throw '*only available on Windows*'
        { Install-EvidenceSchedule -CalendarPath $script:Cal -WhatIf } | Should -Not -Throw
        Should -Invoke Register-CeeTask -ModuleName ComplianceEvidence -Times 0 -Exactly
    }
}

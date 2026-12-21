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
        @{ id = 'WMON'; name = 'Weekly Monday'; frequency = 'semanal'; day = 'monday'; collector = 'ok-collector' }
        @{ id = 'FAIL'; name = 'Monthly failing'; frequency = 'mensual'; day = 1; collector = 'fail-collector' }
        @{ id = 'OFF'; name = 'Disabled'; frequency = 'mensual'; day = 1; collector = 'ok-collector'; enabled = $false }
    )
    $script:Root = Join-Path $script:Dir 'data'
    # 2026-10-01: M01, FAIL (day 1). 2026-10-19 (Monday): WMON.
    [void](Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01'))
    [void](Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-19'))
    $script:Today = [datetime]'2026-10-21'
    $script:S = @(Get-EvidenceStatus -CalendarPath $script:Cal -Root $script:Root -Date $script:Today)
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Get-EvidenceStatus' {
    It 'marks finished periods as UpToDate' {
        ($script:S | Where-Object ControlId -eq 'M01').Status | Should -Be 'UpToDate'
        ($script:S | Where-Object ControlId -eq 'WMON').Status | Should -Be 'UpToDate'
    }

    It 'marks an occurrence that never ran as Overdue with the days late' {
        $m20 = $script:S | Where-Object ControlId -eq 'M20'
        $m20.Status | Should -Be 'Overdue'
        $m20.DaysOverdue | Should -Be 1
        $m20.LastDue.ToString('yyyy-MM-dd') | Should -Be '2026-10-20'
    }

    It 'marks a failed period as Overdue and shows the last result' {
        $f = $script:S | Where-Object ControlId -eq 'FAIL'
        $f.Status | Should -Be 'Overdue'
        $f.LastResult | Should -Be 'FAILED'
        $f.Attempts | Should -Be 1
        $f.DaysOverdue | Should -Be 20
    }

    It 'ignores occurrences before -Since (reported as NotStarted)' {
        $s = @(Get-EvidenceStatus -CalendarPath $script:Cal -Root (Join-Path $script:Dir 'empty') -Date $script:Today -Since ([datetime]'2026-10-20'))
        ($s | Where-Object ControlId -eq 'M01').Status | Should -Be 'NotStarted'
        ($s | Where-Object ControlId -eq 'M20').Status | Should -Be 'Overdue'
    }

    It 'ignores disabled controls' {
        $script:S.ControlId | Should -Not -Contain 'OFF'
    }

    It 'marks today''s pending occurrence as DueToday, not Overdue' {
        $s = @(Get-EvidenceStatus -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-20'))
        ($s | Where-Object ControlId -eq 'M20').Status | Should -Be 'DueToday'
    }

    It 'computes the next due date and flags what is coming soon' {
        $m01 = $script:S | Where-Object ControlId -eq 'M01'
        $m01.NextDue.ToString('yyyy-MM-dd') | Should -Be '2026-11-01'
        $m01.DaysToNext | Should -Be 11
        $m01.UpcomingSoon | Should -BeTrue
        $short = @(Get-EvidenceStatus -CalendarPath $script:Cal -Root $script:Root -Date $script:Today -UpcomingDays 5)
        ($short | Where-Object ControlId -eq 'M01').UpcomingSoon | Should -BeFalse
        ($short | Where-Object ControlId -eq 'WMON').UpcomingSoon | Should -BeTrue
    }

    It 'a period finished earlier in the period counts as UpToDate' {
        $root2 = Join-Path $script:Dir 'data2'
        [void](Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root2 -Date ([datetime]'2026-10-01') -ControlId 'M20')
        ((Get-EvidenceStatus -CalendarPath $script:Cal -Root $root2 -Date ([datetime]'2026-10-21')) | Where-Object ControlId -eq 'M20').Status | Should -Be 'UpToDate'
    }

    It 'renders a Markdown note with overdue, upcoming and up-to-date sections, and can write it to a file' {
        $out = Join-Path $script:Dir 'status.md'
        $md = Get-EvidenceStatus -CalendarPath $script:Cal -Root $script:Root -Date $script:Today -AsMarkdown -OutFile $out
        $md | Should -Match '# Evidence status - 2026-10-21'
        $md | Should -Match '## Overdue'
        $md | Should -Match '\| M20 \|'
        $md | Should -Match '1 d late'
        $md | Should -Match '## Upcoming'
        $md | Should -Match '## Up to date'
        Test-Path $out | Should -BeTrue
        (Get-Content -LiteralPath $out -Raw) | Should -Be $md
    }
}

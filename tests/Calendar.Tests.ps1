BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Cal = Join-Path $script:Dir 'controls.json'
    New-TestCalendar -Path $script:Cal -Controls @(
        @{ id = 'D'; name = 'daily'; frequency = 'diaria'; collector = 'x' }
        @{ id = 'W'; name = 'weekly monday'; frequency = 'semanal'; day = 'lunes'; collector = 'x' }
        @{ id = 'M15'; name = 'monthly 15'; frequency = 'mensual'; day = 15; collector = 'x' }
        @{ id = 'MLAST'; name = 'monthly last'; frequency = 'monthly'; day = 'last'; collector = 'x' }
        @{ id = 'Q1'; name = 'quarterly first month'; frequency = 'trimestral'; day = 1; month = 1; collector = 'x' }
        @{ id = 'Q2'; name = 'quarterly second month'; frequency = 'quarterly'; day = 10; month = 2; collector = 'x' }
        @{ id = 'A'; name = 'annual dec 1'; frequency = 'anual'; day = 1; month = 12; collector = 'x' }
        @{ id = 'OFF'; name = 'disabled'; frequency = 'diaria'; collector = 'x'; enabled = $false }
    )
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Calendar: what is due today' {
    It 'on <Date> the due controls are <Expected>' -ForEach @(
        @{ Date = '2026-10-01'; Expected = 'D,Q1' }
        @{ Date = '2026-10-05'; Expected = 'D,W' }
        @{ Date = '2026-10-15'; Expected = 'D,M15' }
        @{ Date = '2026-02-28'; Expected = 'D,MLAST' }
        @{ Date = '2028-02-29'; Expected = 'D,MLAST' }
        @{ Date = '2026-10-31'; Expected = 'D,MLAST' }
        @{ Date = '2026-12-01'; Expected = 'A,D' }
        @{ Date = '2026-11-10'; Expected = 'D,Q2' }
        @{ Date = '2026-07-01'; Expected = 'D,Q1' }
        @{ Date = '2026-05-05'; Expected = 'D' }
    ) {
        $due = @(Get-EvidenceDueControls -CalendarPath $script:Cal -Date ([datetime]$Date))
        (($due | ForEach-Object { $_.Id } | Sort-Object) -join ',') | Should -Be $Expected
    }

    It 'never returns disabled controls' {
        @(Get-EvidenceDueControls -CalendarPath $script:Cal -Date ([datetime]'2026-10-01')).Id | Should -Not -Contain 'OFF'
    }

    It 'filters by frequency' {
        $due = @(Get-EvidenceDueControls -CalendarPath $script:Cal -Date ([datetime]'2026-10-05') -Frequency Weekly)
        $due.Id | Should -Be @('W')
    }

    It 'accepts Spanish and English frequency names and normalises them' {
        $cal = Get-EvidenceCalendar -Path $script:Cal
        ($cal.Controls | Where-Object Id -eq 'M15').Frequency | Should -Be 'Monthly'
        ($cal.Controls | Where-Object Id -eq 'Q2').Frequency | Should -Be 'Quarterly'
        ($cal.Controls | Where-Object Id -eq 'W').Day | Should -Be 1
    }
}

Describe 'Calendar: validation' {
    It 'rejects <Case>' -ForEach @(
        @{ Case = 'an unknown frequency'; Control = @{ id = 'X1'; name = 'n'; frequency = 'yearlyish'; collector = 'c' } }
        @{ Case = 'a missing collector'; Control = @{ id = 'X2'; name = 'n'; frequency = 'daily' } }
        @{ Case = 'a bad id'; Control = @{ id = '../evil'; name = 'n'; frequency = 'daily'; collector = 'c' } }
        @{ Case = 'a collector with a path'; Control = @{ id = 'X3'; name = 'n'; frequency = 'daily'; collector = '../x' } }
        @{ Case = 'a quarterly month outside 1..3'; Control = @{ id = 'X4'; name = 'n'; frequency = 'quarterly'; month = 5; collector = 'c' } }
        @{ Case = 'day 40'; Control = @{ id = 'X5'; name = 'n'; frequency = 'monthly'; day = 40; collector = 'c' } }
    ) {
        $p = Join-Path $script:Dir ('bad-' + [Guid]::NewGuid().ToString('N') + '.json')
        New-TestCalendar -Path $p -Controls @($Control)
        { Get-EvidenceCalendar -Path $p } | Should -Throw
    }

    It 'rejects duplicate ids' {
        $p = Join-Path $script:Dir 'dup.json'
        New-TestCalendar -Path $p -Controls @(
            @{ id = 'A'; name = 'n'; frequency = 'daily'; collector = 'c' }
            @{ id = 'A'; name = 'm'; frequency = 'daily'; collector = 'c' }
        )
        { Get-EvidenceCalendar -Path $p } | Should -Throw '*Duplicate*'
    }

    It 'the example calendar shipped with the repo is valid' {
        $cal = Get-EvidenceCalendar -Path (Join-Path $script:RepoRoot 'controls.example.json')
        $cal.Controls.Count | Should -BeGreaterThan 3
        ($cal.Controls.Frequency | Sort-Object -Unique) | Should -Be @('Annual', 'Daily', 'Monthly', 'Quarterly', 'Weekly')
    }
}

Describe 'Calendar: period keys' {
    It 'builds one key per period' {
        InModuleScope ComplianceEvidence {
            $d = [datetime]'2026-10-07'
            Get-CeePeriodKey -Control ([pscustomobject]@{ Frequency = 'Daily' }) -Occurrence $d | Should -Be '2026-10-07'
            Get-CeePeriodKey -Control ([pscustomobject]@{ Frequency = 'Weekly' }) -Occurrence $d | Should -Be 'W2026-10-05'
            Get-CeePeriodKey -Control ([pscustomobject]@{ Frequency = 'Monthly' }) -Occurrence $d | Should -Be '2026-10'
            Get-CeePeriodKey -Control ([pscustomobject]@{ Frequency = 'Quarterly' }) -Occurrence $d | Should -Be '2026-Q4'
            Get-CeePeriodKey -Control ([pscustomobject]@{ Frequency = 'Annual' }) -Occurrence $d | Should -Be '2026'
        }
    }
}

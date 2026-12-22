BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
}
AfterAll { Exit-IsolatedEnvironment $script:Env }

Describe 'Invoke-EvidenceRun: evidence and manifest' {
    BeforeAll {
        $script:Dir = New-TestDirectory
        $script:Coll = Join-Path $script:Dir 'collectors'
        New-FakeCollectors -Dir $script:Coll
        $script:Cal = Join-Path $script:Dir 'controls.json'
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Coll -Controls @(
            @{ id = 'CTRL-A'; name = 'Monthly ok'; framework = 'A.5.18'; owner = 'Team A'; frequency = 'mensual'; day = 1; collector = 'ok-collector'; parameters = @{ text = 'world' } }
            @{ id = 'CTRL-F'; name = 'Monthly failing'; frequency = 'mensual'; day = 1; collector = 'fail-collector' }
        )
        $script:Root = Join-Path $script:Dir 'data'
        $script:Day = [datetime]'2026-10-01'
        $script:Res = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date $script:Day)
    }
    AfterAll { Remove-TestDirectory $script:Dir }

    It 'runs the due controls and reports each result' {
        $script:Res.Count | Should -Be 2
        ($script:Res | Where-Object ControlId -eq 'CTRL-A').Result | Should -Be 'OK'
        ($script:Res | Where-Object ControlId -eq 'CTRL-F').Result | Should -Be 'FAILED'
    }

    It 'stores the evidence in a control/date folder with a manifest' {
        $folder = Join-Path $script:Root 'evidence/CTRL-A/2026-10-01'
        Test-Path (Join-Path $folder 'data.txt') | Should -BeTrue
        Test-Path (Join-Path $folder 'manifest.json') | Should -BeTrue
        (Get-Content -LiteralPath (Join-Path $folder 'data.txt') -Raw) | Should -Be 'hello world'
    }

    It 'seals every file with its SHA-256 and records time, collector version and result' {
        $m = Get-Content -LiteralPath (Join-Path $script:Root 'evidence/CTRL-A/2026-10-01/manifest.json') -Raw | ConvertFrom-Json
        $m.controlId | Should -Be 'CTRL-A'
        $m.result | Should -Be 'OK'
        $m.collector.name | Should -Be 'ok-collector'
        $m.collector.version | Should -Be '9.9.9'
        $m.findings | Should -Be 2
        $m.period | Should -Be '2026-10'
        $m.framework | Should -Be 'A.5.18'
        [string]$m.startedUtc | Should -Not -BeNullOrEmpty
        @($m.files).Count | Should -Be 3
        foreach ($f in $m.files) {
            $expected = (Get-FileHash -LiteralPath (Join-Path $script:Root ('evidence/CTRL-A/2026-10-01/' + $f.path)) -Algorithm SHA256).Hash.ToLowerInvariant()
            $f.sha256 | Should -Be $expected
        }
    }

    It 'leaves a FAILED manifest with the error when a collector throws' {
        $m = Get-Content -LiteralPath (Join-Path $script:Root 'evidence/CTRL-F/2026-10-01/manifest.json') -Raw | ConvertFrom-Json
        $m.result | Should -Be 'FAILED'
        $m.error | Should -Match 'simulated AccessDenied'
    }

    It 'writes a log per run' {
        $logs = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'logs') -Filter 'run-*.log')
        $logs.Count | Should -BeGreaterOrEqual 1
        (Get-Content -LiteralPath $logs[0].FullName -Raw) | Should -Match 'CTRL-A'
    }

    It 'skips a control that is already OK in its period, and -Force repeats it without overwriting' {
        $again = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date $script:Day -ControlId 'CTRL-A')
        $again[0].Result | Should -Be 'SKIPPED'
        $forced = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date $script:Day -ControlId 'CTRL-A' -Force)
        $forced[0].Result | Should -Be 'OK'
        Test-Path (Join-Path $script:Root 'evidence/CTRL-A/2026-10-01_2/manifest.json') | Should -BeTrue
        Test-Path (Join-Path $script:Root 'evidence/CTRL-A/2026-10-01/manifest.json') | Should -BeTrue
    }

    It 'runs nothing on a day with no due controls' {
        @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-02')).Count | Should -Be 0
    }

    It 'rejects an unknown -ControlId' {
        { Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -ControlId 'NOPE' } | Should -Throw '*Unknown control*'
    }
}

Describe 'Invoke-EvidenceRun: concurrent run lock and retry' {
    BeforeAll {
        $script:Dir = New-TestDirectory
        $script:Coll = Join-Path $script:Dir 'collectors'
        New-FakeCollectors -Dir $script:Coll
        $script:Cal = Join-Path $script:Dir 'controls.json'
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Coll -Controls @(
            @{ id = 'CTRL-A'; name = 'Monthly ok'; frequency = 'mensual'; day = 1; collector = 'ok-collector' }
        )
    }
    AfterAll { Remove-TestDirectory $script:Dir }

    It 'does not lose the run when another one holds the lock: marks LOCKED, and the retry runs it later' {
        $root = Join-Path $script:Dir 'data-lock'
        New-Item -ItemType Directory -Force -Path (Join-Path $root 'state') | Out-Null
        $held = [IO.File]::Open((Join-Path $root 'state/run.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $res = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01'))
        } finally { $held.Dispose() }
        $res[0].Result | Should -Be 'LOCKED'
        Test-Path (Join-Path $root 'evidence/CTRL-A') | Should -BeFalse
        $state = Get-Content -LiteralPath (Join-Path $root 'state/CTRL-A__2026-10.json') -Raw | ConvertFrom-Json
        $state.result | Should -Be 'LOCKED'
        $log = @(Get-ChildItem -LiteralPath (Join-Path $root 'logs') -Filter 'run-*.log')[0]
        (Get-Content -LiteralPath $log.FullName -Raw) | Should -Match 'Another run is in progress'

        $retry = @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-02'))
        $retry[0].ControlId | Should -Be 'CTRL-A'
        $retry[0].Result | Should -Be 'OK'
        $manifest = Get-Content -LiteralPath (Join-Path $root 'evidence/CTRL-A/2026-10-02/manifest.json') -Raw | ConvertFrom-Json
        $manifest.period | Should -Be '2026-10'
    }

    It 'waits for the lock with -LockWaitSeconds and still reports LOCKED if it is never released' {
        $root = Join-Path $script:Dir 'data-wait'
        New-Item -ItemType Directory -Force -Path (Join-Path $root 'state') | Out-Null
        $held = [IO.File]::Open((Join-Path $root 'state/run.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $res = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01') -LockWaitSeconds 1)
            $sw.Stop()
        } finally { $held.Dispose() }
        $res[0].Result | Should -Be 'LOCKED'
        $sw.Elapsed.TotalSeconds | Should -BeGreaterOrEqual 0.9
    }

    It 'a second PowerShell process holding the lock blocks the run (LOCKED)' {
        $root = Join-Path $script:Dir 'data-proc'
        $proc = Start-LockHolder -Root $root -Seconds 8
        try {
            $res = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01'))
            $res[0].Result | Should -Be 'LOCKED'
        } finally {
            if (-not $proc.HasExited) { $proc.Kill() }
            $proc.WaitForExit()
        }
    }

    It 'takes the lock as soon as the other process releases it while waiting' {
        $root = Join-Path $script:Dir 'data-proc2'
        $proc = Start-LockHolder -Root $root -Seconds 3
        try {
            $res = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01') -LockWaitSeconds 60)
            $res[0].Result | Should -Be 'OK'
        } finally {
            if (-not $proc.HasExited) { $proc.Kill() }
            $proc.WaitForExit()
        }
    }
}

Describe 'Invoke-EvidenceRetry' {
    BeforeAll {
        $script:Dir = New-TestDirectory
        $script:Coll = Join-Path $script:Dir 'collectors'
        New-FakeCollectors -Dir $script:Coll
        $script:Marker = Join-Path $script:Dir 'fail.marker'
        $script:Cal = Join-Path $script:Dir 'controls.json'
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Coll -Controls @(
            @{ id = 'CTRL-FLAKY'; name = 'Flaky monthly'; frequency = 'mensual'; day = 1; collector = 'flaky-collector'; parameters = @{ failMarker = $script:Marker } }
        )
        $script:Root = Join-Path $script:Dir 'data'
    }
    AfterAll { Remove-TestDirectory $script:Dir }

    It 'does not retry on the day itself, only from the next day, and stops after the first success' {
        Set-Content -LiteralPath $script:Marker -Value 'fail'
        $first = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01'))
        $first[0].Result | Should -Be 'FAILED'
        @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01') -Since ([datetime]'2026-10-01')).Count | Should -Be 0

        $r2 = @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-02'))
        $r2[0].Result | Should -Be 'FAILED'
        $r2[0].Attempt | Should -Be 2

        Remove-Item -LiteralPath $script:Marker
        $r3 = @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-03'))
        $r3[0].Result | Should -Be 'OK'
        $r3[0].Attempt | Should -Be 3
        $m = Get-Content -LiteralPath (Join-Path $script:Root 'evidence/CTRL-FLAKY/2026-10-03/manifest.json') -Raw | ConvertFrom-Json
        $m.period | Should -Be '2026-10'
        $m.collector.version | Should -Be '1.2.3'

        @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-04')).Count | Should -Be 0
    }

    It 'gives up after -MaxAttempts and says so' {
        $root = Join-Path $script:Dir 'data-giveup'
        Set-Content -LiteralPath $script:Marker -Value 'fail'
        [void](Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01'))
        [void](Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-02') -MaxAttempts 2)
        $r = @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-03') -MaxAttempts 2)
        $r[0].Result | Should -Be 'GAVE_UP'
        Remove-Item -LiteralPath $script:Marker
    }

    It 'treats a period that never ran as missed, unless it is before -Since' {
        $root = Join-Path $script:Dir 'data-missed'
        @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-05') -Since ([datetime]'2026-10-02')).Count | Should -Be 0
        $r = @(Invoke-EvidenceRetry -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-05'))
        $r[0].Result | Should -Be 'OK'
    }
}

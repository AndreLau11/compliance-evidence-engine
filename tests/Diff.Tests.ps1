BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-FindingsCollector -Dir $script:Collectors
    $script:Cal = Join-Path $script:Dir 'controls.json'
    $script:Root = Join-Path $script:Dir 'root'
    function Invoke-Day {
        param([string]$Day, $Items, $Coverage = 100)
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Collectors -Controls @(
            @{ id = 'D-1'; name = 'diario'; frequency = 'diaria'; collector = 'findings-collector'; parameters = @{ items = @($Items); coverage = $Coverage } })
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]$Day) | Out-Null
    }
    $a = @{ resource = 'a'; finding = 'f'; severity = 'low' }
    $b = @{ resource = 'b'; finding = 'f'; severity = 'medium' }
    $c = @{ resource = 'c'; finding = 'f'; severity = 'high' }
    Invoke-Day '2026-10-01' @($a, $b) 90
    Invoke-Day '2026-10-02' @($a, $b) 90
    Invoke-Day '2026-10-03' @(@{ resource = 'a'; finding = 'f'; severity = 'high' }, $c) 95
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Diff contra la corrida anterior' {
    It 'la primera evidencia reporta todo como nuevo y sin anterior' {
        $d = @(Get-EvidenceDiff -Root $script:Root -All)[0]
        $d.HasPrevious | Should -BeFalse
        $d.NewCount | Should -Be 2
    }
    It 'dos corridas con los mismos hallazgos son identicas' {
        $d = @(Get-EvidenceDiff -Root $script:Root -All)[1]
        $d.HasPrevious | Should -BeTrue
        $d.Identical | Should -BeTrue
        $d.PersistentCount | Should -Be 2
        $d.NewCount | Should -Be 0
    }
    It 'detecta nuevos, resueltos, persistentes y los que empeoraron' {
        $d = @(Get-EvidenceDiff -Root $script:Root)[0]      # la ultima
        $d.Date | Should -Be '2026-10-03'
        $d.PreviousDate | Should -Be '2026-10-02'
        $d.NewCount | Should -Be 1
        $d.New[0].resource | Should -Be 'c'
        $d.ResolvedCount | Should -Be 1
        $d.Resolved[0].resource | Should -Be 'b'
        $d.PersistentCount | Should -Be 1
        $d.WorsenedCount | Should -Be 1          # a: low -> high
        $d.CoverageDeltaPct | Should -Be 5
        $d.Identical | Should -BeFalse
    }
    It 'el manifiesto guarda el resumen del diff' {
        $f = Get-ChildItem -LiteralPath (Join-Path $script:Root 'evidence/D-1') -Directory | Sort-Object Name | Select-Object -Last 1
        $m = [IO.File]::ReadAllText((Join-Path $f.FullName 'manifest.json')) | ConvertFrom-Json
        $m.diff.new | Should -Be 1
        $m.diff.resolved | Should -Be 1
        $m.diff.worsened | Should -Be 1
        $m.diff.previous | Should -Be 'evidence/D-1/2026-10-02'
    }
    It 'una corrida fallida no es la base de comparacion' {
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Collectors -Controls @(@{ id = 'D-1'; name = 'x'; frequency = 'diaria'; collector = 'no-existe' })
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-04') | Out-Null
        Invoke-Day '2026-10-05' @(@{ resource = 'c'; finding = 'f'; severity = 'high' })
        $d = @(Get-EvidenceDiff -Root $script:Root)[0]
        $d.PreviousDate | Should -Be '2026-10-03'
    }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-FindingsCollector -Dir $script:Collectors
    $script:Cal = Join-Path $script:Dir 'controls.json'
    $script:Day = [datetime]'2026-10-01'

    # Control con reglas: critico/alto => No cumple; cualquier hallazgo => Parcial; cobertura minima 90.
    function New-VerdictCalendar {
        param($Items = @(), $Coverage = 100, $Rules)
        if (-not $Rules) {
            $Rules = @(
                @{ type = 'maxFindings'; severity = @('critical', 'high'); value = 0; onFail = 'noCumple' }
                @{ type = 'maxFindings'; value = 0; onFail = 'parcial' }
                @{ type = 'minCoveragePct'; value = 90 }
            )
        }
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Collectors -Controls @(
            @{ id = 'V-1'; name = 'control con reglas'; frequency = 'mensual'; day = 1; collector = 'findings-collector'; owner = 'Equipo'
                parameters = @{ items = @($Items); coverage = $Coverage }; verdict = @{ rules = @($Rules) }
            }
        )
    }
    function Invoke-Once { param([string]$Name) $r = Join-Path $script:Dir $Name; Invoke-EvidenceRun -CalendarPath $script:Cal -Root $r -Date $script:Day -Force | Out-Null; return $r }
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Veredicto: validacion de reglas' {
    It 'rechaza un tipo de regla desconocido' {
        New-VerdictCalendar -Rules @(@{ type = 'inventada'; value = 1 })
        { Get-EvidenceCalendar -Path $script:Cal } | Should -Throw '*desconocida*'
    }
    It 'exige un valor numerico' {
        New-VerdictCalendar -Rules @(@{ type = 'maxFindings'; value = 'x' })
        { Get-EvidenceCalendar -Path $script:Cal } | Should -Throw '*numérico*'
    }
    It 'exige onFail valido y severidad conocida' {
        New-VerdictCalendar -Rules @(@{ type = 'maxFindings'; value = 0; onFail = 'quiza' })
        { Get-EvidenceCalendar -Path $script:Cal } | Should -Throw '*onFail*'
        New-VerdictCalendar -Rules @(@{ type = 'maxFindings'; value = 0; severity = @('grave') })
        { Get-EvidenceCalendar -Path $script:Cal } | Should -Throw '*severidad*'
    }
    It 'maxMetric necesita el nombre de la metrica' {
        New-VerdictCalendar -Rules @(@{ type = 'maxMetric'; value = 0 })
        { Get-EvidenceCalendar -Path $script:Cal } | Should -Throw '*metric*'
    }
}

Describe 'Veredicto: evaluacion y manifiesto' {
    It '<Nombre>: <Esperado>' -ForEach @(
        @{ Nombre = 'sin hallazgos'; Items = @(); Coverage = 100; Esperado = 'Cumple' }
        @{ Nombre = 'un hallazgo medio'; Items = @(@{ resource = 'a'; finding = 'f'; severity = 'medium' }); Coverage = 100; Esperado = 'Parcial' }
        @{ Nombre = 'un hallazgo alto'; Items = @(@{ resource = 'a'; finding = 'f'; severity = 'high' }); Coverage = 100; Esperado = 'NoCumple' }
        @{ Nombre = 'cobertura insuficiente'; Items = @(); Coverage = 80; Esperado = 'NoCumple' }
    ) {
        New-VerdictCalendar -Items $Items -Coverage $Coverage
        $root = Invoke-Once -Name ('v-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
        $m = Get-Content -LiteralPath (Get-ChildItem -LiteralPath $root -Recurse -Filter manifest.json | Select-Object -First 1).FullName -Raw | ConvertFrom-Json
        $m.verdict.status | Should -Be $Esperado
        @($m.verdict.rules).Count | Should -Be 3
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date $script:Day).Status | Should -Be $Esperado
    }

    It 'guarda findings.json sellado junto a la evidencia y la integridad sigue Valid' {
        New-VerdictCalendar -Items @(@{ resource = 'a'; finding = 'f'; severity = 'low' })
        $root = Invoke-Once -Name 'sellado'
        $folder = (Get-ChildItem -LiteralPath (Join-Path $root 'evidence/V-1') -Directory | Select-Object -First 1).FullName
        Test-Path (Join-Path $folder 'findings.json') | Should -BeTrue
        $m = Get-Content -LiteralPath (Join-Path $folder 'manifest.json') -Raw | ConvertFrom-Json
        @($m.files | Where-Object path -eq 'findings.json').Count | Should -Be 1
        (Test-EvidenceIntegrity -Root $root).Status | Should -Be 'Valid'
    }

    It 'una corrida FAILED siempre es No cumple' {
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Collectors -Controls @(
            @{ id = 'V-2'; name = 'falla'; frequency = 'mensual'; day = 1; collector = 'no-existe'; verdict = @{ rules = @(@{ type = 'maxFindings'; value = 99 }) } })
        $root = Join-Path $script:Dir 'fallida'
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date $script:Day | Out-Null
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date $script:Day).Status | Should -Be 'NoCumple'
    }

    It 'un control sin reglas queda en SinRegla (no se inventa un cumple)' {
        New-TestCalendar -Path $script:Cal -CollectorsPath $script:Collectors -Controls @(
            @{ id = 'V-3'; name = 'sin reglas'; frequency = 'mensual'; day = 1; collector = 'findings-collector' })
        $root = Invoke-Once -Name 'sinregla'
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date $script:Day).Status | Should -Be 'SinRegla'
    }

    It 'maxAgeDays envejece la evidencia al re-evaluar en una fecha posterior' {
        New-VerdictCalendar -Rules @(@{ type = 'maxAgeDays'; value = 35 })
        $root = Invoke-Once -Name 'edad'
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-20')).Status | Should -Be 'Cumple'
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-12-01')).Status | Should -Be 'NoCumple'
    }

    It 'con un recolector antiguo (solo cuenta de hallazgos) tambien hay veredicto' {
        $d = Join-Path $script:Dir 'old'; New-FakeCollectors -Dir $d
        New-TestCalendar -Path $script:Cal -CollectorsPath $d -Controls @(
            @{ id = 'V-4'; name = 'viejo'; frequency = 'mensual'; day = 1; collector = 'ok-collector'; parameters = @{ text = 'x' }; verdict = @{ rules = @(@{ type = 'maxFindings'; value = 0 }) } })
        $root = Invoke-Once -Name 'viejo'
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date $script:Day).Status | Should -Be 'NoCumple'
    }
}

Describe 'Eficacia por control (clausula 9.1)' {
    It 'calcula el porcentaje de evaluaciones que cumplieron' {
        $v = @(
            [pscustomobject]@{ ControlId = 'C1'; Name = 'n'; Date = '2026-10-01'; Status = 'Cumple' }
            [pscustomobject]@{ ControlId = 'C1'; Name = 'n'; Date = '2026-10-02'; Status = 'Cumple' }
            [pscustomobject]@{ ControlId = 'C1'; Name = 'n'; Date = '2026-10-03'; Status = 'Parcial' }
            [pscustomobject]@{ ControlId = 'C1'; Name = 'n'; Date = '2026-10-04'; Status = 'NoCumple' }
            [pscustomobject]@{ ControlId = 'C2'; Name = 'm'; Date = '2026-10-01'; Status = 'SinRegla' }
        )
        $e = @(Get-EvidenceEffectiveness -CalendarPath $script:Cal -Verdicts $v)
        $c1 = $e | Where-Object ControlId -eq 'C1'
        $c1.Evaluated | Should -Be 4
        $c1.EffectivenessPct | Should -Be 50
        $c1.WeightedPct | Should -Be 62.5
        $c1.LastStatus | Should -Be 'NoCumple'
        ($e | Where-Object ControlId -eq 'C2').EffectivenessPct | Should -BeNullOrEmpty
    }
}

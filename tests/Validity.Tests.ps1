BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-FindingsCollector -Dir $script:Collectors
    $script:Cal = Join-Path $script:Dir 'controls.json'
    New-TestCalendar -Path $script:Cal -CollectorsPath $script:Collectors -Controls @(
        @{ id = 'M-1'; name = 'mensual'; frequency = 'mensual'; day = 1; collector = 'findings-collector' }
        @{ id = 'D-1'; name = 'diario'; frequency = 'diaria'; collector = 'findings-collector' }
        @{ id = 'Q-1'; name = 'trimestral con gracia propia'; frequency = 'trimestral'; day = 1; month = 1; collector = 'findings-collector'; validity = @{ graceDays = 0; warnDays = 3 } }
        @{ id = 'N-1'; name = 'nunca corrio'; frequency = 'anual'; day = 1; month = 6; collector = 'findings-collector' }
    )
    $script:Root = Join-Path $script:Dir 'root'
    Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01') | Out-Null
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Vigencia de la evidencia' {
    It 'el manifiesto guarda "valida hasta" = corrida + frecuencia + gracia' {
        $m = { param($id) [IO.File]::ReadAllText((Get-ChildItem -LiteralPath (Join-Path $script:Root "evidence/$id") -Recurse -Filter manifest.json | Select-Object -First 1).FullName) | ConvertFrom-Json }
        # PowerShell 7 convierte las fechas ISO del JSON a DateTime; se normaliza para comparar igual en 5.1 y 7
        $day = { param($v) ([datetime]$v).ToString('yyyy-MM-dd') }
        & $day (& $m 'M-1').validity.validUntil | Should -Be '2026-11-06'     # 2026-11-01 + 5 dias de gracia
        & $day (& $m 'D-1').validity.validUntil | Should -Be '2026-10-03'     # 2026-10-02 + 1
        & $day (& $m 'Q-1').validity.validUntil | Should -Be '2027-01-01'     # +3 meses, gracia propia 0
        (& $m 'M-1').validity.graceDays | Should -Be 5
    }
    It 'cambia de Vigente a PorVencer a VENCIDA con el paso del tiempo' {
        $at = { param($d, $id) (Get-EvidenceValidity -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]$d) | Where-Object ControlId -eq $id).Status }
        & $at '2026-10-10' 'M-1' | Should -Be 'Vigente'
        & $at '2026-11-01' 'M-1' | Should -Be 'PorVencer'      # faltan 5 dias (<= 7)
        & $at '2026-11-06' 'M-1' | Should -Be 'PorVencer'      # ultimo dia valido
        & $at '2026-11-07' 'M-1' | Should -Be 'VENCIDA'
        & $at '2026-10-04' 'D-1' | Should -Be 'VENCIDA'
        & $at '2026-12-29' 'Q-1' | Should -Be 'PorVencer'      # warnDays propio = 3
        & $at '2026-11-15' 'Q-1' | Should -Be 'Vigente'
    }
    It 'un control que nunca corrio sale SinEvidencia' {
        (Get-EvidenceValidity -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-10') | Where-Object ControlId -eq 'N-1').Status | Should -Be 'SinEvidencia'
    }
    It 'una corrida fallida no extiende la vigencia' {
        $cal2 = Join-Path $script:Dir 'c2.json'
        New-TestCalendar -Path $cal2 -CollectorsPath $script:Collectors -Controls @(@{ id = 'F-1'; name = 'falla'; frequency = 'mensual'; day = 1; collector = 'no-existe' })
        $r2 = Join-Path $script:Dir 'r2'
        Invoke-EvidenceRun -CalendarPath $cal2 -Root $r2 -Date ([datetime]'2026-10-01') | Out-Null
        (Get-EvidenceValidity -CalendarPath $cal2 -Root $r2 -Date ([datetime]'2026-10-02')).Status | Should -Be 'SinEvidencia'
    }
    It 'el reporte Markdown lista vencidas y por vencer' {
        $md = Get-EvidenceValidity -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-11-07') -AsMarkdown
        $md | Should -Match '## Vencidas'
        $md | Should -Match 'M-1'
        $md | Should -Match 'Sin evidencia'
    }
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-FindingsCollector -Dir $script:Collectors
    $script:Cal = Join-Path $script:Dir 'controls.json'
    $script:Exc = Join-Path $script:Dir 'exceptions.csv'
    $script:Day = [datetime]'2026-10-01'
    function Set-Exceptions {
        param([string[]]$Lines)
        $head = 'ControlId,Resource,Finding,Reason,Requester,Approver,Created,Expires'
        [IO.File]::WriteAllText($script:Exc, (($head, $Lines) | ForEach-Object { $_ }) -join "`n", (New-Object Text.UTF8Encoding($false)))
    }
    # Un control con un unico hallazgo alto: sin excepcion = No cumple.
    New-TestCalendar -Path $script:Cal -CollectorsPath $script:Collectors -Controls @(
        @{ id = 'E-1'; name = 'con hallazgo'; frequency = 'mensual'; day = 1; collector = 'findings-collector'
            parameters = @{ items = @(@{ resource = 'svc-backup'; finding = 'access-key-1-unused'; severity = 'high' }) }
            verdict = @{ rules = @(@{ type = 'maxFindings'; value = 0; onFail = 'noCumple' }) } })
    # el calendario apunta al csv de la prueba
    $j = Get-Content -LiteralPath $script:Cal -Raw | ConvertFrom-Json
    $j.settings | Add-Member -NotePropertyName exceptionsFile -NotePropertyValue $script:Exc
    [IO.File]::WriteAllText($script:Cal, ($j | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Excepciones: estado y validacion' {
    It 'clasifica Vigente, Vencida, Futura e Invalida' {
        Set-Exceptions @(
            'E-1,a,*,motivo,Luis Gómez,Ana Pérez,2026-09-01,2026-12-31'
            'E-1,b,*,motivo,Luis Gómez,Ana Pérez,2026-01-01,2026-03-31'
            'E-1,c,*,motivo,Luis Gómez,Ana Pérez,2027-01-01,2027-03-31'
            'E-1,d,*,motivo,Luis Gómez,Luis Gómez,2026-09-01,2026-12-31'
            'E-1,e,*,motivo,Luis Gómez,,2026-09-01,2026-12-31'
            'E-1,f,*,motivo,Luis Gómez,Ana Pérez,2026-09-01,'
        )
        $r = @(Get-EvidenceException -Path $script:Exc -Date ([datetime]'2026-10-15'))
        ($r | Where-Object Resource -eq 'a').Status | Should -Be 'Vigente'
        ($r | Where-Object Resource -eq 'b').Status | Should -Be 'Vencida'
        ($r | Where-Object Resource -eq 'c').Status | Should -Be 'Futura'
        ($r | Where-Object Resource -eq 'd').Status | Should -Be 'Invalida'
        ($r | Where-Object Resource -eq 'd').InvalidReason | Should -BeLike '*misma persona*'
        ($r | Where-Object Resource -eq 'e').Status | Should -Be 'Invalida'
        ($r | Where-Object Resource -eq 'f').Status | Should -Be 'Invalida'
    }
    It 'marca las vigentes que vencen pronto' {
        Set-Exceptions @('E-1,a,*,m,Luis Gómez,Ana Pérez,2026-09-01,2026-10-20')
        (Get-EvidenceException -Path $script:Exc -Date ([datetime]'2026-10-10') -ExpiringInDays 14).ProximaAVencer | Should -BeTrue
        (Get-EvidenceException -Path $script:Exc -Date ([datetime]'2026-10-01') -ExpiringInDays 14).ProximaAVencer | Should -BeFalse
    }
    It 'sin archivo no hay excepciones' {
        @(Get-EvidenceException -Path (Join-Path $script:Dir 'no-existe.csv')).Count | Should -Be 0
    }
}

Describe 'Excepciones: efecto en el veredicto' {
    BeforeAll {
        Set-Exceptions @('E-1,svc-*,access-key-*,Rotacion pendiente,Luis Gómez,Ana Pérez,2026-09-15,2026-10-05')
        $script:Root = Join-Path $script:Dir 'exc-root'
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date $script:Day | Out-Null
    }
    It 'un hallazgo exceptuado y vigente no cuenta como No cumple (y queda registrado)' {
        $m = [IO.File]::ReadAllText((Get-ChildItem -LiteralPath $script:Root -Recurse -Filter manifest.json | Select-Object -First 1).FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $m.verdict.status | Should -Be 'Cumple'
        $m.verdict.findingsExcepted | Should -Be 1
        $m.verdict.excepted[0].approver | Should -Be 'Ana Pérez'
        $v = Get-EvidenceVerdict -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-03')
        $v.Status | Should -Be 'Cumple'
        $v.FindingsExcepted | Should -Be 1
    }
    It 'al vencer la excepcion el hallazgo vuelve a No cumple' {
        $v = Get-EvidenceVerdict -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-06')
        $v.Status | Should -Be 'NoCumple'
        $v.StoredStatus | Should -Be 'Cumple'
        $v.Changed | Should -BeTrue
        $v.ExpiredExceptionFindings | Should -Be 1
        $v.Note | Should -BeLike '*venció*'
    }
    It 'una excepcion invalida (el solicitante se aprueba a si mismo) no se aplica' {
        Set-Exceptions @('E-1,svc-*,*,Rotacion pendiente,Luis Gómez,Luis Gómez,2026-09-15,2026-12-31')
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-03')).Status | Should -Be 'NoCumple'
    }
    It 'una excepcion de otro control o de otro recurso no aplica' {
        Set-Exceptions @('OTRO,svc-*,*,m,Luis Gómez,Ana Pérez,2026-09-15,2026-12-31', 'E-1,otro-recurso,*,m,Luis Gómez,Ana Pérez,2026-09-15,2026-12-31')
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-03')).Status | Should -Be 'NoCumple'
    }
    It 'ControlId * cubre cualquier control' {
        Set-Exceptions @('*,svc-backup,*,m,Luis Gómez,Ana Pérez,2026-09-15,2026-12-31')
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-03')).Status | Should -Be 'Cumple'
    }
}

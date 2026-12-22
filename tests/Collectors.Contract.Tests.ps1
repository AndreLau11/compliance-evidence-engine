BeforeDiscovery {
    $script:CollectorCases = @(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'collectors') -Filter '*.ps1' |
            Where-Object { $_.Name -notlike '_*' } | ForEach-Object { @{ Name = $_.BaseName; File = $_.FullName } })
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

# Esta es la "prueba de plantilla": cualquier recolector nuevo que se deje en collectors/ entra aqui solo.
Describe 'Contrato de los recolectores: <Name>' -ForEach $script:CollectorCases {
    It 'se describe a si mismo con nombre = archivo, version x.y.z y permisos de solo lectura' {
        $d = & $File -Describe
        $d.Name | Should -Be $Name
        $d.Version | Should -Match '^\d+\.\d+\.\d+$'
        @($d.RequiredPermissions).Count | Should -BeGreaterThan 0
        foreach ($p in @($d.RequiredPermissions)) { $p | Should -Match '^[a-z0-9]+:(Describe|List|Get|Generate)[A-Za-z]+$' }
    }
    It 'declara los parametros del contrato' {
        $cmd = Get-Command $File
        foreach ($p in 'Parameters', 'OutputDirectory', 'Now', 'AwsInvoker', 'Describe') { $cmd.Parameters.Keys | Should -Contain $p }
    }
    It 'devuelve hallazgos con clave estable y metricas (FindingItems y Metrics)' -Skip:($Name -eq 'access-review-aws-iam') {
        $text = [IO.File]::ReadAllText($File)
        $text | Should -Match 'FindingItems\s*='
        $text | Should -Match 'Metrics\s*='
    }
    It 'solo usa operaciones de lectura contra AWS' {
        $ops = [regex]::Matches([IO.File]::ReadAllText($File), "-Operation\s+'([a-z0-9-]+)'") | ForEach-Object { $_.Groups[1].Value }
        foreach ($o in $ops) { $o | Should -Match '^(describe|list|get)-|^generate-credential-report$' }
    }
    It 'tiene fila en la tabla de marcos' {
        $map = InModuleScope ComplianceEvidence { (Import-CeeFrameworkMap -Path (Join-Path (Get-CeeDefaultFrameworksPath) 'evidence-map.csv')).Keys }
        $map | Should -Contain $Name
    }
}

Describe 'Plantilla de recolector (collectors/templates/collector-template.ps1)' {
    BeforeAll {
        # Se copia con otro nombre, tal como lo haria quien agrega una evidencia.
        $script:Coll = Join-Path $script:Dir 'collectors'
        New-Item -ItemType Directory -Force -Path $script:Coll | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:RealCollectors '_common.ps1') -Destination $script:Coll
        $tpl = [IO.File]::ReadAllText((Join-Path $script:RealCollectors 'templates/collector-template.ps1'), [Text.Encoding]::UTF8)
        [IO.File]::WriteAllText((Join-Path $script:Coll 'root-account-check.ps1'), $tpl.Replace("Name                = 'collector-template'", "Name                = 'root-account-check'"), (New-Object Text.UTF8Encoding($true)))
        $script:Cal = Join-Path $script:Dir 'controls.json'
        $ctl = @{ id = 'ROOT-1'; name = 'Cuenta raíz sin llaves y con MFA'; frequency = 'mensual'; day = 1; collector = 'root-account-check'; owner = 'Seguridad'
            verdict = @{ rules = @(@{ type = 'maxFindings'; severity = @('critical'); value = 0 }) } }
        [IO.File]::WriteAllText($script:Cal, (@{ settings = @{ collectorsPath = $script:Coll }; controls = @($ctl) } | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
        function New-SummaryAws { param($Mfa, $Keys) $r = [pscustomobject]@{ SummaryMap = [pscustomobject]@{ AccountMFAEnabled = $Mfa; AccountAccessKeysPresent = $Keys } }; return { param($Service, $Operation, $Arguments, $Region, $AwsProfile) $r }.GetNewClosure() }
    }
    It 'la plantilla cumple el contrato y corre de punta a punta con el motor' {
        $root = Join-Path $script:Dir 'ok'
        $res = @(Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01') -AwsInvoker (New-SummaryAws 1 0))
        $res[0].Result | Should -Be 'OK'
        (Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01')).Status | Should -Be 'Cumple'
        (Test-EvidenceChain -Root $root -Deep).Status | Should -Be 'Valid'
    }
    It 'y detecta una raiz sin MFA y con llave como No cumple' {
        $root = Join-Path $script:Dir 'mal'
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01') -AwsInvoker (New-SummaryAws 0 1) | Out-Null
        $v = Get-EvidenceVerdict -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01')
        $v.Status | Should -Be 'NoCumple'
        $v.FindingsNet | Should -Be 2
    }
}

Describe 'Agregar una evidencia = un bloque de config + -DryRun' {
    BeforeAll {
        $script:Coll2 = Join-Path $script:Dir 'collectors2'
        New-Item -ItemType Directory -Force -Path $script:Coll2 | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:RealCollectors '_common.ps1') -Destination $script:Coll2
        $tpl = [IO.File]::ReadAllText((Join-Path $script:RealCollectors 'templates/collector-template.ps1'), [Text.Encoding]::UTF8)
        [IO.File]::WriteAllText((Join-Path $script:Coll2 'root-account-check.ps1'), $tpl.Replace("Name                = 'collector-template'", "Name                = 'root-account-check'"), (New-Object Text.UTF8Encoding($true)))
        $script:Cal2 = Join-Path $script:Dir 'controls2.json'
        $ctl = @(
            @{ id = 'N-1'; name = 'bien configurado'; frequency = 'mensual'; day = 1; collector = 'root-account-check'; verdict = @{ rules = @(@{ type = 'maxFindings'; value = 0 }) } }
            @{ id = 'N-2'; name = 'sin reglas'; frequency = 'mensual'; day = 1; collector = 'root-account-check' }
            @{ id = 'N-3'; name = 'recolector inexistente'; frequency = 'mensual'; day = 1; collector = 'no-existe' }
        )
        [IO.File]::WriteAllText($script:Cal2, (@{ settings = @{ collectorsPath = $script:Coll2 }; controls = $ctl } | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
        $script:Root2 = Join-Path $script:Dir 'dry-root'
        $script:Plan = @(Invoke-EvidenceRun -CalendarPath $script:Cal2 -Root $script:Root2 -Date ([datetime]'2026-10-01') -DryRun)
    }
    It 'no llama a AWS ni escribe nada' {
        Test-Path $script:Root2 | Should -BeFalse
        $script:Plan.Count | Should -Be 3
        $script:Plan.Result | Should -Be @('DRYRUN', 'DRYRUN', 'DRYRUN')
    }
    It 'muestra permisos, reglas, vigencia y marcos del bloque nuevo' {
        $p = $script:Plan | Where-Object ControlId -eq 'N-1'
        $p.Ok | Should -BeTrue
        $p.RequiredPermissions | Should -Be @('iam:GetAccountSummary')
        $p.VerdictRules | Should -Be @('hallazgos <= 0')
        $p.ValidUntil | Should -Be '2026-11-06'
        $p.CollectorVersion | Should -Be '1.0.0'
    }
    It 'avisa lo que falta: sin reglas, sin mapeo a marcos' {
        $p = $script:Plan | Where-Object ControlId -eq 'N-2'
        ($p.Warnings -join ' ') | Should -Match 'sin reglas de veredicto'
        ($p.Warnings -join ' ') | Should -Match 'sin mapeo a marcos'
    }
    It 'marca como problema un recolector que no existe' {
        $p = $script:Plan | Where-Object ControlId -eq 'N-3'
        $p.Ok | Should -BeFalse
        ($p.Problems -join ' ') | Should -Match 'not found'
    }
    It 'todo recolector del repositorio aparece en controls.example.json (salvo el de revision de accesos)' {
        $used = @((Get-Content -LiteralPath (Join-Path $script:RepoRoot 'controls.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json).controls | ForEach-Object { $_.collector } | Sort-Object -Unique)
        foreach ($f in (Get-ChildItem -LiteralPath $script:RealCollectors -Filter '*.ps1' | Where-Object { $_.Name -notlike '_*' })) { if ($f.BaseName -ne 'access-review-aws-iam') { $used | Should -Contain $f.BaseName } }
    }
}

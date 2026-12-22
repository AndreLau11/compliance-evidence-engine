BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-FindingsCollector -Dir $script:Collectors
    [IO.File]::WriteAllText((Join-Path $script:Dir 'map.csv'), "Collector,ISO27001,SOC2,NISTCSF,CISAWS`nfindings-collector,A.1;A.2,CC1,,`n")
    [IO.File]::WriteAllText((Join-Path $script:Dir 'catalog.csv'), "Framework,RefId,Title`nISO27001,A.1,Uno`nISO27001,A.2,Dos`nISO27001,A.3,Tres`nSOC2,CC1,Uno`nSOC2,CC2,Dos`nNISTCSF,PR.X,X`nCISAWS,1.1,Y`n")
    $script:Cal = Join-Path $script:Dir 'controls.json'
    function New-FwCalendar {
        param($Items = @(), $Extra = @{})
        $ctl = @{ id = 'F-1'; name = 'marco'; frequency = 'mensual'; day = 1; collector = 'findings-collector'; parameters = @{ items = @($Items) }
            verdict = @{ rules = @(@{ type = 'maxFindings'; value = 0 }) } }
        foreach ($k in $Extra.Keys) { $ctl[$k] = $Extra[$k] }
        $json = @{ settings = @{ collectorsPath = $script:Collectors; frameworkMapFile = 'map.csv'; frameworkCatalogFile = 'catalog.csv' }; controls = @($ctl) } | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText($script:Cal, $json, (New-Object Text.UTF8Encoding($false)))
    }
    function Get-Cov { param($Name) @(Get-EvidenceFrameworkCoverage -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-05')) | Where-Object Framework -eq $Name }
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Mapeo multi-marco' {
    It 'el manifiesto guarda las referencias de cada marco' {
        New-FwCalendar
        $script:Root = Join-Path $script:Dir 'r1'
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01') | Out-Null
        $m = [IO.File]::ReadAllText((Get-ChildItem -LiteralPath $script:Root -Recurse -Filter manifest.json | Select-Object -First 1).FullName) | ConvertFrom-Json
        @($m.frameworks.iso27001) | Should -Be @('A.1', 'A.2')
        @($m.frameworks.soc2) | Should -Be @('CC1')
        @($m.frameworks.nistcsf).Count | Should -Be 0
    }
    It 'calcula cobertura y cumplimiento por marco' {
        $iso = Get-Cov 'ISO27001'
        $iso.Total | Should -Be 3
        $iso.Covered | Should -Be 2
        $iso.CoveragePct | Should -Be 66.7
        $iso.Cumple | Should -Be 2
        $iso.SinCobertura | Should -Be 1
        (Get-Cov 'SOC2').Detail.Status | Should -Be @('Cumple', 'SinCobertura')
        (Get-Cov 'CISAWS').Covered | Should -Be 0
    }
    It 'un veredicto No cumple baja todas las referencias que cubre ese control' {
        New-FwCalendar -Items @(@{ resource = 'a'; finding = 'f'; severity = 'high' })
        $script:Root = Join-Path $script:Dir 'r2'
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01') | Out-Null
        $iso = Get-Cov 'ISO27001'
        $iso.NoCumple | Should -Be 2
        $iso.ComplyPct | Should -Be 0
        $iso.CoveragePct | Should -Be 66.7
    }
    It 'si la evidencia vence, la referencia queda Vencida' {
        New-FwCalendar
        $script:Root = Join-Path $script:Dir 'r3'
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01') | Out-Null
        $c = @(Get-EvidenceFrameworkCoverage -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-12-31')) | Where-Object Framework -eq 'ISO27001'
        $c.Vencida | Should -Be 2
    }
    It 'sin corridas las referencias mapeadas quedan SinEvidencia' {
        $script:Root = Join-Path $script:Dir 'vacio'
        (Get-Cov 'ISO27001').SinEvidencia | Should -Be 2
    }
    It 'el calendario puede sobreescribir las referencias de un control' {
        New-FwCalendar -Extra @{ frameworks = @{ iso27001 = @('A.3') } }
        $script:Root = Join-Path $script:Dir 'r4'
        Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01') | Out-Null
        $d = (Get-Cov 'ISO27001').Detail
        ($d | Where-Object RefId -eq 'A.3').Status | Should -Be 'Cumple'
        ($d | Where-Object RefId -eq 'A.1').Status | Should -Be 'SinCobertura'
    }
}

Describe 'Tabla de mapeo que se distribuye con el repositorio' {
    It 'todo recolector tiene su fila de mapeo' {
        $names = Get-ChildItem -LiteralPath $script:RealCollectors -Filter '*.ps1' | Where-Object { $_.Name -notlike '_*' } | ForEach-Object BaseName
        $mapped = InModuleScope ComplianceEvidence { (Import-CeeFrameworkMap -Path (Join-Path (Get-CeeDefaultFrameworksPath) 'evidence-map.csv')).Keys }
        foreach ($n in $names) { $mapped | Should -Contain $n }
    }
    It 'el catalogo no tiene filas rotas (titulo completo, marco conocido, sin repetidos)' {
        $rows = InModuleScope ComplianceEvidence { @(Import-CeeFrameworkCatalog -Path (Join-Path (Get-CeeDefaultFrameworksPath) 'catalog.csv')) }
        $rows.Count | Should -BeGreaterThan 20
        foreach ($r in $rows) {
            @('ISO27001', 'SOC2', 'NISTCSF', 'CISAWS') | Should -Contain $r.Framework
            $r.RefId | Should -Not -BeNullOrEmpty
            $r.Title.Length | Should -BeGreaterThan 8
        }
        @($rows | Group-Object { $_.Framework + '|' + $_.RefId } | Where-Object Count -gt 1).Count | Should -Be 0
    }
    It 'toda referencia mapeada existe en el catalogo de su marco' {
        $bad = InModuleScope ComplianceEvidence {
            $map = Import-CeeFrameworkMap -Path (Join-Path (Get-CeeDefaultFrameworksPath) 'evidence-map.csv')
            $cat = Import-CeeFrameworkCatalog -Path (Join-Path (Get-CeeDefaultFrameworksPath) 'catalog.csv')
            $r = @()
            foreach ($c in $map.Keys) {
                foreach ($fk in $script:CeeFrameworkKeys.Keys) {
                    foreach ($ref in @($map[$c][$fk])) {
                        if (-not (@($cat | Where-Object { $_.Framework -eq $fk -and $_.RefId -eq $ref }).Count)) { $r += "$c -> $fk $ref" }
                    }
                }
            }
            $r
        }
        @($bad) | Should -BeNullOrEmpty -Because (@($bad) -join '; ')
    }
}

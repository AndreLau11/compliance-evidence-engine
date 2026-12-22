BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-FindingsCollector -Dir $script:Collectors
    [IO.File]::WriteAllText((Join-Path $script:Dir 'map.csv'), "Collector,ISO27001,SOC2,NISTCSF,CISAWS`nfindings-collector,A.1;A.2,CC1,,`n")
    [IO.File]::WriteAllText((Join-Path $script:Dir 'catalog.csv'), "Framework,RefId,Title`nISO27001,A.1,Uno`nISO27001,A.2,Dos`nISO27001,A.3,Tres`nSOC2,CC1,Uno`n")
    [IO.File]::WriteAllText((Join-Path $script:Dir 'exceptions.csv'), "ControlId,Resource,Finding,Reason,Requester,Approver,Created,Expires`nR-1,svc-*,*,Rotación pendiente,Luis Gómez,Ana Pérez,2026-09-01,2026-10-15`n", (New-Object Text.UTF8Encoding($false)))
    $script:Cal = Join-Path $script:Dir 'controls.json'
    $ctl = @(
        @{ id = 'R-1'; name = 'con hallazgo exceptuado'; frequency = 'diaria'; collector = 'findings-collector'; owner = 'Equipo'
            parameters = @{ items = @(@{ resource = 'svc-backup'; finding = 'key-unused'; severity = 'high' }); coverage = 100 }
            verdict = @{ rules = @(@{ type = 'maxFindings'; value = 0 }) } }
        @{ id = 'R-2'; name = 'limpio'; frequency = 'diaria'; collector = 'findings-collector'; owner = 'Equipo'
            parameters = @{ items = @(); coverage = 100 }; verdict = @{ rules = @(@{ type = 'maxFindings'; value = 0 }) } }
    )
    $settings = @{ organization = 'Acme Corp'; collectorsPath = $script:Collectors; frameworkMapFile = 'map.csv'; frameworkCatalogFile = 'catalog.csv'; exceptionsFile = 'exceptions.csv' }
    [IO.File]::WriteAllText($script:Cal, (@{ settings = $settings; controls = $ctl } | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
    $script:Root = Join-Path $script:Dir 'root'
    foreach ($d in '2026-10-01', '2026-10-02', '2026-11-03') { Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]$d) | Out-Null }
    $script:Out = Join-Path $script:Dir 'out'
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Periodos' {
    It 'resuelve trimestre, mes y anio' {
        InModuleScope ComplianceEvidence {
            $q = Resolve-CeePeriod '2026-Q4'; $q.From.ToString('yyyy-MM-dd') | Should -Be '2026-10-01'; $q.To.ToString('yyyy-MM-dd') | Should -Be '2026-12-31'
            $m = Resolve-CeePeriod '2026-02'; $m.To.ToString('yyyy-MM-dd') | Should -Be '2026-02-28'
            $y = Resolve-CeePeriod '2027'; $y.To.ToString('yyyy-MM-dd') | Should -Be '2027-12-31'
            { Resolve-CeePeriod 'octubre' } | Should -Throw '*inválido*'
        }
    }
}

Describe 'Reporte de cumplimiento' {
    BeforeAll {
        $script:Rep = New-EvidenceReport -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-10') -Period '2026-10' -OutDir (Join-Path $script:Out 'r1')
        $script:Md = [IO.File]::ReadAllText($script:Rep.MarkdownPath)
    }
    It 'genera Markdown y HTML' {
        Test-Path $script:Rep.MarkdownPath | Should -BeTrue
        $html = [IO.File]::ReadAllText($script:Rep.HtmlPath)
        $html | Should -Match '<table>'
        $html | Should -Match '<h2>Veredicto por control</h2>'
    }
    It 'trae todas las secciones' {
        foreach ($s in 'Veredicto por control', 'Eficacia por control', 'Cobertura por marco', 'Qué cambió desde la corrida anterior', 'Excepciones', 'Evidencias del periodo', 'Cadena de custodia') {
            $script:Md | Should -Match ([regex]::Escape($s))
        }
        $script:Md | Should -Match 'Acme Corp'
    }
    It 'la excepcion vigente deja el control en Cumple y se ve exceptuada' {
        ($script:Rep.Data.Latest | Where-Object ControlId -eq 'R-1').Status | Should -Be 'Cumple'
        ($script:Rep.Data.Latest | Where-Object ControlId -eq 'R-1').FindingsExcepted | Should -Be 1
        $script:Md | Should -Match 'Rotación pendiente'
    }
    It 'cuando la excepcion vence, el reporte lo muestra como No cumple' {
        $r = New-EvidenceReport -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-20') -Period '2026-10' -OutDir (Join-Path $script:Out 'r2')
        ($r.Data.Latest | Where-Object ControlId -eq 'R-1').Status | Should -Be 'NoCumple'
        [IO.File]::ReadAllText($r.MarkdownPath) | Should -Match 'Vencida'
    }
    It 'solo cuenta las evidencias del periodo pedido' {
        @($script:Rep.Data.Entries).Count | Should -Be 4      # 2 controles x 2 dias de octubre
        $nov = New-EvidenceReport -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-11-30') -Period '2026-11' -OutDir (Join-Path $script:Out 'r3')
        @($nov.Data.Entries).Count | Should -Be 2
    }
    It 'sin -OutDir devuelve el Markdown' {
        (New-EvidenceReport -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-10') -Period '2026-10') | Should -Match '^# Reporte de cumplimiento'
    }
}

Describe 'Paquete para el auditor' {
    BeforeAll {
        $script:Pkg = New-EvidencePackage -CalendarPath $script:Cal -Root $script:Root -OutDir (Join-Path $script:Out 'pkg') -Period '2026-10' -Date ([datetime]'2026-10-10')
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $z = [IO.Compression.ZipFile]::OpenRead($script:Pkg.ZipPath)
        $script:Entries = @($z.Entries | ForEach-Object { $_.FullName })
        $z.Dispose()
    }
    It 'genera un zip con su archivo .sha256 correcto' {
        Test-Path $script:Pkg.ZipPath | Should -BeTrue
        (Get-FileHash -LiteralPath $script:Pkg.ZipPath -Algorithm SHA256).Hash.ToLowerInvariant() | Should -Be $script:Pkg.Sha256
        [IO.File]::ReadAllText($script:Pkg.ZipPath + '.sha256') | Should -BeLike ($script:Pkg.Sha256 + '*')
    }
    It 'incluye indice, manifiestos, veredictos, mapeo, cadena y guia del auditor' {
        foreach ($f in 'report.html', 'report.md', 'verdicts.csv', 'framework-coverage.csv', 'chain.csv', 'LEEME-auditor.md', 'package-manifest.json', 'evidence/R-1/2026-10-01/manifest.json', 'evidence/R-2/2026-10-02/findings.json') {
            $script:Entries | Should -Contain $f
        }
    }
    It 'usa barras normales dentro del zip y deja fuera el mes que no se pidio' {
        @($script:Entries | Where-Object { $_ -match '\\' }).Count | Should -Be 0
        @($script:Entries | Where-Object { $_ -like '*2026-11-03*' }).Count | Should -Be 0
    }
    It 'el package-manifest.json coincide con los archivos del paquete' {
        $dir = Join-Path $script:Out 'unzip'
        [IO.Compression.ZipFile]::ExtractToDirectory($script:Pkg.ZipPath, $dir)
        $pm = [IO.File]::ReadAllText((Join-Path $dir 'package-manifest.json')) | ConvertFrom-Json
        $pm.evidenceFolders | Should -Be 4
        foreach ($f in @($pm.files)) { (Get-FileHash -LiteralPath (Join-Path $dir $f.path) -Algorithm SHA256).Hash.ToLowerInvariant() | Should -Be $f.sha256 }
        # el paquete extraido sigue verificando como evidencia sellada
        @(Test-EvidenceIntegrity -Root $dir | Where-Object Status -ne 'Valid').Count | Should -Be 0
    }
    It 'chain.csv encadena los eslabones del periodo' {
        $dir = Join-Path $script:Out 'unzip'
        $rows = @(Import-Csv -LiteralPath (Join-Path $dir 'chain.csv'))
        $rows.Count | Should -Be 4
        for ($i = 1; $i -lt $rows.Count; $i++) { $rows[$i].PreviousManifestSha256 | Should -Be $rows[$i - 1].ManifestSha256 }
    }
    It 'el reporte del paquete enlaza a los manifiestos con rutas relativas' {
        [IO.File]::ReadAllText((Join-Path $script:Out 'unzip/report.md')) | Should -Match '\]\(evidence/R-1/2026-10-01/manifest\.json\)'
    }
    It '-NoZip deja la carpeta y no pisa una carpeta ajena' {
        $o = Join-Path $script:Out 'pkg2'
        $r = New-EvidencePackage -CalendarPath $script:Cal -Root $script:Root -OutDir $o -Period '2026-10' -Date ([datetime]'2026-10-10') -NoZip
        Test-Path (Join-Path $r.Folder 'report.html') | Should -BeTrue
        $ajena = Join-Path $o 'evidence-package-2026-11'
        New-Item -ItemType Directory -Force -Path $ajena | Out-Null
        Set-Content -LiteralPath (Join-Path $ajena 'mio.txt') -Value 'no tocar'
        { New-EvidencePackage -CalendarPath $script:Cal -Root $script:Root -OutDir $o -Period '2026-11' -Date ([datetime]'2026-11-30') } | Should -Throw '*no es un paquete*'
        Test-Path (Join-Path $ajena 'mio.txt') | Should -BeTrue
    }
    It 'exige un periodo' {
        { New-EvidencePackage -CalendarPath $script:Cal -Root $script:Root -OutDir (Join-Path $script:Out 'pkg3') } | Should -Throw '*-Period*'
    }
}

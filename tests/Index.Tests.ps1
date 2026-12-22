BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Coll = Join-Path $script:Dir 'collectors'
    New-FakeCollectors -Dir $script:Coll
    $script:Cal = Join-Path $script:Dir 'controls.json'
    New-TestCalendar -Path $script:Cal -CollectorsPath $script:Coll -Controls @(
        @{ id = 'CTRL-A'; name = 'Good <b>control</b> & co'; framework = 'A.5.18'; frequency = 'mensual'; day = 1; collector = 'ok-collector' }
        @{ id = 'CTRL-F'; name = 'Failing control'; frequency = 'mensual'; day = 1; collector = 'fail-collector' }
    )
    $script:Root = Join-Path $script:Dir 'data'
    [void](Invoke-EvidenceRun -CalendarPath $script:Cal -Root $script:Root -Date ([datetime]'2026-10-01'))
    $script:Entries = @(New-EvidenceIndex -Root $script:Root -Date ([datetime]'2026-10-02'))
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'New-EvidenceIndex' {
    It 'creates Markdown, HTML and JSON' {
        foreach ($n in 'index.md', 'index.html', 'index.json') { Test-Path (Join-Path $script:Root "index/$n") | Should -BeTrue }
    }

    It 'has one entry per evidence folder with result, integrity and anchor' {
        $script:Entries.Count | Should -Be 2
        $a = $script:Entries | Where-Object controlId -eq 'CTRL-A'
        $a.result | Should -Be 'OK'
        $a.integrity | Should -Be 'Valid'
        $a.manifestSha256.Length | Should -Be 64
        @($a.files).Count | Should -Be 3
        ($script:Entries | Where-Object controlId -eq 'CTRL-F').result | Should -Be 'FAILED'
    }

    It 'lists the SHA-256 of every file in the Markdown' {
        $md = Get-Content -LiteralPath (Join-Path $script:Root 'index/index.md') -Raw
        $a = $script:Entries | Where-Object controlId -eq 'CTRL-A'
        foreach ($f in $a.files) { $md | Should -Match $f.sha256 }
        $md | Should -Match 'CTRL-F'
        $md | Should -Match 'FAILED'
        $md | Should -Match 'Integrity valid: \*\*2/2\*\*'
    }

    It 'escapes HTML in names' {
        $html = Get-Content -LiteralPath (Join-Path $script:Root 'index/index.html') -Raw
        $html | Should -Match 'Good &lt;b&gt;control&lt;/b&gt; &amp; co'
        $html | Should -Not -Match '<b>control</b>'
    }

    It 'shows tampering in the next index and keeps relative folders (no absolute paths)' {
        Add-Content -LiteralPath (Join-Path $script:Root 'evidence/CTRL-A/2026-10-01/data.txt') -Value 'x'
        $e = @(New-EvidenceIndex -Root $script:Root)
        ($e | Where-Object controlId -eq 'CTRL-A').integrity | Should -Be 'Tampered'
        (Get-Content -LiteralPath (Join-Path $script:Root 'index/index.md') -Raw) | Should -Match 'MODIFIED data.txt'
        ($e | Where-Object controlId -eq 'CTRL-A').folder | Should -Be 'evidence/CTRL-A/2026-10-01'
    }

    It 'honours -Format and -OutDir' {
        $out = Join-Path $script:Dir 'only-md'
        [void](New-EvidenceIndex -Root $script:Root -OutDir $out -Format Markdown)
        Test-Path (Join-Path $out 'index.md') | Should -BeTrue
        Test-Path (Join-Path $out 'index.html') | Should -BeFalse
    }
}

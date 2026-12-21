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

Describe 'Demo and committed sample' {
    It 'the demo runs offline end to end and produces evidence, index, status and notification' {
        $out = Join-Path $script:Dir 'demo-out'
        & (Join-Path $script:RepoRoot 'examples/Invoke-Demo.ps1') -OutDir $out -Quiet
        foreach ($p in 'data/index/index.md', 'data/index/index.html', 'data/index/index.json', 'status.md', 'demo-transcript.txt') {
            Test-Path (Join-Path $out $p) | Should -BeTrue
        }
        @(Get-ChildItem -LiteralPath (Join-Path $out 'data/notifications') -Filter '*.md').Count | Should -Be 1
        $checks = @(Test-EvidenceIntegrity -Root (Join-Path $out 'data'))
        $checks.Count | Should -Be 6
        @($checks | Where-Object Status -ne 'Valid').Count | Should -Be 0
        (Get-Content -LiteralPath (Join-Path $out 'demo-transcript.txt') -Raw) | Should -Match 'LOCKED'
        (Get-Content -LiteralPath (Join-Path $out 'demo-transcript.txt') -Raw) | Should -Match 'Tampered'
    }

    It 'the demo refuses to wipe a folder it did not create' {
        $other = Join-Path $script:Dir 'not-mine'
        New-Item -ItemType Directory -Force -Path $other | Out-Null
        Set-Content -LiteralPath (Join-Path $other 'precious.txt') -Value 'keep me'
        { & (Join-Path $script:RepoRoot 'examples/Invoke-Demo.ps1') -OutDir $other -Quiet } | Should -Throw '*not created by this demo*'
        Test-Path (Join-Path $other 'precious.txt') | Should -BeTrue
    }

    It 'the sample output committed in examples/ still verifies (hashes and manifests intact)' {
        $sample = Join-Path $script:RepoRoot 'examples/sample-output/data'
        Test-Path $sample | Should -BeTrue
        $checks = @(Test-EvidenceIntegrity -Root $sample)
        $checks.Count | Should -BeGreaterThan 3
        @($checks | Where-Object Status -ne 'Valid').Count | Should -Be 0
    }
}

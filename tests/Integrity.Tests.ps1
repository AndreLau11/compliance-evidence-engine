BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Coll = Join-Path $script:Dir 'collectors'
    New-FakeCollectors -Dir $script:Coll
    $script:Cal = Join-Path $script:Dir 'controls.json'
    New-TestCalendar -Path $script:Cal -CollectorsPath $script:Coll -Controls @(
        @{ id = 'CTRL-A'; name = 'Monthly ok'; frequency = 'mensual'; day = 1; collector = 'ok-collector'; parameters = @{ text = 'original' } }
    )
    function New-SealedRoot {
        param([string]$Name)
        $root = Join-Path $script:Dir $Name
        [void](Invoke-EvidenceRun -CalendarPath $script:Cal -Root $root -Date ([datetime]'2026-10-01'))
        return $root
    }
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Test-EvidenceIntegrity' {
    It 'reports Valid for untouched evidence' {
        $root = New-SealedRoot 'r-valid'
        $r = @(Test-EvidenceIntegrity -Root $root)
        $r.Count | Should -Be 1
        $r[0].Status | Should -Be 'Valid'
        $r[0].FilesChecked | Should -Be 3
        $r[0].ControlId | Should -Be 'CTRL-A'
    }

    It 'detects a modified file by its hash' {
        $root = New-SealedRoot 'r-modified'
        $f = Join-Path $root 'evidence/CTRL-A/2026-10-01/data.txt'
        Set-Content -LiteralPath $f -Value 'tampered content' -NoNewline
        $r = @(Test-EvidenceIntegrity -Root $root)[0]
        $r.Status | Should -Be 'Tampered'
        $r.Details | Should -Contain 'MODIFIED data.txt'
    }

    It 'detects a changed byte even when the file size stays the same' {
        $root = New-SealedRoot 'r-samesize'
        $f = Join-Path $root 'evidence/CTRL-A/2026-10-01/data.txt'
        $bytes = [IO.File]::ReadAllBytes($f)
        $bytes[0] = $bytes[0] -bxor 1
        [IO.File]::WriteAllBytes($f, $bytes)
        (@(Test-EvidenceIntegrity -Root $root)[0]).Status | Should -Be 'Tampered'
    }

    It 'detects a deleted file' {
        $root = New-SealedRoot 'r-missing'
        Remove-Item -LiteralPath (Join-Path $root 'evidence/CTRL-A/2026-10-01/more.csv')
        $r = @(Test-EvidenceIntegrity -Root $root)[0]
        $r.Status | Should -Be 'Tampered'
        $r.Details | Should -Contain 'MISSING more.csv'
    }

    It 'detects a file that was added afterwards' {
        $root = New-SealedRoot 'r-extra'
        Set-Content -LiteralPath (Join-Path $root 'evidence/CTRL-A/2026-10-01/extra.txt') -Value 'x'
        $r = @(Test-EvidenceIntegrity -Root $root)[0]
        $r.Status | Should -Be 'Tampered'
        $r.Details | Should -Contain 'UNTRACKED extra.txt'
    }

    It 'reports NoManifest when the manifest is gone' {
        $root = New-SealedRoot 'r-nomanifest'
        Remove-Item -LiteralPath (Join-Path $root 'evidence/CTRL-A/2026-10-01/manifest.json')
        (@(Test-EvidenceIntegrity -Root $root)[0]).Status | Should -Be 'NoManifest'
    }

    It 'rejects manifest paths that escape the evidence folder' {
        $root = New-SealedRoot 'r-escape'
        $mp = Join-Path $root 'evidence/CTRL-A/2026-10-01/manifest.json'
        $m = Get-Content -LiteralPath $mp -Raw | ConvertFrom-Json
        $m.files[0].path = '../../../outside.txt'
        [IO.File]::WriteAllText($mp, ($m | ConvertTo-Json -Depth 6))
        $r = @(Test-EvidenceIntegrity -Root $root)[0]
        $r.Status | Should -Be 'Tampered'
        ($r.Details -join ' ') | Should -Match 'INVALID_PATH'
    }

    It 'checks a single folder with -Path' {
        $root = New-SealedRoot 'r-path'
        $folder = Join-Path $root 'evidence/CTRL-A/2026-10-01'
        (@(Test-EvidenceIntegrity -Path $folder)[0]).Status | Should -Be 'Valid'
        Add-Content -LiteralPath (Join-Path $folder 'data.txt') -Value 'more'
        (@(Test-EvidenceIntegrity -Path $folder)[0]).Status | Should -Be 'Tampered'
    }

    It 'catches a rewritten manifest through the anchor kept in the index, even after rebuilding the index' {
        $root = New-SealedRoot 'r-anchor'
        [void](New-EvidenceIndex -Root $root)
        $folder = Join-Path $root 'evidence/CTRL-A/2026-10-01'
        # attacker modifies the file AND rewrites the manifest so both agree
        Set-Content -LiteralPath (Join-Path $folder 'data.txt') -Value 'forged' -NoNewline
        $mp = Join-Path $folder 'manifest.json'
        $m = Get-Content -LiteralPath $mp -Raw | ConvertFrom-Json
        $m.files[0].sha256 = (Get-FileHash -LiteralPath (Join-Path $folder $m.files[0].path) -Algorithm SHA256).Hash.ToLowerInvariant()
        [IO.File]::WriteAllText($mp, ($m | ConvertTo-Json -Depth 6))
        $r = @(Test-EvidenceIntegrity -Root $root)[0]
        $r.Status | Should -Be 'Tampered'
        ($r.Details -join ' ') | Should -Match 'MANIFEST_CHANGED'
        # rebuilding the index keeps the old anchor and still flags it
        $entry = @(New-EvidenceIndex -Root $root)[0]
        $entry.integrity | Should -Be 'Tampered'
    }
}

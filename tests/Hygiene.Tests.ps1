BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
}
AfterAll { Exit-IsolatedEnvironment $script:Env }

Describe 'Repository hygiene' {
    It 'PowerShell sources are ASCII only (Windows PowerShell 5.1 reads BOM-less files as ANSI)' {
        $bad = @()
        $files = @(Get-ChildItem -LiteralPath $script:RepoRoot -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' } |
                Where-Object { $_.FullName -notmatch '[\\/](\.git|examples[\\/]sample-output)[\\/]' })
        foreach ($f in $files) {
            $bytes = [IO.File]::ReadAllBytes($f.FullName)
            if (@($bytes | Where-Object { $_ -gt 127 }).Count -gt 0) { $bad += $f.Name }
        }
        $files.Count | Should -BeGreaterThan 10
        $bad | Should -BeNullOrEmpty
    }

    It 'the module exports exactly the documented commands' {
        (Get-Command -Module ComplianceEvidence | ForEach-Object Name | Sort-Object) | Should -Be @(
            'Complete-AccessReview', 'Find-AccessReviewExport', 'Get-AccessReviewCalendar', 'Get-AccessReviewFinding', 'Get-EvidenceCalendar',
            'Get-EvidenceDueControls', 'Get-EvidenceStatus', 'Install-EvidenceSchedule', 'Invoke-EvidenceRetry',
            'Invoke-EvidenceRun', 'New-EvidenceIndex', 'Send-EvidenceNotification', 'Start-AccessReview', 'Test-EvidenceIntegrity')
    }

    It 'collectors contain no write verbs towards AWS' {
        $text = (Get-ChildItem -LiteralPath $script:RealCollectors -Filter '*.ps1' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
        $ops = [regex]::Matches($text, "-Operation\s+'([a-z0-9-]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $ops.Count | Should -BeGreaterThan 3
        foreach ($o in $ops) { $o | Should -Match '^(describe|list|get)-|^generate-credential-report$' }
    }
}

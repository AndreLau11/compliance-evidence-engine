@{
    RootModule            = 'ComplianceEvidence.psm1'
    ModuleVersion         = '2.0.0'
    GUID                  = '3f6a2c1e-8b4d-4e0a-9c57-6d2b1a7e4f90'
    Author                = 'Hector Lau'
    Description           = 'Collects compliance evidence (ISO 27001 / SOC 2) on a control calendar, seals it with SHA-256, indexes it, retries failures and reports what is overdue.'
    PowerShellVersion     = '5.1'
    CompatiblePSEditions  = @('Desktop', 'Core')
    FunctionsToExport     = @(
        'Get-EvidenceCalendar'
        'Get-EvidenceDueControls'
        'Invoke-EvidenceRun'
        'Invoke-EvidenceRetry'
        'Get-EvidenceStatus'
        'Test-EvidenceIntegrity'
        'Get-EvidenceVerdict'
        'Get-EvidenceEffectiveness'
        'Get-EvidenceException'
        'Get-EvidenceValidity'
        'Get-EvidenceFrameworkCoverage'
        'Get-EvidenceDiff'
        'Test-EvidenceChain'
        'New-EvidenceTimestamp'
        'Test-EvidenceTimestamp'
        'Publish-EvidenceToS3'
        'Sync-EvidenceAccount'
        'New-EvidenceReport'
        'New-EvidencePackage'
        'New-EvidenceIndex'
        'Send-EvidenceNotification'
        'Install-EvidenceSchedule'
        'Get-AccessReviewCalendar'
        'Find-AccessReviewExport'
        'Get-AccessReviewFinding'
        'Start-AccessReview'
        'Complete-AccessReview'
    )
    CmdletsToExport       = @()
    VariablesToExport     = @()
    AliasesToExport       = @()
    PrivateData           = @{ PSData = @{ Tags = @('compliance', 'evidence', 'iso27001', 'soc2', 'aws', 'audit', 'access-review'); ProjectUri = 'https://github.com/AndreLau11/compliance-evidence-engine' } }
}

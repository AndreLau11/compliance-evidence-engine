@{
    RootModule            = 'ComplianceEvidence.psm1'
    ModuleVersion         = '2.0.0'
    GUID                  = '3f6a2c1e-8b4d-4e0a-9c57-6d2b1a7e4f90'
    Author                = 'Hector Lau'
    Description         = 'Recolecta evidencias de cumplimiento (ISO 27001 / SOC 2 / NIST CSF / CIS) de todas las cuentas AWS con roles de solo lectura, las sella con SHA-256 encadenado, emite un veredicto (Cumple/Parcial/No cumple), controla su vigencia y excepciones, mide la eficacia y arma el paquete para el auditor.'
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
    PrivateData           = @{ PSData = @{ Tags = @('compliance', 'evidence', 'iso27001', 'soc2', 'nist-csf', 'cis', 'aws', 'audit', 'access-review', 'well-architected'); ProjectUri = 'https://github.com/AndreLau11/compliance-evidence-engine' } }
}

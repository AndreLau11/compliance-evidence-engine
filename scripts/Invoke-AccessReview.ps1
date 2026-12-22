<#
.SYNOPSIS
    Entry point of the quarterly access review (what a scheduled task or a person runs).
.DESCRIPTION
    -Phase Start   requests to the owners (Markdown, .eml or an Outlook draft; nothing is ever sent), sealed.
    -Phase Close   archive the replies in -InputPath, evaluate against the registry, follow up the previous cycle, seal.
    -Phase Calendar  prints the dates of the year.
    Exit codes: 0 ok | 1 the phase failed | 3 invalid configuration.
.EXAMPLE
    ./scripts/Invoke-AccessReview.ps1 -Phase Calendar -Config ./access-review.json -Year 2027
    ./scripts/Invoke-AccessReview.ps1 -Phase Start -Config ./access-review.json -Root D:\evidence -Provider Eml -DryRun
    ./scripts/Invoke-AccessReview.ps1 -Phase Close -Config ./access-review.json -Root D:\evidence -InputPath D:\replies\2027-Q1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Start', 'Close', 'Calendar')][string]$Phase,
    [Parameter(Mandatory)][string]$Config,
    [string]$Root = './cee-data',
    [string]$InputPath,
    [datetime]$Date = (Get-Date),
    [int]$Year = (Get-Date).Year,
    [ValidateSet('File', 'Eml', 'Outlook')][string]$Provider,
    [string]$PersonMap,
    [string]$Previous,
    [switch]$CollectAws,
    [string]$AwsProfile,
    [switch]$Force,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Join-Path (Join-Path $PSScriptRoot '..') 'src') 'ComplianceEvidence/ComplianceEvidence.psd1') -Force
try {
    $null = Get-AccessReviewCalendar -ConfigPath $Config -Year $Year
} catch {
    Write-Error ('Invalid configuration: ' + $_.Exception.Message) -ErrorAction Continue
    exit 3
}
try {
    switch ($Phase) {
        'Calendar' {
            Get-AccessReviewCalendar -ConfigPath $Config -Year $Year | Format-Table Period, @{ n = 'Start'; e = { $_.Start.ToString('yyyy-MM-dd ddd', [Globalization.CultureInfo]::InvariantCulture) } }, @{ n = 'Due'; e = { $_.Due.ToString('yyyy-MM-dd ddd', [Globalization.CultureInfo]::InvariantCulture) } } -AutoSize
        }
        'Start' {
            $p = @{ ConfigPath = $Config; Root = $Root; Date = $Date; Force = $Force; DryRun = $DryRun }
            if ($Provider) { $p['Provider'] = $Provider }
            if ($CollectAws) { $p['CollectAws'] = $true; $p['InputPath'] = $InputPath; if ($AwsProfile) { $p['AwsProfile'] = $AwsProfile } }
            $r = Start-AccessReview @p
            $r.Requests | Format-Table OwnerId, Systems, Status, Due -AutoSize
            if ($r.Folder) { Write-Host ('Evidence folder: {0} (manifest SHA-256 {1})' -f $r.Folder, $r.Manifest.Sha256) }
            if ($r.Collected) { Write-Host ('Collector: ' + $r.Collected) }
        }
        'Close' {
            if (-not $InputPath) { throw '-InputPath is required for the Close phase.' }
            $p = @{ ConfigPath = $Config; InputPath = $InputPath; Root = $Root; Date = $Date; DryRun = $DryRun }
            if ($PersonMap) { $p['PersonMap'] = $PersonMap }
            if ($Previous) { $p['Previous'] = $Previous }
            $r = Complete-AccessReview @p
            $r.Verdicts | Format-Table System, Verdict, Detail -AutoSize
            Write-Host ('{0} finding(s) incl. limitations.' -f @($r.Findings).Count)
            if ($r.Folder) { Write-Host ('Evidence folder: {0} (manifest SHA-256 {1})' -f $r.Folder, $r.Manifest.Sha256) }
        }
    }
} catch {
    Write-Error $_.Exception.Message -ErrorAction Continue
    exit 1
}
exit 0

[CmdletBinding()]
param(
    [hashtable]$Parameters = @{},
    [string]$OutputDirectory,
    [datetime]$Now = (Get-Date),
    [scriptblock]$AwsInvoker,
    [switch]$Describe
)
<#
.SYNOPSIS
    backup-verification: AWS Backup - latest recovery point per protected resource, and failed jobs of a month.
.DESCRIPTION
    Read-only. Calls backup:ListProtectedResources (LastBackupTime = latest recovery point) and
    backup:ListBackupJobs (state FAILED inside the month window).
    Parameters (all optional):
      maxAgeHours  default 48        latest recovery point older than this is STALE
      month        default current   'current', 'previous' or 'yyyy-MM' (window for failed jobs)
      region, awsProfile
    Output files: backup-last-recovery-points.csv, backup-failed-jobs.csv, summary.md
#>
$ErrorActionPreference = 'Stop'
if ($Describe) {
    return [pscustomobject]@{
        Name                = 'backup-verification'
        Version             = '1.0.0'
        Description         = 'AWS Backup: latest recovery point per resource and failed jobs in a month.'
        RequiredPermissions = @('backup:ListProtectedResources', 'backup:ListBackupJobs')
    }
}
. (Join-Path $PSScriptRoot '_common.ps1')
if (-not $OutputDirectory) { throw '-OutputDirectory is required.' }
$maxAgeHours = [double](Get-CollectorParam $Parameters 'maxAgeHours' 48)
$monthParam = [string](Get-CollectorParam $Parameters 'month' 'current')
$region = [string](Get-CollectorParam $Parameters 'region' '')
$awsProfile = [string](Get-CollectorParam $Parameters 'awsProfile' '')
$nowUtc = $Now.ToUniversalTime()
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$firstOfThis = New-Object DateTime($nowUtc.Year, $nowUtc.Month, 1, 0, 0, 0, [DateTimeKind]::Utc)
switch -Regex ($monthParam.ToLowerInvariant()) {
    '^current$' { $from = $firstOfThis }
    '^previous$' { $from = $firstOfThis.AddMonths(-1) }
    '^\d{4}-\d{2}$' { $from = [datetime]::SpecifyKind([datetime]::ParseExact($monthParam + '-01', 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture), [DateTimeKind]::Utc) }
    default { throw "Invalid 'month' parameter '$monthParam' (use current, previous or yyyy-MM)." }
}
$to = $from.AddMonths(1)
$monthLabel = $from.ToString('yyyy-MM')
$call = @{ Invoker = $AwsInvoker; Region = $region; AwsProfile = $awsProfile }

$res = Invoke-CollectorAws -Service 'backup' -Operation 'list-protected-resources' @call
$protected = @(); if ($res -and $res.ProtectedResources) { $protected = @($res.ProtectedResources) }
$jobsResp = Invoke-CollectorAws -Service 'backup' -Operation 'list-backup-jobs' -Arguments @{
    'by-state'          = 'FAILED'
    'by-created-after'  = $from.ToString('yyyy-MM-ddTHH:mm:ssZ')
    'by-created-before' = $to.ToString('yyyy-MM-ddTHH:mm:ssZ')
} @call
$failedJobs = @(); if ($jobsResp -and $jobsResp.BackupJobs) { $failedJobs = @($jobsResp.BackupJobs) }

function Get-ShortName($r) {
    if ($r.PSObject.Properties['ResourceName'] -and $r.ResourceName) { return [string]$r.ResourceName }
    return (([string]$r.ResourceArn) -split '[/:]')[-1]
}

$points = New-Object System.Collections.ArrayList
foreach ($p in $protected) {
    $last = ConvertTo-CollectorDate $p.LastBackupTime
    $ageH = $null; $status = 'NO_BACKUP'
    if ($last) {
        $ageH = [math]::Round(($nowUtc - $last).TotalHours, 1)
        if ($ageH -gt $maxAgeHours) { $status = 'STALE' } else { $status = 'OK' }
    }
    $lastTxt = ''; if ($last) { $lastTxt = $last.ToString('yyyy-MM-ddTHH:mm:ssZ') }
    [void]$points.Add([pscustomobject]@{ Resource = (Get-ShortName $p); ResourceType = [string]$p.ResourceType; ResourceArn = [string]$p.ResourceArn; LastRecoveryPointUtc = $lastTxt; AgeHours = $ageH; Status = $status })
}
$pointRows = @($points.ToArray() | Sort-Object @{ Expression = { if ($_.Status -eq 'OK') { 1 } else { 0 } } }, Resource)
Write-CollectorCsv -Path (Join-Path $OutputDirectory 'backup-last-recovery-points.csv') -Rows $pointRows -Columns @('Resource', 'ResourceType', 'ResourceArn', 'LastRecoveryPointUtc', 'AgeHours', 'Status')

$jobRows = @($failedJobs | ForEach-Object {
        $created = ConvertTo-CollectorDate $_.CreationDate
        $ct = ''; if ($created) { $ct = $created.ToString('yyyy-MM-ddTHH:mm:ssZ') }
        [pscustomobject]@{ JobId = [string]$_.BackupJobId; Resource = (Get-ShortName $_); ResourceType = [string]$_.ResourceType; CreatedUtc = $ct; Vault = [string]$_.BackupVaultName; Message = [string]$_.StatusMessage }
    })
Write-CollectorCsv -Path (Join-Path $OutputDirectory 'backup-failed-jobs.csv') -Rows $jobRows -Columns @('JobId', 'Resource', 'ResourceType', 'CreatedUtc', 'Vault', 'Message')

$stale = @($pointRows | Where-Object { $_.Status -eq 'STALE' }).Count
$none = @($pointRows | Where-Object { $_.Status -eq 'NO_BACKUP' }).Count
$findings = $stale + $none + $jobRows.Count
$summary = '{0} resource(s): {1} stale (>{2} h), {3} without recovery point; {4} failed job(s) in {5}' -f $pointRows.Count, $stale, $maxAgeHours, $none, $jobRows.Count, $monthLabel

$md = New-Object System.Collections.Generic.List[string]
$md.Add('# AWS Backup verification')
$md.Add('')
$md.Add(('Reference time: {0} UTC | Freshness threshold: {1} h | Failed-jobs window: {2}' -f $nowUtc.ToString('yyyy-MM-dd HH:mm'), $maxAgeHours, $monthLabel))
$md.Add('')
$md.Add('**' + $summary + '**')
$md.Add('')
$md.Add('## Latest recovery point per resource')
$md.Add('')
$md.Add('| Resource | Type | Last recovery point (UTC) | Age (h) | Status |')
$md.Add('|---|---|---|---|---|')
foreach ($x in $pointRows) { $md.Add(('| {0} | {1} | {2} | {3} | {4} |' -f (ConvertTo-MdCell $x.Resource), $x.ResourceType, $x.LastRecoveryPointUtc, $x.AgeHours, $x.Status)) }
$md.Add('')
$md.Add('## Failed jobs')
$md.Add('')
if ($jobRows.Count -gt 0) {
    $md.Add('| Job | Resource | Created (UTC) | Message |')
    $md.Add('|---|---|---|---|')
    foreach ($j in $jobRows) { $md.Add(('| {0} | {1} | {2} | {3} |' -f $j.JobId, (ConvertTo-MdCell $j.Resource), $j.CreatedUtc, (ConvertTo-MdCell $j.Message))) }
} else { $md.Add('No failed jobs in the window.') }
Write-CollectorText -Path (Join-Path $OutputDirectory 'summary.md') -Text ($md -join "`n")

# Hallazgos normalizados para el veredicto, el diff y las excepciones.
$items = New-Object System.Collections.ArrayList
foreach ($x in $pointRows) {
    if ($x.Status -eq 'STALE') { [void]$items.Add([pscustomobject]@{ Resource = $x.Resource; Finding = 'recovery-point-stale'; Severity = 'medium'; Detail = ('{0} h sin punto de recuperacion' -f $x.AgeHours) }) }
    elseif ($x.Status -eq 'NO_BACKUP') { [void]$items.Add([pscustomobject]@{ Resource = $x.Resource; Finding = 'no-recovery-point'; Severity = 'critical'; Detail = 'sin ningun punto de recuperacion' }) }
}
foreach ($j in $jobRows) { [void]$items.Add([pscustomobject]@{ Resource = ('{0}/{1}' -f $j.Resource, $j.JobId); Finding = 'backup-job-failed'; Severity = 'high'; Detail = $j.Message }) }
$fresh = @($pointRows | Where-Object { $_.Status -eq 'OK' }).Count
$coverage = 100; if ($pointRows.Count -gt 0) { $coverage = [math]::Round(100 * $fresh / $pointRows.Count, 1) }
[pscustomobject]@{ Summary = $summary; Findings = $findings; FindingItems = @($items.ToArray()); Metrics = [ordered]@{ resources = $pointRows.Count; stale = $stale; noBackup = $none; failedJobs = $jobRows.Count; coveragePct = $coverage } }

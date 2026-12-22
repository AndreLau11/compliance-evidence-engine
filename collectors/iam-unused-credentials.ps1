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
    iam-unused-credentials: IAM users with console passwords or access keys unused for more than N days.
.DESCRIPTION
    Source: IAM credential report (iam:GenerateCredentialReport, iam:GetCredentialReport). Read-only.
    Parameters (all optional):
      maxAgeDays   default 90   a credential unused for more than this many days is a finding
      includeRoot  default false include the root account row
      awsProfile   AWS CLI profile name; region  region for the call
    A credential that was never used is measured from its creation (or last rotation for keys).
    Output files: iam-unused-credentials.csv, credential-report.raw.csv, summary.md
#>
$ErrorActionPreference = 'Stop'
if ($Describe) {
    return [pscustomobject]@{
        Name                = 'iam-unused-credentials'
        Version             = '1.0.0'
        Description         = 'IAM users and access keys unused for more than N days (credential report).'
        RequiredPermissions = @('iam:GenerateCredentialReport', 'iam:GetCredentialReport')
    }
}
. (Join-Path $PSScriptRoot '_common.ps1')
if (-not $OutputDirectory) { throw '-OutputDirectory is required.' }
$maxAge = [int](Get-CollectorParam $Parameters 'maxAgeDays' 90)
$includeRoot = [bool](Get-CollectorParam $Parameters 'includeRoot' $false)
$region = [string](Get-CollectorParam $Parameters 'region' '')
$awsProfile = [string](Get-CollectorParam $Parameters 'awsProfile' '')
$nowUtc = $Now.ToUniversalTime()
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$call = @{ Invoker = $AwsInvoker; Region = $region; AwsProfile = $awsProfile }
[void](Invoke-CollectorAws -Service 'iam' -Operation 'generate-credential-report' @call)
$resp = $null
for ($i = 1; $i -le 5; $i++) {
    try { $resp = Invoke-CollectorAws -Service 'iam' -Operation 'get-credential-report' @call; break }
    catch { if ($i -eq 5) { throw }; Start-Sleep -Seconds 2 }
}
if (-not $resp -or -not $resp.Content) { throw 'The credential report came back empty.' }
$csvText = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$resp.Content))
Write-CollectorText -Path (Join-Path $OutputDirectory 'credential-report.raw.csv') -Text $csvText
$report = @($csvText | ConvertFrom-Csv)

function Get-DaysSince($when) { return [int][math]::Floor(($nowUtc - $when).TotalDays) }

$findings = New-Object System.Collections.ArrayList
$reviewed = 0
foreach ($r in $report) {
    $isRoot = ($r.user -eq '<root_account>')
    if ($isRoot -and -not $includeRoot) { continue }
    $reviewed++
    $checks = @()
    if ($r.password_enabled -eq 'true') {
        $checks += @{ Credential = 'console-password'; Last = $r.password_last_used; Ref = $r.user_creation_time }
    }
    foreach ($n in 1, 2) {
        if ($r.("access_key_${n}_active") -eq 'true') {
            $checks += @{ Credential = "access-key-$n"; Last = $r.("access_key_${n}_last_used_date"); Ref = $r.("access_key_${n}_last_rotated") }
        }
    }
    foreach ($c in $checks) {
        $last = ConvertTo-CollectorDate $c.Last
        if ($last) {
            $days = Get-DaysSince $last
            if ($days -gt $maxAge) {
                [void]$findings.Add([pscustomobject]@{ User = $r.user; Credential = $c.Credential; LastUsed = $last.ToString('yyyy-MM-dd'); DaysSinceUse = $days; Reason = "unused for $days days" })
            }
        } else {
            $ref = ConvertTo-CollectorDate $c.Ref
            $days = $null; if ($ref) { $days = Get-DaysSince $ref }
            if ($null -eq $days -or $days -gt $maxAge) {
                $why = 'never used'; if ($null -ne $days) { $why = "never used ($days days since creation/rotation)" }
                [void]$findings.Add([pscustomobject]@{ User = $r.user; Credential = $c.Credential; LastUsed = 'never'; DaysSinceUse = $days; Reason = $why })
            }
        }
    }
}
$rows = @($findings.ToArray() | Sort-Object User, Credential)
Write-CollectorCsv -Path (Join-Path $OutputDirectory 'iam-unused-credentials.csv') -Rows $rows -Columns @('User', 'Credential', 'LastUsed', 'DaysSinceUse', 'Reason')

$usersAffected = @($rows | Select-Object -ExpandProperty User -Unique).Count
$summary = '{0} unused credential(s) older than {1} days across {2} of {3} user(s) reviewed' -f $rows.Count, $maxAge, $usersAffected, $reviewed
$md = New-Object System.Collections.Generic.List[string]
$md.Add('# IAM unused credentials')
$md.Add('')
$md.Add(('Reference date: {0} UTC | Threshold: {1} days | Users reviewed: {2}' -f $nowUtc.ToString('yyyy-MM-dd'), $maxAge, $reviewed))
$md.Add('')
$md.Add('**' + $summary + '**')
$md.Add('')
if ($rows.Count -gt 0) {
    $md.Add('| User | Credential | Last used | Days | Reason |')
    $md.Add('|---|---|---|---|---|')
    foreach ($x in $rows) { $md.Add(('| {0} | {1} | {2} | {3} | {4} |' -f (ConvertTo-MdCell $x.User), $x.Credential, $x.LastUsed, $x.DaysSinceUse, $x.Reason)) }
} else { $md.Add('No findings.') }
Write-CollectorText -Path (Join-Path $OutputDirectory 'summary.md') -Text ($md -join "`n")

# Hallazgos normalizados para el veredicto, el diff y las excepciones (clave estable: usuario + credencial).
$items = @($rows | ForEach-Object {
        $sev = 'medium'
        if ($_.LastUsed -eq 'never' -or ($null -ne $_.DaysSinceUse -and $_.DaysSinceUse -gt (2 * $maxAge))) { $sev = 'high' }
        [pscustomobject]@{ Resource = $_.User; Finding = ($_.Credential + '-unused'); Severity = $sev; Detail = $_.Reason }
    })
$coverage = 100; if ($reviewed -gt 0) { $coverage = [math]::Round(100 * ($reviewed - $usersAffected) / $reviewed, 1) }
[pscustomobject]@{ Summary = $summary; Findings = $rows.Count; FindingItems = $items; Metrics = [ordered]@{ usersReviewed = $reviewed; usersAffected = $usersAffected; coveragePct = $coverage } }

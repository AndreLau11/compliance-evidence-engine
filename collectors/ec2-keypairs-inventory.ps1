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
    ec2-keypairs-inventory: EC2 key pairs per region, their age, and whether any instance uses them.
.DESCRIPTION
    Read-only. Calls ec2:DescribeKeyPairs and ec2:DescribeInstances in each region.
    Parameters (all optional):
      regions      default ['us-east-1']   list of regions
      maxAgeDays   default 365             older than this = needs attention
      awsProfile
    Status: ROTATE (older than the limit and in use), ORPHAN_CANDIDATE (older and unused), OK,
    UNKNOWN_AGE (no creation date) or ERROR (that region could not be read; the collector fails only
    if EVERY region fails).
    Output files: ec2-keypairs.csv, summary.md
#>
$ErrorActionPreference = 'Stop'
if ($Describe) {
    return [pscustomobject]@{
        Name                = 'ec2-keypairs-inventory'
        Version             = '1.0.0'
        Description         = 'EC2 key pair inventory with age and usage.'
        RequiredPermissions = @('ec2:DescribeKeyPairs', 'ec2:DescribeInstances')
    }
}
. (Join-Path $PSScriptRoot '_common.ps1')
if (-not $OutputDirectory) { throw '-OutputDirectory is required.' }
$maxAge = [int](Get-CollectorParam $Parameters 'maxAgeDays' 365)
$regions = @(Get-CollectorParam $Parameters 'regions' @('us-east-1'))
$awsProfile = [string](Get-CollectorParam $Parameters 'awsProfile' '')
$nowUtc = $Now.ToUniversalTime()
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$rows = New-Object System.Collections.ArrayList
$failedRegions = 0
foreach ($region in $regions) {
    try {
        $kp = Invoke-CollectorAws -Invoker $AwsInvoker -Service 'ec2' -Operation 'describe-key-pairs' -Region $region -AwsProfile $awsProfile
        $inst = Invoke-CollectorAws -Invoker $AwsInvoker -Service 'ec2' -Operation 'describe-instances' -Region $region -AwsProfile $awsProfile `
            -Arguments @{ filters = 'Name=instance-state-name,Values=pending,running,stopping,stopped' }
        $usage = @{}
        if ($inst -and $inst.Reservations) {
            foreach ($rv in @($inst.Reservations)) {
                foreach ($i in @($rv.Instances)) {
                    if ($i.PSObject.Properties['KeyName'] -and $i.KeyName) {
                        $k = [string]$i.KeyName
                        if ($usage.ContainsKey($k)) { $usage[$k]++ } else { $usage[$k] = 1 }
                    }
                }
            }
        }
        $pairs = @(); if ($kp -and $kp.KeyPairs) { $pairs = @($kp.KeyPairs) }
        foreach ($p in $pairs) {
            $created = $null
            if ($p.PSObject.Properties['CreateTime']) { $created = ConvertTo-CollectorDate $p.CreateTime }
            $age = $null; if ($created) { $age = [int][math]::Floor(($nowUtc - $created).TotalDays) }
            $inUse = 0; if ($usage.ContainsKey([string]$p.KeyName)) { $inUse = $usage[[string]$p.KeyName] }
            if ($null -eq $age) { $status = 'UNKNOWN_AGE' }
            elseif ($age -gt $maxAge -and $inUse -gt 0) { $status = 'ROTATE' }
            elseif ($age -gt $maxAge) { $status = 'ORPHAN_CANDIDATE' }
            else { $status = 'OK' }
            $ct = ''; if ($created) { $ct = $created.ToString('yyyy-MM-dd') }
            $kt = ''; if ($p.PSObject.Properties['KeyType']) { $kt = [string]$p.KeyType }
            [void]$rows.Add([pscustomobject]@{ Region = $region; KeyName = [string]$p.KeyName; KeyPairId = [string]$p.KeyPairId; KeyType = $kt; Created = $ct; AgeDays = $age; InstancesUsing = $inUse; Status = $status; Detail = '' })
        }
    } catch {
        $failedRegions++
        [void]$rows.Add([pscustomobject]@{ Region = $region; KeyName = ''; KeyPairId = ''; KeyType = ''; Created = ''; AgeDays = $null; InstancesUsing = 0; Status = 'ERROR'; Detail = $_.Exception.Message })
    }
}
if ($failedRegions -gt 0 -and $failedRegions -eq $regions.Count) { throw ('Every region failed: ' + (@($rows | ForEach-Object { $_.Detail }) -join ' | ')) }

$sorted = @($rows.ToArray() | Sort-Object Region, @{ Expression = { if ($null -eq $_.AgeDays) { -1 } else { $_.AgeDays } }; Descending = $true })
Write-CollectorCsv -Path (Join-Path $OutputDirectory 'ec2-keypairs.csv') -Rows $sorted -Columns @('Region', 'KeyName', 'KeyPairId', 'KeyType', 'Created', 'AgeDays', 'InstancesUsing', 'Status', 'Detail')

$rotate = @($sorted | Where-Object { $_.Status -eq 'ROTATE' }).Count
$orphan = @($sorted | Where-Object { $_.Status -eq 'ORPHAN_CANDIDATE' }).Count
$errs = @($sorted | Where-Object { $_.Status -eq 'ERROR' }).Count
$total = @($sorted | Where-Object { $_.Status -ne 'ERROR' }).Count
$summary = '{0} key pair(s) in {1} region(s): {2} to rotate (in use, >{3} d), {4} orphan candidate(s), {5} region error(s)' -f $total, $regions.Count, $rotate, $maxAge, $orphan, $errs

$md = New-Object System.Collections.Generic.List[string]
$md.Add('# EC2 key pair inventory')
$md.Add('')
$md.Add(('Reference date: {0} UTC | Age limit: {1} days' -f $nowUtc.ToString('yyyy-MM-dd'), $maxAge))
$md.Add('')
$md.Add('**' + $summary + '**')
$md.Add('')
$md.Add('| Region | Key name | Created | Age (d) | Instances | Status |')
$md.Add('|---|---|---|---|---|---|')
foreach ($x in $sorted) {
    $st = $x.Status; if ($x.Status -eq 'ERROR') { $st = 'ERROR: ' + (ConvertTo-MdCell $x.Detail) }
    $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} |' -f $x.Region, (ConvertTo-MdCell $x.KeyName), $x.Created, $x.AgeDays, $x.InstancesUsing, $st))
}
Write-CollectorText -Path (Join-Path $OutputDirectory 'summary.md') -Text ($md -join "`n")

# Hallazgos normalizados para el veredicto, el diff y las excepciones.
$items = @($sorted | Where-Object { $_.Status -in @('ROTATE', 'ORPHAN_CANDIDATE', 'ERROR') } | ForEach-Object {
        $sev = 'medium'; $code = 'key-needs-rotation'
        if ($_.Status -eq 'ORPHAN_CANDIDATE') { $sev = 'low'; $code = 'key-orphan-candidate' }
        if ($_.Status -eq 'ERROR') { $code = 'region-read-error' }
        $res = ('{0}/{1}' -f $_.Region, $_.KeyName); if ($_.Status -eq 'ERROR') { $res = [string]$_.Region }
        [pscustomobject]@{ Resource = $res; Finding = $code; Severity = $sev; Detail = ('{0} {1}' -f $_.AgeDays, $_.Detail).Trim() }
    })
$coverage = 100; if ($total -gt 0) { $coverage = [math]::Round(100 * ($total - $rotate - $orphan) / $total, 1) }
[pscustomobject]@{ Summary = $summary; Findings = ($rotate + $orphan + $errs); FindingItems = $items; Metrics = [ordered]@{ keys = $total; toRotate = $rotate; orphans = $orphan; regionErrors = $errs; coveragePct = $coverage } }

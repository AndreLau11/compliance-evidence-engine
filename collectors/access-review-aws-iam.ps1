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
    access-review-aws-iam: input for the quarterly access review. Local IAM users (console, MFA, keys, last use, owner tag,
    privileged policy) and the root account summary of one AWS account.
.DESCRIPTION
    Source: IAM credential report + list-attached-user-policies + list-user-tags + get-account-summary. Read-only.
    Parameters (all optional):
      accountName         label written in the "account" column (default aws-account)
      privilegedPolicies  attached policy names that make a user privileged (default ["AdministratorAccess"])
      ownerTagKey         user tag that holds the owner (default "owner")
      awsProfile          AWS CLI profile name; region  region for the calls
    Output files (they are the cloud and root exports that Complete-AccessReview detects by columns):
      cloud-iam-users.csv   person, type, account, id, origin, access, privileged, console, mfa, active_keys, last_used, days_unused, owner
      root-summary.csv      account, profile, date, AccountMFAEnabled, AccountAccessKeysPresent
      summary.md
    A user that never signed in is measured from its creation date (days_unused, empty last_used).
    Limit: only policies attached directly to the user are evaluated; privileged access through groups needs a separate review.
    SSO (Identity Center) assignments are not collected here.
#>
$ErrorActionPreference = 'Stop'
if ($Describe) {
    return [pscustomobject]@{
        Name                = 'access-review-aws-iam'
        Version             = '1.0.0'
        Description         = 'IAM users (console, MFA, keys, last use, owner, privileged policy) and root summary, as input for the access review.'
        RequiredPermissions = @('iam:GenerateCredentialReport', 'iam:GetCredentialReport', 'iam:ListAttachedUserPolicies', 'iam:ListUserTags', 'iam:GetAccountSummary')
    }
}
. (Join-Path $PSScriptRoot '_common.ps1')
if (-not $OutputDirectory) { throw '-OutputDirectory is required.' }
$accountName = [string](Get-CollectorParam $Parameters 'accountName' 'aws-account')
$privPolicies = @(Get-CollectorParam $Parameters 'privilegedPolicies' @('AdministratorAccess'))
$ownerTag = [string](Get-CollectorParam $Parameters 'ownerTagKey' 'owner')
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
$report = @(([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([string]$resp.Content))) | ConvertFrom-Csv)

$yn = { param($v) if ([string]$v -eq 'true') { return 'yes' } else { return 'no' } }
$rows = New-Object System.Collections.ArrayList
foreach ($r in $report) {
    if ($r.user -eq '<root_account>') { continue }
    $attached = Invoke-CollectorAws -Service 'iam' -Operation 'list-attached-user-policies' -Arguments @{ 'user-name' = [string]$r.user } @call
    $names = @(@($attached.AttachedPolicies) | Where-Object { $_ } | ForEach-Object { [string]$_.PolicyName })
    $priv = (@($names | Where-Object { $privPolicies -contains $_ }).Count -gt 0)
    $tags = Invoke-CollectorAws -Service 'iam' -Operation 'list-user-tags' -Arguments @{ 'user-name' = [string]$r.user } @call
    $owner = ''
    foreach ($t in @($tags.Tags)) { if ([string]$t.Key -eq $ownerTag) { $owner = [string]$t.Value } }

    $dates = @($r.password_last_used, $r.access_key_1_last_used_date, $r.access_key_2_last_used_date | ForEach-Object { ConvertTo-CollectorDate $_ } | Where-Object { $_ })
    $last = $null; if ($dates.Count) { $last = ($dates | Sort-Object -Descending)[0] }
    $days = $null
    if ($last) { $days = [int][math]::Floor(($nowUtc - $last).TotalDays) }
    else { $created = ConvertTo-CollectorDate $r.user_creation_time; if ($created) { $days = [int][math]::Floor(($nowUtc - $created).TotalDays) } }
    $keys = 0; foreach ($n in 1, 2) { if ($r.("access_key_${n}_active") -eq 'true') { $keys++ } }
    [void]$rows.Add([pscustomobject]@{
            person = [string]$r.user; type = 'IAM'; account = $accountName; id = [string]$r.user; origin = 'local'
            access = ($names -join '; '); privileged = (& $yn $priv); console = (& $yn $r.password_enabled); mfa = (& $yn $r.mfa_active)
            active_keys = $keys; last_used = $(if ($last) { $last.ToString('yyyy-MM-dd') } else { '' }); days_unused = $days; owner = $owner
        })
}
$cols = @('person', 'type', 'account', 'id', 'origin', 'access', 'privileged', 'console', 'mfa', 'active_keys', 'last_used', 'days_unused', 'owner')
Write-CollectorCsv -Path (Join-Path $OutputDirectory 'cloud-iam-users.csv') -Rows @($rows.ToArray()) -Columns $cols

$sum = Invoke-CollectorAws -Service 'iam' -Operation 'get-account-summary' @call
if (-not $sum -or -not $sum.SummaryMap) { throw 'get-account-summary came back empty.' }
$rootRow = [pscustomobject]@{
    account = $accountName; profile = $awsProfile; date = $nowUtc.ToString('yyyy-MM-dd')
    AccountMFAEnabled = [string]$sum.SummaryMap.AccountMFAEnabled; AccountAccessKeysPresent = [string]$sum.SummaryMap.AccountAccessKeysPresent
}
Write-CollectorCsv -Path (Join-Path $OutputDirectory 'root-summary.csv') -Rows @($rootRow) -Columns @('account', 'profile', 'date', 'AccountMFAEnabled', 'AccountAccessKeysPresent')

$rootIssues = 0
if ($rootRow.AccountMFAEnabled -eq '0') { $rootIssues++ }
if ($rootRow.AccountAccessKeysPresent -match '^\d+$' -and [int]$rootRow.AccountAccessKeysPresent -gt 0) { $rootIssues++ }
$noMfa = @($rows | Where-Object { $_.console -eq 'yes' -and $_.mfa -eq 'no' }).Count
$privCount = @($rows | Where-Object { $_.privileged -eq 'yes' }).Count
$noOwner = @($rows | Where-Object { -not $_.owner }).Count
$summary = '{0} IAM user(s): {1} with console and no MFA, {2} privileged, {3} without owner tag; root issues: {4}' -f $rows.Count, $noMfa, $privCount, $noOwner, $rootIssues

$md = New-Object System.Collections.Generic.List[string]
$md.Add('# Access review input: IAM users')
$md.Add('')
$md.Add(('Reference date: {0} UTC | Account label: {1}' -f $nowUtc.ToString('yyyy-MM-dd'), $accountName))
$md.Add('')
$md.Add('**' + $summary + '**')
$md.Add('')
$md.Add('| User | Console | MFA | Active keys | Last used | Days unused | Privileged | Owner |')
$md.Add('|---|---|---|---|---|---|---|---|')
foreach ($x in $rows) { $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} |' -f (ConvertTo-MdCell $x.person), $x.console, $x.mfa, $x.active_keys, $x.last_used, $x.days_unused, $x.privileged, (ConvertTo-MdCell $x.owner))) }
Write-CollectorText -Path (Join-Path $OutputDirectory 'summary.md') -Text ($md -join "`n")

[pscustomobject]@{ Summary = $summary; Findings = ($noMfa + $privCount + $rootIssues) }

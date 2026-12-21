function Start-AccessReview {
    <#
    .SYNOPSIS
        Start phase of the quarterly access review: one request per owner, written as evidence and optionally as a draft.
    .DESCRIPTION
        For every owner (systems they administer, plus the registry if they hold it) it builds a request with the due date
        (configured business days after -Date). Delivery channel (-Provider, default from the configuration):
          File     Markdown file only (portable, nothing leaves the machine)
          Eml      Markdown + .eml (X-Unsent: opens as a draft in any mail client)
          Outlook  Markdown + an Outlook DRAFT through COM (Windows only)
        Nothing is ever sent: Outlook requests are saved as drafts for a person to review and send.
        The requests, requests.csv and summary.md are sealed with a manifest.json under <Root>/evidence/<controlId>/<date>/.
        It is idempotent per period: an owner who already has a request for the period is skipped (use -Force to repeat).
        -CollectAws also runs the read-only collector access-review-aws-iam into <InputPath>/aws-<date>.
    .EXAMPLE
        Start-AccessReview -ConfigPath ./access-review.json -Root D:\evidence -Date 2027-02-01 -Provider Eml
    .OUTPUTS
        Object with Period, Start, Due, Requests, Folder, Manifest and Collected. With -DryRun nothing is written.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [ValidateSet('File', 'Eml', 'Outlook')][string]$Provider,
        [switch]$CollectAws,
        [string]$InputPath,
        [scriptblock]$AwsInvoker,
        [string]$AwsProfile,
        [switch]$Force,
        [switch]$DryRun
    )
    $started = [DateTime]::UtcNow
    $cfg = Read-ArConfig -Path $ConfigPath
    if (-not $Provider) { $Provider = [string]$cfg.channel.provider }
    $paths = Get-CeePaths -Root $Root
    $period = Get-ArPeriod $Date
    $due = Add-ArBusinessDays -Date $Date -Days $cfg.calendar.dueBusinessDays -Holidays $cfg.calendar.holidays
    $requests = @(New-ArRequests -Config $cfg -Period $period -Date $Date -Due $due)
    if ($requests.Count -eq 0) { throw 'No owner has a system or the registry assigned: nothing to request.' }
    if ($CollectAws -and -not $InputPath) { throw '-CollectAws needs -InputPath (the folder where the cycle files are gathered).' }

    $existing = @{}
    if (-not $Force) { $existing = Get-ArExistingRequests -Paths $paths -ControlId $cfg.controlId -Period $period }
    $todo = @($requests | Where-Object { -not $existing.ContainsKey($_.OwnerId) })
    $skipped = @($requests | Where-Object { $existing.ContainsKey($_.OwnerId) })
    $rows = New-Object System.Collections.ArrayList
    foreach ($r in $skipped) {
        [void]$rows.Add([pscustomobject]@{ Period = $period; OwnerId = $r.OwnerId; Owner = $r.Owner; Email = $r.Email; Systems = $r.Systems; Subject = $r.Subject; Due = $r.Due.ToString('yyyy-MM-dd'); Provider = $Provider; Status = ('Skipped (already requested in ' + $existing[$r.OwnerId] + ')'); File = '' })
    }
    $result = [ordered]@{ Period = $period; Start = $Date.Date; Due = $due; Requests = @(); Folder = ''; Manifest = $null; Collected = '' }
    if ($DryRun) {
        foreach ($r in $todo) { [void]$rows.Add([pscustomobject]@{ Period = $period; OwnerId = $r.OwnerId; Owner = $r.Owner; Email = $r.Email; Systems = $r.Systems; Subject = $r.Subject; Due = $r.Due.ToString('yyyy-MM-dd'); Provider = $Provider; Status = 'DryRun (nothing written)'; File = '' }) }
        $result.Requests = @($rows.ToArray())
        return [pscustomobject]$result
    }
    if ($todo.Count -eq 0) { $result.Requests = @($rows.ToArray()); return [pscustomobject]$result }

    $folder = New-ArEvidenceFolder -Paths $paths -ControlId $cfg.controlId -Date $Date
    $reqDir = Join-Path $folder 'requests'
    foreach ($r in $todo) {
        $status = 'Created'; $file = ''
        try {
            $md = "# {0}`n`nTo: {1} <{2}>`nDue: {3:yyyy-MM-dd}`n`n{4}`n" -f $r.Subject, $r.Owner, $r.Email, $r.Due, $r.Body
            Write-CeeText -Path (Join-Path $reqDir ($r.OwnerId + '.md')) -Text $md
            $file = 'requests/' + $r.OwnerId + '.md'
            if ($Provider -eq 'Eml') { Write-ArEml -Path (Join-Path $reqDir ($r.OwnerId + '.eml')) -Request $r -From ([string]$cfg.channel.from) -Date $Date }
            elseif ($Provider -eq 'Outlook') { Send-CeeOutlookMessage -To @($r.Email) -Subject $r.Subject -Body $r.Body -Mode Draft; $status = 'Draft' }
        } catch { $status = 'FAILED: ' + $_.Exception.Message }
        [void]$rows.Add([pscustomobject]@{ Period = $period; OwnerId = $r.OwnerId; Owner = $r.Owner; Email = $r.Email; Systems = $r.Systems; Subject = $r.Subject; Due = $r.Due.ToString('yyyy-MM-dd'); Provider = $Provider; Status = $status; File = $file })
    }
    Write-ArCsv -Path (Join-Path $folder 'requests.csv') -Rows @($rows.ToArray()) -Columns @('Period', 'OwnerId', 'Owner', 'Email', 'Systems', 'Subject', 'Due', 'Provider', 'Status', 'File')

    if ($CollectAws) {
        $collector = Join-Path (Get-CeeDefaultCollectorsPath) 'access-review-aws-iam.ps1'
        try {
            $outDir = Join-Path $InputPath ('aws-' + $Date.ToString('yyyy-MM-dd'))
            New-Item -ItemType Directory -Force -Path $outDir | Out-Null
            $splat = @{ Parameters = @{ awsProfile = $AwsProfile }; OutputDirectory = $outDir; Now = $Date }
            if ($AwsInvoker) { $splat['AwsInvoker'] = $AwsInvoker }
            $c = @(& $collector @splat) | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['Summary'] } | Select-Object -Last 1
            $result.Collected = 'OK: ' + [string]$c.Summary + ' -> ' + $outDir
        } catch { $result.Collected = 'FAILED: ' + $_.Exception.Message }
    }

    $md = New-Object System.Collections.Generic.List[string]
    $md.Add(('# Access review {0} - start' -f $period))
    $md.Add('')
    $md.Add(('Requests dated {0:yyyy-MM-dd}; replies due **{1:yyyy-MM-dd}** ({2} business days). Provider: {3}. Nothing was sent: Outlook requests are drafts.' -f $Date, $due, $cfg.calendar.dueBusinessDays, $Provider))
    $md.Add('')
    $md.Add('| Owner | Systems | Status | Subject |')
    $md.Add('|---|---|---|---|')
    foreach ($x in $rows) { $md.Add(('| {0} | {1} | {2} | {3} |' -f (ConvertTo-ArMd $x.Owner), $x.Systems, (ConvertTo-ArMd $x.Status), (ConvertTo-ArMd $x.Subject))) }
    if ($result.Collected) { $md.Add(''); $md.Add('Cloud collector: ' + (ConvertTo-ArMd $result.Collected)) }
    Write-CeeText -Path (Join-Path $folder 'summary.md') -Text (($md -join "`n") + "`n")

    $summary = '{0} request(s) for {1}, due {2:yyyy-MM-dd}' -f $todo.Count, $period, $due
    $man = Write-ArManifest -Folder $folder -Config $cfg -Phase 'start' -Period $period -Date $Date -Summary $summary -Findings $null -StartedUtc $started
    $result.Requests = @($rows.ToArray()); $result.Folder = $folder; $result.Manifest = $man
    return [pscustomobject]$result
}

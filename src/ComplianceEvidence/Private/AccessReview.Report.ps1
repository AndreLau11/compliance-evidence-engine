# Access review: requests to the owners, the report files and the SHA-256 seal. ASCII only.
# The seal reuses the engine's manifest.json (same schema as a collector run), so Test-EvidenceIntegrity and
# New-EvidenceIndex verify and index access-review evidence like any other control.

$script:ArExpectedColumns = @{
    registry  = 'person, status, access   (access = "System: role, role; System: role")'
    directory = 'upn, mfa_status   (optional: display_name, blocked, admin_role, last_sign_in, type, owner)'
    tickets   = 'email, user_status, last_seen_<product>   (optional: name, org_role, groups, owner)'
    code      = 'login, tfa_enabled   (optional: name, role, email, owner)'
    edge      = 'email, two_factor   (optional: name, super_admin, status, owner)'
    cloud     = 'person, privileged, account, type   (optional: id, origin, access, console, mfa, active_keys, last_used, days_unused, owner)'
}

function ConvertTo-ArMd {
    param($Value)
    return (([string]$Value) -replace '\|', '\|' -replace "[\r\n]+", ' ')
}

# UTF-8 (no BOM) CSV that keeps its header even without rows.
function Write-ArCsv {
    param([Parameter(Mandatory)][string]$Path, [object[]]$Rows, [Parameter(Mandatory)][string[]]$Columns)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    if ($Rows -and @($Rows).Count -gt 0) { $text = (($Rows | Select-Object $Columns | ConvertTo-Csv -NoTypeInformation) -join "`n") + "`n" }
    else { $text = (($Columns | ForEach-Object { '"' + $_ + '"' }) -join ',') + "`n" }
    [IO.File]::WriteAllText($Path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

# Folder for one generation of evidence. Never reuses an existing one (a repeat the same day becomes <date>_2).
function New-ArEvidenceFolder {
    param([Parameter(Mandatory)]$Paths, [Parameter(Mandatory)][string]$ControlId, [Parameter(Mandatory)][datetime]$Date)
    $folder = Get-CeeUniqueDirectory -Path (Join-Path (Join-Path $Paths.Evidence $ControlId) $Date.ToString('yyyy-MM-dd'))
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    return $folder
}

# Seals a folder: SHA-256 of every file in manifest.json (written last, at generation time). Same schema as Invoke-CeeControl.
function Write-ArManifest {
    param(
        [Parameter(Mandatory)][string]$Folder, [Parameter(Mandatory)]$Config, [Parameter(Mandatory)][string]$Phase,
        [Parameter(Mandatory)][string]$Period, [Parameter(Mandatory)][datetime]$Date, [Parameter(Mandatory)][string]$Summary,
        $Findings = $null, [datetime]$StartedUtc = ([DateTime]::UtcNow)
    )
    $files = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -Recurse -File | Where-Object { $_.Name -ne 'manifest.json' } | Sort-Object FullName)) {
        $files += [ordered]@{ path = (Get-CeeRelativePath -Base $Folder -Path $f.FullName); bytes = $f.Length; sha256 = (Get-CeeSha256 -Path $f.FullName) }
    }
    $manifest = [ordered]@{
        schemaVersion = 1
        controlId     = $Config.controlId
        controlName   = $Config.name
        framework     = $Config.framework
        owner         = $(if ($Config.registry.owner -and $Config.ownerMap.ContainsKey([string]$Config.registry.owner)) { [string]$Config.ownerMap[[string]$Config.registry.owner].name } else { '' })
        period        = $Period
        runDate       = $Date.ToString('yyyy-MM-dd')
        startedUtc    = $StartedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
        finishedUtc   = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        collector     = [ordered]@{ name = 'access-review'; version = '1.0.0' }
        phase         = $Phase
        runner        = (Get-CeeRunnerInfo)
        result        = 'OK'
        error         = ''
        summary       = $Summary
        findings      = $Findings
        files         = $files
    }
    $path = Join-Path $Folder 'manifest.json'
    Write-CeeJson -Path $path -Object $manifest
    return [pscustomobject]@{ Path = $path; Sha256 = (Get-CeeSha256 -Path $path); Files = $files.Count }
}

# ------------------------------------------------------------------ requests (start phase)
function Get-ArSystemRequestLines {
    param($System)
    return ('- {0} ({1}): export ALL accounts, disabled ones included, as CSV. Required columns: {2}' -f $System.label, $System.id, $script:ArExpectedColumns[[string]$System.type])
}

# One request per owner, covering every system the owner administers (and the registry, when the owner holds it).
function New-ArRequests {
    param([Parameter(Mandatory)]$Config, [Parameter(Mandatory)][string]$Period, [Parameter(Mandatory)][datetime]$Date, [Parameter(Mandatory)][datetime]$Due)
    $out = New-Object System.Collections.ArrayList
    foreach ($owner in @($Config.owners)) {
        $mine = @($Config.systems | Where-Object { [string]$_.owner -eq [string]$owner.id })
        $isReg = ([string]$Config.registry.owner -eq [string]$owner.id)
        if ($mine.Count -eq 0 -and -not $isReg) { continue }
        $labels = @($mine | ForEach-Object { $_.label })
        if ($isReg) { $labels += $Config.registry.label }
        $subject = 'Access review {0} - request for user lists - {1}' -f $Period, ($labels -join ' / ')
        $b = New-Object System.Collections.Generic.List[string]
        $b.Add(('Hello {0},' -f $owner.name))
        $b.Add('')
        $b.Add(('We are running the quarterly access review ({0}). We need the current list of accounts of the following systems:' -f $Config.framework))
        $b.Add('')
        foreach ($s in $mine) { $b.Add((Get-ArSystemRequestLines $s)); if ($s.ContainsKey('request') -and $s['request']) { $b.Add('  ' + [string]$s['request']) } }
        if ($isReg) { $b.Add(('- {0}: export every person with their status and the access they should have. Required columns: {1}' -f $Config.registry.label, $script:ArExpectedColumns['registry'])) }
        $b.Add('')
        $b.Add(('Please reply by {0:yyyy-MM-dd} ({1} business days after {2:yyyy-MM-dd}) with the file(s) attached. A screenshot is accepted only when the system cannot export; it will be listed as NO EVIDENCE until someone transcribes it.' -f $Due, $Config.calendar.dueBusinessDays, $Date))
        $b.Add('Never send passwords, tokens or keys. If an account should be removed, say so in the reply instead of removing it yourself: the decision is recorded in the review.')
        $b.Add('')
        $b.Add('Thank you.')
        [void]$out.Add([pscustomobject]@{
                OwnerId = [string]$owner.id; Owner = [string]$owner.name; Email = [string]$owner.email
                Systems = ((@($mine | ForEach-Object { $_.id }) + @($(if ($isReg) { 'registry' }))) -join ', ')
                Subject = $subject; Body = ($b -join "`n"); Due = $Due
            })
    }
    return @($out.ToArray())
}

# RFC 5322 message; X-Unsent makes Outlook open it as a draft. The tool never sends anything.
function Write-ArEml {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Request, [Parameter(Mandatory)][string]$From, [Parameter(Mandatory)][datetime]$Date)
    $hdr = @(
        'From: ' + $From
        'To: ' + $Request.Email
        'Subject: ' + $Request.Subject
        'Date: ' + $Date.ToUniversalTime().ToString('ddd, dd MMM yyyy HH:mm:ss +0000', [Globalization.CultureInfo]::InvariantCulture)
        'MIME-Version: 1.0'
        'Content-Type: text/plain; charset=utf-8'
        'Content-Transfer-Encoding: 8bit'
        'X-Unsent: 1'
    )
    $text = ($hdr -join "`r`n") + "`r`n`r`n" + (([string]$Request.Body) -replace "`r?`n", "`r`n") + "`r`n"
    Write-CeeText -Path $Path -Text $text
}

function Get-ArExistingRequests {
    param([Parameter(Mandatory)]$Paths, [Parameter(Mandatory)][string]$ControlId, [Parameter(Mandatory)][string]$Period)
    $done = @{}
    $dir = Join-Path $Paths.Evidence $ControlId
    if (-not (Test-Path -LiteralPath $dir)) { return $done }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Directory)) {
        $csv = Join-Path $f.FullName 'requests.csv'
        if (-not (Test-Path -LiteralPath $csv)) { continue }
        foreach ($r in @(Import-Csv -LiteralPath $csv -Encoding UTF8)) {
            if ([string]$r.Period -eq $Period -and [string]$r.Status -in @('Created', 'Draft')) { $done[[string]$r.OwnerId] = $f.Name }
        }
    }
    return $done
}

# Latest closed cycle with a findings.csv, from a period other than the current one.
function Get-ArPreviousFindingsPath {
    param([Parameter(Mandatory)]$Paths, [Parameter(Mandatory)][string]$ControlId, [Parameter(Mandatory)][string]$Period)
    $dir = Join-Path $Paths.Evidence $ControlId
    if (-not (Test-Path -LiteralPath $dir)) { return '' }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Directory | Sort-Object Name -Descending)) {
        $csv = Join-Path $f.FullName 'findings.csv'
        $man = Join-Path $f.FullName 'manifest.json'
        if (-not (Test-Path -LiteralPath $csv) -or -not (Test-Path -LiteralPath $man)) { continue }
        try { $m = Read-CeeJson -Path $man } catch { continue }
        if ([string]$m.period -ne $Period -and [string]$m.phase -eq 'close') { return $csv }
    }
    return ''
}

# ------------------------------------------------------------------ close phase files
function New-ArSummaryMarkdown {
    param($Config, [string]$Period, [datetime]$Date, $Analysis, $Data, $FollowUp, [string]$PreviousPath)
    $md = New-Object System.Collections.Generic.List[string]
    $md.Add(('# Access review {0} - close' -f $Period))
    $md.Add('')
    $md.Add(('Cut-off date: **{0:yyyy-MM-dd}** | Inactivity threshold: **{1} days** | Framework: {2}' -f $Date, $Config.rules.staleDays, $Config.framework))
    $md.Add('')
    $f = @($Analysis.Findings)
    $md.Add(('Findings: **{0}** (critical {1}, high {2}, medium {3}, low {4}) | Limitations: **{5}**' -f @($f | Where-Object { $_.Severity -ne 'Limitation' }).Count,
            @($f | Where-Object { $_.Severity -eq 'Critical' }).Count, @($f | Where-Object { $_.Severity -eq 'High' }).Count,
            @($f | Where-Object { $_.Severity -eq 'Medium' }).Count, @($f | Where-Object { $_.Severity -eq 'Low' }).Count,
            @($f | Where-Object { $_.Severity -eq 'Limitation' }).Count))
    $md.Add('')
    $md.Add('## Verdict by system')
    $md.Add('')
    $md.Add('| System | Verdict | Detail | Source file |')
    $md.Add('|---|---|---|---|')
    foreach ($v in $Analysis.Verdicts) { $md.Add(('| {0} | **{1}** | {2} | {3} |' -f (ConvertTo-ArMd $v.Label), $v.Verdict, (ConvertTo-ArMd $v.Detail), (ConvertTo-ArMd $v.File))) }
    $md.Add('')
    $md.Add('## Findings')
    $md.Add('')
    if ($f.Count -eq 0) { $md.Add('No findings.') }
    else {
        $md.Add('| Id | Severity | System | Rule | Finding | Action | Owner |')
        $md.Add('|---|---|---|---|---|---|---|')
        foreach ($x in $f) { $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} |' -f $x.Id, $x.Severity, $x.System, $x.Rule, (ConvertTo-ArMd $x.Finding), (ConvertTo-ArMd $x.Action), (ConvertTo-ArMd $x.Owner))) }
    }
    $md.Add('')
    $md.Add('## Follow-up of the previous cycle')
    $md.Add('')
    if (-not $PreviousPath) { $md.Add('No previous cycle found: nothing to follow up.') }
    elseif (@($FollowUp).Count -eq 0) { $md.Add('The previous cycle had no findings.') }
    else {
        $md.Add('| Previous id | Severity | System | Rule | Status | Detail |')
        $md.Add('|---|---|---|---|---|---|')
        foreach ($x in $FollowUp) { $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} |' -f $x.PreviousId, $x.Severity, $x.System, $x.Rule, $x.Status, (ConvertTo-ArMd $x.Detail))) }
    }
    $md.Add('')
    $md.Add('## Files used')
    $md.Add('')
    foreach ($k in $Data.Sources.Keys) {
        $s = $Data.Sources[$k]
        $md.Add(('- {0}: {1}{2}' -f $k, $(if ($s.Status -eq 'OK') { $s.File } else { $s.Status }), $(if (@($s.Others).Count) { ' (older files of the same kind ignored: ' + (@($s.Others) -join ', ') + ')' } else { '' })))
    }
    $md.Add('')
    $md.Add('The sealed hashes of every file in this folder are in `manifest.json`.')
    return (($md -join "`n") + "`n")
}

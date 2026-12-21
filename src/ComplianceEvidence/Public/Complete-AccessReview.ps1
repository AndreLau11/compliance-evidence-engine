function Complete-AccessReview {
    <#
    .SYNOPSIS
        Close phase of the quarterly access review: archive the replies, evaluate, follow up the previous cycle and seal.
    .DESCRIPTION
        1. Copies everything in -InputPath into <Root>/evidence/<controlId>/<date>/responses (never overwrites: each run
           gets its own folder).
        2. Detects the exports by their columns, cross-checks them against the registry and applies the rules
           (see Get-AccessReviewFinding). A missing export is NO EVIDENCE, an unreadable file is UNRECOGNIZED.
        3. Follows up the findings of the previous closed cycle (found automatically, or -Previous): Corrected / Persists /
           Not verifiable with this data.
        4. Writes findings.csv (with empty Status / ClosedOn / ClosureEvidence columns for the people who close them),
           followup.csv, cross-check.csv, accounts-normalized.csv and summary.md.
        5. Seals the folder: manifest.json with the SHA-256 of every file, computed when the files are generated. A sealed
           folder is never edited; a new run creates a new one. Verify later with Test-EvidenceIntegrity.
        Everything is read-only towards the systems under review: no account is changed and nothing is sent.
    .PARAMETER InputPath
        Folder with the files received from the owners (and the registry export).
    .PARAMETER PersonMap
        Optional CSV: pattern plus one column per system id ("-" = no account there).
    .PARAMETER Previous
        findings.csv of the previous cycle (default: the latest closed cycle of another period under <Root>).
    .PARAMETER DryRun
        Evaluates and returns the result without writing anything.
    .OUTPUTS
        Object with Period, Folder, Findings, Verdicts, FollowUp and Manifest (Path, Sha256, Files).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [Parameter(Mandatory)][string]$InputPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [string]$PersonMap,
        [string]$Previous,
        [switch]$DryRun
    )
    $started = [DateTime]::UtcNow
    $cfg = Read-ArConfig -Path $ConfigPath
    $paths = Get-CeePaths -Root $Root
    $in = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InputPath)
    if (-not (Test-Path -LiteralPath $in -PathType Container)) { throw "Input folder not found: $InputPath" }
    $inFull = [IO.Path]::GetFullPath($in).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ([IO.Path]::GetFullPath($paths.Evidence).StartsWith($inFull, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The evidence root is inside the input folder: choose an input folder that does not contain the evidence.'
    }
    $period = Get-ArPeriod $Date
    $map = @(Import-ArPersonMap -Path $PersonMap)
    if (-not $Previous) { $Previous = Get-ArPreviousFindingsPath -Paths $paths -ControlId $cfg.controlId -Period $period }

    $folder = ''; $source = $in
    if (-not $DryRun) {
        $folder = New-ArEvidenceFolder -Paths $paths -ControlId $cfg.controlId -Date $Date
        $resp = Join-Path $folder 'responses'
        foreach ($f in @(Get-ChildItem -LiteralPath $in -Recurse -File | Sort-Object FullName)) {
            $rel = Get-CeeRelativePath -Base $in -Path $f.FullName
            $dest = Join-Path $resp $rel
            $dir = Split-Path -Parent $dest
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
            Copy-Item -LiteralPath $f.FullName -Destination $dest
        }
        if (-not (Test-Path -LiteralPath $resp)) { New-Item -ItemType Directory -Force -Path $resp | Out-Null }
        $source = $resp
    }

    $data = Import-ArData -Path $source -Config $cfg -Today $Date
    $analysis = Invoke-ArAnalysis -Data $data -Config $cfg -Map $map -Today $Date
    $avail = @{ registry = ($data.Sources['registry'].Status -eq 'OK'); root = ($data.Sources['root'].Status -eq 'OK') }
    foreach ($s in $cfg.systems) { $avail[[string]$s.id] = ($data.Sources[$s.type].Status -eq 'OK') }
    $follow = @()
    if ($Previous) {
        if (-not (Test-Path -LiteralPath $Previous -PathType Leaf)) { throw "Previous findings not found: $Previous" }
        $follow = @(Get-ArFollowUp -Previous @(Import-Csv -LiteralPath $Previous -Encoding UTF8) -Current $analysis.Findings -Available $avail -DateText $Date.ToString('yyyy-MM-dd'))
    }
    $result = [ordered]@{
        Period = $period; Folder = $folder; Findings = @($analysis.Findings); Verdicts = @($analysis.Verdicts); FollowUp = $follow
        Cross = @($analysis.Cross); Previous = $Previous; Manifest = $null
    }
    if ($DryRun) { return [pscustomobject]$result }

    $rows = @($analysis.Findings | ForEach-Object {
            [pscustomobject]@{ Id = $_.Id; Severity = $_.Severity; Rule = $_.Rule; System = $_.System; Subjects = (@($_.Subjects) -join '; '); Finding = $_.Finding; Action = $_.Action; Owner = $_.Owner; Source = $_.Source; Status = ''; ClosedOn = ''; ClosureEvidence = '' }
        })
    Write-ArCsv -Path (Join-Path $folder 'findings.csv') -Rows $rows -Columns @('Id', 'Severity', 'Rule', 'System', 'Subjects', 'Finding', 'Action', 'Owner', 'Source', 'Status', 'ClosedOn', 'ClosureEvidence')
    if ($Previous) { Write-ArCsv -Path (Join-Path $folder 'followup.csv') -Rows $follow -Columns @('PreviousId', 'Severity', 'Rule', 'System', 'Subjects', 'Status', 'Detail', 'Related') }
    Write-ArCsv -Path (Join-Path $folder 'cross-check.csv') -Rows @($analysis.Cross) -Columns @('Person', 'Status', 'System', 'Registered', 'Account', 'Actual', 'Result', 'Note')
    $accRows = @($data.Accounts | ForEach-Object {
            [pscustomobject]@{ System = $_.System; Account = $_.Id; Name = $_.Name; Kind = $_.Kind; Active = $_.Active; Admin = $_.Admin; Mfa = $(if ($null -eq $_.Mfa) { '' } else { $_.Mfa }); Idle = (Format-ArIdle (Get-ArIdleDays -Account $_ -Today $Date)); Owner = $_.Owner; Person = $_.Person; Detail = $_.Detail }
        })
    Write-ArCsv -Path (Join-Path $folder 'accounts-normalized.csv') -Rows $accRows -Columns @('System', 'Account', 'Name', 'Kind', 'Active', 'Admin', 'Mfa', 'Idle', 'Owner', 'Person', 'Detail')
    Write-CeeText -Path (Join-Path $folder 'summary.md') -Text (New-ArSummaryMarkdown -Config $cfg -Period $period -Date $Date -Analysis $analysis -Data $data -FollowUp $follow -PreviousPath $Previous)

    $real = @($analysis.Findings | Where-Object { $_.Severity -ne 'Limitation' })
    $lim = @($analysis.Findings | Where-Object { $_.Severity -eq 'Limitation' })
    $summary = '{0}: {1} finding(s) ({2} critical, {3} high), {4} limitation(s)' -f $period, $real.Count, @($real | Where-Object { $_.Severity -eq 'Critical' }).Count, @($real | Where-Object { $_.Severity -eq 'High' }).Count, $lim.Count
    $result.Manifest = Write-ArManifest -Folder $folder -Config $cfg -Phase 'close' -Period $period -Date $Date -Summary $summary -Findings $real.Count -StartedUtc $started
    $result.Summary = $summary
    return [pscustomobject]$result
}

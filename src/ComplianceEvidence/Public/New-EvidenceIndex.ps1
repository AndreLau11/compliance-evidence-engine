function New-EvidenceIndex {
    <#
    .SYNOPSIS
        Builds an index (Markdown, HTML and JSON) of all evidence with its state and hashes.
    .DESCRIPTION
        Walks <Root>/evidence, re-verifies every folder (Test-EvidenceIntegrity) and writes index.md,
        index.html and index.json to <Root>/index (or -OutDir). The SHA-256 of every manifest is kept as an
        anchor in index.json and is NOT replaced on later rebuilds: if a manifest changes afterwards
        the entry shows MANIFEST_CHANGED.
    .OUTPUTS
        The index entries (one object per evidence folder).
    #>
    [CmdletBinding()]
    param(
        [string]$Root = './cee-data',
        [string]$OutDir,
        [ValidateSet('Markdown', 'Html', 'Json')][string[]]$Format = @('Markdown', 'Html', 'Json'),
        [datetime]$Date = (Get-Date)
    )
    $paths = Get-CeePaths -Root $Root
    if (-not $OutDir) { $OutDir = $paths.Index }
    $OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
    $prevIndex = Join-Path $OutDir 'index.json'
    $anchors = @{}
    if (Test-Path -LiteralPath $prevIndex) {
        try { foreach ($e in @((Read-CeeJson -Path $prevIndex).entries)) { $anchors[[string]$e.folder] = [string]$e.manifestSha256 } } catch { }
    }
    # Verification uses the previous index as the anchor source.
    $checks = @(Test-EvidenceIntegrity -Root $Root -IndexPath $prevIndex)

    $entries = New-Object System.Collections.ArrayList
    foreach ($chk in $checks) {
        $manPath = Join-Path $chk.Folder 'manifest.json'
        $rel = Get-CeeRelativePath -Base $paths.Root -Path $chk.Folder
        $m = $null
        if (Test-Path -LiteralPath $manPath) { try { $m = Read-CeeJson -Path $manPath } catch { $m = $null } }
        $anchor = ''
        if ($anchors.ContainsKey($rel)) { $anchor = $anchors[$rel] }
        elseif ($m) { $anchor = Get-CeeSha256 -Path $manPath }
        $files = @()
        if ($m) { foreach ($f in @($m.files)) { $files += [ordered]@{ path = [string]$f.path; bytes = [long]$f.bytes; sha256 = [string]$f.sha256 } } }
        [void]$entries.Add([ordered]@{
                controlId       = $chk.ControlId
                name            = $(if ($m) { [string]$m.controlName } else { '' })
                framework       = $(if ($m) { [string]$m.framework } else { '' })
                period          = $(if ($m) { [string]$m.period } else { '' })
                date            = $chk.Date
                folder          = $rel
                result          = $(if ($m) { [string]$m.result } else { 'UNKNOWN' })
                collector       = $(if ($m) { ('{0} {1}' -f $m.collector.name, $m.collector.version).Trim() } else { '' })
                findings        = $(if ($m -and $null -ne $m.findings) { [int]$m.findings } else { $null })
                finishedUtc     = $(if ($m) { Format-CeeDate $m.finishedUtc } else { '' })
                integrity       = $chk.Status
                integrityDetail = @($chk.Details)
                manifestSha256  = $anchor
                files           = $files
            })
    }
    $sorted = @($entries.ToArray() | Sort-Object @{ Expression = { $_.date }; Descending = $true }, @{ Expression = { $_.controlId } })
    $generated = $Date.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    if ($Date.TimeOfDay.Ticks -eq 0) { $generated = $Date.ToString('yyyy-MM-dd') }   # date-only input (demos, tests): keep it as given
    $valid = @($sorted | Where-Object { $_.integrity -eq 'Valid' }).Count
    $okRuns = @($sorted | Where-Object { $_.result -eq 'OK' }).Count
    $failedRuns = @($sorted | Where-Object { $_.result -eq 'FAILED' }).Count

    if ($Format -contains 'Json') {
        Write-CeeJson -Path (Join-Path $OutDir 'index.json') -Object ([ordered]@{ schemaVersion = 1; generated = $generated; entries = $sorted })
    }
    if ($Format -contains 'Markdown') {
        $md = New-Object System.Collections.Generic.List[string]
        $md.Add('# Evidence index')
        $md.Add('')
        $md.Add(('Generated: {0} | Evidence folders: **{1}** | Run OK: **{2}** | Run FAILED: **{3}** | Integrity valid: **{4}/{1}**' -f $generated, $sorted.Count, $okRuns, $failedRuns, $valid))
        $md.Add('')
        $md.Add('| Date | Control | Name | Period | Result | Findings | Integrity | Files | Manifest SHA-256 |')
        $md.Add('|---|---|---|---|---|---|---|---|---|')
        foreach ($e in $sorted) {
            $fnd = ''; if ($null -ne $e.findings) { $fnd = [string]$e.findings }
            $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} | `{8}` |' -f $e.date, $e.controlId, $e.name, $e.period, $e.result, $fnd, $e.integrity, @($e.files).Count, $e.manifestSha256.Substring(0, [math]::Min(16, $e.manifestSha256.Length))))
        }
        $md.Add('')
        $md.Add('## File hashes (SHA-256)')
        foreach ($e in $sorted) {
            $md.Add('')
            $md.Add(('### {0} - {1} ({2}) - {3}' -f $e.controlId, $e.name, $e.date, $e.integrity))
            if (@($e.integrityDetail).Count -gt 0) { foreach ($d in $e.integrityDetail) { $md.Add('- ' + $d) } }
            $md.Add('')
            $md.Add('| File | Bytes | SHA-256 |')
            $md.Add('|---|---|---|')
            foreach ($f in $e.files) { $md.Add(('| {0} | {1} | `{2}` |' -f $f.path, $f.bytes, $f.sha256)) }
        }
        $md.Add('')
        $md.Add('To verify: `Test-EvidenceIntegrity -Root <root>` recomputes every hash against its manifest.')
        Write-CeeText -Path (Join-Path $OutDir 'index.md') -Text ($md -join "`n")
    }
    if ($Format -contains 'Html') {
        $enc = { param($s) [System.Net.WebUtility]::HtmlEncode([string]$s) }
        $h = New-Object System.Collections.Generic.List[string]
        $h.Add('<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Evidence index</title>')
        $h.Add('<style>body{font-family:system-ui,sans-serif;margin:2rem;color:#1b1f23}table{border-collapse:collapse;width:100%;margin:1rem 0}th,td{border:1px solid #d0d7de;padding:.35rem .6rem;text-align:left;font-size:.9rem}th{background:#f6f8fa}code{font-size:.8rem}.Valid,.OK{color:#1a7f37;font-weight:600}.Tampered,.FAILED{color:#cf222e;font-weight:600}.NoManifest,.UNKNOWN{color:#9a6700;font-weight:600}</style></head><body>')
        $h.Add('<h1>Evidence index</h1>')
        $h.Add(('<p>Generated: {0} &middot; Folders: <b>{1}</b> &middot; Run OK: <b>{2}</b> &middot; Run FAILED: <b>{3}</b> &middot; Integrity valid: <b>{4}/{1}</b></p>' -f (& $enc $generated), $sorted.Count, $okRuns, $failedRuns, $valid))
        $h.Add('<table><thead><tr><th>Date</th><th>Control</th><th>Name</th><th>Period</th><th>Result</th><th>Findings</th><th>Integrity</th><th>Files</th></tr></thead><tbody>')
        foreach ($e in $sorted) {
            $fnd = ''; if ($null -ne $e.findings) { $fnd = [string]$e.findings }
            $h.Add(('<tr><td>{0}</td><td>{1}</td><td>{2}</td><td>{3}</td><td class="{4}">{4}</td><td>{5}</td><td class="{6}">{6}</td><td>{7}</td></tr>' -f (& $enc $e.date), (& $enc $e.controlId), (& $enc $e.name), (& $enc $e.period), (& $enc $e.result), $fnd, (& $enc $e.integrity), @($e.files).Count))
        }
        $h.Add('</tbody></table><h2>File hashes (SHA-256)</h2>')
        foreach ($e in $sorted) {
            $h.Add(('<h3>{0} - {1} ({2})</h3><table><thead><tr><th>File</th><th>Bytes</th><th>SHA-256</th></tr></thead><tbody>' -f (& $enc $e.controlId), (& $enc $e.name), (& $enc $e.date)))
            foreach ($f in $e.files) { $h.Add(('<tr><td>{0}</td><td>{1}</td><td><code>{2}</code></td></tr>' -f (& $enc $f.path), $f.bytes, (& $enc $f.sha256))) }
            $h.Add('</tbody></table>')
        }
        $h.Add('</body></html>')
        Write-CeeText -Path (Join-Path $OutDir 'index.html') -Text ($h -join "`n")
    }
    return @($sorted | ForEach-Object { [pscustomobject]$_ })
}

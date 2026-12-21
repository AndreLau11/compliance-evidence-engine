function Test-EvidenceIntegrity {
    <#
    .SYNOPSIS
        Recomputes the SHA-256 of every evidence file and compares it with its manifest.
    .DESCRIPTION
        Status per evidence folder:
          Valid       every file matches and nothing is missing or added.
          Tampered    a file was modified (MODIFIED), removed (MISSING) or added (UNTRACKED),
                      or the manifest itself no longer matches the anchor kept in index.json (MANIFEST_CHANGED).
          NoManifest  the folder has no readable manifest.json.
        The manifest alone cannot prove its own integrity: New-EvidenceIndex keeps the SHA-256 of each
        manifest as an anchor. Store index.json somewhere append-only to make that anchor trustworthy.
    .PARAMETER Path
        Check one evidence folder (the one that contains manifest.json).
    .PARAMETER Root
        Check every evidence folder under <Root>/evidence (optionally only -ControlId).
    #>
    [CmdletBinding(DefaultParameterSetName = 'Root')]
    param(
        [Parameter(ParameterSetName = 'Root')][string]$Root = './cee-data',
        [Parameter(ParameterSetName = 'Root')][string[]]$ControlId,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string]$Path,
        [string]$IndexPath
    )
    $folders = @()
    if ($PSCmdlet.ParameterSetName -eq 'Path') {
        $folders = @($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path))
        $paths = $null
    } else {
        $paths = Get-CeePaths -Root $Root
        if (Test-Path -LiteralPath $paths.Evidence) {
            foreach ($cd in @(Get-ChildItem -LiteralPath $paths.Evidence -Directory | Sort-Object Name)) {
                if ($ControlId -and ($ControlId -notcontains $cd.Name)) { continue }
                foreach ($fd in @(Get-ChildItem -LiteralPath $cd.FullName -Directory | Sort-Object Name)) { $folders += $fd.FullName }
            }
        }
        if (-not $IndexPath) { $IndexPath = Join-Path $paths.Index 'index.json' }
    }
    $anchors = @{}
    if ($IndexPath -and (Test-Path -LiteralPath $IndexPath)) {
        try { foreach ($e in @((Read-CeeJson -Path $IndexPath).entries)) { $anchors[[string]$e.folder] = [string]$e.manifestSha256 } } catch { }
    }

    $out = New-Object System.Collections.ArrayList
    foreach ($folder in $folders) {
        $manPath = Join-Path $folder 'manifest.json'
        $details = New-Object System.Collections.ArrayList
        $cid = Split-Path -Leaf (Split-Path -Parent $folder)
        $status = 'Valid'; $checked = 0; $date = Split-Path -Leaf $folder
        $manifest = $null
        if (Test-Path -LiteralPath $manPath) { try { $manifest = Read-CeeJson -Path $manPath } catch { $manifest = $null } }
        if ($null -eq $manifest) {
            $status = 'NoManifest'; [void]$details.Add('manifest.json missing or unreadable')
        } else {
            $cid = [string]$manifest.controlId
            $known = @{}
            foreach ($f in @($manifest.files)) {
                $rel = [string]$f.path
                $known[$rel] = $true
                $checked++
                $abs = [IO.Path]::GetFullPath((Join-Path $folder $rel))
                $folderFull = [IO.Path]::GetFullPath($folder).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
                if (-not $abs.StartsWith($folderFull, [StringComparison]::OrdinalIgnoreCase)) {
                    [void]$details.Add("INVALID_PATH $rel"); $status = 'Tampered'; continue
                }
                if (-not (Test-Path -LiteralPath $abs -PathType Leaf)) { [void]$details.Add("MISSING $rel"); $status = 'Tampered'; continue }
                $h = Get-CeeSha256 -Path $abs
                if ($h -ne ([string]$f.sha256).ToLowerInvariant()) { [void]$details.Add("MODIFIED $rel"); $status = 'Tampered' }
            }
            foreach ($f in @(Get-ChildItem -LiteralPath $folder -Recurse -File | Where-Object { $_.Name -ne 'manifest.json' })) {
                $rel = Get-CeeRelativePath -Base $folder -Path $f.FullName
                if (-not $known.ContainsKey($rel)) { [void]$details.Add("UNTRACKED $rel"); $status = 'Tampered' }
            }
            if ($paths) {
                $relFolder = Get-CeeRelativePath -Base $paths.Root -Path $folder
                if ($anchors.ContainsKey($relFolder) -and $anchors[$relFolder] -ne (Get-CeeSha256 -Path $manPath)) {
                    [void]$details.Add('MANIFEST_CHANGED (differs from the anchor in index.json)'); $status = 'Tampered'
                }
            }
        }
        [void]$out.Add([pscustomobject]@{
                PSTypeName   = 'ComplianceEvidence.Integrity'
                ControlId    = $cid
                Date         = $date
                Folder       = $folder
                Status       = $status
                FilesChecked = $checked
                Details      = @($details.ToArray())
            })
    }
    return @($out.ToArray())
}

function Find-AccessReviewExport {
    <#
    .SYNOPSIS
        Classifies the files of a folder by their CONTENT (CSV columns), not by their name.
    .DESCRIPTION
        Returns one object per file: Path, Name, Kind (registry|cloud|directory|code|tickets|edge|root|attachment|reply|note),
        Status (OK | UNRECOGNIZED) and Detail. A CSV whose columns match no known export is UNRECOGNIZED and is never used.
        Files this tool generated (findings, follow-up, manifests, person map...) are skipped.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw "Folder not found: $Path" }
    $res = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath $full -Recurse -File | Sort-Object FullName)) {
        if ($f.Name -match $script:ArGeneratedNames) { continue }
        if ($f.Name.StartsWith('.') -or $f.Name.StartsWith('~$')) { continue }
        $ext = $f.Extension.ToLowerInvariant()
        $o = [ordered]@{ Path = $f.FullName; Name = $f.Name; Kind = ''; Status = 'OK'; Detail = ''; Modified = $f.LastWriteTimeUtc }
        if ($ext -eq '.csv') {
            $kind = Get-ArKindByColumns (Get-ArCsvColumns $f.FullName)
            if ($kind) { $o.Kind = $kind } else { $o.Status = 'UNRECOGNIZED'; $o.Detail = 'The columns do not match any known export.' }
        } elseif ($ext -in '.png', '.jpg', '.jpeg', '.pdf') { $o.Kind = 'attachment' }
        elseif ($ext -in '.eml', '.msg') { $o.Kind = 'reply' }
        elseif ($ext -in '.md', '.txt') { $o.Kind = 'note' }
        else { $o.Status = 'UNRECOGNIZED'; $o.Detail = "Extension '$ext' is not handled." }
        [void]$res.Add([pscustomobject]$o)
    }
    return @($res.ToArray())
}


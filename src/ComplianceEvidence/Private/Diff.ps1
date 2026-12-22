# Diff contra la corrida anterior: qué hallazgos son nuevos, cuáles se resolvieron y cuáles persisten.
# La identidad de un hallazgo es su clave estable "recurso|hallazgo" (la fija el recolector).

function Compare-CeeFindings {
    param($Previous, $Current)
    $prev = @{}; foreach ($i in @($Previous)) { if ($i) { $prev[[string]$i.key] = $i } }
    $curr = @{}; foreach ($i in @($Current)) { if ($i) { $curr[[string]$i.key] = $i } }
    $new = @(); $resolved = @(); $persistent = @(); $worsened = @()
    foreach ($k in ($curr.Keys | Sort-Object)) {
        if (-not $prev.ContainsKey($k)) { $new += , $curr[$k]; continue }
        $persistent += , $curr[$k]
        $a = [array]::IndexOf($script:CeeSeverityOrder, ([string]$prev[$k].severity).ToLowerInvariant())
        $b = [array]::IndexOf($script:CeeSeverityOrder, ([string]$curr[$k].severity).ToLowerInvariant())
        if ($b -ge 0 -and $a -ge 0 -and $b -lt $a) { $worsened += , $curr[$k] }
    }
    foreach ($k in ($prev.Keys | Sort-Object)) { if (-not $curr.ContainsKey($k)) { $resolved += , $prev[$k] } }
    return @{ New = $new; Resolved = $resolved; Persistent = $persistent; Worsened = $worsened }
}

# Carpeta de la evidencia OK inmediatamente anterior a $Folder para el mismo control (o $null).
function Get-CeePreviousEvidenceFolder {
    param($Paths, [string]$ControlId, [string]$Folder)
    $dir = Join-Path $Paths.Evidence $ControlId
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    $me = Split-Path -Leaf $Folder
    [string[]]$names = @(Get-ChildItem -LiteralPath $dir -Directory | ForEach-Object Name | Where-Object { [string]::CompareOrdinal($_, $me) -lt 0 })
    [array]::Sort($names, [StringComparer]::Ordinal); [array]::Reverse($names)
    foreach ($n in $names) {
        $mp = Join-Path (Join-Path $dir $n) 'manifest.json'
        if (-not (Test-Path -LiteralPath $mp)) { continue }
        try { $m = Read-CeeJson -Path $mp } catch { continue }
        if ([string]$m.result -eq 'OK') { return (Join-Path $dir $n) }
    }
    return $null
}

# Resumen para el manifiesto.
function Get-CeeDiffSummary {
    param($Paths, [string]$ControlId, [string]$Folder, $CurrentItems, $CurrentMetrics)
    $prevFolder = Get-CeePreviousEvidenceFolder -Paths $Paths -ControlId $ControlId -Folder $Folder
    if (-not $prevFolder) { return [ordered]@{ previous = ''; new = @($CurrentItems).Count; resolved = 0; persistent = 0; worsened = 0; note = 'primera evidencia del control' } }
    $pm = $null; try { $pm = Read-CeeJson -Path (Join-Path $prevFolder 'manifest.json') } catch { }
    $f = Read-CeeFindingsFile -Folder $prevFolder -Manifest $pm
    $d = Compare-CeeFindings -Previous $f.Items -Current $CurrentItems
    $cov = Get-CeeMetricValue -Metrics $CurrentMetrics -Name 'coveragePct'
    $pcov = Get-CeeMetricValue -Metrics $f.Metrics -Name 'coveragePct'
    $delta = $null; if ($null -ne $cov -and $null -ne $pcov) { $delta = [math]::Round($cov - $pcov, 1) }
    return [ordered]@{
        previous = (Get-CeeRelativePath -Base $Paths.Root -Path $prevFolder)
        new = @($d.New).Count; resolved = @($d.Resolved).Count; persistent = @($d.Persistent).Count; worsened = @($d.Worsened).Count
        coverageDeltaPct = $delta
    }
}

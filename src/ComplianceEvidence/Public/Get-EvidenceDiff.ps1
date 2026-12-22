function Get-EvidenceDiff {
    <#
    .SYNOPSIS
        Qué cambió desde la corrida anterior: hallazgos nuevos, resueltos, persistentes y que empeoraron.
    .DESCRIPTION
        Compara cada evidencia con la evidencia OK inmediatamente anterior del mismo control, usando la clave estable
        "recurso|hallazgo" de findings.json. Sirve para leer solo lo que cambió y para no archivar copias idénticas.
        Por defecto toma la última evidencia de cada control; con -All, todas las parejas consecutivas.
    .OUTPUTS
        Un objeto por evidencia: ControlId, Date, PreviousDate, New, Resolved, Persistent, Worsened (listas y conteos)
        y CoverageDeltaPct. Un control sin evidencia previa reporta todo como New.
    #>
    [CmdletBinding()]
    param(
        [string]$Root = './cee-data',
        [string[]]$ControlId,
        [datetime]$From,
        [datetime]$To,
        [switch]$All
    )
    $paths = Get-CeePaths -Root $Root
    $filter = @{ Paths = $paths }
    if ($ControlId) { $filter['ControlId'] = $ControlId }
    if ($PSBoundParameters.ContainsKey('From')) { $filter['From'] = $From }
    if ($PSBoundParameters.ContainsKey('To')) { $filter['To'] = $To }
    $entries = @(Get-CeeEvidenceEntries @filter | Where-Object { [string]$_.Manifest.result -eq 'OK' })
    $targets = $entries
    if (-not $All) { $targets = @($entries | Group-Object ControlId | ForEach-Object { $_.Group | Sort-Object Date, FolderName | Select-Object -Last 1 } | Sort-Object ControlId) }
    $out = foreach ($e in $targets) {
        if ($PSBoundParameters.ContainsKey('From') -and $e.Date -lt $From.Date) { continue }
        if ($PSBoundParameters.ContainsKey('To') -and $e.Date -gt $To.Date) { continue }
        $cur = Read-CeeFindingsFile -Folder $e.Folder -Manifest $e.Manifest
        $prevFolder = Get-CeePreviousEvidenceFolder -Paths $paths -ControlId $e.ControlId -Folder $e.Folder
        $prevItems = @(); $prevMetrics = @{}; $prevDate = ''
        if ($prevFolder) {
            $pm = $null; try { $pm = Read-CeeJson -Path (Join-Path $prevFolder 'manifest.json') } catch { }
            $pf = Read-CeeFindingsFile -Folder $prevFolder -Manifest $pm
            $prevItems = $pf.Items; $prevMetrics = $pf.Metrics
            if ($pm) { $prevDate = (Format-CeeDate $pm.runDate).Substring(0, 10) }
        }
        $d = Compare-CeeFindings -Previous $prevItems -Current $cur.Items
        $cov = Get-CeeMetricValue -Metrics $cur.Metrics -Name 'coveragePct'
        $pcov = Get-CeeMetricValue -Metrics $prevMetrics -Name 'coveragePct'
        $delta = $null; if ($null -ne $cov -and $null -ne $pcov) { $delta = [math]::Round($cov - $pcov, 1) }
        [pscustomobject]@{
            PSTypeName       = 'ComplianceEvidence.Diff'
            ControlId        = $e.ControlId
            Date             = $e.Date.ToString('yyyy-MM-dd')
            PreviousDate     = $prevDate
            HasPrevious      = [bool]$prevFolder
            NewCount         = @($d.New).Count
            ResolvedCount    = @($d.Resolved).Count
            PersistentCount  = @($d.Persistent).Count
            WorsenedCount    = @($d.Worsened).Count
            New              = @($d.New | ForEach-Object { [pscustomobject]$_ })
            Resolved         = @($d.Resolved | ForEach-Object { [pscustomobject]$_ })
            Persistent       = @($d.Persistent | ForEach-Object { [pscustomobject]$_ })
            Worsened         = @($d.Worsened | ForEach-Object { [pscustomobject]$_ })
            CoverageDeltaPct = $delta
            Identical        = [bool]($prevFolder -and $d.New.Count -eq 0 -and $d.Resolved.Count -eq 0 -and $d.Worsened.Count -eq 0)
        }
    }
    return @($out)
}

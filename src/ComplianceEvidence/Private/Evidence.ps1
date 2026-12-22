# Utilidades para recorrer las evidencias ya selladas (carpetas con manifest.json).

# Devuelve objetos { ControlId; Folder; Manifest; Date } ordenados por fecha y control. Filtros opcionales.
function Get-CeeEvidenceEntries {
    param(
        [Parameter(Mandatory)]$Paths,
        [string[]]$ControlId,
        [datetime]$From,
        [datetime]$To
    )
    $out = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $Paths.Evidence)) { return , @() }
    foreach ($cd in @(Get-ChildItem -LiteralPath $Paths.Evidence -Directory | Sort-Object Name)) {
        foreach ($fd in @(Get-ChildItem -LiteralPath $cd.FullName -Directory | Sort-Object Name)) {
            $manPath = Join-Path $fd.FullName 'manifest.json'
            if (-not (Test-Path -LiteralPath $manPath)) { continue }
            $m = $null
            try { $m = Read-CeeJson -Path $manPath } catch { continue }
            $cid = [string]$m.controlId
            if ($ControlId -and ($ControlId -notcontains $cid)) { continue }
            $rd = [datetime]::ParseExact([string](Format-CeeDate $m.runDate).Substring(0, 10), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
            if ($PSBoundParameters.ContainsKey('From') -and $rd -lt $From.Date) { continue }
            if ($PSBoundParameters.ContainsKey('To') -and $rd -gt $To.Date) { continue }
            [void]$out.Add([pscustomobject]@{ ControlId = $cid; Folder = $fd.FullName; FolderName = $fd.Name; Manifest = $m; Date = $rd; ManifestPath = $manPath })
        }
    }
    return , @($out.ToArray() | Sort-Object Date, ControlId, FolderName)
}

# Lee findings.json de una carpeta de evidencia (o sintetiza a partir del manifiesto si es una evidencia antigua).
function Read-CeeFindingsFile {
    param([string]$Folder, $Manifest)
    $p = Join-Path $Folder 'findings.json'
    $items = @(); $metrics = @{}
    if (Test-Path -LiteralPath $p) {
        $j = Read-CeeJson -Path $p
        foreach ($i in @($j.items)) {
            if ($null -eq $i) { continue }
            $items += , ([ordered]@{ key = [string]$i.key; resource = [string]$i.resource; finding = [string]$i.finding; severity = [string]$i.severity; detail = [string]$i.detail })
        }
        if ($j.PSObject.Properties['metrics'] -and $j.metrics) { $metrics = ConvertTo-CeeHashtable $j.metrics }
    } elseif ($Manifest -and $null -ne $Manifest.findings -and [int]$Manifest.findings -gt 0) {
        $items = @(ConvertTo-CeeFindingItems @(1..[int]$Manifest.findings | ForEach-Object { [pscustomobject]@{ Resource = ('item-{0}' -f $_); Finding = 'unspecified' } }))
    }
    return @{ Items = @($items); Metrics = $metrics }
}

function Get-CeeDateStamp {
    param([datetime]$Date)
    if ($Date.TimeOfDay.Ticks -eq 0) { return $Date.ToString('yyyy-MM-dd') }
    return $Date.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
}

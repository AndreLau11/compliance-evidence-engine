function Get-EvidenceVerdict {
    <#
    .SYNOPSIS
        Veredicto por evidencia: Cumple / Parcial / No cumple, re-evaluado a una fecha con las excepciones vigentes.
    .DESCRIPTION
        El manifiesto guarda el veredicto del momento de la corrida (campo "verdict"). Esta función lo vuelve a
        evaluar a -Date con las reglas del calendario y el archivo de excepciones, de modo que:
          - un hallazgo exceptuado y vigente NO cuenta como "No cumple";
          - cuando la excepción vence, el hallazgo vuelve a contar y el veredicto vuelve a "No cumple";
          - la regla maxAgeDays envejece la evidencia con el paso del tiempo.
        Estados: Cumple | Parcial | NoCumple | SinRegla (el control no declara reglas en el calendario).
    .PARAMETER Latest
        Solo la evidencia más reciente de cada control.
    .PARAMETER ExceptionsPath
        exceptions.csv (por defecto settings.exceptionsFile del calendario).
    .OUTPUTS
        Un objeto por evidencia: ControlId, Date, Status (efectivo), StoredStatus (el del manifiesto), Symbol, Rules, etc.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [string[]]$ControlId,
        [datetime]$From,
        [datetime]$To,
        [switch]$Latest,
        [string]$ExceptionsPath
    )
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $paths = Get-CeePaths -Root $Root
    if (-not $ExceptionsPath) { $ExceptionsPath = Resolve-CeeSettingPath -Settings $cal.Settings -Name 'exceptionsFile' -BaseDir $cal.BaseDir }
    $exceptions = @(Import-CeeExceptions -Path $ExceptionsPath)
    $evalNow = $Date
    if ($Date.TimeOfDay.Ticks -eq 0) { $evalNow = [datetime]::SpecifyKind($Date.Date.AddHours(12), [DateTimeKind]::Utc) } else { $evalNow = $Date.ToUniversalTime() }

    $filter = @{ Paths = $paths }
    if ($ControlId) { $filter['ControlId'] = $ControlId }
    if ($PSBoundParameters.ContainsKey('From')) { $filter['From'] = $From }
    if ($PSBoundParameters.ContainsKey('To')) { $filter['To'] = $To }
    $entries = @(Get-CeeEvidenceEntries @filter)
    if ($Latest) { $entries = @($entries | Group-Object ControlId | ForEach-Object { $_.Group | Sort-Object Date, FolderName | Select-Object -Last 1 } | Sort-Object ControlId) }

    $rows = New-Object System.Collections.ArrayList
    foreach ($e in $entries) {
        $m = $e.Manifest
        $control = @($cal.Controls | Where-Object { $_.Id -eq $e.ControlId }) | Select-Object -First 1
        $stored = ''
        if ($m.PSObject.Properties['verdict'] -and $m.verdict) { $stored = [string]$m.verdict.status }
        $f = Read-CeeFindingsFile -Folder $e.Folder -Manifest $m
        $metrics = $f.Metrics
        if ($metrics.Count -eq 0 -and $m.PSObject.Properties['metrics'] -and $m.metrics) { $metrics = ConvertTo-CeeHashtable $m.metrics }
        $status = $stored; $details = @(); $net = 0; $excepted = 0; $expiredCovered = 0; $note = ''
        if ($control) {
            $ctl = $control | Select-Object -First 1
            $split = Split-CeeFindingsByException -Items $f.Items -Control $ctl -Exceptions $exceptions -Now $evalNow
            $v = Get-CeeVerdict -Rules $ctl.Verdict -Items $split.Net -Metrics $metrics -Result ([string]$m.result) -FinishedUtc (Format-CeeDate $m.finishedUtc) -Now $evalNow
            $status = $v.status; $details = @($v.rules)
            $net = @($split.Net).Count; $excepted = @($split.Excepted).Count; $expiredCovered = @($split.ExpiredCovered).Count
            if ($expiredCovered -gt 0) { $note = ('{0} hallazgo(s) vuelven a contar: su excepción venció' -f $expiredCovered) }
        } else {
            $note = 'el control ya no está en el calendario: se muestra el veredicto guardado'
            if ($m.PSObject.Properties['verdict'] -and $m.verdict) { $details = @($m.verdict.rules) }
        }
        if (-not $status) { $status = 'SinRegla' }
        [void]$rows.Add([pscustomobject]@{
                PSTypeName      = 'ComplianceEvidence.Verdict'
                ControlId       = $e.ControlId
                Name            = [string]$m.controlName
                Date            = $e.Date.ToString('yyyy-MM-dd')
                Folder          = $e.Folder
                Result          = [string]$m.result
                Status          = $status
                Symbol          = (Get-CeeVerdictSymbol $status)
                Label           = (Get-CeeVerdictLabel $status)
                StoredStatus    = $stored
                Changed         = [bool]($stored -and $stored -ne $status)
                FindingsNet     = $net
                FindingsExcepted = $excepted
                ExpiredExceptionFindings = $expiredCovered
                Rules           = @($details)
                Failed          = @($details | Where-Object { $_.passed -eq $false } | ForEach-Object { [string]$_.rule })
                Note            = $note
            })
    }
    return @($rows.ToArray())
}

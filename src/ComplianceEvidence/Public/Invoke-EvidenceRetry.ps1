function Invoke-EvidenceRetry {
    <#
    .SYNOPSIS
        Retries evidence that failed, was LOCKED, or never ran in an earlier day.
    .DESCRIPTION
        For every enabled control it looks at the most recent scheduled occurrence BEFORE today and
        checks whether that period finished OK. If not (FAILED, LOCKED or no record at all) it runs the
        control again, every day, until it succeeds or reaches -MaxAttempts. Today's own occurrences are
        left to Invoke-EvidenceRun. Evidence from a retry is stored under today's date and sealed in
        the period it belongs to.
    .PARAMETER Since
        Ignore occurrences before this date (useful when you adopt the tool mid-year).
    .PARAMETER MaxAttempts
        Real collection attempts per control and period before giving up (reported as GAVE_UP).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [string[]]$ControlId,
        [datetime]$Since,
        [int]$MaxAttempts = 10,
        [string]$CollectorsPath,
        [scriptblock]$AwsInvoker,
        [int]$LockWaitSeconds = 0
    )
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $paths = Get-CeePaths -Root $Root
    if (-not $CollectorsPath) {
        if ($cal.Settings.ContainsKey('collectorsPath') -and $cal.Settings['collectorsPath']) {
            $cp = [string]$cal.Settings['collectorsPath']
            if (-not [IO.Path]::IsPathRooted($cp)) { $cp = Join-Path (Split-Path -Parent $cal.Path) $cp }
            $CollectorsPath = $cp
        } else {
            $CollectorsPath = Get-CeeDefaultCollectorsPath
        }
    }
    $yesterday = $Date.Date.AddDays(-1)
    $items = New-Object System.Collections.ArrayList
    $gaveUp = New-Object System.Collections.ArrayList
    foreach ($c in $cal.Controls) {
        if (-not $c.Enabled) { continue }
        if ($ControlId -and ($ControlId -notcontains $c.Id)) { continue }
        $occ = Get-CeeLastOccurrence -Control $c -OnOrBefore $yesterday
        if (-not $occ) { continue }
        if ($PSBoundParameters.ContainsKey('Since') -and $occ -lt $Since.Date) { continue }
        $period = Get-CeePeriodKey -Control $c -Occurrence $occ
        $st = Get-CeeState -Paths $paths -ControlId $c.Id -Period $period
        if ($st -and $st.result -eq 'OK') { continue }
        if ($st -and [int]$st.attempts -ge $MaxAttempts) {
            [void]$gaveUp.Add([pscustomobject]@{ PSTypeName = 'ComplianceEvidence.RunResult'; ControlId = $c.Id; Period = $period; Result = 'GAVE_UP'; Attempt = [int]$st.attempts; Folder = ''; Error = [string]$st.error })
            continue
        }
        [void]$items.Add(@{ Control = $c; Period = $period })
    }
    $r = Invoke-CeeBatch -Items @($items.ToArray()) -Paths $paths -Date $Date -CollectorsPath $CollectorsPath -AwsInvoker $AwsInvoker -LockWaitSeconds $LockWaitSeconds -Mode 'retry' -Context @{ Settings = $cal.Settings; BaseDir = $cal.BaseDir }
    $r = @($r)
    if ($gaveUp.Count -gt 0) {
        $log = Get-ChildItem -LiteralPath $paths.Logs -Filter 'retry-*.log' | Sort-Object Name | Select-Object -Last 1
        if ($log) { foreach ($g in $gaveUp) { Write-CeeLog -Path $log.FullName -Level WARN -Message ('{0} [{1}] gave up after {2} attempts' -f $g.ControlId, $g.Period, $g.Attempt) } }
    }
    return @($r + @($gaveUp.ToArray()))
}

function Get-EvidenceStatus {
    <#
    .SYNOPSIS
        Overdue / due today / up to date / upcoming, per control. Objects or a Markdown note.
    .DESCRIPTION
        For every enabled control it takes the latest occurrence on or before -Date and checks the state of
        that period:
          UpToDate   the period finished OK.
          DueToday   the occurrence is today and has not finished OK yet.
          Overdue    an earlier occurrence has not finished OK (failed, locked or never ran).
          NotStarted no occurrence yet within the lookback window.
        NextDue / DaysToNext / UpcomingSoon say what comes next (within -UpcomingDays).
    .PARAMETER Since
        Ignore occurrences before this date (they are reported as NotStarted), e.g. the day you adopted the tool.
    .PARAMETER AsMarkdown
        Returns a Markdown note (for a dashboard, wiki or vault) instead of objects.
    .PARAMETER OutFile
        With -AsMarkdown, also writes the note to this file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [int]$UpcomingDays = 14,
        [datetime]$Since,
        [switch]$AsMarkdown,
        [string]$OutFile
    )
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $paths = Get-CeePaths -Root $Root
    $today = $Date.Date
    $rows = New-Object System.Collections.ArrayList
    foreach ($c in $cal.Controls) {
        if (-not $c.Enabled) { continue }
        $last = Get-CeeLastOccurrence -Control $c -OnOrBefore $today
        if ($PSBoundParameters.ContainsKey('Since') -and $last -and $last -lt $Since.Date) { $last = $null }
        $next = Get-CeeNextOccurrence -Control $c -After $today
        $status = 'NotStarted'; $period = ''; $lastResult = ''; $attempts = 0; $daysOverdue = 0
        if ($last) {
            $period = Get-CeePeriodKey -Control $c -Occurrence $last
            $st = Get-CeeState -Paths $paths -ControlId $c.Id -Period $period
            if ($st) { $lastResult = [string]$st.result; $attempts = [int]$st.attempts }
            if ($lastResult -eq 'OK') { $status = 'UpToDate' }
            elseif ($last -eq $today) { $status = 'DueToday' }
            else { $status = 'Overdue'; $daysOverdue = [int]($today - $last).TotalDays }
        }
        $daysToNext = $null
        if ($next) { $daysToNext = [int]($next - $today).TotalDays }
        [void]$rows.Add([pscustomobject]@{
                PSTypeName   = 'ComplianceEvidence.Status'
                ControlId    = $c.Id
                Name         = $c.Name
                Framework    = $c.Framework
                Owner        = $c.Owner
                Frequency    = $c.Frequency
                Status       = $status
                Period       = $period
                LastDue      = $last
                DaysOverdue  = $daysOverdue
                LastResult   = $lastResult
                Attempts     = $attempts
                NextDue      = $next
                DaysToNext   = $daysToNext
                UpcomingSoon = [bool]($next -and $daysToNext -le $UpcomingDays)
            })
    }
    $objs = @($rows.ToArray())
    if (-not $AsMarkdown) { return $objs }

    $md = New-Object System.Collections.Generic.List[string]
    $md.Add('# Evidence status - ' + $today.ToString('yyyy-MM-dd'))
    $md.Add('')
    $overdue = @($objs | Where-Object { $_.Status -eq 'Overdue' })
    $dueToday = @($objs | Where-Object { $_.Status -eq 'DueToday' })
    $upToDate = @($objs | Where-Object { $_.Status -eq 'UpToDate' })
    $upcoming = @($objs | Where-Object { $_.UpcomingSoon } | Sort-Object NextDue)
    $md.Add(('Overdue: **{0}** | Due today: **{1}** | Up to date: **{2}** | Upcoming ({3} days): **{4}**' -f $overdue.Count, $dueToday.Count, $upToDate.Count, $UpcomingDays, $upcoming.Count))
    $md.Add('')
    $section = {
        param([string]$Title, $List, [bool]$ShowOverdue)
        $md.Add('## ' + $Title)
        $md.Add('')
        if (@($List).Count -eq 0) { $md.Add('_None._'); $md.Add(''); return }
        $md.Add('| Control | Name | Frequency | Due | Last result | Attempts | Owner |')
        $md.Add('|---|---|---|---|---|---|---|')
        foreach ($o in $List) {
            $due = ''; if ($o.LastDue) { $due = $o.LastDue.ToString('yyyy-MM-dd') }
            if ($ShowOverdue) { $due = '{0} ({1} d late)' -f $due, $o.DaysOverdue }
            $lr = $o.LastResult; if (-not $lr) { $lr = 'never ran' }
            $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} |' -f $o.ControlId, $o.Name, $o.Frequency, $due, $lr, $o.Attempts, $o.Owner))
        }
        $md.Add('')
    }
    & $section 'Overdue' $overdue $true
    & $section 'Due today' $dueToday $false
    $md.Add('## Upcoming')
    $md.Add('')
    if ($upcoming.Count -eq 0) { $md.Add('_None._') } else {
        $md.Add('| Control | Name | Next due | In (days) | Owner |')
        $md.Add('|---|---|---|---|---|')
        foreach ($o in $upcoming) { $md.Add(('| {0} | {1} | {2} | {3} | {4} |' -f $o.ControlId, $o.Name, $o.NextDue.ToString('yyyy-MM-dd'), $o.DaysToNext, $o.Owner)) }
    }
    $md.Add('')
    & $section 'Up to date' $upToDate $false
    $text = ($md -join "`n")
    if ($OutFile) { Write-CeeText -Path $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile) -Text $text }
    return $text
}

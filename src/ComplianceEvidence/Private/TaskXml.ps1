# Windows Task Scheduler plumbing. Pure functions (XML + plan) are testable anywhere;
# only Register-CeeTask / Unregister-CeeTask touch the scheduler and tests always mock them.

function ConvertTo-CeeXmlText {
    param([string]$Text)
    return [System.Security.SecurityElement]::Escape($Text)
}

$script:CeeMonthNames = @('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December')
$script:CeeDayNames = @('Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday')

function New-CeeTaskXml {
    param(
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string]$Arguments,
        [Parameter(Mandatory)][datetime]$StartBoundary,
        [Parameter(Mandatory)][string]$ScheduleXml,
        [bool]$RestartOnFailure = $true
    )
    $restart = ''
    if ($RestartOnFailure) { $restart = '<RestartOnFailure><Interval>PT1H</Interval><Count>8</Count></RestartOnFailure>' }
    $start = $StartBoundary.ToString('yyyy-MM-ddTHH:mm:ss')
    return @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>$(ConvertTo-CeeXmlText $Description)</Description>
  </RegistrationInfo>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>$start</StartBoundary>
      <Enabled>true</Enabled>
      $ScheduleXml
    </CalendarTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <ExecutionTimeLimit>PT8H</ExecutionTimeLimit>
    $restart
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$(ConvertTo-CeeXmlText $Command)</Command>
      <Arguments>$(ConvertTo-CeeXmlText $Arguments)</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

# Builds the list of tasks derived from the calendar: one task per frequency that has enabled
# controls (trigger = union of the days of those controls), plus daily retry and optional notify.
function Get-CeeSchedulePlan {
    param(
        [Parameter(Mandatory)]$Calendar, [Parameter(Mandatory)][string]$CalendarPath, [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$EntryScript, [Parameter(Mandatory)][string]$Executable,
        [string]$RunAt = '07:00', [string]$RetryAt = '11:00', [string]$NotifyAt = '09:00',
        [switch]$IncludeNotify, [datetime]$Date = (Get-Date)
    )
    foreach ($t in @($RunAt, $RetryAt, $NotifyAt)) {
        if ($t -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { throw "Invalid time '$t' (use HH:mm)." }
    }
    $base = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -CalendarPath "{1}" -Root "{2}"' -f $EntryScript, $CalendarPath, $Root
    $enabled = @($Calendar.Controls | Where-Object { $_.Enabled })
    $plan = New-Object System.Collections.ArrayList

    foreach ($freq in @('Daily', 'Weekly', 'Monthly', 'Quarterly', 'Annual')) {
        $cs = @($enabled | Where-Object { $_.Frequency -eq $freq })
        if ($cs.Count -eq 0) { continue }
        $time = $RunAt
        $start = [datetime]::ParseExact(('{0} {1}' -f $Date.ToString('yyyy-MM-dd'), $time), 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        $monthsXml = {
            param($months) ('<Months>' + ((@($months | Sort-Object -Unique) | ForEach-Object { '<{0} />' -f $script:CeeMonthNames[$_ - 1] }) -join '') + '</Months>')
        }
        $daysOfMonthXml = {
            # days 29-31 are clamped to the last day of short months by the engine, so also fire on "Last"
            param($days)
            $u = @($days | Sort-Object -Unique)
            $x = ($u | Where-Object { $_ -lt 31 } | ForEach-Object { '<Day>{0}</Day>' -f $_ }) -join ''
            if (@($u | Where-Object { $_ -ge 29 }).Count -gt 0) { $x += '<Day>Last</Day>' }
            '<DaysOfMonth>' + $x + '</DaysOfMonth>'
        }
        switch ($freq) {
            'Daily' { $sched = '<ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay>'; $when = ('every day at {0}' -f $time) }
            'Weekly' {
                $days = @($cs | ForEach-Object { [int]$_.Day } | Sort-Object -Unique)
                $sched = '<ScheduleByWeek><DaysOfWeek>' + (($days | ForEach-Object { '<{0} />' -f $script:CeeDayNames[$_ - 1] }) -join '') + '</DaysOfWeek><WeeksInterval>1</WeeksInterval></ScheduleByWeek>'
                $when = ('weekly on {0} at {1}' -f (($days | ForEach-Object { $script:CeeDayNames[$_ - 1] }) -join '/'), $time)
            }
            'Monthly' {
                $days = @($cs | ForEach-Object { [int]$_.Day })
                $sched = '<ScheduleByMonth>' + (& $daysOfMonthXml $days) + (& $monthsXml (1..12)) + '</ScheduleByMonth>'
                $when = ('monthly on day(s) {0} at {1}' -f ((@($days | Sort-Object -Unique)) -join ','), $time)
            }
            'Quarterly' {
                $months = @($cs | ForEach-Object { $m = [int]$_.Month; @($m, ($m + 3), ($m + 6), ($m + 9)) })
                $days = @($cs | ForEach-Object { [int]$_.Day })
                $sched = '<ScheduleByMonth>' + (& $daysOfMonthXml $days) + (& $monthsXml $months) + '</ScheduleByMonth>'
                $when = ('quarterly (months {0}) on day(s) {1} at {2}' -f ((@($months | Sort-Object -Unique)) -join ','), ((@($days | Sort-Object -Unique)) -join ','), $time)
            }
            'Annual' {
                $months = @($cs | ForEach-Object { [int]$_.Month })
                $days = @($cs | ForEach-Object { [int]$_.Day })
                $sched = '<ScheduleByMonth>' + (& $daysOfMonthXml $days) + (& $monthsXml $months) + '</ScheduleByMonth>'
                $when = ('yearly (months {0}) on day(s) {1} at {2}' -f ((@($months | Sort-Object -Unique)) -join ','), ((@($days | Sort-Object -Unique)) -join ','), $time)
            }
        }
        $args1 = '{0} -Mode Run -Frequency {1}' -f $base, $freq
        $desc = 'Compliance evidence collection ({0}): {1} control(s). Read-only.' -f $freq.ToLowerInvariant(), $cs.Count
        [void]$plan.Add([pscustomobject]@{
                TaskName = ('Evidence-{0}' -f $freq); Kind = 'Run'; Schedule = $when; Command = $Executable; Arguments = $args1
                Xml = (New-CeeTaskXml -Description $desc -Command $Executable -Arguments $args1 -StartBoundary $start -ScheduleXml $sched -RestartOnFailure $true)
            })
    }
    if ($enabled.Count -gt 0) {
        $start = [datetime]::ParseExact(('{0} {1}' -f $Date.ToString('yyyy-MM-dd'), $RetryAt), 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        $args1 = '{0} -Mode Retry -LockWaitSeconds 3600' -f $base
        [void]$plan.Add([pscustomobject]@{
                TaskName = 'Evidence-Retry'; Kind = 'Retry'; Schedule = ('every day at {0}' -f $RetryAt); Command = $Executable; Arguments = $args1
                Xml = (New-CeeTaskXml -Description 'Retries failed or locked evidence runs from earlier days.' -Command $Executable -Arguments $args1 -StartBoundary $start -ScheduleXml '<ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay>' -RestartOnFailure $false)
            })
        if ($IncludeNotify) {
            $start = [datetime]::ParseExact(('{0} {1}' -f $Date.ToString('yyyy-MM-dd'), $NotifyAt), 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
            $args1 = '{0} -Mode Notify' -f $base
            [void]$plan.Add([pscustomobject]@{
                    TaskName = 'Evidence-Notify'; Kind = 'Notify'; Schedule = ('every day at {0}' -f $NotifyAt); Command = $Executable; Arguments = $args1
                    Xml = (New-CeeTaskXml -Description 'Daily summary of overdue and upcoming evidence.' -Command $Executable -Arguments $args1 -StartBoundary $start -ScheduleXml '<ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay>' -RestartOnFailure $false)
                })
        }
    }
    return , @($plan.ToArray())
}

function Register-CeeTask {
    param([Parameter(Mandatory)][string]$TaskName, [Parameter(Mandatory)][string]$TaskPath, [Parameter(Mandatory)][string]$Xml)
    Register-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath -Xml $Xml -Force | Out-Null
}

function Unregister-CeeTask {
    param([Parameter(Mandatory)][string]$TaskName, [Parameter(Mandatory)][string]$TaskPath)
    Unregister-ScheduledTask -TaskName $TaskName -TaskPath $TaskPath -Confirm:$false -ErrorAction SilentlyContinue
}

function Install-EvidenceSchedule {
    <#
    .SYNOPSIS
        Creates the Windows Task Scheduler tasks derived from the calendar. Supports -WhatIf.
    .DESCRIPTION
        One task per frequency that has enabled controls (Evidence-Daily, -Weekly, -Monthly, -Quarterly,
        -Annual; the trigger is built from the days/months of those controls), plus Evidence-Retry (daily)
        and, with -IncludeNotify, Evidence-Notify (daily). Each task runs scripts/Invoke-Evidence.ps1 as the
        current user, only while logged on, with "run as soon as possible if a start was missed".
        Nothing is registered with -WhatIf: you get the plan (name, schedule, command, XML) instead.
        -Uninstall removes the tasks. Windows only (except -WhatIf, which works anywhere).
    .EXAMPLE
        Install-EvidenceSchedule -CalendarPath .\controls.example.json -Root D:\evidence -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [string]$TaskPath = '\ComplianceEvidence\',
        [string]$RunAt = '07:00',
        [string]$RetryAt = '11:00',
        [string]$NotifyAt = '09:00',
        [switch]$IncludeNotify,
        [switch]$Uninstall,
        [string]$EntryScript,
        [string]$PwshPath,
        [datetime]$Date = (Get-Date)
    )
    $calPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CalendarPath)
    $cal = Get-EvidenceCalendar -Path $calPath
    $rootFull = (Get-CeePaths -Root $Root).Root
    if (-not $EntryScript) { $EntryScript = [IO.Path]::GetFullPath((Join-Path (Join-Path (Join-Path $script:CeeModuleRoot '..') '..') 'scripts/Invoke-Evidence.ps1')) }
    if (-not $PwshPath) {
        $PwshPath = 'pwsh'
        try { $PwshPath = (Get-Process -Id $PID).Path } catch { }
    }
    if (-not $TaskPath.EndsWith('\')) { $TaskPath += '\' }
    if (-not $TaskPath.StartsWith('\')) { $TaskPath = '\' + $TaskPath }

    $plan = Get-CeeSchedulePlan -Calendar $cal -CalendarPath $calPath -Root $rootFull -EntryScript $EntryScript -Executable $PwshPath `
            -RunAt $RunAt -RetryAt $RetryAt -NotifyAt $NotifyAt -IncludeNotify:$IncludeNotify -Date $Date
    $plan = @($plan)
    if ($Uninstall) {
        # Remove everything we could have created, not only what the current calendar would create.
        $names = @('Evidence-Daily', 'Evidence-Weekly', 'Evidence-Monthly', 'Evidence-Quarterly', 'Evidence-Annual', 'Evidence-Retry', 'Evidence-Notify')
    }

    $result = New-Object System.Collections.ArrayList
    if ($Uninstall) {
        foreach ($n in $names) {
            $action = 'WhatIf'
            if ($PSCmdlet.ShouldProcess(($TaskPath + $n), 'Unregister scheduled task')) {
                if (-not (Test-CeeWindows)) { throw 'The Windows Task Scheduler is only available on Windows.' }
                Unregister-CeeTask -TaskName $n -TaskPath $TaskPath
                $action = 'Unregistered'
            }
            [void]$result.Add([pscustomobject]@{ PSTypeName = 'ComplianceEvidence.ScheduledTask'; TaskName = $n; TaskPath = $TaskPath; Action = $action; Schedule = ''; Command = ''; Arguments = ''; Xml = '' })
        }
        return @($result.ToArray())
    }
    foreach ($p in $plan) {
        $action = 'WhatIf'
        if ($PSCmdlet.ShouldProcess(($TaskPath + $p.TaskName), ('Register scheduled task ({0})' -f $p.Schedule))) {
            if (-not (Test-CeeWindows)) { throw 'The Windows Task Scheduler is only available on Windows.' }
            Register-CeeTask -TaskName $p.TaskName -TaskPath $TaskPath -Xml $p.Xml
            $action = 'Registered'
        }
        [void]$result.Add([pscustomobject]@{
                PSTypeName = 'ComplianceEvidence.ScheduledTask'
                TaskName = $p.TaskName; TaskPath = $TaskPath; Action = $action
                Schedule = $p.Schedule; Command = $p.Command; Arguments = $p.Arguments; Xml = $p.Xml
            })
    }
    return @($result.ToArray())
}

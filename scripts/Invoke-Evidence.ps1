<#
.SYNOPSIS
    Entry point for the scheduled tasks (and for running the engine by hand).
.DESCRIPTION
    -Mode Run     collect what is due today (optionally -Frequency / -ControlId)
    -Mode Retry   retry failed / locked / missed periods
    -Mode Notify  build the status and notify (File provider by default)
    -Mode Status  print the status table
    -Mode Index   rebuild the index
    Exit code: 0 ok | 1 some evidence failed | 5 another run was in progress (nothing lost, the retry picks it up).
#>
[CmdletBinding()]
param(
    [ValidateSet('Run', 'Retry', 'Notify', 'Status', 'Index')][string]$Mode = 'Run',
    [Parameter(Mandatory)][string]$CalendarPath,
    [string]$Root = './cee-data',
    [string[]]$Frequency,
    [string[]]$ControlId,
    [datetime]$Date = (Get-Date),
    [int]$LockWaitSeconds = 0,
    [switch]$Force,
    [ValidateSet('File', 'Smtp', 'Outlook')][string]$NotifyProvider = 'File',
    [string[]]$To,
    [string]$SmtpServer
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Join-Path (Join-Path $PSScriptRoot '..') 'src') 'ComplianceEvidence/ComplianceEvidence.psd1') -Force

$exit = 0
switch ($Mode) {
    'Run' {
        $r = @(Invoke-EvidenceRun -CalendarPath $CalendarPath -Root $Root -Date $Date -Frequency $Frequency -ControlId $ControlId -LockWaitSeconds $LockWaitSeconds -Force:$Force)
        $r | Format-Table ControlId, Period, Result, Attempt, Error -AutoSize | Out-String | Write-Host
        if (@($r | Where-Object { $_.Result -eq 'FAILED' }).Count -gt 0) { $exit = 1 }
        elseif (@($r | Where-Object { $_.Result -eq 'LOCKED' }).Count -gt 0) { $exit = 5 }
    }
    'Retry' {
        $r = @(Invoke-EvidenceRetry -CalendarPath $CalendarPath -Root $Root -Date $Date -ControlId $ControlId -LockWaitSeconds $LockWaitSeconds)
        $r | Format-Table ControlId, Period, Result, Attempt, Error -AutoSize | Out-String | Write-Host
        if (@($r | Where-Object { $_.Result -in @('FAILED', 'GAVE_UP') }).Count -gt 0) { $exit = 1 }
        elseif (@($r | Where-Object { $_.Result -eq 'LOCKED' }).Count -gt 0) { $exit = 5 }
    }
    'Status' {
        Get-EvidenceStatus -CalendarPath $CalendarPath -Root $Root -Date $Date | Format-Table ControlId, Name, Status, LastDue, DaysOverdue, LastResult, NextDue -AutoSize | Out-String | Write-Host
    }
    'Notify' {
        $s = Get-EvidenceStatus -CalendarPath $CalendarPath -Root $Root -Date $Date
        $splat = @{ Status = $s; Root = $Root; Date = $Date; Provider = $NotifyProvider }
        if ($To) { $splat.To = $To }
        if ($SmtpServer) { $splat.SmtpServer = $SmtpServer }
        $n = Send-EvidenceNotification @splat
        if ($n) { Write-Host ('Notification: {0} -> {1}' -f $n.Provider, $n.Subject) } else { Write-Host 'Nothing to notify.' }
    }
    'Index' {
        $e = @(New-EvidenceIndex -Root $Root -Date $Date)
        Write-Host ('Index rebuilt: {0} evidence folder(s).' -f $e.Count)
    }
}
exit $exit

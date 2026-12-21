function Send-EvidenceNotification {
    <#
    .SYNOPSIS
        Notifies what is overdue, due today, failed or coming up, through a pluggable provider.
    .DESCRIPTION
        Providers:
          File     writes the message as a .md file under <Root>/notifications (default, no dependencies)
          Smtp     sends through an SMTP server (System.Net.Mail)
          Outlook  Outlook desktop through COM (Windows only). Saves a DRAFT by default; -OutlookMode Send sends.
          Custom   your own scriptblock: & $CustomProvider -To -Subject -Body
        Pass -Status (output of Get-EvidenceStatus) and the message is built for you; if there is
        nothing to report nothing is sent (use -Always to send anyway). Or pass -Subject and -Body.
    .OUTPUTS
        A delivery object (Provider, Subject, Delivered, Path) or $null when there was nothing to notify.
    #>
    [CmdletBinding()]
    param(
        [object[]]$Status,
        [string]$Subject,
        [string]$Body,
        [string[]]$To = @('compliance-team@example.com'),
        [string]$From = 'compliance-evidence@example.com',
        [ValidateSet('File', 'Smtp', 'Outlook', 'Custom')][string]$Provider = 'File',
        [string]$Root = './cee-data',
        [string]$SmtpServer,
        [int]$SmtpPort = 25,
        [switch]$UseSsl,
        [pscredential]$Credential,
        [ValidateSet('Draft', 'Send')][string]$OutlookMode = 'Draft',
        [scriptblock]$CustomProvider,
        [datetime]$Date = (Get-Date),
        [switch]$Always
    )
    if ($Status) {
        $overdue = @($Status | Where-Object { $_.Status -eq 'Overdue' })
        $today = @($Status | Where-Object { $_.Status -eq 'DueToday' })
        $soon = @($Status | Where-Object { $_.UpcomingSoon -and $_.Status -ne 'Overdue' })
        $failed = @($Status | Where-Object { $_.LastResult -eq 'FAILED' })
        if (-not $Always -and ($overdue.Count + $today.Count + $soon.Count + $failed.Count) -eq 0) {
            Write-Verbose 'Nothing to notify.'
            return $null
        }
        if (-not $Subject) {
            $Subject = '[Evidence] {0}: {1} overdue, {2} due today, {3} upcoming' -f $Date.ToString('yyyy-MM-dd'), $overdue.Count, $today.Count, $soon.Count
        }
        if (-not $Body) {
            $b = New-Object System.Collections.Generic.List[string]
            $b.Add(('Evidence status for {0}' -f $Date.ToString('yyyy-MM-dd')))
            $b.Add('')
            $line = {
                param($title, $list, [scriptblock]$fmt)
                if (@($list).Count -eq 0) { return }
                $b.Add($title)
                foreach ($o in $list) { $b.Add(('  - ' + (& $fmt $o))) }
                $b.Add('')
            }
            & $line 'OVERDUE' $overdue { param($o) '{0} {1} (due {2}, {3} d late, last result: {4}, attempts: {5}, owner: {6})' -f $o.ControlId, $o.Name, $o.LastDue.ToString('yyyy-MM-dd'), $o.DaysOverdue, $(if ($o.LastResult) { $o.LastResult } else { 'never ran' }), $o.Attempts, $o.Owner }
            & $line 'DUE TODAY' $today { param($o) '{0} {1} (owner: {2})' -f $o.ControlId, $o.Name, $o.Owner }
            & $line 'UPCOMING' $soon { param($o) '{0} {1} (due {2}, in {3} d, owner: {4})' -f $o.ControlId, $o.Name, $o.NextDue.ToString('yyyy-MM-dd'), $o.DaysToNext, $o.Owner }
            $Body = ($b -join "`n")
        }
    }
    if (-not $Subject -or -not $Body) { throw 'Pass -Status, or both -Subject and -Body.' }

    $path = ''
    switch ($Provider) {
        'File' {
            $paths = Get-CeePaths -Root $Root
            $path = Send-CeeFileMessage -Directory $paths.Notifications -Subject $Subject -Body $Body -To $To
        }
        'Smtp' {
            if (-not $SmtpServer) { throw 'The Smtp provider needs -SmtpServer.' }
            Send-CeeSmtpMessage -Server $SmtpServer -Port $SmtpPort -UseSsl:$UseSsl -Credential $Credential -From $From -To $To -Subject $Subject -Body $Body
        }
        'Outlook' {
            Send-CeeOutlookMessage -To $To -Subject $Subject -Body $Body -Mode $OutlookMode
        }
        'Custom' {
            if (-not $CustomProvider) { throw 'The Custom provider needs -CustomProvider.' }
            & $CustomProvider -To $To -Subject $Subject -Body $Body
        }
    }
    return [pscustomobject]@{
        PSTypeName = 'ComplianceEvidence.Notification'
        Provider   = $Provider
        Subject    = $Subject
        To         = $To
        Delivered  = $true
        Path       = $path
    }
}

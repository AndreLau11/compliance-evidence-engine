function Get-EvidenceDueControls {
    <#
    .SYNOPSIS
        Lists the enabled controls whose calendar says they are due on a date.
    .EXAMPLE
        Get-EvidenceDueControls -CalendarPath .\controls.example.json -Date 2026-10-01
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [datetime]$Date = (Get-Date),
        [string[]]$Frequency
    )
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $freqs = @()
    foreach ($f in @($Frequency)) { if ($f) { $freqs += (ConvertTo-CeeFrequency $f) } }
    return @($cal.Controls | Where-Object {
            $_.Enabled -and (Test-CeeControlDue -Control $_ -Date $Date) -and ($freqs.Count -eq 0 -or $freqs -contains $_.Frequency)
        })
}

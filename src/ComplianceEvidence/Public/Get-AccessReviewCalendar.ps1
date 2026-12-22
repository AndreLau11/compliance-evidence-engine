function Get-AccessReviewCalendar {
    <#
    .SYNOPSIS
        Dates of the quarterly access review: start (first <weekday> of the configured months) and due date (N business days later).
    .DESCRIPTION
        Default calendar: first Monday of February, May, August and November, due 10 business days later (holidays from the
        configuration are skipped). With -Date it returns only the next cycle that starts on or after that date.
    .EXAMPLE
        Get-AccessReviewCalendar -ConfigPath ./access-review.example.json -Year 2027
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ConfigPath,
        [int]$Year = (Get-Date).Year,
        [datetime]$Date
    )
    $cfg = Read-ArConfig -Path $ConfigPath
    if ($PSBoundParameters.ContainsKey('Date')) {
        foreach ($y in @($Date.Year, ($Date.Year + 1))) {
            foreach ($c in @(Get-ArCycles -Config $cfg -Year $y)) { if ($c.Start.Date -ge $Date.Date) { return $c } }
        }
        return $null
    }
    return @(Get-ArCycles -Config $cfg -Year $Year)
}

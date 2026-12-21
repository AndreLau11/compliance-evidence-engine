function Get-EvidenceCalendar {
    <#
    .SYNOPSIS
        Reads and validates a controls calendar (JSON).
    .DESCRIPTION
        Returns an object with Settings and Controls. Every control is normalised: canonical Frequency
        (Daily|Weekly|Monthly|Quarterly|Annual), numeric Day/Month, Parameters as a hashtable.
        Day: weekly 1..7 (Monday..Sunday) or a day name; monthly/quarterly/annual 1..31 or "last".
        Month: quarterly = month within the quarter (1..3); annual = 1..12.
    .EXAMPLE
        Get-EvidenceCalendar -Path .\controls.example.json
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Calendar not found: $Path" }
    $json = Read-CeeJson -Path $full
    if (-not $json.PSObject.Properties['controls']) { throw "The calendar has no 'controls' array." }

    $settings = @{}
    if ($json.PSObject.Properties['settings'] -and $json.settings) { $settings = ConvertTo-CeeHashtable $json.settings }

    $controls = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($c in @($json.controls)) {
        $id = [string]$c.id
        if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw "Invalid control id '$id' (letters, digits, . _ - only)." }
        if ($seen.ContainsKey($id)) { throw "Duplicate control id '$id'." }
        $seen[$id] = $true
        foreach ($req in @('name', 'frequency', 'collector')) {
            if (-not $c.PSObject.Properties[$req] -or [string]::IsNullOrWhiteSpace([string]$c.$req)) { throw "Control $id is missing '$req'." }
        }
        if ([string]$c.collector -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw "Control ${id}: invalid collector name '$($c.collector)'." }
        $freq = ConvertTo-CeeFrequency ([string]$c.frequency)

        $day = 1
        if ($c.PSObject.Properties['day'] -and $null -ne $c.day -and [string]$c.day -ne '') {
            if ($freq -eq 'Weekly') { $day = ConvertTo-CeeWeekday $c.day }
            elseif (([string]$c.day).Trim().ToLowerInvariant() -in @('last', 'ultimo')) { $day = 31 }
            else {
                $day = [int]$c.day
                if ($day -lt 1 -or $day -gt 31) { throw "Control ${id}: day must be 1..31 or 'last'." }
            }
        }
        $month = 1
        if ($c.PSObject.Properties['month'] -and $null -ne $c.month -and [string]$c.month -ne '') {
            $month = [int]$c.month
            if ($freq -eq 'Quarterly' -and ($month -lt 1 -or $month -gt 3)) { throw "Control ${id}: for quarterly, month is the month within the quarter (1..3)." }
            if ($freq -eq 'Annual' -and ($month -lt 1 -or $month -gt 12)) { throw "Control ${id}: month must be 1..12." }
        }
        $params = @{}
        if ($c.PSObject.Properties['parameters'] -and $c.parameters) { $params = ConvertTo-CeeHashtable $c.parameters }
        $enabled = $true
        if ($c.PSObject.Properties['enabled'] -and $null -ne $c.enabled) { $enabled = [bool]$c.enabled }
        $framework = ''; if ($c.PSObject.Properties['framework']) { $framework = [string]$c.framework }
        $owner = ''; if ($c.PSObject.Properties['owner']) { $owner = [string]$c.owner }
        $desc = ''; if ($c.PSObject.Properties['description']) { $desc = [string]$c.description }

        [void]$controls.Add([pscustomobject]@{
                PSTypeName  = 'ComplianceEvidence.Control'
                Id          = $id
                Name        = [string]$c.name
                Framework   = $framework
                Description = $desc
                Frequency   = $freq
                Day         = $day
                Month       = $month
                Collector   = [string]$c.collector
                Parameters  = $params
                Owner       = $owner
                Enabled     = $enabled
            })
    }
    return [pscustomobject]@{
        PSTypeName = 'ComplianceEvidence.Calendar'
        Path       = $full
        Settings   = $settings
        Controls   = @($controls.ToArray())
    }
}

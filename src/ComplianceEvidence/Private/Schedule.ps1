# Calendar arithmetic: which controls are due on a date, period keys, last/next occurrence.

$script:CeeFrequencyMap = @{
    'diaria' = 'Daily'; 'diario' = 'Daily'; 'daily' = 'Daily'
    'semanal' = 'Weekly'; 'weekly' = 'Weekly'
    'mensual' = 'Monthly'; 'monthly' = 'Monthly'
    'trimestral' = 'Quarterly'; 'quarterly' = 'Quarterly'
    'anual' = 'Annual'; 'annual' = 'Annual'; 'yearly' = 'Annual'
}

$script:CeeWeekdayMap = @{
    'monday' = 1; 'lunes' = 1; 'tuesday' = 2; 'martes' = 2; 'wednesday' = 3; 'miercoles' = 3
    'thursday' = 4; 'jueves' = 4; 'friday' = 5; 'viernes' = 5; 'saturday' = 6; 'sabado' = 6
    'sunday' = 7; 'domingo' = 7
}

function ConvertTo-CeeFrequency {
    param([string]$Value)
    $k = ([string]$Value).Trim().ToLowerInvariant()
    if (-not $script:CeeFrequencyMap.ContainsKey($k)) {
        throw ("Unknown frequency '{0}'. Use diaria/semanal/mensual/trimestral/anual (or daily/weekly/monthly/quarterly/annual)." -f $Value)
    }
    return $script:CeeFrequencyMap[$k]
}

# Weekday as 1..7 (Monday..Sunday) from a number or a name (English or Spanish).
function ConvertTo-CeeWeekday {
    param($Value)
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double]) {
        $n = [int]$Value
        if ($n -lt 1 -or $n -gt 7) { throw "Weekday must be 1 (Monday) .. 7 (Sunday), got $n." }
        return $n
    }
    $k = ([string]$Value).Trim().ToLowerInvariant()
    if ($k -match '^[1-7]$') { return [int]$k }
    if ($script:CeeWeekdayMap.ContainsKey($k)) { return $script:CeeWeekdayMap[$k] }
    throw "Unknown weekday '$Value'."
}

function Get-CeeIsoDayOfWeek {
    param([datetime]$Date)
    $d = [int]$Date.DayOfWeek
    if ($d -eq 0) { return 7 }
    return $d
}

function Test-CeeControlDue {
    param([Parameter(Mandatory)]$Control, [Parameter(Mandatory)][datetime]$Date)
    $d = $Date.Date
    $dim = [DateTime]::DaysInMonth($d.Year, $d.Month)
    switch ($Control.Frequency) {
        'Daily' { return $true }
        'Weekly' { return ((Get-CeeIsoDayOfWeek $d) -eq [int]$Control.Day) }
        'Monthly' { return ($d.Day -eq [math]::Min([int]$Control.Day, $dim)) }
        'Quarterly' {
            $monthInQuarter = (($d.Month - 1) % 3) + 1
            return (($monthInQuarter -eq [int]$Control.Month) -and ($d.Day -eq [math]::Min([int]$Control.Day, $dim)))
        }
        'Annual' { return (($d.Month -eq [int]$Control.Month) -and ($d.Day -eq [math]::Min([int]$Control.Day, $dim))) }
    }
    return $false
}

# Key of the compliance period an occurrence belongs to (state is kept per control + period).
function Get-CeePeriodKey {
    param([Parameter(Mandatory)]$Control, [Parameter(Mandatory)][datetime]$Occurrence)
    $d = $Occurrence.Date
    switch ($Control.Frequency) {
        'Daily' { return $d.ToString('yyyy-MM-dd') }
        'Weekly' { return ('W' + $d.AddDays(1 - (Get-CeeIsoDayOfWeek $d)).ToString('yyyy-MM-dd')) }
        'Monthly' { return $d.ToString('yyyy-MM') }
        'Quarterly' { return ('{0}-Q{1}' -f $d.Year, ([int][math]::Ceiling($d.Month / 3))) }
        'Annual' { return $d.ToString('yyyy') }
    }
}

function Get-CeeLastOccurrence {
    param([Parameter(Mandatory)]$Control, [Parameter(Mandatory)][datetime]$OnOrBefore, [int]$MaxLookbackDays = 400)
    $d = $OnOrBefore.Date
    for ($i = 0; $i -le $MaxLookbackDays; $i++) {
        $c = $d.AddDays(-$i)
        if (Test-CeeControlDue -Control $Control -Date $c) { return $c }
    }
    return $null
}

function Get-CeeNextOccurrence {
    param([Parameter(Mandatory)]$Control, [Parameter(Mandatory)][datetime]$After, [int]$MaxLookaheadDays = 400)
    $d = $After.Date
    for ($i = 1; $i -le $MaxLookaheadDays; $i++) {
        $c = $d.AddDays($i)
        if (Test-CeeControlDue -Control $Control -Date $c) { return $c }
    }
    return $null
}

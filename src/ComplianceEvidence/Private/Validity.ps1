# Vigencia de la evidencia: "válida hasta" = fecha de la corrida + una frecuencia + gracia.
# Una evidencia vencida ya no sostiene el control, aunque haya salido bien en su momento.

$script:CeeDefaultGraceDays = @{ Daily = 1; Weekly = 2; Monthly = 5; Quarterly = 10; Annual = 30 }

function Get-CeeGraceDays {
    param($Control, $Settings)
    if ($Control.Validity -and $Control.Validity.ContainsKey('graceDays') -and $null -ne $Control.Validity['graceDays']) { return [int]$Control.Validity['graceDays'] }
    if ($Settings -and $Settings.ContainsKey('validity') -and $Settings['validity']) {
        $v = $Settings['validity']
        if ($v.ContainsKey('graceDays') -and $v['graceDays']) {
            $g = $v['graceDays']
            if ($g -is [System.Collections.IDictionary]) { if ($g.Contains($Control.Frequency)) { return [int]$g[$Control.Frequency] } }
            else { return [int]$g }
        }
    }
    return [int]$script:CeeDefaultGraceDays[$Control.Frequency]
}

function Get-CeeWarnDays {
    param($Control, $Settings)
    if ($Control.Validity -and $Control.Validity.ContainsKey('warnDays') -and $null -ne $Control.Validity['warnDays']) { return [int]$Control.Validity['warnDays'] }
    if ($Settings -and $Settings.ContainsKey('validity') -and $Settings['validity'] -and $Settings['validity'].ContainsKey('warnDays')) { return [int]$Settings['validity']['warnDays'] }
    return 7
}

# Fin del intervalo nominal de la frecuencia (sin gracia).
function Get-CeeIntervalEnd {
    param($Control, [datetime]$RunDate)
    $d = $RunDate.Date
    switch ($Control.Frequency) {
        'Daily' { return $d.AddDays(1) }
        'Weekly' { return $d.AddDays(7) }
        'Monthly' { return $d.AddMonths(1) }
        'Quarterly' { return $d.AddMonths(3) }
        'Annual' { return $d.AddYears(1) }
    }
}

function Get-CeeValidity {
    param($Control, [datetime]$RunDate, $Settings)
    $grace = Get-CeeGraceDays -Control $Control -Settings $Settings
    $end = Get-CeeIntervalEnd -Control $Control -RunDate $RunDate
    return [ordered]@{
        frequency   = [string]$Control.Frequency
        intervalEnd = $end.ToString('yyyy-MM-dd')
        graceDays   = $grace
        validUntil  = $end.AddDays($grace).ToString('yyyy-MM-dd')
    }
}

# Vigente | PorVencer | VENCIDA
function Get-CeeValidityStatus {
    param([datetime]$ValidUntil, [datetime]$AsOf, [int]$WarnDays)
    $days = [int]($ValidUntil.Date - $AsOf.Date).TotalDays
    if ($days -lt 0) { return 'VENCIDA' }
    if ($days -le $WarnDays) { return 'PorVencer' }
    return 'Vigente'
}

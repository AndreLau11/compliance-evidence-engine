# Access review: configuration, calendar and date helpers. ASCII only (Windows PowerShell 5.1 reads BOM-less files as ANSI).

$script:ArSystemTypes = @('directory', 'tickets', 'code', 'edge', 'cloud')
$script:ArSeverityRank = @{ 'Critical' = 1; 'High' = 2; 'Medium' = 3; 'Low' = 4; 'Limitation' = 5 }

function Get-ArDefaultConfig {
    return @{
        controlId = 'ACCESS-REVIEW'
        name      = 'Quarterly access review'
        framework = 'ISO 27001:2022 A.5.18 / A.8.2 | SOC 2 CC6.2 / CC6.3'
        calendar  = @{ months = @(2, 5, 8, 11); weekday = 'monday'; dueBusinessDays = 10; holidays = @() }
        rules     = @{ staleDays = 90; corporateDomains = @(); legacyDomains = @(); serviceAccountPattern = '^(svc|bot|service)[-_.]' }
        channel   = @{ provider = 'File'; from = 'access-review@example.com' }
        owners    = @()
        registry  = @{ label = 'HR access registry'; owner = '' }
        systems   = @()
    }
}

# Reads and validates the access-review configuration (JSON). Missing sections take the defaults.
function Read-ArConfig {
    param([Parameter(Mandatory)][string]$Path)
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Access review configuration not found: $Path" }
    $user = ConvertTo-CeeHashtable (Read-CeeJson -Path $full)
    $cfg = Get-ArDefaultConfig
    foreach ($k in @('controlId', 'name', 'framework')) { if ($user.ContainsKey($k) -and $user[$k]) { $cfg[$k] = [string]$user[$k] } }
    foreach ($section in @('calendar', 'rules', 'channel', 'registry')) {
        if ($user.ContainsKey($section) -and $user[$section]) { foreach ($k in $user[$section].Keys) { $cfg[$section][$k] = $user[$section][$k] } }
    }
    foreach ($k in @('owners', 'systems')) { if ($user.ContainsKey($k) -and $user[$k]) { $cfg[$k] = @($user[$k]) } }

    if ($cfg.controlId -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw "Invalid controlId '$($cfg.controlId)' (letters, digits, . _ - only)." }
    $months = @($cfg.calendar.months | ForEach-Object { [int]$_ })
    if ($months.Count -eq 0) { throw 'calendar.months needs at least one month (1..12).' }
    foreach ($m in $months) { if ($m -lt 1 -or $m -gt 12) { throw "calendar.months: '$m' is not a month (1..12)." } }
    $cfg.calendar.months = @($months | Sort-Object -Unique)
    [void](ConvertTo-CeeWeekday $cfg.calendar.weekday)
    $cfg.calendar.dueBusinessDays = [int]$cfg.calendar.dueBusinessDays
    if ($cfg.calendar.dueBusinessDays -lt 1) { throw 'calendar.dueBusinessDays must be 1 or more.' }
    # PowerShell 7 turns ISO strings into DateTime while reading JSON; PowerShell 5.1 keeps strings. Accept both.
    $cfg.calendar.holidays = @($cfg.calendar.holidays | ForEach-Object { if ($_ -is [datetime]) { $_.Date } else { [datetime]::ParseExact([string]$_, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture).Date } })
    $cfg.rules.staleDays = [int]$cfg.rules.staleDays
    $cfg.rules.corporateDomains = @($cfg.rules.corporateDomains | ForEach-Object { ([string]$_).ToLowerInvariant().TrimStart('@') } | Where-Object { $_ })
    $cfg.rules.legacyDomains = @($cfg.rules.legacyDomains | ForEach-Object { ([string]$_).ToLowerInvariant().TrimStart('@') } | Where-Object { $_ })
    if ($cfg.channel.provider -notin @('File', 'Eml', 'Outlook')) { throw "channel.provider must be File, Eml or Outlook (got '$($cfg.channel.provider)')." }

    $ownerIds = @{}
    foreach ($o in $cfg.owners) {
        $id = [string]$o.id
        if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw "Invalid owner id '$id'." }
        if ($ownerIds.ContainsKey($id)) { throw "Duplicate owner id '$id'." }
        if ([string]::IsNullOrWhiteSpace([string]$o.name)) { throw "Owner $id is missing 'name'." }
        $ownerIds[$id] = $o
    }
    $sysIds = @{}; $sysTypes = @{}
    foreach ($s in $cfg.systems) {
        $id = [string]$s.id
        if ($id -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw "Invalid system id '$id'." }
        if ($sysIds.ContainsKey($id)) { throw "Duplicate system id '$id'." }
        $sysIds[$id] = $true
        $type = ([string]$s.type).ToLowerInvariant()
        if ($type -notin $script:ArSystemTypes) { throw "System ${id}: unknown type '$($s.type)'. Use one of: $($script:ArSystemTypes -join ', ')." }
        if ($sysTypes.ContainsKey($type)) { throw "System ${id}: type '$type' is already used by '$($sysTypes[$type])' (one system per export type)." }
        $sysTypes[$type] = $id
        $s['type'] = $type
        if (-not $s.ContainsKey('label') -or -not $s['label']) { $s['label'] = $id }
        if (-not $s.ContainsKey('owner') -or -not $ownerIds.ContainsKey([string]$s['owner'])) { throw "System ${id}: 'owner' must be the id of one of the owners." }
    }
    if ($cfg.registry.owner -and -not $ownerIds.ContainsKey([string]$cfg.registry.owner)) { throw "registry.owner '$($cfg.registry.owner)' is not one of the owners." }
    $cfg['ownerMap'] = $ownerIds
    return $cfg
}

function Get-ArQuarter {
    param([Parameter(Mandatory)][datetime]$Date)
    return ('Q{0}' -f [int][math]::Ceiling($Date.Month / 3))
}

function Get-ArPeriod {
    param([Parameter(Mandatory)][datetime]$Date)
    return ('{0}-{1}' -f $Date.Year, (Get-ArQuarter $Date))
}

# n business days after $Date (Monday..Friday, skipping the listed holidays).
function Add-ArBusinessDays {
    param([Parameter(Mandatory)][datetime]$Date, [Parameter(Mandatory)][int]$Days, [datetime[]]$Holidays = @())
    $hol = @{}
    foreach ($h in $Holidays) { $hol[$h.Date.ToString('yyyy-MM-dd')] = $true }
    $d = $Date.Date
    $left = $Days
    while ($left -gt 0) {
        $d = $d.AddDays(1)
        if ($d.DayOfWeek -eq [DayOfWeek]::Saturday -or $d.DayOfWeek -eq [DayOfWeek]::Sunday) { continue }
        if ($hol.ContainsKey($d.ToString('yyyy-MM-dd'))) { continue }
        $left--
    }
    return $d
}

# First <weekday> (1 = Monday .. 7 = Sunday) of a month.
function Get-ArFirstWeekday {
    param([int]$Year, [int]$Month, [int]$IsoWeekday)
    $d = New-Object DateTime $Year, $Month, 1
    while ((Get-CeeIsoDayOfWeek $d) -ne $IsoWeekday) { $d = $d.AddDays(1) }
    return $d
}

# Cycles of a year: one per configured month, on the first configured weekday, with a due date N business days later.
function Get-ArCycles {
    param([Parameter(Mandatory)]$Config, [Parameter(Mandatory)][int]$Year)
    $wd = ConvertTo-CeeWeekday $Config.calendar.weekday
    $out = New-Object System.Collections.ArrayList
    foreach ($m in $Config.calendar.months) {
        $start = Get-ArFirstWeekday -Year $Year -Month $m -IsoWeekday $wd
        $due = Add-ArBusinessDays -Date $start -Days $Config.calendar.dueBusinessDays -Holidays $Config.calendar.holidays
        [void]$out.Add([pscustomobject]@{
                PSTypeName = 'ComplianceEvidence.AccessReviewCycle'
                Period     = (Get-ArPeriod $start)
                Quarter    = (Get-ArQuarter $start)
                Year       = $Year
                Start      = $start
                Due        = $due
            })
    }
    return @($out.ToArray())
}

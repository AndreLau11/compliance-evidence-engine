function Get-EvidenceCalendar {
    <#
    .SYNOPSIS
        Lee y valida el calendario de controles (JSON) y, si existe, la configuración de la organización (config.psd1).
    .DESCRIPTION
        Devuelve un objeto con Settings y Controls. Cada control se normaliza: Frequency canónica
        (Daily|Weekly|Monthly|Quarterly|Annual), Day/Month numéricos, Parameters como hashtable,
        Verdict (reglas validadas), Validity, Frameworks y, si usa "accounts", se expande a un control por cuenta
        (id "<CTRL>.<cuenta>", BaseId "<CTRL>", AccountId).
        Day: semanal 1..7 (lunes..domingo) o nombre; mensual/trimestral/anual 1..31 o "last".
        Month: trimestral = mes dentro del trimestre (1..3); anual = 1..12.
        Configuración propia de la organización (cuentas, rol, rutas, TSA, S3): archivo config.psd1 junto al
        calendario (o settings.configFile). Sus claves pisan las de "settings" del JSON. No se versiona.
    .EXAMPLE
        Get-EvidenceCalendar -Path .\controls.example.json
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        # Para Sync-EvidenceAccount: leer el calendario sin expandir accounts = 'all' (el archivo de cuentas aun no existe).
        [switch]$NoAccountExpansion
    )

    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "Calendar not found: $Path" }
    $baseDir = Split-Path -Parent $full
    $json = Read-CeeJson -Path $full
    if (-not $json.PSObject.Properties['controls']) { throw "The calendar has no 'controls' array." }

    $settings = @{}
    if ($json.PSObject.Properties['settings'] -and $json.settings) { $settings = ConvertTo-CeeHashtable $json.settings }
    # config.psd1: lo propio de la organización, fuera del repositorio
    $cfgFile = Join-Path $baseDir 'config.psd1'
    if ($settings.ContainsKey('configFile') -and $settings['configFile']) { $cfgFile = Join-Path $baseDir ([string]$settings['configFile']) }
    if (Test-Path -LiteralPath $cfgFile -PathType Leaf) {
        $cfg = Import-PowerShellDataFile -LiteralPath $cfgFile
        foreach ($k in $cfg.Keys) { $settings[[string]$k] = $cfg[$k] }
    }

    $accountList = $null   # se carga solo si algún control usa accounts: "all"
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
        $rules = @()
        if ($c.PSObject.Properties['verdict'] -and $c.verdict) { $rules = @(ConvertTo-CeeVerdictRules -Verdict $c.verdict -ControlId $id) }
        $validity = @{}
        if ($c.PSObject.Properties['validity'] -and $c.validity) { $validity = ConvertTo-CeeHashtable $c.validity }
        $frameworks = @{}
        if ($c.PSObject.Properties['frameworks'] -and $c.frameworks) { $frameworks = ConvertTo-CeeHashtable $c.frameworks }

        # Cuentas: un control por cuenta (el resto del motor no necesita saber que hay varias cuentas)
        $targets = @($null)
        if ($c.PSObject.Properties['accounts'] -and $null -ne $c.accounts) {
            if ([string]$c.accounts -eq 'all' -and $NoAccountExpansion) { $targets = @($null) }
            elseif ([string]$c.accounts -eq 'all') {
                if ($null -eq $accountList) { $accountList = @(Get-CeeAccountList -Settings $settings -BaseDir $baseDir) }
                $targets = @($accountList)
                if ($targets.Count -eq 0) { throw "Control ${id}: accounts = 'all' pero no hay cuentas (revise settings.accountsFile o ejecute Sync-EvidenceAccount)." }
            } else {
                $targets = @(@($c.accounts) | ForEach-Object {
                        if ($_ -is [string] -or $_ -is [long] -or $_ -is [int]) { @{ id = [string]$_; name = '' } } else { @{ id = [string]$_.id; name = [string]$_.name } }
                    })
            }
            foreach ($t in $targets) { if ($t -and $t.id -notmatch '^\d{12}$') { throw "Control ${id}: id de cuenta inválido '$($t.id)' (12 dígitos)." } }
        }
        foreach ($t in $targets) {
            $cid = $id; $cname = [string]$c.name; $acct = ''; $acctName = ''
            $p = $params
            if ($t) {
                $acct = $t.id; $acctName = $t.name
                $cid = '{0}.{1}' -f $id, $acct
                if ($acctName) { $cname = '{0} [{1}]' -f $cname, $acctName } else { $cname = '{0} [{1}]' -f $cname, $acct }
                $p = @{}; foreach ($k in $params.Keys) { $p[$k] = $params[$k] }
                $p['accountId'] = $acct
            }
            [void]$controls.Add([pscustomobject]@{
                    PSTypeName  = 'ComplianceEvidence.Control'
                    Id          = $cid
                    BaseId      = $id
                    AccountId   = $acct
                    Name        = $cname
                    Framework   = $framework
                    Frameworks  = $frameworks
                    Description = $desc
                    Frequency   = $freq
                    Day         = $day
                    Month       = $month
                    Collector   = [string]$c.collector
                    Parameters  = $p
                    Owner       = $owner
                    Enabled     = $enabled
                    Verdict     = $rules
                    Validity    = $validity
                })
        }
    }
    return [pscustomobject]@{
        PSTypeName = 'ComplianceEvidence.Calendar'
        Path       = $full
        BaseDir    = $baseDir
        Settings   = $settings
        Controls   = @($controls.ToArray())
    }
}

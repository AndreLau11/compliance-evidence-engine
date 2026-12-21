# Shared helpers for collectors. Dot-sourced by each collector. ASCII only.
# Collectors are READ-ONLY by contract: the default AWS layer refuses anything that is not describe-/list-/get-.

function Get-CollectorParam {
    param($Parameters, [string]$Name, $Default)
    if ($Parameters -and $Parameters.ContainsKey($Name) -and $null -ne $Parameters[$Name] -and "$($Parameters[$Name])" -ne '') { return $Parameters[$Name] }
    return $Default
}

# Accepts DateTime, ISO-8601 strings and epoch numbers (AWS CLI v1 prints epochs, v2 prints ISO). Returns UTC or $null.
function ConvertTo-CollectorDate {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) {
        $n = [double]$Value
        if ($n -gt 1e11) { return [DateTimeOffset]::FromUnixTimeMilliseconds([long]$n).UtcDateTime }
        return [DateTimeOffset]::FromUnixTimeSeconds([long][math]::Floor($n)).UtcDateTime
    }
    $s = ([string]$Value).Trim()
    if ($s -eq '' -or $s -in @('N/A', 'no_information', 'not_supported', 'null')) { return $null }
    $dto = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse($s, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$dto)) { return $dto.UtcDateTime }
    return $null
}

function Test-AwsReadOnlyOperation {
    param([string]$Operation)
    return ($Operation -match '^(describe|list|get)-[a-z0-9-]+$' -or $Operation -eq 'generate-credential-report')
}

# Default AWS layer: AWS CLI v2 (or v1) with JSON output. Replace it by passing -AwsInvoker (tests, AWS Tools for PowerShell, ...).
# Contract of an invoker: & $invoker -Service <s> -Operation <op> -Arguments <hashtable> -Region <r> -AwsProfile <p>
# and it returns the response parsed like the CLI's JSON (PascalCase properties).
function Invoke-EvidenceAwsCli {
    param(
        [Parameter(Mandatory)][string]$Service,
        [Parameter(Mandatory)][string]$Operation,
        [hashtable]$Arguments = @{},
        [string]$Region,
        [string]$AwsProfile
    )
    if ($env:CEE_NO_AWS -eq '1') { throw 'AWS calls are disabled (CEE_NO_AWS=1).' }
    if (-not (Test-AwsReadOnlyOperation -Operation $Operation)) { throw "Operation '$Operation' is not read-only; collectors may only describe/list/get." }
    if (-not (Get-Command aws -ErrorAction SilentlyContinue)) { throw "The 'aws' CLI was not found in PATH." }
    $cliArgs = @($Service, $Operation, '--output', 'json')
    foreach ($k in $Arguments.Keys) {
        $cliArgs += ('--' + $k)
        if ($Arguments[$k] -isnot [bool]) { $cliArgs += [string]$Arguments[$k] }
    }
    if ($Region) { $cliArgs += @('--region', $Region) }
    if ($AwsProfile) { $cliArgs += @('--profile', $AwsProfile) }
    $text = (& aws @cliArgs 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw ("aws {0} {1} failed: {2}" -f $Service, $Operation, $text) }
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    return ($text | ConvertFrom-Json)
}

function Invoke-CollectorAws {
    param(
        [scriptblock]$Invoker, [Parameter(Mandatory)][string]$Service, [Parameter(Mandatory)][string]$Operation,
        [hashtable]$Arguments = @{}, [string]$Region, [string]$AwsProfile
    )
    if (-not (Test-AwsReadOnlyOperation -Operation $Operation)) { throw "Operation '$Operation' is not read-only; collectors may only describe/list/get." }
    if ($Invoker) { return (& $Invoker -Service $Service -Operation $Operation -Arguments $Arguments -Region $Region -AwsProfile $AwsProfile) }
    return (Invoke-EvidenceAwsCli -Service $Service -Operation $Operation -Arguments $Arguments -Region $Region -AwsProfile $AwsProfile)
}

# UTF-8 (no BOM) CSV that keeps its header even when there are no rows.
function Write-CollectorCsv {
    param([string]$Path, [object[]]$Rows, [string[]]$Columns)
    $enc = New-Object System.Text.UTF8Encoding($false)
    if ($Rows -and $Rows.Count -gt 0) {
        $text = (($Rows | Select-Object $Columns | ConvertTo-Csv -NoTypeInformation) -join "`n") + "`n"
    } else {
        $text = (($Columns | ForEach-Object { '"' + $_ + '"' }) -join ',') + "`n"
    }
    [IO.File]::WriteAllText($Path, $text, $enc)
}

function Write-CollectorText {
    param([string]$Path, [string]$Text)
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function ConvertTo-MdCell {
    param($Value)
    return (([string]$Value) -replace '\|', '\|' -replace "[\r\n]+", ' ')
}

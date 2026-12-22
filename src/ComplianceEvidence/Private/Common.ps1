# Common helpers. ASCII only on purpose (Windows PowerShell 5.1 reads BOM-less files as ANSI).

function Test-CeeWindows {
    return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
}

function Get-CeeRunnerInfo {
    $v = $PSVersionTable.PSVersion
    return ('ComplianceEvidence/{0} PowerShell/{1}.{2}' -f $script:CeeModuleVersion, $v.Major, $v.Minor)
}

# Recursively converts ConvertFrom-Json output (PSCustomObject) into hashtables/arrays.
function ConvertTo-CeeHashtable {
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [string] -or $InputObject -is [datetime] -or $InputObject -is [decimal] -or $InputObject.GetType().IsPrimitive) {
        return $InputObject
    }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $h = @{}
        foreach ($k in $InputObject.Keys) { $h[[string]$k] = ConvertTo-CeeHashtable $InputObject[$k] }
        return $h
    }
    if ($InputObject -is [System.Collections.IEnumerable]) {
        $list = New-Object System.Collections.ArrayList
        foreach ($i in $InputObject) { [void]$list.Add((ConvertTo-CeeHashtable $i)) }
        return , @($list.ToArray())
    }
    $h = @{}
    foreach ($p in $InputObject.PSObject.Properties) { $h[$p.Name] = ConvertTo-CeeHashtable $p.Value }
    return $h
}

function Read-CeeJson {
    param([Parameter(Mandatory)][string]$Path)
    $raw = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

function Write-CeeText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

function Write-CeeJson {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Object)
    Write-CeeText -Path $Path -Text (ConvertTo-Json -InputObject $Object -Depth 8)
}

# PowerShell 7 turns ISO strings into DateTime when reading JSON; PowerShell 5.1 keeps strings. Normalise both.
function Format-CeeDate {
    param($Value)
    if ($null -eq $Value -or [string]$Value -eq '') { return '' }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    return [string]$Value
}

function Get-CeePaths {
    param([Parameter(Mandatory)][string]$Root)
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Root)
    return [pscustomobject]@{
        Root          = $full
        Evidence      = Join-Path $full 'evidence'
        State         = Join-Path $full 'state'
        Logs          = Join-Path $full 'logs'
        Index         = Join-Path $full 'index'
        Notifications = Join-Path $full 'notifications'
        Custody       = Join-Path $full 'custody'
        Lock          = Join-Path (Join-Path $full 'state') 'run.lock'
    }
}

function Write-CeeLog {
    param(
        [string]$Path,
        [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [Parameter(Mandatory)][string]$Message
    )
    $line = '{0} [{1}] {2}' -f [DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Write-Verbose $line
    if ($Path) {
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::AppendAllText($Path, $line + "`n", (New-Object System.Text.UTF8Encoding($false)))
    }
}

function Get-CeeSha256 {
    param([Parameter(Mandatory)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-CeeRelativePath {
    param([string]$Base, [string]$Path)
    $b = $Base.TrimEnd('\', '/')
    $rel = $Path.Substring($b.Length).TrimStart('\', '/')
    return ($rel -replace '\\', '/')
}

function Get-CeeUniqueDirectory {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $Path }
    $n = 2
    while (Test-Path -LiteralPath ('{0}_{1}' -f $Path, $n)) { $n++ }
    return ('{0}_{1}' -f $Path, $n)
}

# CSV UTF-8 (sin BOM) que conserva el encabezado aunque no haya filas.
function Write-CeeCsv {
    param([string]$Path, [object[]]$Rows, [string[]]$Columns)
    $rows = @($Rows | Where-Object { $null -ne $_ })
    if ($rows.Count -gt 0) { $text = (($rows | Select-Object $Columns | ConvertTo-Csv -NoTypeInformation) -join "`n") + "`n" }
    else { $text = (($Columns | ForEach-Object { '"' + $_ + '"' }) -join ',') + "`n" }
    Write-CeeText -Path $Path -Text $text
}

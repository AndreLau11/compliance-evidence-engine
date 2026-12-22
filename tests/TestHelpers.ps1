# Shared test helpers (dot-sourced from BeforeAll). Nothing here talks to AWS, Outlook or the Task Scheduler.

$script:RepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$script:ModulePath = Join-Path $script:RepoRoot 'src/ComplianceEvidence/ComplianceEvidence.psd1'
$script:RealCollectors = Join-Path $script:RepoRoot 'collectors'

# The developer machine may have AWS_PROFILE / AWS_DEFAULT_PROFILE set: clear them and block AWS calls.
function Enter-IsolatedEnvironment {
    $saved = @{}
    foreach ($n in 'AWS_PROFILE', 'AWS_DEFAULT_PROFILE', 'AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_SESSION_TOKEN', 'AWS_REGION', 'AWS_DEFAULT_REGION', 'CEE_NO_AWS') {
        $saved[$n] = [Environment]::GetEnvironmentVariable($n)
        [Environment]::SetEnvironmentVariable($n, $null)
    }
    [Environment]::SetEnvironmentVariable('CEE_NO_AWS', '1')
    return $saved
}

function Exit-IsolatedEnvironment {
    param($Saved)
    foreach ($k in $Saved.Keys) { [Environment]::SetEnvironmentVariable($k, $Saved[$k]) }
}

function New-TestDirectory {
    $p = Join-Path ([IO.Path]::GetTempPath()) ('cee-test-' + [Guid]::NewGuid().ToString('N').Substring(0, 12))
    New-Item -ItemType Directory -Force -Path $p | Out-Null
    return $p
}

function Remove-TestDirectory {
    param([string]$Path)
    if ($Path -and $Path.StartsWith([IO.Path]::GetTempPath()) -and (Split-Path -Leaf $Path) -like 'cee-test-*') {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Collector plugins used by the engine tests (they do not touch AWS).
function New-FakeCollectors {
    param([string]$Dir)
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $header = @'
param([hashtable]$Parameters = @{}, [string]$OutputDirectory, [datetime]$Now = (Get-Date), [scriptblock]$AwsInvoker, [switch]$Describe)
'@
    Set-Content -LiteralPath (Join-Path $Dir 'ok-collector.ps1') -Encoding ASCII -Value ($header + @'

if ($Describe) { return [pscustomobject]@{ Name = 'ok-collector'; Version = '9.9.9' } }
[IO.File]::WriteAllText((Join-Path $OutputDirectory 'data.txt'), ('hello ' + $Parameters['text']))
[IO.File]::WriteAllText((Join-Path $OutputDirectory 'more.csv'), "a,b`n1,2`n")
[pscustomobject]@{ Summary = 'all good'; Findings = 2 }
'@)
    Set-Content -LiteralPath (Join-Path $Dir 'fail-collector.ps1') -Encoding ASCII -Value ($header + @'

if ($Describe) { return [pscustomobject]@{ Name = 'fail-collector'; Version = '1.0.0' } }
throw 'simulated AccessDenied'
'@)
    Set-Content -LiteralPath (Join-Path $Dir 'flaky-collector.ps1') -Encoding ASCII -Value ($header + @'

if ($Describe) { return [pscustomobject]@{ Name = 'flaky-collector'; Version = '1.2.3' } }
if (Test-Path -LiteralPath $Parameters['failMarker']) { throw 'temporary failure' }
[IO.File]::WriteAllText((Join-Path $OutputDirectory 'data.txt'), 'recovered')
[pscustomobject]@{ Summary = 'recovered'; Findings = 0 }
'@)
}

# $Controls: array of hashtables (id, name, frequency, day, month, collector, parameters, enabled, owner, framework)
function New-TestCalendar {
    param([string]$Path, [object[]]$Controls, [string]$CollectorsPath)
    $settings = @{}
    if ($CollectorsPath) { $settings.collectorsPath = $CollectorsPath }
    $json = ConvertTo-Json -InputObject @{ settings = $settings; controls = @($Controls) } -Depth 6
    [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
}

# Starts ANOTHER PowerShell process that holds <Root>/state/run.lock for $Seconds. Returns once it really holds it.
function Start-LockHolder {
    param([string]$Root, [int]$Seconds = 8)
    $lockFile = Join-Path (Join-Path $Root 'state') 'run.lock'
    $ready = $lockFile + '.ready'
    $exe = (Get-Process -Id $PID).Path
    $code = "New-Item -ItemType Directory -Force -Path (Split-Path '$lockFile') | Out-Null; " +
    "`$f = [IO.File]::Open('$lockFile', 'OpenOrCreate', 'ReadWrite', 'None'); Set-Content -LiteralPath '$ready' -Value 1; Start-Sleep -Seconds $Seconds; `$f.Dispose()"
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = "-NoProfile -NonInteractive -EncodedCommand $enc"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $deadline = (Get-Date).AddSeconds(60)
    while (-not (Test-Path -LiteralPath $ready) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
    if (-not (Test-Path -LiteralPath $ready)) { try { $proc.Kill() } catch { }; throw 'The lock holder process did not start.' }
    return $proc
}
# Fake AWS layer: $Responses maps 'service/operation' (or 'service/operation/region') to an object, JSON text, or a scriptblock.
# All calls are recorded in the returned scriptblock's .Calls list (via $Calls).
function New-FakeAws {
    param([hashtable]$Responses, [System.Collections.ArrayList]$Calls)
    $r = $Responses; $c = $Calls
    return { param($Service, $Operation, $Arguments, $Region, $AwsProfile)
        [void]$c.Add([pscustomobject]@{ Service = $Service; Operation = $Operation; Arguments = $Arguments; Region = $Region })
        $key = "$Service/$Operation"
        $keyRegion = "$Service/$Operation/$Region"
        $v = $null
        if ($r.ContainsKey($keyRegion)) { $v = $r[$keyRegion] } elseif ($r.ContainsKey($key)) { $v = $r[$key] } else { throw "FakeAws: no response for $key" }
        if ($v -is [scriptblock]) { return (& $v) }
        if ($v -is [string]) { return ($v | ConvertFrom-Json) }
        return $v
    }.GetNewClosure()
}

# Recolector que devuelve hallazgos normalizados (FindingItems) y metricas, segun sus parametros (items, coverage).
function New-FindingsCollector {
    param([string]$Dir)
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    Set-Content -LiteralPath (Join-Path $Dir 'findings-collector.ps1') -Encoding ASCII -Value @'
param([hashtable]$Parameters = @{}, [string]$OutputDirectory, [datetime]$Now = (Get-Date), [scriptblock]$AwsInvoker, [switch]$Describe)
if ($Describe) { return [pscustomobject]@{ Name = 'findings-collector'; Version = '1.0.0'; RequiredPermissions = @('iam:GetUser') } }
$items = @()
if ($Parameters['items']) { $items = @($Parameters['items'] | ForEach-Object { [pscustomobject]@{ Resource = $_.resource; Finding = $_.finding; Severity = $_.severity; Detail = 'detalle' } }) }
[IO.File]::WriteAllText((Join-Path $OutputDirectory 'data.csv'), "a`n1`n")
$m = @{}
if ($null -ne $Parameters['coverage']) { $m['coveragePct'] = $Parameters['coverage'] }
[pscustomobject]@{ Summary = ('{0} hallazgos' -f $items.Count); Findings = $items.Count; FindingItems = $items; Metrics = $m }
'@
}

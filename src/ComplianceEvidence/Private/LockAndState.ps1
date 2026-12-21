# Run lock (cross-platform, exclusive file handle) and per control+period state.

# Returns an open FileStream (the lock) or $null if another run holds it.
# The OS releases the handle if the process dies, so there are no stale locks to clean up.
function Enter-CeeLock {
    param([Parameter(Mandatory)][string]$Path, [int]$WaitSeconds = 0)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $deadline = [DateTime]::UtcNow.AddSeconds($WaitSeconds)
    while ($true) {
        try {
            $fs = [IO.File]::Open($Path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            return $fs
        } catch [System.IO.IOException] {
            # held by another run
        } catch [System.UnauthorizedAccessException] {
            # on Windows a lock file being deleted by its owner can look like this
        }
        if ([DateTime]::UtcNow -ge $deadline) { return $null }
        Start-Sleep -Milliseconds 250
    }
}

function Exit-CeeLock {
    param($Lock, [string]$Path)
    if ($null -eq $Lock) { return }
    try { $Lock.Dispose() } catch { }
    try { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue } catch { }
}

function Get-CeeStatePath {
    param($Paths, [string]$ControlId, [string]$Period)
    return (Join-Path $Paths.State ('{0}__{1}.json' -f $ControlId, $Period))
}

function Get-CeeState {
    param($Paths, [string]$ControlId, [string]$Period)
    $p = Get-CeeStatePath -Paths $Paths -ControlId $ControlId -Period $Period
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { return (Read-CeeJson -Path $p) } catch { return $null }
}

# Result: OK | FAILED | LOCKED. Attempts only counts real collection attempts.
function Set-CeeState {
    param(
        $Paths, [string]$ControlId, [string]$Period,
        [Parameter(Mandatory)][ValidateSet('OK', 'FAILED', 'LOCKED')][string]$Result,
        [bool]$CountAttempt = $true, [string]$EvidenceFolder = '', [string]$ErrorText = ''
    )
    $prev = Get-CeeState -Paths $Paths -ControlId $ControlId -Period $Period
    $attempts = 0
    if ($prev -and $prev.attempts) { $attempts = [int]$prev.attempts }
    if ($CountAttempt) { $attempts++ }
    $obj = [ordered]@{
        controlId      = $ControlId
        period         = $Period
        result         = $Result
        attempts       = $attempts
        lastRunUtc     = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        evidenceFolder = $EvidenceFolder
        error          = $ErrorText
    }
    if ($Result -eq 'LOCKED' -and $prev) {
        # keep what we knew about the last real attempt
        if ($prev.evidenceFolder) { $obj.evidenceFolder = [string]$prev.evidenceFolder }
        if ($prev.error) { $obj.error = [string]$prev.error }
    }
    Write-CeeJson -Path (Get-CeeStatePath -Paths $Paths -ControlId $ControlId -Period $Period) -Object $obj
}

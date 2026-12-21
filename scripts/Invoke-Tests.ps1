<#
.SYNOPSIS
    Runs the Pester 5 suite offline. Isolates the AWS_* environment variables and blocks AWS calls.
#>
[CmdletBinding()]
param([string]$Path, [string]$Output = 'Normal')
$ErrorActionPreference = 'Stop'
if (-not $Path) { $Path = Join-Path (Join-Path $PSScriptRoot '..') 'tests' }
$saved = @{}
foreach ($n in 'AWS_PROFILE', 'AWS_DEFAULT_PROFILE', 'AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_SESSION_TOKEN', 'AWS_REGION', 'AWS_DEFAULT_REGION', 'CEE_NO_AWS') {
    $saved[$n] = [Environment]::GetEnvironmentVariable($n)
    [Environment]::SetEnvironmentVariable($n, $null)
}
[Environment]::SetEnvironmentVariable('CEE_NO_AWS', '1')
try {
    Get-Module Pester | Remove-Module -Force -ErrorAction SilentlyContinue
    $p = Get-Module -ListAvailable Pester | Where-Object { $_.Version.Major -eq 5 } | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $p) { throw 'Pester 5 is required: Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser -SkipPublisherCheck' }
    Import-Module $p -Force
    $cfg = New-PesterConfiguration
    $cfg.Run.Path = $Path
    $cfg.Run.PassThru = $true
    $cfg.Output.Verbosity = $Output
    $r = Invoke-Pester -Configuration $cfg
    Write-Host ('Passed: {0}  Failed: {1}  Skipped: {2}  Total: {3}' -f $r.PassedCount, $r.FailedCount, $r.SkippedCount, $r.TotalCount)
    if ($r.FailedCount -gt 0 -or $r.TotalCount -eq 0) { exit 1 }
} finally {
    foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
}

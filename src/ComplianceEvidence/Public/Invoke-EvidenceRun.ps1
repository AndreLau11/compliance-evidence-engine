function Invoke-EvidenceRun {
    <#
    .SYNOPSIS
        Runs the controls that are due today (or one specific control) and seals the evidence.
    .DESCRIPTION
        For every due control: runs its collector plugin, stores the files under
        <Root>/evidence/<controlId>/<yyyy-MM-dd>/ and writes manifest.json (SHA-256 of every file,
        times, collector version, result).
        Only one run at a time: if another run holds the lock, the pending controls are recorded as
        LOCKED (nothing is lost) and Invoke-EvidenceRetry runs them later. Use -LockWaitSeconds to wait.
        A control that already finished OK in its period is skipped unless -Force.
    .PARAMETER ControlId
        Run these controls even if they are not due today (manual run).
    .PARAMETER Frequency
        Only consider controls of these frequencies (used by the scheduled tasks).
    .PARAMETER DryRun
        No corre nada: muestra quÃ© correrÃ­a (recolector, permisos, reglas del veredicto, marcos, cuentas, vigencia) y los problemas
        del bloque de config. Ãšselo al agregar una evidencia nueva. No llama a AWS ni escribe en disco.
    .PARAMETER AwsInvoker
        Scriptblock that replaces the AWS call layer (tests and demos). See collectors/README.md.
    .OUTPUTS
        One object per control with Result = OK | FAILED | SKIPPED | LOCKED.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [string[]]$ControlId,
        [string[]]$Frequency,
        [string]$CollectorsPath,
        [scriptblock]$AwsInvoker,
        [int]$LockWaitSeconds = 0,
        [switch]$Force,
        [switch]$DryRun
    )
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $paths = Get-CeePaths -Root $Root
    if (-not $CollectorsPath) {
        if ($cal.Settings.ContainsKey('collectorsPath') -and $cal.Settings['collectorsPath']) {
            $cp = [string]$cal.Settings['collectorsPath']
            if (-not [IO.Path]::IsPathRooted($cp)) { $cp = Join-Path (Split-Path -Parent $cal.Path) $cp }
            $CollectorsPath = $cp
        } else {
            $CollectorsPath = Get-CeeDefaultCollectorsPath
        }
    }

    $freqs = @()
    foreach ($f in @($Frequency)) { if ($f) { $freqs += (ConvertTo-CeeFrequency $f) } }

    if ($ControlId) {
        $unknown = @($ControlId | Where-Object { $id = $_; -not ($cal.Controls | Where-Object { $_.Id -eq $id }) })
        if ($unknown.Count -gt 0) { throw ("Unknown control id(s): {0}" -f ($unknown -join ', ')) }
        $selected = @($cal.Controls | Where-Object { $ControlId -contains $_.Id })
    } else {
        $selected = @($cal.Controls | Where-Object { $_.Enabled -and (Test-CeeControlDue -Control $_ -Date $Date) })
    }
    if ($freqs.Count -gt 0) { $selected = @($selected | Where-Object { $freqs -contains $_.Frequency }) }

    $items = @($selected | ForEach-Object { @{ Control = $_; Period = (Get-CeePeriodKey -Control $_ -Occurrence $Date) } })
    if ($DryRun) { return @(Get-CeeDryRunPlan -Items $items -Calendar $cal -CollectorsPath $CollectorsPath -Date $Date) }
    $r = Invoke-CeeBatch -Items $items -Paths $paths -Date $Date -CollectorsPath $CollectorsPath -AwsInvoker $AwsInvoker -LockWaitSeconds $LockWaitSeconds -Force:$Force -Mode 'run' -Context @{ Settings = $cal.Settings; BaseDir = $cal.BaseDir }
    return @($r)
}

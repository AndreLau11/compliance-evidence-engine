function Get-EvidenceEffectiveness {
    <#
    .SYNOPSIS
        Eficacia por control (ISO 27001 cláusula 9.1): qué proporción de las evidencias evaluadas cumplió.
    .DESCRIPTION
        Sobre las evidencias del periodo (-From/-To) calcula por control: corridas evaluadas, Cumple/Parcial/No cumple,
        eficacia (% Cumple) y eficacia ponderada (Parcial cuenta la mitad). Las evidencias "SinRegla" no se evalúan.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [datetime]$From,
        [datetime]$To,
        [string[]]$ControlId,
        [string]$ExceptionsPath,
        $Verdicts
    )
    if (-not $PSBoundParameters.ContainsKey('Verdicts')) {
        $splat = @{ CalendarPath = $CalendarPath; Root = $Root; Date = $Date }
        if ($PSBoundParameters.ContainsKey('From')) { $splat['From'] = $From }
        if ($PSBoundParameters.ContainsKey('To')) { $splat['To'] = $To }
        if ($ControlId) { $splat['ControlId'] = $ControlId }
        if ($ExceptionsPath) { $splat['ExceptionsPath'] = $ExceptionsPath }
        $Verdicts = @(Get-EvidenceVerdict @splat)
    }
    $out = foreach ($g in @($Verdicts | Group-Object ControlId | Sort-Object Name)) {
        $c = @($g.Group | Where-Object Status -eq 'Cumple').Count
        $p = @($g.Group | Where-Object Status -eq 'Parcial').Count
        $n = @($g.Group | Where-Object Status -eq 'NoCumple').Count
        $s = @($g.Group | Where-Object Status -eq 'SinRegla').Count
        $eval = $c + $p + $n
        $eff = $null; $effW = $null
        if ($eval -gt 0) { $eff = [math]::Round(100 * $c / $eval, 1); $effW = [math]::Round(100 * ($c + 0.5 * $p) / $eval, 1) }
        $last = @($g.Group | Sort-Object Date)[-1]
        [pscustomobject]@{
            PSTypeName = 'ComplianceEvidence.Effectiveness'
            ControlId = $g.Name; Name = $last.Name; Evaluated = $eval; Cumple = $c; Parcial = $p; NoCumple = $n; SinRegla = $s
            EffectivenessPct = $eff; WeightedPct = $effW; LastStatus = $last.Status; LastDate = $last.Date
        }
    }
    return @($out)
}

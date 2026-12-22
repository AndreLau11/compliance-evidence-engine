function Get-EvidenceFrameworkCoverage {
    <#
    .SYNOPSIS
        Cobertura por marco (ISO 27001:2022 Anexo A, SOC 2 TSC, NIST CSF 2.0, CIS AWS Foundations v3).
    .DESCRIPTION
        Cruza la tabla de mapeo (frameworks/evidence-map.csv: recolector -> referencias) con los controles
        habilitados del calendario y con su última evidencia (veredicto y vigencia), contra el catálogo de
        referencias automatizables (frameworks/catalog.csv). Por referencia:
          Cumple        todos los controles que la cubren tienen evidencia vigente y veredicto Cumple.
          Parcial       el peor veredicto es Parcial.
          NoCumple      algún control que la cubre tiene veredicto No cumple.
          Vencida       la evidencia de algún control que la cubre venció.
          SinEvidencia  hay controles mapeados pero aún no hay una corrida OK.
          SinCobertura  ningún control del calendario la cubre.
        El mapeo es referencial: valídelo con su auditor. El catálogo es un subconjunto automatizable, no el marco completo.
    .OUTPUTS
        Un objeto por marco con Total, Covered, CoveragePct, ComplyPct y el detalle por referencia en .Detail.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [string]$ExceptionsPath
    )
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $files = Get-CeeFrameworkFiles -Settings $cal.Settings -BaseDir $cal.BaseDir
    $map = Import-CeeFrameworkMap -Path $files.Map
    $catalog = @(Import-CeeFrameworkCatalog -Path $files.Catalog)
    $vsplat = @{ CalendarPath = $CalendarPath; Root = $Root; Date = $Date; Latest = $true; To = $Date }
    if ($ExceptionsPath) { $vsplat['ExceptionsPath'] = $ExceptionsPath }
    $verdicts = @(Get-EvidenceVerdict @vsplat)
    $validity = @(Get-EvidenceValidity -CalendarPath $CalendarPath -Root $Root -Date $Date)

    # control -> estado resumido
    $state = @{}
    foreach ($c in $cal.Controls) {
        if (-not $c.Enabled) { continue }
        $fw = Get-CeeControlFrameworks -Control $c -Map $map -CollectorName $c.Collector
        $v = $verdicts | Where-Object ControlId -eq $c.Id | Select-Object -First 1
        $val = $validity | Where-Object ControlId -eq $c.Id | Select-Object -First 1
        $s = 'SinEvidencia'
        if ($v -and $val -and $val.Status -ne 'SinEvidencia') {
            $s = $v.Status
            if ($s -eq 'SinRegla') { $s = 'SinEvidencia' }
            elseif ($val.Status -eq 'VENCIDA' -and $s -ne 'NoCumple') { $s = 'Vencida' }
        }
        $state[$c.Id] = @{ Frameworks = $fw; Status = $s }
    }
    $rank = @{ NoCumple = 5; Vencida = 4; Parcial = 3; SinEvidencia = 2; Cumple = 1 }
    $out = foreach ($fk in $script:CeeFrameworkKeys.Keys) {
        $lk = $fk.ToLowerInvariant()
        $refs = @($catalog | Where-Object Framework -eq $fk)
        $detail = foreach ($ref in $refs) {
            $ctl = @($state.Keys | Where-Object { @($state[$_].Frameworks[$lk]) -contains $ref.RefId } | Sort-Object)
            $status = 'SinCobertura'
            if ($ctl.Count -gt 0) {
                $worst = 'Cumple'
                foreach ($id in $ctl) { if ($rank[$state[$id].Status] -gt $rank[$worst]) { $worst = $state[$id].Status } }
                $status = $worst
            }
            [pscustomobject]@{ Framework = $fk; RefId = $ref.RefId; Title = $ref.Title; Status = $status; Controls = ($ctl -join ', ') }
        }
        $detail = @($detail)
        $total = $detail.Count
        $covered = @($detail | Where-Object Status -ne 'SinCobertura').Count
        $cumple = @($detail | Where-Object Status -eq 'Cumple').Count
        [pscustomobject]@{
            PSTypeName  = 'ComplianceEvidence.FrameworkCoverage'
            Framework   = $fk
            Name        = $script:CeeFrameworkKeys[$fk]
            Total       = $total
            Covered     = $covered
            Cumple      = $cumple
            Parcial     = @($detail | Where-Object Status -eq 'Parcial').Count
            NoCumple    = @($detail | Where-Object Status -eq 'NoCumple').Count
            Vencida     = @($detail | Where-Object Status -eq 'Vencida').Count
            SinEvidencia = @($detail | Where-Object Status -eq 'SinEvidencia').Count
            SinCobertura = @($detail | Where-Object Status -eq 'SinCobertura').Count
            CoveragePct = $(if ($total -gt 0) { [math]::Round(100 * $covered / $total, 1) } else { 0 })
            ComplyPct   = $(if ($total -gt 0) { [math]::Round(100 * $cumple / $total, 1) } else { 0 })
            Detail      = $detail
        }
    }
    return @($out)
}

function New-EvidenceReport {
    <#
    .SYNOPSIS
        Reporte de cumplimiento (Markdown y HTML): veredictos, eficacia, vigencia, cobertura por marco, cambios, excepciones y cadena.
    .DESCRIPTION
        Reúne lo que un auditor o el Comité quiere ver en una sola página, con los datos de las evidencias selladas:
          - veredicto de la última evidencia de cada control (Cumple / Parcial / No cumple / Sin regla);
          - eficacia por control en el periodo (cláusula 9.1);
          - vigencia de la evidencia y próximas a vencer;
          - cobertura por marco (ISO 27001 Anexo A, SOC 2, NIST CSF 2.0, CIS AWS Foundations v3);
          - qué cambió desde la corrida anterior;
          - excepciones vigentes, próximas a vencer y vencidas;
          - estado de la cadena de custodia.
        El periodo se indica con -Period (2026-Q4, 2026-10, 2026) o con -From y -To; por defecto, el mes de -Date.
    .OUTPUTS
        Objeto con MarkdownPath y HtmlPath (o el texto Markdown si no se indica -OutDir).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [string]$Period,
        [datetime]$From,
        [datetime]$To,
        [string]$OutDir,
        [string]$ExceptionsPath,
        [string]$LinkPrefix = ''
    )
    $label = ''
    if ($Period) { $p = Resolve-CeePeriod -Period $Period; $From = $p.From; $To = $p.To; $label = $p.Label }
    elseif (-not ($PSBoundParameters.ContainsKey('From') -and $PSBoundParameters.ContainsKey('To'))) {
        $From = New-Object DateTime($Date.Year, $Date.Month, 1); $To = $From.AddMonths(1).AddDays(-1); $label = $From.ToString('yyyy-MM')
    } else { $label = '{0}..{1}' -f $From.ToString('yyyy-MM-dd'), $To.ToString('yyyy-MM-dd') }
    $data = Get-CeeReportData -CalendarPath $CalendarPath -Root $Root -Date $Date -From $From -To $To -Label $label -ExceptionsPath $ExceptionsPath
    $md = Format-CeeReportMarkdown -Data $data -LinkPrefix $LinkPrefix
    if (-not $OutDir) { return $md }
    $OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
    $mdPath = Join-Path $OutDir 'report.md'; $htmlPath = Join-Path $OutDir 'report.html'
    Write-CeeText -Path $mdPath -Text $md
    $title = 'Reporte de cumplimiento ' + $label
    Write-CeeText -Path $htmlPath -Text (ConvertTo-CeeReportHtml -Markdown $md -Title $title)
    return [pscustomobject]@{ PSTypeName = 'ComplianceEvidence.Report'; Period = $label; MarkdownPath = $mdPath; HtmlPath = $htmlPath; Data = $data }
}

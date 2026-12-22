function Get-EvidenceValidity {
    <#
    .SYNOPSIS
        Vigencia de la evidencia de cada control: Vigente, PorVencer, VENCIDA o SinEvidencia.
    .DESCRIPTION
        Cada evidencia que salió OK queda "válida hasta" = fecha de la corrida + una frecuencia + días de gracia
        (se guarda en el manifiesto, campo "validity"). Esta función toma la última evidencia OK de cada control
        habilitado y dice si a -Date todavía sostiene el control:
          Vigente       falta más de -WarnDays para que venza.
          PorVencer     vence dentro de -WarnDays (o ya está en la gracia).
          VENCIDA       pasó la fecha: el control ya no tiene evidencia válida.
          SinEvidencia  nunca hubo una corrida OK.
        Gracia por frecuencia (Daily 1, Weekly 2, Monthly 5, Quarterly 10, Annual 30 días), configurable en
        settings.validity.graceDays o por control en "validity".
    .PARAMETER AsMarkdown
        Devuelve el reporte "próximas a vencer" en Markdown (vencidas, por vencer y vigentes).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [datetime]$Date = (Get-Date),
        [int]$WarnDays = -1,
        [switch]$AsMarkdown,
        [string]$OutFile
    )
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $paths = Get-CeePaths -Root $Root
    $entries = @(Get-CeeEvidenceEntries -Paths $paths -To $Date)
    $rows = New-Object System.Collections.ArrayList
    foreach ($c in $cal.Controls) {
        if (-not $c.Enabled) { continue }
        $warn = $WarnDays; if ($warn -lt 0) { $warn = Get-CeeWarnDays -Control $c -Settings $cal.Settings }
        $ok = @($entries | Where-Object { $_.ControlId -eq $c.Id -and [string]$_.Manifest.result -eq 'OK' })
        if ($ok.Count -eq 0) {
            [void]$rows.Add([pscustomobject]@{ PSTypeName = 'ComplianceEvidence.Validity'; ControlId = $c.Id; Name = $c.Name; Owner = $c.Owner; Frequency = $c.Frequency
                    LastEvidence = ''; ValidUntil = ''; DaysLeft = $null; Status = 'SinEvidencia'; Folder = '' })
            continue
        }
        $last = $ok[-1]
        $m = $last.Manifest
        $vu = $null
        if ($m.PSObject.Properties['validity'] -and $m.validity -and $m.validity.validUntil) {
            $vu = [datetime]::ParseExact((Format-CeeDate $m.validity.validUntil).Substring(0, 10), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
        } else {
            $vu = ([datetime]::Parse((Get-CeeValidity -Control $c -RunDate $last.Date -Settings $cal.Settings).validUntil))   # evidencia anterior a la v2: se calcula
        }
        [void]$rows.Add([pscustomobject]@{
                PSTypeName   = 'ComplianceEvidence.Validity'
                ControlId    = $c.Id
                Name         = $c.Name
                Owner        = $c.Owner
                Frequency    = $c.Frequency
                LastEvidence = $last.Date.ToString('yyyy-MM-dd')
                ValidUntil   = $vu.ToString('yyyy-MM-dd')
                DaysLeft     = [int]($vu.Date - $Date.Date).TotalDays
                Status       = (Get-CeeValidityStatus -ValidUntil $vu -AsOf $Date -WarnDays $warn)
                Folder       = $last.Folder
            })
    }
    $objs = @($rows.ToArray())
    if (-not $AsMarkdown) { return $objs }

    $md = New-Object System.Collections.Generic.List[string]
    $md.Add('# Vigencia de la evidencia - ' + $Date.ToString('yyyy-MM-dd'))
    $md.Add('')
    $v = @($objs | Where-Object Status -eq 'VENCIDA'); $p = @($objs | Where-Object Status -eq 'PorVencer')
    $s = @($objs | Where-Object Status -eq 'SinEvidencia'); $g = @($objs | Where-Object Status -eq 'Vigente')
    $md.Add(('Vencidas: **{0}** | Por vencer: **{1}** | Sin evidencia: **{2}** | Vigentes: **{3}**' -f $v.Count, $p.Count, $s.Count, $g.Count))
    $md.Add('')
    foreach ($sec in @(@('Vencidas', $v), @('Por vencer', ($p | Sort-Object DaysLeft)), @('Sin evidencia', $s), @('Vigentes', ($g | Sort-Object DaysLeft)))) {
        $md.Add('## ' + $sec[0]); $md.Add('')
        if (@($sec[1]).Count -eq 0) { $md.Add('_Ninguna._'); $md.Add(''); continue }
        $md.Add('| Control | Nombre | Última evidencia | Válida hasta | Días | Responsable |')
        $md.Add('|---|---|---|---|---|---|')
        foreach ($o in $sec[1]) { $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} |' -f $o.ControlId, $o.Name, $o.LastEvidence, $o.ValidUntil, $o.DaysLeft, $o.Owner)) }
        $md.Add('')
    }
    $text = ($md -join "`n")
    if ($OutFile) { Write-CeeText -Path $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile) -Text $text }
    return $text
}

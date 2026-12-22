# Datos y formato del reporte de cumplimiento (Markdown y HTML) y utilidades del paquete para el auditor.

function Get-CeeBar {
    param([double]$Pct, [int]$Width = 10)
    $n = [int][math]::Round($Width * [math]::Max(0, [math]::Min(100, $Pct)) / 100)
    return ((([string][char]0x2588) * $n) + (([string][char]0x2591) * ($Width - $n)))
}

# "2026-Q4" | "2026-10" | "2026" -> @{ From; To; Label }
function Resolve-CeePeriod {
    param([string]$Period)
    $ci = [Globalization.CultureInfo]::InvariantCulture
    if ($Period -match '^(\d{4})-Q([1-4])$') {
        $y = [int]$Matches[1]; $q = [int]$Matches[2]
        $from = New-Object DateTime($y, (3 * ($q - 1) + 1), 1)
        return @{ From = $from; To = $from.AddMonths(3).AddDays(-1); Label = $Period }
    }
    if ($Period -match '^(\d{4})-(\d{2})$') {
        $from = New-Object DateTime([int]$Matches[1], [int]$Matches[2], 1)
        return @{ From = $from; To = $from.AddMonths(1).AddDays(-1); Label = $Period }
    }
    if ($Period -match '^(\d{4})$') {
        $from = New-Object DateTime([int]$Matches[1], 1, 1)
        return @{ From = $from; To = $from.AddYears(1).AddDays(-1); Label = $Period }
    }
    throw "Periodo inválido '$Period'. Use 2026-Q4, 2026-10 o 2026."
}

# Reúne todo lo que muestra el reporte.
function Get-CeeReportData {
    param([string]$CalendarPath, [string]$Root, [datetime]$Date, [datetime]$From, [datetime]$To, [string]$Label, [string]$ExceptionsPath)
    $cal = Get-EvidenceCalendar -Path $CalendarPath
    $common = @{ CalendarPath = $CalendarPath; Root = $Root; Date = $Date }
    if ($ExceptionsPath) { $common['ExceptionsPath'] = $ExceptionsPath }
    $periodVerdicts = @(Get-EvidenceVerdict @common -From $From -To $To)
    $latest = @(Get-EvidenceVerdict @common -Latest -To $Date)
    $effectiveness = @(Get-EvidenceEffectiveness -CalendarPath $CalendarPath -Root $Root -Date $Date -Verdicts $periodVerdicts)
    $validity = @(Get-EvidenceValidity -CalendarPath $CalendarPath -Root $Root -Date $Date)
    $coverage = @(Get-EvidenceFrameworkCoverage @common)
    $diffs = @(Get-EvidenceDiff -Root $Root -To $Date)
    $exPath = $ExceptionsPath
    if (-not $exPath) { $exPath = Resolve-CeeSettingPath -Settings $cal.Settings -Name 'exceptionsFile' -BaseDir $cal.BaseDir }
    $exceptions = @()
    if ($exPath) { $exceptions = @(Get-EvidenceException -Path $exPath -Date $Date) }
    $chain = Test-EvidenceChain -Root $Root
    $paths = Get-CeePaths -Root $Root
    $entries = @(Get-CeeEvidenceEntries -Paths $paths -From $From -To $To)
    $org = ''; if ($cal.Settings.ContainsKey('organization')) { $org = [string]$cal.Settings['organization'] }
    return @{
        Organization = $org; Label = $Label; From = $From; To = $To; Date = $Date
        Latest = $latest; Period = $periodVerdicts; Effectiveness = $effectiveness; Validity = $validity
        Coverage = $coverage; Diffs = $diffs; Exceptions = $exceptions; Chain = $chain; Entries = $entries
        Controls = @($cal.Controls | Where-Object Enabled)
    }
}

function ConvertTo-CeeMdCell { param($Value) return (([string]$Value) -replace '\|', '\|' -replace "[\r\n]+", ' ') }

function Format-CeeReportMarkdown {
    param($Data, [string]$LinkPrefix = '')
    $md = New-Object System.Collections.Generic.List[string]
    $title = 'Reporte de cumplimiento'
    if ($Data.Organization) { $title += ' - ' + $Data.Organization }
    $md.Add('# ' + $title)
    $md.Add('')
    $md.Add(('Periodo: **{0}** ({1} a {2}) | Corte: {3}' -f $Data.Label, $Data.From.ToString('yyyy-MM-dd'), $Data.To.ToString('yyyy-MM-dd'), $Data.Date.ToString('yyyy-MM-dd')))
    $md.Add('')
    $lat = @($Data.Latest)
    $cnt = { param($s) @($lat | Where-Object Status -eq $s).Count }
    $md.Add(('**Veredictos (última evidencia de cada control):** {0} Cumple: {1} | {2} Parcial: {3} | {4} No cumple: {5} | {6} Sin regla: {7}' -f
            (Get-CeeVerdictSymbol 'Cumple'), (& $cnt 'Cumple'), (Get-CeeVerdictSymbol 'Parcial'), (& $cnt 'Parcial'), (Get-CeeVerdictSymbol 'NoCumple'), (& $cnt 'NoCumple'), (Get-CeeVerdictSymbol 'SinRegla'), (& $cnt 'SinRegla')))
    $val = @($Data.Validity)
    $md.Add(('**Vigencia:** Vigentes {0} | Por vencer {1} | VENCIDAS {2} | Sin evidencia {3}' -f @($val | Where-Object Status -eq 'Vigente').Count, @($val | Where-Object Status -eq 'PorVencer').Count, @($val | Where-Object Status -eq 'VENCIDA').Count, @($val | Where-Object Status -eq 'SinEvidencia').Count))
    $ch = $Data.Chain
    $md.Add(('**Cadena de custodia:** {0} ({1} eslabones, {2} anteriores a la cadena)' -f $ch.Status, $ch.Links, $ch.Legacy))
    $md.Add('')

    $md.Add('## Veredicto por control')
    $md.Add('')
    $md.Add('| Control | Nombre | Veredicto | Fecha | Vigencia | Reglas que fallan | Exceptuados |')
    $md.Add('|---|---|---|---|---|---|---|')
    foreach ($v in $lat) {
        $vv = $val | Where-Object ControlId -eq $v.ControlId | Select-Object -First 1
        $vs = ''; if ($vv) { $vs = '{0} (hasta {1})' -f $vv.Status, $vv.ValidUntil }
        $fails = (@($v.Failed) -join '; ')
        if ($v.Note) { $fails = (($fails, $v.Note) | Where-Object { $_ }) -join '; ' }
        $md.Add(('| {0} | {1} | {2} {3} | {4} | {5} | {6} | {7} |' -f $v.ControlId, (ConvertTo-CeeMdCell $v.Name), $v.Symbol, $v.Label, $v.Date, $vs, (ConvertTo-CeeMdCell $fails), $v.FindingsExcepted))
    }
    $md.Add('')

    $md.Add('## Eficacia por control (cláusula 9.1)')
    $md.Add('')
    $md.Add('| Control | Evaluaciones | Cumple | Parcial | No cumple | Eficacia | Última |')
    $md.Add('|---|---|---|---|---|---|---|')
    foreach ($e in @($Data.Effectiveness)) {
        $eff = 'n/a'; if ($null -ne $e.EffectivenessPct) { $eff = '{0} {1}%' -f (Get-CeeBar $e.EffectivenessPct), $e.EffectivenessPct }
        $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} |' -f $e.ControlId, $e.Evaluated, $e.Cumple, $e.Parcial, $e.NoCumple, $eff, $e.LastStatus))
    }
    $md.Add('')

    $md.Add('## Cobertura por marco')
    $md.Add('')
    $md.Add('| Marco | Referencias | Con evidencia | Cobertura | Cumple | Parcial | No cumple | Vencida | Sin evidencia | Sin cobertura |')
    $md.Add('|---|---|---|---|---|---|---|---|---|---|')
    foreach ($c in @($Data.Coverage)) {
        $md.Add(('| {0} | {1} | {2} | {3} {4}% | {5} | {6} | {7} | {8} | {9} | {10} |' -f $c.Name, $c.Total, $c.Covered, (Get-CeeBar $c.CoveragePct), $c.CoveragePct, $c.Cumple, $c.Parcial, $c.NoCumple, $c.Vencida, $c.SinEvidencia, $c.SinCobertura))
    }
    $md.Add('')
    $md.Add('_El mapeo evidencia -> referencia es referencial (frameworks/evidence-map.csv) y el catálogo es un subconjunto automatizable de cada marco, no el marco completo. Valídelo con su auditor._')
    $md.Add('')
    foreach ($c in @($Data.Coverage)) {
        $md.Add(('### {0}' -f $c.Name)); $md.Add('')
        $md.Add('| Referencia | Título | Estado | Controles |'); $md.Add('|---|---|---|---|')
        foreach ($d in @($c.Detail)) { $md.Add(('| {0} | {1} | {2} | {3} |' -f $d.RefId, (ConvertTo-CeeMdCell $d.Title), $d.Status, $d.Controls)) }
        $md.Add('')
    }

    $md.Add('## Qué cambió desde la corrida anterior')
    $md.Add('')
    $md.Add('| Control | Fecha | Anterior | Nuevos | Resueltos | Persisten | Empeoraron | Cobertura |')
    $md.Add('|---|---|---|---|---|---|---|---|')
    foreach ($d in @($Data.Diffs)) {
        $cov = ''; if ($null -ne $d.CoverageDeltaPct) { $cov = ('{0:+0.0;-0.0;0.0} pts' -f $d.CoverageDeltaPct) }
        $prev = $d.PreviousDate; if (-not $d.HasPrevious) { $prev = '(primera)' }
        $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} |' -f $d.ControlId, $d.Date, $prev, $d.NewCount, $d.ResolvedCount, $d.PersistentCount, $d.WorsenedCount, $cov))
    }
    $md.Add('')

    $md.Add('## Excepciones (riesgos aceptados)')
    $md.Add('')
    $ex = @($Data.Exceptions)
    if ($ex.Count -eq 0) { $md.Add('_No hay excepciones registradas._') } else {
        $md.Add('| Control | Recurso | Hallazgo | Estado | Vence | Aprobador | Motivo |'); $md.Add('|---|---|---|---|---|---|---|')
        foreach ($e in $ex) {
            $st = $e.Status; if ($e.ProximaAVencer) { $st = 'Vigente (vence pronto)' }; if ($e.InvalidReason) { $st = 'Inválida: ' + $e.InvalidReason }
            $exp = ''; if ($e.Expires) { $exp = $e.Expires.ToString('yyyy-MM-dd') }
            $md.Add(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} |' -f $e.ControlId, (ConvertTo-CeeMdCell $e.Resource), (ConvertTo-CeeMdCell $e.Finding), $st, $exp, $e.Approver, (ConvertTo-CeeMdCell $e.Reason)))
        }
    }
    $md.Add('')

    $md.Add('## Evidencias del periodo')
    $md.Add('')
    $md.Add('| Fecha | Control | Resultado | Veredicto guardado | Manifiesto |')
    $md.Add('|---|---|---|---|---|')
    foreach ($en in @($Data.Entries)) {
        $m = $en.Manifest
        $sv = ''; if ($m.PSObject.Properties['verdict'] -and $m.verdict) { $sv = '{0} {1}' -f (Get-CeeVerdictSymbol ([string]$m.verdict.status)), (Get-CeeVerdictLabel ([string]$m.verdict.status)) }
        $link = '{0}evidence/{1}/{2}/manifest.json' -f $LinkPrefix, $en.ControlId, $en.FolderName
        $md.Add(('| {0} | {1} | {2} | {3} | [manifest.json]({4}) |' -f $en.Date.ToString('yyyy-MM-dd'), $en.ControlId, $m.result, $sv, $link))
    }
    $md.Add('')
    $md.Add('## Cadena de custodia')
    $md.Add('')
    $md.Add(('- Estado: **{0}**, eslabones: {1}, cabeza (SHA-256 del último manifiesto): `{2}`' -f $ch.Status, $ch.Links, $ch.Head))
    foreach ($p in @($ch.Problems)) { $md.Add('- Problema: ' + $p) }
    $md.Add('- Verificar: `Test-EvidenceChain -Root <raíz> -Deep` (recalcula los hashes de todos los archivos y la cadena entre manifiestos).')
    return ($md -join "`n")
}

# HTML autocontenido: convierte el Markdown del reporte (solo usa titulos, tablas, listas y negritas simples).
function ConvertTo-CeeReportHtml {
    param([string]$Markdown, [string]$Title)
    $enc = { param($s) [System.Net.WebUtility]::HtmlEncode([string]$s) }
    $inl = {
        param($s)
        $x = & $enc $s
        $x = [regex]::Replace($x, '\*\*(.+?)\*\*', '<b>$1</b>')
        $x = [regex]::Replace($x, '`([^`]+)`', '<code>$1</code>')
        $x = [regex]::Replace($x, '_(.+?)_', '<i>$1</i>')
        $x = [regex]::Replace($x, '\[([^\]]+)\]\(([^)]+)\)', '<a href="$2">$1</a>')
        return $x
    }
    $h = New-Object System.Collections.Generic.List[string]
    $h.Add('<!doctype html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>' + (& $enc $Title) + '</title>')
    $h.Add('<style>body{font-family:system-ui,sans-serif;margin:2rem auto;max-width:1100px;padding:0 1rem;color:#1b1f23}table{border-collapse:collapse;width:100%;margin:.6rem 0 1.2rem}th,td{border:1px solid #d0d7de;padding:.3rem .55rem;text-align:left;font-size:.85rem;vertical-align:top}th{background:#f6f8fa}code{font-size:.8rem}h1{font-size:1.5rem}h2{margin-top:2rem;border-bottom:1px solid #d0d7de;padding-bottom:.2rem}@media(prefers-color-scheme:dark){body{background:#0d1117;color:#e6edf3}th{background:#161b22}th,td{border-color:#30363d}a{color:#58a6ff}}</style></head><body>')
    $lines = $Markdown -split "`n"
    $i = 0
    while ($i -lt $lines.Count) {
        $l = $lines[$i]
        if ($l -match '^(#{1,3}) (.+)$') { $n = $Matches[1].Length; $h.Add(('<h{0}>{1}</h{0}>' -f $n, (& $inl $Matches[2]))); $i++; continue }
        if ($l -match '^\|') {
            $rows = @()
            while ($i -lt $lines.Count -and $lines[$i] -match '^\|') { $rows += $lines[$i]; $i++ }
            $cells = { param($r) @(([regex]::Split($r.Trim().Trim('|'), '(?<!\\)\|')) | ForEach-Object { $_.Replace('\|', '|').Trim() }) }
            $h.Add('<table><thead><tr>' + ((& $cells $rows[0] | ForEach-Object { '<th>' + (& $inl $_) + '</th>' }) -join '') + '</tr></thead><tbody>')
            foreach ($r in ($rows | Select-Object -Skip 2)) { $h.Add('<tr>' + ((& $cells $r | ForEach-Object { '<td>' + (& $inl $_) + '</td>' }) -join '') + '</tr>') }
            $h.Add('</tbody></table>'); continue
        }
        if ($l -match '^- (.+)$') {
            $h.Add('<ul>')
            while ($i -lt $lines.Count -and $lines[$i] -match '^- (.+)$') { $h.Add('<li>' + (& $inl $Matches[1]) + '</li>'); $i++ }
            $h.Add('</ul>'); continue
        }
        if ($l.Trim()) { $h.Add('<p>' + (& $inl $l) + '</p>') }
        $i++
    }
    $h.Add('</body></html>')
    return ($h -join "`n")
}

# Veredicto por evidencia: reglas declarativas del config -> Cumple / Parcial / No cumple.
# Una evidencia "OK" solo dice que el recolector corrió; el veredicto dice si el control se cumple (ISO 27001 cláusula 9.1).

$script:CeeVerdictRuleTypes = @('maxFindings', 'minCoveragePct', 'maxAgeDays', 'maxMetric', 'minMetric')
$script:CeeSeverityOrder = @('critical', 'high', 'medium', 'low', 'info')

function Get-CeeVerdictSymbol {
    param([string]$Status)
    switch ($Status) {
        'Cumple' { return ([string][char]0x2705) }                      # marca verde
        'Parcial' { return ([string][char]0x26A0 + [char]0xFE0F) }      # advertencia
        'NoCumple' { return ([string][char]0x274C) }                    # cruz roja
        default { return ([string][char]0x26AA) }                       # circulo blanco: sin regla
    }
}

function Get-CeeVerdictLabel {
    param([string]$Status)
    switch ($Status) {
        'Cumple' { return 'Cumple' }
        'Parcial' { return 'Parcial' }
        'NoCumple' { return 'No cumple' }
        default { return 'Sin regla' }
    }
}

# Valida el bloque "verdict" de un control y lo normaliza a una lista de reglas (hashtables).
function ConvertTo-CeeVerdictRules {
    param($Verdict, [string]$ControlId = '?')
    $rules = New-Object System.Collections.ArrayList
    if ($null -eq $Verdict) { return , @() }
    $raw = $null
    if ($Verdict -is [System.Collections.IDictionary]) { $raw = $Verdict['rules'] } elseif ($Verdict.PSObject.Properties['rules']) { $raw = $Verdict.rules }
    foreach ($r in @($raw)) {
        if ($null -eq $r) { continue }
        $h = $r
        if ($r -isnot [System.Collections.IDictionary]) { $h = ConvertTo-CeeHashtable $r }
        $type = [string]$h['type']
        if ($script:CeeVerdictRuleTypes -notcontains $type) {
            throw ("Control ${ControlId}: regla de veredicto desconocida '{0}'. Tipos válidos: {1}." -f $type, ($script:CeeVerdictRuleTypes -join ', '))
        }
        if ($null -eq $h['value'] -or [string]$h['value'] -notmatch '^-?\d+(\.\d+)?$') { throw "Control ${ControlId}: la regla '$type' necesita un 'value' numérico." }
        $onFail = 'NoCumple'
        if ($h['onFail']) {
            $k = ([string]$h['onFail']).Trim().ToLowerInvariant()
            if ($k -in @('partial', 'parcial')) { $onFail = 'Parcial' }
            elseif ($k -in @('fail', 'nocumple', 'no-cumple')) { $onFail = 'NoCumple' }
            else { throw "Control ${ControlId}: onFail debe ser 'parcial' o 'noCumple', se recibió '$($h['onFail'])'." }
        }
        $sev = @()
        if ($h['severity']) {
            $sev = @($h['severity'] | ForEach-Object { ([string]$_).ToLowerInvariant() })
            foreach ($s in $sev) { if ($script:CeeSeverityOrder -notcontains $s) { throw "Control ${ControlId}: severidad desconocida '$s' (use critical/high/medium/low/info)." } }
        }
        if ($type -in @('maxMetric', 'minMetric') -and -not $h['metric']) { throw "Control ${ControlId}: la regla '$type' necesita 'metric'." }
        [void]$rules.Add(@{ type = $type; value = [double]$h['value']; onFail = $onFail; severity = $sev; metric = [string]$h['metric'] })
    }
    return , @($rules.ToArray())
}

function Get-CeeRuleText {
    param($Rule)
    switch ($Rule.type) {
        'maxFindings' {
            if (@($Rule.severity).Count -gt 0) { return ('hallazgos {0} <= {1}' -f ($Rule.severity -join '/'), $Rule.value) }
            return ('hallazgos <= {0}' -f $Rule.value)
        }
        'minCoveragePct' { return ('cobertura >= {0}%' -f $Rule.value) }
        'maxAgeDays' { return ('antigüedad de la evidencia <= {0} días' -f $Rule.value) }
        'maxMetric' { return ('{0} <= {1}' -f $Rule.metric, $Rule.value) }
        'minMetric' { return ('{0} >= {1}' -f $Rule.metric, $Rule.value) }
    }
}

function Get-CeeMetricValue {
    param($Metrics, [string]$Name)
    if ($null -eq $Metrics) { return $null }
    $v = $null
    if ($Metrics -is [System.Collections.IDictionary]) { if ($Metrics.Contains($Name)) { $v = $Metrics[$Name] } }
    elseif ($Metrics.PSObject.Properties[$Name]) { $v = $Metrics.$Name }
    if ($null -eq $v -or [string]$v -eq '') { return $null }
    return [double]$v
}

# Evalúa las reglas. $Items son los hallazgos NETOS (ya sin los exceptuados vigentes).
function Get-CeeVerdict {
    param(
        $Rules, $Items, $Metrics,
        [string]$Result = 'OK',
        [string]$FinishedUtc = '',
        [datetime]$Now = [DateTime]::UtcNow
    )
    $list = @($Items | Where-Object { $null -ne $_ })
    $details = New-Object System.Collections.ArrayList
    if ($Result -ne 'OK') {
        [void]$details.Add([ordered]@{ rule = 'la recolección terminó OK'; expected = 'OK'; actual = $Result; passed = $false; onFail = 'NoCumple' })
        return [ordered]@{ status = 'NoCumple'; symbol = (Get-CeeVerdictSymbol 'NoCumple'); label = 'No cumple'; rules = @($details.ToArray()) }
    }
    $ruleList = @($Rules | Where-Object { $null -ne $_ })
    if ($ruleList.Count -eq 0) {
        return [ordered]@{ status = 'SinRegla'; symbol = (Get-CeeVerdictSymbol 'SinRegla'); label = 'Sin regla'; rules = @() }
    }
    $worst = 'Cumple'
    foreach ($r in $ruleList) {
        $actual = $null; $passed = $true
        switch ($r.type) {
            'maxFindings' {
                $sel = $list
                if (@($r.severity).Count -gt 0) { $sel = @($list | Where-Object { @($r.severity) -contains ([string]$_.severity).ToLowerInvariant() }) }
                $actual = @($sel).Count; $passed = ($actual -le $r.value)
            }
            'minCoveragePct' {
                $v = Get-CeeMetricValue -Metrics $Metrics -Name 'coveragePct'
                if ($null -eq $v) { $passed = $false; $actual = 'sin dato' } else { $actual = $v; $passed = ($v -ge $r.value) }
            }
            'maxAgeDays' {
                if (-not $FinishedUtc) { $passed = $false; $actual = 'sin fecha' } else {
                    $fin = [datetime]::Parse($FinishedUtc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
                    $actual = [math]::Round(($Now.ToUniversalTime() - $fin).TotalDays, 1); $passed = ($actual -le $r.value)
                }
            }
            'maxMetric' {
                $v = Get-CeeMetricValue -Metrics $Metrics -Name $r.metric
                if ($null -eq $v) { $passed = $false; $actual = 'sin dato' } else { $actual = $v; $passed = ($v -le $r.value) }
            }
            'minMetric' {
                $v = Get-CeeMetricValue -Metrics $Metrics -Name $r.metric
                if ($null -eq $v) { $passed = $false; $actual = 'sin dato' } else { $actual = $v; $passed = ($v -ge $r.value) }
            }
        }
        [void]$details.Add([ordered]@{ rule = (Get-CeeRuleText $r); expected = $r.value; actual = $actual; passed = [bool]$passed; onFail = $r.onFail })
        if (-not $passed) {
            if ($r.onFail -eq 'NoCumple') { $worst = 'NoCumple' } elseif ($worst -eq 'Cumple') { $worst = 'Parcial' }
        }
    }
    return [ordered]@{ status = $worst; symbol = (Get-CeeVerdictSymbol $worst); label = (Get-CeeVerdictLabel $worst); rules = @($details.ToArray()) }
}

# Normaliza los hallazgos que devuelve un recolector (FindingItems) a objetos estables.
# La clave "recurso|hallazgo" debe ser estable entre corridas (sirve para el diff y las excepciones).
function ConvertTo-CeeFindingItems {
    param($Items)
    $out = New-Object System.Collections.ArrayList
    foreach ($i in @($Items)) {
        if ($null -eq $i) { continue }
        $res = [string]$i.Resource; $fnd = [string]$i.Finding
        $sev = 'medium'
        if ($i.PSObject.Properties['Severity'] -and $i.Severity) { $sev = ([string]$i.Severity).ToLowerInvariant() }
        if ($script:CeeSeverityOrder -notcontains $sev) { $sev = 'medium' }
        $detail = ''; if ($i.PSObject.Properties['Detail'] -and $i.Detail) { $detail = [string]$i.Detail }
        [void]$out.Add([ordered]@{ key = ('{0}|{1}' -f $res, $fnd); resource = $res; finding = $fnd; severity = $sev; detail = $detail })
    }
    return , @($out.ToArray())
}

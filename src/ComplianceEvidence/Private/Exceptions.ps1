# Excepciones con vencimiento y aprobador (exceptions.csv).
# Columnas: ControlId, Resource, Finding, Reason, Requester, Approver, Created, Expires
# Un hallazgo exceptuado y vigente no cuenta como "No cumple". Una excepción vencida vuelve a contar.
# Separación de funciones (ISO 27001 A.5.3): quien solicita no aprueba; sin aprobador o sin vencimiento no vale.

function Import-CeeExceptions {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return , @() }
    $rows = @([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) | ConvertFrom-Csv)
    $out = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($r in $rows) {
        $n++
        $invalid = ''
        $get = { param($name) if ($r.PSObject.Properties[$name]) { ([string]$r.$name).Trim() } else { '' } }
        $cid = & $get 'ControlId'; $res = & $get 'Resource'; $fnd = & $get 'Finding'
        $approver = & $get 'Approver'; $requester = & $get 'Requester'
        $created = $null; $expires = $null
        $c = & $get 'Created'; $e = & $get 'Expires'
        $dt = [datetime]::MinValue
        if ($c -and [datetime]::TryParse($c, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$dt)) { $created = $dt.Date }
        if ($e -and [datetime]::TryParse($e, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$dt)) { $expires = $dt.Date }
        if (-not $cid) { $invalid = 'falta ControlId' }
        elseif (-not $res) { $invalid = 'falta Resource' }
        elseif (-not $approver) { $invalid = 'falta Approver' }
        elseif ($requester -and $requester -eq $approver) { $invalid = 'Requester y Approver son la misma persona' }
        elseif (-not $expires) { $invalid = 'falta Expires (una excepción sin vencimiento no es válida)' }
        [void]$out.Add([pscustomobject]@{
                PSTypeName    = 'ComplianceEvidence.Exception'
                Line          = $n
                ControlId     = $cid
                Resource      = $res
                Finding       = $fnd
                Reason        = (& $get 'Reason')
                Requester     = $requester
                Approver      = $approver
                Created       = $created
                Expires       = $expires
                InvalidReason = $invalid
            })
    }
    return , @($out.ToArray())
}

# Estado de una excepción en una fecha: Vigente | Vencida | Futura | Invalida
function Get-CeeExceptionStatus {
    param($Exception, [datetime]$Now)
    if ($Exception.InvalidReason) { return 'Invalida' }
    $d = $Now.ToUniversalTime().Date
    if ($Exception.Created -and $d -lt $Exception.Created) { return 'Futura' }
    if ($d -gt $Exception.Expires) { return 'Vencida' }
    return 'Vigente'
}

function Test-CeeExceptionMatch {
    param($Exception, $Control, $Item)
    $cid = $Exception.ControlId
    $ids = @($Control.Id, $Control.BaseId) | Where-Object { $_ }
    $okControl = ($cid -eq '*') -or (@($ids | Where-Object { $_ -ieq $cid }).Count -gt 0)
    if (-not $okControl) { return $false }
    if ($Exception.Resource -and ([string]$Item.resource) -notlike $Exception.Resource) { return $false }
    $f = $Exception.Finding; if (-not $f) { $f = '*' }
    return (([string]$Item.finding) -like $f)
}

# Separa los hallazgos de un control en: netos (cuentan), exceptuados (excepción vigente)
# y vencidos (los cubría una excepción que ya venció: vuelven a contar).
function Split-CeeFindingsByException {
    param($Items, $Control, $Exceptions, [datetime]$Now)
    $net = New-Object System.Collections.ArrayList
    $excepted = New-Object System.Collections.ArrayList
    $expiredHit = New-Object System.Collections.ArrayList
    foreach ($it in @($Items | Where-Object { $null -ne $_ })) {
        $hits = @($Exceptions | Where-Object { Test-CeeExceptionMatch -Exception $_ -Control $Control -Item $it })
        $active = @($hits | Where-Object { (Get-CeeExceptionStatus $_ $Now) -eq 'Vigente' })
        if ($active.Count -gt 0) {
            $copy = [ordered]@{}; foreach ($k in $it.Keys) { $copy[$k] = $it[$k] }
            $copy['exceptionApprover'] = $active[0].Approver; $copy['exceptionExpires'] = $active[0].Expires.ToString('yyyy-MM-dd')
            [void]$excepted.Add($copy)
            continue
        }
        if (@($hits | Where-Object { (Get-CeeExceptionStatus $_ $Now) -eq 'Vencida' }).Count -gt 0) { [void]$expiredHit.Add($it) }
        [void]$net.Add($it)
    }
    return @{ Net = @($net.ToArray()); Excepted = @($excepted.ToArray()); ExpiredCovered = @($expiredHit.ToArray()) }
}

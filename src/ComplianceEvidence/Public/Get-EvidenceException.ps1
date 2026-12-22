function Get-EvidenceException {
    <#
    .SYNOPSIS
        Lista las excepciones (riesgos aceptados) con su estado a una fecha: Vigente, Vencida, Futura o Invalida.
    .DESCRIPTION
        Archivo CSV con columnas ControlId, Resource, Finding, Reason, Requester, Approver, Created, Expires.
        Reglas: debe tener aprobador y vencimiento, y quien solicita no puede aprobar (separación de funciones, A.5.3).
        Una excepción Invalida nunca se aplica. Una Vencida deja de cubrir el hallazgo, que vuelve a contar.
        ResourceXXX y Finding aceptan comodines (* ?); Finding vacío = cualquiera; ControlId acepta '*'.
    .PARAMETER Path
        El CSV. Si se omite, se toma settings.exceptionsFile del calendario (-CalendarPath).
    .PARAMETER ExpiringInDays
        Marca ProximaAVencer en las vigentes que vencen dentro de esos días (por defecto 14).
    #>
    [CmdletBinding()]
    param(
        [string]$Path,
        [string]$CalendarPath,
        [datetime]$Date = (Get-Date),
        [int]$ExpiringInDays = 14
    )
    if (-not $Path) {
        if (-not $CalendarPath) { throw 'Indique -Path o -CalendarPath.' }
        $cal = Get-EvidenceCalendar -Path $CalendarPath
        $Path = Resolve-CeeSettingPath -Settings $cal.Settings -Name 'exceptionsFile' -BaseDir $cal.BaseDir
    } else {
        $Path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    }
    $now = $Date.ToUniversalTime()
    $rows = foreach ($e in @(Import-CeeExceptions -Path $Path)) {
        $st = Get-CeeExceptionStatus -Exception $e -Now $now
        $days = $null
        if ($e.Expires) { $days = [int](($e.Expires - $now.Date).TotalDays) }
        [pscustomobject]@{
            PSTypeName      = 'ComplianceEvidence.ExceptionStatus'
            ControlId       = $e.ControlId
            Resource        = $e.Resource
            Finding         = $e.Finding
            Reason          = $e.Reason
            Requester       = $e.Requester
            Approver        = $e.Approver
            Created         = $e.Created
            Expires         = $e.Expires
            Status          = $st
            DaysToExpire    = $days
            ProximaAVencer  = [bool]($st -eq 'Vigente' -and $null -ne $days -and $days -le $ExpiringInDays)
            InvalidReason   = $e.InvalidReason
        }
    }
    return @($rows)
}

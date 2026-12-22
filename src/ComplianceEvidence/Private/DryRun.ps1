# -DryRun: qué correría el motor, sin llamar a AWS ni escribir evidencia.
# Sirve para probar un bloque de config nuevo: revisa el recolector, sus permisos, las reglas del veredicto, el mapeo a marcos y las cuentas.

function Get-CeeDryRunPlan {
    param([Parameter(Mandatory)][object[]]$Items, [Parameter(Mandatory)]$Calendar, [string]$CollectorsPath, [datetime]$Date)
    $fwFiles = Get-CeeFrameworkFiles -Settings $Calendar.Settings -BaseDir $Calendar.BaseDir
    $map = Import-CeeFrameworkMap -Path $fwFiles.Map
    $plan = foreach ($it in $Items) {
        $c = $it.Control
        $problems = New-Object System.Collections.ArrayList
        $warnings = New-Object System.Collections.ArrayList
        $info = $null; $perms = @()
        try {
            $script = Resolve-CeeCollector -Name $c.Collector -CollectorsPath $CollectorsPath
            $info = & $script -Describe
            if ($info.PSObject.Properties['RequiredPermissions']) { $perms = @($info.RequiredPermissions) }
            if ($perms.Count -eq 0) { [void]$warnings.Add('el recolector no declara RequiredPermissions (no se puede armar la policy mínima)') }
        } catch { [void]$problems.Add($_.Exception.Message) }
        if (@($c.Verdict).Count -eq 0) { [void]$warnings.Add('sin reglas de veredicto: el resultado quedará "Sin regla" (agregue un bloque "verdict")') }
        $cname = $c.Collector; if ($info -and $info.PSObject.Properties['Name']) { $cname = [string]$info.Name }
        $fw = Get-CeeControlFrameworks -Control $c -Map $map -CollectorName $cname
        $nrefs = 0; foreach ($k in $fw.Keys) { $nrefs += @($fw[$k]).Count }
        if ($nrefs -eq 0) { [void]$warnings.Add('sin mapeo a marcos (frameworks/evidence-map.csv)') }
        if ($c.AccountId) {
            $ar = Get-CeeSettingBlock -Settings $Calendar.Settings -Name 'assumeRole'
            if (-not ($ar['externalIdEnv'] -or $ar['externalId'])) { [void]$warnings.Add('multi-cuenta sin settings.assumeRole.externalIdEnv') }
        }
        $v = Get-CeeValidity -Control $c -RunDate $Date -Settings $Calendar.Settings
        [pscustomobject]@{
            PSTypeName          = 'ComplianceEvidence.DryRun'
            ControlId           = $c.Id
            Period              = $it.Period
            Result              = 'DRYRUN'
            Collector           = $c.Collector
            CollectorVersion    = $(if ($info -and $info.PSObject.Properties['Version']) { [string]$info.Version } else { '' })
            AccountId           = $c.AccountId
            RequiredPermissions = $perms
            VerdictRules        = @($c.Verdict | ForEach-Object { Get-CeeRuleText $_ })
            Frameworks          = $fw
            ValidUntil          = $v.validUntil
            Problems            = @($problems.ToArray())
            Warnings            = @($warnings.ToArray())
            Ok                  = ($problems.Count -eq 0)
        }
    }
    return @($plan)
}

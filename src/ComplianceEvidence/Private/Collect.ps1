# Running a control: resolve the collector plugin, run it, seal the output in a manifest, record state.

function Resolve-CeeCollector {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$CollectorsPath)
    if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]*$') { throw "Invalid collector name '$Name'." }
    $file = Join-Path $CollectorsPath ($Name + '.ps1')
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Collector '$Name' not found in '$CollectorsPath'." }
    return (Resolve-Path -LiteralPath $file).ProviderPath
}

# Runs ONE control for ONE period and always leaves a manifest (also when it fails).
function Invoke-CeeControl {
    param(
        [Parameter(Mandatory)]$Control,
        [Parameter(Mandatory)][string]$Period,
        [Parameter(Mandatory)][datetime]$Date,
        [Parameter(Mandatory)]$Paths,
        [Parameter(Mandatory)][string]$CollectorsPath,
        [scriptblock]$AwsInvoker,
        [string]$LogFile,
        [hashtable]$Context = @{}
    )
    $startedUtc = Get-CeeClockNow -Date $Date
    $controlDir = Join-Path $Paths.Evidence $Control.Id
    $folder = Get-CeeUniqueDirectory -Path (Join-Path $controlDir $Date.ToString('yyyy-MM-dd'))
    New-Item -ItemType Directory -Force -Path $folder | Out-Null

    $result = 'OK'; $errorText = ''; $info = $null; $out = $null
    $findingItems = @(); $metrics = @{}; $settings = @{}; $baseDir = ''
    if ($Context.ContainsKey('Settings') -and $Context.Settings) { $settings = $Context.Settings }
    if ($Context.ContainsKey('BaseDir')) { $baseDir = [string]$Context.BaseDir }
    try {
        $script = Resolve-CeeCollector -Name $Control.Collector -CollectorsPath $CollectorsPath
        $info = & $script -Describe
        # A date-only -Date (demos, tests) is taken as midnight UTC so results do not depend on the machine time zone.
        $now = $Date
        if ($Date.TimeOfDay.Ticks -eq 0) { $now = [datetime]::SpecifyKind($Date.Date, [DateTimeKind]::Utc) }
        # Multi-cuenta: assume-role al rol de solo lectura de esa cuenta; las credenciales viven solo durante cada llamada.
        if ($Control.AccountId) {
            $creds = Invoke-CeeAssumeRole -AccountId $Control.AccountId -AssumeRole (Get-CeeSettingBlock -Settings $settings -Name 'assumeRole') -BaseInvoker $AwsInvoker
            $AwsInvoker = New-CeeAccountInvoker -Credentials $creds -BaseInvoker $AwsInvoker -CollectorsPath $CollectorsPath
        }
        $splat = @{ Parameters = $Control.Parameters; OutputDirectory = $folder; Now = $now }
        if ($AwsInvoker) { $splat['AwsInvoker'] = $AwsInvoker }
        $raw = @(& $script @splat)
        $out = $raw | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['Summary'] } | Select-Object -Last 1
        if ($out) {
            # Hallazgos normalizados + metricas: base del veredicto, del diff y de las excepciones (findings.json queda sellado con el resto).
            if ($out.PSObject.Properties['Metrics'] -and $out.Metrics) { $metrics = ConvertTo-CeeHashtable $out.Metrics }
            if ($out.PSObject.Properties['FindingItems']) { $findingItems = @(ConvertTo-CeeFindingItems $out.FindingItems) }
            elseif ($out.PSObject.Properties['Findings'] -and $null -ne $out.Findings) {
                $findingItems = @(ConvertTo-CeeFindingItems @(1..[int]$out.Findings | ForEach-Object { [pscustomobject]@{ Resource = ('item-{0}' -f $_); Finding = 'unspecified' } }))
            }
            Write-CeeJson -Path (Join-Path $folder 'findings.json') -Object ([ordered]@{ schemaVersion = 1; items = @($findingItems); metrics = $metrics })
        }
    } catch {
        $result = 'FAILED'
        $errorText = $_.Exception.Message
    }

    $files = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $folder -Recurse -File | Where-Object { $_.Name -ne 'manifest.json' } | Sort-Object FullName)) {
        $files += [ordered]@{
            path   = (Get-CeeRelativePath -Base $folder -Path $f.FullName)
            bytes  = $f.Length
            sha256 = (Get-CeeSha256 -Path $f.FullName)
        }
    }
    if ($result -eq 'OK' -and $files.Count -eq 0) {
        $result = 'FAILED'; $errorText = 'The collector finished without producing any file.'
    }

    $collectorName = $Control.Collector
    $collectorVersion = ''
    if ($info) {
        if ($info.PSObject.Properties['Name'] -and $info.Name) { $collectorName = [string]$info.Name }
        if ($info.PSObject.Properties['Version']) { $collectorVersion = [string]$info.Version }
    }
    $summary = ''; $findings = $null
    if ($out) {
        $summary = [string]$out.Summary
        if ($out.PSObject.Properties['Findings'] -and $null -ne $out.Findings) { $findings = [int]$out.Findings }
    }
    $finished = Get-CeeClockNow -Date $Date
    $finishedStr = $finished.ToString('yyyy-MM-ddTHH:mm:ssZ')

    # Veredicto: reglas del control sobre los hallazgos netos (sin los exceptuados vigentes).
    $exceptions = @(Import-CeeExceptions -Path (Resolve-CeeSettingPath -Settings $settings -Name 'exceptionsFile' -BaseDir $baseDir))
    $split = Split-CeeFindingsByException -Items $findingItems -Control $Control -Exceptions $exceptions -Now $finished
    $verdict = Get-CeeVerdict -Rules $Control.Verdict -Items $split.Net -Metrics $metrics -Result $result -FinishedUtc $finishedStr -Now $finished
    $verdict['evaluatedUtc'] = $finishedStr
    $verdict['findingsNet'] = @($split.Net).Count
    $verdict['findingsExcepted'] = @($split.Excepted).Count
    $verdict['excepted'] = @($split.Excepted | ForEach-Object { [ordered]@{ key = $_.key; severity = $_.severity; approver = $_.exceptionApprover; expires = $_.exceptionExpires } })

    $validity = Get-CeeValidity -Control $Control -RunDate $Date -Settings $settings
    $diffSummary = Get-CeeDiffSummary -Paths $Paths -ControlId $Control.Id -Folder $folder -CurrentItems $findingItems -CurrentMetrics $metrics
    $fwFiles = Get-CeeFrameworkFiles -Settings $settings -BaseDir $baseDir
    $fw = Get-CeeControlFrameworks -Control $Control -Map (Import-CeeFrameworkMap -Path $fwFiles.Map) -CollectorName $collectorName

    $headLink = Get-CeeChainHead -Paths $Paths
    $chain = [ordered]@{ sequence = ($headLink.Sequence + 1); previousManifestSha256 = $headLink.Sha256; previousFolder = $headLink.Folder }

    $manifest = [ordered]@{
        schemaVersion = 1
        controlId     = $Control.Id
        controlName   = $Control.Name
        baseControlId = $Control.BaseId
        accountId     = $Control.AccountId
        framework     = $Control.Framework
        owner         = $Control.Owner
        period        = $Period
        runDate       = $Date.ToString('yyyy-MM-dd')
        startedUtc    = $startedUtc.ToString('yyyy-MM-ddTHH:mm:ssZ')
        finishedUtc   = $finishedStr
        collector     = [ordered]@{ name = $collectorName; version = $collectorVersion }
        runner        = (Get-CeeRunnerInfo)
        result        = $result
        error         = $errorText
        summary       = $summary
        findings      = $findings
        metrics       = $metrics
        verdict       = $verdict
        validity      = $validity
        frameworks    = $fw
        diff          = $diffSummary
        chain         = $chain
        files         = $files
    }
    Write-CeeJson -Path (Join-Path $folder 'manifest.json') -Object $manifest

    # Cadena de custodia: este manifiesto pasa a ser la cabeza de la cadena.
    $manHash = Get-CeeSha256 -Path (Join-Path $folder 'manifest.json')
    $rel = Get-CeeRelativePath -Base $Paths.Root -Path $folder
    Set-CeeChainHead -Paths $Paths -Sequence $chain.sequence -Sha256 $manHash -Folder $rel
    Invoke-CeeCustody -Paths $Paths -Folder $folder -Settings $settings -Date $Date -LogFile $LogFile
    Set-CeeState -Paths $Paths -ControlId $Control.Id -Period $Period -Result $result -EvidenceFolder $rel -ErrorText $errorText
    $attempt = [int](Get-CeeState -Paths $Paths -ControlId $Control.Id -Period $Period).attempts
    if ($result -eq 'OK') {
        Write-CeeLog -Path $LogFile -Message ('{0} [{1}] OK -> {2} ({3} file(s)) {4}' -f $Control.Id, $Period, $rel, $files.Count, $summary)
    } else {
        Write-CeeLog -Path $LogFile -Level ERROR -Message ('{0} [{1}] FAILED (attempt {2}): {3}' -f $Control.Id, $Period, $attempt, $errorText)
    }
    return [pscustomobject]@{
        PSTypeName = 'ComplianceEvidence.RunResult'
        ControlId  = $Control.Id
        Period     = $Period
        Result     = $result
        Attempt    = $attempt
        Folder     = $folder
        Error      = $errorText
    }
}

# Shared by Invoke-EvidenceRun and Invoke-EvidenceRetry. Items: @{ Control; Period }.
# Lock lesson: if another run holds the lock, nothing is lost. The control is recorded as LOCKED
# and the retry picks it up.
function Invoke-CeeBatch {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Items,
        [Parameter(Mandatory)]$Paths,
        [Parameter(Mandatory)][datetime]$Date,
        [Parameter(Mandatory)][string]$CollectorsPath,
        [scriptblock]$AwsInvoker,
        [int]$LockWaitSeconds = 0,
        [switch]$Force,
        [string]$Mode = 'run',
        [hashtable]$Context = @{}
    )
    foreach ($d in @($Paths.Evidence, $Paths.State, $Paths.Logs)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    }
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
    $log = Join-Path $Paths.Logs ('{0}-{1}.log' -f $Mode, $stamp)
    $n = 2
    while (Test-Path -LiteralPath $log) { $log = Join-Path $Paths.Logs ('{0}-{1}_{2}.log' -f $Mode, $stamp, $n); $n++ }

    Write-CeeLog -Path $log -Message ('== {0} for {1} | {2} candidate(s) | {3} ==' -f $Mode, $Date.ToString('yyyy-MM-dd'), @($Items).Count, (Get-CeeRunnerInfo))
    $results = New-Object System.Collections.ArrayList
    $todo = New-Object System.Collections.ArrayList
    foreach ($it in $Items) {
        $st = Get-CeeState -Paths $Paths -ControlId $it.Control.Id -Period $it.Period
        if (-not $Force -and $st -and $st.result -eq 'OK') {
            Write-CeeLog -Path $log -Message ('{0} [{1}] already OK in this period, skipped' -f $it.Control.Id, $it.Period)
            [void]$results.Add([pscustomobject]@{ PSTypeName = 'ComplianceEvidence.RunResult'; ControlId = $it.Control.Id; Period = $it.Period; Result = 'SKIPPED'; Attempt = [int]$st.attempts; Folder = ''; Error = '' })
            continue
        }
        [void]$todo.Add($it)
    }
    if ($todo.Count -eq 0) {
        Write-CeeLog -Path $log -Message 'Nothing to run.'
        return , @($results.ToArray())
    }

    $lock = Enter-CeeLock -Path $Paths.Lock -WaitSeconds $LockWaitSeconds
    if ($null -eq $lock) {
        Write-CeeLog -Path $log -Level WARN -Message 'Another run is in progress. Nothing was lost: pending controls are recorded as LOCKED and the retry will pick them up.'
        foreach ($it in $todo) {
            Set-CeeState -Paths $Paths -ControlId $it.Control.Id -Period $it.Period -Result LOCKED -CountAttempt $false
            $st = Get-CeeState -Paths $Paths -ControlId $it.Control.Id -Period $it.Period
            [void]$results.Add([pscustomobject]@{ PSTypeName = 'ComplianceEvidence.RunResult'; ControlId = $it.Control.Id; Period = $it.Period; Result = 'LOCKED'; Attempt = [int]$st.attempts; Folder = ''; Error = 'Another run was in progress.' })
        }
        return , @($results.ToArray())
    }
    try {
        foreach ($it in $todo) {
            $r = Invoke-CeeControl -Control $it.Control -Period $it.Period -Date $Date -Paths $Paths -CollectorsPath $CollectorsPath -AwsInvoker $AwsInvoker -LogFile $log -Context $Context
            [void]$results.Add($r)
        }
    } finally {
        Exit-CeeLock -Lock $lock -Path $Paths.Lock
    }
    $failed = @($results | Where-Object { $_.Result -eq 'FAILED' }).Count
    Write-CeeLog -Path $log -Message ('== end: {0} OK / {1} FAILED / {2} SKIPPED ==' -f @($results | Where-Object { $_.Result -eq 'OK' }).Count, $failed, @($results | Where-Object { $_.Result -eq 'SKIPPED' }).Count)
    return , @($results.ToArray())
}

# Reloj del motor: la hora real, salvo que -Date traiga solo fecha (demos y pruebas), que usa ese dÃ­a a las 12:00 UTC
# para que los ejemplos generados sean reproducibles.
function Get-CeeClockNow {
    param([datetime]$Date)
    if ($Date.TimeOfDay.Ticks -eq 0) { return [datetime]::SpecifyKind($Date.Date.AddHours(12), [DateTimeKind]::Utc) }
    return [DateTime]::UtcNow
}

function Get-CeeDefaultCollectorsPath {
    return [IO.Path]::GetFullPath((Join-Path (Join-Path (Join-Path $script:CeeModuleRoot '..') '..') 'collectors'))
}

# Multi-cuenta: lista de cuentas (descubierta con AWS Organizations o escrita a mano) y assume-role a un rol de solo lectura.

function Resolve-CeeSettingPath {
    param($Settings, [string]$Name, [string]$BaseDir)
    if (-not $Settings -or -not $Settings.ContainsKey($Name) -or -not $Settings[$Name]) { return '' }
    $p = [string]$Settings[$Name]
    if ([IO.Path]::IsPathRooted($p)) { return $p }
    return (Join-Path $BaseDir $p)
}

# Lee settings.accountsFile (JSON: [{ "id": "111111111111", "name": "..." }]) que escribe Sync-EvidenceAccount.
function Get-CeeAccountList {
    param($Settings, [string]$BaseDir)
    $file = Resolve-CeeSettingPath -Settings $Settings -Name 'accountsFile' -BaseDir $BaseDir
    if (-not $file) { throw "Se pidió accounts = 'all' pero no hay settings.accountsFile." }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "No existe el archivo de cuentas '$file'. Ejecute Sync-EvidenceAccount." }
    $data = Read-CeeJson -Path $file
    $list = @($data)
    if ($data.PSObject.Properties['accounts']) { $list = @($data.accounts) }
    return @($list | Where-Object { $_ } | ForEach-Object { @{ id = [string]$_.id; name = [string]$_.name } })
}

# ---------------------------------------------------------------- assume-role

# Llamada de solo lectura a AWS Organizations desde el motor (descubrimiento de cuentas).
function Invoke-CeeOrganizationsListAccounts {
    param([string]$AwsProfile)
    if ($env:CEE_NO_AWS -eq '1') { throw 'Las llamadas a AWS están deshabilitadas (CEE_NO_AWS=1).' }
    if (-not (Get-Command aws -ErrorAction SilentlyContinue)) { throw "No se encontró la CLI 'aws' en el PATH." }
    $a = @('organizations', 'list-accounts', '--output', 'json', '--region', 'us-east-1')
    if ($AwsProfile) { $a += @('--profile', $AwsProfile) }
    $text = (& aws @a 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw ('aws organizations list-accounts falló: ' + $text) }
    return ($text | ConvertFrom-Json)
}

# sts assume-role hacia el rol de lectura de una cuenta. Devuelve las credenciales temporales.
function Invoke-CeeAssumeRole {
    param(
        [Parameter(Mandatory)][string]$AccountId, [Parameter(Mandatory)]$AssumeRole,
        [scriptblock]$BaseInvoker, [string]$Partition = 'aws'
    )
    $roleName = 'EvidenceReader'; if ($AssumeRole['roleName']) { $roleName = [string]$AssumeRole['roleName'] }
    $ext = ''
    if ($AssumeRole['externalIdEnv']) { $ext = [string][Environment]::GetEnvironmentVariable([string]$AssumeRole['externalIdEnv']) }
    elseif ($AssumeRole['externalId']) { $ext = [string]$AssumeRole['externalId'] }
    if (-not $ext) { throw 'Falta el ExternalId: defina settings.assumeRole.externalIdEnv (nombre de una variable de entorno) o externalId.' }
    $session = 'cee-evidence'; if ($AssumeRole['sessionName']) { $session = [string]$AssumeRole['sessionName'] }
    $dur = 3600; if ($AssumeRole['durationSeconds']) { $dur = [int]$AssumeRole['durationSeconds'] }
    $roleArn = ('arn:{0}:iam::{1}:role/{2}' -f $Partition, $AccountId, $roleName)
    $stsArgs = @{ 'role-arn' = $roleArn; 'role-session-name' = $session; 'external-id' = $ext; 'duration-seconds' = $dur }
    $prof = ''; if ($AssumeRole['awsProfile']) { $prof = [string]$AssumeRole['awsProfile'] }
    $resp = $null
    if ($BaseInvoker) {
        $resp = & $BaseInvoker -Service 'sts' -Operation 'assume-role' -Arguments $stsArgs -Region 'us-east-1' -AwsProfile $prof
    } else {
        if ($env:CEE_NO_AWS -eq '1') { throw 'Las llamadas a AWS están deshabilitadas (CEE_NO_AWS=1).' }
        if (-not (Get-Command aws -ErrorAction SilentlyContinue)) { throw "No se encontró la CLI 'aws' en el PATH." }
        $a = @('sts', 'assume-role', '--output', 'json', '--role-arn', $roleArn, '--role-session-name', $session, '--external-id', $ext, '--duration-seconds', [string]$dur)
        if ($prof) { $a += @('--profile', $prof) }
        $text = (& aws @a 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw ("No se pudo asumir el rol en la cuenta ${AccountId}: " + $text) }
        $resp = $text | ConvertFrom-Json
    }
    if (-not $resp -or -not $resp.Credentials) { throw "assume-role en la cuenta $AccountId no devolvió credenciales." }
    return $resp.Credentials
}

# Invocador de AWS atado a una cuenta: pone las credenciales temporales SOLO durante cada llamada y restaura el entorno.
function New-CeeAccountInvoker {
    param([Parameter(Mandatory)]$Credentials, [scriptblock]$BaseInvoker, [string]$CollectorsPath)
    $ak = [string]$Credentials.AccessKeyId; $sk = [string]$Credentials.SecretAccessKey; $tk = [string]$Credentials.SessionToken
    $base = $BaseInvoker; $common = Join-Path $CollectorsPath '_common.ps1'
    return {
        param($Service, $Operation, $Arguments, $Region, $AwsProfile)
        $names = 'AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_SESSION_TOKEN', 'AWS_PROFILE', 'AWS_DEFAULT_PROFILE'
        $saved = @{}; foreach ($n in $names) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
        try {
            [Environment]::SetEnvironmentVariable('AWS_ACCESS_KEY_ID', $ak)
            [Environment]::SetEnvironmentVariable('AWS_SECRET_ACCESS_KEY', $sk)
            [Environment]::SetEnvironmentVariable('AWS_SESSION_TOKEN', $tk)
            [Environment]::SetEnvironmentVariable('AWS_PROFILE', $null)
            [Environment]::SetEnvironmentVariable('AWS_DEFAULT_PROFILE', $null)
            if ($base) { return (& $base -Service $Service -Operation $Operation -Arguments $Arguments -Region $Region -AwsProfile '') }
            . $common
            return (Invoke-EvidenceAwsCli -Service $Service -Operation $Operation -Arguments $Arguments -Region $Region -AwsProfile '')
        } finally {
            foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
        }
    }.GetNewClosure()
}

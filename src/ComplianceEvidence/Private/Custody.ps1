# Cadena de custodia: manifiestos encadenados por SHA-256, sello de tiempo RFC 3161 (opcional) y copia a S3 con Object Lock (opcional).
#
# Cadena: cada manifiesto guarda el SHA-256 del manifiesto anterior de la misma raíz (chain.previousManifestSha256).
# Si alguien edita, borra o reordena un manifiesto, el eslabón siguiente deja de coincidir. El extremo de la cadena
# (state/chain.json) detecta que se hayan quitado los últimos. Para que un atacante con acceso a TODO el disco no pueda
# reescribir la cadena entera, ancle la cabeza fuera: sello de tiempo (TSA) o S3 Object Lock.

$script:CeeGenesisHash = ('0' * 64)

function Get-CeeChainPath { param($Paths) return (Join-Path $Paths.State 'chain.json') }

function Get-CeeChainHead {
    param($Paths)
    $p = Get-CeeChainPath -Paths $Paths
    if (Test-Path -LiteralPath $p) {
        try {
            $j = Read-CeeJson -Path $p
            return @{ Sequence = [int]$j.sequence; Sha256 = [string]$j.headManifestSha256; Folder = [string]$j.headFolder }
        } catch { }
    }
    return @{ Sequence = 0; Sha256 = $script:CeeGenesisHash; Folder = '' }
}

function Set-CeeChainHead {
    param($Paths, [int]$Sequence, [string]$Sha256, [string]$Folder)
    Write-CeeJson -Path (Get-CeeChainPath -Paths $Paths) -Object ([ordered]@{
            schemaVersion = 1; sequence = $Sequence; headManifestSha256 = $Sha256; headFolder = $Folder
            updatedUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        })
}

function Get-CeeCustodyDir {
    param($Paths, [string]$ControlId, [string]$FolderName)
    return (Join-Path (Join-Path (Join-Path $Paths.Root 'custody') $ControlId) $FolderName)
}

# ---------------------------------------------------------------- RFC 3161 (sello de tiempo)

function ConvertTo-CeeDerLength {
    param([int]$Length)
    if ($Length -lt 128) { return [byte[]]@($Length) }
    if ($Length -lt 256) { return [byte[]]@(0x81, $Length) }
    return [byte[]]@(0x82, [math]::Floor($Length / 256), ($Length % 256))
}

function New-CeeDer {
    param([byte]$Tag, [byte[]]$Content)
    $out = New-Object System.Collections.Generic.List[byte]
    $out.Add($Tag)
    $out.AddRange([byte[]](ConvertTo-CeeDerLength -Length $Content.Length))
    $out.AddRange($Content)
    return , $out.ToArray()
}

function ConvertFrom-CeeHex {
    param([string]$Hex)
    $b = New-Object byte[] ($Hex.Length / 2)
    for ($i = 0; $i -lt $b.Length; $i++) { $b[$i] = [Convert]::ToByte($Hex.Substring(2 * $i, 2), 16) }
    return , $b
}

# TimeStampReq (RFC 3161): version 1, messageImprint SHA-256, nonce, certReq TRUE.
function New-CeeTimestampRequest {
    param([Parameter(Mandatory)][string]$Sha256Hex, [byte[]]$Nonce)
    if ($Sha256Hex -notmatch '^[0-9a-fA-F]{64}$') { throw 'El hash debe ser SHA-256 en hexadecimal (64 caracteres).' }
    if (-not $Nonce) { $Nonce = New-Object byte[] 8; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($Nonce) }
    $Nonce[0] = [byte](($Nonce[0] -band 0x7F) -bor 0x10)      # positivo y sin ceros a la izquierda
    $oid = [byte[]](0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01)   # OID id-sha256 (NIST)
    $algId = New-CeeDer -Tag 0x30 -Content ([byte[]]($oid + [byte[]](0x05, 0x00)))
    $digest = New-CeeDer -Tag 0x04 -Content (ConvertFrom-CeeHex $Sha256Hex)
    $imprint = New-CeeDer -Tag 0x30 -Content ([byte[]]($algId + $digest))
    $version = [byte[]](0x02, 0x01, 0x01)
    $nonceDer = New-CeeDer -Tag 0x02 -Content $Nonce
    $certReq = [byte[]](0x01, 0x01, 0xFF)
    return , (New-CeeDer -Tag 0x30 -Content ([byte[]]($version + $imprint + $nonceDer + $certReq)))
}

# Lector DER mínimo: devuelve Tag, inicio y fin del contenido.
function Read-CeeDerHeader {
    param([byte[]]$Bytes, [int]$Offset)
    if ($Offset + 2 -gt $Bytes.Length) { throw 'DER truncado.' }
    $tag = $Bytes[$Offset]; $len = [int]$Bytes[$Offset + 1]; $pos = $Offset + 2
    if ($len -ge 0x80) {
        $n = $len -band 0x7F; $len = 0
        for ($i = 0; $i -lt $n; $i++) { $len = ($len * 256) + $Bytes[$pos]; $pos++ }
    }
    if ($pos + $len -gt $Bytes.Length) { throw 'DER truncado (longitud mayor que los datos).' }
    return @{ Tag = $tag; Start = $pos; End = ($pos + $len) }
}

# PKIStatus de un TimeStampResp: 0 granted, 1 grantedWithMods; el resto es rechazo.
function Get-CeeTimestampStatus {
    param([byte[]]$Response)
    $outer = Read-CeeDerHeader -Bytes $Response -Offset 0
    if ($outer.Tag -ne 0x30) { throw 'La respuesta de la TSA no es un TimeStampResp (DER SEQUENCE).' }
    $statusInfo = Read-CeeDerHeader -Bytes $Response -Offset $outer.Start
    if ($statusInfo.Tag -ne 0x30) { throw 'TimeStampResp sin PKIStatusInfo.' }
    $st = Read-CeeDerHeader -Bytes $Response -Offset $statusInfo.Start
    if ($st.Tag -ne 0x02) { throw 'PKIStatusInfo sin status.' }
    $v = 0; for ($i = $st.Start; $i -lt $st.End; $i++) { $v = ($v * 256) + $Response[$i] }
    return $v
}

function Invoke-CeeTsaHttp {
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][byte[]]$Body, [int]$TimeoutSeconds = 30)
    if ($env:CEE_NO_AWS -eq '1') { throw 'Las llamadas de red están deshabilitadas (CEE_NO_AWS=1).' }
    $r = Invoke-WebRequest -Uri $Url -Method Post -Body $Body -ContentType 'application/timestamp-query' -UseBasicParsing -TimeoutSec $TimeoutSeconds
    return , ([byte[]]$r.RawContentStream.ToArray())
}

# ---------------------------------------------------------------- S3 con Object Lock

# Única llamada de escritura del motor, y solo a su propio bucket de custodia: aws s3api put-object.
function Invoke-CeeAwsS3Api {
    param([Parameter(Mandatory)][string[]]$Arguments, [string]$Region, [string]$AwsProfile)
    if ($env:CEE_NO_AWS -eq '1') { throw 'Las llamadas a AWS están deshabilitadas (CEE_NO_AWS=1).' }
    if ($Arguments.Count -lt 2 -or $Arguments[0] -ne 's3api' -or $Arguments[1] -ne 'put-object') { throw 'Solo se permite: aws s3api put-object.' }
    if (-not (Get-Command aws -ErrorAction SilentlyContinue)) { throw "No se encontró la CLI 'aws' en el PATH." }
    $a = @($Arguments) + @('--output', 'json')
    if ($Region) { $a += @('--region', $Region) }
    if ($AwsProfile) { $a += @('--profile', $AwsProfile) }
    $text = (& aws @a 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw ('aws s3api put-object falló: ' + $text) }
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    return ($text | ConvertFrom-Json)
}

# Pasos opcionales tras sellar una evidencia. Un fallo aquí NO invalida la evidencia: queda en la bitácora como aviso.
function Get-CeeSettingBlock {
    param($Settings, [string]$Name)
    if ($Settings -and $Settings.ContainsKey($Name) -and $Settings[$Name] -is [System.Collections.IDictionary]) { return $Settings[$Name] }
    return @{}
}

function Invoke-CeeCustody {
    param($Paths, [string]$Folder, $Settings, [datetime]$Date, [string]$LogFile)
    $ts = Get-CeeSettingBlock -Settings $Settings -Name 'timestamp'
    if ($ts.ContainsKey('enabled') -and [bool]$ts['enabled']) {
        try {
            if (-not $ts['url']) { throw 'settings.timestamp.url está vacío.' }
            $r = New-EvidenceTimestamp -Folder $Folder -TsaUrl ([string]$ts['url'])
            Write-CeeLog -Path $LogFile -Message ('sello de tiempo RFC 3161 guardado: {0}' -f (Split-Path -Leaf (Split-Path -Parent $r.TokenPath)))
        } catch { Write-CeeLog -Path $LogFile -Level WARN -Message ('sello de tiempo no obtenido: ' + $_.Exception.Message) }
    }
    $s3 = Get-CeeSettingBlock -Settings $Settings -Name 's3Lock'
    if ($s3.ContainsKey('enabled') -and [bool]$s3['enabled']) {
        try {
            $p = @{ Folder = $Folder; Bucket = [string]$s3['bucket']; Date = $Date }
            if ($s3['prefix']) { $p['Prefix'] = [string]$s3['prefix'] }
            if ($s3['mode']) { $p['Mode'] = [string]$s3['mode'] }
            if ($s3['retentionDays']) { $p['RetentionDays'] = [int]$s3['retentionDays'] }
            if ($s3['region']) { $p['Region'] = [string]$s3['region'] }
            if ($s3['awsProfile']) { $p['AwsProfile'] = [string]$s3['awsProfile'] }
            if ($s3['kmsKeyId']) { $p['KmsKeyId'] = [string]$s3['kmsKeyId'] }
            $r = Publish-EvidenceToS3 @p
            Write-CeeLog -Path $LogFile -Message ('copia en S3 con Object Lock: {0} objeto(s) hasta {1}' -f $r.Objects, $r.RetainUntilUtc)
        } catch { Write-CeeLog -Path $LogFile -Level WARN -Message ('copia a S3 no realizada: ' + $_.Exception.Message) }
    }
}

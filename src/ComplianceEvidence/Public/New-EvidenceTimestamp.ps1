function New-EvidenceTimestamp {
    <#
    .SYNOPSIS
        Pide a una TSA un sello de tiempo RFC 3161 del manifiesto de una evidencia (OPCIONAL, deshabilitado por defecto en el motor).
    .DESCRIPTION
        Calcula el SHA-256 de manifest.json, arma un TimeStampReq (DER) y lo envía por HTTP a la TSA indicada
        (application/timestamp-query). Si la TSA concede el sello (PKIStatus 0 o 1) guarda la respuesta como
        <Root>/custody/<control>/<carpeta>/manifest.tsr, fuera de la carpeta sellada (no altera los hashes).
        Como los manifiestos están encadenados, sellar el último sella todo lo anterior.
        El motor lo llama solo si settings.timestamp.enabled = true. La URL de la TSA es configurable
        (settings.timestamp.url); no hay ninguna por defecto.
        Verificación criptográfica del sello (firma de la TSA): openssl ts -verify -data manifest.json -in manifest.tsr -CAfile <ca-de-la-tsa>.pem
    .PARAMETER Folder
        Carpeta de evidencia (la que contiene manifest.json).
    .PARAMETER TsaUrl
        URL de la TSA (por ejemplo https://tsa.example.com/tsr).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Folder,
        [Parameter(Mandatory)][string]$TsaUrl,
        [int]$TimeoutSeconds = 30
    )
    $Folder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Folder)
    $man = Join-Path $Folder 'manifest.json'
    if (-not (Test-Path -LiteralPath $man -PathType Leaf)) { throw "No hay manifest.json en '$Folder'." }
    if ($TsaUrl -notmatch '^https?://') { throw "TsaUrl debe ser una URL http(s): '$TsaUrl'." }
    $hash = Get-CeeSha256 -Path $man
    $req = New-CeeTimestampRequest -Sha256Hex $hash
    $resp = Invoke-CeeTsaHttp -Url $TsaUrl -Body $req -TimeoutSeconds $TimeoutSeconds
    $status = Get-CeeTimestampStatus -Response $resp
    if ($status -notin @(0, 1)) { throw "La TSA rechazó la solicitud (PKIStatus $status)." }

    $controlDir = Split-Path -Parent $Folder
    $paths = Get-CeePaths -Root (Split-Path -Parent (Split-Path -Parent $controlDir))
    $dir = Get-CeeCustodyDir -Paths $paths -ControlId (Split-Path -Leaf $controlDir) -FolderName (Split-Path -Leaf $Folder)
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $tsr = Join-Path $dir 'manifest.tsr'
    [IO.File]::WriteAllBytes($tsr, $resp)
    return [pscustomobject]@{
        PSTypeName     = 'ComplianceEvidence.Timestamp'
        Folder         = $Folder
        ManifestSha256 = $hash
        TsaUrl         = $TsaUrl
        PkiStatus      = $status
        TokenPath      = $tsr
        Bytes          = $resp.Length
    }
}

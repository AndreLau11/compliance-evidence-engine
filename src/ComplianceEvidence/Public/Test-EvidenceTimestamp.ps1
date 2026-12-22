function Test-EvidenceTimestamp {
    <#
    .SYNOPSIS
        Revisión local del sello de tiempo de una evidencia: el token es de ESTE manifiesto y la TSA lo concedió.
    .DESCRIPTION
        Comprueba que existe custody/.../manifest.tsr, que la respuesta es un TimeStampResp concedido y que el
        SHA-256 actual de manifest.json aparece dentro del token (TSTInfo.messageImprint). Extrae la hora (genTime).
        NO valida la firma de la TSA ni su cadena de certificados: para eso use
        openssl ts -verify -data manifest.json -in manifest.tsr -CAfile <ca>.pem
    .OUTPUTS
        Status: Valid | HashMismatch | NoToken | BadResponse
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Folder)
    $Folder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Folder)
    $controlDir = Split-Path -Parent $Folder
    $paths = Get-CeePaths -Root (Split-Path -Parent (Split-Path -Parent $controlDir))
    $tsr = Join-Path (Get-CeeCustodyDir -Paths $paths -ControlId (Split-Path -Leaf $controlDir) -FolderName (Split-Path -Leaf $Folder)) 'manifest.tsr'
    $res = [ordered]@{ Folder = $Folder; Status = 'NoToken'; GenTime = ''; TokenPath = $tsr; Detail = '' }
    if (-not (Test-Path -LiteralPath $tsr)) { return [pscustomobject]$res }
    try {
        $bytes = [IO.File]::ReadAllBytes($tsr)
        $st = Get-CeeTimestampStatus -Response $bytes
        if ($st -notin @(0, 1)) { $res.Status = 'BadResponse'; $res.Detail = "PKIStatus $st"; return [pscustomobject]$res }
        $hashBytes = ConvertFrom-CeeHex (Get-CeeSha256 -Path (Join-Path $Folder 'manifest.json'))
        $found = $false
        for ($i = 0; $i -le $bytes.Length - 32; $i++) {
            if ($bytes[$i] -ne $hashBytes[0]) { continue }
            $ok = $true; for ($j = 1; $j -lt 32; $j++) { if ($bytes[$i + $j] -ne $hashBytes[$j]) { $ok = $false; break } }
            if ($ok) { $found = $true; break }
        }
        $text = [Text.Encoding]::ASCII.GetString($bytes)
        $m = [regex]::Match($text, '\d{14}(\.\d+)?Z')
        if ($m.Success) { $res.GenTime = $m.Value }
        if ($found) { $res.Status = 'Valid'; $res.Detail = 'el hash del manifiesto está en el token; verifique la firma con openssl ts -verify' }
        else { $res.Status = 'HashMismatch'; $res.Detail = 'el token no corresponde al manifiesto actual' }
    } catch { $res.Status = 'BadResponse'; $res.Detail = $_.Exception.Message }
    return [pscustomobject]$res
}

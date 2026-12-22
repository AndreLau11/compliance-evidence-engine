function Publish-EvidenceToS3 {
    <#
    .SYNOPSIS
        Copia una evidencia sellada a un bucket de S3 con Object Lock (OPCIONAL, deshabilitado por defecto en el motor).
    .DESCRIPTION
        Para cada archivo de la carpeta (incluido manifest.json) genera una llamada
            aws s3api put-object --bucket B --key <prefijo>/<control>/<carpeta>/<archivo> --body <archivo>
                 --checksum-sha256 <base64> --object-lock-mode COMPLIANCE|GOVERNANCE --object-lock-retain-until-date <fecha>
        S3 verifica el checksum al recibir y, con Object Lock, nadie (ni el dueño de la cuenta en modo COMPLIANCE)
        puede borrar ni sobrescribir el objeto hasta la fecha de retención. Es la única operación de escritura que
        el motor sabe hacer, y solo hacia su bucket de custodia; los recolectores siguen siendo de solo lectura.
        El bucket debe tener Object Lock habilitado al crearse (y versionado). El motor NO crea el bucket.
        Guarda un recibo con los VersionId en <Root>/custody/<control>/<carpeta>/s3-receipt.json.
        -DryRun muestra los comandos sin ejecutar nada.
    .PARAMETER S3Invoker
        Scriptblock { param($Arguments) } que reemplaza la llamada a la CLI (pruebas). Devuelve el JSON de put-object.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Folder,
        [Parameter(Mandatory)][string]$Bucket,
        [string]$Prefix = 'evidence',
        [ValidateSet('COMPLIANCE', 'GOVERNANCE')][string]$Mode = 'COMPLIANCE',
        [ValidateRange(1, 36500)][int]$RetentionDays = 2555,
        [string]$Region,
        [string]$AwsProfile,
        [string]$KmsKeyId,
        [datetime]$Date = (Get-Date),
        [scriptblock]$S3Invoker,
        [switch]$DryRun
    )
    $Folder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Folder)
    if (-not (Test-Path -LiteralPath (Join-Path $Folder 'manifest.json'))) { throw "No hay manifest.json en '$Folder'." }
    if ($Bucket -notmatch '^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$') { throw "Nombre de bucket inválido: '$Bucket'." }
    $controlDir = Split-Path -Parent $Folder
    $controlId = Split-Path -Leaf $controlDir
    $folderName = Split-Path -Leaf $Folder
    $paths = Get-CeePaths -Root (Split-Path -Parent (Split-Path -Parent $controlDir))
    $retainUntil = (Get-CeeClockNow -Date $Date).AddDays($RetentionDays).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $prefixClean = $Prefix.Trim('/')

    $uploads = New-Object System.Collections.ArrayList
    $files = @(Get-ChildItem -LiteralPath $Folder -Recurse -File | Sort-Object FullName)
    foreach ($f in $files) {
        $rel = Get-CeeRelativePath -Base $Folder -Path $f.FullName
        $key = ('{0}/{1}/{2}/{3}' -f $prefixClean, $controlId, $folderName, $rel).TrimStart('/')
        $b64 = [Convert]::ToBase64String((ConvertFrom-CeeHex (Get-CeeSha256 -Path $f.FullName)))
        $cliArgs = @('s3api', 'put-object', '--bucket', $Bucket, '--key', $key, '--body', $f.FullName,
            '--checksum-sha256', $b64, '--object-lock-mode', $Mode, '--object-lock-retain-until-date', $retainUntil)
        if ($KmsKeyId) { $cliArgs += @('--server-side-encryption', 'aws:kms', '--ssekms-key-id', $KmsKeyId) } else { $cliArgs += @('--server-side-encryption', 'AES256') }
        [void]$uploads.Add([pscustomobject]@{ Key = $key; File = $rel; Arguments = $cliArgs; Command = ('aws ' + ($cliArgs -join ' ')) })
    }
    if ($DryRun) { return @($uploads.ToArray()) }

    $receipts = New-Object System.Collections.ArrayList
    foreach ($u in $uploads) {
        $resp = $null
        if ($S3Invoker) { $resp = & $S3Invoker $u.Arguments } else { $resp = Invoke-CeeAwsS3Api -Arguments $u.Arguments -Region $Region -AwsProfile $AwsProfile }
        $ver = ''; $etag = ''
        if ($resp) {
            if ($resp.PSObject.Properties['VersionId']) { $ver = [string]$resp.VersionId }
            if ($resp.PSObject.Properties['ETag']) { $etag = [string]$resp.ETag }
        }
        [void]$receipts.Add([ordered]@{ key = $u.Key; versionId = $ver; etag = $etag })
    }
    $dir = Get-CeeCustodyDir -Paths $paths -ControlId $controlId -FolderName $folderName
    Write-CeeJson -Path (Join-Path $dir 's3-receipt.json') -Object ([ordered]@{
            schemaVersion = 1; bucket = $Bucket; mode = $Mode; retainUntilUtc = $retainUntil
            uploadedUtc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'); objects = @($receipts.ToArray())
        })
    return [pscustomobject]@{ PSTypeName = 'ComplianceEvidence.S3Receipt'; Bucket = $Bucket; Mode = $Mode; RetainUntilUtc = $retainUntil; Objects = $receipts.Count; Receipt = (Join-Path $dir 's3-receipt.json') }
}

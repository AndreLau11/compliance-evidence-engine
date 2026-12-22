function New-EvidencePackage {
    <#
    .SYNOPSIS
        Paquete para el auditor con un clic: un zip por periodo con índice, manifiestos, veredictos y mapeo.
    .DESCRIPTION
        Arma <OutDir>/evidence-package-<periodo>.zip con:
          report.html / report.md      índice y reporte (veredictos, eficacia, vigencia, marcos, cambios, excepciones, cadena),
                                       con enlaces a cada manifiesto
          evidence/<control>/<fecha>/  los archivos de cada evidencia del periodo, con su manifest.json
          verdicts.csv                 veredicto por evidencia (guardado y re-evaluado al corte)
          framework-coverage.csv       cobertura por marco y por referencia
          chain.csv                    eslabones de la cadena: secuencia, control, SHA-256 del manifiesto y del anterior
          custody/                     sellos RFC 3161 y recibos de S3 Object Lock, si existen
          LEEME-auditor.md             cómo verificar el paquete por su cuenta (sin esta herramienta)
          package-manifest.json        SHA-256 de todos los archivos del paquete
        Además escribe <zip>.sha256 con el hash del zip. No modifica la evidencia original: solo copia.
    .PARAMETER Period
        2026-Q4, 2026-10 o 2026 (o use -From y -To).
    .PARAMETER NoZip
        Deja la carpeta armada sin comprimir (útil para revisarla).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$CalendarPath,
        [string]$Root = './cee-data',
        [Parameter(Mandatory)][string]$OutDir,
        [string]$Period,
        [datetime]$From,
        [datetime]$To,
        [datetime]$Date = (Get-Date),
        [string]$ExceptionsPath,
        [switch]$NoZip
    )
    if ($Period) { $p = Resolve-CeePeriod -Period $Period; $From = $p.From; $To = $p.To; $label = $p.Label }
    elseif ($PSBoundParameters.ContainsKey('From') -and $PSBoundParameters.ContainsKey('To')) { $label = '{0}_{1}' -f $From.ToString('yyyyMMdd'), $To.ToString('yyyyMMdd') }
    else { throw 'Indique -Period (2026-Q4, 2026-10, 2026) o -From y -To.' }
    $paths = Get-CeePaths -Root $Root
    $OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $stage = Join-Path $OutDir ('evidence-package-' + $label)
    if (Test-Path -LiteralPath $stage) {
        # Solo se regenera una carpeta que este mismo comando creo (lleva su marca).
        if (-not (Test-Path -LiteralPath (Join-Path $stage 'package-manifest.json'))) { throw "'$stage' existe y no es un paquete de este motor; elija otro -OutDir." }
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $stage | Out-Null

    $entries = @(Get-CeeEvidenceEntries -Paths $paths -From $From -To $To)
    foreach ($e in $entries) {
        $dst = Join-Path (Join-Path (Join-Path $stage 'evidence') $e.ControlId) $e.FolderName
        New-Item -ItemType Directory -Force -Path $dst | Out-Null
        Copy-Item -Path (Join-Path $e.Folder '*') -Destination $dst -Recurse -Force
        $cust = Get-CeeCustodyDir -Paths $paths -ControlId $e.ControlId -FolderName $e.FolderName
        if (Test-Path -LiteralPath $cust) {
            $cdst = Join-Path (Join-Path (Join-Path $stage 'custody') $e.ControlId) $e.FolderName
            New-Item -ItemType Directory -Force -Path $cdst | Out-Null
            Copy-Item -Path (Join-Path $cust '*') -Destination $cdst -Recurse -Force
        }
    }

    $rep = New-EvidenceReport -CalendarPath $CalendarPath -Root $Root -Date $Date -From $From -To $To -OutDir $stage -ExceptionsPath $ExceptionsPath
    $data = $rep.Data
    $ci = [Globalization.CultureInfo]::InvariantCulture

    # CSV: veredictos, cobertura, cadena
    $vrows = foreach ($v in @($data.Period)) {
        $e = $entries | Where-Object { $_.ControlId -eq $v.ControlId -and $_.Date.ToString('yyyy-MM-dd') -eq $v.Date } | Select-Object -First 1
        [pscustomobject]@{ ControlId = $v.ControlId; Date = $v.Date; Result = $v.Result; StoredVerdict = $v.StoredStatus; Verdict = $v.Status; FindingsNet = $v.FindingsNet; FindingsExcepted = $v.FindingsExcepted; FailedRules = (@($v.Failed) -join '; '); Folder = $(if ($e) { 'evidence/{0}/{1}' -f $e.ControlId, $e.FolderName } else { '' }) }
    }
    Write-CeeCsv -Path (Join-Path $stage 'verdicts.csv') -Rows @($vrows) -Columns @('ControlId', 'Date', 'Result', 'StoredVerdict', 'Verdict', 'FindingsNet', 'FindingsExcepted', 'FailedRules', 'Folder')
    $crows = foreach ($c in @($data.Coverage)) { foreach ($d in @($c.Detail)) { [pscustomobject]@{ Framework = $c.Framework; RefId = $d.RefId; Title = $d.Title; Status = $d.Status; Controls = $d.Controls } } }
    Write-CeeCsv -Path (Join-Path $stage 'framework-coverage.csv') -Rows @($crows) -Columns @('Framework', 'RefId', 'Title', 'Status', 'Controls')
    $lrows = foreach ($e in $entries) {
        $m = $e.Manifest
        if ($m.PSObject.Properties['chain'] -and $m.chain) {
            [pscustomobject]@{ Sequence = [int]$m.chain.sequence; ControlId = $e.ControlId; Folder = ('evidence/{0}/{1}' -f $e.ControlId, $e.FolderName); ManifestSha256 = (Get-CeeSha256 -Path $e.ManifestPath); PreviousManifestSha256 = [string]$m.chain.previousManifestSha256 }
        }
    }
    Write-CeeCsv -Path (Join-Path $stage 'chain.csv') -Rows @($lrows | Sort-Object Sequence) -Columns @('Sequence', 'ControlId', 'Folder', 'ManifestSha256', 'PreviousManifestSha256')

    $readme = @(
        '# Paquete de evidencias para el auditor'
        ''
        ('Periodo: **{0}** ({1} a {2}). Generado con compliance-evidence-engine.' -f $label, $From.ToString('yyyy-MM-dd'), $To.ToString('yyyy-MM-dd'))
        ''
        '## Qué contiene'
        ''
        '- `report.html` / `report.md`: índice y reporte. Empiece por aquí.'
        '- `evidence/<control>/<fecha>/`: los archivos de cada evidencia y su `manifest.json` (hash SHA-256 de cada archivo, hora, versión del recolector, veredicto y vigencia).'
        '- `verdicts.csv`, `framework-coverage.csv`, `chain.csv`: los mismos datos del reporte en formato de hoja de cálculo.'
        '- `custody/`: sellos de tiempo RFC 3161 y recibos de la copia en S3 Object Lock, si se usaron.'
        '- `package-manifest.json`: SHA-256 de cada archivo de este paquete.'
        ''
        '## Cómo verificarlo sin la herramienta'
        ''
        '1. El hash del zip debe coincidir con el del archivo `.sha256` que lo acompaña (y con el que le comunicó el emisor por otro canal).'
        '2. Para cualquier archivo de evidencia: `sha256sum <archivo>` (Linux/macOS) o `Get-FileHash <archivo> -Algorithm SHA256` (Windows) debe dar el valor del `manifest.json` de su carpeta.'
        '3. Cadena: el campo `chain.previousManifestSha256` de cada manifiesto es el SHA-256 del manifiesto anterior (ver `chain.csv`). Si alguien editó o quitó un manifiesto, el eslabón siguiente deja de coincidir.'
        '4. Sellos de tiempo: `openssl ts -verify -data manifest.json -in manifest.tsr -CAfile <ca-de-la-tsa>.pem`.'
        ''
        '## Límites'
        ''
        '- El veredicto aplica las reglas del calendario y las excepciones vigentes **a la fecha de corte** del reporte; cada excepción tiene aprobador y vencimiento (ver el reporte).'
        '- El mapeo a ISO 27001, SOC 2, NIST CSF y CIS es referencial; el catálogo es un subconjunto automatizable de cada marco.'
        '- Una evidencia de AWS dice cómo estaba la cuenta en el momento de la corrida, no antes ni después.'
    ) -join "`n"
    Write-CeeText -Path (Join-Path $stage 'LEEME-auditor.md') -Text $readme

    $files = @(Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName)
    $listed = foreach ($f in $files) { [ordered]@{ path = (Get-CeeRelativePath -Base $stage -Path $f.FullName); bytes = $f.Length; sha256 = (Get-CeeSha256 -Path $f.FullName) } }
    Write-CeeJson -Path (Join-Path $stage 'package-manifest.json') -Object ([ordered]@{
            schemaVersion = 1; period = $label; from = $From.ToString('yyyy-MM-dd'); to = $To.ToString('yyyy-MM-dd'); cutoff = $Date.ToString('yyyy-MM-dd')
            chainStatus = $data.Chain.Status; chainHead = $data.Chain.Head; evidenceFolders = $entries.Count; files = @($listed)
        })

    $zip = ''; $zipHash = ''
    if (-not $NoZip) {
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $zip = Join-Path $OutDir ('evidence-package-' + $label + '.zip')
        if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
        # Se arma entrada por entrada para que los nombres lleven "/" (CreateFromDirectory en Windows PowerShell 5.1 escribe "\").
        $archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($f in @(Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName)) {
                [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $f.FullName, (Get-CeeRelativePath -Base $stage -Path $f.FullName), [IO.Compression.CompressionLevel]::Optimal)
            }
        } finally { $archive.Dispose() }
        $zipHash = Get-CeeSha256 -Path $zip
        Write-CeeText -Path ($zip + '.sha256') -Text ('{0}  {1}' -f $zipHash, (Split-Path -Leaf $zip))
        Remove-Item -LiteralPath $stage -Recurse -Force      # carpeta temporal de este mismo comando
    }
    return [pscustomobject]@{
        PSTypeName = 'ComplianceEvidence.Package'
        Period     = $label
        ZipPath    = $zip
        Sha256     = $zipHash
        Folder     = $(if ($NoZip) { $stage } else { '' })
        Evidence   = $entries.Count
        Files      = $files.Count + 1
        Chain      = $data.Chain.Status
    }
}

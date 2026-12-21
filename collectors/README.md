# Recolectores (plugins)

Un recolector es **un script `.ps1` en esta carpeta** cuyo nombre (sin extensión) es el valor `collector` de un control en el calendario. El motor lo ejecuta, **sella todo lo que escriba en `OutputDirectory`** (SHA-256 de cada archivo + manifiesto) y registra el resultado. El recolector no calcula hashes ni manifiestos: solo produce archivos.

## Contrato

```powershell
[CmdletBinding()]
param(
    [hashtable]$Parameters = @{},   # el bloque "parameters" del control, tal cual
    [string]$OutputDirectory,       # carpeta vacía donde escribir la evidencia
    [datetime]$Now = (Get-Date),    # "hoy" (el motor lo fija; úsalo en vez de Get-Date)
    [scriptblock]$AwsInvoker,       # capa AWS inyectable (ver abajo); $null = AWS CLI
    [switch]$Describe               # devuelve metadatos y sale, sin llamar a nada
)
$ErrorActionPreference = 'Stop'     # cualquier error = control FAILED (y se reintenta)

if ($Describe) {
    return [pscustomobject]@{
        Name = 'mi-recolector'; Version = '1.0.0'
        Description = 'Qué evidencia produce.'
        RequiredPermissions = @('servicio:Accion')   # documentación para el rol de solo lectura
    }
}

. (Join-Path $PSScriptRoot '_common.ps1')            # helpers: parámetros, fechas, AWS, CSV
# ... leer, calcular, escribir archivos en $OutputDirectory ...

[pscustomobject]@{ Summary = 'una línea legible'; Findings = 3 }   # Findings es opcional
```

Reglas:

1. **Solo lectura.** Las operaciones AWS deben empezar por `describe-`, `list-` o `get-` (la única excepción es `generate-credential-report`). `Invoke-CollectorAws` rechaza el resto, y un test escanea los recolectores en busca de verbos de escritura.
2. **Lanza una excepción si no pudo obtener los datos.** Un recolector que "termina bien" con datos incompletos es peor que uno que falla: el motor deja el manifiesto en `FAILED`, el estado queda pendiente y `Invoke-EvidenceRetry` lo repite.
3. **Sin archivos, es un fallo.** Si el recolector no produce ningún archivo, el motor marca el control como `FAILED`.
4. **Devuelve un único objeto** con `Summary` (y opcionalmente `Findings`, un entero con los hallazgos). Cualquier otra salida del pipeline se ignora.
5. **Solo ASCII** en el código (Windows PowerShell 5.1 lee los `.ps1` sin BOM como ANSI).

## La capa AWS inyectable

Los recolectores llaman a `Invoke-CollectorAws -Invoker $AwsInvoker -Service ... -Operation ... -Arguments ... -Region ... -AwsProfile ...`.

- Sin `-AwsInvoker`, usa **AWS CLI** (`aws <servicio> <operación> --output json`).
- Con `-AwsInvoker`, llama a tu scriptblock con los mismos parámetros nombrados. Debe devolver la respuesta con la **forma del JSON de la CLI** (propiedades en PascalCase). Así puedes: simular AWS en tests y demos, o envolver **AWS Tools for PowerShell** (p. ej. `Get-BKPProtectedResourceList`) sin tocar el recolector.
- Con la variable de entorno `CEE_NO_AWS=1` la capa por defecto se niega a ejecutarse (los tests la ponen).

```powershell
$fake = { param($Service, $Operation, $Arguments, $Region, $AwsProfile)
    if ("$Service/$Operation" -eq 'ec2/describe-key-pairs') { return '{ "KeyPairs": [] }' | ConvertFrom-Json }
    throw "sin respuesta simulada para $Service/$Operation"
}
Invoke-EvidenceRun -CalendarPath .\controls.example.json -AwsInvoker $fake -ControlId CTRL-003
```

## Los tres recolectores incluidos

| Recolector | Qué lee | Parámetros (por defecto) | Archivos |
|---|---|---|---|
| `iam-unused-credentials` | Reporte de credenciales de IAM | `maxAgeDays` (90), `includeRoot` (false) | `iam-unused-credentials.csv`, `credential-report.raw.csv`, `summary.md` |
| `backup-verification` | AWS Backup: último punto de recuperación por recurso y trabajos fallidos del mes | `maxAgeHours` (48), `month` (`current`/`previous`/`yyyy-MM`) | `backup-last-recovery-points.csv`, `backup-failed-jobs.csv`, `summary.md` |
| `ec2-keypairs-inventory` | Key pairs EC2, edad y si alguna instancia los usa | `regions` (`["us-east-1"]`), `maxAgeDays` (365) | `ec2-keypairs.csv`, `summary.md` |

Todos aceptan además `region` y `awsProfile` (perfil de la CLI).

## Recolector de la revisión de accesos

| Recolector | Qué lee | Parámetros (por defecto) | Archivos |
|---|---|---|---|
| `access-review-aws-iam` | Reporte de credenciales de IAM, políticas adjuntas y etiquetas de cada usuario, y `get-account-summary` | `accountName` (`aws-account`), `privilegedPolicies` (`["AdministratorAccess"]`), `ownerTagKey` (`owner`) | `cloud-iam-users.csv`, `root-summary.csv`, `summary.md` |

No es un control más del calendario: produce las entradas `cloud` y `root` del módulo de **revisión trimestral de accesos** (ver el README principal). Se puede correr con `Start-AccessReview -CollectAws -InputPath <carpeta>` o como cualquier recolector. Solo lee (`iam:Generate/GetCredentialReport`, `ListAttachedUserPolicies`, `ListUserTags`, `GetAccountSummary`) y solo evalúa las políticas adjuntas directo al usuario.

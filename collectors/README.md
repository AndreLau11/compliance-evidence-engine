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

[pscustomobject]@{
    Summary      = 'una línea legible'
    Findings     = 1                                   # cuántos hallazgos
    FindingItems = @([pscustomobject]@{ Resource = 'bob'; Finding = 'console-password-unused'; Severity = 'high'; Detail = 'sin uso hace 210 días' })
    Metrics      = @{ coveragePct = 83.3; usersReviewed = 6 }   # números que usan las reglas del veredicto
}
```

Reglas:

1. **Solo lectura.** Las operaciones AWS deben empezar por `describe-`, `list-` o `get-` (la única excepción es `generate-credential-report`). `Invoke-CollectorAws` rechaza el resto, y un test escanea los recolectores en busca de verbos de escritura.
2. **Lanza una excepción si no pudo obtener los datos.** Un recolector que "termina bien" con datos incompletos es peor que uno que falla: el motor deja el manifiesto en `FAILED`, el estado queda pendiente y `Invoke-EvidenceRetry` lo repite.
3. **Sin archivos, es un fallo.** Si el recolector no produce ningún archivo, el motor marca el control como `FAILED`.
4. **Devuelve un único objeto** con `Summary` y, para que el motor pueda dar un **veredicto**, `FindingItems` y `Metrics` (ver abajo). `Findings` (entero) es opcional. Cualquier otra salida del pipeline se ignora.
5. **Clave estable.** `Resource` + `Finding` identifican un hallazgo entre corridas (el texto que cambia, como los días, va en `Detail`): de ahí salen las excepciones y el diff.
6. **Declara los permisos** en `RequiredPermissions`: la prueba `tests/Deploy.Tests.ps1` exige que la plantilla del rol (`deploy/evidence-reader-role.yaml`) sea exactamente la unión de todos los recolectores.
7. **Acentos**: si el script lleva caracteres no ASCII, debe tener BOM UTF-8 (`scripts/Add-Bom.ps1`; Windows PowerShell 5.1 lee los `.ps1` sin BOM como ANSI).

## Lo que devuelve (y para qué sirve)

| Campo | Para qué |
|---|---|
| `Summary` | Una línea legible (sale en el manifiesto y los reportes). |
| `Findings` | Cuántos hallazgos. |
| `FindingItems` | Lista de `{ Resource; Finding; Severity; Detail }`. `Severity`: `critical`, `high`, `medium`, `low`, `info`. El motor la guarda como `findings.json` (sellado) y sobre ella evalúa reglas, excepciones y diff. |
| `Metrics` | Hashtable con números. `coveragePct` (0-100) la usa la regla `minCoveragePct`; cualquier otra se usa con `maxMetric` / `minMetric`. |

Si un recolector antiguo solo devuelve `Findings`, el motor genera hallazgos genéricos para que igual haya veredicto.

**Para empezar:** copia [`templates/collector-template.ps1`](templates/collector-template.ps1) (ya funciona: revisa MFA y llaves de la cuenta raíz). `tests/Collectors.Contract.Tests.ps1` aplica el contrato a todo recolector nuevo.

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

## Los recolectores incluidos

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

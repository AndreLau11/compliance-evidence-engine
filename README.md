<div align="center">

# 🗂️ compliance-evidence-engine

**Las evidencias de cumplimiento se recolectan solas, se sellan con SHA-256 y avisan cuando algo vence.**

Un motor en PowerShell que, según un calendario de controles (ISO 27001 / SOC 2), recolecta la evidencia de **solo lectura**, la guarda con un manifiesto de hashes, la indexa, reintenta lo que falló y te dice qué está vencido, qué toca hoy y qué viene.

![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?logo=powershell&logoColor=white)
![Pester](https://img.shields.io/badge/tests-Pester%205%20%C2%B7%20offline-2ea44f)
[![tests](https://github.com/AndreLau11/compliance-evidence-engine/actions/workflows/tests.yml/badge.svg)](https://github.com/AndreLau11/compliance-evidence-engine/actions/workflows/tests.yml)
![ISO 27001](https://img.shields.io/badge/ISO%2027001-evidencias%20de%20controles-0b5ed7)
![Solo lectura](https://img.shields.io/badge/AWS-solo%20lectura-2ea44f)

[Qué hace](#-qué-hace-en-30-segundos) · [Piezas](#-qué-hace-cada-pieza) · [Ejemplo](#-así-se-ve) · [Inicio rápido](#-inicio-rápido) · [Configuración](#%EF%B8%8F-configuración) · [Cómo funciona](#-cómo-funciona) · [Permisos](#-permisos-iam-mínimos) · [Decisiones](#-decisiones-de-diseño) · [FAQ](#-faq)

</div>

---

> 🇬🇧 **TL;DR (English):** A PowerShell module (5.1 and 7+) that runs a *calendar of compliance controls* (ISO 27001:2022 Annex A / SOC 2 style). Each control has a read-only **collector plugin** (three AWS examples included: unused IAM credentials, AWS Backup verification, EC2 key-pair inventory). The engine stores the output per control and date, seals every file with **SHA-256** in a manifest, takes a **run lock** (a concurrent run is recorded as `LOCKED`, never lost), **retries** failures daily, builds a Markdown/HTML/JSON **index**, reports **overdue / due today / upcoming**, and notifies through a pluggable provider (file, SMTP, Outlook). It can derive Windows Task Scheduler tasks from the calendar (`-WhatIf` supported). Everything is tested offline with Pester 5 (a fake AWS layer; the scheduler and mail providers are mocked). Run `./examples/Invoke-Demo.ps1` to see it work with no AWS account.

## 🧭 Qué hace, en 30 segundos

Un auditor te pide "demuéstrame que cada mes revisas las credenciales sin uso, que los respaldos funcionan y que rotas las llaves". Sin automatizar, eso son capturas de pantalla, correos y carpetas que alguien tiene que acordarse de llenar. Este motor hace esa ronda por ti:

1. **Lee un calendario** (`controls.json`): cada control dice cuándo toca (diario, semanal, mensual, trimestral o anual), qué recolector usa y quién es el responsable.
2. **Cada día corre lo que toca hoy.** Cada recolector consulta AWS **solo en lectura** y escribe sus archivos (CSV, Markdown…) en `evidence/<control>/<fecha>/`.
3. **Sella la evidencia.** El motor calcula el SHA-256 de cada archivo y escribe un `manifest.json` con la hora, la versión del recolector y el resultado. Si alguien edita un archivo después, `Test-EvidenceIntegrity` lo detecta.
4. **No pierde nada.** Si ya hay otra corrida en curso, la que llega **no se descarta**: queda anotada como `LOCKED` y se repite. Si un control falla (permiso, sesión vencida), se reintenta cada día hasta que sale bien.
5. **Te dice cómo vas.** `Get-EvidenceStatus` separa lo **vencido**, lo que **toca hoy**, lo **próximo** y lo **al día**, como objetos o como una nota Markdown para tu tablero.
6. **Avisa** por archivo, SMTP u Outlook (en Outlook deja un *borrador* por defecto), y **genera un índice** con el estado y los hashes de todo.

Todo es **solo lectura**: ningún recolector crea, cambia ni borra nada en AWS.

## 😩 → 😌 Antes y después

| Sin esta herramienta | Con `compliance-evidence-engine` |
|---|---|
| Capturas de pantalla y carpetas llenadas a mano cuando alguien se acuerda. | El calendario dispara cada control en su fecha y deja la evidencia en una carpeta por control y día. |
| "¿Esta evidencia es la original o alguien la tocó?" | Cada archivo tiene su SHA-256 en un manifiesto; un solo byte distinto se detecta. |
| Dos tareas que coinciden y una se pierde sin que nadie lo note. | Un candado por corrida; la que llega tarde queda `LOCKED` y se recupera sola. |
| Una sesión vencida o un permiso faltante arruina el mes y se descubre en la auditoría. | El control queda `FAILED` con su error, se reintenta cada día y aparece como vencido en el estado. |
| El estado de los controles vive en la cabeza de alguien. | Una nota con vencidas / hoy / próximas / al día, lista para pegar en un tablero. |
| Programar todo en el Programador de tareas, a mano, y olvidar un control nuevo. | `Install-EvidenceSchedule` deriva las tareas del calendario (y `-WhatIf` te muestra el plan sin tocar nada). |

## 🧩 Qué hace cada pieza

| Pieza | Qué hace |
|---|---|
| `Get-EvidenceCalendar` | Lee y **valida** el calendario (ids únicos, frecuencias, días, nombres de recolector seguros). Acepta `diaria/semanal/mensual/trimestral/anual` o `daily/weekly/monthly/quarterly/annual`. |
| `Get-EvidenceDueControls` | Qué controles tocan en una fecha (maneja meses cortos, `"last"` y años bisiestos). |
| `Invoke-EvidenceRun` | Corre lo que toca hoy (o un control puntual) con **candado**, una bitácora por corrida y un manifiesto por evidencia. No repite un período que ya salió OK (salvo `-Force`) y **nunca sobrescribe** una carpeta. |
| `Invoke-EvidenceRetry` | Reintenta lo que falló, quedó `LOCKED` o nunca corrió en una ocurrencia anterior a hoy, hasta que sale bien o llega a `-MaxAttempts`. |
| `Test-EvidenceIntegrity` | Recalcula los hashes contra el manifiesto: `MODIFIED`, `MISSING`, `UNTRACKED`, `MANIFEST_CHANGED`, `INVALID_PATH`. |
| `New-EvidenceIndex` | Índice **Markdown, HTML y JSON** de todas las evidencias con resultado, integridad y hashes. Guarda el hash de cada manifiesto como *ancla*. |
| `Get-EvidenceStatus` | `Overdue` / `DueToday` / `UpToDate` / `NotStarted`, más cuándo toca el siguiente y qué viene pronto. Objetos o nota Markdown (`-AsMarkdown`). |
| `Send-EvidenceNotification` | Avisa lo vencido y lo próximo por un proveedor enchufable: **File**, **Smtp**, **Outlook** (COM, borrador por defecto) o **Custom** (tu scriptblock). |
| `Install-EvidenceSchedule` | Crea tareas del Programador de Windows derivadas del calendario, con `-WhatIf`. `-Uninstall` las quita. |
| `collectors/*.ps1` | **Plugins** de solo lectura. Incluidos: `iam-unused-credentials`, `backup-verification`, `ec2-keypairs-inventory`. Contrato en [`collectors/README.md`](collectors/README.md). |

## 📸 Así se ve

Salida real de la demo (sin cuenta de AWS; fechas simuladas, ver [`examples/sample-output`](examples/sample-output)):

<details open>
<summary><b>Seis días simulados: fallo, candado, reintento, estado y prueba de manipulación</b> (abreviado)</summary>

```text
== 2026-10-01 (Thursday): monthly day 1, quarterly day 1 and the daily check are due ==
ControlId Period     Result Attempt Error
CTRL-001  2026-10    OK           1
CTRL-003  2026-Q4    OK           1
CTRL-004  2026-10-01 FAILED       1 An error occurred (AccessDeniedException) when calling the ListProtectedResources ...

== 2026-10-02: another run holds the lock when the scheduled task starts ==
CTRL-002  2026-10    LOCKED       0 Another run was in progress.
CTRL-004  2026-10-02 LOCKED       0 Another run was in progress.
(nothing was lost: both controls are recorded as LOCKED)

== 2026-10-02 retry: recovers the failure of the previous day ==
CTRL-004  2026-10-01 OK           2

== 2026-10-06 (Tuesday, after a long weekend with the PC off): status ==
CTRL-001  UpToDate   OK     ...
CTRL-004  DueToday
CTRL-005  Overdue            1 2026-10-05
CTRL-006  NotStarted

== integrity check, then a tamper test on a COPY of one evidence folder ==
6 folders checked: 6 Valid, 0 Tampered
copy of CTRL-001 after editing iam-unused-credentials.csv: Tampered -> MODIFIED iam-unused-credentials.csv
```

</details>

<details>
<summary><b>El estado como nota Markdown</b> (<code>status.md</code>)</summary>

```markdown
# Evidence status - 2026-10-06

Overdue: **1** | Due today: **1** | Up to date: **3** | Upcoming (14 days): **2**

## Overdue
| Control | Name | Frequency | Due | Last result | Attempts | Owner |
|---|---|---|---|---|---|---|
| CTRL-005 | IAM spot check of unused credentials | Weekly | 2026-10-05 (1 d late) | never ran | 0 | Security team |
```

</details>

<details>
<summary><b>Un manifiesto</b> (<code>evidence/CTRL-001/2026-10-01/manifest.json</code>, abreviado)</summary>

```json
{
  "controlId": "CTRL-001",
  "framework": "ISO 27001:2022 A.5.18",
  "period": "2026-10",
  "collector": { "name": "iam-unused-credentials", "version": "1.0.0" },
  "result": "OK",
  "summary": "4 unused credential(s) older than 90 days across 4 of 6 user(s) reviewed",
  "findings": 4,
  "files": [
    { "path": "iam-unused-credentials.csv", "bytes": 357, "sha256": "8cab0adb8c23aeb8..." }
  ]
}
```

</details>

**Cómo leerlo:** `Result` dice si el recolector pudo hacer su trabajo (`OK` / `FAILED` / `LOCKED` / `SKIPPED`); `findings` cuenta los hallazgos del control (credenciales sin uso, respaldos viejos…): un control puede estar `OK` y aun así traer hallazgos. En el estado, **Overdue** es una ocurrencia pasada sin terminar bien; **DueToday**, la de hoy que aún no corrió. Un retry guarda su evidencia con la fecha de *hoy* pero la sella en el *período* al que pertenece (por eso `CTRL-004` del 2026-10-01 aparece en la carpeta `2026-10-02`).

Los sellos de tiempo de manifiestos y bitácoras son del reloj real de la máquina; las fechas "de negocio" de la demo son simuladas.

## 🚀 Inicio rápido

Requisitos: PowerShell 5.1 o 7+. Para correr contra AWS de verdad, además AWS CLI v2 y credenciales de solo lectura. Para los tests, Pester 5 (`Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser -SkipPublisherCheck`).

```powershell
git clone https://github.com/AndreLau11/compliance-evidence-engine.git
cd compliance-evidence-engine

# ¿Quieres verlo funcionar sin cuenta de AWS? Demo con datos simulados:
./examples/Invoke-Demo.ps1

# Pruebas (offline, aíslan AWS_PROFILE y bloquean cualquier llamada a AWS):
./scripts/Invoke-Tests.ps1

# Con tus cuentas:
Copy-Item controls.example.json controls.json       # ajusta controles y parámetros
aws sso login --profile example-readonly            # o las credenciales que uses
$env:AWS_PROFILE = 'example-readonly'
Import-Module ./src/ComplianceEvidence

Invoke-EvidenceRun   -CalendarPath ./controls.json -Root D:\evidencias                       # lo que toca hoy
Invoke-EvidenceRun   -CalendarPath ./controls.json -Root D:\evidencias -ControlId CTRL-001   # uno puntual
Invoke-EvidenceRetry -CalendarPath ./controls.json -Root D:\evidencias                       # lo que falló
Get-EvidenceStatus   -CalendarPath ./controls.json -Root D:\evidencias -AsMarkdown -OutFile estado.md
New-EvidenceIndex    -Root D:\evidencias                                                     # índice + hashes
Test-EvidenceIntegrity -Root D:\evidencias                                                   # ¿alguien tocó algo?

# Programar: primero mira el plan (no registra nada), luego aplícalo
Install-EvidenceSchedule -CalendarPath ./controls.json -Root D:\evidencias -WhatIf
Install-EvidenceSchedule -CalendarPath ./controls.json -Root D:\evidencias -IncludeNotify
```

`scripts/Invoke-Evidence.ps1` es el punto de entrada que usan las tareas programadas (`-Mode Run|Retry|Notify|Status|Index`). Su **código de salida** sirve para automatizar:

| Código | Significado |
|:---:|---|
| `0` | Todo bien. |
| `1` | Algún control quedó `FAILED` (o se rindió el reintento). |
| `5` | Había otra corrida en curso: nada se perdió, el reintento la recoge. |

## ⚙️ Configuración

`controls.example.json` trae seis controles de ejemplo. La forma de uno:

```json
{
  "id": "CTRL-001",
  "name": "IAM credentials unused for more than 90 days",
  "framework": "ISO 27001:2022 A.5.18",
  "frequency": "mensual",
  "day": 1,
  "collector": "iam-unused-credentials",
  "parameters": { "maxAgeDays": 90 },
  "owner": "Security team",
  "enabled": true
}
```

| Campo | Significado |
|---|---|
| `id` | Único; letras, números, `.`, `_`, `-`. Es el nombre de la carpeta de evidencia. |
| `frequency` | `diaria`, `semanal`, `mensual`, `trimestral`, `anual` (o su nombre en inglés). |
| `day` | Semanal: `1`–`7` (lunes–domingo) o `"monday"`/`"lunes"`. Mensual, trimestral y anual: `1`–`31` o `"last"` (los días 29–31 se ajustan al último día de los meses cortos). |
| `month` | Trimestral: mes *dentro del trimestre* (`1`–`3`; `1` = ene/abr/jul/oct). Anual: `1`–`12`. |
| `collector` | Nombre del script en `collectors/` (sin `.ps1`). |
| `parameters` | Se entrega tal cual al recolector (`hashtable`). |
| `owner`, `framework`, `description` | Informativos: salen en el manifiesto, el estado y las notificaciones. |
| `enabled` | `false` lo excluye de todo. |

En `settings.collectorsPath` (relativo al calendario) puedes apuntar a tu propia carpeta de recolectores; también existe el parámetro `-CollectorsPath`.

<details>
<summary><b>Estructura del repositorio</b></summary>

```
src/ComplianceEvidence/
  ComplianceEvidence.psd1 / .psm1
  Public/    Get-EvidenceCalendar, Get-EvidenceDueControls, Invoke-EvidenceRun, Invoke-EvidenceRetry,
             Test-EvidenceIntegrity, New-EvidenceIndex, Get-EvidenceStatus, Send-EvidenceNotification,
             Install-EvidenceSchedule
  Private/   calendario (período, ocurrencias), candado y estado, corrida de un control,
             proveedores de aviso, XML de tareas
collectors/  iam-unused-credentials, backup-verification, ec2-keypairs-inventory, _common.ps1, README.md
scripts/     Invoke-Evidence.ps1 (entrada de las tareas), Invoke-Tests.ps1
tests/       Pester 5: calendario, corrida y candado, integridad, índice, estado, recolectores,
             instalador, notificaciones, demo, higiene
examples/    Invoke-Demo.ps1 y sample-output/ (salida real de la demo, versionada)
```

Lo que genera una corrida, bajo `-Root`:

```
evidence/<control>/<yyyy-MM-dd>/   archivos del recolector + manifest.json   (si repite el día: _2, _3...)
state/                             un JSON por control y período (OK / FAILED / LOCKED, intentos) + run.lock
logs/                              una bitácora por corrida o reintento
index/                             index.md, index.html, index.json
notifications/                     avisos del proveedor File
```

</details>

## 🔍 Cómo funciona

```mermaid
flowchart LR
    CAL[controls.json<br/>calendario] --> RUN[Invoke-EvidenceRun<br/>lo que toca hoy]
    RUN --> LOCK{¿otra corrida<br/>en curso?}
    LOCK -- sí --> LCK[LOCKED<br/>queda anotado]
    LOCK -- no --> COL[recolector plugin<br/>solo lectura]
    COL -- ok --> EV[evidence/control/fecha<br/>archivos + manifest.json SHA-256]
    COL -- falla --> FAIL[manifest FAILED<br/>+ estado]
    LCK --> RETRY[Invoke-EvidenceRetry<br/>cada día hasta OK]
    FAIL --> RETRY
    RETRY --> COL
    EV --> IDX[New-EvidenceIndex<br/>md / html / json + ancla]
    EV --> INT[Test-EvidenceIntegrity]
    EV --> ST[Get-EvidenceStatus<br/>vencidas / hoy / próximas]
    ST --> NOT[Send-EvidenceNotification<br/>File / SMTP / Outlook]
    CAL --> SCH[Install-EvidenceSchedule<br/>Programador de Windows]
    SCH -.-> RUN
    SCH -.-> RETRY
```

1. Lee y valida el calendario y decide qué controles tocan en la fecha.
2. Si todos los períodos ya salieron OK, termina. Si no, toma el **candado** (un manejador de archivo exclusivo: el sistema operativo lo libera si el proceso muere, así que no quedan candados huérfanos).
3. Si no consigue el candado, anota cada control pendiente como `LOCKED` (o espera `-LockWaitSeconds`).
4. Corre cada recolector **de forma aislada**: si uno falla, deja un manifiesto `FAILED` con el error y sigue con los demás.
5. El motor (no el recolector) hashea todo lo que quedó en la carpeta, escribe el manifiesto y actualiza el estado del período.
6. El reintento mira, por control, la última ocurrencia anterior a hoy: si ese período no terminó OK (falló, estaba `LOCKED` o nunca corrió), lo vuelve a correr.

### Agregar tu propio recolector

Es un `.ps1` con cuatro parámetros fijos y un objeto de retorno; el motor se encarga de sellar, reintentar y reportar. El contrato completo, con un esqueleto, está en [`collectors/README.md`](collectors/README.md).

## 🔒 Permisos IAM mínimos

El rol o *permission set* con el que corras los recolectores incluidos necesita **solo lectura**:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ComplianceEvidenceReadOnly",
      "Effect": "Allow",
      "Action": [
        "iam:GenerateCredentialReport",
        "iam:GetCredentialReport",
        "backup:ListProtectedResources",
        "backup:ListBackupJobs",
        "ec2:DescribeKeyPairs",
        "ec2:DescribeInstances"
      ],
      "Resource": "*"
    }
  ]
}
```

`iam:GenerateCredentialReport` solicita la generación del reporte (no cambia ningún recurso). Cada recolector declara sus permisos en `-Describe` (`RequiredPermissions`). Si recortas la política, el control afectado queda `FAILED` con el error de AWS, en vez de fallar en silencio. El motor no necesita permisos de AWS: los hashes, el índice y el estado son locales.

## 🧩 Decisiones de diseño

| Decisión | Por qué |
|---|---|
| **Solo lectura, con doble candado** | Los recolectores solo usan operaciones `describe-`, `list-` y `get-` (más `generate-credential-report`), y la capa AWS rechaza cualquier otra aunque le pases tu propio invocador. Un test escanea el código buscando verbos de escritura. |
| **El motor sella, el recolector solo produce** | Un plugin no puede "olvidarse" de hashear ni de escribir el manifiesto: el motor calcula el SHA-256 de todo lo que haya en la carpeta. Un recolector que no produce archivos cuenta como fallo. |
| **Un candado de archivo, no un mutex con nombre** | Funciona igual en Windows y Linux y lo libera el sistema operativo si el proceso muere. |
| **`LOCKED` en vez de descartar** | Dos tareas que coinciden no deben perder una corrida: la que llega tarde se anota y se recupera sola (o espera con `-LockWaitSeconds`). |
| **Reintento por período, no por día** | "¿Terminó bien el mes?" es la pregunta; un control mensual que falló el día 1 se reintenta cada día hasta salir bien, y la evidencia queda sellada en su período. |
| **Nunca sobrescribe** | Una repetición el mismo día crea `fecha_2`, `fecha_3`: la evidencia anterior no se toca. |
| **Manifiesto + ancla en el índice** | Un manifiesto no puede probar su propia integridad. `New-EvidenceIndex` guarda el hash de cada manifiesto y **no lo reemplaza** en reconstrucciones posteriores; si el manifiesto cambia, sale `MANIFEST_CHANGED`. Guarda `index.json` en un almacenamiento de solo-anexar para que el ancla valga. |
| **AWS inyectable** | Los tests y la demo usan una capa falsa; en producción puedes envolver AWS Tools for PowerShell sin tocar los recolectores. La variable `CEE_NO_AWS=1` bloquea la capa real. |
| **Outlook guarda borrador por defecto** | Un aviso automático no debería enviar correos sin que lo decidas (`-OutlookMode Send` lo cambia). |
| **El instalador deriva las tareas del calendario** | Una tarea por frecuencia con controles, más el reintento diario; el disparador sale de los días y meses de tus controles. `-WhatIf` muestra el plan y el XML sin registrar nada, y los tests solo prueban con el Programador mockeado. |
| **Solo ASCII en el código** | Windows PowerShell 5.1 lee los `.ps1` sin BOM como ANSI; un test lo vigila. |
| **Fechas sin hora = medianoche UTC** | Resultados reproducibles sin depender de la zona horaria (demos y tests). |
| **Pruebas 100 % offline** | Más de cien pruebas Pester 5 con una capa AWS falsa; incluyen un segundo proceso real que sostiene el candado. Se aíslan de `AWS_PROFILE`/`AWS_DEFAULT_PROFILE` del equipo. |

**Límites conocidos:** el sello de hashes detecta cambios, pero no es una firma criptográfica (para evidencia con valor legal, súbela además a un almacenamiento con *object lock* o fírmala); el reintento mira la última ocurrencia anterior a hoy, así que un período mucho más viejo que no se recuperó a tiempo se reporta pero no se reintenta; el candado es por equipo, no distribuido; `Install-EvidenceSchedule` y el proveedor Outlook son solo para Windows.

## ❓ FAQ

<details>
<summary><b>¿Puede modificar algo en mi cuenta?</b></summary>

No. Los recolectores incluidos solo leen, y la capa AWS rechaza cualquier operación que no sea `describe-`, `list-` o `get-`.
</details>

<details>
<summary><b>¿Y si no uso AWS?</b></summary>

El motor (calendario, candado, manifiesto, reintento, índice, estado, avisos) no sabe nada de AWS. Un recolector puede leer lo que quieras (otra nube, una API, un archivo) siguiendo el [contrato](collectors/README.md).
</details>

<details>
<summary><b>¿Cómo pruebo un recolector nuevo sin una cuenta?</b></summary>

Pásale un invocador falso con `-AwsInvoker` (ver el ejemplo en `collectors/README.md` o `tests/Collectors.Tests.ps1`). Con `Invoke-EvidenceRun -AwsInvoker` el motor se lo entrega a todos los recolectores.
</details>

<details>
<summary><b>¿Qué pasa si el equipo estaba apagado cuando tocaba?</b></summary>

Las tareas se registran con "ejecutar lo antes posible si se perdió el inicio", y `Invoke-EvidenceRetry` trata una ocurrencia que nunca corrió como pendiente. Usa `-Since` la primera vez para ignorar lo anterior al día en que adoptaste la herramienta.
</details>

<details>
<summary><b>¿Cómo sé que una evidencia no fue alterada?</b></summary>

`Test-EvidenceIntegrity -Root <ruta>` recalcula cada hash. Detecta archivos modificados, borrados o agregados, rutas fuera de la carpeta y manifiestos reescritos respecto del ancla de `index.json`.
</details>

<details>
<summary><b>¿Puedo mandar los avisos por Teams, Slack u otro canal?</b></summary>

Sí, con `-Provider Custom -CustomProvider { param($To, $Subject, $Body) ... }`.
</details>

<details>
<summary><b>¿Cómo corro los tests?</b></summary>

`./scripts/Invoke-Tests.ps1` (necesita Pester 5). No requieren credenciales ni red: la capa AWS es falsa, el Programador de tareas y los proveedores de correo están mockeados y las variables `AWS_*` del equipo se limpian durante la corrida.
</details>

## 📈 En uso real

Nació para automatizar las evidencias de un sistema de gestión ISO 27001 en una empresa con varias cuentas AWS: revisiones periódicas que antes se hacían a mano, con carpetas y capturas. Esta versión es una reescritura genérica y abierta de ese flujo: las mismas ideas (calendario, candado, reintento, sello de hashes, aviso de vencidos), sin nada específico de ninguna organización.

---

<div align="center">

Hecho por **Hector Lau** · automatización de infraestructura en la nube con PowerShell

</div>

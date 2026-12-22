<div align="center">

# 🗂️ compliance-evidence-engine

**Evidencias de cumplimiento que se recolectan solas, se sellan, se juzgan (✅ / ⚠️ / ❌) y caducan a tiempo.**

Un motor en PowerShell que, según un calendario de controles, recolecta la evidencia de **solo lectura** de todas tus cuentas AWS, la sella con SHA-256 encadenado, dice si el control **se cumple** (no solo si "corrió"), avisa cuándo **vence** y arma el **paquete para el auditor** con un comando. Un mismo hallazgo sirve a ISO 27001, SOC 2, NIST CSF y CIS.

![PowerShell](https://img.shields.io/badge/PowerShell-5.1%20%7C%207%2B-5391FE?logo=powershell&logoColor=white)
![Pester](https://img.shields.io/badge/tests-Pester%205%20%C2%B7%20offline-2ea44f)
[![tests](https://github.com/AndreLau11/compliance-evidence-engine/actions/workflows/tests.yml/badge.svg)](https://github.com/AndreLau11/compliance-evidence-engine/actions/workflows/tests.yml)
![ISO 27001](https://img.shields.io/badge/ISO%2027001-2022-0b5ed7)
![SOC 2](https://img.shields.io/badge/SOC%202-TSC-0b5ed7)
![NIST CSF](https://img.shields.io/badge/NIST%20CSF-2.0-0b5ed7)
![CIS AWS](https://img.shields.io/badge/CIS%20AWS-v3-0b5ed7)
![Solo lectura](https://img.shields.io/badge/AWS-solo%20lectura-2ea44f)

[30 segundos](#-qué-hace-en-30-segundos) · [Diagrama](#-cómo-encaja-todo) · [Well-Architected](#%EF%B8%8F-los-6-pilares-de-aws-well-architected) · [Marcos](#-marcos-y-cobertura) · [Quickstart](#-inicio-rápido-con-datos-de-ejemplo) · [Adoptarlo](#-adoptarlo-en-tu-empresa-multi-cuenta) · [Configuración](#%EF%B8%8F-configuración) · [Revisión de accesos](#-revisión-trimestral-de-accesos-access-review) · [Policy mínima](#-policy-mínima-de-solo-lectura) · [FAQ](#-faq) · [Roadmap](#%EF%B8%8F-roadmap)

</div>

---

> 🇬🇧 **TL;DR (English):** A PowerShell module (5.1 and 7+) that runs a *calendar of compliance controls* across all your AWS accounts and turns each run into audit-grade evidence. Read-only **collector plugins** gather the data (assume-role into a minimal read-only `EvidenceReader` role per account, CloudFormation StackSet included). Every evidence folder is sealed with **SHA-256**, and manifests are **hash-chained** (optional RFC 3161 timestamp and S3 Object Lock copy, both off by default). A declarative **verdict** (rules in config) says *Complies / Partial / Does not comply* instead of just "ran OK" and feeds a per-control **effectiveness** metric (ISO 27001 clause 9.1). Evidence has a **validity** ("valid until" by frequency + grace), **exceptions** carry an approver and an expiry, each run is **diffed** against the previous one, and one evidence maps to **ISO 27001:2022, SOC 2, NIST CSF 2.0 and CIS AWS v3** with coverage per framework. One command builds a **zip for the auditor** (index, manifests, verdicts, mapping, chain). Adding a new evidence = one collector from a template + one config block + `-DryRun`. Everything is tested offline with Pester 5 (fake AWS layer, mocks for TSA/S3/Organizations). Run `./examples/Invoke-Demo.ps1` to see it work with no AWS account. All example data is fictional ("Acme Corp").

## 🧭 Qué hace, en 30 segundos

Un auditor te pide "demuéstrame que cada mes revisas las credenciales sin uso, que los respaldos funcionan y que rotas las llaves". Sin automatizar son capturas, correos y carpetas que alguien llena cuando se acuerda. Este motor hace esa ronda por ti **y va un paso más allá de lo que ISO pide**:

1. **Recolecta** (solo lectura) lo que toca hoy, en una o en todas las cuentas de tu organización.
2. **Sella**: SHA-256 de cada archivo y un manifiesto que lleva el hash del anterior (cadena de custodia).
3. **Juzga**: reglas declarativas en el config convierten la evidencia en ✅ Cumple / ⚠️ Parcial / ❌ No cumple, y miden la **eficacia** de cada control (cláusula 9.1).
4. **Caduca**: cada evidencia es válida hasta *corrida + frecuencia + gracia*; lo vencido se ve igual que lo que falló.
5. **Explica**: qué cambió desde la corrida anterior, qué riesgos están aceptados (con aprobador y vencimiento) y qué cubre cada marco.
6. **Entrega**: un zip por periodo para el auditor, verificable sin esta herramienta.

Todo es **solo lectura**: ningún recolector crea, cambia ni borra nada en AWS. La única escritura del motor es la copia **opcional** a *tu* bucket con Object Lock.

## 🗺️ Cómo encaja todo

```mermaid
flowchart LR
    ORG[AWS Organizations<br/>list-accounts] -->|Sync-EvidenceAccount| ACC[accounts.json]
    CAL[controls.json<br/>+ config.psd1<br/>+ reglas de veredicto] --> RUN[Invoke-EvidenceRun<br/>-DryRun para probar]
    ACC --> RUN
    RUN -->|assume-role + ExternalId| ROL[(EvidenceReader<br/>solo lectura<br/>una por cuenta)]
    ROL --> COL[recolectores plugin]
    COL --> EV[evidence/control/fecha<br/>archivos + findings.json<br/>manifest.json]
    EV --> VER[veredicto<br/>Cumple / Parcial / No cumple]
    EXC[exceptions.csv<br/>aprobador + vencimiento] --> VER
    EV --> VAL[vigencia<br/>válida hasta]
    EV --> DIF[diff vs corrida anterior]
    EV --> CHN[cadena SHA-256<br/>Test-EvidenceChain]
    CHN -.opcional.-> TSA[sello RFC 3161]
    CHN -.opcional.-> S3[(S3 Object Lock)]
    MAP[frameworks/evidence-map.csv<br/>ISO · SOC 2 · NIST · CIS] --> COV[cobertura por marco]
    VER --> REP[New-EvidenceReport<br/>MD + HTML]
    VAL --> REP
    DIF --> REP
    COV --> REP
    REP --> PKG[New-EvidencePackage<br/>zip para el auditor]
    CHN --> PKG
```

## 🏛️ Los 6 pilares de AWS Well-Architected

El diseño está pensado contra los seis pilares; esto es lo que hace en cada uno (y dónde se verifica con una prueba):

| Pilar | Cómo lo cumple | Dónde se ve |
|---|---|---|
| **Excelencia operativa** | Controles como código (un JSON versionable). `-DryRun` para probar un bloque nuevo sin tocar nada. Plantilla de recolector + prueba de contrato que se aplica sola a todo recolector nuevo. Estado, vencidas y próximas a vencer en una nota. Diff para leer solo lo que cambió. Salida de ejemplo regenerable con un script. | `-DryRun`, `CONTRIBUTING.md`, `tests/Collectors.Contract.Tests.ps1`, `Get-EvidenceDiff` |
| **Seguridad** | Solo lectura con doble candado. Un rol `EvidenceReader` por cuenta con **la lista exacta** de acciones que usan los recolectores (una prueba falla si sobra o falta una). Credenciales temporales (`assume-role`) con **ExternalId**, vigentes solo durante cada llamada. Cadena SHA-256 + sello RFC 3161 + S3 Object Lock opcionales. Excepciones con separación de funciones (quien pide no aprueba). Sin secretos en el repo; una prueba de higiene escanea todo. | `deploy/`, `tests/Deploy.Tests.ps1`, `Test-EvidenceChain`, `tests/Hygiene.Tests.ps1` |
| **Fiabilidad** | Candado por corrida: una corrida concurrente queda `LOCKED`, no se pierde. Reintento **por periodo** hasta que sale bien. Cada control y cada cuenta fallan de forma aislada. Nunca sobrescribe una carpeta. Un fallo del sello de tiempo o de S3 no invalida la evidencia (queda en la bitácora). La vigencia convierte "ya no hay evidencia fresca" en una alerta. | `Invoke-EvidenceRetry`, `Get-EvidenceValidity` |
| **Eficiencia del rendimiento** | Solo corre lo que toca por calendario (no escanea todo cada día). El diff evita revisar y archivar copias idénticas. Un recolector por servicio con las llamadas mínimas (un informe de credenciales, no un `list` por usuario cuando no hace falta). Funciona igual en PowerShell 5.1 y 7+ (Windows y Linux en CI). Límite honesto: las cuentas se recorren en serie. | `Get-CeeDiffSummary`, CI |
| **Optimización de costos** | Sin infraestructura permanente: corre desde un equipo o un runner. Las llamadas de lectura no tienen cargo relevante. Lo opcional (bucket con Object Lock, TSA) está **apagado por defecto** y su costo es de céntimos al mes para unos MB. Retención configurable. *(Órdenes de magnitud, no mediciones: revisa tu factura.)* | `config.example.psd1`, `deploy/README.md` |
| **Sostenibilidad** | No hay servidores encendidos esperando: ejecución puntual por calendario. Evidencia pequeña (CSV/JSON/Markdown) y retención explícita. El diff y la vigencia evitan rehacer trabajo. Reutiliza lo que ya hay (CLI de AWS, PowerShell) en vez de agregar servicios. | diseño general |

## 🧱 Qué agrega la v2 sobre "ejecutó OK"

| Funcionalidad | Qué resuelve | Cláusula / control ISO |
|---|---|---|
| **Veredicto por evidencia** (`verdict` en el config) | `OK` solo decía "el recolector corrió". Ahora ✅/⚠️/❌ según reglas (`maxFindings`, `minCoveragePct`, `maxAgeDays`, `maxMetric`, `minMetric`). Se guarda en el manifiesto. | 9.1 Seguimiento y medición |
| **Eficacia por control** | % de evaluaciones que cumplieron en el periodo (y ponderado con los parciales). | 9.1, 9.3 Revisión por la dirección |
| **Vigencia** | "Válida hasta" por frecuencia + gracia; estados `Vigente` / `PorVencer` / `VENCIDA`; reporte de próximas a vencer. | 7.5 Información documentada |
| **Excepciones** | `exceptions.csv`: hallazgo, motivo, solicitante, **aprobador distinto**, **vencimiento**. Vigente = no cuenta como ❌; vencida = vuelve a ❌. | 6.1.3 Tratamiento del riesgo, A.5.3 |
| **Cadena de custodia** | Manifiestos encadenados + `Test-EvidenceChain`; sello RFC 3161 y copia en S3 Object Lock opcionales. | A.8.15, A.5.33 Protección de registros |
| **Multi-cuenta** | Descubre cuentas con Organizations y entra con un rol de solo lectura por cuenta (StackSet incluido). | A.5.23 Servicios en la nube |
| **Mapeo multi-marco** | Una evidencia, cuatro marcos, cobertura por marco. | — |
| **Diff** | Nuevos / resueltos / persistentes / empeorados desde la corrida anterior. | 10.1 Mejora continua |
| **Paquete para el auditor** | Zip por periodo: índice HTML/MD, manifiestos, veredictos, mapeo, cadena y guía de verificación. | 9.2 Auditoría interna |
| **Agregar una evidencia** | Plantilla + un bloque de config + `-DryRun` + prueba de contrato automática. | — |

## 🔷 Marcos y cobertura

El mapeo es una **tabla de datos** (`frameworks/evidence-map.csv`: recolector → referencias) que cruzas con un catálogo de referencias automatizables (`frameworks/catalog.csv`). El reporte muestra, por marco, cuántas referencias tienen evidencia y cuántas cumplen.

| Marco | Referencias en el catálogo | Qué se mapea hoy |
|---|---|---|
| **ISO/IEC 27001:2022 Anexo A** | 9 (A.5.15–A.5.18, A.8.2, A.8.5, A.8.13, A.8.15, A.8.24) | Gestión de identidades y accesos, respaldos, llaves |
| **SOC 2 (Trust Services Criteria)** | 7 (CC6.1–CC6.3, CC6.6, CC7.2, A1.2, A1.3) | Acceso lógico y disponibilidad (respaldos) |
| **NIST CSF 2.0** | 5 (PR.AA-01, PR.AA-05, PR.DS-01, PR.DS-11, DE.CM-01) | Identidad, permisos y respaldos |
| **CIS AWS Foundations v3** | 6 (1.4, 1.5, 1.10, 1.12, 1.14, 3.1) | Credenciales sin uso (1.12) |

> El mapeo es **referencial** y el catálogo es un **subconjunto automatizable** de cada marco, no el marco completo: valídalo con tu auditor antes de presentarlo como cobertura formal. Agregar un marco o una referencia es editar un CSV.

## 😩 → 😌 Antes y después

| Sin esta herramienta | Con `compliance-evidence-engine` |
|---|---|
| Capturas y carpetas llenadas a mano cuando alguien se acuerda. | El calendario dispara cada control en su fecha, en todas las cuentas. |
| "Se ejecutó" no es "se cumple". | Veredicto ✅/⚠️/❌ con reglas escritas, y eficacia por control. |
| "¿Esta evidencia es la original?" | SHA-256 por archivo, manifiestos encadenados, sello de tiempo y copia inmutable opcionales. |
| Riesgos aceptados que nadie recuerda. | Excepciones con aprobador y vencimiento: al vencer, el hallazgo vuelve a contar. |
| Evidencia de hace 8 meses presentada como vigente. | "Válida hasta" por frecuencia: lo vencido se marca solo. |
| Releer 40 CSV para ver qué cambió. | Diff: nuevos, resueltos, persistentes, empeorados. |
| Una evidencia, tres auditores, tres formatos. | Mapeo ISO / SOC 2 / NIST / CIS con cobertura por marco. |
| Preparar la auditoría toma días. | `New-EvidencePackage -Period 2026-Q4`: un zip con índice, manifiestos y guía de verificación. |

## 🚀 Inicio rápido con datos de ejemplo

Requisitos: PowerShell 5.1 o 7+. Para correr contra AWS de verdad, además AWS CLI v2. Para los tests, Pester 5 (`Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser -SkipPublisherCheck`).

```powershell
git clone https://github.com/AndreLau11/compliance-evidence-engine.git
cd compliance-evidence-engine

# 1) Míralo funcionar SIN cuenta de AWS: seis días simulados de "Acme Corp"
./examples/Invoke-Demo.ps1            # escribe examples/sample-output/ (datos ficticios, regenerable)

# 2) Pruebas (offline: aíslan AWS_PROFILE y bloquean cualquier llamada de red o de AWS)
./scripts/Invoke-Tests.ps1
```

Con tus cuentas (la configuración propia no se versiona: `config.psd1`, `exceptions.csv` y `accounts.json` están en `.gitignore`):

```powershell
Copy-Item controls.example.json controls.json          # controles y reglas de veredicto
Copy-Item config.example.psd1   config.psd1            # cuentas, rol, rutas (junto al calendario)
Copy-Item exceptions.example.csv exceptions.csv        # riesgos aceptados
Import-Module ./src/ComplianceEvidence

# Prueba el calendario sin llamar a AWS ni escribir nada
Invoke-EvidenceRun -CalendarPath ./controls.json -DryRun

# Corre lo que toca hoy y mira el resultado
Invoke-EvidenceRun     -CalendarPath ./controls.json -Root D:\evidencias
Get-EvidenceVerdict    -CalendarPath ./controls.json -Root D:\evidencias -Latest | Format-Table ControlId, Date, Label, FindingsNet, FindingsExcepted
Get-EvidenceValidity   -CalendarPath ./controls.json -Root D:\evidencias -AsMarkdown       # vencidas / por vencer
Get-EvidenceDiff       -Root D:\evidencias                                                 # qué cambió
Test-EvidenceChain     -Root D:\evidencias -Deep                                           # cadena + hashes de archivos

# Para el auditor
New-EvidenceReport  -CalendarPath ./controls.json -Root D:\evidencias -Period 2026-Q4 -OutDir D:\reportes
New-EvidencePackage -CalendarPath ./controls.json -Root D:\evidencias -Period 2026-Q4 -OutDir D:\paquetes
```

`scripts/Invoke-Evidence.ps1` es el punto de entrada de las tareas programadas (`-Mode Run|Retry|Notify|Status|Index`). Su **código de salida**: `0` todo bien · `1` algún control `FAILED` · `5` había otra corrida en curso (nada se perdió; el reintento la recoge).

## 📸 Así se ve

Salida real de la demo (sin AWS; fechas simuladas; ver [`examples/sample-output`](examples/sample-output), regenerable con `./examples/Invoke-Demo.ps1`):

<details open>
<summary><b>El veredicto cambia cuando vence una excepción</b> (CTRL-001, credenciales IAM sin uso)</summary>

```text
CTRL-001 el 2026-10-01: 4 hallazgos exceptuados con aprobador y vencimiento (los de bob y svc-backup solo hasta el 2026-10-05):
ControlId Date       Label  FindingsNet FindingsExcepted StoredStatus
CTRL-001  2026-10-01 Cumple           0                4 Cumple

El mismo control re-evaluado el 2026-10-06: las excepciones vencieron y los hallazgos vuelven a contar:
ControlId Date       Label     FindingsNet FindingsExcepted StoredStatus
CTRL-001  2026-10-01 No cumple           2                2 Cumple
```

</details>

<details>
<summary><b>Vigencia: lo que ya no sostiene el control</b></summary>

```text
Al 2026-10-06:
ControlId Frequency LastEvidence ValidUntil DaysLeft Status
CTRL-001  Monthly   2026-10-01   2026-11-06       31 Vigente
CTRL-004  Daily     2026-10-02   2026-10-04       -2 VENCIDA
CTRL-005  Weekly                                     SinEvidencia
```

</details>

<details>
<summary><b>Diff: lo que cambió desde la corrida anterior</b> (alguien arregló el respaldo de <code>vol-reports</code>)</summary>

```text
ControlId Date       PreviousDate NewCount ResolvedCount PersistentCount CoverageDeltaPct Identical
CTRL-004  2026-10-02 2026-10-02          0             1               0               20     False
```

</details>

<details>
<summary><b>Cobertura por marco</b></summary>

```text
Name                   Total Covered CoveragePct Cumple Parcial NoCumple SinCobertura
ISO 27001:2022 Anexo A     9       6        66.7      0       0        5            3
SOC 2 (TSC)                7       5        71.4      0       0        3            2
NIST CSF 2.0               5       3          60      0       0        2            2
CIS AWS Foundations v3     6       1        16.7      0       0        1            5
```

</details>

<details>
<summary><b>Cadena de custodia: un solo espacio en un manifiesto rompe el eslabón siguiente</b></summary>

```text
cadena: Valid, 6 eslabones, cabeza b1f0e7430fac8a06
copia con un manifiesto editado: Broken -> BROKEN: el manifiesto anterior (secuencia 1) cambió: el hash no coincide [CTRL-003/2026-10-01]
```

</details>

<details>
<summary><b>Un manifiesto v2</b> (abreviado)</summary>

```json
{
  "controlId": "CTRL-001",
  "result": "OK",
  "metrics": { "usersReviewed": 6, "usersAffected": 4, "coveragePct": 33.3 },
  "verdict": { "status": "Cumple", "findingsNet": 0, "findingsExcepted": 4,
               "excepted": [ { "key": "bob|console-password-unused", "approver": "Ana Pérez", "expires": "2026-10-05" } ] },
  "validity": { "frequency": "Monthly", "graceDays": 5, "validUntil": "2026-11-06" },
  "frameworks": { "iso27001": ["A.5.16", "A.5.18", "A.8.2"], "soc2": ["CC6.1", "CC6.2", "CC6.3"], "nistcsf": ["PR.AA-01", "PR.AA-05"], "cisaws": ["1.12"] },
  "diff": { "previous": "", "new": 4, "resolved": 0, "persistent": 0, "worsened": 0, "note": "primera evidencia del control" },
  "chain": { "sequence": 1, "previousManifestSha256": "0000000000000000000000000000000000000000000000000000000000000000" },
  "files": [ { "path": "findings.json", "sha256": "…" }, { "path": "iam-unused-credentials.csv", "sha256": "…" } ]
}
```

</details>

Un reporte completo (veredictos, eficacia, vigencia, cobertura por marco con detalle por referencia, diff, excepciones, cadena) está en [`examples/sample-output/report/report.md`](examples/sample-output/report/report.md).

**Cómo leerlo:** `Result` dice si el recolector pudo hacer su trabajo (`OK` / `FAILED` / `LOCKED` / `SKIPPED`); el **veredicto** dice si el control se cumple según tus reglas. Un control puede estar `OK` y aun así *No cumplir*. El veredicto guardado en el manifiesto es el del momento de la corrida; `Get-EvidenceVerdict` lo re-evalúa a una fecha con las excepciones vigentes (por eso el mismo control cambia de ✅ a ❌ cuando vencen las excepciones). Los sellos de tiempo de manifiestos y bitácoras son del reloj real; las fechas "de negocio" de la demo son simuladas.

## 🏢 Adoptarlo en tu empresa (multi-cuenta)

Nada del repositorio es de nadie: tu configuración vive aparte (`config.psd1`, `exceptions.csv`, `accounts.json`, todos ignorados por git).

1. **Despliega el rol de solo lectura** en todas las cuentas con un StackSet: [`deploy/evidence-reader-role.yaml`](deploy/evidence-reader-role.yaml). Confía en tu cuenta central **con ExternalId** y su policy es la lista exacta de acciones de los recolectores. Pasos y comandos en [`deploy/README.md`](deploy/README.md).
2. **Dale a la identidad que corre el motor** solo lo mínimo: listar cuentas y asumir ese rol ([`deploy/central-account-policy.json`](deploy/central-account-policy.json)).
3. **Descubre las cuentas**: `Sync-EvidenceAccount -CalendarPath ./controls.json` (usa `organizations list-accounts`; solo cuentas `ACTIVE`; filtros por id y por nombre).
4. **Marca los controles** que corren en todas con `"accounts": "all"` (o una lista de ids). Cada cuenta es un control más (`CTRL-001.111111111111`) con su evidencia, veredicto, vigencia y cadena. Sin Organizations, escribe `accounts.json` a mano o lista las cuentas en el control.
5. **Opcional, apagado por defecto**: copia inmutable en S3 con Object Lock ([`deploy/evidence-bucket.yaml`](deploy/evidence-bucket.yaml)) y sello de tiempo RFC 3161 (`settings.timestamp`).

`config.example.psd1` documenta cada clave con valores ficticios (Acme Corp, `111111111111`, `example.com`).

## 🧩 Qué hace cada pieza

| Pieza | Qué hace |
|---|---|
| `Get-EvidenceCalendar` | Lee y **valida** el calendario (ids únicos, frecuencias, días, reglas de veredicto, cuentas) y mezcla `config.psd1`. |
| `Get-EvidenceDueControls` | Qué controles tocan en una fecha (meses cortos, `"last"`, bisiestos). |
| `Invoke-EvidenceRun` | Corre lo que toca hoy (o un control puntual) con **candado**, bitácora y manifiesto. `-DryRun` muestra qué correría y los problemas del bloque. Nunca sobrescribe una carpeta. |
| `Invoke-EvidenceRetry` | Reintenta lo que falló, quedó `LOCKED` o nunca corrió, hasta que sale bien o llega a `-MaxAttempts`. |
| `Get-EvidenceVerdict` / `Get-EvidenceEffectiveness` | Veredicto ✅/⚠️/❌ re-evaluado a una fecha con las excepciones vigentes, y eficacia por control en un periodo (cláusula 9.1). |
| `Get-EvidenceValidity` | Vigente / PorVencer / VENCIDA / SinEvidencia y reporte de próximas a vencer. |
| `Get-EvidenceException` | Excepciones con su estado (Vigente, Vencida, Futura, Inválida) y las que vencen pronto. |
| `Get-EvidenceFrameworkCoverage` | Cobertura por marco y por referencia (ISO, SOC 2, NIST CSF, CIS). |
| `Get-EvidenceDiff` | Nuevos, resueltos, persistentes y empeorados contra la corrida anterior. |
| `Test-EvidenceChain` | Verifica la cadena de manifiestos (`GAP`, `BROKEN`, `HEAD_MISMATCH`); `-Deep` recalcula también los hashes de los archivos. |
| `New-EvidenceTimestamp` / `Test-EvidenceTimestamp` | **Opcional.** Sello RFC 3161 del manifiesto (URL de la TSA configurable) y su revisión local. |
| `Publish-EvidenceToS3` | **Opcional.** Copia sellada a un bucket con Object Lock (`aws s3api put-object --object-lock-*`); `-DryRun` imprime los comandos. |
| `Sync-EvidenceAccount` | Descubre las cuentas con AWS Organizations y escribe `accounts.json`. |
| `New-EvidenceReport` / `New-EvidencePackage` | Reporte MD/HTML y zip por periodo para el auditor, con un clic: `./scripts/New-AuditorPackage.ps1 -Period 2026-Q4` (índice, manifiestos, veredictos, mapeo, cadena, `LEEME-auditor.md`, SHA-256 del zip). |
| `Test-EvidenceIntegrity` | Recalcula los hashes contra el manifiesto: `MODIFIED`, `MISSING`, `UNTRACKED`, `MANIFEST_CHANGED`, `INVALID_PATH`. |
| `New-EvidenceIndex` | Índice Markdown, HTML y JSON con resultado, integridad y hashes; guarda el hash de cada manifiesto como *ancla*. |
| `Get-EvidenceStatus` | `Overdue` / `DueToday` / `UpToDate` / `NotStarted` y qué viene pronto. |
| `Send-EvidenceNotification` | Avisa por **File**, **Smtp**, **Outlook** (borrador por defecto) o **Custom**. |
| `Install-EvidenceSchedule` | Crea tareas del Programador de Windows derivadas del calendario, con `-WhatIf`. |
| `Start-AccessReview` / `Complete-AccessReview` | **Revisión trimestral de accesos** (ver [la sección](#-revisión-trimestral-de-accesos-access-review)). |
| `collectors/*.ps1` | **Plugins** de solo lectura (`iam-unused-credentials`, `backup-verification`, `ec2-keypairs-inventory`, `access-review-aws-iam`). Contrato en [`collectors/README.md`](collectors/README.md); plantilla en `collectors/templates/`. |

## ⚙️ Configuración

`controls.example.json` trae seis controles de ejemplo. La forma de uno, con todo lo nuevo:

```json
{
  "id": "CTRL-001",
  "name": "Credenciales IAM sin uso por más de 90 días",
  "framework": "ISO 27001:2022 A.5.18",
  "frequency": "mensual",
  "day": 1,
  "collector": "iam-unused-credentials",
  "parameters": { "maxAgeDays": 90 },
  "owner": "Equipo de Seguridad",
  "accounts": "all",
  "validity": { "graceDays": 5, "warnDays": 7 },
  "verdict": {
    "rules": [
      { "type": "maxFindings", "severity": ["critical", "high"], "value": 0, "onFail": "noCumple" },
      { "type": "maxFindings", "value": 0, "onFail": "parcial" }
    ]
  }
}
```

| Campo | Significado |
|---|---|
| `id` | Único; letras, números, `.`, `_`, `-`. Es el nombre de la carpeta de evidencia. |
| `frequency` | `diaria`, `semanal`, `mensual`, `trimestral`, `anual` (o su nombre en inglés). |
| `day` | Semanal: `1`–`7` o `"monday"`/`"lunes"`. Mensual, trimestral y anual: `1`–`31` o `"last"`. |
| `month` | Trimestral: mes *dentro del trimestre* (`1`–`3`). Anual: `1`–`12`. |
| `collector` | Nombre del script en `collectors/` (sin `.ps1`). |
| `parameters` | Se entrega tal cual al recolector. |
| `accounts` | `"all"` (cuentas de `accounts.json`) o una lista de ids de 12 dígitos: un control por cuenta. |
| `verdict.rules` | Reglas que deciden Cumple / Parcial / No cumple (ver abajo). Sin reglas → `Sin regla` (no se inventa un "cumple"). |
| `validity` | `graceDays` y `warnDays` propios del control (si no, los de `settings.validity`). |
| `frameworks` | Opcional: referencias propias `{ "iso27001": ["A.5.18"], "soc2": [...], "nistcsf": [...], "cis": [...] }` que pisan la tabla de mapeo. |
| `owner`, `framework`, `description`, `enabled` | Informativos / `false` lo excluye de todo. |

**Reglas de veredicto.** Cada regla puede fallar como `noCumple` (por defecto) o `parcial`. El resultado es el peor de todas.

| `type` | Falla cuando… |
|---|---|
| `maxFindings` (+ `severity` opcional) | hay más de `value` hallazgos netos (de esas severidades: `critical`, `high`, `medium`, `low`, `info`). |
| `minCoveragePct` | la métrica `coveragePct` del recolector es menor que `value`. |
| `maxAgeDays` | la evidencia tiene más de `value` días al evaluar (envejece con el tiempo). |
| `maxMetric` / `minMetric` (+ `metric`) | una métrica del recolector (`failedJobs`, `keys`, …) pasa de / queda por debajo de `value`. |

Una corrida `FAILED` es siempre ❌ (no hubo evidencia). Los **hallazgos netos** son los que quedan después de descontar los exceptuados con excepción vigente.

**Excepciones** (`exceptions.csv`): `ControlId, Resource, Finding, Reason, Requester, Approver, Created, Expires`. `Resource` y `Finding` admiten comodines; `ControlId` admite `*`. Se ignoran (estado *Inválida*) las que no tienen aprobador, no tienen vencimiento o donde solicitante y aprobador son la misma persona.

**Settings** (en `settings` del JSON o, mejor, en `config.psd1`, que pisa al JSON): `collectorsPath`, `exceptionsFile`, `accountsFile`, `frameworkMapFile`, `frameworkCatalogFile`, `assumeRole`, `validity`, `timestamp`, `s3Lock`. Todas las rutas son relativas al calendario.

### Agregar una evidencia

Un recolector de ~50 líneas desde [`collectors/templates/collector-template.ps1`](collectors/templates/collector-template.ps1) + un bloque de config + `-DryRun`. La prueba de contrato (`tests/Collectors.Contract.Tests.ps1`) descubre sola todo recolector nuevo y le exige: nombre = archivo, permisos de solo lectura, hallazgos con clave estable, métricas y fila en la tabla de marcos. Guía completa en [`CONTRIBUTING.md`](CONTRIBUTING.md).

<details>
<summary><b>Estructura del repositorio</b></summary>

```
src/ComplianceEvidence/
  Public/    Invoke-EvidenceRun, Invoke-EvidenceRetry, Get-EvidenceCalendar, Get-EvidenceDueControls,
             Get-EvidenceVerdict, Get-EvidenceEffectiveness, Get-EvidenceValidity, Get-EvidenceException,
             Get-EvidenceFrameworkCoverage, Get-EvidenceDiff, Test-EvidenceChain, New-EvidenceTimestamp,
             Test-EvidenceTimestamp, Publish-EvidenceToS3, Sync-EvidenceAccount, New-EvidenceReport,
             New-EvidencePackage, Test-EvidenceIntegrity, New-EvidenceIndex, Get-EvidenceStatus,
             Send-EvidenceNotification, Install-EvidenceSchedule, Start-/Complete-AccessReview, ...
  Private/   calendario, candado y estado, corrida de un control, veredicto, excepciones, vigencia,
             marcos, diff, custodia (cadena, RFC 3161, S3), cuentas y assume-role, reporte, dry-run, revisión de accesos
collectors/  iam-unused-credentials, backup-verification, ec2-keypairs-inventory, access-review-aws-iam,
             _common.ps1, templates/collector-template.ps1
frameworks/  evidence-map.csv (recolector -> referencias) y catalog.csv (referencias automatizables)
deploy/      evidence-reader-role.yaml (StackSet), central-account-policy.json, evidence-bucket.yaml (opcional)
scripts/     Invoke-Evidence.ps1, Invoke-AccessReview.ps1, Invoke-Tests.ps1, New-AuditorPackage.ps1, Add-Bom.ps1
tests/       Pester 5, offline: calendario, corrida y candado, veredicto, excepciones, vigencia, marcos, diff,
             custodia (cadena, TSA, S3 con mock), cuentas, deploy, reporte y paquete, contrato de recolectores, higiene
examples/    Invoke-Demo.ps1 y sample-output/ (datos ficticios, regenerable); access-review/
controls.example.json · config.example.psd1 · exceptions.example.csv · access-review.example.json
```

Lo que genera una corrida, bajo `-Root`:

```
evidence/<control>/<yyyy-MM-dd>/   archivos del recolector + findings.json + manifest.json   (si repite el día: _2, _3...)
state/                             un JSON por control y período + run.lock + chain.json (cabeza de la cadena)
custody/<control>/<carpeta>/       sello RFC 3161 y recibo de S3 (fuera de la carpeta sellada), si están habilitados
logs/ · index/ · notifications/    bitácoras, índice con hashes y avisos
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

## 🔑 Revisión trimestral de accesos (`access-review`)

Módulo para el control de **revisión de derechos de acceso**: cada trimestre se le pide a los dueños de cada sistema el listado real de cuentas, se **cruza contra el registro fuente** (el *source of truth*: quién debería tener qué) y se obtiene una lista de hallazgos con severidad, acción y responsable. Todo queda sellado con SHA-256 en el mismo `manifest.json` que usan los demás controles, así que `Test-EvidenceIntegrity` y `New-EvidenceIndex` lo verifican e indexan sin cambios.

**Controles que cubre:** ISO/IEC 27001:2022 **A.5.18** (derechos de acceso) y **A.8.2** (accesos privilegiados); SOC 2 **CC6.2** (alta y baja de acceso) y **CC6.3** (revisión y retiro de acceso).

### Flujo

```mermaid
flowchart LR
    CAL[access-review.json<br/>calendario + dueños] --> S[Start-AccessReview<br/>1er lunes feb/may/ago/nov]
    S --> REQ[una solicitud por dueño<br/>.md / .eml / borrador Outlook<br/>plazo: 10 días hábiles]
    REQ --> OWN[los dueños responden<br/>con sus exportaciones CSV]
    COL[collector access-review-aws-iam<br/>solo lectura] -.-> OWN
    OWN --> C[Complete-AccessReview<br/>día del plazo]
    C --> ARC[archiva las respuestas]
    ARC --> DET[detecta cada export<br/>por sus columnas]
    DET --> X[cruce por persona<br/>contra el registro fuente]
    X --> F[reglas de hallazgos<br/>+ seguimiento del ciclo anterior]
    F --> OUT[findings.csv, followup.csv,<br/>cross-check.csv, summary.md]
    OUT --> SEAL[manifest.json SHA-256<br/>al generar]
```

1. **Start** (`Start-AccessReview`): por cada dueño arma **una solicitud** con los sistemas que administra, las columnas que debe traer cada export y la fecha límite (N días hábiles, con feriados configurables). La entrega es intercambiable: `File` (Markdown, portable), `Eml` (`.eml` con `X-Unsent: 1`, se abre como borrador en cualquier cliente) u `Outlook` (borrador por COM, solo Windows). **Nunca envía nada**: un humano revisa y manda. Es idempotente por período (un dueño ya solicitado se salta; `-Force` repite). Con `-CollectAws` también corre el recolector de IAM.
2. **Close** (`Complete-AccessReview`): copia las respuestas de una carpeta a `evidence/<control>/<fecha>/responses` (nunca sobrescribe), **detecta cada export por su contenido** (columnas, no nombre de archivo), cruza, aplica las reglas, hace el **seguimiento del ciclo anterior** (*Corregido* / *Persiste* / *No verificable con estos datos*) y sella la carpeta. Lo que falta o no se reconoce queda como **`NO EVIDENCE`** / `UNRECOGNIZED_FILE`, nunca como "cumple".

```powershell
Import-Module ./src/ComplianceEvidence
Copy-Item access-review.example.json access-review.json      # dueños, sistemas, dominios, calendario

Get-AccessReviewCalendar -ConfigPath ./access-review.json -Year 2027           # fechas de inicio y plazo

# Start: sin -DryRun escribe las solicitudes y las sella (nada se envía)
Start-AccessReview -ConfigPath ./access-review.json -Root D:\evidencias -Provider Eml -DryRun
Start-AccessReview -ConfigPath ./access-review.json -Root D:\evidencias -Provider Eml

# Close: -InputPath = carpeta donde se guardaron las respuestas de los dueños
Complete-AccessReview -ConfigPath ./access-review.json -Root D:\evidencias -InputPath D:\respuestas\2027-Q1
Get-AccessReviewFinding -Path D:\respuestas\2027-Q1 -ConfigPath ./access-review.json   # solo evalúa, no escribe

Test-EvidenceIntegrity -Root D:\evidencias                                       # ¿alguien tocó algo?
./scripts/Invoke-AccessReview.ps1 -Phase Close -Config ./access-review.json -Root D:\evidencias -InputPath D:\respuestas\2027-Q1
./examples/access-review/Invoke-AccessReviewDemo.ps1                             # demo offline con datos ficticios
```

`Complete-AccessReview` deja, bajo `evidence/<control>/<fecha>/`:

| Archivo | Contenido |
|---|---|
| `findings.csv` | Hallazgos con `Id`, `Severity`, `Rule`, `System`, `Subjects`, `Finding`, `Action`, `Owner`, `Source` y tres columnas **vacías** (`Status`, `ClosedOn`, `ClosureEvidence`) para quien los cierre. |
| `followup.csv` | Cada hallazgo del ciclo anterior con su estado hoy y el detalle. |
| `cross-check.csv` | Una fila por persona y sistema: registrado vs. real, y el resultado. |
| `accounts-normalized.csv` | Todas las cuentas leídas, ya normalizadas y con la persona que se les asignó. |
| `summary.md` | Veredicto por sistema (`COMPLIANT`, `FINDINGS`, `NON-COMPLIANT`, `NO EVIDENCE`), hallazgos y seguimiento. |
| `responses/` | Copia exacta de lo recibido. |
| `manifest.json` | SHA-256 de todo lo anterior, calculado **al generar**. Una carpeta sellada no se edita: otra corrida crea `fecha_2`. |

### Qué se detecta (por las columnas)

| Export | Columnas que lo identifican | Ejemplo de sistema |
|---|---|---|
| `registry` | `person`, `status`, `access` (`"Sistema: rol, rol; Sistema: rol"`) | registro de accesos de RR. HH. |
| `directory` | `upn`, `mfa_status` | directorio de identidad / correo |
| `tickets` | `email`, `user_status`, `last_seen_*` | gestor de tickets / wiki |
| `code` | `login`, `tfa_enabled` | alojamiento de código |
| `edge` | `email`, `two_factor` | consola de DNS / CDN |
| `cloud` | `person`, `privileged`, `account`, `type` (`SSO` o `IAM`) | cuentas de nube |
| `root` | `AccountMFAEnabled`, `AccountAccessKeysPresent` | resumen de la cuenta root |

### Reglas de hallazgos

| Severidad | Regla | Qué detecta |
|---|---|---|
| Crítica | `TERMINATED_ACTIVE` | Baja en el registro con la cuenta aún activa. |
| Crítica | `ROOT_NO_MFA` / `ROOT_ACCESS_KEY` | Root sin MFA o con access key. |
| Alta | `NO_MFA` | Cuenta activa sin MFA / 2FA (incluye usuarios IAM con consola). |
| Alta | `ADMIN_DIRECT_NOT_REGISTERED` | Acceso privilegiado asignado directo y no registrado. |
| Alta | `PRIVILEGED_SERVICE_NO_OWNER` | Cuenta de servicio / IAM privilegiada sin responsable. |
| Media | `NOT_IN_REGISTRY` | Cuenta activa que no corresponde a nadie del registro (acceso no registrado en la fuente). |
| Media | `ACCESS_NOT_REGISTERED`, `ADMIN_NOT_REGISTERED` | La persona existe, pero el registro no lista ese sistema o ese rol de administrador. |
| Media | `ADMIN_UNUSED`, `SERVICE_UNUSED` | Administradores o cuentas de servicio sin uso por más de `staleDays` (90). |
| Media | `SERVICE_NO_OWNER` | Cuenta de servicio / IAM sin responsable. |
| Baja | `UNUSED_STALE` | Cuentas sin actividad por más de `staleDays`. |
| Baja | `LEGACY_DOMAIN` | Correo en un dominio antiguo o fuera de los dominios corporativos. |
| Baja | `REGISTERED_NO_ACCOUNT` | El registro lista un sistema pero no se encontró cuenta (¿mapa de personas?). |
| Limitación | `NO_EVIDENCE`, `UNRECOGNIZED_FILE`, `NO_ROOT_SUMMARY` | Falta un export, un archivo no se reconoce o no hay resumen de root: ese sistema **no se evaluó**. |

**Cruce persona a cuenta:** primero un CSV opcional (`-PersonMap`: `pattern` + una columna por sistema; `-` = "no tiene cuenta ahí") y, si no, coincidencia automática por tokens del nombre. Solo se asigna cuando es **única en los dos sentidos**; un caso ambiguo se reporta en vez de adivinarse.

### Configuración (`access-review.example.json`)

```json
{
  "calendar": { "months": [2, 5, 8, 11], "weekday": "monday", "dueBusinessDays": 10, "holidays": [] },
  "rules": { "staleDays": 90, "corporateDomains": ["example.com"], "legacyDomains": ["example.net"] },
  "channel": { "provider": "Eml", "from": "access-review@example.com" },
  "owners": [ { "id": "alice", "name": "Alice Example", "email": "alice@example.com" } ],
  "registry": { "label": "HR access registry", "owner": "carol" },
  "systems": [ { "id": "directory", "label": "Identity directory", "type": "directory", "owner": "alice" } ]
}
```

Un sistema por tipo de export (`directory`, `tickets`, `code`, `edge`, `cloud`). Todos los datos de ejemplo del repositorio son ficticios (`example.com`, Alice y Bob).

### Recolector de AWS (solo lectura)

`collectors/access-review-aws-iam.ps1` produce los exports `cloud` y `root` de una cuenta: usuarios IAM (consola, MFA, keys activas, último uso, etiqueta `owner`, política privilegiada) y el resumen de la cuenta root. Usa `iam:GenerateCredentialReport`, `GetCredentialReport`, `ListAttachedUserPolicies`, `ListUserTags` y `GetAccountSummary`, con la misma capa AWS inyectable que los demás recolectores (y por eso se prueba sin cuenta).

### Límites conocidos

- Los exports se leen como **CSV**; si un sistema solo da captura de pantalla, queda `NO EVIDENCE` hasta que alguien la transcriba.
- El canal `Outlook` solo crea **borradores** y requiere Windows; no lee la bandeja de entrada: las respuestas se guardan en una carpeta y de ahí se archivan.
- El recolector evalúa solo las políticas adjuntas **directo al usuario** IAM (no las de grupos) y no cubre IAM Identity Center (esas asignaciones se entregan en el export `cloud`, tipo `SSO`).
- El sello detecta cambios, no es una firma; para valor legal guarda el hash del `manifest.json` por otra vía (un correo a ti mismo, *object lock*).
- Las reglas son un punto de partida: detectan lo que el export permite ver y no sustituyen la decisión de quien aprueba cada acceso.


## 🔒 Policy mínima de solo lectura

Lo que necesita la identidad **dentro de cada cuenta** (el rol `EvidenceReader` de [`deploy/evidence-reader-role.yaml`](deploy/evidence-reader-role.yaml); también sirve como policy de un *permission set* si prefieres no usar `assume-role`). Es la **unión exacta** de lo que declaran los recolectores; `tests/Deploy.Tests.ps1` falla si la plantilla da un permiso de más o le falta uno.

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
        "iam:GetAccountSummary",
        "iam:ListAttachedUserPolicies",
        "iam:ListUserTags",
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

| Recolector | Acciones |
|---|---|
| `iam-unused-credentials` | `iam:GenerateCredentialReport`, `iam:GetCredentialReport` |
| `backup-verification` | `backup:ListProtectedResources`, `backup:ListBackupJobs` |
| `ec2-keypairs-inventory` | `ec2:DescribeKeyPairs`, `ec2:DescribeInstances` |
| `access-review-aws-iam` | las de IAM de arriba + `iam:ListAttachedUserPolicies`, `iam:ListUserTags`, `iam:GetAccountSummary` |

`iam:GenerateCredentialReport` solicita la generación del informe (no cambia ningún recurso). Cada recolector declara sus permisos en `-Describe` (`RequiredPermissions`). Si recortas la policy, el control afectado queda `FAILED` con el error de AWS.

**La cuenta central** (donde corre el motor) necesita además solo [`organizations:ListAccounts` y `sts:AssumeRole` sobre `role/EvidenceReader`](deploy/central-account-policy.json). Y, **solo si activas la copia inmutable**, `s3:PutObject` y `s3:PutObjectRetention` sobre el prefijo del bucket de custodia.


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
| **Scripts con acentos llevan BOM UTF-8** | Windows PowerShell 5.1 lee los `.ps1` sin BOM como ANSI; una prueba de higiene lo vigila y `scripts/Add-Bom.ps1` lo corrige. |
| **Fechas sin hora son deterministas** | Los recolectores las toman como medianoche UTC y el manifiesto las sella a las 12:00 UTC: resultados, vigencias y ejemplos reproducibles sin depender de la zona horaria. |
| **Pruebas 100 % offline** | Más de 300 pruebas Pester 5 con una capa AWS falsa; la TSA, S3 y Organizations se prueban con `Mock`; incluyen un segundo proceso real que sostiene el candado. Se aíslan de `AWS_PROFILE`/`AWS_DEFAULT_PROFILE` del equipo y `CEE_NO_AWS=1` bloquea la CLI y la red del motor. |
| **El veredicto es declarativo y vive en el config** | Quien audita lee reglas ("hallazgos críticos <= 0", "cobertura >= 95 %"), no código. Sin reglas el resultado es `Sin regla`: el motor no inventa un "cumple". Se guarda en el manifiesto; `Get-EvidenceVerdict` lo re-evalúa a otra fecha. |
| **Hallazgos con clave estable** | Cada recolector devuelve `Resource` + `Finding` (el texto variable va en `Detail`). Sobre esa clave se apoyan las excepciones y el diff; sin ella, "bob sin uso hace 210 días" y "hace 211" serían hallazgos distintos. |
| **Excepciones con aprobador, vencimiento y separación de funciones** | Un riesgo aceptado sin dueño ni fecha es silencio. Vigente descuenta el hallazgo; vencida lo devuelve. Quien solicita no aprueba. |
| **Cadena global, no una por control** | Un solo hilo de manifiestos por raíz: quitar uno del medio o el último se nota. La cabeza vive en `state/chain.json`; anclarla fuera (TSA / S3 Object Lock) cierra el caso de quien controla todo el disco. |
| **Sello y custodia fuera de la carpeta sellada** | El token RFC 3161 y el recibo de S3 se guardan en `custody/`, así no alteran los hashes de la evidencia. Y un fallo ahí no invalida la evidencia. |
| **Una sola escritura en AWS, y solo a tu bucket** | `Publish-EvidenceToS3` solo sabe llamar `aws s3api put-object` (lo rechaza cualquier otra cosa) y está apagado por defecto. Los recolectores siguen siendo de solo lectura. |
| **Multi-cuenta = un control por cuenta** | `accounts: "all"` se expande a `CTRL-001.<cuenta>`; el resto del motor (estado, reintento, veredicto, vigencia, cadena) no necesita saber que hay varias cuentas. |
| **La policy del rol es una prueba, no un texto** | Los permisos que declara cada recolector y la plantilla de CloudFormation se comparan en un test: mínimo privilegio que no se desalinea. |
| **El mapeo a marcos es un CSV** | Tu auditor puede corregirlo sin tocar código; el catálogo es un subconjunto honesto, no una promesa de cobertura total. |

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


<details>
<summary><b>¿Qué diferencia hay entre <code>OK</code> y <code>Cumple</code>?</b></summary>

`OK` es el resultado de la **recolección** (el recolector pudo leer y escribir su evidencia). `Cumple` es el **veredicto**: lo que leyó satisface las reglas que escribiste en `verdict`. Un control puede estar `OK` y *No cumplir*; una corrida `FAILED` es siempre ❌. Un control sin reglas queda `Sin regla`: el motor no inventa un "cumple".
</details>

<details>
<summary><b>¿Quién aprueba las excepciones y cuándo dejan de valer?</b></summary>

Cada fila de `exceptions.csv` necesita **aprobador** y **vencimiento**, y quien solicita no puede aprobar (separación de funciones, A.5.3). Una excepción sin esos datos es *Inválida* y nunca se aplica. Vigente = el hallazgo no cuenta como ❌ (queda registrado en el veredicto con quién lo aprobó y cuándo vence). Al vencer, el hallazgo vuelve a contar y el control vuelve a ❌ sin que nadie tenga que acordarse. `Get-EvidenceException` lista las que vencen pronto.
</details>

<details>
<summary><b>¿Necesito AWS Organizations?</b></summary>

No. `Sync-EvidenceAccount` es una comodidad: sin Organizations escribe `accounts.json` a mano, o lista las cuentas en el control (`"accounts": ["111111111111", "222222222222"]`), o no pongas `accounts` y el control corre en las credenciales actuales.
</details>

<details>
<summary><b>¿Es seguro el <code>assume-role</code>? ¿Y el ExternalId?</b></summary>

El rol solo puede leer metadatos (9 acciones `Describe/List/Get/Generate`) y solo confía en tu cuenta central **con ExternalId**. El ExternalId no se escribe en el repo: `config.psd1` guarda el *nombre* de una variable de entorno (`externalIdEnv`). Las credenciales temporales se ponen en el entorno **solo durante cada llamada** y se restauran después (hay una prueba que lo verifica).
</details>

<details>
<summary><b>¿El sello de tiempo y la copia a S3 son obligatorios? ¿Se sube algo a internet?</b></summary>

No. Ambos están **apagados por defecto** y nada sale de tu equipo si no los habilitas (`settings.timestamp.enabled`, `settings.s3Lock.enabled`). Con el sello, solo se envía a la TSA que tú configuras el **hash** del manifiesto (nunca la evidencia). Con S3, se sube la evidencia a *tu* bucket. Si alguno falla, la evidencia sigue válida y queda un aviso en la bitácora.
</details>

<details>
<summary><b>¿Qué prueba realmente la cadena de manifiestos?</b></summary>

Que nadie editó, borró ni reordenó un manifiesto sin que se note (`Test-EvidenceChain`: `GAP`, `BROKEN`, `HEAD_MISMATCH`) y, con `-Deep`, que tampoco tocó los archivos. **No** protege contra quien controle *todo* el disco y reescriba la cadena entera: para eso ancla la cabeza fuera (sello RFC 3161 o S3 Object Lock). `Test-EvidenceTimestamp` comprueba que el token es de ese manifiesto; la firma de la TSA se valida con `openssl ts -verify`.
</details>

<details>
<summary><b>¿Qué cubre realmente el mapeo a ISO, SOC 2, NIST y CIS?</b></summary>

Un **subconjunto** de cada marco: las referencias que se pueden evidenciar de forma automática desde AWS (catálogo de 27 referencias). El mapeo es referencial y está en CSV para que tu auditor lo ajuste. Las referencias sin ningún control salen como `SinCobertura`: es una lista de huecos, no un certificado.
</details>

<details>
<summary><b>¿Qué pasa con las evidencias de la versión anterior?</b></summary>

Siguen verificando con `Test-EvidenceIntegrity`. En la cadena cuentan como `Legacy` (no rompen nada) y el veredicto se calcula con los hallazgos del manifiesto si no existe `findings.json`.
</details>

## 🗺️ Roadmap

Lo que **no** está hecho todavía (ordenado por valor):

| Idea | Por qué |
|---|---|
| Runner fuera del PC (ECS/CodeBuild con cron y rol por cuenta) | Hoy un equipo apagado o una sesión vencida = sin evidencia; el reintento lo recupera pero no lo evita. |
| Plantilla de tareas para Linux (systemd/cron) | `Install-EvidenceSchedule` solo conoce el Programador de Windows. |
| Más recolectores de ejemplo (CloudTrail, Config, GuardDuty, S3 público) con su mapeo | Hoy hay tres de AWS más el de revisión de accesos. |
| Tablero de cobertura (HTML) control × evidencia × estado × vigencia | El reporte ya lo tiene en tablas; falta la vista de un vistazo. |
| Verificación nativa de la firma del sello RFC 3161 | Hoy se revisa el hash localmente y la firma con `openssl ts -verify`. |
| Notificaciones por Teams / Slack / SES como proveedores incluidos | Hoy: File, SMTP, Outlook y `Custom`. |
| Inventario incremental (diario con diff, completo mensual) | Para recolectores caros. |
| Ejecución de cuentas en paralelo | Hoy se recorren en serie. |


## 📈 En uso real

Nació para automatizar las evidencias de un sistema de gestión ISO 27001 en una empresa con varias cuentas AWS: revisiones periódicas que antes se hacían a mano, con carpetas y capturas. Esta versión es una reescritura genérica y abierta de ese flujo: las mismas ideas (calendario, candado, reintento, sello de hashes, aviso de vencidos), sin nada específico de ninguna organización.

---

<div align="center">

Hecho por **Hector Lau** · automatización de infraestructura en la nube con PowerShell

</div>

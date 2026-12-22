# Reporte de cumplimiento - Acme Corp

Periodo: **2026-10** (2026-10-01 a 2026-10-31) | Corte: 2026-10-06

**Veredictos (última evidencia de cada control):** ✅ Cumple: 1 | ⚠️ Parcial: 1 | ❌ No cumple: 2 | ⚪ Sin regla: 0
**Vigencia:** Vigentes 3 | Por vencer 0 | VENCIDAS 1 | Sin evidencia 2
**Cadena de custodia:** Valid (6 eslabones, 0 anteriores a la cadena)

## Veredicto por control

| Control | Nombre | Veredicto | Fecha | Vigencia | Reglas que fallan | Exceptuados |
|---|---|---|---|---|---|---|
| CTRL-001 | Credenciales IAM sin uso por más de 90 días | ❌ No cumple | 2026-10-01 | Vigente (hasta 2026-11-06) | hallazgos critical/high <= 0; hallazgos <= 0; 2 hallazgo(s) vuelven a contar: su excepción venció | 2 |
| CTRL-002 | Respaldos: trabajos fallidos del mes anterior | ⚠️ Parcial | 2026-10-02 | Vigente (hasta 2026-11-07) | failedJobs <= 0 | 0 |
| CTRL-003 | Inventario de llaves SSH de EC2 | ❌ No cumple | 2026-10-01 | Vigente (hasta 2027-01-11) | cobertura >= 90%; hallazgos <= 0 | 0 |
| CTRL-004 | Respaldos: frescura de los últimos puntos de recuperación | ✅ Cumple | 2026-10-02 | VENCIDA (hasta 2026-10-04) |  | 0 |

## Eficacia por control (cláusula 9.1)

| Control | Evaluaciones | Cumple | Parcial | No cumple | Eficacia | Última |
|---|---|---|---|---|---|---|
| CTRL-001 | 1 | 0 | 0 | 1 | ░░░░░░░░░░ 0% | NoCumple |
| CTRL-002 | 1 | 0 | 1 | 0 | ░░░░░░░░░░ 0% | Parcial |
| CTRL-003 | 1 | 0 | 0 | 1 | ░░░░░░░░░░ 0% | NoCumple |
| CTRL-004 | 3 | 1 | 1 | 1 | ███░░░░░░░ 33.3% | Parcial |

## Cobertura por marco

| Marco | Referencias | Con evidencia | Cobertura | Cumple | Parcial | No cumple | Vencida | Sin evidencia | Sin cobertura |
|---|---|---|---|---|---|---|---|---|---|
| ISO 27001:2022 Anexo A | 9 | 6 | ███████░░░ 66.7% | 0 | 0 | 5 | 1 | 0 | 3 |
| SOC 2 (TSC) | 7 | 5 | ███████░░░ 71.4% | 0 | 0 | 3 | 2 | 0 | 2 |
| NIST CSF 2.0 | 5 | 3 | ██████░░░░ 60% | 0 | 0 | 2 | 1 | 0 | 2 |
| CIS AWS Foundations v3 | 6 | 1 | ██░░░░░░░░ 16.7% | 0 | 0 | 1 | 0 | 0 | 5 |

_El mapeo evidencia -> referencia es referencial (frameworks/evidence-map.csv) y el catálogo es un subconjunto automatizable de cada marco, no el marco completo. Valídelo con su auditor._

### ISO 27001:2022 Anexo A

| Referencia | Título | Estado | Controles |
|---|---|---|---|
| A.5.15 | Control de acceso | SinCobertura |  |
| A.5.16 | Gestión de identidades | NoCumple | CTRL-001, CTRL-005 |
| A.5.17 | Información de autenticación | NoCumple | CTRL-003, CTRL-006 |
| A.5.18 | Derechos de acceso | NoCumple | CTRL-001, CTRL-005 |
| A.8.2 | Derechos de acceso privilegiados | NoCumple | CTRL-001, CTRL-005 |
| A.8.5 | Autenticación segura | SinCobertura |  |
| A.8.13 | Respaldo de la información | Vencida | CTRL-002, CTRL-004 |
| A.8.15 | Registro de eventos | SinCobertura |  |
| A.8.24 | Uso de criptografía | NoCumple | CTRL-003, CTRL-006 |

### SOC 2 (TSC)

| Referencia | Título | Estado | Controles |
|---|---|---|---|
| CC6.1 | Acceso lógico: controles de seguridad sobre activos protegidos | NoCumple | CTRL-001, CTRL-003, CTRL-005, CTRL-006 |
| CC6.2 | Registro y autorización de usuarios antes de dar credenciales | NoCumple | CTRL-001, CTRL-005 |
| CC6.3 | Altas, cambios y bajas de acceso según el menor privilegio | NoCumple | CTRL-001, CTRL-005 |
| CC6.6 | Protección contra amenazas fuera de los límites del sistema | SinCobertura |  |
| CC7.2 | Monitoreo de anomalías y eventos de seguridad | SinCobertura |  |
| A1.2 | Protecciones ambientales, respaldos e infraestructura de recuperación | Vencida | CTRL-002, CTRL-004 |
| A1.3 | Pruebas de los procedimientos de recuperación | Vencida | CTRL-002, CTRL-004 |

### NIST CSF 2.0

| Referencia | Título | Estado | Controles |
|---|---|---|---|
| PR.AA-01 | Identidades y credenciales gestionadas | NoCumple | CTRL-001, CTRL-003, CTRL-005, CTRL-006 |
| PR.AA-05 | Permisos de acceso con menor privilegio | NoCumple | CTRL-001, CTRL-005 |
| PR.DS-01 | Confidencialidad de los datos en reposo | SinCobertura |  |
| PR.DS-11 | Respaldos creados, protegidos, mantenidos y probados | Vencida | CTRL-002, CTRL-004 |
| DE.CM-01 | Monitoreo de redes y servicios de red | SinCobertura |  |

### CIS AWS Foundations v3

| Referencia | Título | Estado | Controles |
|---|---|---|---|
| 1.4 | Sin llave de acceso en la cuenta raíz | SinCobertura |  |
| 1.5 | MFA habilitado en la cuenta raíz | SinCobertura |  |
| 1.10 | MFA para todos los usuarios IAM con contraseña de consola | SinCobertura |  |
| 1.12 | Credenciales sin uso por 45 días o más deshabilitadas | NoCumple | CTRL-001, CTRL-005 |
| 1.14 | Llaves de acceso rotadas cada 90 días o menos | SinCobertura |  |
| 3.1 | CloudTrail habilitado en todas las regiones | SinCobertura |  |

## Qué cambió desde la corrida anterior

| Control | Fecha | Anterior | Nuevos | Resueltos | Persisten | Empeoraron | Cobertura |
|---|---|---|---|---|---|---|---|
| CTRL-001 | 2026-10-01 | (primera) | 4 | 0 | 0 | 0 |  |
| CTRL-002 | 2026-10-02 | (primera) | 2 | 0 | 0 | 0 |  |
| CTRL-003 | 2026-10-01 | (primera) | 2 | 0 | 0 | 0 |  |
| CTRL-004 | 2026-10-02 | 2026-10-02 | 0 | 1 | 0 | 0 | +20.0 pts |

## Excepciones (riesgos aceptados)

| Control | Recurso | Hallazgo | Estado | Vence | Aprobador | Motivo |
|---|---|---|---|---|---|---|
| CTRL-001 | bob | console-password-unused | Vencida | 2026-10-05 | Ana Pérez | Licencia prolongada autorizada por Recursos Humanos |
| CTRL-001 | svc-backup | access-key-1-unused | Vencida | 2026-10-05 | Ana Pérez | Llave de un job anual de respaldo; se rotará con el cambio de proveedor |
| CTRL-001 | ci-deployer | access-key-1-unused | Vigente | 2026-12-31 | Ana Pérez | Llave de respaldo del pipeline; se elimina en la migración (ticket SEC-114) |
| CTRL-001 | contractor-* | * | Vigente | 2027-03-31 | Ana Pérez | Contratista con acceso estacional documentado en el contrato |
| CTRL-003 | us-east-1/web-legacy | key-needs-rotation | Inválida: Requester y Approver son la misma persona | 2026-12-31 | Luis Gómez | Migración a ed25519 en curso (ticket SEC-101); inválida: quien solicita no puede aprobar |

## Evidencias del periodo

| Fecha | Control | Resultado | Veredicto guardado | Manifiesto |
|---|---|---|---|---|
| 2026-10-01 | CTRL-001 | OK | ✅ Cumple | [manifest.json](evidence/CTRL-001/2026-10-01/manifest.json) |
| 2026-10-01 | CTRL-003 | OK | ❌ No cumple | [manifest.json](evidence/CTRL-003/2026-10-01/manifest.json) |
| 2026-10-01 | CTRL-004 | FAILED | ❌ No cumple | [manifest.json](evidence/CTRL-004/2026-10-01/manifest.json) |
| 2026-10-02 | CTRL-002 | OK | ⚠️ Parcial | [manifest.json](evidence/CTRL-002/2026-10-02/manifest.json) |
| 2026-10-02 | CTRL-004 | OK | ⚠️ Parcial | [manifest.json](evidence/CTRL-004/2026-10-02/manifest.json) |
| 2026-10-02 | CTRL-004 | OK | ✅ Cumple | [manifest.json](evidence/CTRL-004/2026-10-02_2/manifest.json) |

## Cadena de custodia

- Estado: **Valid**, eslabones: 6, cabeza (SHA-256 del último manifiesto): `9bb433e737bdff94592273c1f7e0f36b05e213579072138c0052041e3e40ed21`
- Verificar: `Test-EvidenceChain -Root <raíz> -Deep` (recalcula los hashes de todos los archivos y la cadena entre manifiestos).
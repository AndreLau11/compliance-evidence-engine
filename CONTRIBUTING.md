# Cómo contribuir (y cómo agregar una evidencia nueva)

El diseño busca que **agregar una evidencia sea un cambio pequeño y revisable**: un recolector de ~50 líneas, un bloque de config y cero cambios al motor.

## Agregar una evidencia en 5 pasos

1. **Copie la plantilla**: `collectors/templates/collector-template.ps1` -> `collectors/<mi-evidencia>.ps1`. Cambie solo lo marcado con `CAMBIE` (nombre, permisos, qué lee, qué hallazgos produce). La plantilla ya funciona: revisa MFA y llaves de la cuenta raíz.
2. **Declare los permisos** en `RequiredPermissions` (acciones de solo lectura) y agréguelos a `deploy/evidence-reader-role.yaml`. La prueba `tests/Deploy.Tests.ps1` exige que la policy sea *exactamente* la unión de lo que declaran los recolectores: ni de menos ni de más.
3. **Agregue un bloque de config** en su calendario (ejemplo en `controls.example.json`):

   ```json
   {
     "id": "CTRL-007",
     "name": "Cuenta raíz sin llaves y con MFA",
     "frequency": "mensual", "day": 1,
     "collector": "mi-evidencia",
     "owner": "Equipo de Seguridad",
     "verdict": { "rules": [ { "type": "maxFindings", "severity": ["critical"], "value": 0 } ] }
   }
   ```

   Reglas de `verdict`: `maxFindings` (con `severity` opcional), `minCoveragePct`, `maxAgeDays`, `maxMetric`, `minMetric`; cada una con `onFail`: `noCumple` (por defecto) o `parcial`.
4. **Mapéela a los marcos** con una fila en `frameworks/evidence-map.csv` (ISO 27001, SOC 2, NIST CSF, CIS) y, si hace falta, agregue la referencia a `frameworks/catalog.csv`.
5. **Pruébela sin tocar AWS**:

   ```powershell
   Invoke-EvidenceRun -CalendarPath .\controls.json -ControlId CTRL-007 -DryRun
   ```

   `-DryRun` no llama a AWS ni escribe en disco: muestra el recolector, los permisos, las reglas del veredicto, la vigencia, los marcos y los **problemas y advertencias** del bloque (recolector inexistente, sin reglas, sin mapeo, multi-cuenta sin ExternalId).

## La prueba de plantilla

`tests/Collectors.Contract.Tests.ps1` descubre **todos** los archivos de `collectors/` y les exige el contrato:

- `-Describe` devuelve `Name` (igual al archivo), `Version` `x.y.z` y `RequiredPermissions` de solo lectura.
- Declara los parámetros del contrato y solo usa operaciones `describe-/list-/get-`.
- Devuelve `FindingItems` (con clave estable `Resource` + `Finding`) y `Metrics`.
- Tiene fila en la tabla de marcos.

Además ejecuta la plantilla de punta a punta (recolector -> evidencia -> veredicto -> cadena) con una capa de AWS simulada. Para su recolector, agregue un `Describe` con respuestas simuladas en `tests/Collectors.Tests.ps1` (hay ejemplos de los tres recolectores incluidos).

## Reglas del repositorio

- **Ninguna prueba toca AWS ni la red.** Use `New-FakeAws` de `tests/TestHelpers.ps1` o `Mock` de Pester. `CEE_NO_AWS=1` bloquea la CLI y las llamadas de red del motor.
- **Solo datos ficticios**: organización "Acme Corp", cuentas `111111111111` / `222222222222` / `123456789012`, dominios `example.com`, nombres genéricos ("Ana Pérez"). `tests/Hygiene.Tests.ps1` lo verifica; sus términos propios van en `tests/forbidden.local.txt` (ignorado por git, una regex por línea).
- **Scripts con acentos llevan BOM UTF-8** (Windows PowerShell 5.1 los lee como ANSI si no): `./scripts/Add-Bom.ps1`.
- **Solo lectura en los recolectores.** La única escritura del motor es la copia opcional a S3 con Object Lock (`Publish-EvidenceToS3`), y solo a su propio bucket de custodia.
- Corra la suite completa antes de proponer cambios: `./scripts/Invoke-Tests.ps1` (Pester 5.7.1, Windows PowerShell 5.1 y PowerShell 7).

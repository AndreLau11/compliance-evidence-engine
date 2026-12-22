# deploy/: lo que hay que crear en AWS (todo opcional salvo el rol)

Todo con datos ficticios: cuenta central `111111111111`, organización "Acme Corp".

| Archivo | Para qué | ¿Obligatorio? |
|---|---|---|
| `evidence-reader-role.yaml` | Rol de **solo lectura** `EvidenceReader` en cada cuenta (StackSet). Confía en la cuenta central con **ExternalId**. | Sí, para el modo multi-cuenta |
| `central-account-policy.json` | Lo único que necesita la identidad que corre el motor: listar cuentas y asumir ese rol. | Sí, para el modo multi-cuenta |
| `evidence-bucket.yaml` | Bucket con **S3 Object Lock** para la copia inmutable de las evidencias. | No (apagado por defecto) |

## Por qué un rol por cuenta y no un usuario con llaves

- Sin llaves de larga duración: el motor pide credenciales temporales con `sts:AssumeRole` en cada corrida.
- Mínimo privilegio: la policy es **la lista exacta de acciones que usan los recolectores** (9 acciones `Describe/List/Get/Generate`). La prueba `tests/Deploy.Tests.ps1` falla si un recolector pide un permiso que la plantilla no tiene, o si la plantilla da uno que ningún recolector usa.
- `ExternalId` obligatorio en la confianza: evita el problema del *confused deputy* si la cuenta central se comparte con otras herramientas.

## Paso a paso

1. **Genere un ExternalId** largo y aleatorio. Guárdelo en una variable de entorno del runner (`CEE_EXTERNAL_ID`), **no** en el repositorio.
2. **Despliegue el rol en todas las cuentas** como StackSet desde la cuenta de administración (o administrador delegado) de la organización:

   ```bash
   aws cloudformation create-stack-set \
     --stack-set-name evidence-reader \
     --template-body file://deploy/evidence-reader-role.yaml \
     --capabilities CAPABILITY_NAMED_IAM \
     --permission-model SERVICE_MANAGED \
     --auto-deployment Enabled=true,RetainStacksOnAccountRemoval=false \
     --parameters ParameterKey=CentralAccountId,ParameterValue=111111111111 \
                  ParameterKey=ExternalId,ParameterValue="$CEE_EXTERNAL_ID"

   aws cloudformation create-stack-instances \
     --stack-set-name evidence-reader \
     --deployment-targets OrganizationalUnitIds=ou-xxxx-xxxxxxxx \
     --regions us-east-1
   ```

   El rol es global (IAM): basta una región. Con `--auto-deployment`, las cuentas nuevas lo reciben solas.
3. **Dé a la identidad central** (el rol del runner o su usuario SSO) la policy de `central-account-policy.json`.
4. **Copie `config.example.psd1` a `config.psd1`** junto al calendario y ajuste `assumeRole` (`roleName`, `externalIdEnv`).
5. **Descubra las cuentas** y corra:

   ```powershell
   Sync-EvidenceAccount -CalendarPath .\controls.json          # organizations list-accounts -> accounts.json
   Invoke-EvidenceRun   -CalendarPath .\controls.json -Root .\cee-data
   ```

   Un control con `"accounts": "all"` se expande a un control por cuenta (`CTRL-001.111111111111`, ...). Cada uno tiene su evidencia, su veredicto y su vigencia.

## Copia inmutable en S3 (opcional)

1. Cree el bucket (cuenta central): `aws cloudformation deploy --template-file deploy/evidence-bucket.yaml --stack-name evidence-lock --parameter-overrides BucketName=acme-evidence-lock-111111111111`.
2. En `config.psd1`, ponga `s3Lock.enabled = $true` y el nombre del bucket. La identidad central necesita `s3:PutObject` y `s3:PutObjectRetention` sobre `arn:aws:s3:::<bucket>/evidence/*`.
3. Cada evidencia sellada se sube con `aws s3api put-object --object-lock-mode COMPLIANCE --object-lock-retain-until-date ... --checksum-sha256 ...`. En modo `COMPLIANCE` nadie, ni la cuenta raíz, puede borrarla hasta que venza la retención. Para probarlo antes sin riesgo use `GOVERNANCE`, o `Publish-EvidenceToS3 -DryRun` que solo imprime los comandos.

Costo: las llamadas de lectura de los recolectores no tienen cargo relevante; el almacenamiento S3 de unos MB al mes cuesta centavos. Es una estimación de orden de magnitud, no una medición: revise su factura.

## Qué NO hace este rol

No puede crear, modificar ni borrar nada, ni leer el contenido de datos de negocio (S3, bases de datos, secretos): solo metadatos de IAM (informe de credenciales), AWS Backup y EC2 (pares de llaves e instancias).

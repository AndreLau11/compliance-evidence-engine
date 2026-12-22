# Configuración PROPIA de la organización (cuentas, rol, rutas, sello de tiempo, S3).
# Copie este archivo como config.psd1 junto al calendario de controles: el motor lo lee solo y sus claves
# pisan a las de "settings" del JSON. config.psd1 está en .gitignore: lo suyo no se versiona.
# Las cuentas y dominios de este ejemplo son ficticios.
@{
    organization   = 'Acme Corp'

    # Rutas relativas a la carpeta del calendario
    accountsFile   = 'accounts.json'      # lo escribe Sync-EvidenceAccount (o lo arma usted a mano)
    exceptionsFile = 'exceptions.csv'     # excepciones con vencimiento y aprobador

    # Multi-cuenta: el motor entra a cada cuenta con sts assume-role al rol de solo lectura (deploy/evidence-reader-role.yaml)
    assumeRole     = @{
        roleName        = 'EvidenceReader'
        externalIdEnv   = 'CEE_EXTERNAL_ID'     # NOMBRE de la variable de entorno que guarda el ExternalId (no lo escriba aquí)
        durationSeconds = 3600
        # awsProfile    = 'central'              # perfil de la identidad central, si no usa las credenciales del entorno
    }

    # Vigencia de la evidencia: válida hasta = corrida + frecuencia + gracia
    validity       = @{
        warnDays  = 7
        graceDays = @{ Daily = 1; Weekly = 2; Monthly = 5; Quarterly = 10; Annual = 30 }
    }

    # OPCIONAL, apagado por defecto: sello de tiempo RFC 3161 del manifiesto
    timestamp      = @{
        enabled = $false
        url     = 'https://tsa.example.com/tsr'
    }

    # OPCIONAL, apagado por defecto: copia inmutable en S3 con Object Lock (bucket de deploy/evidence-bucket.yaml)
    s3Lock         = @{
        enabled       = $false
        bucket        = 'acme-evidence-lock-123456789012'
        prefix        = 'evidence'
        mode          = 'COMPLIANCE'     # o GOVERNANCE
        retentionDays = 2555             # 7 años
        region        = 'us-east-1'
    }
}

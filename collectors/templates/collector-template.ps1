[CmdletBinding()]
param(
    [hashtable]$Parameters = @{},
    [string]$OutputDirectory,
    [datetime]$Now = (Get-Date),
    [scriptblock]$AwsInvoker,
    [switch]$Describe
)
<#
.SYNOPSIS
    PLANTILLA de recolector: copie este archivo a collectors/<nombre>.ps1 y cambie solo lo marcado con "CAMBIE".
.DESCRIPTION
    Este ejemplo funciona tal cual: revisa la cuenta raíz con iam:GetAccountSummary
    (¿tiene MFA?, ¿tiene llaves de acceso?), que es lo que piden CIS AWS 1.4 y 1.5.

    Contrato de un recolector (lo verifica tests/Collectors.Contract.Tests.ps1 para TODOS los archivos de collectors/):
      1. Con -Describe devuelve Name (igual al nombre del archivo), Version (x.y.z) y RequiredPermissions (acciones IAM de solo lectura).
      2. Sin -Describe escribe sus archivos en -OutputDirectory y devuelve UN objeto con
           Summary       texto de una línea
           Findings      número de hallazgos
           FindingItems  lista de { Resource; Finding; Severity; Detail } con claves ESTABLES entre corridas
                         (Resource + Finding identifican el hallazgo; el texto variable va en Detail)
           Metrics       hashtable con números (coveragePct es la que usan las reglas minCoveragePct)
      3. Solo llama a AWS con Invoke-CollectorAws y operaciones describe-/list-/get-: la capa lo rechaza si no.
      4. Nunca escribe fuera de -OutputDirectory.
    Severity: critical | high | medium | low | info.
#>
$ErrorActionPreference = 'Stop'
if ($Describe) {
    return [pscustomobject]@{
        Name                = 'collector-template'                                  # CAMBIE: igual al nombre del archivo
        Version             = '1.0.0'
        Description         = 'Cuenta raíz: MFA activo y sin llaves de acceso.'    # CAMBIE
        RequiredPermissions = @('iam:GetAccountSummary')                            # CAMBIE: todas las acciones que use
    }
}
. (Join-Path $PSScriptRoot '_common.ps1')
if (-not $OutputDirectory) { throw '-OutputDirectory is required.' }
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$call = @{ Invoker = $AwsInvoker; Region = [string](Get-CollectorParam $Parameters 'region' ''); AwsProfile = [string](Get-CollectorParam $Parameters 'awsProfile' '') }

# 1) CAMBIE: lea lo que necesite (solo describe-/list-/get-)
$resp = Invoke-CollectorAws -Service 'iam' -Operation 'get-account-summary' @call
$sum = $resp.SummaryMap

# 2) CAMBIE: convierta lo leído en hallazgos con clave estable
$items = New-Object System.Collections.ArrayList
if ([int]$sum.AccountMFAEnabled -ne 1) { [void]$items.Add([pscustomobject]@{ Resource = 'root'; Finding = 'root-mfa-disabled'; Severity = 'critical'; Detail = 'la cuenta raíz no tiene MFA' }) }
if ([int]$sum.AccountAccessKeysPresent -gt 0) { [void]$items.Add([pscustomobject]@{ Resource = 'root'; Finding = 'root-access-key-present'; Severity = 'critical'; Detail = ('{0} llave(s) de acceso de la raíz' -f $sum.AccountAccessKeysPresent) }) }

# 3) Escriba la evidencia (CSV y un resumen legible)
$rows = @($items.ToArray())
Write-CollectorCsv -Path (Join-Path $OutputDirectory 'root-account.csv') -Rows $rows -Columns @('Resource', 'Finding', 'Severity', 'Detail')
$summary = if ($rows.Count -eq 0) { 'cuenta raíz: MFA activo y sin llaves de acceso' } else { 'cuenta raíz: {0} hallazgo(s)' -f $rows.Count }
Write-CollectorText -Path (Join-Path $OutputDirectory 'summary.md') -Text ("# Cuenta raíz`n`n**" + $summary + '**')

# 4) Devuelva el objeto del contrato
[pscustomobject]@{
    Summary      = $summary
    Findings     = $rows.Count
    FindingItems = $rows
    Metrics      = @{ rootMfaEnabled = [int]$sum.AccountMFAEnabled; rootAccessKeys = [int]$sum.AccountAccessKeysPresent; coveragePct = $(if ($rows.Count -eq 0) { 100 } else { 0 }) }
}

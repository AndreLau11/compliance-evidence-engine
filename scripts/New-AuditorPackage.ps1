<#
.SYNOPSIS
    Paquete para el auditor con un comando: zip por periodo con índice, manifiestos, veredictos, mapeo y cadena.
.EXAMPLE
    ./scripts/New-AuditorPackage.ps1 -CalendarPath ./controls.json -Root D:\evidencias -Period 2026-Q4 -OutDir D:\paquetes
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CalendarPath,
    [Parameter(Mandatory)][string]$Period,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Root = './cee-data',
    [datetime]$Date = (Get-Date)
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path (Join-Path (Join-Path $PSScriptRoot '..') 'src') 'ComplianceEvidence/ComplianceEvidence.psd1') -Force
$chain = Test-EvidenceChain -Root $Root -Deep
if ($chain.Status -eq 'Broken') {
    Write-Warning ('La cadena de custodia está ROTA; el paquete la reportará así. Problemas: ' + ($chain.Problems -join ' | '))
}
$pkg = New-EvidencePackage -CalendarPath $CalendarPath -Root $Root -Period $Period -OutDir $OutDir -Date $Date
Write-Host ('Paquete: {0}' -f $pkg.ZipPath)
Write-Host ('SHA-256: {0}' -f $pkg.Sha256)
Write-Host ('{0} evidencias, cadena {1}' -f $pkg.Evidence, $pkg.Chain)
if ($chain.Status -eq 'Broken') { exit 2 }

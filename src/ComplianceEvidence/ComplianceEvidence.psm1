# ComplianceEvidence module loader. Compatible with Windows PowerShell 5.1 and PowerShell 7+.
Set-StrictMode -Off
$script:CeeModuleRoot = $PSScriptRoot
$script:CeeModuleVersion = '1.0.0'

$private = @(Get-ChildItem -Path (Join-Path $PSScriptRoot 'Private') -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object Name)
$public = @(Get-ChildItem -Path (Join-Path $PSScriptRoot 'Public') -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object Name)
foreach ($f in @($private + $public)) { . $f.FullName }

Export-ModuleMember -Function ($public | ForEach-Object { $_.BaseName })

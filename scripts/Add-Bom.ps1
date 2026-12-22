<#
.SYNOPSIS
    Agrega BOM UTF-8 a los scripts de PowerShell con caracteres no ASCII (Windows PowerShell 5.1 los lee como ANSI si no lo llevan).
#>
[CmdletBinding()]
param([string]$Path)
if (-not $Path) { $Path = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) '..' }
$enc = New-Object System.Text.UTF8Encoding($true)
foreach ($f in Get-ChildItem -LiteralPath $Path -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' -and $_.FullName -notmatch '[\\/]\.git[\\/]' }) {
    $b = [IO.File]::ReadAllBytes($f.FullName)
    $non = $false; foreach ($x in $b) { if ($x -gt 127) { $non = $true; break } }
    $bom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
    if ($non -and -not $bom) {
        [IO.File]::WriteAllText($f.FullName, [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8), $enc)
        Write-Host ('BOM agregado: ' + $f.Name)
    }
}

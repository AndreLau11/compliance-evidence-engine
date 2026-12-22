# Multi-cuenta: lista de cuentas (descubierta con AWS Organizations o escrita a mano) y assume-role a un rol de solo lectura.

function Resolve-CeeSettingPath {
    param($Settings, [string]$Name, [string]$BaseDir)
    if (-not $Settings -or -not $Settings.ContainsKey($Name) -or -not $Settings[$Name]) { return '' }
    $p = [string]$Settings[$Name]
    if ([IO.Path]::IsPathRooted($p)) { return $p }
    return (Join-Path $BaseDir $p)
}

# Lee settings.accountsFile (JSON: [{ "id": "111111111111", "name": "..." }]) que escribe Sync-EvidenceAccount.
function Get-CeeAccountList {
    param($Settings, [string]$BaseDir)
    $file = Resolve-CeeSettingPath -Settings $Settings -Name 'accountsFile' -BaseDir $BaseDir
    if (-not $file) { throw "Se pidió accounts = 'all' pero no hay settings.accountsFile." }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "No existe el archivo de cuentas '$file'. Ejecute Sync-EvidenceAccount." }
    $data = Read-CeeJson -Path $file
    $list = @($data)
    if ($data.PSObject.Properties['accounts']) { $list = @($data.accounts) }
    return @($list | Where-Object { $_ } | ForEach-Object { @{ id = [string]$_.id; name = [string]$_.name } })
}

function Sync-EvidenceAccount {
    <#
    .SYNOPSIS
        Descubre las cuentas de la organización (AWS Organizations: list-accounts) y escribe la lista que usa el calendario.
    .DESCRIPTION
        Llama a organizations list-accounts (solo lectura) con la identidad central, se queda con las cuentas ACTIVE
        y escribe un JSON { accounts: [ { id, name } ] } en -OutFile (por defecto settings.accountsFile del calendario).
        Un control con "accounts": "all" se expande entonces a un control por cuenta; el motor entra a cada una
        con sts assume-role al rol de solo lectura (EvidenceReader, ver deploy/) usando un ExternalId.
        -Include / -Exclude filtran por id de cuenta; -ExcludeNamePattern por nombre (comodines).
        No necesita Organizations quien tenga pocas cuentas: puede escribir accounts.json a mano o poner
        "accounts": ["111111111111", "222222222222"] en el control.
    .PARAMETER AwsInvoker
        Scriptblock que reemplaza la llamada a AWS (pruebas): devuelve { Accounts = @(...) }.
    #>
    [CmdletBinding()]
    param(
        [string]$CalendarPath,
        [string]$OutFile,
        [string]$AwsProfile,
        [string[]]$Include,
        [string[]]$Exclude,
        [string[]]$ExcludeNamePattern,
        [scriptblock]$AwsInvoker
    )
    if (-not $OutFile) {
        if (-not $CalendarPath) { throw 'Indique -OutFile o -CalendarPath (settings.accountsFile).' }
        $cal = Get-EvidenceCalendar -Path $CalendarPath -NoAccountExpansion
        $OutFile = Resolve-CeeSettingPath -Settings $cal.Settings -Name 'accountsFile' -BaseDir $cal.BaseDir
        if (-not $OutFile) { throw 'El calendario no define settings.accountsFile.' }
    } else {
        $OutFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
    }
    $resp = $null
    if ($AwsInvoker) { $resp = & $AwsInvoker -Service 'organizations' -Operation 'list-accounts' -Arguments @{} -Region 'us-east-1' -AwsProfile $AwsProfile }
    else { $resp = Invoke-CeeOrganizationsListAccounts -AwsProfile $AwsProfile }
    $accounts = New-Object System.Collections.ArrayList
    foreach ($a in @($resp.Accounts)) {
        if ($null -eq $a) { continue }
        $id = [string]$a.Id; $name = [string]$a.Name
        if ($id -notmatch '^\d{12}$') { continue }
        if ($a.PSObject.Properties['Status'] -and [string]$a.Status -ne 'ACTIVE') { continue }
        if ($Include -and ($Include -notcontains $id)) { continue }
        if ($Exclude -and ($Exclude -contains $id)) { continue }
        $skip = $false
        foreach ($pat in @($ExcludeNamePattern)) { if ($pat -and $name -like $pat) { $skip = $true } }
        if ($skip) { continue }
        [void]$accounts.Add([ordered]@{ id = $id; name = $name })
    }
    $sorted = @($accounts.ToArray() | Sort-Object { $_.id })
    Write-CeeJson -Path $OutFile -Object ([ordered]@{ schemaVersion = 1; source = 'organizations:ListAccounts'; accounts = $sorted })
    return @($sorted | ForEach-Object { [pscustomobject]$_ })
}

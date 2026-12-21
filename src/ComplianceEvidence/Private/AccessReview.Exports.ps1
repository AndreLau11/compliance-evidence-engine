# Access review: detection of exports BY CONTENT (columns, not file names) and normalisation into one account model.
# ASCII only (Windows PowerShell 5.1 reads BOM-less files as ANSI).
#
# Export types and the columns that identify them (case-insensitive):
#   registry   person, status, access                     the source of truth (HR access registry)
#   cloud      person, privileged, account, type          cloud accounts (SSO assignments and local IAM users)
#   directory  upn, mfa_status                            identity directory / email suite
#   code       login, tfa_enabled                         source hosting organisation
#   tickets    email, user_status, last_seen*             ticketing / wiki suite
#   edge       email, two_factor                          DNS / CDN / edge console
#   root       accountmfaenabled, accountaccesskeyspresent   cloud root account summary (one row per account)

# Files this tool writes itself (never treated as inputs).
$script:ArGeneratedNames = '(?i)^((findings|followup|cross-check|accounts-normalized|requests)\.csv|summary\.md|manifest.*|person-map.*)$'

function ConvertTo-ArNorm {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $d = $Text.ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD)
    return ($d -replace '\p{Mn}', '')
}

function Get-ArTokens {
    param([string]$Text)
    return @((ConvertTo-ArNorm $Text) -split '[^a-z0-9]+' | Where-Object { $_.Length -ge 2 })
}

function Get-ArKindByColumns {
    param([string[]]$Columns)
    $c = @($Columns | ForEach-Object { ([string]$_).ToLowerInvariant().Trim() })
    $has = { param($n) $c -contains $n }
    if ((& $has 'person') -and (& $has 'status') -and (& $has 'access')) { return 'registry' }
    if ((& $has 'accountmfaenabled') -and (& $has 'accountaccesskeyspresent')) { return 'root' }
    if ((& $has 'person') -and (& $has 'privileged') -and (& $has 'account') -and (& $has 'type')) { return 'cloud' }
    if ((& $has 'upn') -and (& $has 'mfa_status')) { return 'directory' }
    if ((& $has 'login') -and (& $has 'tfa_enabled')) { return 'code' }
    if ((& $has 'email') -and (& $has 'user_status') -and (@($c | Where-Object { $_ -like 'last_seen*' }).Count -gt 0)) { return 'tickets' }
    if ((& $has 'email') -and (& $has 'two_factor')) { return 'edge' }
    return ''
}

# Header of a CSV file as lower-case names. Never throws (an unreadable file simply has no columns).
function Get-ArCsvColumns {
    param([string]$Path)
    try {
        $first = Import-Csv -LiteralPath $Path -Encoding UTF8 | Select-Object -First 1
        if ($first) { return @($first.PSObject.Properties.Name | ForEach-Object { $_.ToLowerInvariant().Trim() }) }
        $line = Get-Content -LiteralPath $Path -TotalCount 1 -Encoding UTF8
        if ($line) { return @(($line -split ',') | ForEach-Object { $_.Trim().Trim('"').ToLowerInvariant() } | Where-Object { $_ }) }
    } catch { }
    return @()
}

function ConvertTo-ArDate {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    $t = ([string]$Value).Trim()
    if ($t -eq '' -or $t -match '^(never|n/a|none|null|-|no_information)$') { return $null }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    $d = [datetime]::MinValue
    foreach ($f in 'yyyy-MM-dd', 'yyyy-MM-ddTHH:mm:ssZ', 'yyyy-MM-dd HH:mm:ss', 'yyyy-MM-ddTHH:mm:ss', 'dd MMM yyyy', 'd MMM yyyy', 'dd/MM/yyyy') {
        if ([datetime]::TryParseExact($t, $f, $inv, $styles, [ref]$d)) { return $d }
    }
    if ([datetime]::TryParse($t, $inv, $styles, [ref]$d)) { return $d }
    return $null
}

# Rows as hashtables with lower-case keys, so the adapters do not care about header case.
function ConvertTo-ArRows {
    param($Rows)
    $out = New-Object System.Collections.ArrayList
    foreach ($r in @($Rows)) {
        $h = @{}
        foreach ($p in $r.PSObject.Properties) { $h[$p.Name.ToLowerInvariant().Trim()] = [string]$p.Value }
        [void]$out.Add($h)
    }
    return @($out.ToArray())
}

function Get-ArField {
    param([hashtable]$Row, [string]$Name)
    if ($Row.ContainsKey($Name) -and $null -ne $Row[$Name]) { return ([string]$Row[$Name]).Trim() }
    return ''
}

# $true / $false / $null (unknown) from the usual yes/no spellings.
function ConvertTo-ArBool {
    param([string]$Value)
    $v = ([string]$Value).Trim().ToLowerInvariant()
    if ($v -match '^(true|yes|y|si|on|enabled|enforced|1|active)$') { return $true }
    if ($v -match '^(false|no|n|off|disabled|none|0|inactive)$') { return $false }
    return $null
}

# Date in the file name (yyyy-MM-dd) or last write time: picks the newest export when there are several of one kind.
function Get-ArFileDate {
    param($File)
    $m = [regex]::Match([string]$File.Name, '(20\d\d)-(\d\d)-(\d\d)')
    if ($m.Success) { try { return (New-Object DateTime ([int]$m.Groups[1].Value), ([int]$m.Groups[2].Value), ([int]$m.Groups[3].Value)) } catch { } }
    return [datetime]$File.Modified
}

function New-ArAccount {
    param([string]$System, [string]$Id, [string]$Name = '', [string]$Email = '', [bool]$Active = $true, $Mfa = $null,
        [bool]$Admin = $false, [bool]$AdminDirect = $false, [string]$AdminDetail = '', $LastSeen = $null, [bool]$SeenKnown = $false,
        $IdleOverride = $null, [string]$Kind = 'user', [string]$Owner = '', [string]$Groups = '', [string]$Detail = '')
    return [pscustomobject]@{
        System = $System; Id = $Id; Name = $Name; Email = $Email; Active = $Active; Mfa = $Mfa; Admin = $Admin
        AdminDirect = $AdminDirect; AdminDetail = $AdminDetail; LastSeen = $LastSeen; SeenKnown = $SeenKnown
        IdleOverride = $IdleOverride; Kind = $Kind; Owner = $Owner; Groups = $Groups; Detail = $Detail; Person = ''
    }
}

function Test-ArServiceName {
    param([string]$Id, [string]$Pattern)
    if (-not $Pattern) { return $false }
    return ([string]$Id -match $Pattern)
}

# One adapter per export type: rows -> normalised accounts.
function ConvertTo-ArAccounts {
    param([Parameter(Mandatory)][string]$System, [Parameter(Mandatory)][string]$Type, [Parameter(Mandatory)]$Rows, [string]$ServicePattern = '')
    $out = New-Object System.Collections.ArrayList
    switch ($Type) {
        'directory' {
            foreach ($r in $Rows) {
                $upn = (Get-ArField $r 'upn').ToLowerInvariant(); if (-not $upn) { continue }
                $blocked = ConvertTo-ArBool (Get-ArField $r 'blocked')
                $adminRole = Get-ArField $r 'admin_role'
                $isAdmin = ($adminRole -ne '' -and $adminRole -notmatch '^(n/a|none|no|-)$')
                $mfa = ConvertTo-ArBool (Get-ArField $r 'mfa_status')
                $kind = 'user'
                if ((Get-ArField $r 'type') -match '^(service|shared|bot)' -or (Test-ArServiceName $upn $ServicePattern)) { $kind = 'service' }
                $last = ConvertTo-ArDate (Get-ArField $r 'last_sign_in')
                $detail = 'MFA {0}' -f $(if ($null -eq $mfa) { 'unknown' } elseif ($mfa) { 'on' } else { 'OFF' })
                if ($isAdmin) { $detail += '; admin: ' + $adminRole }
                [void]$out.Add((New-ArAccount -System $System -Id $upn -Name (Get-ArField $r 'display_name') -Email $upn -Active (-not [bool]$blocked) -Mfa $mfa `
                            -Admin $isAdmin -AdminDetail $adminRole -LastSeen $last -SeenKnown $r.ContainsKey('last_sign_in') -Kind $kind -Owner (Get-ArField $r 'owner') -Detail $detail))
            }
        }
        'tickets' {
            $lastCol = ''
            if (@($Rows).Count -gt 0) { $lastCol = [string](@($Rows[0].Keys | Where-Object { $_ -like 'last_seen*' } | Sort-Object)[0]) }
            foreach ($r in $Rows) {
                $email = (Get-ArField $r 'email').ToLowerInvariant(); if (-not $email) { continue }
                $orgRole = Get-ArField $r 'org_role'
                $isAdmin = ($orgRole -ne '' -and $orgRole -notmatch '^(none|n/a|member|user|-)$')
                $kind = 'user'; if (Test-ArServiceName $email $ServicePattern) { $kind = 'service' }
                $last = $null; if ($lastCol) { $last = ConvertTo-ArDate (Get-ArField $r $lastCol) }
                $detail = 'status {0}' -f (Get-ArField $r 'user_status'); if ($isAdmin) { $detail += '; org role: ' + $orgRole }
                [void]$out.Add((New-ArAccount -System $System -Id $email -Name (Get-ArField $r 'name') -Email $email -Active ((Get-ArField $r 'user_status') -match '^active') -Mfa $null `
                            -Admin $isAdmin -AdminDetail $orgRole -LastSeen $last -SeenKnown ($lastCol -ne '') -Kind $kind -Owner (Get-ArField $r 'owner') -Groups (Get-ArField $r 'groups') -Detail $detail))
            }
        }
        'code' {
            foreach ($r in $Rows) {
                $login = Get-ArField $r 'login'; if (-not $login) { continue }
                $role = Get-ArField $r 'role'
                $mfa = ConvertTo-ArBool (Get-ArField $r 'tfa_enabled')
                $kind = 'user'; if (Test-ArServiceName $login $ServicePattern) { $kind = 'service' }
                $detail = '{0}; 2FA {1}' -f $role, $(if ($null -eq $mfa) { 'unknown' } elseif ($mfa) { 'on' } else { 'OFF' })
                [void]$out.Add((New-ArAccount -System $System -Id $login.ToLowerInvariant() -Name (Get-ArField $r 'name') -Email (Get-ArField $r 'email').ToLowerInvariant() -Active $true -Mfa $mfa `
                            -Admin ($role -match '^(owner|admin)') -AdminDetail $role -Kind $kind -Owner (Get-ArField $r 'owner') -Detail $detail))
            }
        }
        'edge' {
            foreach ($r in $Rows) {
                $email = (Get-ArField $r 'email').ToLowerInvariant(); if (-not $email) { continue }
                $super = ConvertTo-ArBool (Get-ArField $r 'super_admin')
                $mfa = ConvertTo-ArBool (Get-ArField $r 'two_factor')
                $status = Get-ArField $r 'status'
                $active = -not ($status -match '^(inactive|disabled|removed|suspended)')
                $detail = 'super admin {0}; 2FA {1}' -f $(if ($super) { 'yes' } else { 'no' }), $(if ($null -eq $mfa) { 'unknown' } elseif ($mfa) { 'on' } else { 'OFF' })
                [void]$out.Add((New-ArAccount -System $System -Id $email -Name (Get-ArField $r 'name') -Email $email -Active $active -Mfa $mfa `
                            -Admin ([bool]$super) -AdminDetail $(if ($super) { 'super admin' } else { '' }) -Kind $(if (Test-ArServiceName $email $ServicePattern) { 'service' } else { 'user' }) -Owner (Get-ArField $r 'owner') -Detail $detail))
            }
        }
        'cloud' {
            # SSO assignments: one account per person (direct vs group-based assignments matter for the rules).
            $sso = @($Rows | Where-Object { (Get-ArField $_ 'type') -match '^sso$' })
            $byPerson = @{}
            $order = New-Object System.Collections.ArrayList
            foreach ($r in $sso) {
                $p = Get-ArField $r 'person'; if (-not $p) { continue }
                $k = $p.ToLowerInvariant()
                if (-not $byPerson.ContainsKey($k)) { $byPerson[$k] = New-Object System.Collections.ArrayList; [void]$order.Add($k) }
                [void]$byPerson[$k].Add($r)
            }
            foreach ($k in $order) {
                $pr = @($byPerson[$k])
                $name = Get-ArField $pr[0] 'person'
                $priv = @($pr | Where-Object { (ConvertTo-ArBool (Get-ArField $_ 'privileged')) -eq $true })
                $privDirect = @($priv | Where-Object { (Get-ArField $_ 'origin') -match '^direct' })
                $groups = @($pr | Where-Object { (Get-ArField $_ 'origin') -match '^group' } | ForEach-Object { (Get-ArField $_ 'origin') -replace '^group\s*', '' } | Sort-Object -Unique)
                $dtxt = @($privDirect | ForEach-Object { '{0} (direct) in {1}' -f (Get-ArField $_ 'access'), (Get-ArField $_ 'account') })
                $detail = 'groups: {0}' -f $(if ($groups.Count) { $groups -join ', ' } else { '-' })
                if ($dtxt.Count) { $detail += '; privileged: ' + ($dtxt -join '; ') }
                [void]$out.Add((New-ArAccount -System $System -Id $k -Name $name -Active $true -Admin ($priv.Count -gt 0) -AdminDirect ($privDirect.Count -gt 0) `
                            -AdminDetail ($dtxt -join '; ') -Groups ($groups -join ', ') -Detail $detail))
            }
            # Local IAM users: not people. They need an owner.
            foreach ($r in @($Rows | Where-Object { (Get-ArField $_ 'type') -match '^iam$' })) {
                $name = Get-ArField $r 'person'; if (-not $name) { $name = Get-ArField $r 'id' }
                if (-not $name) { continue }
                $console = ConvertTo-ArBool (Get-ArField $r 'console')
                $mfa = $null; if ($console -eq $true) { $mfa = ConvertTo-ArBool (Get-ArField $r 'mfa'); if ($null -eq $mfa) { $mfa = $false } }
                $isPriv = ((ConvertTo-ArBool (Get-ArField $r 'privileged')) -eq $true)
                $idle = $null; $dv = Get-ArField $r 'days_unused'; if ($dv -match '^\d+$') { $idle = [int]$dv }
                $last = ConvertTo-ArDate (Get-ArField $r 'last_used')
                $keys = Get-ArField $r 'active_keys'; if ($keys -eq '') { $keys = '0' }
                $detail = 'IAM user in {0}; console {1}; MFA {2}; active keys {3}' -f (Get-ArField $r 'account'), $(if ($console) { 'yes' } else { 'no' }), $(if ($null -eq $mfa) { 'n/a' } elseif ($mfa) { 'on' } else { 'OFF' }), $keys
                [void]$out.Add((New-ArAccount -System $System -Id ('iam:' + (Get-ArField $r 'account').ToLowerInvariant() + ':' + $name.ToLowerInvariant()) -Name $name -Active $true -Mfa $mfa -Admin $isPriv `
                            -AdminDetail $(if ($isPriv) { 'privileged policy' } else { '' }) -LastSeen $last -SeenKnown $true -IdleOverride $idle -Kind 'iam' -Owner (Get-ArField $r 'owner') -Detail $detail))
            }
        }
    }
    return @($out.ToArray())
}

# Registry: person, status, access ("System: role, role; System: role").
function ConvertTo-ArRegistry {
    param([Parameter(Mandatory)]$Rows)
    $out = New-Object System.Collections.ArrayList
    foreach ($r in $Rows) {
        $name = Get-ArField $r 'person'; if (-not $name) { continue }
        $status = Get-ArField $r 'status'
        $map = @{}
        foreach ($seg in ((Get-ArField $r 'access') -split ';')) {
            $s = $seg.Trim(); if (-not $s) { continue }
            $i = $s.IndexOf(':')
            if ($i -lt 0) { $map[(ConvertTo-ArKey $s)] = @(); continue }
            $key = ConvertTo-ArKey $s.Substring(0, $i)
            $roles = @($s.Substring($i + 1) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $map[$key] = $roles
        }
        [void]$out.Add([pscustomobject]@{
                Person = $name; Status = $status; Terminated = [bool]($status -match '^(terminated|inactive|offboarded|left|removed)')
                Access = $map; AccessText = (Get-ArField $r 'access'); Tokens = @(Get-ArTokens $name)
            })
    }
    return @($out.ToArray())
}

function ConvertTo-ArKey {
    param([string]$Text)
    return ((ConvertTo-ArNorm $Text) -replace '[^a-z0-9]', '')
}

# Latest export of each kind from a folder + parsed data. Never invents anything: a missing kind is reported as NO EVIDENCE.
function Import-ArData {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Config, [Parameter(Mandatory)][datetime]$Today)
    $files = @(Find-AccessReviewExport -Path $Path)
    $sources = [ordered]@{}
    $kinds = @('registry') + @($Config.systems | ForEach-Object { $_.type }) + @('root')
    foreach ($kind in $kinds) {
        $c = @($files | Where-Object { $_.Kind -eq $kind } | Sort-Object { Get-ArFileDate $_ } -Descending)
        if ($c.Count -eq 0) {
            $sources[$kind] = @{ Status = 'NO EVIDENCE'; File = ''; Path = ''; Detail = "No file with the columns of a '$kind' export in the folder."; Others = @() }
        } else {
            $sources[$kind] = @{ Status = 'OK'; File = $c[0].Name; Path = $c[0].Path; Detail = ''; Others = @($c | Select-Object -Skip 1 | ForEach-Object { $_.Name }) }
        }
    }
    $data = [ordered]@{ Today = $Today; Path = $Path; Files = $files; Sources = $sources; Registry = @(); Accounts = @(); Root = @() }
    $accounts = New-Object System.Collections.ArrayList
    foreach ($kind in $kinds) {
        $src = $sources[$kind]
        if ($src.Status -ne 'OK') { continue }
        try {
            $rows = @(ConvertTo-ArRows (Import-Csv -LiteralPath $src.Path -Encoding UTF8))
            if ($kind -eq 'registry') { $data.Registry = @(ConvertTo-ArRegistry $rows); continue }
            if ($kind -eq 'root') { $data.Root = @($rows); continue }
            $sys = @($Config.systems | Where-Object { $_.type -eq $kind })[0]
            foreach ($a in @(ConvertTo-ArAccounts -System $sys.id -Type $kind -Rows $rows -ServicePattern ([string]$Config.rules.serviceAccountPattern))) { [void]$accounts.Add($a) }
        } catch { $src.Status = 'READ ERROR'; $src.Detail = $_.Exception.Message }
    }
    $data.Accounts = @($accounts.ToArray())
    return [pscustomobject]$data
}

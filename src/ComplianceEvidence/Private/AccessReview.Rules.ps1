# Access review: person to account matching, the findings rules and the follow-up of the previous cycle.
# ASCII only (Windows PowerShell 5.1 reads BOM-less files as ANSI).

# severity + the action each rule asks for
$script:ArRuleInfo = @{
    TERMINATED_ACTIVE              = @{ Severity = 'Critical'; Action = 'Disable the account and review the activity after the termination date. Confirm the date with HR.' }
    ROOT_NO_MFA                    = @{ Severity = 'Critical'; Action = 'Enable MFA on the root account now and keep its credentials in escrow.' }
    ROOT_ACCESS_KEY                = @{ Severity = 'Critical'; Action = 'Delete the root access key and use roles instead.' }
    NO_MFA                         = @{ Severity = 'High'; Action = 'Enforce MFA / 2FA, or remove the account. Ask the owner to enable it and turn on the organisation-level requirement.' }
    ADMIN_DIRECT_NOT_REGISTERED    = @{ Severity = 'High'; Action = 'Confirm the need with management; remove the direct privileged assignment or record it in the registry.' }
    PRIVILEGED_SERVICE_NO_OWNER    = @{ Severity = 'High'; Action = 'Assign an owner and scope the permissions; disable and delete it if nobody claims it.' }
    ADMIN_NOT_REGISTERED           = @{ Severity = 'Medium'; Action = 'Record the administrator role in the registry, or remove it if it is not needed.' }
    NOT_IN_REGISTRY                = @{ Severity = 'Medium'; Action = 'Identify the person and their manager; register the access or remove the account.' }
    ACCESS_NOT_REGISTERED          = @{ Severity = 'Medium'; Action = 'Record the access in the registry or remove it if it is not needed.' }
    ADMIN_UNUSED                   = @{ Severity = 'Medium'; Action = 'Confirm that the administrator role is still needed; if not, remove it.' }
    SERVICE_NO_OWNER               = @{ Severity = 'Medium'; Action = 'Assign an owner (a tag or an entry in the registry); delete the accounts nobody claims.' }
    SERVICE_UNUSED                 = @{ Severity = 'Medium'; Action = 'Disable, and after confirming with the integration owner, delete.' }
    UNUSED_STALE                   = @{ Severity = 'Low'; Action = 'Confirm that the people still need the access; remove it otherwise.' }
    LEGACY_DOMAIN                  = @{ Severity = 'Low'; Action = 'Confirm the domain is still under company control and migrate the accounts to the corporate domain.' }
    REGISTERED_NO_ACCOUNT          = @{ Severity = 'Low'; Action = 'Check the person map (the account may belong to this person under another name) or clean the registry.' }
    NO_EVIDENCE                    = @{ Severity = 'Limitation'; Action = 'Obtain the export from the owner, save it in the cycle folder and run the close phase again.' }
    UNRECOGNIZED_FILE              = @{ Severity = 'Limitation'; Action = 'Check whether it is a valid export (columns) or rename / move it.' }
    NO_ROOT_SUMMARY                = @{ Severity = 'Limitation'; Action = 'Add the root account summary (collector access-review-aws-iam produces it) to the cycle folder.' }
}

function Import-ArPersonMap {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    return @(ConvertTo-ArRows (Import-Csv -LiteralPath $Path -Encoding UTF8) | Where-Object { $_['pattern'] -and -not ([string]$_['pattern']).StartsWith('#') })
}

function Get-ArAccountTokenSets {
    param($Account)
    $sets = New-Object System.Collections.ArrayList
    $local = ([string]$Account.Id) -replace '@.*$', ''
    $emailLocal = ([string]$Account.Email) -replace '@.*$', ''
    foreach ($text in @($local, $emailLocal, [string]$Account.Name)) {
        $t = @(Get-ArTokens $text)
        if ($t.Count -ge 2) { [void]$sets.Add($t) }
    }
    return @($sets.ToArray())
}

# Person -> account per system. An override map (CSV: pattern + one column per system id; "-" = no account) wins over the automatic match.
# Automatic: every token (2+ letters) of the account name / address is a token of the person's name, and the match is
# unique in BOTH directions (one person for the account and one account for the person); anything else is "ambiguous"
# and stays unmatched, so it is reported instead of being guessed.
function Resolve-ArPersons {
    param($Registry, $Accounts, $Systems, $Map = @())
    foreach ($a in $Accounts) { $a.Person = '' }
    $result = [ordered]@{}
    $rowFor = @{}
    foreach ($p in $Registry) {
        $result[$p.Person] = @{}
        $rowFor[$p.Person] = $null
        foreach ($m in $Map) { if ($p.Person -match [string]$m['pattern']) { $rowFor[$p.Person] = $m; break } }
    }
    foreach ($sys in $Systems) {
        $sid = [string]$sys.id
        $col = $sid.ToLowerInvariant()
        $users = @($Accounts | Where-Object { $_.System -eq $sid -and $_.Kind -eq 'user' })
        $assigned = @{}
        $claimed = @{}
        foreach ($p in $Registry) {
            $row = $rowFor[$p.Person]
            if (-not $row -or -not $row.ContainsKey($col) -or [string]$row[$col] -eq '') { continue }
            $ov = [string]$row[$col]
            if ($ov -eq '-') { $assigned[$p.Person] = [pscustomobject]@{ Account = $null; How = 'map (no account)' }; continue }
            $acc = @($users | Where-Object { $_.Id -eq $ov.ToLowerInvariant() })[0]
            if ($acc -and -not $claimed.ContainsKey($acc.Id)) { $claimed[$acc.Id] = $p.Person; $assigned[$p.Person] = [pscustomobject]@{ Account = $acc; How = 'map' } }
        }
        $free = @($users | Where-Object { -not $claimed.ContainsKey($_.Id) })
        $accOfPerson = @{}; $personsOfAccount = @{}
        foreach ($p in $Registry) {
            if ($assigned.ContainsKey($p.Person)) { continue }
            foreach ($a in $free) {
                $hit = $false
                foreach ($set in @(Get-ArAccountTokenSets $a)) {
                    if (@($set | Where-Object { $p.Tokens -notcontains $_ }).Count -eq 0) { $hit = $true; break }
                }
                if (-not $hit) { continue }
                if (-not $accOfPerson.ContainsKey($p.Person)) { $accOfPerson[$p.Person] = @() }
                $accOfPerson[$p.Person] += $a
                if (-not $personsOfAccount.ContainsKey($a.Id)) { $personsOfAccount[$a.Id] = @() }
                $personsOfAccount[$a.Id] += $p.Person
            }
        }
        foreach ($p in $Registry) {
            if ($assigned.ContainsKey($p.Person)) { continue }
            $c = @(); if ($accOfPerson.ContainsKey($p.Person)) { $c = @($accOfPerson[$p.Person]) }
            if ($c.Count -eq 1 -and @($personsOfAccount[$c[0].Id]).Count -eq 1) { $assigned[$p.Person] = [pscustomobject]@{ Account = $c[0]; How = 'automatic' } }
            elseif ($c.Count -ge 1) { $assigned[$p.Person] = [pscustomobject]@{ Account = $null; How = 'ambiguous' } }
            else { $assigned[$p.Person] = [pscustomobject]@{ Account = $null; How = 'none' } }
        }
        foreach ($p in $Registry) {
            $x = $assigned[$p.Person]
            if ($x.Account) { $x.Account.Person = $p.Person }
            $result[$p.Person][$sid] = $x
        }
    }
    return $result
}

function Get-ArRegisteredRoles {
    param($Person, $System)
    foreach ($k in @((ConvertTo-ArKey $System.id), (ConvertTo-ArKey $System.label))) {
        if ($Person.Access.ContainsKey($k)) { return , @($Person.Access[$k]) }
    }
    return $null
}

function Test-ArAdminRole {
    param($Roles)
    return (@($Roles | Where-Object { [string]$_ -match 'admin|owner|super|root|privileged' }).Count -gt 0)
}

# Days since the account was last seen; $null when the export has no such data; 99999 = never.
function Get-ArIdleDays {
    param($Account, [datetime]$Today)
    if ($Account.LastSeen) { return [int][math]::Floor(($Today.Date - ([datetime]$Account.LastSeen).Date).TotalDays) }
    if ($null -ne $Account.IdleOverride) { return [int]$Account.IdleOverride }
    if ($Account.SeenKnown) { return 99999 }
    return $null
}

function Format-ArIdle {
    param($Days)
    if ($null -eq $Days) { return 'n/a' }
    if ($Days -ge 99999) { return 'never seen' }
    return ('{0} d' -f $Days)
}

function Format-ArList {
    param([string[]]$Items, [int]$Max = 8)
    $a = @($Items | Where-Object { $_ })
    if ($a.Count -le $Max) { return ($a -join ', ') }
    return ((@($a | Select-Object -First $Max) -join ', ') + (' (+{0} more)' -f ($a.Count - $Max)))
}

function Get-ArEmailDomain {
    param($Account)
    $e = [string]$Account.Email
    if (-not $e -and ([string]$Account.Id) -match '@') { $e = [string]$Account.Id }
    if ($e -match '@(.+)$') { return $Matches[1].ToLowerInvariant() }
    return ''
}

function Get-ArAccountLabel {
    param($Account)
    if ($Account.Kind -eq 'iam' -or -not $Account.Name -or $Account.Name -eq $Account.Id) { return [string]$(if ($Account.Name) { $Account.Name } else { $Account.Id }) }
    return ('{0} ({1})' -f $Account.Name, $Account.Id)
}

# The whole evaluation: cross-check by person, findings, verdict per system. Pure: reads $Data, touches nothing.
function Invoke-ArAnalysis {
    param([Parameter(Mandatory)]$Data, [Parameter(Mandatory)]$Config, $Map = @(), [Parameter(Mandatory)][datetime]$Today)
    $period = Get-ArPeriod $Today
    $stale = [int]$Config.rules.staleDays
    $all = New-Object System.Collections.ArrayList
    $ownerName = { param($id) if ($id -and $Config.ownerMap.ContainsKey([string]$id)) { return [string]$Config.ownerMap[[string]$id].name } else { return 'unassigned' } }
    $regOwner = & $ownerName $Config.registry.owner
    $add = {
        param([string]$Rule, [string]$System, $Subjects, [string]$Text, [string]$Owner, [string]$Source)
        $info = $script:ArRuleInfo[$Rule]
        [void]$all.Add([pscustomobject]@{
                Id = ''; Severity = $info.Severity; Rule = $Rule; System = $System; Subjects = @($Subjects | Where-Object { $_ })
                Finding = $Text; Action = $info.Action; Owner = $Owner; Source = $Source
            })
    }
    $hasRegistry = ($Data.Sources['registry'].Status -eq 'OK' -and @($Data.Registry).Count -gt 0)
    $systems = @($Config.systems)

    # ---- evidence limitations
    if (-not $hasRegistry) {
        $detail = $Data.Sources['registry'].Detail
        & $add 'NO_EVIDENCE' 'registry' @('registry') ("No usable export of the $($Config.registry.label) ($($Data.Sources['registry'].Status)). The comparison against the source of truth was NOT performed; only the rules that need no registry ran. $detail".Trim()) $regOwner ''
    }
    foreach ($sys in $systems) {
        $src = $Data.Sources[$sys.type]
        if ($src.Status -ne 'OK') {
            & $add 'NO_EVIDENCE' $sys.id @($sys.id) ("No usable export of $($sys.label) ($($src.Status)). The system was NOT evaluated. $($src.Detail)".Trim()) (& $ownerName $sys.owner) ''
        }
    }
    foreach ($f in @($Data.Files | Where-Object { $_.Status -eq 'UNRECOGNIZED' })) {
        & $add 'UNRECOGNIZED_FILE' 'files' @($f.Name) ("File not recognised and not used: $($f.Name). $($f.Detail)") $regOwner ''
    }
    $cloud = @($systems | Where-Object { $_.type -eq 'cloud' })[0]
    if ($cloud -and $Data.Sources['cloud'].Status -eq 'OK' -and $Data.Sources['root'].Status -ne 'OK') {
        & $add 'NO_ROOT_SUMMARY' $cloud.id @('root') 'No root account summary in the cycle folder: root MFA and root access keys were not checked.' (& $ownerName $cloud.owner) ''
    }
    if ($cloud -and $Data.Sources['root'].Status -eq 'OK') {
        foreach ($r in @($Data.Root)) {
            $nm = Get-ArField $r 'account'; if (-not $nm) { $nm = Get-ArField $r 'profile' }
            $own = & $ownerName $cloud.owner
            if ((Get-ArField $r 'accountmfaenabled') -eq '0') {
                & $add 'ROOT_NO_MFA' $cloud.id @($nm) "The root account of $nm has NO MFA (get-account-summary: AccountMFAEnabled = 0)." $own $Data.Sources['root'].File
            }
            $keys = Get-ArField $r 'accountaccesskeyspresent'
            if ($keys -match '^\d+$' -and [int]$keys -gt 0) {
                & $add 'ROOT_ACCESS_KEY' $cloud.id @($nm) "The root account of $nm has an ACTIVE access key (get-account-summary: AccountAccessKeysPresent = $keys)." $own $Data.Sources['root'].File
            }
        }
    }

    # ---- person <-> account
    $match = [ordered]@{}
    $okSystems = @($systems | Where-Object { $Data.Sources[$_.type].Status -eq 'OK' })
    if ($hasRegistry) { $match = Resolve-ArPersons -Registry $Data.Registry -Accounts $Data.Accounts -Systems $okSystems -Map $Map }
    $personByName = @{}; foreach ($p in $Data.Registry) { $personByName[$p.Person] = $p }

    $cross = New-Object System.Collections.ArrayList
    foreach ($sys in $okSystems) {
        $src = $Data.Sources[$sys.type].File
        $own = & $ownerName $sys.owner
        $accs = @($Data.Accounts | Where-Object { $_.System -eq $sys.id })
        $personOf = { param($a) if ($a.Person -and $personByName.ContainsKey($a.Person)) { return $personByName[$a.Person] } else { return $null } }

        $terminated = @(); $noMfa = @(); $adminDirect = @(); $adminOther = @(); $notInReg = @(); $notRegAccess = @(); $noAccount = @()
        foreach ($a in $accs) {
            $p = & $personOf $a
            $isTerm = ($p -and $p.Terminated)
            if ($a.Active -and $isTerm) { $terminated += $a }
            if ($a.Active -and $a.Mfa -eq $false -and -not $isTerm) { $noMfa += $a }
            if ($hasRegistry -and $a.Active -and $a.Kind -eq 'user') {
                if (-not $p) { $notInReg += $a }
                elseif (-not $isTerm) {
                    $roles = Get-ArRegisteredRoles -Person $p -System $sys
                    if ($null -eq $roles) { $notRegAccess += $a }
                    if ($a.Admin -and -not (Test-ArAdminRole $roles)) { if ($a.AdminDirect) { $adminDirect += $a } else { $adminOther += $a } }
                }
            }
        }
        if ($terminated.Count) { & $add 'TERMINATED_ACTIVE' $sys.id @($terminated | ForEach-Object { $_.Id }) ("Terminated in the registry but the account is still ACTIVE in $($sys.label): " + (Format-ArList @($terminated | ForEach-Object { Get-ArAccountLabel $_ })) + '.') $own $src }
        if ($noMfa.Count) { & $add 'NO_MFA' $sys.id @($noMfa | ForEach-Object { $_.Id }) ("$($noMfa.Count) active account(s) without MFA / 2FA in $($sys.label): " + (Format-ArList @($noMfa | ForEach-Object { Get-ArAccountLabel $_ })) + '.') $own $src }
        if ($adminDirect.Count) { & $add 'ADMIN_DIRECT_NOT_REGISTERED' $sys.id @($adminDirect | ForEach-Object { $_.Id }) ("Privileged access assigned DIRECTLY and not recorded in the registry ($($sys.label)): " + (Format-ArList @($adminDirect | ForEach-Object { '{0} - {1}' -f $_.Name, $_.AdminDetail })) + '.') $regOwner $src }
        if ($adminOther.Count) { & $add 'ADMIN_NOT_REGISTERED' $sys.id @($adminOther | ForEach-Object { $_.Id }) ("Administrator in $($sys.label) and the registry does not record an administrator role: " + (Format-ArList @($adminOther | ForEach-Object { '{0} ({1})' -f (Get-ArAccountLabel $_), $_.AdminDetail })) + '.') $regOwner $src }
        if ($notInReg.Count) { & $add 'NOT_IN_REGISTRY' $sys.id @($notInReg | ForEach-Object { $_.Id }) ("$($notInReg.Count) active account(s) in $($sys.label) that match nobody in the registry: " + (Format-ArList @($notInReg | ForEach-Object { Get-ArAccountLabel $_ })) + '.') $regOwner $src }
        if ($notRegAccess.Count) { & $add 'ACCESS_NOT_REGISTERED' $sys.id @($notRegAccess | ForEach-Object { $_.Id }) ("People with an account in $($sys.label) whose registry entry does not list that system: " + (Format-ArList @($notRegAccess | ForEach-Object { Get-ArAccountLabel $_ })) + '.') $regOwner $src }

        # unused, service accounts, legacy domain (terminated people are already covered by TERMINATED_ACTIVE)
        $live = @($accs | Where-Object { $p = & $personOf $_; $_.Active -and -not ($p -and $p.Terminated) })
        $adminIdle = @(); $userIdle = @(); $svcIdle = @()
        foreach ($a in $live) {
            $d = Get-ArIdleDays -Account $a -Today $Today
            if ($null -eq $d -or $d -le $stale) { continue }
            if ($a.Kind -in 'service', 'iam') { $svcIdle += , @($a, $d) }
            elseif ($a.Admin) { $adminIdle += , @($a, $d) }
            else { $userIdle += , @($a, $d) }
        }
        $fmtIdle = { param($pairs) @($pairs | ForEach-Object { '{0} [{1}]' -f (Get-ArAccountLabel $_[0]), (Format-ArIdle $_[1]) }) }
        if ($adminIdle.Count) { & $add 'ADMIN_UNUSED' $sys.id @($adminIdle | ForEach-Object { $_[0].Id }) ("Administrator accounts with no activity for more than $stale days in $($sys.label): " + (Format-ArList (& $fmtIdle $adminIdle)) + '.') $own $src }
        if ($svcIdle.Count) { & $add 'SERVICE_UNUSED' $sys.id @($svcIdle | ForEach-Object { $_[0].Id }) ("Service / IAM accounts unused for more than $stale days in $($sys.label): " + (Format-ArList (& $fmtIdle $svcIdle)) + '.') $own $src }
        if ($userIdle.Count) { & $add 'UNUSED_STALE' $sys.id @($userIdle | ForEach-Object { $_[0].Id }) ("Accounts with no activity for more than $stale days in $($sys.label): " + (Format-ArList (& $fmtIdle $userIdle)) + '.') $own $src }

        $svc = @($live | Where-Object { $_.Kind -in 'service', 'iam' })
        $privNoOwner = @($svc | Where-Object { $_.Admin -and -not $_.Owner })
        $plainNoOwner = @($svc | Where-Object { -not $_.Admin -and -not $_.Owner })
        if ($privNoOwner.Count) { & $add 'PRIVILEGED_SERVICE_NO_OWNER' $sys.id @($privNoOwner | ForEach-Object { $_.Id }) ("Privileged service / IAM accounts with no owner in $($sys.label): " + (Format-ArList @($privNoOwner | ForEach-Object { Get-ArAccountLabel $_ })) + '.') $own $src }
        if ($plainNoOwner.Count) { & $add 'SERVICE_NO_OWNER' $sys.id @($plainNoOwner | ForEach-Object { $_.Id }) ("$($plainNoOwner.Count) service / IAM account(s) with no owner in $($sys.label): " + (Format-ArList @($plainNoOwner | ForEach-Object { Get-ArAccountLabel $_ })) + '.') $own $src }

        $legacy = @(); $foreign = @()
        foreach ($a in @($live | Where-Object { $_.Kind -ne 'iam' })) {
            $dom = Get-ArEmailDomain $a
            if (-not $dom) { continue }
            if ($Config.rules.legacyDomains -contains $dom) { $legacy += $a }
            elseif (@($Config.rules.corporateDomains).Count -gt 0 -and $Config.rules.corporateDomains -notcontains $dom) { $foreign += $a }
        }
        $dm = @($legacy + $foreign)
        if ($dm.Count) {
            $txt = "Accounts in $($sys.label) outside the corporate domain: "
            $parts = @(); if ($legacy.Count) { $parts += ('legacy domain: ' + (Format-ArList @($legacy | ForEach-Object { $_.Id }))) }; if ($foreign.Count) { $parts += ('non-corporate domain: ' + (Format-ArList @($foreign | ForEach-Object { $_.Id }))) }
            & $add 'LEGACY_DOMAIN' $sys.id @($dm | ForEach-Object { $_.Id }) ($txt + ($parts -join '; ') + '.') $own $src
        }

        # ---- cross-check rows (one per person with either a registry entry or an account in this system)
        if ($hasRegistry) {
            foreach ($p in $Data.Registry) {
                $m = $match[$p.Person][[string]$sys.id]
                $a = $m.Account
                $roles = Get-ArRegisteredRoles -Person $p -System $sys
                if (-not $a -and $null -eq $roles) { continue }
                $reg = 'not registered'; if ($null -ne $roles) { $reg = 'registered'; if (@($roles).Count) { $reg += ': ' + (@($roles) -join ', ') } }
                $res = 'Match'; $note = ''
                if ($a) {
                    if ($p.Terminated -and $a.Active) { $res = 'TERMINATED_ACTIVE' }
                    elseif ($p.Terminated) { $res = 'Match'; $note = 'terminated; account inactive' }
                    elseif ($a.Active -and $a.Mfa -eq $false) { $res = 'NO_MFA' }
                    elseif ($null -eq $roles) { $res = 'ACCESS_NOT_REGISTERED' }
                    elseif ($a.Admin -and -not (Test-ArAdminRole $roles)) { $res = $(if ($a.AdminDirect) { 'ADMIN_DIRECT_NOT_REGISTERED' } else { 'ADMIN_NOT_REGISTERED' }) }
                    $note = $(if ($note) { $note } else { "matched $($m.How)" })
                } elseif ($null -ne $roles -and -not $p.Terminated) { $res = 'REGISTERED_NO_ACCOUNT'; $note = "no account matched ($($m.How))" }
                else { $note = 'terminated; no account' }
                [void]$cross.Add([pscustomobject]@{ Person = $p.Person; Status = $p.Status; System = $sys.id; Registered = $reg; Account = $(if ($a) { $a.Id } else { 'none' }); Actual = $(if ($a) { $a.Detail } else { '' }); Result = $res; Note = $note })
            }
            foreach ($a in $notInReg) {
                [void]$cross.Add([pscustomobject]@{ Person = '(not in registry)'; Status = ''; System = $sys.id; Registered = 'not registered'; Account = $a.Id; Actual = $a.Detail; Result = 'NOT_IN_REGISTRY'; Note = 'no person matched' })
            }
        }
    }
    # a registry line that lists a system but no account matched: one aggregated finding per system
    foreach ($sys in $okSystems) {
        $none = @($cross | Where-Object { $_.System -eq $sys.id -and $_.Result -eq 'REGISTERED_NO_ACCOUNT' })
        if ($none.Count) { & $add 'REGISTERED_NO_ACCOUNT' $sys.id @($none | ForEach-Object { $_.Person }) ("The registry lists $($sys.label) for people with no matching account: " + (Format-ArList @($none | ForEach-Object { $_.Person })) + '.') $regOwner $Data.Sources[$sys.type].File }
    }

    # ---- order and ids: severity first, then discovery order
    $seq = 0
    foreach ($f in $all) { $f | Add-Member -NotePropertyName Seq -NotePropertyValue $seq -Force; $seq++ }
    $ordered = @($all | Sort-Object @{ Expression = { $script:ArSeverityRank[$_.Severity] } }, @{ Expression = { $_.Seq } })
    $q = Get-ArQuarter $Today
    $n = 1
    foreach ($f in $ordered) { $f.Id = ('{0}-{1:000}' -f $q, $n); $n++ }

    # ---- verdict per system
    $verdicts = New-Object System.Collections.ArrayList
    $rows = @([pscustomobject]@{ id = 'registry'; label = $Config.registry.label; type = 'registry' }) + $systems
    foreach ($sys in $rows) {
        $src = $Data.Sources[$sys.type]
        $mine = @($ordered | Where-Object { $_.System -eq $sys.id })
        $count = @{ Critical = 0; High = 0; Medium = 0; Low = 0 }
        foreach ($f in $mine) { if ($count.ContainsKey($f.Severity)) { $count[$f.Severity]++ } }
        if ($src.Status -ne 'OK') { $v = 'NO EVIDENCE' ; $why = $src.Detail }
        elseif ($sys.type -eq 'registry') { $v = 'REFERENCE'; $why = ('{0} person(s) in {1}' -f @($Data.Registry).Count, $src.File) }
        elseif ($count.Critical + $count.High -gt 0) { $v = 'NON-COMPLIANT'; $why = ('{0} critical, {1} high, {2} medium, {3} low' -f $count.Critical, $count.High, $count.Medium, $count.Low) }
        elseif ($count.Medium + $count.Low -gt 0) { $v = 'FINDINGS'; $why = ('{0} medium, {1} low' -f $count.Medium, $count.Low) }
        else { $v = 'COMPLIANT'; $why = 'no findings' }
        [void]$verdicts.Add([pscustomobject]@{ System = $sys.id; Label = $sys.label; Verdict = $v; Detail = $why; File = $src.File; Critical = $count.Critical; High = $count.High; Medium = $count.Medium; Low = $count.Low })
    }
    return [pscustomobject]@{ Period = $period; Findings = $ordered; Cross = @($cross.ToArray()); Verdicts = @($verdicts.ToArray()); Match = $match; HasRegistry = $hasRegistry }
}

# ------------------------------------------------------------------ follow-up of the previous cycle
# $Previous: rows of the previous findings.csv (Id, Severity, Rule, System, Subjects, Finding, Action, Owner).
# $Available: hashtable system id -> $true when this cycle has evidence for it ('registry', 'root' too).
function Get-ArFollowUp {
    param($Previous, $Current, [hashtable]$Available, [string]$DateText)
    $out = New-Object System.Collections.ArrayList
    foreach ($q in @($Previous)) {
        $rule = [string]$q.Rule; $sys = [string]$q.System
        $status = ''; $detail = ''; $rel = ''
        $subjPrev = @(([string]$q.Subjects) -split ';' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
        $cur = @($Current | Where-Object { $_.Rule -eq $rule -and $_.System -eq $sys })
        $needs = $sys
        if ($rule -like 'ROOT_*') { $needs = 'root' }
        if (-not $rule -or -not $script:ArRuleInfo.ContainsKey($rule)) {
            $status = 'Not verifiable with this data'; $detail = 'The rule of the previous finding is unknown to this version; check it by hand.'
        } elseif ($Available.ContainsKey($needs) -and -not $Available[$needs]) {
            $status = 'Not verifiable with this data'; $detail = "There is no evidence of '$needs' in this cycle."
        } elseif ($cur.Count -eq 0) {
            $status = "Corrected (verified $DateText)"; $detail = 'The rule no longer detects the case with this cycle''s data.'
        } else {
            $subjNow = @($cur | ForEach-Object { $_.Subjects } | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() })
            $rel = (@($cur | ForEach-Object { $_.Id }) -join ', ')
            if ($subjPrev.Count -eq 0) { $status = 'Persists'; $detail = 'The rule still fires.' }
            else {
                $still = @($subjPrev | Where-Object { $subjNow -contains $_ })
                $gone = @($subjPrev | Where-Object { $subjNow -notcontains $_ })
                if ($still.Count) { $status = 'Persists'; $detail = 'Still present: ' + ($still -join ', ') + $(if ($gone.Count) { '. No longer present: ' + ($gone -join ', ') + '.' } else { '.' }) }
                else { $status = "Corrected (verified $DateText)"; $detail = 'No longer present: ' + ($gone -join ', ') + '; the rule fires for other cases (' + $rel + ').' }
            }
        }
        [void]$out.Add([pscustomobject]@{ PreviousId = [string]$q.Id; Severity = [string]$q.Severity; Rule = $rule; System = $sys; Subjects = [string]$q.Subjects; Status = $status; Detail = $detail; Related = $rel })
    }
    return @($out.ToArray())
}

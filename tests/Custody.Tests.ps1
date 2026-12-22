BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
    $script:Dir = New-TestDirectory
    $script:Collectors = Join-Path $script:Dir 'collectors'
    New-FindingsCollector -Dir $script:Collectors

    function New-CustodyCalendar {
        param([string]$Path, [hashtable]$ExtraSettings = @{})
        $settings = @{ collectorsPath = $script:Collectors }
        foreach ($k in $ExtraSettings.Keys) { $settings[$k] = $ExtraSettings[$k] }
        $ctl = @(1..3 | ForEach-Object { @{ id = "K-$_"; name = "control $_"; frequency = 'mensual'; day = 1; collector = 'findings-collector' } })
        [IO.File]::WriteAllText($Path, (@{ settings = $settings; controls = $ctl } | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
    }
    function New-ChainRoot {
        param([string]$Name)
        $cal = Join-Path $script:Dir ($Name + '.json')
        New-CustodyCalendar -Path $cal
        $root = Join-Path $script:Dir $Name
        Invoke-EvidenceRun -CalendarPath $cal -Root $root -Date ([datetime]'2026-10-01') | Out-Null
        return $root
    }
    function Copy-ChainRoot {
        param([string]$Source)
        $dst = Join-Path $script:Dir ('copy-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
        Copy-Item -LiteralPath $Source -Destination $dst -Recurse
        return $dst
    }
    function Get-ManifestPath { param($Root, $Id) (Get-ChildItem -LiteralPath (Join-Path $Root "evidence/$Id") -Recurse -Filter manifest.json | Select-Object -First 1).FullName }
    $script:Base = New-ChainRoot -Name 'base'
}
AfterAll {
    Remove-TestDirectory $script:Dir
    Exit-IsolatedEnvironment $script:Env
}

Describe 'Cadena de manifiestos' {
    It 'cada manifiesto apunta al hash del anterior y la cadena es Valid' {
        $c = Test-EvidenceChain -Root $script:Base
        $c.Status | Should -Be 'Valid'
        $c.Links | Should -Be 3
        $seq = 1..3 | ForEach-Object { [IO.File]::ReadAllText((Get-ManifestPath $script:Base "K-$_")) | ConvertFrom-Json } | Sort-Object { $_.chain.sequence }
        $seq[0].chain.previousManifestSha256 | Should -Be ('0' * 64)
        $seq[1].chain.previousManifestSha256 | Should -Be (Get-FileHash -LiteralPath (Get-ManifestPath $script:Base $seq[0].controlId) -Algorithm SHA256).Hash.ToLowerInvariant()
        $c.Head | Should -Be (Get-FileHash -LiteralPath (Get-ManifestPath $script:Base $seq[2].controlId) -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    It 'detecta un manifiesto editado en medio de la cadena (BROKEN)' {
        $r = Copy-ChainRoot $script:Base
        $first = 1..3 | ForEach-Object { Get-ManifestPath $r "K-$_" } | Where-Object { ([IO.File]::ReadAllText($_) | ConvertFrom-Json).chain.sequence -eq 2 }
        [IO.File]::AppendAllText($first, ' ')
        $c = Test-EvidenceChain -Root $r
        $c.Status | Should -Be 'Broken'
        ($c.Problems -join ' ') | Should -Match 'BROKEN'
    }
    It 'detecta un manifiesto borrado (GAP)' {
        $r = Copy-ChainRoot $script:Base
        $mid = 1..3 | ForEach-Object { Get-ManifestPath $r "K-$_" } | Where-Object { ([IO.File]::ReadAllText($_) | ConvertFrom-Json).chain.sequence -eq 2 }
        Remove-Item -LiteralPath (Split-Path -Parent $mid) -Recurse -Force
        $c = Test-EvidenceChain -Root $r
        $c.Status | Should -Be 'Broken'
        ($c.Problems -join ' ') | Should -Match 'GAP'
    }
    It 'detecta que se quitaron los ultimos eslabones o se edito el ultimo (HEAD_MISMATCH)' {
        $r = Copy-ChainRoot $script:Base
        $last = 1..3 | ForEach-Object { Get-ManifestPath $r "K-$_" } | Where-Object { ([IO.File]::ReadAllText($_) | ConvertFrom-Json).chain.sequence -eq 3 }
        Remove-Item -LiteralPath (Split-Path -Parent $last) -Recurse -Force
        (Test-EvidenceChain -Root $r).Problems -join ' ' | Should -Match 'HEAD_MISMATCH'
        $r2 = Copy-ChainRoot $script:Base
        $last2 = 1..3 | ForEach-Object { Get-ManifestPath $r2 "K-$_" } | Where-Object { ([IO.File]::ReadAllText($_) | ConvertFrom-Json).chain.sequence -eq 3 }
        [IO.File]::AppendAllText($last2, ' ')
        (Test-EvidenceChain -Root $r2).Problems -join ' ' | Should -Match 'HEAD_MISMATCH'
    }
    It '-Deep tambien detecta archivos modificados dentro de una evidencia' {
        $r = Copy-ChainRoot $script:Base
        $f = Join-Path (Split-Path -Parent (Get-ManifestPath $r 'K-1')) 'data.csv'
        [IO.File]::AppendAllText($f, 'x')
        (Test-EvidenceChain -Root $r).Status | Should -Be 'Valid'
        $d = Test-EvidenceChain -Root $r -Deep
        $d.Status | Should -Be 'Broken'
        ($d.Problems -join ' ') | Should -Match 'FILES'
    }
    It 'las evidencias anteriores a la v2 (sin chain) cuentan como Legacy y no rompen la cadena' {
        $r = Copy-ChainRoot $script:Base
        $src = Split-Path -Parent (Get-ManifestPath $r 'K-1')
        $old = Join-Path $r 'evidence/K-OLD/2020-01-01'
        New-Item -ItemType Directory -Force -Path $old | Out-Null
        Copy-Item (Join-Path $src '*') $old -Recurse
        $m = [IO.File]::ReadAllText((Join-Path $old 'manifest.json')) | ConvertFrom-Json
        $m.PSObject.Properties.Remove('chain'); $m.runDate = '2020-01-01'; $m.controlId = 'K-OLD'
        [IO.File]::WriteAllText((Join-Path $old 'manifest.json'), ($m | ConvertTo-Json -Depth 10))
        $c = Test-EvidenceChain -Root $r
        $c.Status | Should -Be 'Valid'
        $c.Legacy | Should -Be 1
    }
    It 'sin evidencias la cadena esta Empty' {
        (Test-EvidenceChain -Root (Join-Path $script:Dir 'vacio')).Status | Should -Be 'Empty'
    }
}

Describe 'Sello de tiempo RFC 3161' {
    It 'arma un TimeStampReq DER correcto (SHA-256, nonce, certReq)' {
        $hash = ('ab' * 32)
        $req = InModuleScope ComplianceEvidence -Parameters @{ H = $hash } {
            New-CeeTimestampRequest -Sha256Hex $H -Nonce ([byte[]](1, 2, 3, 4, 5, 6, 7, 8))
        }
        $hex = ($req | ForEach-Object { $_.ToString('x2') }) -join ''
        $req.Length | Should -Be 69
        $expected = '^3043020101' + '3031300d06096086480165030402010500' + '0420' + ('ab' * 32)
        $hex | Should -Match $expected
        $hex | Should -Match '0208[0-9a-f]{16}0101ff$'
    }
    It 'rechaza un hash que no es SHA-256' {
        { InModuleScope ComplianceEvidence { New-CeeTimestampRequest -Sha256Hex 'abc' } } | Should -Throw '*SHA-256*'
    }
    Context 'con una TSA simulada' {
        BeforeAll {
            # TimeStampResp falso: PKIStatusInfo(status) + un "token" que contiene el hash del manifiesto y genTime.
            InModuleScope ComplianceEvidence {
                function global:New-FakeTsr {
                    param([int]$Status, [string]$Sha256Hex)
                    $si = New-CeeDer -Tag 0x30 -Content ([byte[]](0x02, 0x01, $Status))
                    $gen = [Text.Encoding]::ASCII.GetBytes('20261001120000Z')
                    $inner = [byte[]]((New-CeeDer -Tag 0x04 -Content (ConvertFrom-CeeHex $Sha256Hex)) + (New-CeeDer -Tag 0x18 -Content $gen))
                    $token = New-CeeDer -Tag 0x30 -Content $inner
                    return , (New-CeeDer -Tag 0x30 -Content ([byte[]]($si + $token)))
                }
            }
            $script:Tsa = 'https://tsa.example.com/tsr'
        }
        AfterAll { Remove-Item function:global:New-FakeTsr -ErrorAction SilentlyContinue }

        It 'guarda el token fuera de la carpeta sellada y la integridad sigue Valid' {
            $r = Copy-ChainRoot $script:Base
            $folder = Split-Path -Parent (Get-ManifestPath $r 'K-1')
            $hash = (Get-FileHash -LiteralPath (Join-Path $folder 'manifest.json') -Algorithm SHA256).Hash.ToLowerInvariant()
            $global:CeeTestHash = $hash
            Mock -ModuleName ComplianceEvidence Invoke-CeeTsaHttp { return , (New-FakeTsr -Status 0 -Sha256Hex $global:CeeTestHash) }
            $res = New-EvidenceTimestamp -Folder $folder -TsaUrl $script:Tsa
            Should -Invoke -ModuleName ComplianceEvidence Invoke-CeeTsaHttp -Times 1 -ParameterFilter { $Url -eq 'https://tsa.example.com/tsr' -and $Body.Length -eq 69 }
            $res.TokenPath | Should -BeLike '*custody*K-1*manifest.tsr'
            Test-Path $res.TokenPath | Should -BeTrue
            (Test-EvidenceIntegrity -Root $r | Where-Object ControlId -eq 'K-1').Status | Should -Be 'Valid'
            $t = Test-EvidenceTimestamp -Folder $folder
            $t.Status | Should -Be 'Valid'
            $t.GenTime | Should -Be '20261001120000Z'
        }
        It 'si el manifiesto cambia despues del sello, el token ya no corresponde' {
            $r = Copy-ChainRoot $script:Base
            $folder = Split-Path -Parent (Get-ManifestPath $r 'K-2')
            $hash = (Get-FileHash -LiteralPath (Join-Path $folder 'manifest.json') -Algorithm SHA256).Hash.ToLowerInvariant()
            $global:CeeTestHash = $hash
            Mock -ModuleName ComplianceEvidence Invoke-CeeTsaHttp { return , (New-FakeTsr -Status 0 -Sha256Hex $global:CeeTestHash) }
            New-EvidenceTimestamp -Folder $folder -TsaUrl $script:Tsa | Out-Null
            [IO.File]::AppendAllText((Join-Path $folder 'manifest.json'), ' ')
            (Test-EvidenceTimestamp -Folder $folder).Status | Should -Be 'HashMismatch'
        }
        It 'una TSA que rechaza (PKIStatus 2) produce un error y no deja token' {
            $r = Copy-ChainRoot $script:Base
            $folder = Split-Path -Parent (Get-ManifestPath $r 'K-3')
            Mock -ModuleName ComplianceEvidence Invoke-CeeTsaHttp { return , (New-FakeTsr -Status 2 -Sha256Hex ('00' * 32)) }
            { New-EvidenceTimestamp -Folder $folder -TsaUrl $script:Tsa } | Should -Throw '*rechaz*'
            (Test-EvidenceTimestamp -Folder $folder).Status | Should -Be 'NoToken'
        }
        It 'esta deshabilitado por defecto: una corrida normal no llama a ninguna TSA' {
            Mock -ModuleName ComplianceEvidence Invoke-CeeTsaHttp { throw 'no debe llamarse' }
            New-ChainRoot -Name 'sin-tsa' | Out-Null
            Should -Invoke -ModuleName ComplianceEvidence Invoke-CeeTsaHttp -Times 0
            Test-Path (Join-Path $script:Dir 'sin-tsa/custody') | Should -BeFalse
        }
        It 'habilitado en settings.timestamp, la corrida sella cada evidencia; si la TSA falla, la evidencia sigue OK' {
            $cal = Join-Path $script:Dir 'tsa-on.json'
            New-CustodyCalendar -Path $cal -ExtraSettings @{ timestamp = @{ enabled = $true; url = $script:Tsa } }
            Mock -ModuleName ComplianceEvidence Invoke-CeeTsaHttp { throw 'TSA caida' }
            $root = Join-Path $script:Dir 'tsa-on'
            $res = @(Invoke-EvidenceRun -CalendarPath $cal -Root $root -Date ([datetime]'2026-10-01'))
            @($res | Where-Object Result -eq 'OK').Count | Should -Be 3
            Should -Invoke -ModuleName ComplianceEvidence Invoke-CeeTsaHttp -Times 3
            (Get-ChildItem -LiteralPath (Join-Path $root 'logs') -Filter '*.log' | Get-Content -Raw) | Should -Match 'sello de tiempo no obtenido'
            (Test-EvidenceChain -Root $root).Status | Should -Be 'Valid'
        }
    }
}

Describe 'Copia a S3 con Object Lock' {
    It '-DryRun genera solo aws s3api put-object con object-lock y checksum, sin llamar a nada' {
        $folder = Split-Path -Parent (Get-ManifestPath $script:Base 'K-1')
        Mock -ModuleName ComplianceEvidence Invoke-CeeAwsS3Api { throw 'no debe llamarse' }
        $cmds = @(Publish-EvidenceToS3 -Folder $folder -Bucket 'acme-evidence-lock' -Prefix 'ev' -Mode COMPLIANCE -RetentionDays 365 -Date ([datetime]'2026-10-01') -DryRun)
        Should -Invoke -ModuleName ComplianceEvidence Invoke-CeeAwsS3Api -Times 0
        $cmds.Count | Should -BeGreaterOrEqual 3        # data.csv, findings.json, manifest.json
        foreach ($c in $cmds) {
            $c.Arguments[0] | Should -Be 's3api'
            $c.Arguments[1] | Should -Be 'put-object'
            $c.Command | Should -Match '--object-lock-mode COMPLIANCE'
            $c.Command | Should -Match '--object-lock-retain-until-date 2027-10-01T12:00:00Z'
            $c.Command | Should -Match '--checksum-sha256 [A-Za-z0-9+/]{43}='
            $c.Key | Should -Match '^ev/K-1/[^/]+/'
        }
        ($cmds | Where-Object File -eq 'manifest.json').Key | Should -Match 'manifest.json$'
    }
    It 'sube cada archivo y guarda el recibo con los VersionId' {
        $r = Copy-ChainRoot $script:Base
        $folder = Split-Path -Parent (Get-ManifestPath $r 'K-1')
        $n = [ref]0
        $inv = { param($Arguments) $script:S3Calls += , $Arguments; [pscustomobject]@{ VersionId = ('v' + $script:S3Calls.Count); ETag = '"e"' } }
        $script:S3Calls = @()
        $res = Publish-EvidenceToS3 -Folder $folder -Bucket 'acme-evidence-lock' -S3Invoker $inv -Date ([datetime]'2026-10-01')
        $res.Objects | Should -Be $script:S3Calls.Count
        $rec = [IO.File]::ReadAllText($res.Receipt) | ConvertFrom-Json
        $rec.bucket | Should -Be 'acme-evidence-lock'
        $rec.objects[0].versionId | Should -Be 'v1'
        foreach ($c in $script:S3Calls) { ($c[0] + ' ' + $c[1]) | Should -Be 's3api put-object' }
        (Test-EvidenceIntegrity -Root $r | Where-Object ControlId -eq 'K-1').Status | Should -Be 'Valid'
    }
    It 'esta deshabilitado por defecto y la CLI real queda bloqueada con CEE_NO_AWS=1' {
        Mock -ModuleName ComplianceEvidence Invoke-CeeAwsS3Api { throw 'no debe llamarse' }
        New-ChainRoot -Name 'sin-s3' | Out-Null
        Should -Invoke -ModuleName ComplianceEvidence Invoke-CeeAwsS3Api -Times 0
    }
    It 'la CLI real queda bloqueada con CEE_NO_AWS=1' {
        $env:CEE_NO_AWS | Should -Be '1'
        { InModuleScope ComplianceEvidence { Invoke-CeeAwsS3Api -Arguments @('s3api', 'put-object') } } | Should -Throw '*deshabilitadas*'
    }
    It 'el invocador por defecto solo acepta put-object' {
        { InModuleScope ComplianceEvidence { $env:CEE_NO_AWS = '0'; try { Invoke-CeeAwsS3Api -Arguments @('s3api', 'delete-object') } finally { $env:CEE_NO_AWS = '1' } } } | Should -Throw '*put-object*'
    }
    It 'habilitado en settings.s3Lock la corrida copia cada evidencia con su retencion' {
        $cal = Join-Path $script:Dir 's3-on.json'
        New-CustodyCalendar -Path $cal -ExtraSettings @{ s3Lock = @{ enabled = $true; bucket = 'acme-evidence-lock'; prefix = 'ev'; mode = 'GOVERNANCE'; retentionDays = 30 } }
        Mock -ModuleName ComplianceEvidence Invoke-CeeAwsS3Api { [pscustomobject]@{ VersionId = 'vX'; ETag = '"e"' } }
        $root = Join-Path $script:Dir 's3-on'
        Invoke-EvidenceRun -CalendarPath $cal -Root $root -Date ([datetime]'2026-10-01') | Out-Null
        Should -Invoke -ModuleName ComplianceEvidence Invoke-CeeAwsS3Api -ParameterFilter { $Arguments -contains 'GOVERNANCE' -and $Arguments -contains 'put-object' }
        @(Get-ChildItem -LiteralPath (Join-Path $root 'custody') -Recurse -Filter s3-receipt.json).Count | Should -Be 3
    }
    It 'rechaza nombres de bucket invalidos' {
        $folder = Split-Path -Parent (Get-ManifestPath $script:Base 'K-1')
        { Publish-EvidenceToS3 -Folder $folder -Bucket 'Bucket_Malo' -DryRun } | Should -Throw '*inválido*'
    }
}

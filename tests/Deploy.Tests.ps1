BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Deploy = Join-Path $script:RepoRoot 'deploy'
    $script:Role = [IO.File]::ReadAllText((Join-Path $script:Deploy 'evidence-reader-role.yaml'))
}

Describe 'Plantilla del rol EvidenceReader (deploy/)' {
    It 'la policy es EXACTAMENTE la union de los permisos que declaran los recolectores' {
        $needed = foreach ($f in Get-ChildItem -LiteralPath $script:RealCollectors -Filter '*.ps1' | Where-Object { $_.Name -notlike '_*' }) {
            @((& $f.FullName -Describe).RequiredPermissions)
        }
        $needed = @($needed | Sort-Object -Unique)
        $inTemplate = @([regex]::Matches($script:Role, "(?m)^\s+- '([a-z0-9]+:[A-Za-z0-9*]+)'\s*$") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $needed.Count | Should -BeGreaterThan 5
        $inTemplate | Should -Be $needed -Because 'si un recolector agrega un permiso, la plantilla debe agregarlo (y al reves: nada de permisos de mas)'
    }
    It 'solo lectura: ninguna accion de escritura ni comodines' {
        $acts = @([regex]::Matches($script:Role, "(?m)^\s+- '([a-z0-9]+:[A-Za-z0-9*]+)'\s*$") | ForEach-Object { $_.Groups[1].Value })
        foreach ($a in $acts) { $a | Should -Match '^[a-z0-9]+:(Describe|List|Get|Generate)[A-Za-z]+$' }
        $script:Role | Should -Not -Match "'\*'\s*\r?\n\s+Resource"      # ninguna Action comodin
        $script:Role | Should -Not -Match "Action:\s*'\*'"
    }
    It 'la confianza exige ExternalId y apunta a la cuenta central' {
        $script:Role | Should -Match "sts:ExternalId"
        $script:Role | Should -Match 'CentralAccountId'
        $script:Role | Should -Match "AllowedPattern: '\^\[0-9\]\{12\}\$'"
        $script:Role | Should -Match 'MinLength: 16'
    }
    It 'esta pensada para StackSet: mismo nombre de rol en todas las cuentas y sin recursos por cuenta' {
        $script:Role | Should -Match 'RoleName:\s*\r?\n\s+Type: String\s*\r?\n\s+Default: EvidenceReader'
        @([regex]::Matches($script:Role, '(?m)^  [A-Za-z]+:\s*\r?\n    Type: AWS::')).Count | Should -Be 1
    }
    It 'los ejemplos usan solo cuentas ficticias' {
        $all = (Get-ChildItem -LiteralPath $script:Deploy -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
        foreach ($m in [regex]::Matches($all, '(?<![\w.-])\d{12}(?![\w-])')) { $m.Value | Should -BeIn @('111111111111', '222222222222', '123456789012') }
    }
}

Describe 'Politica de la cuenta central' {
    It 'solo puede listar cuentas y asumir el rol EvidenceReader' {
        $p = [IO.File]::ReadAllText((Join-Path $script:Deploy 'central-account-policy.json')) | ConvertFrom-Json
        $actions = @($p.Statement | ForEach-Object { $_.Action }) | Sort-Object
        $actions | Should -Be @('organizations:ListAccounts', 'sts:AssumeRole')
        ($p.Statement | Where-Object Action -eq 'sts:AssumeRole').Resource | Should -BeLike '*:role/EvidenceReader'
    }
}

Describe 'Bucket de custodia (opcional)' {
    It 'tiene Object Lock, versionado, cifrado, sin acceso publico y exige TLS' {
        $b = [IO.File]::ReadAllText((Join-Path $script:Deploy 'evidence-bucket.yaml'))
        $b | Should -Match 'ObjectLockEnabled: true'
        $b | Should -Match 'DefaultRetention'
        $b | Should -Match 'Status: Enabled'
        $b | Should -Match 'SSEAlgorithm'
        $b | Should -Match 'BlockPublicAcls: true'
        $b | Should -Match 'aws:SecureTransport'
        $b | Should -Match 'DeletionPolicy: Retain'
    }
}

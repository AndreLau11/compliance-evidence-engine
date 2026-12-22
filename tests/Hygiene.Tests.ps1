BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:Env = Enter-IsolatedEnvironment
    Import-Module $script:ModulePath -Force
}
AfterAll { Exit-IsolatedEnvironment $script:Env }

Describe 'Higiene del repositorio' {
    It 'los scripts con caracteres no ASCII llevan BOM UTF-8 (Windows PowerShell 5.1 los lee bien)' {
        $files = @(Get-ChildItem -LiteralPath $script:RepoRoot -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' } |
                Where-Object { $_.FullName -notmatch '[\\/](\.git|examples[\\/]sample-output)[\\/]' })
        $bad = foreach ($f in $files) {
            $b = [IO.File]::ReadAllBytes($f.FullName)
            $non = $false; foreach ($x in $b) { if ($x -gt 127) { $non = $true; break } }
            $bom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
            if ($non -and -not $bom) { $f.Name }
        }
        $files.Count | Should -BeGreaterThan 10
        @($bad) | Should -BeNullOrEmpty -Because ('Ejecute scripts/Add-Bom.ps1: ' + (@($bad) -join ', '))
    }

    It 'el modulo exporta exactamente lo declarado en el manifiesto' {
        $declared = @((Import-PowerShellDataFile -LiteralPath $script:ModulePath).FunctionsToExport | Sort-Object)
        $declared.Count | Should -BeGreaterThan 13
        @(Get-Command -Module ComplianceEvidence | ForEach-Object Name | Sort-Object) | Should -Be $declared
    }

    It 'los recolectores no contienen verbos de escritura hacia AWS' {
        $text = (Get-ChildItem -LiteralPath $script:RealCollectors -Filter '*.ps1' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
        $ops = [regex]::Matches($text, "-Operation\s+'([a-z0-9-]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        $ops.Count | Should -BeGreaterThan 3
        foreach ($o in $ops) { $o | Should -Match '^(describe|list|get)-|^generate-credential-report$' }
    }

    It 'no contiene datos de ninguna organizacion real (patrones genericos + terminos locales)' {
        $skip = @('.zip', '.png', '.jpg', '.ico', '.tsr')
        $files = @(Get-ChildItem -LiteralPath $script:RepoRoot -Recurse -File -Force |
                Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' -and $_.Name -ne 'forbidden.local.txt' -and $_.Extension -notin $skip })
        # Patrones genericos. Los terminos propios de una organizacion real NO se versionan:
        # van en tests/forbidden.local.txt (ignorado por git), una regex por linea.
        $ficticias = '(111111111111|222222222222|123456789012)'
        $forbidden = [ordered]@{
            'arn-real'     = 'arn:aws[a-z-]*:[a-z0-9-]*:[a-z0-9-]*:(?!' + $ficticias + '\b)\d{12}:'
            'access-key'   = '\b(AK|AS)' + 'IA[0-9A-Z]{16}\b'
            'ruta-usuario' = 'C:\\+Users'
            'ruta-perfil'  = 'App' + 'Data'
            'nube-privada' = 'One' + 'Drive|Share' + 'Point'
            'cuenta-12'    = '(?<![\w.-])(?!' + $ficticias + '(?![\w-]))\d{12}(?![\w-])'
            'ip'           = '\b(?!(192\.0\.2|198\.51\.100|203\.0\.113|127\.0\.0|10\.0\.0)\.)(?:\d{1,3}\.){3}\d{1,3}\b'
        }
        $local = Join-Path $PSScriptRoot 'forbidden.local.txt'
        if (Test-Path -LiteralPath $local) {
            $i = 0
            foreach ($line in [IO.File]::ReadAllLines($local)) {
                if ($line.Trim() -and -not $line.StartsWith('#')) { $i++; $forbidden["local-$i"] = $line.Trim() }
            }
        }
        $hits = foreach ($f in $files) {
            $text = [IO.File]::ReadAllText($f.FullName)
            foreach ($k in $forbidden.Keys) {
                foreach ($m in ([regex]::new($forbidden[$k], 'IgnoreCase')).Matches($text)) {
                    '{0}: [{1}]' -f $f.FullName.Substring($script:RepoRoot.Length + 1), $k
                }
            }
        }
        @($hits) | Should -BeNullOrEmpty -Because (@($hits | Select-Object -Unique) -join "`n")
    }

    It 'el archivo local de terminos prohibidos esta ignorado por git' {
        $gi = Get-Content -LiteralPath (Join-Path $script:RepoRoot '.gitignore') -Raw
        $gi | Should -Match 'tests/forbidden\.local\.txt'
    }
}

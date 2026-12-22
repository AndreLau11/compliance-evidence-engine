# Mapeo multi-marco: una evidencia sirve a varios auditores.
# Es una tabla de datos (frameworks/evidence-map.csv): recolector -> referencias en cada marco.
# Es REFERENCIAL: valide el mapeo con su auditor antes de presentarlo como cobertura formal.

$script:CeeFrameworkKeys = [ordered]@{
    ISO27001 = 'ISO 27001:2022 Anexo A'
    SOC2     = 'SOC 2 (TSC)'
    NISTCSF  = 'NIST CSF 2.0'
    CISAWS   = 'CIS AWS Foundations v3'
}

function Get-CeeDefaultFrameworksPath {
    return [IO.Path]::GetFullPath((Join-Path (Join-Path (Join-Path $script:CeeModuleRoot '..') '..') 'frameworks'))
}

function Split-CeeRefs {
    param([string]$Text)
    if (-not $Text) { return @() }
    return @($Text -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# recolector -> @{ ISO27001 = @(...); SOC2 = @(...); NISTCSF = @(...); CISAWS = @(...) }
function Import-CeeFrameworkMap {
    param([string]$Path)
    $map = @{}
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $map }
    foreach ($r in @([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) | ConvertFrom-Csv)) {
        $name = ([string]$r.Collector).Trim()
        if (-not $name) { continue }
        $e = @{}
        foreach ($k in $script:CeeFrameworkKeys.Keys) { $e[$k] = @(Split-CeeRefs ([string]$r.$k)) }
        $map[$name] = $e
    }
    return $map
}

function Import-CeeFrameworkCatalog {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    return @([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) | ConvertFrom-Csv | ForEach-Object {
            [pscustomobject]@{ Framework = ([string]$_.Framework).Trim(); RefId = ([string]$_.RefId).Trim(); Title = ([string]$_.Title).Trim() }
        })
}

# Resuelve la carpeta/archivos de marcos del calendario (settings.frameworkMapFile / frameworkCatalogFile) o los del repo.
function Get-CeeFrameworkFiles {
    param($Settings, [string]$BaseDir)
    $mapFile = Resolve-CeeSettingPath -Settings $Settings -Name 'frameworkMapFile' -BaseDir $BaseDir
    if (-not $mapFile -or -not (Test-Path -LiteralPath $mapFile)) { $mapFile = Join-Path (Get-CeeDefaultFrameworksPath) 'evidence-map.csv' }
    $catFile = Resolve-CeeSettingPath -Settings $Settings -Name 'frameworkCatalogFile' -BaseDir $BaseDir
    if (-not $catFile -or -not (Test-Path -LiteralPath $catFile)) { $catFile = Join-Path (Split-Path -Parent $mapFile) 'catalog.csv' }
    return @{ Map = $mapFile; Catalog = $catFile }
}

# Referencias de un control: las del calendario (frameworks: { iso27001: [...] }) mandan sobre las de la tabla.
function Get-CeeControlFrameworks {
    param($Control, $Map, [string]$CollectorName)
    $out = [ordered]@{}
    $base = $null
    if ($Map -and $Map.ContainsKey($CollectorName)) { $base = $Map[$CollectorName] }
    elseif ($Map -and $Map.ContainsKey([string]$Control.Collector)) { $base = $Map[[string]$Control.Collector] }
    foreach ($k in $script:CeeFrameworkKeys.Keys) {
        $refs = @()
        if ($base) { $refs = @($base[$k]) }
        if ($Control.Frameworks) {
            foreach ($ck in $Control.Frameworks.Keys) { if ($ck -ieq $k) { $refs = @($Control.Frameworks[$ck] | ForEach-Object { [string]$_ }) } }
        }
        $out[$k.ToLowerInvariant()] = @($refs)
    }
    return $out
}

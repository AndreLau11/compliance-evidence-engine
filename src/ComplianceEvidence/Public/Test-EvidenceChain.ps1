function Test-EvidenceChain {
    <#
    .SYNOPSIS
        Verifica la cadena de manifiestos: cada manifiesto guarda el SHA-256 del anterior.
    .DESCRIPTION
        Recorre los manifiestos con campo "chain" en orden de secuencia y comprueba:
          GAP              falta un eslabón (secuencia no contigua: un manifiesto fue borrado).
          BROKEN           el hash del manifiesto anterior ya no coincide (fue editado o reemplazado).
          HEAD_MISMATCH    la cabeza guardada en state/chain.json no es el último manifiesto (se quitaron los últimos
                           o se editó el último).
        Con -Deep también recalcula los hashes de los archivos de cada evidencia (Test-EvidenceIntegrity).
        Las evidencias anteriores a la v2 (sin "chain") se cuentan como Legacy y no rompen la cadena.
        Límite honesto: quien controle TODO el disco puede reescribir la cadena completa. Para eso ancle la cabeza
        fuera (sello de tiempo RFC 3161 o S3 Object Lock).
    .OUTPUTS
        Objeto con Status (Valid | Broken | Empty), Links, Legacy, Head, Problems y las cadenas de texto de cada problema.
    #>
    [CmdletBinding()]
    param(
        [string]$Root = './cee-data',
        [switch]$Deep
    )
    $paths = Get-CeePaths -Root $Root
    $entries = @(Get-CeeEvidenceEntries -Paths $paths)
    $links = New-Object System.Collections.ArrayList
    $legacy = 0
    foreach ($e in $entries) {
        if ($e.Manifest.PSObject.Properties['chain'] -and $e.Manifest.chain) {
            [void]$links.Add([pscustomobject]@{ Sequence = [int]$e.Manifest.chain.sequence; Previous = [string]$e.Manifest.chain.previousManifestSha256; Entry = $e; Sha256 = (Get-CeeSha256 -Path $e.ManifestPath) })
        } else { $legacy++ }
    }
    $problems = New-Object System.Collections.ArrayList
    $sorted = @($links.ToArray() | Sort-Object Sequence)
    $expectedSeq = 0; $prevHash = $script:CeeGenesisHash
    $first = $true
    foreach ($l in $sorted) {
        $where = '{0}/{1}' -f $l.Entry.ControlId, $l.Entry.FolderName
        if ($first) {
            $first = $false
            if ($l.Sequence -ne 1) { [void]$problems.Add(('GAP: la cadena empieza en la secuencia {0} (faltan eslabones anteriores) [{1}]' -f $l.Sequence, $where)) }
            elseif ($l.Previous -ne $script:CeeGenesisHash) { [void]$problems.Add(('BROKEN: el primer eslabón no apunta al génesis [{0}]' -f $where)) }
        } else {
            if ($l.Sequence -eq $expectedSeq) { [void]$problems.Add(('BROKEN: secuencia {0} repetida [{1}]' -f $l.Sequence, $where)) }
            elseif ($l.Sequence -ne $expectedSeq + 1) { [void]$problems.Add(('GAP: faltan las secuencias {0}..{1} [{2}]' -f ($expectedSeq + 1), ($l.Sequence - 1), $where)) }
            elseif ($l.Previous -ne $prevHash) { [void]$problems.Add(('BROKEN: el manifiesto anterior (secuencia {0}) cambió: el hash no coincide [{1}]' -f ($l.Sequence - 1), $where)) }
        }
        $expectedSeq = $l.Sequence; $prevHash = $l.Sha256
    }
    $head = Get-CeeChainHead -Paths $paths
    if ($sorted.Count -gt 0) {
        $last = $sorted[-1]
        if ($head.Sequence -ne $last.Sequence -or $head.Sha256 -ne $last.Sha256) {
            [void]$problems.Add(('HEAD_MISMATCH: state/chain.json apunta a la secuencia {0} pero el último manifiesto es la {1} (se quitaron eslabones o se editó el último)' -f $head.Sequence, $last.Sequence))
        }
    } elseif ($head.Sequence -gt 0) {
        [void]$problems.Add(('HEAD_MISMATCH: state/chain.json declara {0} eslabones pero no hay manifiestos encadenados' -f $head.Sequence))
    }
    if ($Deep) {
        foreach ($c in @(Test-EvidenceIntegrity -Root $Root | Where-Object Status -ne 'Valid')) {
            [void]$problems.Add(('FILES: {0}/{1} {2}: {3}' -f $c.ControlId, $c.Date, $c.Status, ($c.Details -join '; ')))
        }
    }
    $status = 'Valid'
    if ($sorted.Count -eq 0 -and $problems.Count -eq 0) { $status = 'Empty' }
    if ($problems.Count -gt 0) { $status = 'Broken' }
    return [pscustomobject]@{
        PSTypeName = 'ComplianceEvidence.ChainCheck'
        Status     = $status
        Links      = $sorted.Count
        Legacy     = $legacy
        Head       = $head.Sha256
        HeadSequence = $head.Sequence
        Problems   = @($problems.ToArray())
    }
}

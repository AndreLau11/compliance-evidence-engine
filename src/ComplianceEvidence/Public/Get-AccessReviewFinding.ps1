function Get-AccessReviewFinding {
    <#
    .SYNOPSIS
        Evaluates the exports of a folder against the registry (source of truth) and returns the findings. Writes nothing.
    .DESCRIPTION
        Detects every export by its columns, matches people to accounts (optional person map + automatic match by name)
        and applies the rules: terminated person with an active account, no MFA / 2FA, active account that matches nobody in
        the registry, access or administrator role not recorded, direct privileged assignment, inactivity over the threshold,
        service / IAM account without an owner, root without MFA or with an access key, legacy or non-corporate domain.
        A missing or unreadable export is a Limitation ("NO EVIDENCE"), never a pass.
    .PARAMETER Path
        Folder with the files received from the owners (searched recursively).
    .PARAMETER PersonMap
        Optional CSV: pattern (regex on the person name) plus one column per system id. "-" means "this person has no account there".
    .OUTPUTS
        The findings (Id, Severity, Rule, System, Subjects, Finding, Action, Owner, Source), most severe first.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$ConfigPath,
        [datetime]$Date = (Get-Date),
        [string]$PersonMap
    )
    $cfg = Read-ArConfig -Path $ConfigPath
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $data = Import-ArData -Path $full -Config $cfg -Today $Date
    $map = @(Import-ArPersonMap -Path $PersonMap)
    $analysis = Invoke-ArAnalysis -Data $data -Config $cfg -Map $map -Today $Date
    return @($analysis.Findings)
}

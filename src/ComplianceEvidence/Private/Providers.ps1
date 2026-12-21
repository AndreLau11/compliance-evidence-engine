# Notification providers. Each one is a small private function so tests can mock it.

function Send-CeeFileMessage {
    param([Parameter(Mandatory)][string]$Directory, [Parameter(Mandatory)][string]$Subject, [Parameter(Mandatory)][string]$Body, [string[]]$To)
    if (-not (Test-Path -LiteralPath $Directory)) { New-Item -ItemType Directory -Force -Path $Directory | Out-Null }
    $safe = ($Subject -replace '[^A-Za-z0-9._-]+', '-').Trim('-')
    if ($safe.Length -gt 60) { $safe = $safe.Substring(0, 60) }
    $name = '{0}-{1}.md' -f [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss'), $safe
    $path = Join-Path $Directory $name
    $n = 2
    while (Test-Path -LiteralPath $path) { $path = Join-Path $Directory ('{0}_{1}' -f $n, $name); $n++ }
    $text = "To: {0}`nSubject: {1}`n`n{2}`n" -f (@($To) -join ', '), $Subject, $Body
    Write-CeeText -Path $path -Text $text
    return $path
}

function Send-CeeSmtpMessage {
    param(
        [Parameter(Mandatory)][string]$Server, [int]$Port = 25, [switch]$UseSsl, [pscredential]$Credential,
        [Parameter(Mandatory)][string]$From, [Parameter(Mandatory)][string[]]$To,
        [Parameter(Mandatory)][string]$Subject, [Parameter(Mandatory)][string]$Body
    )
    $msg = New-Object System.Net.Mail.MailMessage
    $client = New-Object System.Net.Mail.SmtpClient($Server, $Port)
    try {
        $msg.From = New-Object System.Net.Mail.MailAddress($From)
        foreach ($t in $To) { $msg.To.Add($t) }
        $msg.Subject = $Subject
        $msg.Body = $Body
        $client.EnableSsl = [bool]$UseSsl
        if ($Credential) { $client.Credentials = $Credential.GetNetworkCredential() }
        $client.Send($msg)
    } finally {
        $msg.Dispose()
        $client.Dispose()
    }
}

# Outlook desktop through COM (Windows only). Draft is the safe default: it never sends on its own.
function Send-CeeOutlookMessage {
    param([Parameter(Mandatory)][string[]]$To, [Parameter(Mandatory)][string]$Subject, [Parameter(Mandatory)][string]$Body, [ValidateSet('Draft', 'Send')][string]$Mode = 'Draft')
    if (-not (Test-CeeWindows)) { throw 'The Outlook provider only works on Windows with Outlook installed. Use File or Smtp.' }
    $ol = New-Object -ComObject Outlook.Application
    $mail = $ol.CreateItem(0)
    $mail.To = ($To -join ';')
    $mail.Subject = $Subject
    $mail.Body = $Body
    if ($Mode -eq 'Send') { $mail.Send() } else { $mail.Save() }
}

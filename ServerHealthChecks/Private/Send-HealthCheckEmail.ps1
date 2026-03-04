function Send-HealthCheckEmail {
    <#
    .SYNOPSIS
        Send health check report via email using Send-MailMessage splatting.
    .DESCRIPTION
        Replaces v3.2's Invoke-Expression email building with direct splatting.
        Supports multiple To/CC addresses, optional attachment.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [HealthCheckConfig]$Config,

        [string]$ReportPath,

        [object[]]$ServerResults = @(),

        [string]$AttachmentPath,

        [string]$LogPath
    )

    if (-not $Config.EmailEnabled) {
        Write-HealthCheckLog -Message "Email is disabled, skipping" -Level 'INFO' -LogPath $LogPath
        return
    }

    # Build email body from template
    $emailTemplatePath = Join-Path (Split-Path $PSScriptRoot) 'Templates\Email.html'
    $body = "$($Config.ClientName) Daily Checks Report for $(Get-Date -Format 'd') is attached."

    if (Test-Path $emailTemplatePath) {
        $body = [System.IO.File]::ReadAllText($emailTemplatePath)
        $body = $body -replace '{{ClientName}}', $Config.ClientName
        $body = $body -replace '{{Date}}', (Get-Date -Format 'd')
        $normalCount = @($ServerResults | Where-Object { $_.OverallHealth -eq [HealthStatus]::Normal }).Count
        $warningCount = @($ServerResults | Where-Object { $_.OverallHealth -eq [HealthStatus]::Warning }).Count
        $criticalCount = @($ServerResults | Where-Object { $_.OverallHealth -in @([HealthStatus]::Critical, [HealthStatus]::Error) }).Count
        $body = $body -replace '{{NormalCount}}', [string]$normalCount
        $body = $body -replace '{{WarningCount}}', [string]$warningCount
        $body = $body -replace '{{CriticalCount}}', [string]$criticalCount
    }

    # Build parameters using splatting (fixes Invoke-Expression security issue)
    $mailParams = @{
        From       = $Config.EmailFrom
        To         = $Config.EmailTo
        Subject    = "$($Config.ClientName) Daily Checks Report - $(Get-Date -Format 'd')"
        Body       = $body
        BodyAsHtml = $true
        SmtpServer = $Config.EmailServer
        ErrorAction = 'Stop'
    }

    if ($Config.EmailCC -and $Config.EmailCC.Count -gt 0) {
        $mailParams['Cc'] = $Config.EmailCC
    }

    # Build attachment list
    $attachments = @()
    if ($ReportPath -and (Test-Path $ReportPath)) {
        $attachments += $ReportPath
    }
    if ($AttachmentPath -and (Test-Path $AttachmentPath)) {
        $attachments += $AttachmentPath
    }
    if ($attachments.Count -gt 0) {
        $mailParams['Attachments'] = $attachments
    }

    try {
        Send-MailMessage @mailParams
        Write-HealthCheckLog -Message "Email sent to: $($Config.EmailTo -join ', ')" -Level 'INFO' -LogPath $LogPath
    }
    catch {
        Write-HealthCheckLog -Message "Failed to send email: $($_.Exception.Message)" -Level 'ERROR' -LogPath $LogPath
        throw
    }
}

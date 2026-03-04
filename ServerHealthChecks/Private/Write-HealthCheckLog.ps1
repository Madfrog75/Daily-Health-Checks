function Write-HealthCheckLog {
    <#
    .SYNOPSIS
        Structured text logging with timestamp, level, and optional server context.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('INFO', 'WARN', 'ERROR', 'DEBUG')]
        [string]$Level = 'INFO',

        [string]$ServerName = '',

        [string]$LogPath
    )

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $serverTag = if ($ServerName) { "[$ServerName]" } else { '' }
    $logLine = "[$timestamp][$Level]$serverTag $Message"

    # Always write to verbose stream
    switch ($Level) {
        'ERROR' { Write-Warning $logLine }
        'WARN'  { Write-Warning $logLine }
        'DEBUG' { Write-Verbose $logLine }
        default { Write-Verbose $logLine }
    }

    # Write to log file if path provided
    if ($LogPath) {
        $logDir = Split-Path -Path $LogPath -Parent
        if ($logDir -and -not (Test-Path $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        Add-Content -Path $LogPath -Value $logLine -ErrorAction SilentlyContinue
    }
}

function New-HealthCheckConfig {
    <#
    .SYNOPSIS
        Load and validate a health check configuration from a PSD1 file, or generate a default config.
    .DESCRIPTION
        If a path is provided, imports the PSD1 file and returns a typed [HealthCheckConfig] object.
        If -GenerateDefault is specified, writes a default config file to the given path.
    .EXAMPLE
        $config = New-HealthCheckConfig -Path '.\HealthCheck.config.psd1'
    .EXAMPLE
        New-HealthCheckConfig -GenerateDefault -Path '.\HealthCheck.config.psd1'
    #>
    [CmdletBinding(DefaultParameterSetName = 'Load')]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$Path,

        [Parameter(ParameterSetName = 'Generate')]
        [switch]$GenerateDefault
    )

    if ($GenerateDefault) {
        $defaultConfigPath = Join-Path $PSScriptRoot '..\Config\HealthCheck.config.psd1'
        if (Test-Path $defaultConfigPath) {
            Copy-Item -Path $defaultConfigPath -Destination $Path -Force
            Write-Output "Default configuration written to: $Path"
        }
        else {
            throw "Default config template not found at: $defaultConfigPath"
        }
        return
    }

    # Load mode
    if (-not (Test-Path $Path)) {
        throw "Configuration file not found: $Path"
    }

    $hash = Import-PowerShellDataFile -Path $Path

    $config = [HealthCheckConfig]::FromHashtable($hash)

    # Validate critical settings
    $errors = @()

    if ($config.ThrottleLimit -lt 1 -or $config.ThrottleLimit -gt 100) {
        $errors += "ThrottleLimit must be between 1 and 100 (got $($config.ThrottleLimit))"
    }
    if ($config.DiskSpaceCriticalPercent -ge $config.DiskSpaceWarningPercent) {
        $errors += "DiskSpaceCriticalPercent ($($config.DiskSpaceCriticalPercent)) must be less than DiskSpaceWarningPercent ($($config.DiskSpaceWarningPercent))"
    }
    if ($config.DiscoveryMethod -eq 'StaticList' -and -not $config.ServerListPath) {
        $errors += "ServerListPath is required when DiscoveryMethod is 'StaticList'"
    }
    if ($config.EmailEnabled) {
        if (-not $config.EmailServer) { $errors += "EmailServer is required when Email is enabled" }
        if (-not $config.EmailTo -or $config.EmailTo.Count -eq 0) { $errors += "EmailTo is required when Email is enabled" }
        if (-not $config.EmailFrom) { $errors += "EmailFrom is required when Email is enabled" }
    }

    if ($errors.Count -gt 0) {
        throw "Configuration validation failed:`n  - $($errors -join "`n  - ")"
    }

    return $config
}

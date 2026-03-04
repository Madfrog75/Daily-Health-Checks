function Merge-ServerOverrides {
    <#
    .SYNOPSIS
        Apply per-server config overrides with wildcard support.
    .DESCRIPTION
        Takes the global config and a server name, returns a merged config
        with any matching overrides applied. Supports wildcard patterns
        in ServerOverrides keys (e.g., 'SQL-PROD*').
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [HealthCheckConfig]$Config,

        [Parameter(Mandatory)]
        [string]$ServerName,

        [string]$LogPath
    )

    # Start with a shallow copy of relevant check parameters
    $merged = @{
        CheckServerDetails       = $Config.CheckServerDetails
        CheckDiskSpace           = $Config.CheckDiskSpace
        CheckEventLogs           = $Config.CheckEventLogs
        CheckUnexpectedRestarts  = $Config.CheckUnexpectedRestarts
        CheckStoppedServices     = $Config.CheckStoppedServices
        CheckAntivirus           = $Config.CheckAntivirus
        CheckStorageCraft        = $Config.CheckStorageCraft
        CheckWindowsUpdates      = $Config.CheckWindowsUpdates
        DiskSpaceWarningPercent  = $Config.DiskSpaceWarningPercent
        DiskSpaceCriticalPercent = $Config.DiskSpaceCriticalPercent
        DiskSpaceDecimalPlaces   = $Config.DiskSpaceDecimalPlaces
        EventLogs                = $Config.EventLogs
        EventExcludeIds          = $Config.EventExcludeIds
        Events                   = $Config.Events
        EventThreshold           = $Config.EventThreshold
        ServiceExcludeNames      = $Config.ServiceExcludeNames
        RestartServices          = $Config.RestartServices
        AntivirusVendor          = $Config.AntivirusVendor
        AntivirusMinimumVersion  = $Config.AntivirusMinimumVersion
        PendingUpdatesThreshold  = $Config.PendingUpdatesThreshold
        UpTimeThreshold          = $Config.UpTimeThreshold
        TimeDifferenceThreshold  = $Config.TimeDifferenceThreshold
        TimeSource               = $Config.TimeSource
        PreCommand               = $Config.PreCommand
        PostCommand              = $Config.PostCommand
        WindowsUpdateSource              = $Config.WindowsUpdateSource
        WsusServer                       = $Config.WsusServer
        WsusPort                         = $Config.WsusPort
        WsusUseSsl                       = $Config.WsusUseSsl
        WindowsUpdateRecentDays          = $Config.WindowsUpdateRecentDays
        WindowsUpdateFailedIsCritical    = $Config.WindowsUpdateFailedIsCritical
        WindowsUpdatePendingThreshold    = $Config.WindowsUpdatePendingThreshold
        DiskOverrides            = @{}  # Per-drive overrides: @{ 'C:' = @{ Warning = 5; Critical = 3 } }
    }

    if (-not $Config.ServerOverrides -or $Config.ServerOverrides.Count -eq 0) {
        return $merged
    }

    # Find all matching override entries (wildcard support)
    $matchingOverrides = @()
    foreach ($pattern in $Config.ServerOverrides.Keys) {
        if ($ServerName -like $pattern) {
            $matchingOverrides += $Config.ServerOverrides[$pattern]
            Write-HealthCheckLog -Message "Override match: '$pattern'" -Level 'DEBUG' -ServerName $ServerName -LogPath $LogPath
        }
    }

    # Apply overrides in order (later matches override earlier)
    foreach ($override in $matchingOverrides) {
        foreach ($key in $override.Keys) {
            if ($key -eq 'DiskOverrides') {
                # Merge per-drive entries individually rather than replacing the whole hashtable
                foreach ($drive in $override[$key].Keys) {
                    $merged.DiskOverrides[$drive] = $override[$key][$drive]
                }
            }
            elseif ($merged.ContainsKey($key)) {
                $merged[$key] = $override[$key]
            }
        }
    }

    return $merged
}

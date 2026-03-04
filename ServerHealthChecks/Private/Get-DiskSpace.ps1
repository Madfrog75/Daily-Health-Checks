function Get-DiskSpace {
    <#
    .SYNOPSIS
        Check disk space on a remote server via CIM session.
    .DESCRIPTION
        Queries Win32_LogicalDisk for fixed drives, evaluates free space against
        warning/critical thresholds. Supports per-drive threshold overrides.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [CimSession]$CimSession,

        [Parameter(Mandatory)]
        [string]$ServerName,

        [Parameter(Mandatory)]
        [hashtable]$CheckParams,

        [string]$LogPath
    )

    $result = [CheckResult]::new('DiskSpace')
    $result.Health = [HealthStatus]::Normal

    try {
        $logicalDisks = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DriveType = 3" `
            -Property DeviceID, Size, FreeSpace -CimSession $CimSession -ErrorAction Stop

        $decimalPlaces = $CheckParams.DiskSpaceDecimalPlaces
        if ($null -eq $decimalPlaces -or $decimalPlaces -eq '') { $decimalPlaces = 2 }

        foreach ($disk in $logicalDisks) {
            $driveLetter = $disk.DeviceID
            $diskSizeGB = [Math]::Round($disk.Size / 1GB, $decimalPlaces)
            $freeSpaceGB = [Math]::Round($disk.FreeSpace / 1GB, $decimalPlaces)
            $percentFree = if ($disk.Size -gt 0) {
                [Math]::Round(($disk.FreeSpace / $disk.Size) * 100, $decimalPlaces)
            } else { 0 }

            # Determine thresholds (per-drive overrides take priority)
            $warningThreshold = $CheckParams.DiskSpaceWarningPercent
            $criticalThreshold = $CheckParams.DiskSpaceCriticalPercent

            if ($CheckParams.DiskOverrides -and $CheckParams.DiskOverrides.ContainsKey($driveLetter)) {
                $driveOverride = $CheckParams.DiskOverrides[$driveLetter]
                if ($driveOverride.ContainsKey('Warning'))  { $warningThreshold = $driveOverride.Warning }
                if ($driveOverride.ContainsKey('Critical')) { $criticalThreshold = $driveOverride.Critical }
            }

            # Evaluate health
            $diskHealth = [HealthStatus]::Normal
            if ($percentFree -lt $criticalThreshold) {
                $diskHealth = [HealthStatus]::Critical
                if ($result.Health -ne [HealthStatus]::Critical) { $result.Health = [HealthStatus]::Critical }
            }
            elseif ($percentFree -lt $warningThreshold) {
                $diskHealth = [HealthStatus]::Warning
                if ($result.Health -eq [HealthStatus]::Normal) { $result.Health = [HealthStatus]::Warning }
            }

            $result.Details += @{
                DriveLetter      = $driveLetter
                DiskSizeGB       = $diskSizeGB
                FreeSpaceGB      = $freeSpaceGB
                PercentFree      = $percentFree
                Health           = $diskHealth.ToString()
                WarningThreshold = $warningThreshold
                CriticalThreshold = $criticalThreshold
            }
        }

        $result.Message = "$($logicalDisks.Count) drive(s) checked"
    }
    catch {
        $result.Health = [HealthStatus]::Critical
        $result.Message = "Failed: $($_.Exception.Message)"
        Write-HealthCheckLog -Message "Disk space check failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
    }

    return $result
}

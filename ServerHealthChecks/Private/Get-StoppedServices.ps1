function Get-StoppedServices {
    <#
    .SYNOPSIS
        Check for auto-start services that are stopped, with optional restart.
    .DESCRIPTION
        Queries Win32_Service for auto-start services in Stopped state.
        Filters exclusions, optionally attempts to restart stopped services
        with a proper sleep + timeout loop (fixes v3.2 busy-wait bug).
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

    $result = [CheckResult]::new('StoppedServices')
    $result.Health = [HealthStatus]::Normal

    # Build exclusion set
    $excludeNames = @{}
    if ($CheckParams.ServiceExcludeNames) {
        foreach ($name in $CheckParams.ServiceExcludeNames) { $excludeNames[$name] = $true }
    }

    try {
        $stoppedServices = Get-CimInstance -ClassName Win32_Service `
            -Filter "StartMode = 'Auto' AND State = 'Stopped'" `
            -Property DisplayName, Name, State `
            -CimSession $CimSession -ErrorAction Stop

        $stoppedCount = 0

        if ($stoppedServices) {
            $stoppedServices = @($stoppedServices)

            foreach ($svc in $stoppedServices) {
                # Skip excluded services (check both Name and DisplayName)
                if ($excludeNames.ContainsKey($svc.Name) -or $excludeNames.ContainsKey($svc.DisplayName)) {
                    continue
                }

                # Attempt restart if configured
                if ($CheckParams.RestartServices) {
                    try {
                        Invoke-CimMethod -InputObject $svc -MethodName StartService -CimSession $CimSession -ErrorAction Stop | Out-Null
                        Write-HealthCheckLog -Message "Attempting to restart service '$($svc.DisplayName)'" -Level 'INFO' -ServerName $ServerName -LogPath $LogPath

                        # Wait for service to start with sleep and timeout (fixes v3.2 busy-wait)
                        $timeout = 60
                        $elapsed = 0
                        $started = $false
                        while ($elapsed -lt $timeout) {
                            Start-Sleep -Seconds 2
                            $elapsed += 2
                            $currentState = Get-CimInstance -ClassName Win32_Service -Filter "Name = '$($svc.Name)'" `
                                -Property State -CimSession $CimSession -ErrorAction SilentlyContinue
                            if ($currentState.State -eq 'Running') {
                                $started = $true
                                Write-HealthCheckLog -Message "Service '$($svc.DisplayName)' restarted successfully" -Level 'INFO' -ServerName $ServerName -LogPath $LogPath
                                break
                            }
                            if ($currentState.State -ne 'Start Pending') { break }
                        }

                        if ($started) { continue }  # Service is running, skip reporting it
                    }
                    catch {
                        Write-HealthCheckLog -Message "Failed to restart service '$($svc.DisplayName)': $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
                    }
                }

                # Service is still stopped - report it
                $result.Details += @{
                    ServiceDisplayName = $svc.DisplayName
                    ServiceName        = $svc.Name
                }
                $stoppedCount++
                $result.Health = [HealthStatus]::Critical
            }
        }

        if ($stoppedCount -eq 0) {
            $result.Message = 'No stopped services'
            $result.Details += @{
                ServiceDisplayName = 'No stopped services'
                ServiceName        = 'N/A'
            }
        }
        else {
            $result.Message = "$stoppedCount stopped service(s)"
        }
    }
    catch {
        $result.Health = [HealthStatus]::Critical
        $result.Message = "Failed: $($_.Exception.Message)"
        $result.Details += @{
            ServiceDisplayName = 'Error getting service information'
            ServiceName        = 'N/A'
        }
        Write-HealthCheckLog -Message "Stopped services check failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
    }

    return $result
}

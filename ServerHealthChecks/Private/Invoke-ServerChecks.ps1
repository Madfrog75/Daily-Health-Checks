function Invoke-ServerChecks {
    <#
    .SYNOPSIS
        Run all enabled checks against a single server using a shared CIM session.
    .DESCRIPTION
        Creates a CIM session, runs each enabled check, collects results into
        a ServerCheckResult object. Designed to run inside a runspace.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ServerTarget]$Server,

        [Parameter(Mandatory)]
        [HealthCheckConfig]$Config,

        [string]$LogPath
    )

    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $serverResult = [ServerCheckResult]::new($Server.Name)
    $serverResult.FQDN = $Server.FQDN
    $serverResult.IsOnline = $Server.IsOnline

    # If server is offline, return immediately with Critical status
    if (-not $Server.IsOnline) {
        $serverResult.PingResult = 'Offline'
        $serverResult.OverallHealth = [HealthStatus]::Critical
        $stopwatch.Stop()
        $serverResult.DurationSeconds = $stopwatch.Elapsed.TotalSeconds
        return $serverResult
    }

    $serverResult.PingResult = 'Online'

    # Merge server-specific overrides
    $checkParams = Merge-ServerOverrides -Config $Config -ServerName $Server.Name -LogPath $LogPath

    # Execute pre-command if configured
    if ($checkParams.PreCommand -and $checkParams.PreCommand -ne '') {
        try {
            Invoke-Command -ComputerName $Server.FQDN -ScriptBlock ([scriptblock]::Create($checkParams.PreCommand)) -ErrorAction Stop
            Write-HealthCheckLog -Message "Pre-command executed" -Level 'INFO' -ServerName $Server.Name -LogPath $LogPath
        }
        catch {
            Write-HealthCheckLog -Message "Pre-command failed: $($_.Exception.Message)" -Level 'WARN' -ServerName $Server.Name -LogPath $LogPath
        }
    }

    # Create CIM session with retry
    $cimSession = $null
    try {
        $cimSession = Invoke-WithRetry -ScriptBlock {
            $sessionParams = @{ ComputerName = $Server.FQDN; ErrorAction = 'Stop' }
            if ($Server.Credential) { $sessionParams['Credential'] = $Server.Credential }

            try {
                $wsmanOption = New-CimSessionOption -Protocol Wsman
                New-CimSession @sessionParams -SessionOption $wsmanOption
            }
            catch {
                $dcomOption = New-CimSessionOption -Protocol Dcom
                New-CimSession @sessionParams -SessionOption $dcomOption
            }
        } -MaxAttempts $Config.RetryAttempts -DelaySeconds $Config.RetryDelaySeconds `
          -OperationName "CIM Session ($($Server.Name))" -LogPath $LogPath
    }
    catch {
        Write-HealthCheckLog -Message "Failed to create CIM session: $($_.Exception.Message)" -Level 'ERROR' -ServerName $Server.Name -LogPath $LogPath

        # Return Critical result for all checks
        $serverResult.OverallHealth = [HealthStatus]::Critical
        $stopwatch.Stop()
        $serverResult.DurationSeconds = $stopwatch.Elapsed.TotalSeconds
        return $serverResult
    }

    try {
        # --- Run enabled checks ---

        if ($checkParams.CheckServerDetails) {
            Write-HealthCheckLog -Message "Running ServerDetails check" -Level 'DEBUG' -ServerName $Server.Name -LogPath $LogPath
            $checkResult = Get-ServerDetails -CimSession $cimSession -ServerName $Server.Name -CheckParams $checkParams -LogPath $LogPath
            $serverResult.AddCheck($checkResult)
        }

        if ($checkParams.CheckDiskSpace) {
            Write-HealthCheckLog -Message "Running DiskSpace check" -Level 'DEBUG' -ServerName $Server.Name -LogPath $LogPath
            $checkResult = Get-DiskSpace -CimSession $cimSession -ServerName $Server.Name -CheckParams $checkParams -LogPath $LogPath
            $serverResult.AddCheck($checkResult)
        }

        if ($checkParams.CheckEventLogs) {
            Write-HealthCheckLog -Message "Running EventLogs check" -Level 'DEBUG' -ServerName $Server.Name -LogPath $LogPath
            $checkResult = Get-EventLogEntries -CimSession $cimSession -ServerName $Server.Name -CheckParams $checkParams -LogPath $LogPath
            $serverResult.AddCheck($checkResult)
        }

        if ($checkParams.CheckUnexpectedRestarts) {
            Write-HealthCheckLog -Message "Running UnexpectedRestarts check" -Level 'DEBUG' -ServerName $Server.Name -LogPath $LogPath
            $checkResult = Get-UnexpectedRestarts -CimSession $cimSession -ServerName $Server.Name -LogPath $LogPath
            $serverResult.AddCheck($checkResult)
        }

        if ($checkParams.CheckStoppedServices) {
            Write-HealthCheckLog -Message "Running StoppedServices check" -Level 'DEBUG' -ServerName $Server.Name -LogPath $LogPath
            $checkResult = Get-StoppedServices -CimSession $cimSession -ServerName $Server.Name -CheckParams $checkParams -LogPath $LogPath
            $serverResult.AddCheck($checkResult)
        }

        if ($checkParams.CheckAntivirus) {
            Write-HealthCheckLog -Message "Running Antivirus check" -Level 'DEBUG' -ServerName $Server.Name -LogPath $LogPath
            $checkResult = Get-AntivirusStatus -CimSession $cimSession -ServerName $Server.Name -CheckParams $checkParams -LogPath $LogPath
            $serverResult.AddCheck($checkResult)
        }

        if ($checkParams.CheckWindowsUpdates) {
            Write-HealthCheckLog -Message "Running WindowsUpdateStatus check" -Level 'DEBUG' -ServerName $Server.Name -LogPath $LogPath
            # Pass credential through for WUA mode (Invoke-Command needs it)
            if ($Server.Credential) { $checkParams['ServerCredential'] = $Server.Credential }
            $checkResult = Get-WindowsUpdateStatus -CimSession $cimSession -ServerName $Server.Name -CheckParams $checkParams -LogPath $LogPath
            $serverResult.AddCheck($checkResult)
        }
    }
    finally {
        # Always clean up CIM session
        if ($cimSession) {
            Remove-CimSession -CimSession $cimSession -ErrorAction SilentlyContinue
        }
    }

    # Execute post-command if configured
    if ($checkParams.PostCommand -and $checkParams.PostCommand -ne '') {
        try {
            Invoke-Command -ComputerName $Server.FQDN -ScriptBlock ([scriptblock]::Create($checkParams.PostCommand)) -ErrorAction Stop
            Write-HealthCheckLog -Message "Post-command executed" -Level 'INFO' -ServerName $Server.Name -LogPath $LogPath
        }
        catch {
            Write-HealthCheckLog -Message "Post-command failed: $($_.Exception.Message)" -Level 'WARN' -ServerName $Server.Name -LogPath $LogPath
        }
    }

    $stopwatch.Stop()
    $serverResult.DurationSeconds = $stopwatch.Elapsed.TotalSeconds
    Write-HealthCheckLog -Message "All checks completed in $([Math]::Round($serverResult.DurationSeconds, 1))s" -Level 'INFO' -ServerName $Server.Name -LogPath $LogPath

    return $serverResult
}

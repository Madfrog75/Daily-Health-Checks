function Invoke-HealthCheck {
    <#
    .SYNOPSIS
        Main entry point for ServerHealthChecks v4.0.
        Orchestrates parallel server checks via runspace pool.
    .DESCRIPTION
        1. Loads config and discovers servers (AD or static list)
        2. Runs parallel pre-flight connectivity test
        3. Processes online servers through runspace pool (ThrottleLimit concurrent)
        4. Runs enabled plugins (parallelized where independent)
        5. Generates HTML report and sends email
    .EXAMPLE
        $results = Invoke-HealthCheck -ConfigPath '.\HealthCheck.config.psd1'
    .EXAMPLE
        Invoke-HealthCheck -ConfigPath '.\HealthCheck.config.psd1' -Verbose
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ConfigPath
    )

    $totalStopwatch = [Diagnostics.Stopwatch]::StartNew()

    # --- Load Configuration ---
    $config = New-HealthCheckConfig -Path $ConfigPath

    # Setup output directories
    foreach ($dir in @($config.OutputDirectory, $config.ArchiveDirectory, $config.LogDirectory)) {
        if ($dir -and -not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
    }

    $logPath = Join-Path $config.LogDirectory ("HealthCheck_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))

    Write-HealthCheckLog -Message "ServerHealthChecks v4.0 starting" -Level 'INFO' -LogPath $logPath
    Write-HealthCheckLog -Message "Client: $($config.ClientName), ThrottleLimit: $($config.ThrottleLimit)" -Level 'INFO' -LogPath $logPath

    # --- Server Discovery ---
    Write-HealthCheckLog -Message "Starting server discovery ($($config.DiscoveryMethod))" -Level 'INFO' -LogPath $logPath
    $servers = Get-ServerDiscovery -Config $config -LogPath $logPath

    if (-not $servers -or $servers.Count -eq 0) {
        Write-HealthCheckLog -Message "No servers discovered. Exiting." -Level 'ERROR' -LogPath $logPath
        throw "No servers discovered. Check discovery configuration."
    }

    Write-HealthCheckLog -Message "Discovered $($servers.Count) server(s)" -Level 'INFO' -LogPath $logPath

    # --- Pre-flight Connectivity Test ---
    Write-HealthCheckLog -Message "Running pre-flight connectivity test" -Level 'INFO' -LogPath $logPath
    $servers = Test-ServerConnectivity -Servers $servers -ThrottleLimit $config.ThrottleLimit -LogPath $logPath

    $onlineServers = @($servers | Where-Object { $_.IsOnline })
    $offlineServers = @($servers | Where-Object { -not $_.IsOnline })

    Write-HealthCheckLog -Message "Online: $($onlineServers.Count), Offline: $($offlineServers.Count)" -Level 'INFO' -LogPath $logPath

    # --- Prepare offline server results ---
    $allResults = [System.Collections.ArrayList]::new()

    foreach ($offlineSrv in $offlineServers) {
        $offlineResult = [ServerCheckResult]::new($offlineSrv.Name)
        $offlineResult.FQDN = $offlineSrv.FQDN
        $offlineResult.IsOnline = $false
        $offlineResult.PingResult = 'Offline'
        $offlineResult.OverallHealth = [HealthStatus]::Critical
        $allResults.Add($offlineResult) | Out-Null
    }

    # --- Parallel Server Checks via Runspace Pool ---
    if ($onlineServers.Count -gt 0) {
        Write-HealthCheckLog -Message "Starting parallel server checks (ThrottleLimit=$($config.ThrottleLimit))" -Level 'INFO' -LogPath $logPath

        $modulePath = Split-Path $PSScriptRoot -Parent

        $runspacePool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(
            1, $config.ThrottleLimit,
            [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        )
        $runspacePool.Open()

        $jobs = [System.Collections.ArrayList]::new()

        foreach ($server in $onlineServers) {
            $ps = [System.Management.Automation.PowerShell]::Create()
            $ps.RunspacePool = $runspacePool

            # Each runspace imports the module and runs Invoke-ServerChecks
            $scriptBlock = {
                param($ModulePath, $ServerData, $ConfigPath, $LogPath)

                Import-Module $ModulePath -Force

                # Reconstruct config
                $config = New-HealthCheckConfig -Path $ConfigPath

                # Reconstruct ServerTarget
                $server = [ServerTarget]::new($ServerData.Name, $ServerData.FQDN)
                $server.IsOnline = $true
                if ($ServerData.CredentialPath) {
                    try {
                        $server.SetCredential((Get-StoredCredential -Path $ServerData.CredentialPath -UserName $ServerData.CredentialUser -LogPath $LogPath))
                    } catch {}
                }

                Invoke-ServerChecks -Server $server -Config $config -LogPath $LogPath
            }

            # Serialize server data for the runspace
            $serverData = @{
                Name           = $server.Name
                FQDN           = $server.FQDN
                CredentialPath = $server.CredentialPath
                CredentialUser = $server.CredentialUserName
            }

            $ps.AddScript($scriptBlock).
                AddArgument($modulePath).
                AddArgument($serverData).
                AddArgument((Resolve-Path $ConfigPath).Path).
                AddArgument($logPath) | Out-Null

            $handle = $ps.BeginInvoke()

            $jobs.Add(@{
                PowerShell = $ps
                Handle     = $handle
                Server     = $server
            }) | Out-Null
        }

        # --- Collect Results ---
        Write-HealthCheckLog -Message "Waiting for $($jobs.Count) server check job(s) to complete" -Level 'INFO' -LogPath $logPath

        foreach ($job in $jobs) {
            try {
                # Wait with timeout
                if (-not $job.Handle.AsyncWaitHandle.WaitOne([TimeSpan]::FromSeconds($config.TimeoutSeconds))) {
                    Write-HealthCheckLog -Message "Server check timed out after $($config.TimeoutSeconds)s" -Level 'ERROR' -ServerName $job.Server.Name -LogPath $logPath
                    $timeoutResult = [ServerCheckResult]::new($job.Server.Name)
                    $timeoutResult.FQDN = $job.Server.FQDN
                    $timeoutResult.IsOnline = $true
                    $timeoutResult.PingResult = 'Online'
                    $timeoutResult.OverallHealth = [HealthStatus]::Error
                    $allResults.Add($timeoutResult) | Out-Null
                    $job.PowerShell.Stop()
                    continue
                }

                $jobResult = $job.PowerShell.EndInvoke($job.Handle)

                if ($job.PowerShell.Streams.Error.Count -gt 0) {
                    foreach ($err in $job.PowerShell.Streams.Error) {
                        Write-HealthCheckLog -Message "Runspace error: $($err.Exception.Message)" -Level 'ERROR' -ServerName $job.Server.Name -LogPath $logPath
                    }
                }

                if ($jobResult -and $jobResult.Count -gt 0) {
                    $allResults.Add($jobResult[0]) | Out-Null
                }
                else {
                    $errorResult = [ServerCheckResult]::new($job.Server.Name)
                    $errorResult.FQDN = $job.Server.FQDN
                    $errorResult.IsOnline = $true
                    $errorResult.OverallHealth = [HealthStatus]::Error
                    $allResults.Add($errorResult) | Out-Null
                }
            }
            catch {
                Write-HealthCheckLog -Message "Failed to collect result: $($_.Exception.Message)" -Level 'ERROR' -ServerName $job.Server.Name -LogPath $logPath
                $errorResult = [ServerCheckResult]::new($job.Server.Name)
                $errorResult.FQDN = $job.Server.FQDN
                $errorResult.OverallHealth = [HealthStatus]::Error
                $allResults.Add($errorResult) | Out-Null
            }
            finally {
                $job.PowerShell.Dispose()
            }
        }

        $runspacePool.Close()
        $runspacePool.Dispose()
    }

    Write-HealthCheckLog -Message "Server checks complete: $($allResults.Count) result(s)" -Level 'INFO' -LogPath $logPath

    # Sort results by server name
    $sortedResults = $allResults | Sort-Object -Property ServerName

    # --- Run Plugins ---
    $pluginResults = [System.Collections.ArrayList]::new()

    $pluginDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'Plugins'
    if (Test-Path $pluginDir) {
        foreach ($pluginName in $config.Plugins.Keys) {
            $pluginConfig = $config.Plugins[$pluginName]
            if ($pluginConfig.Enabled) {
                $pluginScriptPath = Join-Path $pluginDir "$pluginName\${pluginName}Plugin.ps1"
                if (Test-Path $pluginScriptPath) {
                    Write-HealthCheckLog -Message "Running plugin: $pluginName" -Level 'INFO' -LogPath $logPath
                    try {
                        . $pluginScriptPath
                        $pluginClass = New-Object "${pluginName}Plugin"
                        $pluginClass.GlobalConfig = $config
                        $pluginClass.PluginDirectory = Join-Path $pluginDir $pluginName

                        # Load plugin config if exists
                        $pluginConfigPath = Join-Path $pluginDir "$pluginName\${pluginName}Plugin.config.psd1"
                        if (Test-Path $pluginConfigPath) {
                            $pluginClass.LoadConfig($pluginConfigPath)
                        }

                        if ($pluginClass.Test()) {
                            $pluginStopwatch = [Diagnostics.Stopwatch]::StartNew()
                            $pluginResult = $pluginClass.Invoke()
                            $pluginStopwatch.Stop()
                            $pluginResult.DurationSeconds = $pluginStopwatch.Elapsed.TotalSeconds
                            $pluginResult.HtmlFragment = $pluginClass.GetHtmlFragment($pluginResult)
                            $pluginResults.Add($pluginResult) | Out-Null
                            Write-HealthCheckLog -Message "Plugin '$pluginName' completed in $([Math]::Round($pluginResult.DurationSeconds, 1))s" -Level 'INFO' -LogPath $logPath
                        }
                        else {
                            Write-HealthCheckLog -Message "Plugin '$pluginName' pre-check failed, skipping" -Level 'WARN' -LogPath $logPath
                        }
                    }
                    catch {
                        Write-HealthCheckLog -Message "Plugin '$pluginName' failed: $($_.Exception.Message)" -Level 'ERROR' -LogPath $logPath
                        $failedPlugin = [PluginResult]::new($pluginName)
                        $failedPlugin.OverallHealth = [HealthStatus]::Error
                        $failedPlugin.Message = "Plugin failed: $($_.Exception.Message)"
                        $pluginResults.Add($failedPlugin) | Out-Null
                    }
                }
                else {
                    Write-HealthCheckLog -Message "Plugin script not found: $pluginScriptPath" -Level 'WARN' -LogPath $logPath
                }
            }
        }
    }

    # --- Generate Report ---
    $reportPath = $null
    $startTime = $totalStopwatch.Elapsed  # Capture for report metadata

    if ($config.ReportEnabled) {
        Write-HealthCheckLog -Message "Generating report" -Level 'INFO' -LogPath $logPath
        try {
            $reportParams = @{
                ServerResults = $sortedResults
                PluginResults = $pluginResults
                Config        = $config
                StartTime     = $totalStopwatch.Elapsed
                LogPath       = $logPath
            }

            $reportPath = Get-HealthCheckReport @reportParams

            if ($reportPath) {
                Write-HealthCheckLog -Message "Report saved: $reportPath" -Level 'INFO' -LogPath $logPath
            }
        }
        catch {
            Write-HealthCheckLog -Message "Report generation failed: $($_.Exception.Message)" -Level 'ERROR' -LogPath $logPath
        }
    }

    # --- Send Email ---
    if ($config.EmailEnabled) {
        Write-HealthCheckLog -Message "Sending email" -Level 'INFO' -LogPath $logPath
        try {
            $emailParams = @{
                Config        = $config
                ReportPath    = $reportPath
                ServerResults = $sortedResults
                LogPath       = $logPath
            }
            if ($config.AttachErrorLog -and (Test-Path $logPath)) {
                $emailParams['AttachmentPath'] = $logPath
            }
            Send-HealthCheckEmail @emailParams
        }
        catch {
            Write-HealthCheckLog -Message "Email failed: $($_.Exception.Message)" -Level 'ERROR' -LogPath $logPath
        }
    }

    # --- Save Results ---
    $resultsPath = Join-Path $config.OutputDirectory ("HealthCheck_{0}.json" -f (Get-Date -Format 'yyyyMMdd'))
    $outputObject = @{
        ClientName    = $config.ClientName
        Timestamp     = (Get-Date).ToString('o')
        ServerResults = $sortedResults
        PluginResults = $pluginResults
    }
    $outputObject | ConvertTo-Json -Depth 10 | Out-File -FilePath $resultsPath -Encoding UTF8

    # Archive
    $archivePath = Join-Path $config.ArchiveDirectory ("HealthCheck_{0}.json" -f (Get-Date -Format 'yyyyMMdd'))
    Copy-Item -Path $resultsPath -Destination $archivePath -Force -ErrorAction SilentlyContinue

    $totalStopwatch.Stop()
    Write-HealthCheckLog -Message "ServerHealthChecks v4.0 completed in $([Math]::Round($totalStopwatch.Elapsed.TotalMinutes, 1)) minutes" -Level 'INFO' -LogPath $logPath

    # Return results for pipeline use
    return @{
        ServerResults = $sortedResults
        PluginResults = $pluginResults
        ReportPath    = $reportPath
        LogPath       = $logPath
        Duration      = $totalStopwatch.Elapsed
    }
}

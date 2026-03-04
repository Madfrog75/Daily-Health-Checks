function Test-ServerConnectivity {
    <#
    .SYNOPSIS
        Parallel pre-flight ping + WinRM port test. Marks servers online/offline.
    .DESCRIPTION
        Uses runspace pool for parallel connectivity testing.
        Eliminates offline servers before entering the main check loop.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ServerTarget[]]$Servers,

        [int]$ThrottleLimit = 20,

        [int]$TimeoutMs = 2000,

        [string]$LogPath
    )

    Write-HealthCheckLog -Message "Testing connectivity for $($Servers.Count) servers (ThrottleLimit=$ThrottleLimit)" -Level 'INFO' -LogPath $LogPath

    $scriptBlock = {
        param($ServerName, $TimeoutMs)

        $result = @{
            ServerName = $ServerName
            IsOnline   = $false
            PingResult = 'Timeout'
            LatencyMs  = 0
            WinRM      = $false
        }

        # Ping test
        try {
            $ping = New-Object System.Net.NetworkInformation.Ping
            $reply = $ping.Send($ServerName, $TimeoutMs)
            if ($reply.Status -eq 'Success') {
                $result.IsOnline = $true
                $result.PingResult = 'Success'
                $result.LatencyMs = $reply.RoundtripTime
            }
            else {
                $result.PingResult = $reply.Status.ToString()
            }
            $ping.Dispose()
        }
        catch {
            $result.PingResult = "Error: $($_.Exception.Message)"
        }

        # WinRM port test (5985) if ping succeeded
        if ($result.IsOnline) {
            try {
                $tcp = New-Object System.Net.Sockets.TcpClient
                $connectTask = $tcp.ConnectAsync($ServerName, 5985)
                if ($connectTask.Wait($TimeoutMs)) {
                    $result.WinRM = $tcp.Connected
                }
                $tcp.Close()
                $tcp.Dispose()
            }
            catch {
                # WinRM port test failure is non-fatal; DCOM fallback may work
            }
        }

        return $result
    }

    # Create runspace pool
    $runspacePool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, $ThrottleLimit)
    $runspacePool.Open()

    $jobs = @()

    foreach ($server in $Servers) {
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.RunspacePool = $runspacePool
        $ps.AddScript($scriptBlock).AddArgument($server.FQDN).AddArgument($TimeoutMs) | Out-Null

        $jobs += @{
            PowerShell = $ps
            Handle     = $ps.BeginInvoke()
            Server     = $server
        }
    }

    # Collect results
    $onlineCount = 0
    $offlineCount = 0

    foreach ($job in $jobs) {
        try {
            $result = $job.PowerShell.EndInvoke($job.Handle)
            if ($result -and $result.Count -gt 0) {
                $connectResult = $result[0]
                $job.Server.IsOnline = $connectResult.IsOnline
            }
        }
        catch {
            Write-HealthCheckLog -Message "Connectivity test error for $($job.Server.Name): $($_.Exception.Message)" -Level 'WARN' -LogPath $LogPath
            $job.Server.IsOnline = $false
        }
        finally {
            $job.PowerShell.Dispose()
        }

        if ($job.Server.IsOnline) { $onlineCount++ } else { $offlineCount++ }
    }

    $runspacePool.Close()
    $runspacePool.Dispose()

    Write-HealthCheckLog -Message "Connectivity test complete: $onlineCount online, $offlineCount offline" -Level 'INFO' -LogPath $LogPath

    return $Servers
}

class DHCPPlugin : PluginBase {

    DHCPPlugin() : base('DHCP') {
        $this.Description = 'DHCP server scope statistics and failover checks'
    }

    [bool] Test() {
        return [bool](Get-Module -ListAvailable -Name DhcpServer)
    }

    [PluginResult] Invoke() {
        $result = [PluginResult]::new('DHCP')
        Import-Module DhcpServer -ErrorAction Stop

        $cfg = $this.Config

        # Build exclusion sets
        $excludeServers = @{}
        if ($cfg.ExcludeServers) { foreach ($s in $cfg.ExcludeServers) { $excludeServers[$s] = $true } }
        $excludeScopes = @{}
        if ($cfg.ExcludeScopes) { foreach ($s in $cfg.ExcludeScopes) { $excludeScopes[$s] = $true } }

        try {
            $dhcpServers = Get-DhcpServerInDC -ErrorAction Stop

            foreach ($dhcpServer in $dhcpServers) {
                # Skip excluded servers
                if ($excludeServers.ContainsKey($dhcpServer.DnsName) -or $excludeServers.ContainsKey([string]$dhcpServer.IPAddress)) { continue }

                $serverData = @{
                    Section    = 'DhcpServer'
                    Name       = [string]$dhcpServer.DnsName
                    IP         = [string]$dhcpServer.IPAddress
                    Failovers  = @()
                    Scopes     = @()
                }

                # Failover relationships
                if ($cfg.CheckFailOver) {
                    try {
                        $failovers = @(Get-DhcpServerv4Failover -ComputerName $dhcpServer.DnsName -ErrorAction Stop)
                        foreach ($fo in $failovers) {
                            $stateHealth = if ($fo.State -eq 'Normal') { 'Normal' } else { 'Critical' }
                            if ($stateHealth -eq 'Critical') { $result.OverallHealth = [HealthStatus]::Critical }

                            $serverData.Failovers += @{
                                Name                = [string]$fo.Name
                                PartnerServer       = [string]$fo.PartnerServer
                                Mode                = [string]$fo.Mode
                                LoadBalancePercent   = [string]$fo.LoadBalancePercent
                                ServerRole          = [string]$fo.ServerRole
                                State               = [string]$fo.State
                                StateHealth         = $stateHealth
                                AutoStateTransition = [string]$fo.AutoStateTransition
                                ScopeIds            = @($fo.ScopeId | ForEach-Object { [string]$_ })
                            }
                        }
                    }
                    catch {
                        $serverData.Failovers = @(@{ Name = "Error: $($_.Exception.Message)" })
                    }
                }

                # Scopes
                try {
                    $scopes = Get-DhcpServerv4Scope -ComputerName $dhcpServer.DnsName -ErrorAction Stop

                    foreach ($scope in $scopes) {
                        # Skip excluded
                        if ($excludeScopes.ContainsKey($scope.Name) -or $excludeScopes.ContainsKey([string]$scope.ScopeId)) { continue }

                        $stats = Get-DhcpServerv4ScopeStatistics -ScopeId $scope.ScopeId -ComputerName $dhcpServer.DnsName -ErrorAction SilentlyContinue
                        $pctInUse = if ($stats) { [Math]::Round($stats.PercentageInUse, 2) } else { 0 }

                        # Determine health
                        $pctHealth = 'Normal'
                        if ($pctInUse -gt $cfg.PercentageInUseCriticalThreshold) {
                            $pctHealth = 'Critical'
                            $result.OverallHealth = [HealthStatus]::Critical
                        }
                        elseif ($pctInUse -gt $cfg.PercentageInUseWarningThreshold) {
                            $pctHealth = 'Warning'
                            if ($result.OverallHealth -eq [HealthStatus]::Normal) { $result.OverallHealth = [HealthStatus]::Warning }
                        }

                        $stateHealth = if ($scope.State -eq 'Active') { 'Normal' } else { 'Critical' }

                        $scopeData = @{
                            ID                 = [string]$scope.ScopeId
                            Name               = [string]$scope.Name
                            SubnetMask         = [string]$scope.SubnetMask
                            State              = [string]$scope.State
                            StateHealth        = $stateHealth
                            StartRange         = [string]$scope.StartRange
                            EndRange           = [string]$scope.EndRange
                            LeaseDuration      = [string]$scope.LeaseDuration
                            Free               = if ($stats) { [string]$stats.Free } else { '0' }
                            InUse              = if ($stats) { [string]$stats.InUse } else { '0' }
                            PercentageInUse    = [string]$pctInUse
                            PercentageInUseHealth = $pctHealth
                            Reserved           = if ($stats) { [string]$stats.Reserved } else { '0' }
                            FailOverName       = ''
                            Reservations       = @()
                        }

                        # Check failover for this scope
                        if ($cfg.CheckFailOver -and $serverData.Failovers.Count -gt 0) {
                            foreach ($fo in $serverData.Failovers) {
                                if ($fo.ScopeIds -and $fo.ScopeIds -contains [string]$scope.ScopeId) {
                                    $scopeData.FailOverName = $fo.Name
                                    break
                                }
                            }
                            if (-not $scopeData.FailOverName) { $scopeData.FailOverName = 'None' }
                        }

                        # Reservations
                        if ($cfg.CheckReservations) {
                            try {
                                $reservations = @(Get-DhcpServerv4Reservation -ScopeId $scope.ScopeId -ComputerName $dhcpServer.DnsName -ErrorAction Stop)
                                foreach ($res in $reservations) {
                                    $scopeData.Reservations += @{
                                        IP          = [string]$res.IPAddress
                                        ClientID    = [string]$res.ClientId
                                        Name        = [string]$res.Name
                                        Description = [string]$res.Description
                                    }
                                }
                            }
                            catch {}
                        }

                        $serverData.Scopes += $scopeData
                    }
                }
                catch {
                    $serverData.Scopes = @(@{ Name = "Error: $($_.Exception.Message)" })
                }

                $result.Data += $serverData
            }
        }
        catch {
            $result.OverallHealth = [HealthStatus]::Critical
            $result.Message = "DHCP check failed: $($_.Exception.Message)"
        }

        return $result
    }

    [string] GetHtmlFragment([PluginResult]$result) {
        $sb = [System.Text.StringBuilder]::new(8192)

        foreach ($server in $result.Data) {
            if ($server.Section -ne 'DhcpServer') { continue }

            $sb.Append("<h4>$($server.Name) ($($server.IP))</h4>") | Out-Null

            # Failover table
            if ($server.Failovers -and $server.Failovers.Count -gt 0 -and $server.Failovers[0].Name -notlike 'Error:*') {
                $sb.Append("<h5>Failover Relationships</h5>") | Out-Null
                $sb.Append("<table><tr><th>Name</th><th>Partner</th><th>Mode</th><th>State</th></tr>") | Out-Null
                foreach ($fo in $server.Failovers) {
                    $rowClass = if ($fo.StateHealth -eq 'Critical') { " class='row-Critical'" } else { '' }
                    $sb.Append("<tr$rowClass><td>$($fo.Name)</td><td>$($fo.PartnerServer)</td><td>$($fo.Mode)</td><td><span class='badge badge-$($fo.StateHealth)'>$($fo.State)</span></td></tr>") | Out-Null
                }
                $sb.Append("</table>") | Out-Null
            }

            # Scopes table
            $sb.Append("<h5>Scopes</h5>") | Out-Null
            $sb.Append("<table><tr><th>Scope</th><th>Name</th><th>State</th><th>Range</th><th>Free</th><th>In Use</th><th>% Used</th></tr>") | Out-Null
            foreach ($scope in $server.Scopes) {
                $rowClass = ''
                if ($scope.PercentageInUseHealth -eq 'Critical') { $rowClass = " class='row-Critical'" }
                elseif ($scope.PercentageInUseHealth -eq 'Warning') { $rowClass = " class='row-Warning'" }

                $sb.Append("<tr$rowClass><td>$($scope.ID)</td><td>$($scope.Name)</td><td><span class='badge badge-$($scope.StateHealth)'>$($scope.State)</span></td><td>$($scope.StartRange)-$($scope.EndRange)</td><td>$($scope.Free)</td><td>$($scope.InUse)</td><td>$($scope.PercentageInUse)%</td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        return $sb.ToString()
    }
}

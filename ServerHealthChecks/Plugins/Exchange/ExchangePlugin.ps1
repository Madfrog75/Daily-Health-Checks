class ExchangePlugin : PluginBase {

    hidden [System.Management.Automation.Runspaces.PSSession]$Session

    ExchangePlugin() : base('Exchange') {
        $this.Description = 'Exchange Server database, DAG, queue, and certificate checks'
    }

    [bool] Test() {
        # Either remote URI or local Exchange snapin must be available
        $cfg = $this.Config
        if ($cfg.ConnectionUri) { return $true }
        return [bool](Get-PSSnapin -Registered -Name 'Microsoft.Exchange.Management.PowerShell.*' -ErrorAction SilentlyContinue)
    }

    [PluginResult] Invoke() {
        $result = [PluginResult]::new('Exchange')
        $cfg = $this.Config

        try {
            # Connect via Invoke-Command session (replaces slow Import-PSSession -AllowClobber)
            if ($cfg.ConnectionUri) {
                $this.Session = New-PSSession -ConfigurationName Microsoft.Exchange `
                    -ConnectionUri $cfg.ConnectionUri -ErrorAction Stop
            }

            # --- Database Stats ---
            if ($cfg.CheckDatabaseStats) {
                try {
                    $databases = $this.InvokeExchange({ Get-MailboxDatabase -Status | Select-Object Name, Server, Mounted, DatabaseSize, AvailableNewMailboxSpace })
                    foreach ($db in $databases) {
                        $mountedHealth = if ($db.Mounted) { 'Normal' } else { 'Critical' }
                        if (-not $db.Mounted) { $result.OverallHealth = [HealthStatus]::Critical }

                        $mailboxCount = @($this.InvokeExchange([scriptblock]::Create("Get-Mailbox -Database '$($db.Name)' -ResultSize Unlimited"))).Count

                        $result.Data += @{
                            Section       = 'DatabaseStats'
                            Name          = $db.Name
                            Server        = [string]$db.Server
                            Mounted       = [string]$db.Mounted
                            MountedHealth = $mountedHealth
                            DatabaseSize  = [string]$db.DatabaseSize
                            WhiteSpace    = [string]$db.AvailableNewMailboxSpace
                            MailboxCount  = $mailboxCount
                        }
                    }
                }
                catch { $result.Data += @{ Section = 'DatabaseStats'; Error = $_.Exception.Message } }
            }

            # --- Top Users ---
            if ($cfg.CheckDatabaseTopUsers) {
                try {
                    $databases = $this.InvokeExchange({ Get-MailboxDatabase | Select-Object Name })
                    foreach ($db in $databases) {
                        $stats = $this.InvokeExchange([scriptblock]::Create(
                            "Get-MailboxStatistics -Database '$($db.Name)' | Sort-Object TotalItemSize -Descending | Select-Object DisplayName, ItemCount, TotalItemSize -First $($cfg.TopUsersCount)"
                        ))
                        foreach ($user in $stats) {
                            $result.Data += @{
                                Section     = 'TopUsers'
                                Database    = $db.Name
                                DisplayName = $user.DisplayName
                                ItemCount   = [string]$user.ItemCount
                                TotalSize   = [string]$user.TotalItemSize
                            }
                        }
                    }
                }
                catch { $result.Data += @{ Section = 'TopUsers'; Error = $_.Exception.Message } }
            }

            # --- DAG Health ---
            if ($cfg.CheckDAGHealth) {
                try {
                    $dags = $this.InvokeExchange({ Get-DatabaseAvailabilityGroup | Select-Object Name, Servers })
                    foreach ($dag in $dags) {
                        $dagData = @{ Section = 'DAGHealth'; DagName = $dag.Name; Databases = @(); ReplicationHealth = @() }

                        $copyStatuses = $this.InvokeExchange([scriptblock]::Create(
                            "`$servers = (Get-DatabaseAvailabilityGroup '$($dag.Name)').Servers; foreach (`$s in `$servers) { Get-MailboxDatabaseCopyStatus -Server `$s }"
                        ))

                        foreach ($copy in $copyStatuses) {
                            $statusHealth = if ($copy.Status -in @('Healthy', 'Mounted')) { 'Normal' } else { 'Critical' }
                            $copyQueueHealth = if ($copy.CopyQueueLength -eq 0) { 'Normal' } elseif ($copy.CopyQueueLength -le $cfg.QueueThreshold) { 'Warning' } else { 'Critical' }
                            $replayQueueHealth = if ($copy.ReplayQueueLength -eq 0) { 'Normal' } elseif ($copy.ReplayQueueLength -le $cfg.QueueThreshold) { 'Warning' } else { 'Critical' }
                            $indexHealth = if ($copy.ContentIndexState -eq 'Healthy') { 'Normal' } else { 'Critical' }

                            if ($statusHealth -eq 'Critical' -or $copyQueueHealth -eq 'Critical' -or $indexHealth -eq 'Critical') {
                                $result.OverallHealth = [HealthStatus]::Critical
                            }

                            $dagData.Databases += @{
                                DatabaseName     = [string]$copy.DatabaseName
                                MailboxServer    = [string]$copy.MailboxServer
                                Status           = [string]$copy.Status
                                StatusHealth     = $statusHealth
                                CopyQueueLength  = [string]$copy.CopyQueueLength
                                CopyQueueHealth  = $copyQueueHealth
                                ReplayQueueLength = [string]$copy.ReplayQueueLength
                                ReplayQueueHealth = $replayQueueHealth
                                ContentIndex     = [string]$copy.ContentIndexState
                                IndexHealth      = $indexHealth
                            }
                        }

                        # Test-ReplicationHealth per server
                        foreach ($server in $dag.Servers) {
                            try {
                                $replHealth = $this.InvokeExchange([scriptblock]::Create("Test-ReplicationHealth -Server '$server'"))
                                foreach ($test in $replHealth) {
                                    $testHealth = if ($test.Result -eq 'Passed') { 'Normal' } else { 'Critical' }
                                    $dagData.ReplicationHealth += @{
                                        Server = [string]$server
                                        Check  = [string]$test.Check
                                        Result = [string]$test.Result
                                        Health = $testHealth
                                    }
                                }
                            }
                            catch {}
                        }

                        $result.Data += $dagData
                    }
                }
                catch { $result.Data += @{ Section = 'DAGHealth'; Error = $_.Exception.Message } }
            }

            # --- Message Queues ---
            if ($cfg.CheckMessageQueues) {
                try {
                    $queues = $this.InvokeExchange({ Get-Queue | Select-Object Identity, NextHopDomain, DeliveryType, Status, MessageCount })
                    foreach ($q in $queues) {
                        $statusHealth = if ($q.Status -eq 'Ready') { 'Normal' } else { 'Critical' }
                        $countHealth = 'Normal'
                        if ($q.MessageCount -gt $cfg.QueueThreshold) { $countHealth = 'Critical' }
                        elseif ($q.MessageCount -gt 0) { $countHealth = 'Warning' }

                        $result.Data += @{
                            Section        = 'MessageQueues'
                            Identity       = [string]$q.Identity
                            NextHopDomain  = [string]$q.NextHopDomain
                            DeliveryType   = [string]$q.DeliveryType
                            Status         = [string]$q.Status
                            StatusHealth   = $statusHealth
                            MessageCount   = [string]$q.MessageCount
                            CountHealth    = $countHealth
                        }
                    }
                }
                catch { $result.Data += @{ Section = 'MessageQueues'; Error = $_.Exception.Message } }
            }

            # --- Certificates ---
            if ($cfg.CheckCertificates) {
                try {
                    $certs = $this.InvokeExchange({ Get-ExchangeCertificate | Select-Object FriendlyName, CertificateDomains, Status, Services, NotAfter, Thumbprint })
                    foreach ($cert in $certs) {
                        $expiryHealth = 'Normal'
                        if ($cert.NotAfter) {
                            $daysUntilExpiry = ($cert.NotAfter - (Get-Date)).Days
                            if ($daysUntilExpiry -le 30) { $expiryHealth = 'Critical'; $result.OverallHealth = [HealthStatus]::Critical }
                            elseif ($daysUntilExpiry -le 60) { $expiryHealth = 'Warning' }
                        }

                        $result.Data += @{
                            Section      = 'Certificates'
                            FriendlyName = [string]$cert.FriendlyName
                            Domains      = [string]($cert.CertificateDomains -join ', ')
                            Status       = [string]$cert.Status
                            Services     = [string]$cert.Services
                            ExpiryDate   = if ($cert.NotAfter) { $cert.NotAfter.ToString('dd/MM/yyyy') } else { '' }
                            ExpiryHealth = $expiryHealth
                        }
                    }
                }
                catch { $result.Data += @{ Section = 'Certificates'; Error = $_.Exception.Message } }
            }
        }
        finally {
            if ($this.Session) {
                Remove-PSSession -Session $this.Session -ErrorAction SilentlyContinue
                $this.Session = $null
            }
        }

        return $result
    }

    hidden [object] InvokeExchange([scriptblock]$command) {
        if ($this.Session) {
            return Invoke-Command -Session $this.Session -ScriptBlock $command
        }
        else {
            # Local execution with Exchange snapin
            if (-not (Get-PSSnapin -Name 'Microsoft.Exchange.Management.PowerShell.*' -ErrorAction SilentlyContinue)) {
                Add-PSSnapin 'Microsoft.Exchange.Management.PowerShell.SnapIn' -ErrorAction Stop
            }
            return & $command
        }
    }

    [string] GetHtmlFragment([PluginResult]$result) {
        $sb = [System.Text.StringBuilder]::new(16384)

        # Database Stats
        $dbStats = @($result.Data | Where-Object { $_.Section -eq 'DatabaseStats' })
        if ($dbStats.Count -gt 0) {
            $sb.Append("<h4>Database Statistics</h4>") | Out-Null
            if ($dbStats[0].Error) { $sb.Append("<p class='text-danger'>$($dbStats[0].Error)</p>") | Out-Null }
            else {
                $sb.Append("<table><tr><th>Database</th><th>Server</th><th>Mounted</th><th>Size</th><th>White Space</th><th>Mailboxes</th></tr>") | Out-Null
                foreach ($db in $dbStats) {
                    $rowClass = if ($db.MountedHealth -eq 'Critical') { " class='row-Critical'" } else { '' }
                    $sb.Append("<tr$rowClass><td>$($db.Name)</td><td>$($db.Server)</td><td><span class='badge badge-$($db.MountedHealth)'>$($db.Mounted)</span></td><td>$($db.DatabaseSize)</td><td>$($db.WhiteSpace)</td><td>$($db.MailboxCount)</td></tr>") | Out-Null
                }
                $sb.Append("</table>") | Out-Null
            }
        }

        # DAG Health
        $dagEntries = @($result.Data | Where-Object { $_.Section -eq 'DAGHealth' })
        foreach ($dag in $dagEntries) {
            if ($dag.Error) { $sb.Append("<h4>DAG Health</h4><p class='text-danger'>$($dag.Error)</p>") | Out-Null; continue }
            $sb.Append("<h4>DAG: $($dag.DagName)</h4>") | Out-Null
            $sb.Append("<table><tr><th>Database</th><th>Server</th><th>Status</th><th>Copy Queue</th><th>Replay Queue</th><th>Index</th></tr>") | Out-Null
            foreach ($copy in $dag.Databases) {
                $rowClass = if ($copy.StatusHealth -eq 'Critical') { " class='row-Critical'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($copy.DatabaseName)</td><td>$($copy.MailboxServer)</td><td><span class='badge badge-$($copy.StatusHealth)'>$($copy.Status)</span></td><td><span class='badge badge-$($copy.CopyQueueHealth)'>$($copy.CopyQueueLength)</span></td><td><span class='badge badge-$($copy.ReplayQueueHealth)'>$($copy.ReplayQueueLength)</span></td><td><span class='badge badge-$($copy.IndexHealth)'>$($copy.ContentIndex)</span></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # Message Queues
        $queues = @($result.Data | Where-Object { $_.Section -eq 'MessageQueues' })
        if ($queues.Count -gt 0) {
            $sb.Append("<h4>Message Queues</h4>") | Out-Null
            if ($queues[0].Error) { $sb.Append("<p class='text-danger'>$($queues[0].Error)</p>") | Out-Null }
            else {
                $sb.Append("<table><tr><th>Identity</th><th>Next Hop</th><th>Type</th><th>Status</th><th>Count</th></tr>") | Out-Null
                foreach ($q in $queues) {
                    $rowClass = if ($q.CountHealth -eq 'Critical') { " class='row-Critical'" } elseif ($q.CountHealth -eq 'Warning') { " class='row-Warning'" } else { '' }
                    $sb.Append("<tr$rowClass><td>$($q.Identity)</td><td>$($q.NextHopDomain)</td><td>$($q.DeliveryType)</td><td><span class='badge badge-$($q.StatusHealth)'>$($q.Status)</span></td><td><span class='badge badge-$($q.CountHealth)'>$($q.MessageCount)</span></td></tr>") | Out-Null
                }
                $sb.Append("</table>") | Out-Null
            }
        }

        # Certificates
        $certs = @($result.Data | Where-Object { $_.Section -eq 'Certificates' })
        if ($certs.Count -gt 0) {
            $sb.Append("<h4>Certificates</h4>") | Out-Null
            if ($certs[0].Error) { $sb.Append("<p class='text-danger'>$($certs[0].Error)</p>") | Out-Null }
            else {
                $sb.Append("<table><tr><th>Name</th><th>Domains</th><th>Status</th><th>Services</th><th>Expires</th></tr>") | Out-Null
                foreach ($c in $certs) {
                    $rowClass = if ($c.ExpiryHealth -eq 'Critical') { " class='row-Critical'" } elseif ($c.ExpiryHealth -eq 'Warning') { " class='row-Warning'" } else { '' }
                    $sb.Append("<tr$rowClass><td>$($c.FriendlyName)</td><td>$($c.Domains)</td><td>$($c.Status)</td><td>$($c.Services)</td><td><span class='badge badge-$($c.ExpiryHealth)'>$($c.ExpiryDate)</span></td></tr>") | Out-Null
                }
                $sb.Append("</table>") | Out-Null
            }
        }

        return $sb.ToString()
    }
}

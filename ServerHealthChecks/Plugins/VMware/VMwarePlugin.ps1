class VMwarePlugin : PluginBase {

    VMwarePlugin() : base('VMware') {
        $this.Description = 'VMware vSphere host, datastore, VM, and orphaned VMDK checks'
    }

    [bool] Test() {
        return [bool](Get-Module -ListAvailable -Name VMware.PowerCLI -ErrorAction SilentlyContinue)
    }

    [PluginResult] Invoke() {
        $result = [PluginResult]::new('VMware')
        $cfg = $this.Config

        Import-Module VMware.PowerCLI -ErrorAction Stop
        Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -Confirm:$false -ErrorAction SilentlyContinue | Out-Null

        if (-not $cfg.VMwareListPath -or -not (Test-Path $cfg.VMwareListPath)) {
            $result.OverallHealth = [HealthStatus]::Error
            $result.Message = 'VMware list file not found'
            return $result
        }

        $vCenterEntries = Get-Content $cfg.VMwareListPath | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }
        $excludeHosts = $cfg.ExcludeHosts
        $excludeDatastores = $cfg.ExcludeDatastores
        $excludeVMs = $cfg.ExcludeVMs

        foreach ($entry in $vCenterEntries) {
            $parts = $entry.Trim().Split(',')
            $vCenter = $parts[0].Trim()

            # Connect
            try {
                $connectParams = @{ Server = $vCenter; ErrorAction = 'Stop' }
                if ($parts.Count -ge 3) {
                    $credential = Get-StoredCredential -Path $parts[2].Trim() -UserName $parts[1].Trim()
                    $connectParams['Credential'] = $credential
                }
                $viConnection = Connect-VIServer @connectParams
            }
            catch {
                $result.Data += @{ Section = 'Connection'; vCenter = $vCenter; Error = $_.Exception.Message }
                $result.OverallHealth = [HealthStatus]::Critical
                continue
            }

            try {
                # --- Hosts ---
                if ($cfg.CheckHosts) {
                    $vmHosts = Get-VMHost -Server $vCenter -ErrorAction SilentlyContinue
                    foreach ($vmHost in $vmHosts) {
                        $hostName = $vmHost.Name
                        $skip = $false
                        foreach ($pattern in $excludeHosts) { if ($hostName -like $pattern) { $skip = $true; break } }
                        if ($skip) { continue }

                        $healthMap = @{ 'red' = 'Critical'; 'yellow' = 'Warning'; 'green' = 'Normal' }
                        $hostHealth = if ($healthMap.ContainsKey($vmHost.ExtensionData.OverallStatus.ToString().ToLower())) {
                            $healthMap[$vmHost.ExtensionData.OverallStatus.ToString().ToLower()]
                        } else { 'Normal' }

                        $uptime = if ($vmHost.ExtensionData.Runtime.BootTime) {
                            [Math]::Round(((Get-Date) - $vmHost.ExtensionData.Runtime.BootTime).TotalDays, 0)
                        } else { 0 }

                        $result.Data += @{
                            Section         = 'Host'
                            vCenter         = $vCenter
                            Name            = $hostName
                            ConnectionState = [string]$vmHost.ConnectionState
                            PowerState      = [string]$vmHost.PowerState
                            CpuUsagePct     = [Math]::Round($vmHost.CpuUsageMhz / $vmHost.CpuTotalMhz * 100, 1)
                            MemoryUsagePct  = [Math]::Round($vmHost.MemoryUsageGB / $vmHost.MemoryTotalGB * 100, 1)
                            UptimeDays      = $uptime
                            Version         = "$($vmHost.Version).$($vmHost.Build)"
                            VMCount         = @(Get-VM -Location $vmHost -ErrorAction SilentlyContinue).Count
                            Health          = $hostHealth
                        }

                        if ($hostHealth -eq 'Critical') { $result.OverallHealth = [HealthStatus]::Critical }
                        elseif ($hostHealth -eq 'Warning' -and $result.OverallHealth -eq [HealthStatus]::Normal) { $result.OverallHealth = [HealthStatus]::Warning }
                    }
                }

                # --- Datastores ---
                if ($cfg.CheckDatastores) {
                    $datastores = Get-Datastore -Server $vCenter -ErrorAction SilentlyContinue
                    foreach ($ds in $datastores) {
                        $skip = $false
                        foreach ($pattern in $excludeDatastores) { if ($ds.Name -like $pattern) { $skip = $true; break } }
                        if ($skip) { continue }

                        $capacityGB = [Math]::Round($ds.CapacityGB, 2)
                        $freeGB = [Math]::Round($ds.FreeSpaceGB, 2)
                        $freePct = if ($capacityGB -gt 0) { [Math]::Round($freeGB / $capacityGB * 100, 2) } else { 0 }

                        # Provisioned space via Get-View with property filter (bulk API, fixes performance)
                        $dsView = Get-View $ds.Id -Property Summary -ErrorAction SilentlyContinue
                        $uncommitted = if ($dsView.Summary.Uncommitted) { $dsView.Summary.Uncommitted / 1GB } else { 0 }
                        $provisionedGB = [Math]::Round($capacityGB - $freeGB + $uncommitted, 2)
                        $provisionedPct = if ($capacityGB -gt 0) { [Math]::Round(($provisionedGB - $capacityGB) / $capacityGB * 100, 2) } else { 0 }

                        $provHealth = 'Normal'
                        if ($provisionedPct -gt $cfg.ProvisionedSpaceCriticalPct) { $provHealth = 'Critical' }
                        elseif ($provisionedPct -gt $cfg.ProvisionedSpaceWarningPct) { $provHealth = 'Warning' }

                        $result.Data += @{
                            Section          = 'Datastore'
                            vCenter          = $vCenter
                            Name             = $ds.Name
                            CapacityGB       = $capacityGB
                            FreeSpaceGB      = $freeGB
                            FreeSpacePct     = $freePct
                            ProvisionedGB    = $provisionedGB
                            ProvisionedPct   = $provisionedPct
                            ProvisionedHealth = $provHealth
                        }
                    }
                }

                # --- Orphaned VMDKs (opt-in with timeout) ---
                if ($cfg.CheckOrphanedVMDKs) {
                    try {
                        $timeoutMinutes = if ($cfg.OrphanedVMDKTimeoutMinutes) { $cfg.OrphanedVMDKTimeoutMinutes } else { 10 }
                        $orphanedJob = Start-Job -ScriptBlock {
                            param($vCenter)
                            Import-Module VMware.PowerCLI
                            Set-PowerCLIConfiguration -InvalidCertificateAction Ignore -Confirm:$false | Out-Null
                            Connect-VIServer -Server $vCenter -ErrorAction Stop | Out-Null

                            # Get all VMs' VMDK paths
                            $usedVmdks = @{}
                            Get-View -ViewType VirtualMachine -Property 'Config.Hardware.Device','Name' | ForEach-Object {
                                $_.Config.Hardware.Device | Where-Object { $_ -is [VMware.Vim.VirtualDisk] } | ForEach-Object {
                                    $usedVmdks[$_.Backing.FileName] = $true
                                }
                            }

                            # Search datastores for all VMDKs
                            $orphaned = @()
                            Get-Datastore | ForEach-Object {
                                $dsName = $_.Name
                                $dsBrowser = Get-View $_.ExtensionData.Browser
                                $spec = New-Object VMware.Vim.HostDatastoreBrowserSearchSpec
                                $spec.MatchPattern = @('*.vmdk')
                                $spec.Details = New-Object VMware.Vim.FileQueryFlags
                                $spec.Details.FileSize = $true
                                $spec.Details.Modification = $true

                                try {
                                    $searchResult = $dsBrowser.SearchDatastoreSubFolders("[$dsName]", $spec)
                                    foreach ($folder in $searchResult) {
                                        foreach ($file in $folder.File) {
                                            if ($file.Path -notmatch '-flat\.vmdk$' -and $file.Path -notmatch '-delta\.vmdk$') {
                                                $fullPath = "[$dsName] $($folder.FolderPath.TrimEnd('/'))/$($file.Path)"
                                                if (-not $usedVmdks.ContainsKey($fullPath)) {
                                                    $orphaned += @{
                                                        Datastore    = $dsName
                                                        Path         = $fullPath
                                                        SizeGB       = [Math]::Round($file.FileSize / 1GB, 2)
                                                        LastModified = if ($file.Modification) { $file.Modification.ToString('dd/MM/yyyy') } else { '' }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                } catch {}
                            }
                            return $orphaned
                        } -ArgumentList $vCenter

                        $orphanedResult = $orphanedJob | Wait-Job -Timeout ($timeoutMinutes * 60) | Receive-Job
                        Remove-Job -Job $orphanedJob -Force -ErrorAction SilentlyContinue

                        if ($orphanedResult) {
                            foreach ($vmdk in $orphanedResult) {
                                $skip = $false
                                foreach ($pattern in $cfg.ExcludeVMDKs) { if ($vmdk.Path -like $pattern) { $skip = $true; break } }
                                if ($skip) { continue }

                                $result.Data += @{
                                    Section      = 'OrphanedVMDK'
                                    vCenter      = $vCenter
                                    Datastore    = $vmdk.Datastore
                                    Path         = $vmdk.Path
                                    SizeGB       = $vmdk.SizeGB
                                    LastModified = $vmdk.LastModified
                                }
                            }
                        }
                    }
                    catch {
                        $result.Data += @{ Section = 'OrphanedVMDK'; vCenter = $vCenter; Error = $_.Exception.Message }
                    }
                }

                # --- VMs ---
                if ($cfg.CheckVMs) {
                    $vms = Get-VM -Server $vCenter -ErrorAction SilentlyContinue
                    foreach ($vm in $vms) {
                        $skip = $false
                        foreach ($pattern in $excludeVMs) { if ($vm.Name -like $pattern) { $skip = $true; break } }
                        if ($skip) { continue }

                        $toolsHealth = switch ($vm.ExtensionData.Guest.ToolsStatus) {
                            'toolsNotInstalled' { 'Critical' }
                            'toolsNotRunning'   { 'Critical' }
                            'toolsOld'          { 'Warning' }
                            default             { 'Normal' }
                        }

                        # Check for mounted ISO
                        $isoMounted = $false
                        $cdDrives = $vm | Get-CDDrive -ErrorAction SilentlyContinue
                        foreach ($cd in $cdDrives) {
                            if ($cd.ConnectionState.Connected -and $cd.IsoPath) { $isoMounted = $true; break }
                        }
                        $isoHealth = if ($isoMounted) { 'Warning' } else { 'Normal' }

                        # Check snapshots
                        $snapshots = Get-Snapshot -VM $vm -ErrorAction SilentlyContinue
                        $snapshotData = @()
                        foreach ($snap in $snapshots) {
                            $ageDays = ((Get-Date) - $snap.Created).Days
                            $snapHealth = if ($ageDays -ge $cfg.SnapshotCriticalDays) { 'Critical' } else { 'Warning' }
                            if ($snapHealth -eq 'Critical') { $result.OverallHealth = [HealthStatus]::Critical }
                            $snapshotData += @{
                                Name    = $snap.Name
                                Created = $snap.Created.ToString('dd/MM/yyyy')
                                AgeDays = $ageDays
                                Health  = $snapHealth
                            }
                        }

                        $result.Data += @{
                            Section     = 'VM'
                            vCenter     = $vCenter
                            Name        = $vm.Name
                            Host        = [string]$vm.VMHost
                            PowerState  = [string]$vm.PowerState
                            ToolsStatus = [string]$vm.ExtensionData.Guest.ToolsStatus
                            ToolsHealth = $toolsHealth
                            IsoMounted  = $isoMounted
                            IsoHealth   = $isoHealth
                            Snapshots   = $snapshotData
                        }
                    }
                }
            }
            finally {
                Disconnect-VIServer -Server $vCenter -Confirm:$false -ErrorAction SilentlyContinue
            }
        }

        return $result
    }

    [string] GetHtmlFragment([PluginResult]$result) {
        $sb = [System.Text.StringBuilder]::new(16384)

        # Connection errors
        $connErrors = @($result.Data | Where-Object { $_.Section -eq 'Connection' })
        foreach ($err in $connErrors) {
            $sb.Append("<p class='text-danger'>Failed to connect to $($err.vCenter): $($err.Error)</p>") | Out-Null
        }

        # Hosts
        $hosts = @($result.Data | Where-Object { $_.Section -eq 'Host' })
        if ($hosts.Count -gt 0) {
            $sb.Append("<h4>Hosts</h4><table><tr><th>Host</th><th>State</th><th>CPU %</th><th>Memory %</th><th>Uptime</th><th>Version</th><th>VMs</th></tr>") | Out-Null
            foreach ($h in $hosts) {
                $rowClass = if ($h.Health -eq 'Critical') { " class='row-Critical'" } elseif ($h.Health -eq 'Warning') { " class='row-Warning'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($h.Name)</td><td>$($h.ConnectionState)</td><td>$($h.CpuUsagePct)%</td><td>$($h.MemoryUsagePct)%</td><td>$($h.UptimeDays) days</td><td>$($h.Version)</td><td>$($h.VMCount)</td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # Datastores
        $datastores = @($result.Data | Where-Object { $_.Section -eq 'Datastore' })
        if ($datastores.Count -gt 0) {
            $sb.Append("<h4>Datastores</h4><table><tr><th>Datastore</th><th>Capacity GB</th><th>Free GB</th><th>Free %</th><th>Provisioned</th></tr>") | Out-Null
            foreach ($ds in $datastores) {
                $rowClass = if ($ds.ProvisionedHealth -eq 'Critical') { " class='row-Critical'" } elseif ($ds.ProvisionedHealth -eq 'Warning') { " class='row-Warning'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($ds.Name)</td><td>$($ds.CapacityGB)</td><td>$($ds.FreeSpaceGB)</td><td>$($ds.FreeSpacePct)%</td><td><span class='badge badge-$($ds.ProvisionedHealth)'>$($ds.ProvisionedPct)%</span></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # Orphaned VMDKs
        $orphaned = @($result.Data | Where-Object { $_.Section -eq 'OrphanedVMDK' })
        if ($orphaned.Count -gt 0) {
            $sb.Append("<h4>Orphaned VMDKs ($($orphaned.Count))</h4><table><tr><th>Datastore</th><th>Path</th><th>Size GB</th><th>Modified</th></tr>") | Out-Null
            foreach ($v in $orphaned) {
                $sb.Append("<tr><td>$($v.Datastore)</td><td>$($v.Path)</td><td>$($v.SizeGB)</td><td>$($v.LastModified)</td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # VMs
        $vms = @($result.Data | Where-Object { $_.Section -eq 'VM' })
        if ($vms.Count -gt 0) {
            $sb.Append("<h4>Virtual Machines ($($vms.Count))</h4><table><tr><th>VM</th><th>Host</th><th>Power</th><th>Tools</th><th>ISO</th><th>Snapshots</th></tr>") | Out-Null
            foreach ($vm in $vms) {
                $snapInfo = if ($vm.Snapshots.Count -gt 0) { "$($vm.Snapshots.Count) snapshot(s)" } else { 'None' }
                $snapBadge = if ($vm.Snapshots.Count -gt 0) {
                    $worstSnap = ($vm.Snapshots | Sort-Object AgeDays -Descending | Select-Object -First 1).Health
                    "<span class='badge badge-$worstSnap'>$snapInfo</span>"
                } else { 'None' }

                $sb.Append("<tr><td>$($vm.Name)</td><td>$($vm.Host)</td><td>$($vm.PowerState)</td><td><span class='badge badge-$($vm.ToolsHealth)'>$($vm.ToolsStatus)</span></td><td><span class='badge badge-$($vm.IsoHealth)'>$($vm.IsoMounted)</span></td><td>$snapBadge</td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        return $sb.ToString()
    }
}

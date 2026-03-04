class NetAppPlugin : PluginBase {

    NetAppPlugin() : base('NetApp') {
        $this.Description = 'NetApp filer disk, aggregate, volume, CIFS share, and SnapMirror checks'
    }

    [bool] Test() {
        # Modern NetApp.ONTAP module (or legacy DataONTAP fallback)
        return [bool](Get-Module -ListAvailable -Name NetApp.ONTAP -ErrorAction SilentlyContinue) -or
               [bool](Get-Module -ListAvailable -Name DataONTAP -ErrorAction SilentlyContinue)
    }

    [PluginResult] Invoke() {
        $result = [PluginResult]::new('NetApp')
        $cfg = $this.Config

        # Import available module
        $moduleName = if (Get-Module -ListAvailable -Name NetApp.ONTAP) { 'NetApp.ONTAP' } else { 'DataONTAP' }
        Import-Module $moduleName -ErrorAction Stop

        if (-not $cfg.NetAppListPath -or -not (Test-Path $cfg.NetAppListPath)) {
            $result.OverallHealth = [HealthStatus]::Error
            $result.Message = 'NetApp list file not found'
            return $result
        }

        # Load credential
        $credential = $null
        if ($cfg.Account -and $cfg.PasswordFile) {
            try {
                $credential = Get-StoredCredential -Path $cfg.PasswordFile -UserName $cfg.Account
            }
            catch {
                $result.Data += @{ Section = 'Error'; Message = "Credential load failed: $($_.Exception.Message)" }
                $result.OverallHealth = [HealthStatus]::Critical
                return $result
            }
        }

        $filers = Get-Content $cfg.NetAppListPath | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }

        foreach ($filerName in $filers) {
            $filerName = $filerName.Trim()

            try {
                $connectParams = @{ Name = $filerName; ErrorAction = 'Stop' }
                if ($credential) { $connectParams['Credential'] = $credential }

                # Connect (supports both module APIs)
                if ($moduleName -eq 'NetApp.ONTAP') {
                    Connect-NcController @connectParams | Out-Null
                }
                else {
                    Connect-NaController @connectParams | Out-Null
                }
            }
            catch {
                $result.Data += @{
                    Section = 'Filer'
                    Name    = $filerName
                    Health  = 'Critical'
                    Error   = "Connection failed: $($_.Exception.Message)"
                }
                $result.OverallHealth = [HealthStatus]::Critical
                continue
            }

            # --- Disks ---
            try {
                $disks = if ($moduleName -eq 'NetApp.ONTAP') { Get-NcDisk } else { Get-NaDisk }
                $brokenDisks = @($disks | Where-Object { $_.DiskRaidInfo.ContainerType -eq 'broken' -or $_.RaidState -eq 'broken' })

                if ($brokenDisks.Count -gt 0) {
                    foreach ($disk in $brokenDisks) {
                        $result.Data += @{
                            Section   = 'Disk'
                            Filer     = $filerName
                            Name      = $disk.Name
                            Status    = 'Broken'
                            Aggregate = [string]$disk.Aggregate
                            Health    = 'Critical'
                        }
                    }
                    $result.OverallHealth = [HealthStatus]::Critical
                }
                else {
                    $result.Data += @{
                        Section   = 'Disk'
                        Filer     = $filerName
                        Name      = 'All disks'
                        Status    = 'Healthy'
                        Aggregate = ''
                        Health    = 'Normal'
                    }
                }
            }
            catch {
                $result.Data += @{ Section = 'Disk'; Filer = $filerName; Error = $_.Exception.Message }
            }

            # --- Aggregates ---
            try {
                $aggregates = if ($moduleName -eq 'NetApp.ONTAP') { Get-NcAggr } else { Get-NaAggr }
                foreach ($aggr in $aggregates) {
                    $totalGB = [Math]::Round($aggr.TotalSize / 1GB, 2)
                    $usedGB = [Math]::Round($aggr.Used / 1GB, 2)
                    $availGB = [Math]::Round($aggr.Available / 1GB, 2)
                    $usedPct = if ($totalGB -gt 0) { [Math]::Round($usedGB / $totalGB * 100, 2) } else { 0 }

                    $aggrHealth = 'Normal'
                    if ($usedPct -ge 98) { $aggrHealth = 'Critical' }
                    elseif ($usedPct -ge 95) { $aggrHealth = 'Warning' }

                    if ($aggrHealth -eq 'Critical') { $result.OverallHealth = [HealthStatus]::Critical }
                    elseif ($aggrHealth -eq 'Warning' -and $result.OverallHealth -eq [HealthStatus]::Normal) { $result.OverallHealth = [HealthStatus]::Warning }

                    $result.Data += @{
                        Section      = 'Aggregate'
                        Filer        = $filerName
                        Name         = $aggr.Name
                        TotalSpaceGB = $totalGB
                        UsedSpaceGB  = $usedGB
                        AvailableGB  = $availGB
                        UsedPct      = $usedPct
                        Health       = $aggrHealth
                    }
                }
            }
            catch {
                $result.Data += @{ Section = 'Aggregate'; Filer = $filerName; Error = $_.Exception.Message }
            }

            # --- Volumes ---
            try {
                $volumes = if ($moduleName -eq 'NetApp.ONTAP') { Get-NcVol } else { Get-NaVol }
                foreach ($vol in $volumes) {
                    $totalGB = [Math]::Round($vol.TotalSize / 1GB, 2)
                    $usedGB = [Math]::Round($vol.Used / 1GB, 2)
                    $availGB = [Math]::Round($vol.Available / 1GB, 2)
                    $usedPct = if ($totalGB -gt 0) { [Math]::Round($usedGB / $totalGB * 100, 2) } else { 0 }

                    $volHealth = 'Normal'
                    if ($usedPct -gt 95) { $volHealth = 'Critical' }
                    elseif ($usedPct -ge 90) { $volHealth = 'Warning' }

                    $result.Data += @{
                        Section      = 'Volume'
                        Filer        = $filerName
                        Name         = $vol.Name
                        TotalSpaceGB = $totalGB
                        UsedSpaceGB  = $usedGB
                        AvailableGB  = $availGB
                        UsedPct      = $usedPct
                        Health       = $volHealth
                    }
                }
            }
            catch {
                $result.Data += @{ Section = 'Volume'; Filer = $filerName; Error = $_.Exception.Message }
            }

            # --- CIFS Shares ---
            try {
                $shares = if ($moduleName -eq 'NetApp.ONTAP') { Get-NcCifsShare } else { Get-NaCifsShare }
                foreach ($share in $shares) {
                    $result.Data += @{
                        Section     = 'CifsShare'
                        Filer       = $filerName
                        Name        = $share.ShareName
                        Path        = $share.Path
                        Description = [string]$share.Comment
                    }
                }
            }
            catch {
                $result.Data += @{ Section = 'CifsShare'; Filer = $filerName; Error = $_.Exception.Message }
            }

            # --- SnapMirrors ---
            if ($cfg.CheckSnapMirrors) {
                try {
                    $snapmirrors = if ($moduleName -eq 'NetApp.ONTAP') { Get-NcSnapmirror } else { Get-NaSnapmirror }
                    foreach ($sm in $snapmirrors) {
                        $lagSeconds = if ($sm.LagTime) { $sm.LagTime.TotalSeconds } else { 0 }
                        $lagHealth = 'Normal'
                        if ($lagSeconds -gt $cfg.LagTimeCriticalSeconds) { $lagHealth = 'Critical' }
                        elseif ($lagSeconds -gt $cfg.LagTimeWarningSeconds) { $lagHealth = 'Warning' }

                        if ($lagHealth -eq 'Critical') { $result.OverallHealth = [HealthStatus]::Critical }

                        $result.Data += @{
                            Section     = 'SnapMirror'
                            Filer       = $filerName
                            Source      = [string]$sm.Source
                            Destination = [string]$sm.Destination
                            Status      = [string]$sm.Status
                            State       = [string]$sm.State
                            LagTime     = [string]$sm.LagTime
                            LagHealth   = $lagHealth
                        }
                    }
                }
                catch {
                    $result.Data += @{ Section = 'SnapMirror'; Filer = $filerName; Error = $_.Exception.Message }
                }
            }
        }

        return $result
    }

    [string] GetHtmlFragment([PluginResult]$result) {
        $sb = [System.Text.StringBuilder]::new(8192)

        # Group by filer
        $filers = @($result.Data | Where-Object { $_.Section -eq 'Filer' })
        foreach ($f in $filers) {
            $sb.Append("<h4>$($f.Name) <span class='badge badge-$($f.Health)'>$($f.Health)</span></h4>") | Out-Null
            if ($f.Error) { $sb.Append("<p class='text-danger'>$($f.Error)</p>") | Out-Null }
        }

        # Disks
        $disks = @($result.Data | Where-Object { $_.Section -eq 'Disk' })
        if ($disks.Count -gt 0) {
            $sb.Append("<h4>Disks</h4><table><tr><th>Filer</th><th>Disk</th><th>Status</th><th>Aggregate</th></tr>") | Out-Null
            foreach ($d in $disks) {
                $rowClass = if ($d.Health -eq 'Critical') { " class='row-Critical'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($d.Filer)</td><td>$($d.Name)</td><td><span class='badge badge-$($d.Health)'>$($d.Status)</span></td><td>$($d.Aggregate)</td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # Aggregates
        $aggrs = @($result.Data | Where-Object { $_.Section -eq 'Aggregate' })
        if ($aggrs.Count -gt 0) {
            $sb.Append("<h4>Aggregates</h4><table><tr><th>Filer</th><th>Name</th><th>Total GB</th><th>Used GB</th><th>Available GB</th><th>Used %</th></tr>") | Out-Null
            foreach ($a in $aggrs) {
                $rowClass = if ($a.Health -eq 'Critical') { " class='row-Critical'" } elseif ($a.Health -eq 'Warning') { " class='row-Warning'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($a.Filer)</td><td>$($a.Name)</td><td>$($a.TotalSpaceGB)</td><td>$($a.UsedSpaceGB)</td><td>$($a.AvailableGB)</td><td><span class='badge badge-$($a.Health)'>$($a.UsedPct)%</span></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # Volumes
        $vols = @($result.Data | Where-Object { $_.Section -eq 'Volume' })
        if ($vols.Count -gt 0) {
            $sb.Append("<h4>Volumes</h4><table><tr><th>Filer</th><th>Name</th><th>Total GB</th><th>Used GB</th><th>Available GB</th><th>Used %</th></tr>") | Out-Null
            foreach ($v in $vols) {
                $rowClass = if ($v.Health -eq 'Critical') { " class='row-Critical'" } elseif ($v.Health -eq 'Warning') { " class='row-Warning'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($v.Filer)</td><td>$($v.Name)</td><td>$($v.TotalSpaceGB)</td><td>$($v.UsedSpaceGB)</td><td>$($v.AvailableGB)</td><td><span class='badge badge-$($v.Health)'>$($v.UsedPct)%</span></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # SnapMirrors
        $snaps = @($result.Data | Where-Object { $_.Section -eq 'SnapMirror' })
        if ($snaps.Count -gt 0) {
            $sb.Append("<h4>SnapMirror Relationships</h4><table><tr><th>Filer</th><th>Source</th><th>Destination</th><th>Status</th><th>State</th><th>Lag Time</th></tr>") | Out-Null
            foreach ($sm in $snaps) {
                $rowClass = if ($sm.LagHealth -eq 'Critical') { " class='row-Critical'" } elseif ($sm.LagHealth -eq 'Warning') { " class='row-Warning'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($sm.Filer)</td><td>$($sm.Source)</td><td>$($sm.Destination)</td><td>$($sm.Status)</td><td>$($sm.State)</td><td><span class='badge badge-$($sm.LagHealth)'>$($sm.LagTime)</span></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        return $sb.ToString()
    }
}

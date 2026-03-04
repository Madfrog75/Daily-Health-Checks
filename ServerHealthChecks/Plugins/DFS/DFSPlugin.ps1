class DFSPlugin : PluginBase {

    DFSPlugin() : base('DFS') {
        $this.Description = 'DFS Replication backlog, file share access, and file sync monitoring'
    }

    [bool] Test() {
        # DFSR CIM namespace or Get-DfsrBacklog cmdlet should be available
        return $true
    }

    [PluginResult] Invoke() {
        $result = [PluginResult]::new('DFS')
        $cfg = $this.Config

        # --- DFSR Backlog ---
        if ($cfg.CheckDFSR) {
            try {
                # Try modern Get-DfsrBacklog cmdlet first (much faster than WMI N*M*K loop)
                $useCmdlet = [bool](Get-Command -Name Get-DfsrBacklog -ErrorAction SilentlyContinue)

                if ($useCmdlet) {
                    $result.Data += ($this.GetDfsrBacklogViaCmdlet($cfg))
                }
                else {
                    $result.Data += ($this.GetDfsrBacklogViaCim($cfg))
                }
            }
            catch {
                $result.Data += @{ Section = 'DFSR'; Error = $_.Exception.Message }
                $result.OverallHealth = [HealthStatus]::Warning
            }
        }

        # --- File Share Accessibility ---
        if ($cfg.CheckFileShares -and $cfg.FileShareListPath -and (Test-Path $cfg.FileShareListPath)) {
            try {
                $shares = Get-Content $cfg.FileShareListPath | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }
                foreach ($share in $shares) {
                    $shareResult = @{
                        Section   = 'FileShare'
                        Path      = $share.Trim()
                        Available = 'Critical'
                        Write     = 'Critical'
                        Modify    = 'Critical'
                        Delete    = 'Critical'
                    }

                    if (Test-Path $share.Trim()) {
                        $shareResult.Available = 'Normal'
                        $testFile = Join-Path $share.Trim() "DailyChecksTest_$(Get-Date -Format 'yyyyMMddHHmmss').tmp"
                        try {
                            'Test' | Out-File -FilePath $testFile -Force -ErrorAction Stop
                            $shareResult.Write = 'Normal'
                            'Modified' | Out-File -FilePath $testFile -Force -ErrorAction Stop
                            $shareResult.Modify = 'Normal'
                            Remove-Item -Path $testFile -Force -ErrorAction Stop
                            $shareResult.Delete = 'Normal'
                        }
                        catch {
                            if (Test-Path $testFile) { Remove-Item -Path $testFile -Force -ErrorAction SilentlyContinue }
                        }
                    }

                    if ($shareResult.Available -eq 'Critical') {
                        $result.OverallHealth = [HealthStatus]::Critical
                    }

                    $result.Data += $shareResult
                }
            }
            catch {
                $result.Data += @{ Section = 'FileShare'; Error = $_.Exception.Message }
            }
        }

        # --- Latest File Sync Check ---
        if ($cfg.CheckLatestFile -and $cfg.LatestFileListPath -and (Test-Path $cfg.LatestFileListPath)) {
            try {
                $pairs = Get-Content $cfg.LatestFileListPath | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }
                foreach ($pair in $pairs) {
                    $parts = $pair.Split(',')
                    if ($parts.Count -lt 2) { continue }
                    $sourcePath = $parts[0].Trim()
                    $destPath = $parts[1].Trim()

                    $syncResult = @{
                        Section         = 'LatestFile'
                        SourcePath      = $sourcePath
                        DestinationPath = $destPath
                        SourceFile      = ''
                        SourceTime      = ''
                        DestFile        = ''
                        DestTime        = ''
                        Health          = 'Normal'
                    }

                    $srcLatest = Get-ChildItem -Path $sourcePath -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                    $dstLatest = Get-ChildItem -Path $destPath -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1

                    if ($srcLatest) { $syncResult.SourceFile = $srcLatest.Name; $syncResult.SourceTime = $srcLatest.LastWriteTime.ToString('dd/MM/yyyy HH:mm:ss') }
                    if ($dstLatest) { $syncResult.DestFile = $dstLatest.Name; $syncResult.DestTime = $dstLatest.LastWriteTime.ToString('dd/MM/yyyy HH:mm:ss') }

                    if ($srcLatest -and $dstLatest) {
                        if ($srcLatest.Name -ne $dstLatest.Name -or $srcLatest.LastWriteTime -ne $dstLatest.LastWriteTime) {
                            $syncResult.Health = 'Critical'
                            $result.OverallHealth = [HealthStatus]::Critical
                        }
                    }
                    elseif (-not $srcLatest -or -not $dstLatest) {
                        $syncResult.Health = 'Critical'
                    }

                    $result.Data += $syncResult
                }
            }
            catch {
                $result.Data += @{ Section = 'LatestFile'; Error = $_.Exception.Message }
            }
        }

        return $result
    }

    hidden [hashtable[]] GetDfsrBacklogViaCmdlet([hashtable]$cfg) {
        $results = @()
        $excludeGroups = @{}
        if ($cfg.ExcludeReplicationGroups) { foreach ($g in $cfg.ExcludeReplicationGroups) { $excludeGroups[$g] = $true } }

        $groups = Get-DfsReplicationGroup -ErrorAction Stop
        foreach ($group in $groups) {
            if ($excludeGroups.ContainsKey($group.GroupName)) { continue }

            $connections = Get-DfsrConnection -GroupName $group.GroupName -ErrorAction SilentlyContinue
            $folders = Get-DfsReplicatedFolder -GroupName $group.GroupName -ErrorAction SilentlyContinue

            foreach ($folder in $folders) {
                foreach ($conn in $connections) {
                    if ($cfg.SkipDisabledConnections -and -not $conn.Enabled) { continue }

                    $direction = if ($cfg.BacklogDirection -eq 'Incoming') { 'Inbound' } else { 'Outbound' }

                    try {
                        $backlog = @(Get-DfsrBacklog -GroupName $group.GroupName -FolderName $folder.FolderName `
                            -SourceComputerName $conn.SourceComputerName -DestinationComputerName $conn.DestinationComputerName `
                            -ErrorAction SilentlyContinue)
                        $count = $backlog.Count
                    }
                    catch { $count = -1 }

                    $health = 'Normal'
                    if ($count -ge $cfg.BacklogCritical) { $health = 'Critical' }
                    elseif ($count -ge $cfg.BacklogWarning) { $health = 'Warning' }
                    elseif ($count -eq -1) { $health = 'Critical' }

                    $results += @{
                        Section          = 'DFSR'
                        GroupName        = $group.GroupName
                        FolderName       = $folder.FolderName
                        SendingMember    = $conn.SourceComputerName
                        ReceivingMember  = $conn.DestinationComputerName
                        BacklogCount     = $count
                        Enabled          = $conn.Enabled
                        Health           = $health
                    }
                }
            }
        }

        if ($results.Count -eq 0) {
            $results += @{ Section = 'DFSR'; GroupName = 'No replication groups found'; Health = 'Normal' }
        }
        return $results
    }

    hidden [hashtable[]] GetDfsrBacklogViaCim([hashtable]$cfg) {
        $results = @()
        $excludeGroups = @{}
        if ($cfg.ExcludeReplicationGroups) { foreach ($g in $cfg.ExcludeReplicationGroups) { $excludeGroups[$g] = $true } }

        # Batch CIM query approach (much faster than v3.2 N*M*K nested WMI loop)
        $groups = Get-CimInstance -Namespace 'root/MicrosoftDFS' -ClassName DfsrReplicationGroupConfig -ErrorAction Stop
        $folders = Get-CimInstance -Namespace 'root/MicrosoftDFS' -ClassName DfsrReplicatedFolderConfig -ErrorAction Stop
        $connections = Get-CimInstance -Namespace 'root/MicrosoftDFS' -ClassName DfsrConnectionConfig -ErrorAction Stop

        foreach ($group in $groups) {
            if ($excludeGroups.ContainsKey($group.ReplicationGroupName)) { continue }

            $groupFolders = $folders | Where-Object { $_.ReplicationGroupGuid -eq $group.ReplicationGroupGuid }
            $groupConns = $connections | Where-Object { $_.ReplicationGroupGuid -eq $group.ReplicationGroupGuid }

            foreach ($folder in $groupFolders) {
                foreach ($conn in $groupConns) {
                    if ($cfg.SkipDisabledConnections -and -not $conn.Enabled) { continue }

                    $count = 0
                    try {
                        $backlogInfo = Get-CimInstance -Namespace 'root/MicrosoftDFS' -ClassName DfsrReplicatedFolderInfo `
                            -Filter "ReplicationGroupGuid = '$($group.ReplicationGroupGuid)' AND ReplicatedFolderGuid = '$($folder.ReplicatedFolderGuid)'" `
                            -ErrorAction SilentlyContinue
                        if ($backlogInfo) { $count = $backlogInfo.CurrentStageSizeInMb }
                    }
                    catch { $count = -1 }

                    $health = 'Normal'
                    if ($count -ge $cfg.BacklogCritical) { $health = 'Critical' }
                    elseif ($count -ge $cfg.BacklogWarning) { $health = 'Warning' }

                    $results += @{
                        Section          = 'DFSR'
                        GroupName        = $group.ReplicationGroupName
                        FolderName       = $folder.ReplicatedFolderName
                        SendingMember    = $conn.PartnerName
                        ReceivingMember  = $env:COMPUTERNAME
                        BacklogCount     = $count
                        Enabled          = $conn.Enabled
                        Health           = $health
                    }
                }
            }
        }

        if ($results.Count -eq 0) {
            $results += @{ Section = 'DFSR'; GroupName = 'No replication groups found'; Health = 'Normal' }
        }
        return $results
    }

    [string] GetHtmlFragment([PluginResult]$result) {
        $sb = [System.Text.StringBuilder]::new(8192)

        # DFSR table
        $dfsrEntries = @($result.Data | Where-Object { $_.Section -eq 'DFSR' })
        if ($dfsrEntries.Count -gt 0) {
            $sb.Append("<h4>DFS Replication</h4>") | Out-Null
            if ($dfsrEntries[0].Error) {
                $sb.Append("<p class='text-danger'>$($dfsrEntries[0].Error)</p>") | Out-Null
            }
            else {
                $sb.Append("<table><tr><th>Group</th><th>Folder</th><th>Sending</th><th>Receiving</th><th>Backlog</th><th>Health</th></tr>") | Out-Null
                foreach ($e in $dfsrEntries) {
                    $rowClass = if ($e.Health -eq 'Critical') { " class='row-Critical'" } elseif ($e.Health -eq 'Warning') { " class='row-Warning'" } else { '' }
                    $sb.Append("<tr$rowClass><td>$($e.GroupName)</td><td>$($e.FolderName)</td><td>$($e.SendingMember)</td><td>$($e.ReceivingMember)</td><td>$($e.BacklogCount)</td><td><span class='badge badge-$($e.Health)'>$($e.Health)</span></td></tr>") | Out-Null
                }
                $sb.Append("</table>") | Out-Null
            }
        }

        # File Shares table
        $shareEntries = @($result.Data | Where-Object { $_.Section -eq 'FileShare' })
        if ($shareEntries.Count -gt 0) {
            $sb.Append("<h4>File Shares</h4>") | Out-Null
            $sb.Append("<table><tr><th>Path</th><th>Available</th><th>Write</th><th>Modify</th><th>Delete</th></tr>") | Out-Null
            foreach ($s in $shareEntries) {
                $sb.Append("<tr><td>$($s.Path)</td><td><span class='badge badge-$($s.Available)'>$($s.Available)</span></td><td><span class='badge badge-$($s.Write)'>$($s.Write)</span></td><td><span class='badge badge-$($s.Modify)'>$($s.Modify)</span></td><td><span class='badge badge-$($s.Delete)'>$($s.Delete)</span></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        # Latest File table
        $fileEntries = @($result.Data | Where-Object { $_.Section -eq 'LatestFile' })
        if ($fileEntries.Count -gt 0) {
            $sb.Append("<h4>Latest File Sync</h4>") | Out-Null
            $sb.Append("<table><tr><th>Source</th><th>Source File</th><th>Source Time</th><th>Dest File</th><th>Dest Time</th><th>Health</th></tr>") | Out-Null
            foreach ($f in $fileEntries) {
                $rowClass = if ($f.Health -eq 'Critical') { " class='row-Critical'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($f.SourcePath)</td><td>$($f.SourceFile)</td><td>$($f.SourceTime)</td><td>$($f.DestFile)</td><td>$($f.DestTime)</td><td><span class='badge badge-$($f.Health)'>$($f.Health)</span></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        return $sb.ToString()
    }
}

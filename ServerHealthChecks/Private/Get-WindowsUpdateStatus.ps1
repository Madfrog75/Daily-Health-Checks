function Get-WindowsUpdateStatus {
    <#
    .SYNOPSIS
        Check Windows Update install status via MECM, WSUS, or WUA.
    .DESCRIPTION
        Queries the configured patch management source for approved/deployed
        updates and reports install status at the KB level. Three modes:
        - MECM: Query CCM_SoftwareUpdate WMI class on the client via CIM session
        - WSUS: Query WSUS server for approved-but-not-installed updates
        - WUA:  Query Windows Update Agent COM via Invoke-Command (WinRM)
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

    $result = [CheckResult]::new('WindowsUpdateStatus')
    $result.Health = [HealthStatus]::Normal

    $source = if ($CheckParams.WindowsUpdateSource) { $CheckParams.WindowsUpdateSource } else { 'MECM' }
    $failedIsCritical = if ($CheckParams.ContainsKey('WindowsUpdateFailedIsCritical')) { $CheckParams.WindowsUpdateFailedIsCritical } else { $true }
    $pendingThreshold = if ($CheckParams.ContainsKey('WindowsUpdatePendingThreshold')) { $CheckParams.WindowsUpdatePendingThreshold } else { 0 }

    try {
        switch ($source) {
            'MECM' {
                Write-HealthCheckLog -Message "Querying MECM client for pending updates" -Level 'DEBUG' -ServerName $ServerName -LogPath $LogPath

                $updates = @()
                try {
                    $updates = @(Get-CimInstance -Namespace 'root/ccm/ClientSDK' -ClassName CCM_SoftwareUpdate -CimSession $CimSession -ErrorAction Stop)
                }
                catch {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = "MECM client not available: $($_.Exception.Message)"
                    Write-HealthCheckLog -Message "CCM_SoftwareUpdate query failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
                    return $result
                }

                if ($updates.Count -eq 0) {
                    $result.Health = [HealthStatus]::Normal
                    $result.Message = "All deployed updates installed"
                    return $result
                }

                foreach ($update in $updates) {
                    $kb = if ($update.ArticleID) { "KB$($update.ArticleID)" } else { 'N/A' }
                    $title = if ($update.Name) { $update.Name } else { 'Unknown Update' }

                    # Map EvaluationState to status
                    # 0=None, 1=Available, 2=Submitted, 3=Detecting, 4=PreDownload,
                    # 5=Downloading, 6=WaitInstall, 7=Installing, 8=PendingSoftReboot,
                    # 9=PendingHardReboot, 10=WaitReboot, 11=Verifying, 12=InstallComplete,
                    # 13=Error, 14=WaitServiceWindow, 15=WaitUserLogon, 16=WaitUserLogoff,
                    # 17=WaitJobUserLogon, 18=WaitUserReconnect, 19=PendingUserLogoff,
                    # 20=PendingUpdate, 21=WaitingRetry, 22=WaitPresModeOff, 23=WaitForOrchestration
                    $evalState = if ($null -ne $update.EvaluationState) { $update.EvaluationState } else { 0 }

                    $status = switch ($evalState) {
                        { $_ -in @(8, 9, 10) } { 'InstalledPendingReboot' }
                        { $_ -eq 13 }           { 'Failed' }
                        { $_ -in @(12) }        { 'Installed' }
                        { $_ -in @(5, 6, 7) }   { 'Pending' }
                        default                 { 'NotInstalled' }
                    }

                    # Skip fully installed updates — only show actionable items
                    if ($status -eq 'Installed') { continue }

                    $result.Details += @{
                        KB          = $kb
                        Title       = $title
                        Status      = $status
                        InstalledOn = ''
                        Source      = 'MECM'
                        Health      = ''  # Assigned after threshold evaluation
                    }
                }
            }

            'WSUS' {
                Write-HealthCheckLog -Message "Querying WSUS server for update status" -Level 'DEBUG' -ServerName $ServerName -LogPath $LogPath

                $wsusServer = $CheckParams.WsusServer
                $wsusPort = if ($CheckParams.ContainsKey('WsusPort')) { $CheckParams.WsusPort } else { 8530 }
                $wsusUseSsl = if ($CheckParams.ContainsKey('WsusUseSsl')) { $CheckParams.WsusUseSsl } else { $false }

                if (-not $wsusServer) {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = "WSUS server not configured"
                    Write-HealthCheckLog -Message "WsusServer parameter is empty" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
                    return $result
                }

                try {
                    $wsus = Get-WsusServer -Name $wsusServer -PortNumber $wsusPort -UseSsl:$wsusUseSsl -ErrorAction Stop
                }
                catch {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = "Cannot connect to WSUS: $($_.Exception.Message)"
                    Write-HealthCheckLog -Message "WSUS connection failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
                    return $result
                }

                # Find the computer target
                $computerTargets = @($wsus.SearchComputerTargets($ServerName))
                if ($computerTargets.Count -eq 0) {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = "Server '$ServerName' not found in WSUS"
                    Write-HealthCheckLog -Message "Computer target not found in WSUS" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
                    return $result
                }

                $computer = $computerTargets[0]

                # Get approved-but-not-installed updates
                $updateScope = New-Object Microsoft.UpdateServices.Administration.UpdateScope
                $updateScope.ApprovedStates = [Microsoft.UpdateServices.Administration.ApprovedStates]::LatestRevisionApproved

                $installInfoList = @($computer.GetUpdateInstallationInfoPerUpdate($updateScope))

                foreach ($installInfo in $installInfoList) {
                    $updateState = $installInfo.UpdateInstallationState.ToString()

                    $status = switch ($updateState) {
                        'Installed'    { 'Installed' }
                        'NotInstalled' { 'NotInstalled' }
                        'Failed'       { 'Failed' }
                        'Downloaded'   { 'Pending' }
                        'InstalledPendingReboot' { 'InstalledPendingReboot' }
                        default        { 'NotInstalled' }
                    }

                    # Skip fully installed updates — only show actionable items
                    if ($status -eq 'Installed') { continue }

                    $wsusUpdate = $installInfo.GetUpdate()
                    $kb = if ($wsusUpdate.KnowledgebaseArticles.Count -gt 0) { "KB$($wsusUpdate.KnowledgebaseArticles[0])" } else { 'N/A' }
                    $wsusTitle = if ($wsusUpdate.Title) { $wsusUpdate.Title } else { '' }

                    $result.Details += @{
                        KB          = $kb
                        Title       = $wsusTitle
                        Status      = $status
                        InstalledOn = ''
                        Source      = 'WSUS'
                        Health      = ''  # Assigned after threshold evaluation
                    }
                }
            }

            'WUA' {
                Write-HealthCheckLog -Message "Querying Windows Update Agent via WinRM" -Level 'DEBUG' -ServerName $ServerName -LogPath $LogPath

                $recentDays = if ($CheckParams.ContainsKey('WindowsUpdateRecentDays')) { $CheckParams.WindowsUpdateRecentDays } else { 30 }

                try {
                    $icParams = @{
                        ComputerName = $ServerName
                        ErrorAction  = 'Stop'
                        ScriptBlock  = {
                            param($RecentDays)

                            $session = New-Object -ComObject Microsoft.Update.Session
                            $searcher = $session.CreateUpdateSearcher()

                            $output = @{
                                Needed  = @()
                                History = @()
                            }

                            # Needed updates (not installed, not hidden)
                            try {
                                $searchResult = $searcher.Search("IsInstalled=0 AND IsHidden=0")
                                foreach ($update in $searchResult.Updates) {
                                    $kb = 'N/A'
                                    if ($update.KBArticleIDs.Count -gt 0) { $kb = "KB$($update.KBArticleIDs.Item(0))" }

                                    $output.Needed += @{
                                        KB    = $kb
                                        Title = $update.Title
                                    }
                                }
                            }
                            catch {
                                $output.SearchError = $_.Exception.Message
                            }

                            # Recent install history
                            try {
                                $totalHistory = $searcher.GetTotalHistoryCount()
                                if ($totalHistory -gt 0) {
                                    $history = $searcher.QueryHistory(0, [Math]::Min($totalHistory, 200))
                                    $cutoff = (Get-Date).AddDays(-$RecentDays)

                                    foreach ($entry in $history) {
                                        if ($entry.Date -lt $cutoff) { continue }

                                        $kb = 'N/A'
                                        if ($entry.Title -match 'KB(\d+)') { $kb = "KB$($Matches[1])" }

                                        # ResultCode: 0=NotStarted, 1=InProgress, 2=Succeeded, 3=SucceededWithErrors, 4=Failed, 5=Aborted
                                        $status = switch ($entry.ResultCode) {
                                            2 { 'Installed' }
                                            3 { 'Installed' }
                                            4 { 'Failed' }
                                            5 { 'Failed' }
                                            1 { 'Pending' }
                                            default { 'NotInstalled' }
                                        }

                                        # Only include install operations (1=Installation)
                                        if ($entry.Operation -eq 1) {
                                            $output.History += @{
                                                KB          = $kb
                                                Title       = $entry.Title
                                                Status      = $status
                                                InstalledOn = $entry.Date.ToString('yyyy-MM-dd')
                                            }
                                        }
                                    }
                                }
                            }
                            catch {
                                $output.HistoryError = $_.Exception.Message
                            }

                            return $output
                        }
                        ArgumentList = $recentDays
                    }

                    # Use per-server credential if available
                    if ($CheckParams.ContainsKey('ServerCredential') -and $CheckParams.ServerCredential) {
                        $icParams['Credential'] = $CheckParams.ServerCredential
                    }

                    $wuaData = Invoke-Command @icParams
                }
                catch {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = "WUA query failed: $($_.Exception.Message)"
                    Write-HealthCheckLog -Message "Invoke-Command failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
                    return $result
                }

                if ($wuaData.SearchError) {
                    Write-HealthCheckLog -Message "WUA search error: $($wuaData.SearchError)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
                }
                if ($wuaData.HistoryError) {
                    Write-HealthCheckLog -Message "WUA history error: $($wuaData.HistoryError)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
                }

                # Add needed (not-installed) updates
                foreach ($needed in $wuaData.Needed) {
                    $result.Details += @{
                        KB          = $needed.KB
                        Title       = $needed.Title
                        Status      = 'NotInstalled'
                        InstalledOn = ''
                        Source      = 'WUA'
                        Health      = ''  # Assigned after threshold evaluation
                    }
                }

                # Add recent history entries
                foreach ($hist in $wuaData.History) {
                    $result.Details += @{
                        KB          = $hist.KB
                        Title       = $hist.Title
                        Status      = $hist.Status
                        InstalledOn = $hist.InstalledOn
                        Source      = 'WUA'
                        Health      = ''  # Assigned after threshold evaluation
                    }
                }
            }

            default {
                $result.Health = [HealthStatus]::Critical
                $result.Message = "Unsupported WindowsUpdateSource: $source"
                Write-HealthCheckLog -Message "Unknown source mode: $source" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
                return $result
            }
        }

        # --- Compute overall health from detail records ---
        $installedCount = @($result.Details | Where-Object { $_.Status -eq 'Installed' }).Count
        $pendingCount = @($result.Details | Where-Object { $_.Status -in @('NotInstalled', 'Pending', 'InstalledPendingReboot') }).Count
        $failedCount = @($result.Details | Where-Object { $_.Status -eq 'Failed' }).Count

        if ($failedCount -gt 0) {
            $result.Health = if ($failedIsCritical) { [HealthStatus]::Critical } else { [HealthStatus]::Warning }
        }
        elseif ($pendingCount -gt $pendingThreshold) {
            $result.Health = [HealthStatus]::Warning
        }
        # When pendingCount <= pendingThreshold, health stays Normal (initial value)

        # Assign per-row Health based on status and threshold context
        $pendingWithinThreshold = ($pendingCount -le $pendingThreshold)
        foreach ($detail in $result.Details) {
            $detail.Health = switch ($detail.Status) {
                'Installed'              { 'Normal' }
                'InstalledPendingReboot'  { if ($pendingWithinThreshold) { 'Normal' } else { 'Warning' } }
                'NotInstalled'           { if ($pendingWithinThreshold) { 'Normal' } else { 'Warning' } }
                'Pending'                { if ($pendingWithinThreshold) { 'Normal' } else { 'Warning' } }
                'Failed'                 { if ($failedIsCritical) { 'Critical' } else { 'Warning' } }
                default                  { 'Warning' }
            }
        }

        $result.Message = "$installedCount installed, $pendingCount pending, $failedCount failed"
        Write-HealthCheckLog -Message "WindowsUpdateStatus: $($result.Message)" -Level 'INFO' -ServerName $ServerName -LogPath $LogPath
    }
    catch {
        $result.Health = [HealthStatus]::Critical
        $result.Message = "Failed: $($_.Exception.Message)"
        Write-HealthCheckLog -Message "WindowsUpdateStatus check failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
    }

    return $result
}

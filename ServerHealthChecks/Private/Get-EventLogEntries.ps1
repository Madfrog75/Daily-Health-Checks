function Get-EventLogEntries {
    <#
    .SYNOPSIS
        Check event logs for errors, warnings, and audit failures via CIM session.
    .DESCRIPTION
        Queries Win32_NTLogEvent with server-side WQL filtering for the last 24 hours.
        Groups events by EventIdentifier, excludes configured event IDs, and applies
        event count thresholds.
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

    $result = [CheckResult]::new('EventLogs')
    $result.Health = [HealthStatus]::Normal

    # Determine which logs to check
    $eventLogs = $CheckParams.EventLogs
    if (-not $eventLogs -or $eventLogs.Count -eq 0) {
        $eventLogs = @('Application', 'Security', 'System')
    }

    # Build exclusion set
    $excludeIds = @{}
    if ($CheckParams.EventExcludeIds) {
        foreach ($id in $CheckParams.EventExcludeIds) { $excludeIds[$id] = $true }
    }

    # Time window: last 24 hours in WMI datetime format
    $nowMinus24Hours = (Get-Date).AddHours(-24).ToUniversalTime()
    $now = (Get-Date).ToUniversalTime()
    $firstEventTime = Get-Date -Date $nowMinus24Hours -Format 'yyyyMMddHHmmss.ffffff'
    $firstEventTime = "${firstEventTime}-000"
    $lastEventTime = Get-Date -Date $now -Format 'yyyyMMddHHmmss.ffffff'
    $lastEventTime = "${lastEventTime}-000"

    # Event threshold config
    $eventThresholdIds = @()
    $eventThreshold = 0
    if ($CheckParams.Events -and $CheckParams.Events -ne '') {
        $eventThresholdIds = $CheckParams.Events -split ',' | ForEach-Object { $_.Trim() }
    }
    if ($CheckParams.EventThreshold -and $CheckParams.EventThreshold -ne '') {
        $eventThreshold = [int]$CheckParams.EventThreshold
    }

    foreach ($logName in $eventLogs) {
        $logResult = @{
            LogName      = $logName
            Health       = 'Normal'
            EntryCount   = 0
            Events       = @()
        }

        try {
            $filter = "(Type = 'Error' OR Type = 'Warning' OR Type = 'Audit Failure') AND Logfile = '$logName' AND TimeWritten >= '$firstEventTime' AND TimeWritten < '$lastEventTime'"

            $entries = Get-CimInstance -ClassName Win32_NTLogEvent -Filter $filter `
                -Property Type, EventCode, EventIdentifier, Message, SourceName, TimeWritten `
                -CimSession $CimSession -ErrorAction Stop

            if ($entries) {
                $entries = @($entries)

                # Group by EventIdentifier
                $eventHash = @{}
                foreach ($entry in $entries) {
                    $instanceId = [string]$entry.EventIdentifier
                    $eventId = $entry.EventCode

                    # Skip excluded events
                    if ($excludeIds.ContainsKey($eventId)) { continue }

                    if ($eventHash.ContainsKey($instanceId)) {
                        $eventHash[$instanceId].EventCount++
                    }
                    else {
                        $eventHash[$instanceId] = @{
                            Type        = $entry.Type
                            Source      = $entry.SourceName
                            EventID     = $eventId
                            InstanceID  = $instanceId
                            Description = if ($entry.Message) { $entry.Message.Substring(0, [Math]::Min($entry.Message.Length, 500)) } else { '' }
                            EventCount  = 1
                        }
                    }
                }

                # Apply event thresholds and build final list
                $filteredCount = 0
                foreach ($key in $eventHash.Keys) {
                    $evt = $eventHash[$key]

                    # Check if this event ID has a threshold applied
                    if ($eventThresholdIds -contains [string]$evt.EventID -and $evt.EventCount -le $eventThreshold) {
                        continue
                    }

                    $filteredCount++
                    $logResult.Events += $evt

                    # Determine health: errors and audit failures are Critical, warnings are Warning
                    if ($evt.Type -ne 'Warning') {
                        $logResult.Health = 'Critical'
                    }
                    elseif ($logResult.Health -ne 'Critical') {
                        $logResult.Health = 'Warning'
                    }
                }

                $logResult.EntryCount = $filteredCount
            }
        }
        catch {
            $logResult.Health = 'Critical'
            $logResult.EntryCount = 0
            $logResult.Events = @(@{
                Type = 'Critical'; Source = 'N/A'; EventID = 'N/A'
                InstanceID = 'N/A'; Description = "Error reading event log: $($_.Exception.Message)"; EventCount = 0
            })
            Write-HealthCheckLog -Message "Event log '$logName' check failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
        }

        $result.Details += $logResult

        # Update overall health
        switch ($logResult.Health) {
            'Critical' { $result.Health = [HealthStatus]::Critical }
            'Warning'  { if ($result.Health -eq [HealthStatus]::Normal) { $result.Health = [HealthStatus]::Warning } }
        }
    }

    $totalEvents = ($result.Details | ForEach-Object { $_.EntryCount } | Measure-Object -Sum).Sum
    $result.Message = "$totalEvents unique event(s) across $($eventLogs.Count) log(s)"

    return $result
}

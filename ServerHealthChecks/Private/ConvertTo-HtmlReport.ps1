function ConvertTo-HtmlReport {
    <#
    .SYNOPSIS
        Template engine: replaces {{tokens}} in HTML template using StringBuilder.
    .DESCRIPTION
        Builds server panels, check sections, disk bars, plugin tabs.
        Uses [System.Text.StringBuilder] for performance with large reports.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$ServerResults,

        [object[]]$PluginResults = @(),

        [Parameter(Mandatory)]
        [HealthCheckConfig]$Config,

        [TimeSpan]$StartTime,

        [string]$LogPath
    )

    $templatePath = Join-Path (Split-Path $PSScriptRoot) 'Templates\Report.html'
    if (-not (Test-Path $templatePath)) {
        throw "Report template not found: $templatePath"
    }

    $template = [System.IO.File]::ReadAllText($templatePath)

    # Count health statuses
    $normalCount = @($ServerResults | Where-Object { $_.OverallHealth -eq [HealthStatus]::Normal }).Count
    $warningCount = @($ServerResults | Where-Object { $_.OverallHealth -eq [HealthStatus]::Warning }).Count
    $criticalCount = @($ServerResults | Where-Object { $_.OverallHealth -in @([HealthStatus]::Critical, [HealthStatus]::Error) }).Count

    # --- Build Server Panels ---
    $panelBuilder = [System.Text.StringBuilder]::new(65536)
    $serverNumber = 0

    foreach ($server in $ServerResults) {
        $serverNumber++
        $health = $server.OverallHealth.ToString()
        $serverId = $server.ServerName -replace '\.', '-'

        # Build check badges
        $badgeHtml = ''
        if (-not $server.IsOnline) {
            $badgeHtml = "<span class='badge badge-Critical'>Offline</span>"
        }
        else {
            foreach ($check in $server.SubChecks) {
                $badgeHtml += "<span class='badge badge-$($check.Health)'>$($check.CheckName)</span>"
            }
        }

        # Server panel header
        $encodedName = [System.Net.WebUtility]::HtmlEncode($server.ServerName)
        $panelBuilder.Append(@"
    <div class="server-panel" data-health="$health">
        <div class="server-header health-$health" onclick="togglePanel('$serverId')">
            <div><span class="server-number">$serverNumber.</span><span class="server-name">$encodedName</span></div>
            <div class="badges">$badgeHtml</div>
        </div>
        <div id="body-$serverId" class="server-body">
"@) | Out-Null

        if (-not $server.IsOnline) {
            $panelBuilder.Append("<p><strong>Server is offline.</strong></p>") | Out-Null
        }
        else {
            # Render each check section
            foreach ($check in $server.SubChecks) {
                $panelBuilder.Append((ConvertTo-CheckSectionHtml -Check $check)) | Out-Null
            }
        }

        $panelBuilder.Append("</div></div>`n") | Out-Null
    }

    # --- Build Plugin Tabs ---
    $pluginTabsHtml = ''
    if ($PluginResults -and $PluginResults.Count -gt 0) {
        $tabButtonsBuilder = [System.Text.StringBuilder]::new(1024)
        $tabContentBuilder = [System.Text.StringBuilder]::new(8192)
        $first = $true

        foreach ($plugin in $PluginResults) {
            $activeClass = if ($first) { ' active' } else { '' }
            $tabButtonsBuilder.Append("<button class='tab-btn$activeClass' data-tab='$($plugin.PluginName)' onclick=""switchTab('$($plugin.PluginName)')"">$($plugin.PluginName)</button>") | Out-Null

            $content = if ($plugin.HtmlFragment) { $plugin.HtmlFragment } else { "<p>No data available.</p>" }
            $tabContentBuilder.Append("<div id='tab-$($plugin.PluginName)' class='tab-content$activeClass'>$content</div>") | Out-Null

            $first = $false
        }

        $pluginTabsHtml = @"
    <div class="plugin-tabs">
        <div class="tab-buttons">$($tabButtonsBuilder.ToString())</div>
        $($tabContentBuilder.ToString())
    </div>
"@
    }

    # --- Replace Tokens ---
    $html = $template
    $html = $html -replace '{{PageTitle}}', "$($Config.ClientName) Daily Checks Report - $(Get-Date -Format 'd')"
    $html = $html -replace '{{ClientName}}', $Config.ClientName
    $html = $html -replace '{{Date}}', (Get-Date -Format 'd')
    $html = $html -replace '{{HostServer}}', $env:COMPUTERNAME
    $html = $html -replace '{{UserAccount}}', "$env:USERDOMAIN\$env:USERNAME"
    $startTimeStr = if ($StartTime) { (Get-Date).AddMilliseconds(-$StartTime.TotalMilliseconds).ToString('HH:mm:ss') } else { '' }
    $durationStr = if ($StartTime) { '{0:mm\:ss}' -f $StartTime } else { '' }
    $html = $html -replace '{{StartTime}}', $startTimeStr
    $html = $html -replace '{{Duration}}', $durationStr
    $html = $html -replace '{{TotalServers}}', [string]$ServerResults.Count
    $html = $html -replace '{{NormalCount}}', [string]$normalCount
    $html = $html -replace '{{WarningCount}}', [string]$warningCount
    $html = $html -replace '{{CriticalCount}}', [string]$criticalCount
    $html = $html -replace '{{ServerPanels}}', $panelBuilder.ToString()
    $html = $html -replace '{{PluginTabs}}', $pluginTabsHtml
    $html = $html -replace '{{GeneratedTimestamp}}', (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

    return $html
}

function ConvertTo-CheckSectionHtml {
    <#
    .SYNOPSIS
        Render a single check's results as an HTML section.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [CheckResult]$Check
    )

    $sb = [System.Text.StringBuilder]::new(4096)
    $sb.Append("<div class='check-section'><h4>$($Check.CheckName) <span class='badge badge-$($Check.Health)'>$($Check.Health)</span></h4>") | Out-Null

    switch ($Check.CheckName) {
        'DiskSpace' {
            $sb.Append("<table><tr><th>Drive</th><th>Size (GB)</th><th>Free (GB)</th><th>Free %</th><th>Usage</th></tr>") | Out-Null
            foreach ($disk in $Check.Details) {
                $usedPercent = 100 - $disk.PercentFree
                $barClass = "bar-$($disk.Health)"
                $rowClass = if ($disk.Health -ne 'Normal') { " class='row-$($disk.Health)'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($disk.DriveLetter)</td><td>$($disk.DiskSizeGB)</td><td>$($disk.FreeSpaceGB)</td><td>$($disk.PercentFree)%</td>") | Out-Null
                $sb.Append("<td><div class='disk-bar'><div class='disk-bar-fill $barClass' style='width:${usedPercent}%'></div><div class='disk-bar-text'>$($disk.PercentFree)% free</div></div></td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        'ServerDetails' {
            if ($Check.Details.Count -gt 0) {
                $d = $Check.Details[0]
                $sb.Append("<table>") | Out-Null
                $sb.Append("<tr><th>OS</th><td>$($d.OS)</td><th>License</th><td>$($d.License)</td></tr>") | Out-Null
                $sb.Append("<tr><th>Uptime</th><td><span class='badge badge-$($d.UptimeHealth)'>$($d.Uptime)</span></td><th>Time Zone</th><td>$($d.TimeZone)</td></tr>") | Out-Null
                $sb.Append("<tr><th>Time Diff</th><td><span class='badge badge-$($d.TimeDifferenceHealth)'>$($d.TimeDifference) min</span></td><th>Time Source</th><td><span class='badge badge-$($d.TimeSourceHealth)'>$($d.TimeSource)</span></td></tr>") | Out-Null
                $sb.Append("<tr><th>Pending Updates</th><td><span class='badge badge-$($d.PendingUpdatesHealth)'>$($d.PendingUpdates)</span></td><th>Reboot Pending</th><td><span class='badge badge-$($d.RebootPendingHealth)'>$($d.RebootPending)</span></td></tr>") | Out-Null
                $sb.Append("</table>") | Out-Null
            }
        }

        'EventLogs' {
            foreach ($logEntry in $Check.Details) {
                $sb.Append("<h5>$($logEntry.LogName) <span class='badge badge-$($logEntry.Health)'>$($logEntry.EntryCount) event(s)</span></h5>") | Out-Null
                if ($logEntry.Events.Count -gt 0 -and $logEntry.EntryCount -gt 0) {
                    $sb.Append("<table><tr><th>Type</th><th>Source</th><th>Event ID</th><th>Count</th><th>Description</th></tr>") | Out-Null
                    foreach ($evt in $logEntry.Events) {
                        $rowClass = if ($evt.Type -eq 'Error' -or $evt.Type -eq 'Audit Failure') { " class='row-Critical'" } elseif ($evt.Type -eq 'Warning') { " class='row-Warning'" } else { '' }
                        $rawDesc = if ($evt.Description.Length -gt 200) { $evt.Description.Substring(0, 200) + '...' } else { $evt.Description }
                        $desc = [System.Net.WebUtility]::HtmlEncode($rawDesc)
                        $evtSource = [System.Net.WebUtility]::HtmlEncode($evt.Source)
                        $sb.Append("<tr$rowClass><td>$($evt.Type)</td><td>$evtSource</td><td>$($evt.EventID)</td><td>$($evt.EventCount)</td><td>$desc</td></tr>") | Out-Null
                    }
                    $sb.Append("</table>") | Out-Null
                }
            }
        }

        'UnexpectedRestarts' {
            $sb.Append("<table><tr><th>Time</th><th>Message</th></tr>") | Out-Null
            foreach ($restart in $Check.Details) {
                $rowClass = if ($restart.EventTime -ne 'N/A') { " class='row-Critical'" } else { '' }
                $sb.Append("<tr$rowClass><td>$($restart.EventTime)</td><td>$([System.Net.WebUtility]::HtmlEncode($restart.Message))</td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        'StoppedServices' {
            $sb.Append("<table><tr><th>Display Name</th><th>Service Name</th></tr>") | Out-Null
            foreach ($svc in $Check.Details) {
                $rowClass = if ($svc.ServiceName -ne 'N/A') { " class='row-Critical'" } else { '' }
                $sb.Append("<tr$rowClass><td>$([System.Net.WebUtility]::HtmlEncode($svc.ServiceDisplayName))</td><td>$([System.Net.WebUtility]::HtmlEncode($svc.ServiceName))</td></tr>") | Out-Null
            }
            $sb.Append("</table>") | Out-Null
        }

        'Antivirus' {
            if ($Check.Details.Count -gt 0) {
                $av = $Check.Details[0]
                $sb.Append("<table>") | Out-Null
                $sb.Append("<tr><th>Vendor</th><td>$($av.Vendor)</td><th>Product</th><td>$($av.ProductName)</td></tr>") | Out-Null
                $sb.Append("<tr><th>Client Version</th><td><span class='badge badge-$($av.ClientVersionHealth)'>$($av.ClientVersion)</span></td><th>Engine</th><td>$($av.EngineVersion)</td></tr>") | Out-Null
                $sb.Append("<tr><th>Defs Version</th><td>$($av.DefsVersion)</td><th>Defs Date</th><td><span class='badge badge-$($av.DefsDateHealth)'>$($av.DefsDate)</span></td></tr>") | Out-Null
                $sb.Append("</table>") | Out-Null
            }
        }

        'WindowsUpdateStatus' {
            if ($Check.Details.Count -gt 0) {
                # Summary line
                $wuInstalled = @($Check.Details | Where-Object { $_.Status -eq 'Installed' }).Count
                $wuPending = @($Check.Details | Where-Object { $_.Status -in @('NotInstalled', 'Pending', 'InstalledPendingReboot') }).Count
                $wuFailed = @($Check.Details | Where-Object { $_.Status -eq 'Failed' }).Count
                $sb.Append("<p><strong>$wuInstalled installed, $wuPending pending, $wuFailed failed</strong></p>") | Out-Null

                $sb.Append("<table><tr><th>KB</th><th>Title</th><th>Status</th><th>Installed On</th><th>Source</th></tr>") | Out-Null
                foreach ($wu in $Check.Details) {
                    $rowClass = switch ($wu.Status) {
                        'NotInstalled'           { " class='row-Warning'" }
                        'Pending'                { " class='row-Warning'" }
                        'InstalledPendingReboot'  { " class='row-Warning'" }
                        'Failed'                 { " class='row-Critical'" }
                        default                  { '' }
                    }
                    $statusBadge = "<span class='badge badge-$($wu.Health)'>$($wu.Status)</span>"
                    $title = if ($wu.Title) { $wu.Title } else { '' }
                    $titleText = if ($title.Length -gt 120) { $title.Substring(0, 120) + '...' } else { $title }
                    $titleText = [System.Net.WebUtility]::HtmlEncode($titleText)
                    $sb.Append("<tr$rowClass><td>$($wu.KB)</td><td>$titleText</td><td>$statusBadge</td><td>$($wu.InstalledOn)</td><td>$($wu.Source)</td></tr>") | Out-Null
                }
                $sb.Append("</table>") | Out-Null
            }
            else {
                $sb.Append("<p>$($Check.Message)</p>") | Out-Null
            }
        }

        default {
            if ($Check.Details.Count -gt 0) {
                $sb.Append("<table>") | Out-Null
                $keys = $Check.Details[0].Keys
                $sb.Append("<tr>") | Out-Null
                foreach ($key in $keys) { $sb.Append("<th>$key</th>") | Out-Null }
                $sb.Append("</tr>") | Out-Null
                foreach ($row in $Check.Details) {
                    $sb.Append("<tr>") | Out-Null
                    foreach ($key in $keys) { $sb.Append("<td>$([System.Net.WebUtility]::HtmlEncode([string]$row[$key]))</td>") | Out-Null }
                    $sb.Append("</tr>") | Out-Null
                }
                $sb.Append("</table>") | Out-Null
            }
            else {
                $sb.Append("<p>$($Check.Message)</p>") | Out-Null
            }
        }
    }

    $sb.Append("</div>") | Out-Null
    return $sb.ToString()
}

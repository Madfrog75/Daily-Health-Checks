function Get-ServerDetails {
    <#
    .SYNOPSIS
        Get OS info, uptime, time sync, license status, pending updates, reboot status via CIM.
    .DESCRIPTION
        Consolidates the v3.2 Get-ServerDetails, Get-Uptime, and Get-ServerTime functions
        into a single CIM-based check. Uses Get-Content -Tail for windowsupdate.log
        (fixes full-file read + reverse bug).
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

    $result = [CheckResult]::new('ServerDetails')
    $result.Health = [HealthStatus]::Normal

    $details = @{
        OS                    = ''
        ServicePack           = ''
        License               = ''
        TimeZone              = ''
        Uptime                = ''
        UptimeHealth          = 'Normal'
        TimeDifference        = ''
        TimeDifferenceHealth  = 'Normal'
        TimeSource            = ''
        TimeSourceHealth      = 'Normal'
        PendingUpdates        = ''
        PendingUpdatesHealth  = 'Normal'
        RebootPending         = ''
        RebootPendingHealth   = 'Normal'
        LogTime               = ''
    }

    try {
        # --- OS Information ---
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -CimSession $CimSession -ErrorAction Stop
        $details.OS = ($os.Caption -split '\|')[0].Trim()
        $details.ServicePack = [string]$os.ServicePackMajorVersion

        # --- Time Zone ---
        try {
            $tz = Get-CimInstance -ClassName Win32_TimeZone -CimSession $CimSession -ErrorAction Stop
            $details.TimeZone = $tz.Caption
        }
        catch {
            $details.TimeZone = 'Unknown'
            Write-HealthCheckLog -Message "Failed to get timezone: $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
        }

        # --- License Status ---
        try {
            $licenseProducts = Get-CimInstance -ClassName SoftwareLicensingProduct `
                -Filter "ApplicationID = '55c92734-d682-4d71-983e-d6ec3f16059f'" `
                -Property LicenseStatus -CimSession $CimSession -ErrorAction Stop

            $details.License = 'Unlicensed'
            if ($licenseProducts) {
                foreach ($product in @($licenseProducts)) {
                    switch ($product.LicenseStatus) {
                        0 { $details.License = 'Unlicensed' }
                        1 { $details.License = 'Activated'; break }
                        2 { $details.License = 'Out-Of-Box Grace Period'; break }
                        3 { $details.License = 'Out-Of-Tolerance Grace Period'; break }
                        4 { $details.License = 'Non-Genuine Grace Period'; break }
                        5 { $details.License = 'Notification'; break }
                        6 { $details.License = 'Extended Grace'; break }
                        default { $details.License = 'Unknown' }
                    }
                    if ($details.License -eq 'Activated') { break }
                }
            }
        }
        catch {
            $details.License = 'Unknown'
            Write-HealthCheckLog -Message "Failed to get license status: $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
        }

        # --- Uptime ---
        try {
            $uptime = (Get-Date) - $os.LastBootUpTime
            $details.Uptime = "{0}days {1}hrs {2}mins" -f $uptime.Days, $uptime.Hours, $uptime.Minutes

            if ($CheckParams.UpTimeThreshold -and $CheckParams.UpTimeThreshold -ne '') {
                $thresholdValue = $CheckParams.UpTimeThreshold.ToString().TrimStart('-')
                $timeSpanThreshold = New-TimeSpan -Hours ([int]$thresholdValue)
                $isNegative = $CheckParams.UpTimeThreshold.ToString().StartsWith('-')

                if ($isNegative) {
                    # Alert if uptime is LESS than threshold
                    if ($uptime -lt $timeSpanThreshold) {
                        $details.UptimeHealth = 'Critical'
                        $result.Health = [HealthStatus]::Critical
                    }
                }
                else {
                    # Alert if uptime is GREATER than threshold
                    if ($uptime -gt $timeSpanThreshold) {
                        $details.UptimeHealth = 'Critical'
                        $result.Health = [HealthStatus]::Critical
                    }
                }
            }
        }
        catch {
            $details.Uptime = 'Unknown'
            Write-HealthCheckLog -Message "Failed to calculate uptime: $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
        }

        # --- Time Difference ---
        try {
            $scriptTime = Get-Date
            $timer = [Diagnostics.Stopwatch]::StartNew()
            $remoteOS = Get-CimInstance -ClassName Win32_OperatingSystem -Property LocalDateTime -CimSession $CimSession -ErrorAction Stop
            $serverTime = $remoteOS.LocalDateTime - $timer.Elapsed
            $timer.Stop()

            $timeDiff = $serverTime - $scriptTime
            $details.TimeDifference = [string]$timeDiff.Minutes

            if ($CheckParams.TimeDifferenceThreshold -and $CheckParams.TimeDifferenceThreshold -ne '') {
                $diffMinutes = [Math]::Abs($timeDiff.TotalMinutes)
                if ($diffMinutes -gt [int]$CheckParams.TimeDifferenceThreshold) {
                    $details.TimeDifferenceHealth = 'Critical'
                    $result.Health = [HealthStatus]::Critical
                }
            }
        }
        catch {
            $details.TimeDifference = 'Unknown'
            Write-HealthCheckLog -Message "Failed to get time difference: $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
        }

        # --- Time Source ---
        try {
            $timeSource = Invoke-Command -ComputerName $ServerName -ScriptBlock { w32tm /query /source } -ErrorAction Stop
            $details.TimeSource = [string]$timeSource

            if ($CheckParams.TimeSource -and $CheckParams.TimeSource -ne '' -and $timeSource -notlike $CheckParams.TimeSource) {
                $details.TimeSourceHealth = 'Critical'
                $result.Health = [HealthStatus]::Critical
            }
        }
        catch {
            $details.TimeSource = 'Unable to query'
            Write-HealthCheckLog -Message "Failed to get time source: $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
        }

        # --- Pending Updates (uses Get-Content -Tail to fix full-file read bug) ---
        try {
            $updateLogPath = "\\$ServerName\c`$\Windows\windowsupdate.log"
            if (Test-Path $updateLogPath) {
                $logLines = Get-Content -Path $updateLogPath -Tail 100 -ErrorAction Stop
                foreach ($line in ($logLines | Sort-Object -Descending)) {
                    if ($line -like '*`[*`] Found*') {
                        $split = $line.Split("`t")
                        if ($split.Count -ge 6) {
                            $details.LogTime = "$($split[0]) $($split[1])"
                            $pendingUpdates = ($split[5].Split(' '))[4]
                            $details.PendingUpdates = [string]$pendingUpdates
                        }
                        break
                    }
                }
            }

            if ($details.PendingUpdates -and $CheckParams.PendingUpdatesThreshold -and $CheckParams.PendingUpdatesThreshold -ne '') {
                if ([int]$details.PendingUpdates -gt [int]$CheckParams.PendingUpdatesThreshold) {
                    $details.PendingUpdatesHealth = 'Critical'
                    $result.Health = [HealthStatus]::Critical
                }
            }
        }
        catch {
            $details.PendingUpdates = 'Unable to check'
            Write-HealthCheckLog -Message "Failed to check pending updates: $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
        }

        # --- Reboot Pending ---
        try {
            $rebootRequired = $false
            # Check via CIM registry method
            $regResult = Invoke-CimMethod -Namespace 'root/default' -ClassName StdRegProv `
                -MethodName EnumKey -Arguments @{
                    hDefKey  = [uint32]2147483650  # HKLM
                    sSubKeyName = 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update'
                } -CimSession $CimSession -ErrorAction Stop

            if ($regResult.sNames -contains 'RebootRequired') {
                $rebootRequired = $true
            }

            $details.RebootPending = [string]$rebootRequired
            if ($rebootRequired) {
                $details.RebootPendingHealth = 'Critical'
                $result.Health = [HealthStatus]::Critical
            }
        }
        catch {
            $details.RebootPending = 'Unable to check'
            Write-HealthCheckLog -Message "Failed to check reboot status: $($_.Exception.Message)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
        }

        $result.Details += $details
        $result.Message = "OS: $($details.OS), Uptime: $($details.Uptime)"
    }
    catch {
        $result.Health = [HealthStatus]::Critical
        $result.Message = "Failed: $($_.Exception.Message)"
        $result.Details += $details
        Write-HealthCheckLog -Message "Server details check failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
    }

    return $result
}

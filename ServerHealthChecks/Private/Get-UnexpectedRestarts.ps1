function Get-UnexpectedRestarts {
    <#
    .SYNOPSIS
        Detect unexpected restart events (Event ID 6008) via CIM session.
    .DESCRIPTION
        Queries the System event log for Event 6008 (unexpected shutdown) in the last 24 hours.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [CimSession]$CimSession,

        [Parameter(Mandatory)]
        [string]$ServerName,

        [string]$LogPath
    )

    $result = [CheckResult]::new('UnexpectedRestarts')
    $result.Health = [HealthStatus]::Normal

    # Time window: last 24 hours
    $nowMinus24Hours = (Get-Date).AddHours(-24).ToUniversalTime()
    $now = (Get-Date).ToUniversalTime()
    $firstEventTime = Get-Date -Date $nowMinus24Hours -Format 'yyyyMMddHHmmss.ffffff'
    $firstEventTime = "${firstEventTime}-000"
    $lastEventTime = Get-Date -Date $now -Format 'yyyyMMddHHmmss.ffffff'
    $lastEventTime = "${lastEventTime}-000"

    try {
        $filter = "Logfile = 'System' AND EventCode = 6008 AND TimeWritten >= '$firstEventTime' AND TimeWritten < '$lastEventTime'"

        $restartEvents = Get-CimInstance -ClassName Win32_NTLogEvent -Filter $filter `
            -Property EventCode, Message, TimeWritten -CimSession $CimSession -ErrorAction Stop

        if ($restartEvents) {
            $restartEvents = @($restartEvents)
            $result.Health = [HealthStatus]::Critical

            foreach ($event in $restartEvents) {
                $result.Details += @{
                    EventTime = if ($event.TimeWritten) { $event.TimeWritten.ToString('dd/MM/yyyy HH:mm:ss') } else { 'Unknown' }
                    Message   = if ($event.Message) { $event.Message } else { 'Unexpected shutdown detected' }
                }
            }

            $result.Message = "$($restartEvents.Count) unexpected restart(s) detected"
        }
        else {
            $result.Message = 'No unexpected restarts'
            $result.Details += @{
                EventTime = 'N/A'
                Message   = 'No unexpected restarts'
            }
        }
    }
    catch {
        $result.Health = [HealthStatus]::Critical
        $result.Message = "Failed: $($_.Exception.Message)"
        Write-HealthCheckLog -Message "Unexpected restarts check failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
    }

    return $result
}

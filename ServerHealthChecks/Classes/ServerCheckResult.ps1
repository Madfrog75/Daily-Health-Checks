class ServerCheckResult {
    [string]$ServerName
    [string]$FQDN
    [bool]$IsOnline
    [HealthStatus]$OverallHealth = [HealthStatus]::NoCheck
    [CheckResult[]]$SubChecks = @()
    [string]$PingResult = 'Unknown'
    [double]$PingLatencyMs = 0
    [datetime]$Timestamp = (Get-Date)
    [double]$DurationSeconds = 0

    ServerCheckResult([string]$serverName) {
        $this.ServerName = $serverName
    }

    [void] AddCheck([CheckResult]$check) {
        $this.SubChecks += $check
        $this.UpdateOverallHealth()
    }

    hidden [void] UpdateOverallHealth() {
        $worst = [HealthStatus]::Normal
        foreach ($check in $this.SubChecks) {
            if ($check.Health -eq [HealthStatus]::Critical) {
                $worst = [HealthStatus]::Critical
                break
            }
            if ($check.Health -eq [HealthStatus]::Error -and $worst -ne [HealthStatus]::Critical) {
                $worst = [HealthStatus]::Error
            }
            if ($check.Health -eq [HealthStatus]::Warning -and $worst -notin @([HealthStatus]::Critical, [HealthStatus]::Error)) {
                $worst = [HealthStatus]::Warning
            }
        }
        $this.OverallHealth = $worst
    }

    [string] ToString() {
        return "[{0}] {1} ({2} checks)" -f $this.OverallHealth, $this.ServerName, $this.SubChecks.Count
    }
}

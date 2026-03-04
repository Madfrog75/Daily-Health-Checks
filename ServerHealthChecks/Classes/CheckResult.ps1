class CheckResult {
    [HealthStatus]$Health = [HealthStatus]::NoCheck
    [string]$CheckName
    [hashtable[]]$Details = @()
    [string]$Message = ''
    [datetime]$Timestamp = (Get-Date)

    CheckResult([string]$checkName) {
        $this.CheckName = $checkName
    }

    [string] ToString() {
        return "[{0}] {1}: {2}" -f $this.Health, $this.CheckName, $this.Message
    }
}

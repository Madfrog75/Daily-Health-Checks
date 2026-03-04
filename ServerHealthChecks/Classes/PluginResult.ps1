class PluginResult {
    [string]$PluginName
    [HealthStatus]$OverallHealth = [HealthStatus]::Normal
    [hashtable[]]$Data = @()
    [string]$HtmlFragment = ''
    [string]$Message = ''
    [datetime]$Timestamp = (Get-Date)
    [double]$DurationSeconds = 0

    PluginResult([string]$pluginName) {
        $this.PluginName = $pluginName
    }

    [string] ToString() {
        return "[{0}] Plugin: {1}" -f $this.OverallHealth, $this.PluginName
    }
}

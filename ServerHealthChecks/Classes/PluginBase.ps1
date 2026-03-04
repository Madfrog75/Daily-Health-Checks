class PluginBase {
    [string]$Name
    [string]$Description = ''
    [hashtable]$Config = @{}
    [string]$PluginDirectory
    [HealthCheckConfig]$GlobalConfig

    PluginBase([string]$name) {
        $this.Name = $name
    }

    # Override in subclass: validate plugin prerequisites (modules, connectivity)
    [bool] Test() {
        return $true
    }

    # Override in subclass: execute plugin data collection
    [PluginResult] Invoke() {
        throw "Plugin '$($this.Name)' must override the Invoke() method."
    }

    # Override in subclass: generate HTML fragment for report
    [string] GetHtmlFragment([PluginResult]$result) {
        return "<div class='plugin-section'><h3>$($this.Name)</h3><p>No report implemented.</p></div>"
    }

    # Load plugin-specific config from PSD1 file
    [void] LoadConfig([string]$configPath) {
        if (Test-Path $configPath) {
            $this.Config = Import-PowerShellDataFile -Path $configPath
        }
    }

    [string] ToString() {
        return "Plugin: $($this.Name)"
    }
}

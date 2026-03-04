<#
.SYNOPSIS
    One-time migration tool: converts v3.2 DailyChecksConfig.xml to v4.0 HealthCheck.config.psd1
.DESCRIPTION
    Reads the legacy XML configuration and all plugin XML configs,
    generates a new PSD1 configuration file in v4.0 format.
.EXAMPLE
    .\ConvertFrom-LegacyConfig.ps1 -XmlConfigPath '.\DailyChecksConfig.xml' -OutputPath '.\HealthCheck.config.psd1'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$XmlConfigPath,

    [string]$OutputPath = '.\HealthCheck.config.psd1',

    [string]$PluginDirectory
)

if (-not (Test-Path $XmlConfigPath)) {
    throw "Legacy config not found: $XmlConfigPath"
}

[xml]$xml = Get-Content $XmlConfigPath

# Helper: get parameter node
function Get-ParamNode([string]$name) {
    return $xml.Settings.Parameter | Where-Object { $_.Name -eq $name }
}

$clientDetails   = Get-ParamNode 'ClientDetails'
$scriptParams    = Get-ParamNode 'ScriptParameters'
$globalChecks    = Get-ParamNode 'GlobalChecks'
$checkParams     = Get-ParamNode 'CheckParameters'
$globalFilters   = Get-ParamNode 'GlobalFilters'
$serverExceptions = Get-ParamNode 'ServerCheckExceptions'
$report          = Get-ParamNode 'Report'
$email           = Get-ParamNode 'Email'

# --- Build PSD1 content ---
$lines = @()
$lines += '@{'
$lines += "    ClientName      = '$($clientDetails.ClientName)'"
$lines += "    ThrottleLimit   = 20"
$lines += "    TimeoutSeconds  = 300"
$lines += ""

# Output/Archive directories
$outputDir = if ($scriptParams.OutputDirectory) { $scriptParams.OutputDirectory } else { '.\Output' }
$archiveDir = if ($scriptParams.ArchiveDirectory) { $scriptParams.ArchiveDirectory } else { '.\Archive' }
$lines += "    OutputDirectory  = '$outputDir'"
$lines += "    ArchiveDirectory = '$archiveDir'"
$lines += "    LogDirectory     = '.\Logs'"
$lines += ""

# Discovery
$serverList = $scriptParams.ServerList
if ($serverList -eq 'AutoGenerate' -or [string]::IsNullOrEmpty($serverList)) {
    $lines += "    Discovery = @{"
    $lines += "        Method = 'ActiveDirectory'"
    if ($scriptParams.SearchList) {
        $lines += "        Sources = @("
        foreach ($searchBase in ($scriptParams.SearchList -split ',')) {
            $lines += "            @{ Type = 'OU'; Path = '$($searchBase.Trim())' }"
        }
        $lines += "        )"
    }
    $lines += "    }"
}
else {
    $lines += "    Discovery = @{"
    $lines += "        Method = 'StaticList'"
    $lines += "        ServerListPath = '$serverList'"
    $lines += "    }"
}
$lines += ""

# Check toggles
$lines += "    Checks = @{"
$lines += "        ServerDetails      = `$$($globalChecks.CheckServerDetails)"
$lines += "        DiskSpace          = `$$($globalChecks.CheckDiskSpace)"
$lines += "        EventLogs          = `$$($globalChecks.CheckEventLogs)"
$lines += "        UnexpectedRestarts = `$$($globalChecks.CheckServerRestart)"
$lines += "        StoppedServices    = `$$($globalChecks.CheckStoppedServices)"
$lines += "        Antivirus          = `$$($globalChecks.CheckAntivirus)"
$lines += "        StorageCraft       = `$$($globalChecks.CheckStoragecraft)"
$lines += "    }"
$lines += ""

# Parameters
$lines += "    Parameters = @{"
$lines += "        DiskSpaceWarningPercent  = $($checkParams.DiskSpaceWarningThreshold)"
$lines += "        DiskSpaceCriticalPercent = $($checkParams.DiskSpaceCriticalThreshold)"
$decimalPlaces = if ($checkParams.DiskSpaceDecimalPlaces) { $checkParams.DiskSpaceDecimalPlaces } else { '2' }
$lines += "        DiskSpaceDecimalPlaces   = $decimalPlaces"

# Event logs
$eventLogs = if ($checkParams.EventLogs) { $checkParams.EventLogs } else { 'Application,Security,System' }
$eventLogArray = ($eventLogs -split ',') | ForEach-Object { "'$($_.Trim())'" }
$lines += "        EventLogs       = @($($eventLogArray -join ', '))"

# Exclude events
if ($globalFilters.ExcludeEvents) {
    $excludeEvents = ($globalFilters.ExcludeEvents -split ',') | ForEach-Object { $_.Trim() }
    $lines += "        EventExcludeIds = @($($excludeEvents -join ', '))"
}
else {
    $lines += "        EventExcludeIds = @()"
}

# Exclude services
if ($globalFilters.ExcludeServices) {
    $excludeSvcs = ($globalFilters.ExcludeServices -split ',') | ForEach-Object { "'$($_.Trim())'" }
    $lines += "        ServiceExcludeNames = @($($excludeSvcs -join ', '))"
}
else {
    $lines += "        ServiceExcludeNames = @()"
}

$lines += "        AntivirusVendor         = '$($checkParams.AntivirusVendor)'"
$lines += "        AntivirusMinimumVersion = '$($checkParams.AntivirusMinimumVersion)'"
$lines += "        RestartServices         = `$$($checkParams.RestartServices)"
$lines += "        Events                  = '$($checkParams.Events)'"
$lines += "        EventThreshold          = '$($checkParams.EventThreshold)'"
$lines += "        UpTimeThreshold         = '$($checkParams.UpTimeThreshold)'"
$lines += "        TimeDifferenceThreshold = '$($checkParams.TimeDifferenceThreshold)'"
$lines += "        TimeSource              = '$($checkParams.TimeSource)'"
$lines += "        PreCommand              = '$($checkParams.PreCommand)'"
$lines += "        PostCommand             = '$($checkParams.PostCommand)'"
$pendingThreshold = if ($checkParams.PendingUpdatesThreshold) { $checkParams.PendingUpdatesThreshold } else { '1' }
$lines += "        PendingUpdatesThreshold = $pendingThreshold"

$lines += "        DiskCleanup = @{"
$dcEnabled = if ($checkParams.DiskCleanup.Enabled) { $checkParams.DiskCleanup.Enabled } else { 'False' }
$dcRetention = if ($checkParams.DiskCleanup.RetentionDays) { $checkParams.DiskCleanup.RetentionDays } else { '10' }
$dcDism = if ($checkParams.DiskCleanup.RunDISM) { $checkParams.DiskCleanup.RunDISM } else { 'False' }
$lines += "            Enabled       = `$$dcEnabled"
$lines += "            RetentionDays = $dcRetention"
$lines += "            RunDISM       = `$$dcDism"
$lines += "        }"
$lines += "    }"
$lines += ""

# Server overrides
$lines += "    ServerOverrides = @{"
if ($serverExceptions.Server) {
    foreach ($server in @($serverExceptions.Server)) {
        if ($server.Name -and -not $server.Name.StartsWith('#')) {
            $lines += "        '$($server.Name)' = @{"
            if ($server.DiskSpaceWarningThreshold) { $lines += "            DiskSpaceWarningPercent = $($server.DiskSpaceWarningThreshold)" }
            if ($server.DiskSpaceCriticalThreshold) { $lines += "            DiskSpaceCriticalPercent = $($server.DiskSpaceCriticalThreshold)" }
            if ($server.CheckDiskSpace) { $lines += "            CheckDiskSpace = `$$($server.CheckDiskSpace)" }
            if ($server.CheckEventLogs) { $lines += "            CheckEventLogs = `$$($server.CheckEventLogs)" }
            if ($server.CheckStoppedServices) { $lines += "            CheckStoppedServices = `$$($server.CheckStoppedServices)" }
            $lines += "        }"
        }
    }
}
$lines += "    }"
$lines += ""

# Email
$lines += "    Email = @{"
$emailEnabled = if ($email.EmailSend -eq 'True') { '$true' } else { '$false' }
$lines += "        Enabled        = $emailEnabled"
$lines += "        SmtpServer     = '$($email.EmailServer)'"
$toAddresses = if ($email.EmailToAddress) { ($email.EmailToAddress -split ',') | ForEach-Object { "'$($_.Trim())'" } } else { @() }
$lines += "        To             = @($($toAddresses -join ', '))"
$ccAddresses = if ($email.EmailCCAddress) { ($email.EmailCCAddress -split ',') | ForEach-Object { "'$($_.Trim())'" } } else { @() }
$lines += "        CC             = @($($ccAddresses -join ', '))"
$lines += "        From           = '$($email.EmailFromAddress)'"
$attachLog = if ($email.AttachErrorLog -eq 'True') { '$true' } else { '$false' }
$lines += "        AttachErrorLog = $attachLog"
$lines += "    }"
$lines += ""

# Report
$lines += "    Report = @{"
$reportEnabled = if ($report.GenerateReport -eq 'True') { '$true' } else { '$false' }
$lines += "        Enabled                = $reportEnabled"
$lines += "        Format                 = '$($report.ReportFormat)'"
$comparePrev = if ($report.GetPreviousResults -eq 'True') { '$true' } else { '$false' }
$lines += "        ComparePreviousResults = $comparePrev"
$dsChangeThreshold = if ($report.DiskSpaceChangeThreshold) { $report.DiskSpaceChangeThreshold } else { '20' }
$lines += "        DiskSpaceChangeThreshold = $dsChangeThreshold"
$lines += "    }"
$lines += ""

# Plugins
$lines += "    Plugins = @{"
if ($scriptParams.Plugins.Plugin) {
    foreach ($plugin in @($scriptParams.Plugins.Plugin)) {
        $pluginEnabled = if ($plugin.Enabled -eq 'True') { '$true' } else { '$false' }
        $lines += "        $($plugin.Name) = @{ Enabled = $pluginEnabled }"
    }
}
$lines += "    }"
$lines += ""

$lines += "    RetryAttempts     = 3"
$lines += "    RetryDelaySeconds = 5"
$lines += '}'

# Write output
$content = $lines -join "`n"
$content | Out-File -FilePath $OutputPath -Encoding UTF8 -Force

Write-Output "Legacy config migrated to: $OutputPath"
Write-Output "Review the output file and adjust settings as needed."

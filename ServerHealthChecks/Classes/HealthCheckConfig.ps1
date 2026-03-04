class HealthCheckConfig {
    [string]$ClientName = ''
    [int]$ThrottleLimit = 20
    [int]$TimeoutSeconds = 300
    [string]$OutputDirectory = '.\Output'
    [string]$ArchiveDirectory = '.\Archive'
    [string]$LogDirectory = '.\Logs'

    # Discovery
    [string]$DiscoveryMethod = 'StaticList'  # 'ActiveDirectory' or 'StaticList'
    [hashtable[]]$DiscoverySources = @()
    [string]$ServerListPath = ''

    # Check toggles
    [bool]$CheckServerDetails = $true
    [bool]$CheckDiskSpace = $true
    [bool]$CheckEventLogs = $true
    [bool]$CheckUnexpectedRestarts = $true
    [bool]$CheckStoppedServices = $true
    [bool]$CheckAntivirus = $false
    [bool]$CheckStorageCraft = $false
    [bool]$CheckWindowsUpdates = $false

    # Check parameters
    [int]$DiskSpaceWarningPercent = 15
    [int]$DiskSpaceCriticalPercent = 10
    [int]$DiskSpaceDecimalPlaces = 2
    [string[]]$EventLogs = @('Application', 'Security', 'System')
    [int[]]$EventExcludeIds = @()
    [string[]]$ServiceExcludeNames = @()
    [string]$AntivirusVendor = 'N/A'
    [string]$AntivirusMinimumVersion = ''
    [bool]$RestartServices = $false
    [string]$Events = ''
    [string]$EventThreshold = ''
    [string]$UpTimeThreshold = ''
    [string]$TimeDifferenceThreshold = ''
    [string]$TimeSource = ''
    [string]$PreCommand = ''
    [string]$PostCommand = ''
    [int]$PendingUpdatesThreshold = 1
    [bool]$DiskCleanupEnabled = $false
    [int]$DiskCleanupRetentionDays = 10
    [bool]$DiskCleanupRunDISM = $false

    # Windows Update parameters
    [string]$WindowsUpdateSource = 'MECM'         # WSUS, MECM, WUA
    [string]$WsusServer = ''
    [int]$WsusPort = 8530
    [bool]$WsusUseSsl = $false
    [int]$WindowsUpdateRecentDays = 30
    [bool]$WindowsUpdateFailedIsCritical = $true
    [int]$WindowsUpdatePendingThreshold = 0

    # Server overrides (supports wildcards)
    [hashtable]$ServerOverrides = @{}

    # Email
    [bool]$EmailEnabled = $false
    [string]$EmailServer = ''
    [string[]]$EmailTo = @()
    [string[]]$EmailCC = @()
    [string]$EmailFrom = ''
    [bool]$AttachErrorLog = $true

    # Report
    [bool]$ReportEnabled = $true
    [string]$ReportFormat = 'HTML'
    [bool]$ComparePreviousResults = $false
    [int]$DiskSpaceChangeThreshold = 20

    # Plugins
    [hashtable]$Plugins = @{}

    # Retry settings
    [int]$RetryAttempts = 3
    [int]$RetryDelaySeconds = 5

    static [HealthCheckConfig] FromHashtable([hashtable]$hash) {
        $config = [HealthCheckConfig]::new()

        if ($hash.ContainsKey('ClientName'))    { $config.ClientName = $hash.ClientName }
        if ($hash.ContainsKey('ThrottleLimit')) { $config.ThrottleLimit = $hash.ThrottleLimit }
        if ($hash.ContainsKey('TimeoutSeconds')) { $config.TimeoutSeconds = $hash.TimeoutSeconds }
        if ($hash.ContainsKey('OutputDirectory')) { $config.OutputDirectory = $hash.OutputDirectory }
        if ($hash.ContainsKey('ArchiveDirectory')) { $config.ArchiveDirectory = $hash.ArchiveDirectory }
        if ($hash.ContainsKey('LogDirectory'))  { $config.LogDirectory = $hash.LogDirectory }

        # Discovery
        if ($hash.ContainsKey('Discovery')) {
            $disc = $hash.Discovery
            if ($disc.ContainsKey('Method'))  { $config.DiscoveryMethod = $disc.Method }
            if ($disc.ContainsKey('Sources')) { $config.DiscoverySources = $disc.Sources }
            if ($disc.ContainsKey('ServerListPath')) { $config.ServerListPath = $disc.ServerListPath }
        }

        # Checks
        if ($hash.ContainsKey('Checks')) {
            $checks = $hash.Checks
            if ($checks.ContainsKey('ServerDetails'))       { $config.CheckServerDetails = $checks.ServerDetails }
            if ($checks.ContainsKey('DiskSpace'))            { $config.CheckDiskSpace = $checks.DiskSpace }
            if ($checks.ContainsKey('EventLogs'))            { $config.CheckEventLogs = $checks.EventLogs }
            if ($checks.ContainsKey('UnexpectedRestarts'))   { $config.CheckUnexpectedRestarts = $checks.UnexpectedRestarts }
            if ($checks.ContainsKey('StoppedServices'))      { $config.CheckStoppedServices = $checks.StoppedServices }
            if ($checks.ContainsKey('Antivirus'))            { $config.CheckAntivirus = $checks.Antivirus }
            if ($checks.ContainsKey('StorageCraft'))         { $config.CheckStorageCraft = $checks.StorageCraft }
            if ($checks.ContainsKey('WindowsUpdates'))       { $config.CheckWindowsUpdates = $checks.WindowsUpdates }
        }

        # Parameters
        if ($hash.ContainsKey('Parameters')) {
            $params = $hash.Parameters
            if ($params.ContainsKey('DiskSpaceWarningPercent'))  { $config.DiskSpaceWarningPercent = $params.DiskSpaceWarningPercent }
            if ($params.ContainsKey('DiskSpaceCriticalPercent')) { $config.DiskSpaceCriticalPercent = $params.DiskSpaceCriticalPercent }
            if ($params.ContainsKey('DiskSpaceDecimalPlaces'))   { $config.DiskSpaceDecimalPlaces = $params.DiskSpaceDecimalPlaces }
            if ($params.ContainsKey('EventLogs'))                { $config.EventLogs = $params.EventLogs }
            if ($params.ContainsKey('EventExcludeIds'))          { $config.EventExcludeIds = $params.EventExcludeIds }
            if ($params.ContainsKey('ServiceExcludeNames'))      { $config.ServiceExcludeNames = $params.ServiceExcludeNames }
            if ($params.ContainsKey('AntivirusVendor'))          { $config.AntivirusVendor = $params.AntivirusVendor }
            if ($params.ContainsKey('AntivirusMinimumVersion'))  { $config.AntivirusMinimumVersion = $params.AntivirusMinimumVersion }
            if ($params.ContainsKey('RestartServices'))          { $config.RestartServices = $params.RestartServices }
            if ($params.ContainsKey('Events'))                   { $config.Events = $params.Events }
            if ($params.ContainsKey('EventThreshold'))           { $config.EventThreshold = $params.EventThreshold }
            if ($params.ContainsKey('UpTimeThreshold'))          { $config.UpTimeThreshold = $params.UpTimeThreshold }
            if ($params.ContainsKey('TimeDifferenceThreshold'))  { $config.TimeDifferenceThreshold = $params.TimeDifferenceThreshold }
            if ($params.ContainsKey('TimeSource'))               { $config.TimeSource = $params.TimeSource }
            if ($params.ContainsKey('PreCommand'))               { $config.PreCommand = $params.PreCommand }
            if ($params.ContainsKey('PostCommand'))              { $config.PostCommand = $params.PostCommand }
            if ($params.ContainsKey('PendingUpdatesThreshold'))  { $config.PendingUpdatesThreshold = $params.PendingUpdatesThreshold }
            if ($params.ContainsKey('DiskCleanup')) {
                $dc = $params.DiskCleanup
                if ($dc.ContainsKey('Enabled'))       { $config.DiskCleanupEnabled = $dc.Enabled }
                if ($dc.ContainsKey('RetentionDays')) { $config.DiskCleanupRetentionDays = $dc.RetentionDays }
                if ($dc.ContainsKey('RunDISM'))       { $config.DiskCleanupRunDISM = $dc.RunDISM }
            }
            if ($params.ContainsKey('WindowsUpdate')) {
                $wu = $params.WindowsUpdate
                if ($wu.ContainsKey('Source'))           { $config.WindowsUpdateSource = $wu.Source }
                if ($wu.ContainsKey('WsusServer'))       { $config.WsusServer = $wu.WsusServer }
                if ($wu.ContainsKey('WsusPort'))         { $config.WsusPort = $wu.WsusPort }
                if ($wu.ContainsKey('WsusUseSsl'))       { $config.WsusUseSsl = $wu.WsusUseSsl }
                if ($wu.ContainsKey('RecentDays'))       { $config.WindowsUpdateRecentDays = $wu.RecentDays }
                if ($wu.ContainsKey('FailedIsCritical')) { $config.WindowsUpdateFailedIsCritical = $wu.FailedIsCritical }
                if ($wu.ContainsKey('PendingThreshold')) { $config.WindowsUpdatePendingThreshold = $wu.PendingThreshold }
            }
        }

        # Server overrides
        if ($hash.ContainsKey('ServerOverrides')) { $config.ServerOverrides = $hash.ServerOverrides }

        # Email
        if ($hash.ContainsKey('Email')) {
            $email = $hash.Email
            if ($email.ContainsKey('Enabled'))        { $config.EmailEnabled = $email.Enabled }
            if ($email.ContainsKey('SmtpServer'))     { $config.EmailServer = $email.SmtpServer }
            if ($email.ContainsKey('To'))             { $config.EmailTo = $email.To }
            if ($email.ContainsKey('CC'))             { $config.EmailCC = $email.CC }
            if ($email.ContainsKey('From'))           { $config.EmailFrom = $email.From }
            if ($email.ContainsKey('AttachErrorLog')) { $config.AttachErrorLog = $email.AttachErrorLog }
        }

        # Report
        if ($hash.ContainsKey('Report')) {
            $report = $hash.Report
            if ($report.ContainsKey('Enabled'))                { $config.ReportEnabled = $report.Enabled }
            if ($report.ContainsKey('Format'))                 { $config.ReportFormat = $report.Format }
            if ($report.ContainsKey('ComparePreviousResults')) { $config.ComparePreviousResults = $report.ComparePreviousResults }
            if ($report.ContainsKey('DiskSpaceChangeThreshold')) { $config.DiskSpaceChangeThreshold = $report.DiskSpaceChangeThreshold }
        }

        # Plugins
        if ($hash.ContainsKey('Plugins')) { $config.Plugins = $hash.Plugins }

        # Retry
        if ($hash.ContainsKey('RetryAttempts'))      { $config.RetryAttempts = $hash.RetryAttempts }
        if ($hash.ContainsKey('RetryDelaySeconds'))  { $config.RetryDelaySeconds = $hash.RetryDelaySeconds }

        return $config
    }
}

@{
    ClientName      = 'CORP'
    ThrottleLimit   = 20    # Max concurrent runspaces
    TimeoutSeconds  = 300   # Per-server timeout

    OutputDirectory  = '.\Output'
    ArchiveDirectory = '.\Archive'
    LogDirectory     = '.\Logs'

    # Server Discovery
    Discovery = @{
        Method = 'StaticList'  # 'ActiveDirectory' or 'StaticList'

        # For StaticList method - path to server list file
        ServerListPath = '.\ServerList.txt'

        # For ActiveDirectory method - uncomment and configure:
        # Method  = 'ActiveDirectory'
        # Sources = @(
        #     @{ Type = 'OU'; Path = 'OU=Servers,DC=corp,DC=local' }
        #     @{ Type = 'Group'; Name = 'DailyChecks-Servers' }
        # )
    }

    # Check toggles
    Checks = @{
        ServerDetails      = $true
        DiskSpace          = $true
        EventLogs          = $true
        UnexpectedRestarts = $true
        StoppedServices    = $true
        Antivirus          = $false
        StorageCraft       = $false
        WindowsUpdates     = $false    # Opt-in: post-patch verification at KB level
    }

    # Check parameters
    Parameters = @{
        DiskSpaceWarningPercent  = 15
        DiskSpaceCriticalPercent = 10
        DiskSpaceDecimalPlaces   = 2

        EventLogs       = @('Application', 'Security', 'System')
        EventExcludeIds = @(
            1035, 44, 906, 4625, 4776, 5140, 1515, 33007, 6273,
            77, 8005, 4723, 16, 2004, 5061, 4656, 560, 10031,
            10029, 10061, 4673, 15300, 15301, 513, 2003
        )

        ServiceExcludeNames = @('WbioSrvc', 'MapsBroker', 'RemoteRegistry')

        AntivirusVendor         = 'N/A'
        AntivirusMinimumVersion = ''
        RestartServices         = $false

        Events                  = ''
        EventThreshold          = ''
        UpTimeThreshold         = ''
        TimeDifferenceThreshold = ''
        TimeSource              = ''

        PreCommand  = ''
        PostCommand = ''

        PendingUpdatesThreshold = 1

        DiskCleanup = @{
            Enabled       = $false
            RetentionDays = 10
            RunDISM       = $false
        }

        WindowsUpdate = @{
            Source              = 'MECM'     # 'WSUS', 'MECM', or 'WUA'
            WsusServer          = ''         # WSUS server FQDN (WSUS mode only)
            WsusPort            = 8530       # WSUS port
            WsusUseSsl          = $false
            RecentDays          = 30         # Show KBs installed in last N days (WUA mode)
            FailedIsCritical    = $true      # Treat failed updates as Critical (vs Warning)
            PendingThreshold    = 0          # Number of pending updates before Warning (0 = any pending is Warning)
        }
    }

    # Per-server overrides (supports wildcard patterns)
    ServerOverrides = @{
        # 'SQL-PROD*' = @{ DiskSpaceCriticalPercent = 5 }
        # 'DC-*'      = @{ CheckAntivirus = $true; UpTimeThreshold = '30' }
        # 'FILE01'    = @{
        #     DiskOverrides = @{
        #         'D:' = @{ Warning = 5; Critical = 3 }
        #     }
        # }
    }

    # Email settings
    Email = @{
        Enabled        = $false
        SmtpServer     = ''
        To             = @()
        CC             = @()
        From           = ''
        AttachErrorLog = $true
    }

    # Report settings
    Report = @{
        Enabled                = $true
        Format                 = 'HTML'
        ComparePreviousResults = $false
        DiskSpaceChangeThreshold = 20
    }

    # Plugin settings
    Plugins = @{
        AD       = @{ Enabled = $false }
        DFS      = @{ Enabled = $false }
        DHCP     = @{ Enabled = $false }
        Exchange = @{ Enabled = $false }
        NetApp   = @{ Enabled = $false }
        VMware   = @{ Enabled = $false }
        EOM      = @{ Enabled = $false }
    }

    # Retry settings for transient failures
    RetryAttempts     = 3
    RetryDelaySeconds = 5
}

# ServerHealthChecks v4.0

Windows Server daily health check system. Discovers servers from Active Directory or a static list, runs parallel checks via CIM sessions, generates an HTML report, and emails it.

## Requirements

- PowerShell 5.1+
- Windows OS with CIM/WMI remote access to target servers
- ActiveDirectory module (only if using AD-based server discovery)
- Pester 5+ (for running tests)

## Quick Start

```powershell
# 1. Import the module
Import-Module .\ServerHealthChecks

# 2. Generate a default config file
New-HealthCheckConfig -GenerateDefault -Path '.\HealthCheck.config.psd1'

# 3. Create a server list (one server per line)
@'
SERVER01
SERVER02
DC01
'@ | Out-File -FilePath '.\ServerList.txt' -Encoding UTF8

# 4. Edit the config file - use the GUI editor or edit manually
.\ServerHealthChecks\GUI-HealthCheckConfig.ps1
# Or edit directly: notepad .\HealthCheck.config.psd1

# 5. Run
$results = Invoke-HealthCheck -ConfigPath '.\HealthCheck.config.psd1'
```

The HTML report is saved to `.\Output\` and archived to `.\Archive\`.

## Configuration

All settings live in a single `.psd1` file. Generate the default with `New-HealthCheckConfig -GenerateDefault`. Use the GUI editor for a visual interface, or edit the file directly.

### GUI Configuration Editor

`GUI-HealthCheckConfig.ps1` is a WinForms application that provides a visual editor for the main config file, all plugin configs, server overrides, and credential management in a single tool.

```powershell
# Launch with default config
.\ServerHealthChecks\GUI-HealthCheckConfig.ps1

# Launch with a specific config file
.\ServerHealthChecks\GUI-HealthCheckConfig.ps1 -ConfigFile '.\myconfig.psd1'
```

The editor has 11 tabs:

| Tab | Contents |
|-----|----------|
| **General** | Core settings, server discovery, check toggles, check parameters, disk cleanup, Windows Update, retry settings |
| **Email & Report** | SMTP settings, report format, plugin enable/disable toggles |
| **Server Overrides** | Add/edit/remove/reorder per-server override entries with wildcard patterns |
| **Credentials** | Create encrypted credential files and manage existing files in `Store/` |
| **AD** through **VMware** | Per-plugin configuration (7 tabs, one per plugin) |

Features:
- File menu with Open/Save/Save As (Ctrl+O, Ctrl+S shortcuts)
- Dirty tracking with unsaved-changes prompt on close
- Saves PSD1 files in the same format as the default config template
- Validates saved config by re-importing the generated PSD1
- Override editor supports all 36 overrideable keys plus per-drive DiskOverrides

### General

| Setting | Default | Description |
|---------|---------|-------------|
| `ClientName` | `'CORP'` | Appears in report header and email subject |
| `ThrottleLimit` | `20` | Max concurrent server checks (runspace pool size) |
| `TimeoutSeconds` | `300` | Per-server timeout before aborting |
| `OutputDirectory` | `'.\Output'` | Where reports and JSON results are saved |
| `ArchiveDirectory` | `'.\Archive'` | Copy of each run's output |
| `LogDirectory` | `'.\Logs'` | Timestamped log files |

### Server Discovery

Two modes:

**Static List** (default) -- reads a text file, one server per line. Supports the legacy credential format `server,username,passwordfile`:

```powershell
Discovery = @{
    Method         = 'StaticList'
    ServerListPath = '.\ServerList.txt'
}
```

**Active Directory** -- queries OUs and/or security groups:

```powershell
Discovery = @{
    Method  = 'ActiveDirectory'
    Sources = @(
        @{ Type = 'OU'; Path = 'OU=Servers,DC=corp,DC=local' }
        @{ Type = 'Group'; Name = 'DailyChecks-Servers' }
    )
}
```

Servers are deduplicated and sorted by name before processing.

### Check Toggles

Enable or disable each check type:

```powershell
Checks = @{
    ServerDetails      = $true    # OS, uptime, time drift, pending updates, reboot pending
    DiskSpace          = $true    # Free space % with warning/critical thresholds
    EventLogs          = $true    # Error/warning events from Application, Security, System
    UnexpectedRestarts = $true    # Unexpected shutdown events
    StoppedServices    = $true    # Auto-start services that are stopped
    Antivirus          = $false   # AV client version and definition age
    StorageCraft       = $false   # StorageCraft backup status
    WindowsUpdates     = $false   # KB-level patch verification (WSUS, MECM, or WUA)
}
```

### Check Parameters

Fine-tune thresholds in the `Parameters` section:

```powershell
Parameters = @{
    DiskSpaceWarningPercent  = 15       # Warn when free space below this %
    DiskSpaceCriticalPercent = 10       # Critical when below this %
    DiskSpaceDecimalPlaces   = 2        # Decimal places in GB display

    EventLogs       = @('Application', 'Security', 'System')
    EventExcludeIds = @(1035, 44, 906)  # Event IDs to ignore

    ServiceExcludeNames = @('WbioSrvc', 'MapsBroker', 'RemoteRegistry')

    AntivirusVendor         = 'N/A'     # Vendor name for AV check
    AntivirusMinimumVersion = ''        # Minimum client version
    RestartServices         = $false    # Attempt to restart stopped services

    UpTimeThreshold         = ''        # Max uptime before warning
    TimeDifferenceThreshold = ''        # Max time drift (minutes)
    TimeSource              = ''        # Expected NTP source

    PreCommand  = ''                    # Run on each server before checks
    PostCommand = ''                    # Run on each server after checks

    PendingUpdatesThreshold = 1         # Pending updates before warning

    DiskCleanup = @{
        Enabled       = $false
        RetentionDays = 10
        RunDISM       = $false
    }

    WindowsUpdate = @{
        Source           = 'MECM'       # 'WSUS', 'MECM', or 'WUA'
        WsusServer       = ''           # WSUS server FQDN (WSUS mode only)
        WsusPort         = 8530
        WsusUseSsl       = $false
        RecentDays       = 30           # Show KBs installed in last N days
        FailedIsCritical = $true        # Failed updates = Critical (vs Warning)
        PendingThreshold = 0            # Pending count before Warning (0 = any)
    }
}
```

### Per-Server Overrides

Override any check toggle or threshold for specific servers. Supports wildcard patterns. Multiple matching patterns are applied in order, with later matches taking precedence. Per-drive disk thresholds merge additively across patterns.

```powershell
ServerOverrides = @{
    'SQL-PROD*' = @{
        DiskSpaceCriticalPercent = 5
    }
    'DC-*' = @{
        CheckAntivirus  = $true
        UpTimeThreshold = '30'
    }
    'FILE01' = @{
        DiskOverrides = @{
            'D:' = @{ Warning = 5; Critical = 3 }
        }
    }
}
```

### Email

```powershell
Email = @{
    Enabled        = $true
    SmtpServer     = 'smtp.corp.local'
    To             = @('sysadmin@corp.local')
    CC             = @()
    From           = 'healthchecks@corp.local'
    AttachErrorLog = $true
}
```

The email body includes a summary table with Normal/Warning/Critical server counts and attaches the HTML report.

### Report

```powershell
Report = @{
    Enabled                  = $true
    Format                   = 'HTML'
    ComparePreviousResults   = $false   # Show disk space changes since last run
    DiskSpaceChangeThreshold = 20       # % change to highlight
}
```

### Retry

Transient CIM session failures are retried automatically:

```powershell
RetryAttempts     = 3
RetryDelaySeconds = 5
```

## Health Statuses

Every check result is assigned one of these statuses:

| Status | Meaning |
|--------|---------|
| `Normal` | All values within acceptable thresholds |
| `Warning` | Approaching a threshold (e.g., disk space below warning %) |
| `Critical` | Threshold breached or server offline |
| `NoCheck` | Check was disabled or not applicable |
| `Error` | Check failed to run (timeout, access denied, etc.) |

The worst status across all checks determines the server's overall health.

## Plugins

Seven optional plugins extend the checks beyond individual servers. Each plugin has its own config file (`{Name}Plugin.config.psd1`) in its directory under `Plugins/`.

| Plugin | Purpose |
|--------|---------|
| **AD** | Domain replication, Netlogon, locked accounts, stale objects, group membership |
| **DFS** | DFS-R backlog, file share availability, latest file checks |
| **DHCP** | Scope utilisation, failover status, reservations |
| **EOM** | End-of-month reporting: disk space, VM stats, Exchange stats, folder sizes |
| **Exchange** | Database stats, DAG health, message queues, certificates |
| **NetApp** | Filer health, SnapMirror lag times |
| **VMware** | Host/datastore/VM status, snapshots, orphaned VMDKs |

Enable plugins in the main config:

```powershell
Plugins = @{
    AD     = @{ Enabled = $true }
    VMware = @{ Enabled = $true }
    # ...
}
```

Then configure each plugin by editing its config file in `Plugins/{Name}/{Name}Plugin.config.psd1`.

## Exported Functions

| Function | Description |
|----------|-------------|
| `Invoke-HealthCheck` | Main entry point. Runs discovery, parallel checks, plugins, report, and email. |
| `New-HealthCheckConfig` | Load a config from file, or generate a default config with `-GenerateDefault`. |
| `Get-HealthCheckReport` | Generate an HTML report from results. Called automatically by `Invoke-HealthCheck`, or use standalone to regenerate from saved JSON. |

### GUI Tool

| Script | Description |
|--------|-------------|
| `GUI-HealthCheckConfig.ps1` | WinForms config editor for the main PSD1 config, all plugin configs, server overrides, and credentials. |

### Standalone Report Regeneration

```powershell
# Regenerate a report from saved JSON results
Get-HealthCheckReport -ResultsPath '.\Output\HealthCheck_20260304.json' -ConfigPath '.\HealthCheck.config.psd1'
```

## Scheduling

Run via Windows Task Scheduler:

```
Program:   powershell.exe
Arguments: -NoProfile -ExecutionPolicy Bypass -Command "Import-Module '.\ServerHealthChecks'; Invoke-HealthCheck -ConfigPath '.\HealthCheck.config.psd1'"
```

## Output Files

Each run produces:

| File | Location | Description |
|------|----------|-------------|
| `HealthCheck_YYYYMMDD.json` | `Output/` and `Archive/` | Raw results (server + plugin data) |
| `YYYYMMDD-{ClientName}DailyChecks.html` | `Output/` and `Archive/` | HTML report |
| `HealthCheck_YYYYMMDD_HHmmss.log` | `Logs/` | Timestamped execution log |

## Running Tests

```powershell
# From the module root
Invoke-Pester -Path .\Tests\
```

## Module Structure

```
ServerHealthChecks/
├── Classes/                    # PowerShell 5 class definitions
│   ├── HealthStatus.ps1        #   Health status enum
│   ├── CheckResult.ps1         #   Individual check result
│   ├── ServerCheckResult.ps1   #   All checks for one server
│   ├── PluginResult.ps1        #   Plugin output container
│   ├── ServerTarget.ps1        #   Server with credentials and state
│   ├── HealthCheckConfig.ps1   #   Typed configuration object
│   └── PluginBase.ps1          #   Abstract base class for plugins
├── Config/
│   └── HealthCheck.config.psd1 # Default/template configuration
├── GUI-HealthCheckConfig.ps1   # WinForms configuration editor
├── Plugins/                    # Optional check plugins
│   ├── AD/                     #   Active Directory
│   ├── DFS/                    #   DFS Replication
│   ├── DHCP/                   #   DHCP scope monitoring
│   ├── EOM/                    #   End-of-month reporting
│   ├── Exchange/               #   Exchange Server
│   ├── NetApp/                 #   NetApp filers
│   └── VMware/                 #   VMware vSphere
├── Private/                    # Internal functions (not exported)
│   ├── ConvertTo-HtmlReport.ps1
│   ├── Get-AntivirusStatus.ps1
│   ├── Get-DiskSpace.ps1
│   ├── Get-EventLogEntries.ps1
│   ├── Get-ServerDetails.ps1
│   ├── Get-ServerDiscovery.ps1
│   ├── Get-StoppedServices.ps1
│   ├── Get-StoredCredential.ps1
│   ├── Get-UnexpectedRestarts.ps1
│   ├── Get-WindowsUpdateStatus.ps1
│   ├── Invoke-ServerChecks.ps1
│   ├── Invoke-WithRetry.ps1
│   ├── Merge-ServerOverrides.ps1
│   ├── Send-HealthCheckEmail.ps1
│   ├── Test-ServerConnectivity.ps1
│   └── Write-HealthCheckLog.ps1
├── Public/                     # Exported functions
│   ├── Get-HealthCheckReport.ps1
│   ├── Invoke-HealthCheck.ps1
│   └── New-HealthCheckConfig.ps1
├── Templates/
│   ├── Email.html              # Email body template
│   └── Report.html             # Full HTML report template
├── Tests/
│   └── Invoke-HealthCheck.Tests.ps1
├── Utilities/
│   └── ConvertFrom-LegacyConfig.ps1  # v3.2 XML to v4.0 PSD1 converter
├── ServerHealthChecks.psd1     # Module manifest
└── ServerHealthChecks.psm1     # Module loader
```

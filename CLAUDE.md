# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Windows Server daily health check system (v3.2) written in PowerShell. Runs checks against a list of Windows servers via WMI, collects results into XML, generates HTML reports, and emails them. Authors: Tim Silby, Andy Teh.

Requires PowerShell 5.1+ and runs on Windows with CIM/WMI remote access to target servers. (v4.0 upgraded from v2+ to 5.1 for class support, CIM cmdlets, and Import-PowerShellDataFile.)

## Execution Flow

1. **`Get-DailyChecksData.ps1`** is the main entry point (run manually or via scheduled task)
2. Reads `DailyChecksConfig.xml` for all settings
3. Gets server list from a text file or auto-generates from Active Directory
4. For each server: pings, then runs enabled checks (disk space, event logs, unexpected restarts, stopped services, antivirus, StorageCraft backups, server details/uptime/time/updates)
5. Results written to XML using a template-cloning pattern (clone empty XML node, populate fields, append to document)
6. After server checks, enabled **plugins** run in sequence
7. **`Get-DailyChecksHtmlReport.ps1`** is called to transform XML results into an HTML report and email it

## Architecture

### Core Scripts (root)

| Script | Purpose |
|--------|---------|
| `Get-DailyChecksData.ps1` | Main data collection - iterates servers, runs checks, outputs XML |
| `Get-DailyChecksHtmlReport.ps1` | Transforms XML results into HTML report, sends email. Called by the data script, not standalone. |
| `GUI-DailyChecksConfig.ps1` | WinForms GUI for editing `DailyChecksConfig.xml` (v3.2 legacy) |
| `GUI-CreatePassword.ps1` | WinForms GUI to create encrypted credential files in `Store/` directory (v3.2 legacy) |
| `GUI-CopySettings.ps1` | WinForms GUI to migrate settings between config file versions (v3.2 legacy) |

### v4.0 GUI Tool (`ServerHealthChecks/GUI-HealthCheckConfig.ps1`)

Single WinForms GUI that consolidates all config editing for the v4.0 PSD1 config format. Replaces the three v3.2 GUI tools above. Includes 11 tabs: General, Email & Report, Server Overrides, Credentials, and one tab per plugin (AD, DFS, DHCP, EOM, Exchange, NetApp, VMware). Edits the main `HealthCheck.config.psd1` and all `{Name}Plugin.config.psd1` files. Saves PSD1 using template-based line generation (same pattern as `ConvertFrom-LegacyConfig.ps1`).

### Plugin System (`Plugins/`)

Seven plugins, each in its own directory: **AD**, **DFS**, **DHCP**, **EOM** (End of Month), **Exchange**, **NetApp**, **VMware**.

Each plugin follows the same convention:
- `{Name}Config.xml` - plugin-specific configuration
- `Get-{Name}ChecksData.ps1` - data collection script
- `Get-{Name}ChecksHtmlReport.ps1` - HTML report generation
- `Templates/` - XML and HTML templates
- Optional `.txt` files for server/item lists

Plugins are enabled/disabled in `DailyChecksConfig.xml` under `<Plugins>`. The main script invokes enabled plugins via: `&"$scriptDirectory\Plugins\$($plugin.Name)\Get-$($plugin.Name)ChecksData.ps1"`

### Configuration (`DailyChecksConfig.xml`)

XML-based config with these sections:
- **ClientDetails** - client name, logo, report file settings
- **ScriptParameters** - output/archive dirs, server list path, plugin enable/disable
- **GlobalChecks** - toggle each check type on/off (disk space, event logs, restarts, services, antivirus, StorageCraft)
- **CheckParameters** - thresholds (disk space warning/critical %), event log filters, uptime/time thresholds, pre/post commands, disk cleanup settings
- **GlobalFilters** - excluded event IDs and service names
- **ServerCheckExceptions** - per-server overrides for any global check or threshold
- **Report** - report format, checkbox defaults, previous results comparison
- **Email** - SMTP server, to/from/cc addresses, attach error log toggle

### Key Patterns

- **Health statuses**: `Normal`, `Warning`, `Critical`, `NoCheck`
- **XML template cloning**: empty nodes in XML templates are cloned, populated, and appended (e.g., `(@($resultsData.Results.Server)[0]).Clone()`)
- **Credential handling**: passwords encrypted via `ConvertTo-SecureString` and stored in `Store/*.txt` files. Server list entries can include credentials as `servername,username,passwordfile`
- **Server-specific overrides**: `ServerCheckExceptions` section allows per-server check toggles, custom thresholds, and filter overrides. The main loop saves global settings, applies overrides, then restores originals after each server.
- **Transcript logging**: HTML-formatted collapsible panels using Bootstrap, written to `Transcript.html`

## Running

```powershell
# Run with default config
.\Get-DailyChecksData.ps1

# Run with alternate config file
.\Get-DailyChecksData.ps1 -configFile "path\to\config.xml"

# Run with encoding parameter
.\Get-DailyChecksData.ps1 -encoding UTF8
```

Output goes to the directory specified in config (default: `.\Output\`), archived to `.\Archive\`.

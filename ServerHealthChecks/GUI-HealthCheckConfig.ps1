<#
.SYNOPSIS
    GUI configuration editor for ServerHealthChecks v4.0
.DESCRIPTION
    WinForms GUI that consolidates all configuration editing into one tool.
    Edits HealthCheck.config.psd1 and all plugin config files.
.PARAMETER ConfigFile
    Path to the main PSD1 config file. Defaults to Config\HealthCheck.config.psd1
.EXAMPLE
    .\GUI-HealthCheckConfig.ps1
    .\GUI-HealthCheckConfig.ps1 -ConfigFile '.\myconfig.psd1'
#>
param(
    [string]$ConfigFile
)

#region Initialization
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:moduleRoot = Split-Path $PSScriptRoot -Parent
if (-not $script:moduleRoot -or $script:moduleRoot -eq (Split-Path $PSScriptRoot)) {
    $script:moduleRoot = $PSScriptRoot
}
$script:configDir = Join-Path $PSScriptRoot 'Config'
$script:pluginDir = Join-Path $PSScriptRoot 'Plugins'
$script:storeDir  = Join-Path (Split-Path $PSScriptRoot) 'Store'

if (-not $ConfigFile) {
    $ConfigFile = Join-Path $script:configDir 'HealthCheck.config.psd1'
}

$script:currentConfigPath = $ConfigFile
$script:configHash = @{}
$script:isDirty = $false
$script:pluginControls = @{}
$script:pluginConfigs = @{}
$script:overridesList = [System.Collections.ArrayList]::new()
#endregion

#region Plugin Definitions
$script:pluginDefinitions = [ordered]@{
    AD = @{
        ConfigFile = 'ADPlugin.config.psd1'
        Controls   = @(
            @{ Key = 'CheckDomainInformation';   Type = 'Bool';    Label = 'Check Domain Information' }
            @{ Key = 'CheckReplication';          Type = 'Bool';    Label = 'Check Replication' }
            @{ Key = 'CheckNetlogon';             Type = 'Bool';    Label = 'Check Netlogon' }
            @{ Key = 'CheckLockedAccounts';       Type = 'Bool';    Label = 'Check Locked Accounts' }
            @{ Key = 'CheckGroups';               Type = 'Bool';    Label = 'Check Groups' }
            @{ Key = 'CheckStaleObjects';         Type = 'Bool';    Label = 'Check Stale Objects' }
            @{ Key = 'CheckPasswordNeverExpire';  Type = 'Bool';    Label = 'Check Password Never Expire' }
            @{ Key = 'StaleObjectsAge';           Type = 'Int';     Label = 'Stale Objects Age (days)'; Min = 1; Max = 9999 }
            @{ Key = 'ReplicationErrorsCritical';  Type = 'Int';    Label = 'Replication Errors Critical'; Min = 1; Max = 999 }
            @{ Key = 'ReplicationDeltaCritical';   Type = 'Int';    Label = 'Replication Delta Critical (min)'; Min = 1; Max = 9999 }
            @{ Key = 'UnlockAccounts';            Type = 'Bool';    Label = 'Unlock Accounts' }
            @{ Key = 'GroupListPath';             Type = 'String';  Label = 'Group List Path' }
        )
    }
    DFS = @{
        ConfigFile = 'DFSPlugin.config.psd1'
        Controls   = @(
            @{ Key = 'CheckDFSR';               Type = 'Bool';    Label = 'Check DFSR' }
            @{ Key = 'CheckFileShares';          Type = 'Bool';    Label = 'Check File Shares' }
            @{ Key = 'CheckLatestFile';          Type = 'Bool';    Label = 'Check Latest File' }
            @{ Key = 'DFSListPath';             Type = 'String';  Label = 'DFS List Path' }
            @{ Key = 'FileShareListPath';       Type = 'String';  Label = 'File Share List Path' }
            @{ Key = 'LatestFileListPath';      Type = 'String';  Label = 'Latest File List Path' }
            @{ Key = 'BacklogDirection';        Type = 'Combo';   Label = 'Backlog Direction'; Items = @('Incoming', 'Outgoing') }
            @{ Key = 'BacklogWarning';          Type = 'Int';     Label = 'Backlog Warning'; Min = 0; Max = 99999 }
            @{ Key = 'BacklogCritical';         Type = 'Int';     Label = 'Backlog Critical'; Min = 0; Max = 99999 }
            @{ Key = 'SkipDisabledConnections'; Type = 'Bool';    Label = 'Skip Disabled Connections' }
            @{ Key = 'ExcludeReplicationGroups'; Type = 'Array';  Label = 'Exclude Replication Groups' }
        )
    }
    DHCP = @{
        ConfigFile = 'DHCPPlugin.config.psd1'
        Controls   = @(
            @{ Key = 'CheckFailOver';                    Type = 'Bool';  Label = 'Check Failover' }
            @{ Key = 'CheckReservations';                Type = 'Bool';  Label = 'Check Reservations' }
            @{ Key = 'PercentageInUseWarningThreshold';  Type = 'Int';   Label = 'Warning Threshold (%)'; Min = 0; Max = 100 }
            @{ Key = 'PercentageInUseCriticalThreshold'; Type = 'Int';   Label = 'Critical Threshold (%)'; Min = 0; Max = 100 }
            @{ Key = 'ExcludeServers';                   Type = 'Array'; Label = 'Exclude Servers' }
            @{ Key = 'ExcludeScopes';                    Type = 'Array'; Label = 'Exclude Scopes' }
        )
    }
    EOM = @{
        ConfigFile = 'EOMPlugin.config.psd1'
        Controls   = @(
            @{ Key = 'GetDiskSpace';          Type = 'Bool';    Label = 'Get Disk Space' }
            @{ Key = 'BuildSpreadSheet';      Type = 'Bool';    Label = 'Build Spreadsheet' }
            @{ Key = 'GetVMwareStats';        Type = 'Bool';    Label = 'Get VMware Stats' }
            @{ Key = 'GetExchangeStats';      Type = 'Bool';    Label = 'Get Exchange Stats' }
            @{ Key = 'GetTopFolderSizes';     Type = 'Bool';    Label = 'Get Top Folder Sizes' }
            @{ Key = 'ForceRun';              Type = 'Bool';    Label = 'Force Run (ignore date)' }
            @{ Key = 'ReportFormat';          Type = 'Combo';   Label = 'Report Format'; Items = @('XLSX', 'CSV') }
            @{ Key = 'TopFolderMinimumSizeGB'; Type = 'Int';    Label = 'Top Folder Min Size (GB)'; Min = 0; Max = 9999 }
            @{ Key = 'FolderListPath';        Type = 'String';  Label = 'Folder List Path' }
        )
    }
    Exchange = @{
        ConfigFile = 'ExchangePlugin.config.psd1'
        Controls   = @(
            @{ Key = 'CheckDatabaseStats';    Type = 'Bool';    Label = 'Check Database Stats' }
            @{ Key = 'CheckDatabaseTopUsers'; Type = 'Bool';    Label = 'Check Database Top Users' }
            @{ Key = 'CheckDAGHealth';        Type = 'Bool';    Label = 'Check DAG Health' }
            @{ Key = 'CheckMessageQueues';    Type = 'Bool';    Label = 'Check Message Queues' }
            @{ Key = 'CheckCertificates';     Type = 'Bool';    Label = 'Check Certificates' }
            @{ Key = 'ConnectionUri';         Type = 'String';  Label = 'Connection URI' }
            @{ Key = 'TopUsersCount';         Type = 'Int';     Label = 'Top Users Count'; Min = 1; Max = 100 }
            @{ Key = 'QueueThreshold';        Type = 'Int';     Label = 'Queue Threshold'; Min = 0; Max = 9999 }
        )
    }
    NetApp = @{
        ConfigFile = 'NetAppPlugin.config.psd1'
        Controls   = @(
            @{ Key = 'NetAppListPath';         Type = 'String';  Label = 'NetApp List Path' }
            @{ Key = 'Account';                Type = 'String';  Label = 'Account' }
            @{ Key = 'PasswordFile';           Type = 'String';  Label = 'Password File' }
            @{ Key = 'CheckSnapMirrors';       Type = 'Bool';    Label = 'Check SnapMirrors' }
            @{ Key = 'LagTimeWarningSeconds';  Type = 'Int';     Label = 'Lag Time Warning (sec)'; Min = 0; Max = 999999 }
            @{ Key = 'LagTimeCriticalSeconds'; Type = 'Int';     Label = 'Lag Time Critical (sec)'; Min = 0; Max = 999999 }
        )
    }
    VMware = @{
        ConfigFile = 'VMwarePlugin.config.psd1'
        Controls   = @(
            @{ Key = 'VMwareListPath';              Type = 'String';  Label = 'VMware List Path' }
            @{ Key = 'CheckHosts';                  Type = 'Bool';    Label = 'Check Hosts' }
            @{ Key = 'CheckDatastores';             Type = 'Bool';    Label = 'Check Datastores' }
            @{ Key = 'CheckOrphanedVMDKs';          Type = 'Bool';    Label = 'Check Orphaned VMDKs' }
            @{ Key = 'CheckVMs';                    Type = 'Bool';    Label = 'Check VMs' }
            @{ Key = 'SnapshotCriticalDays';        Type = 'Int';     Label = 'Snapshot Critical (days)'; Min = 1; Max = 365 }
            @{ Key = 'ProvisionedSpaceWarningPct';  Type = 'Int';     Label = 'Provisioned Warning (%)'; Min = 0; Max = 100 }
            @{ Key = 'ProvisionedSpaceCriticalPct'; Type = 'Int';     Label = 'Provisioned Critical (%)'; Min = 0; Max = 100 }
            @{ Key = 'OrphanedVMDKTimeoutMinutes';  Type = 'Int';     Label = 'Orphaned VMDK Timeout (min)'; Min = 1; Max = 120 }
            @{ Key = 'ExcludeHosts';                Type = 'Array';   Label = 'Exclude Hosts' }
            @{ Key = 'ExcludeDatastores';           Type = 'Array';   Label = 'Exclude Datastores' }
            @{ Key = 'ExcludeVMDKs';                Type = 'Array';   Label = 'Exclude VMDKs' }
            @{ Key = 'ExcludeVMs';                  Type = 'Array';   Label = 'Exclude VMs' }
        )
    }
}
#endregion

#region Helper Functions
function Get-ConfigValue {
    param([hashtable]$Hash, [string[]]$Path, $Default = '')
    $current = $Hash
    foreach ($key in $Path) {
        if ($current -is [hashtable] -and $current.ContainsKey($key)) {
            $current = $current[$key]
        }
        else { return $Default }
    }
    return $current
}

function Format-Psd1Bool([bool]$Value) {
    if ($Value) { return '$true' } else { return '$false' }
}

function Format-Psd1StringArray([string[]]$Values, [string]$Indent = '        ') {
    if (-not $Values -or $Values.Count -eq 0) { return '@()' }
    $quoted = $Values | ForEach-Object { "'$_'" }
    $joined = $quoted -join ', '
    if ($joined.Length -gt 80) {
        $lines = "@(`n"
        foreach ($v in $quoted) { $lines += "$Indent    $v`n" }
        $lines += "$Indent)"
        return $lines
    }
    return "@($joined)"
}

function Format-Psd1IntArray([int[]]$Values) {
    if (-not $Values -or $Values.Count -eq 0) { return '@()' }
    $joined = $Values -join ', '
    if ($joined.Length -gt 80) {
        $lines = "@(`n"
        $chunk = ''
        foreach ($v in $Values) {
            if ($chunk) { $chunk += ', ' }
            $chunk += $v
            if ($chunk.Length -gt 60) {
                $lines += "            $chunk,`n"
                $chunk = ''
            }
        }
        if ($chunk) { $lines += "            $chunk`n" }
        $lines += "        )"
        return $lines
    }
    return "@($joined)"
}

function Show-OpenFileDialog {
    param([string]$InitialDirectory, [string]$Filter = 'PSD1 files (*.psd1)|*.psd1|All files (*.*)|*.*')
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = $Filter
    if ($InitialDirectory -and (Test-Path $InitialDirectory)) {
        $dlg.InitialDirectory = $InitialDirectory
    }
    if ($dlg.ShowDialog() -eq 'OK') { return $dlg.FileName }
    return $null
}

function Show-SaveFileDialog {
    param([string]$InitialDirectory, [string]$Filter = 'PSD1 files (*.psd1)|*.psd1|All files (*.*)|*.*')
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = $Filter
    if ($InitialDirectory -and (Test-Path $InitialDirectory)) {
        $dlg.InitialDirectory = $InitialDirectory
    }
    if ($dlg.ShowDialog() -eq 'OK') { return $dlg.FileName }
    return $null
}

function Show-FolderDialog {
    param([string]$Description = 'Select folder')
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $Description
    if ($dlg.ShowDialog() -eq 'OK') { return $dlg.SelectedPath }
    return $null
}

function Set-Dirty {
    $script:isDirty = $true
    Update-StatusBar
}

function Update-StatusBar {
    $dirtyMark = if ($script:isDirty) { ' *' } else { '' }
    $script:statusLabel.Text = "$($script:currentConfigPath)$dirtyMark"
}

function New-LabeledControl {
    param(
        [System.Windows.Forms.Control]$Parent,
        [string]$LabelText,
        [int]$X, [int]$Y,
        [int]$LabelWidth = 170,
        [string]$ControlType = 'TextBox',
        [int]$ControlWidth = 250,
        [hashtable]$Props = @{}
    )
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = [System.Drawing.Point]::new($X, ($Y + 3))
    $lbl.Size = [System.Drawing.Size]::new($LabelWidth, 20)
    $lbl.Text = $LabelText
    $Parent.Controls.Add($lbl)

    $ctrl = New-Object "System.Windows.Forms.$ControlType"
    $ctrl.Location = [System.Drawing.Point]::new(($X + $LabelWidth), $Y)
    if ($ControlType -eq 'CheckBox') {
        $ctrl.Size = [System.Drawing.Size]::new(20, 20)
        $ctrl.Add_CheckedChanged({ Set-Dirty })
    }
    elseif ($ControlType -eq 'NumericUpDown') {
        $ctrl.Size = [System.Drawing.Size]::new(80, 23)
        if ($Props.ContainsKey('Min')) { $ctrl.Minimum = $Props.Min }
        if ($Props.ContainsKey('Max')) { $ctrl.Maximum = $Props.Max }
        if ($Props.ContainsKey('Value')) { $ctrl.Value = $Props.Value }
        $ctrl.Add_ValueChanged({ Set-Dirty })
    }
    elseif ($ControlType -eq 'ComboBox') {
        $ctrl.Size = [System.Drawing.Size]::new($ControlWidth, 23)
        $ctrl.DropDownStyle = 'DropDownList'
        if ($Props.ContainsKey('Items')) {
            foreach ($item in $Props.Items) { [void]$ctrl.Items.Add($item) }
        }
        $ctrl.Add_SelectedIndexChanged({ Set-Dirty })
    }
    else {
        $ctrl.Size = [System.Drawing.Size]::new($ControlWidth, 23)
        $ctrl.Add_TextChanged({ Set-Dirty })
    }
    $Parent.Controls.Add($ctrl)
    return $ctrl
}
#endregion

#region Load/Save Functions
function Load-Config {
    param([string]$Path)
    if (-not (Test-Path $Path)) {
        [System.Windows.Forms.MessageBox]::Show("Config file not found:`n$Path", 'Error', 'OK', 'Error')
        return $false
    }
    try {
        $script:configHash = Import-PowerShellDataFile -Path $Path
        $script:currentConfigPath = $Path
        $script:isDirty = $false
        return $true
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Error loading config:`n$($_.Exception.Message)", 'Error', 'OK', 'Error')
        return $false
    }
}

function Populate-Controls {
    $h = $script:configHash

    # Core settings
    $script:txtClientName.Text     = Get-ConfigValue $h @('ClientName') ''
    $script:nudThrottleLimit.Value = [Math]::Max(1, [Math]::Min(100, [int](Get-ConfigValue $h @('ThrottleLimit') 20)))
    $script:nudTimeout.Value       = [Math]::Max(30, [Math]::Min(3600, [int](Get-ConfigValue $h @('TimeoutSeconds') 300)))
    $script:txtOutputDir.Text      = Get-ConfigValue $h @('OutputDirectory') '.\Output'
    $script:txtArchiveDir.Text     = Get-ConfigValue $h @('ArchiveDirectory') '.\Archive'
    $script:txtLogDir.Text         = Get-ConfigValue $h @('LogDirectory') '.\Logs'

    # Discovery
    $method = Get-ConfigValue $h @('Discovery', 'Method') 'StaticList'
    $script:cboDiscovery.SelectedItem = $method
    $script:txtServerList.Text = Get-ConfigValue $h @('Discovery', 'ServerListPath') ''
    $script:dgvSources.Rows.Clear()
    $sources = Get-ConfigValue $h @('Discovery', 'Sources') @()
    foreach ($src in $sources) {
        if ($src -is [hashtable]) {
            $type = if ($src.ContainsKey('Type')) { $src.Type } else { 'OU' }
            $path = if ($src.ContainsKey('Path')) { $src.Path } elseif ($src.ContainsKey('Name')) { $src.Name } else { '' }
            [void]$script:dgvSources.Rows.Add($type, $path)
        }
    }
    Update-DiscoveryVisibility

    # Check toggles
    $checks = Get-ConfigValue $h @('Checks') @{}
    $script:chkServerDetails.Checked      = [bool](Get-ConfigValue $checks @('ServerDetails') $true)
    $script:chkDiskSpace.Checked           = [bool](Get-ConfigValue $checks @('DiskSpace') $true)
    $script:chkEventLogs.Checked           = [bool](Get-ConfigValue $checks @('EventLogs') $true)
    $script:chkUnexpectedRestarts.Checked  = [bool](Get-ConfigValue $checks @('UnexpectedRestarts') $true)
    $script:chkStoppedServices.Checked     = [bool](Get-ConfigValue $checks @('StoppedServices') $true)
    $script:chkAntivirus.Checked           = [bool](Get-ConfigValue $checks @('Antivirus') $false)
    $script:chkStorageCraft.Checked        = [bool](Get-ConfigValue $checks @('StorageCraft') $false)
    $script:chkWindowsUpdates.Checked      = [bool](Get-ConfigValue $checks @('WindowsUpdates') $false)

    # Parameters
    $p = Get-ConfigValue $h @('Parameters') @{}
    $script:nudDiskWarn.Value    = [Math]::Max(0, [Math]::Min(100, [int](Get-ConfigValue $p @('DiskSpaceWarningPercent') 15)))
    $script:nudDiskCrit.Value    = [Math]::Max(0, [Math]::Min(100, [int](Get-ConfigValue $p @('DiskSpaceCriticalPercent') 10)))
    $script:nudDiskDecimal.Value = [Math]::Max(0, [Math]::Min(5, [int](Get-ConfigValue $p @('DiskSpaceDecimalPlaces') 2)))
    $script:txtEventLogs.Text          = ((Get-ConfigValue $p @('EventLogs') @('Application','Security','System')) -join ', ')
    $script:txtEventExcludeIds.Text    = ((Get-ConfigValue $p @('EventExcludeIds') @()) -join ', ')
    $script:txtServiceExcludes.Text    = ((Get-ConfigValue $p @('ServiceExcludeNames') @()) -join ', ')
    $avVendor = Get-ConfigValue $p @('AntivirusVendor') 'N/A'
    $idx = $script:cboAvVendor.Items.IndexOf($avVendor)
    $script:cboAvVendor.SelectedIndex = if ($idx -ge 0) { $idx } else { 0 }
    $script:txtAvVersion.Text          = Get-ConfigValue $p @('AntivirusMinimumVersion') ''
    $script:chkRestartServices.Checked = [bool](Get-ConfigValue $p @('RestartServices') $false)
    $script:txtEvents.Text             = Get-ConfigValue $p @('Events') ''
    $script:txtEventThreshold.Text     = Get-ConfigValue $p @('EventThreshold') ''
    $script:txtUptimeThreshold.Text    = Get-ConfigValue $p @('UpTimeThreshold') ''
    $script:txtTimeDiffThreshold.Text  = Get-ConfigValue $p @('TimeDifferenceThreshold') ''
    $script:txtTimeSource.Text         = Get-ConfigValue $p @('TimeSource') ''
    $script:txtPreCommand.Text         = Get-ConfigValue $p @('PreCommand') ''
    $script:txtPostCommand.Text        = Get-ConfigValue $p @('PostCommand') ''
    $script:nudPendingUpdates.Value    = [Math]::Max(0, [Math]::Min(999, [int](Get-ConfigValue $p @('PendingUpdatesThreshold') 1)))

    # Disk Cleanup
    $dc = Get-ConfigValue $p @('DiskCleanup') @{}
    $script:chkDcEnabled.Checked    = [bool](Get-ConfigValue $dc @('Enabled') $false)
    $script:nudDcRetention.Value    = [Math]::Max(1, [Math]::Min(365, [int](Get-ConfigValue $dc @('RetentionDays') 10)))
    $script:chkDcDism.Checked       = [bool](Get-ConfigValue $dc @('RunDISM') $false)

    # Windows Update
    $wu = Get-ConfigValue $p @('WindowsUpdate') @{}
    $wuSource = Get-ConfigValue $wu @('Source') 'MECM'
    $wuIdx = $script:cboWuSource.Items.IndexOf($wuSource)
    $script:cboWuSource.SelectedIndex = if ($wuIdx -ge 0) { $wuIdx } else { 0 }
    $script:txtWsusServer.Text    = Get-ConfigValue $wu @('WsusServer') ''
    $script:nudWsusPort.Value     = [Math]::Max(1, [Math]::Min(65535, [int](Get-ConfigValue $wu @('WsusPort') 8530)))
    $script:chkWsusSsl.Checked    = [bool](Get-ConfigValue $wu @('WsusUseSsl') $false)
    $script:nudWuRecent.Value     = [Math]::Max(1, [Math]::Min(365, [int](Get-ConfigValue $wu @('RecentDays') 30)))
    $script:chkWuFailedCrit.Checked = [bool](Get-ConfigValue $wu @('FailedIsCritical') $true)
    $script:nudWuPending.Value    = [Math]::Max(0, [Math]::Min(999, [int](Get-ConfigValue $wu @('PendingThreshold') 0)))

    # Retry
    $script:nudRetryAttempts.Value = [Math]::Max(0, [Math]::Min(10, [int](Get-ConfigValue $h @('RetryAttempts') 3)))
    $script:nudRetryDelay.Value   = [Math]::Max(0, [Math]::Min(300, [int](Get-ConfigValue $h @('RetryDelaySeconds') 5)))

    # Email
    $em = Get-ConfigValue $h @('Email') @{}
    $script:chkEmailEnabled.Checked = [bool](Get-ConfigValue $em @('Enabled') $false)
    $script:txtSmtpServer.Text      = Get-ConfigValue $em @('SmtpServer') ''
    $script:txtEmailTo.Text         = ((Get-ConfigValue $em @('To') @()) -join ', ')
    $script:txtEmailCC.Text         = ((Get-ConfigValue $em @('CC') @()) -join ', ')
    $script:txtEmailFrom.Text       = Get-ConfigValue $em @('From') ''
    $script:chkAttachLog.Checked    = [bool](Get-ConfigValue $em @('AttachErrorLog') $true)

    # Report
    $rpt = Get-ConfigValue $h @('Report') @{}
    $script:chkReportEnabled.Checked  = [bool](Get-ConfigValue $rpt @('Enabled') $true)
    $rptFmt = Get-ConfigValue $rpt @('Format') 'HTML'
    $rptIdx = $script:cboReportFormat.Items.IndexOf($rptFmt)
    $script:cboReportFormat.SelectedIndex = if ($rptIdx -ge 0) { $rptIdx } else { 0 }
    $script:chkComparePrev.Checked    = [bool](Get-ConfigValue $rpt @('ComparePreviousResults') $false)
    $script:nudDsChange.Value         = [Math]::Max(0, [Math]::Min(100, [int](Get-ConfigValue $rpt @('DiskSpaceChangeThreshold') 20)))

    # Plugin enables
    $plugins = Get-ConfigValue $h @('Plugins') @{}
    foreach ($pName in @('AD','DFS','DHCP','Exchange','NetApp','VMware','EOM')) {
        $enabled = [bool](Get-ConfigValue (Get-ConfigValue $plugins @($pName) @{}) @('Enabled') $false)
        $script:pluginEnableChecks[$pName].Checked = $enabled
    }

    # Server overrides
    $script:overridesList.Clear()
    $overrides = Get-ConfigValue $h @('ServerOverrides') @{}
    foreach ($pattern in $overrides.Keys) {
        [void]$script:overridesList.Add(@{
            Pattern  = $pattern
            Settings = $overrides[$pattern]
        })
    }
    Refresh-OverridesGrid

    $script:isDirty = $false
    Update-StatusBar
}

function Build-Psd1Content {
    $lines = [System.Collections.ArrayList]::new()
    [void]$lines.Add('@{')
    [void]$lines.Add("    ClientName      = '$($script:txtClientName.Text)'")
    [void]$lines.Add("    ThrottleLimit   = $([int]$script:nudThrottleLimit.Value)")
    [void]$lines.Add("    TimeoutSeconds  = $([int]$script:nudTimeout.Value)")
    [void]$lines.Add('')
    [void]$lines.Add("    OutputDirectory  = '$($script:txtOutputDir.Text)'")
    [void]$lines.Add("    ArchiveDirectory = '$($script:txtArchiveDir.Text)'")
    [void]$lines.Add("    LogDirectory     = '$($script:txtLogDir.Text)'")
    [void]$lines.Add('')

    # Discovery
    [void]$lines.Add('    Discovery = @{')
    $method = $script:cboDiscovery.SelectedItem
    [void]$lines.Add("        Method = '$method'")
    if ($method -eq 'StaticList') {
        [void]$lines.Add("        ServerListPath = '$($script:txtServerList.Text)'")
    }
    else {
        [void]$lines.Add('        Sources = @(')
        foreach ($row in $script:dgvSources.Rows) {
            if (-not $row.IsNewRow -and $row.Cells[1].Value) {
                $srcType = $row.Cells[0].Value
                if ($srcType -eq 'Group') {
                    [void]$lines.Add("            @{ Type = 'Group'; Name = '$($row.Cells[1].Value)' }")
                }
                else {
                    [void]$lines.Add("            @{ Type = 'OU'; Path = '$($row.Cells[1].Value)' }")
                }
            }
        }
        [void]$lines.Add('        )')
    }
    [void]$lines.Add('    }')
    [void]$lines.Add('')

    # Checks
    [void]$lines.Add('    Checks = @{')
    [void]$lines.Add("        ServerDetails      = $(Format-Psd1Bool $script:chkServerDetails.Checked)")
    [void]$lines.Add("        DiskSpace          = $(Format-Psd1Bool $script:chkDiskSpace.Checked)")
    [void]$lines.Add("        EventLogs          = $(Format-Psd1Bool $script:chkEventLogs.Checked)")
    [void]$lines.Add("        UnexpectedRestarts = $(Format-Psd1Bool $script:chkUnexpectedRestarts.Checked)")
    [void]$lines.Add("        StoppedServices    = $(Format-Psd1Bool $script:chkStoppedServices.Checked)")
    [void]$lines.Add("        Antivirus          = $(Format-Psd1Bool $script:chkAntivirus.Checked)")
    [void]$lines.Add("        StorageCraft       = $(Format-Psd1Bool $script:chkStorageCraft.Checked)")
    [void]$lines.Add("        WindowsUpdates     = $(Format-Psd1Bool $script:chkWindowsUpdates.Checked)")
    [void]$lines.Add('    }')
    [void]$lines.Add('')

    # Parameters
    [void]$lines.Add('    Parameters = @{')
    [void]$lines.Add("        DiskSpaceWarningPercent  = $([int]$script:nudDiskWarn.Value)")
    [void]$lines.Add("        DiskSpaceCriticalPercent = $([int]$script:nudDiskCrit.Value)")
    [void]$lines.Add("        DiskSpaceDecimalPlaces   = $([int]$script:nudDiskDecimal.Value)")

    # EventLogs array
    $eventLogArr = ($script:txtEventLogs.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    [void]$lines.Add("        EventLogs       = $(Format-Psd1StringArray $eventLogArr)")

    # EventExcludeIds array
    $excludeIds = ($script:txtEventExcludeIds.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    $intIds = @()
    foreach ($id in $excludeIds) {
        $parsed = 0
        if ([int]::TryParse($id, [ref]$parsed)) { $intIds += $parsed }
    }
    [void]$lines.Add("        EventExcludeIds = $(Format-Psd1IntArray $intIds)")

    # ServiceExcludeNames
    $svcExcludes = ($script:txtServiceExcludes.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    [void]$lines.Add("        ServiceExcludeNames = $(Format-Psd1StringArray $svcExcludes)")

    [void]$lines.Add('')
    [void]$lines.Add("        AntivirusVendor         = '$($script:cboAvVendor.SelectedItem)'")
    [void]$lines.Add("        AntivirusMinimumVersion = '$($script:txtAvVersion.Text)'")
    [void]$lines.Add("        RestartServices         = $(Format-Psd1Bool $script:chkRestartServices.Checked)")
    [void]$lines.Add("        Events                  = '$($script:txtEvents.Text)'")
    [void]$lines.Add("        EventThreshold          = '$($script:txtEventThreshold.Text)'")
    [void]$lines.Add("        UpTimeThreshold         = '$($script:txtUptimeThreshold.Text)'")
    [void]$lines.Add("        TimeDifferenceThreshold = '$($script:txtTimeDiffThreshold.Text)'")
    [void]$lines.Add("        TimeSource              = '$($script:txtTimeSource.Text)'")
    [void]$lines.Add("        PreCommand              = '$($script:txtPreCommand.Text)'")
    [void]$lines.Add("        PostCommand             = '$($script:txtPostCommand.Text)'")
    [void]$lines.Add("        PendingUpdatesThreshold = $([int]$script:nudPendingUpdates.Value)")
    [void]$lines.Add('')

    # DiskCleanup
    [void]$lines.Add('        DiskCleanup = @{')
    [void]$lines.Add("            Enabled       = $(Format-Psd1Bool $script:chkDcEnabled.Checked)")
    [void]$lines.Add("            RetentionDays = $([int]$script:nudDcRetention.Value)")
    [void]$lines.Add("            RunDISM       = $(Format-Psd1Bool $script:chkDcDism.Checked)")
    [void]$lines.Add('        }')
    [void]$lines.Add('')

    # WindowsUpdate
    [void]$lines.Add('        WindowsUpdate = @{')
    [void]$lines.Add("            Source           = '$($script:cboWuSource.SelectedItem)'")
    [void]$lines.Add("            WsusServer       = '$($script:txtWsusServer.Text)'")
    [void]$lines.Add("            WsusPort         = $([int]$script:nudWsusPort.Value)")
    [void]$lines.Add("            WsusUseSsl       = $(Format-Psd1Bool $script:chkWsusSsl.Checked)")
    [void]$lines.Add("            RecentDays       = $([int]$script:nudWuRecent.Value)")
    [void]$lines.Add("            FailedIsCritical = $(Format-Psd1Bool $script:chkWuFailedCrit.Checked)")
    [void]$lines.Add("            PendingThreshold = $([int]$script:nudWuPending.Value)")
    [void]$lines.Add('        }')
    [void]$lines.Add('    }')
    [void]$lines.Add('')

    # ServerOverrides
    [void]$lines.Add('    ServerOverrides = @{')
    foreach ($entry in $script:overridesList) {
        $pattern = $entry.Pattern
        $settings = $entry.Settings
        if ($settings.Count -eq 0) { continue }
        [void]$lines.Add("        '$pattern' = @{")
        foreach ($key in ($settings.Keys | Sort-Object)) {
            $val = $settings[$key]
            if ($key -eq 'DiskOverrides' -and $val -is [hashtable]) {
                [void]$lines.Add("            DiskOverrides = @{")
                foreach ($drive in $val.Keys) {
                    $dv = $val[$drive]
                    [void]$lines.Add("                '$drive' = @{ Warning = $($dv.Warning); Critical = $($dv.Critical) }")
                }
                [void]$lines.Add('            }')
            }
            elseif ($val -is [bool]) {
                [void]$lines.Add("            $key = $(Format-Psd1Bool $val)")
            }
            elseif ($val -is [int] -or $val -is [double]) {
                [void]$lines.Add("            $key = $val")
            }
            elseif ($val -is [array]) {
                [void]$lines.Add("            $key = $(Format-Psd1StringArray $val '            ')")
            }
            else {
                [void]$lines.Add("            $key = '$val'")
            }
        }
        [void]$lines.Add('        }')
    }
    [void]$lines.Add('    }')
    [void]$lines.Add('')

    # Email
    [void]$lines.Add('    Email = @{')
    [void]$lines.Add("        Enabled        = $(Format-Psd1Bool $script:chkEmailEnabled.Checked)")
    [void]$lines.Add("        SmtpServer     = '$($script:txtSmtpServer.Text)'")
    $toArr = ($script:txtEmailTo.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    [void]$lines.Add("        To             = $(Format-Psd1StringArray $toArr)")
    $ccArr = ($script:txtEmailCC.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    [void]$lines.Add("        CC             = $(Format-Psd1StringArray $ccArr)")
    [void]$lines.Add("        From           = '$($script:txtEmailFrom.Text)'")
    [void]$lines.Add("        AttachErrorLog = $(Format-Psd1Bool $script:chkAttachLog.Checked)")
    [void]$lines.Add('    }')
    [void]$lines.Add('')

    # Report
    [void]$lines.Add('    Report = @{')
    [void]$lines.Add("        Enabled                  = $(Format-Psd1Bool $script:chkReportEnabled.Checked)")
    [void]$lines.Add("        Format                   = '$($script:cboReportFormat.SelectedItem)'")
    [void]$lines.Add("        ComparePreviousResults   = $(Format-Psd1Bool $script:chkComparePrev.Checked)")
    [void]$lines.Add("        DiskSpaceChangeThreshold = $([int]$script:nudDsChange.Value)")
    [void]$lines.Add('    }')
    [void]$lines.Add('')

    # Plugins
    [void]$lines.Add('    Plugins = @{')
    foreach ($pName in @('AD','DFS','DHCP','Exchange','NetApp','VMware','EOM')) {
        $enabled = Format-Psd1Bool $script:pluginEnableChecks[$pName].Checked
        $pad = ' ' * (8 - $pName.Length)
        [void]$lines.Add("        $pName$pad = @{ Enabled = $enabled }")
    }
    [void]$lines.Add('    }')
    [void]$lines.Add('')

    # Retry
    [void]$lines.Add("    RetryAttempts     = $([int]$script:nudRetryAttempts.Value)")
    [void]$lines.Add("    RetryDelaySeconds = $([int]$script:nudRetryDelay.Value)")
    [void]$lines.Add('}')

    return ($lines -join "`n")
}

function Save-Config {
    param([string]$Path)
    $content = Build-Psd1Content
    try {
        $content | Out-File -FilePath $Path -Encoding UTF8 -Force
        # Validate by re-importing
        $null = Import-PowerShellDataFile -Path $Path
        $script:currentConfigPath = $Path
        $script:isDirty = $false
        Update-StatusBar
        return $true
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Error saving config:`n$($_.Exception.Message)", 'Save Error', 'OK', 'Error')
        return $false
    }
}

function Load-PluginConfig {
    param([string]$PluginName)
    $def = $script:pluginDefinitions[$PluginName]
    $configPath = Join-Path (Join-Path $script:pluginDir $PluginName) $def.ConfigFile
    if (-not (Test-Path $configPath)) {
        $script:pluginConfigs[$PluginName] = @{}
        return
    }
    try {
        $script:pluginConfigs[$PluginName] = Import-PowerShellDataFile -Path $configPath
    }
    catch {
        $script:pluginConfigs[$PluginName] = @{}
    }
}

function Populate-PluginControls {
    param([string]$PluginName)
    $def = $script:pluginDefinitions[$PluginName]
    $data = $script:pluginConfigs[$PluginName]
    if (-not $data) { $data = @{} }

    foreach ($ctrlDef in $def.Controls) {
        $key = $ctrlDef.Key
        $ctrl = $script:pluginControls[$PluginName][$key]
        if (-not $ctrl) { continue }
        $val = if ($data.ContainsKey($key)) { $data[$key] } else { $null }

        switch ($ctrlDef.Type) {
            'Bool' {
                $ctrl.Checked = [bool]$val
            }
            'Int' {
                $intVal = if ($null -ne $val) { [int]$val } else { 0 }
                $min = if ($ctrlDef.ContainsKey('Min')) { $ctrlDef.Min } else { 0 }
                $max = if ($ctrlDef.ContainsKey('Max')) { $ctrlDef.Max } else { 99999 }
                $ctrl.Value = [Math]::Max($min, [Math]::Min($max, $intVal))
            }
            'String' {
                $ctrl.Text = if ($null -ne $val) { [string]$val } else { '' }
            }
            'Combo' {
                $idx = $ctrl.Items.IndexOf([string]$val)
                $ctrl.SelectedIndex = if ($idx -ge 0) { $idx } else { 0 }
            }
            'Array' {
                $ctrl.Text = if ($val -is [array]) { $val -join ', ' } else { '' }
            }
        }
    }
}

function Save-PluginConfig {
    param([string]$PluginName)
    $def = $script:pluginDefinitions[$PluginName]
    $configPath = Join-Path (Join-Path $script:pluginDir $PluginName) $def.ConfigFile
    $pluginDirPath = Join-Path $script:pluginDir $PluginName
    if (-not (Test-Path $pluginDirPath)) { return }

    $lines = [System.Collections.ArrayList]::new()
    [void]$lines.Add('@{')

    foreach ($ctrlDef in $def.Controls) {
        $key = $ctrlDef.Key
        $ctrl = $script:pluginControls[$PluginName][$key]
        if (-not $ctrl) { continue }
        $pad = ' ' * [Math]::Max(1, (30 - $key.Length))

        switch ($ctrlDef.Type) {
            'Bool' {
                [void]$lines.Add("    $key$pad= $(Format-Psd1Bool $ctrl.Checked)")
            }
            'Int' {
                [void]$lines.Add("    $key$pad= $([int]$ctrl.Value)")
            }
            'String' {
                [void]$lines.Add("    $key$pad= '$($ctrl.Text)'")
            }
            'Combo' {
                [void]$lines.Add("    $key$pad= '$($ctrl.SelectedItem)'")
            }
            'Array' {
                $items = ($ctrl.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
                [void]$lines.Add("    $key$pad= $(Format-Psd1StringArray $items)")
            }
        }
    }

    [void]$lines.Add('}')

    try {
        ($lines -join "`n") | Out-File -FilePath $configPath -Encoding UTF8 -Force
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Error saving $PluginName config:`n$($_.Exception.Message)", 'Save Error', 'OK', 'Error')
    }
}

function Update-DiscoveryVisibility {
    $isStatic = ($script:cboDiscovery.SelectedItem -eq 'StaticList')
    $script:txtServerList.Visible = $isStatic
    $script:btnServerList.Visible = $isStatic
    $script:lblServerList.Visible = $isStatic
    $script:dgvSources.Visible    = -not $isStatic
    $script:lblSources.Visible    = -not $isStatic
}

function Refresh-OverridesGrid {
    $script:dgvOverrides.Rows.Clear()
    foreach ($entry in $script:overridesList) {
        $settingNames = ($entry.Settings.Keys | Sort-Object) -join ', '
        [void]$script:dgvOverrides.Rows.Add($entry.Pattern, $settingNames)
    }
}
#endregion Load/Save

#region Override Editor
function Show-OverrideEditor {
    param([hashtable]$ExistingOverride)

    $isNew = ($null -eq $ExistingOverride)
    $pattern = if ($isNew) { '' } else { $ExistingOverride.Pattern }
    $settings = if ($isNew) { @{} } else { $ExistingOverride.Settings.Clone() }

    $editorForm = New-Object System.Windows.Forms.Form
    $editorForm.Text = if ($isNew) { 'Add Server Override' } else { 'Edit Server Override' }
    $editorForm.Size = [System.Drawing.Size]::new(620, 720)
    $editorForm.StartPosition = 'CenterParent'
    $editorForm.FormBorderStyle = 'FixedDialog'
    $editorForm.MaximizeBox = $false
    $editorForm.MinimizeBox = $false

    $panel = New-Object System.Windows.Forms.Panel
    $panel.Dock = 'Fill'
    $panel.AutoScroll = $true
    $editorForm.Controls.Add($panel)

    $y = 10
    # Pattern
    $lblPattern = New-Object System.Windows.Forms.Label
    $lblPattern.Location = [System.Drawing.Point]::new(10, ($y + 3))
    $lblPattern.Size = [System.Drawing.Size]::new(140, 20)
    $lblPattern.Text = 'Pattern (wildcard):'
    $panel.Controls.Add($lblPattern)
    $txtPattern = New-Object System.Windows.Forms.TextBox
    $txtPattern.Location = [System.Drawing.Point]::new(155, $y)
    $txtPattern.Size = [System.Drawing.Size]::new(420, 23)
    $txtPattern.Text = $pattern
    $panel.Controls.Add($txtPattern)
    $y += 35

    # Overrideable keys organized by category
    $overrideKeys = [ordered]@{
        'Check Toggles' = @(
            @{ Key = 'CheckServerDetails';      Type = 'Bool';  Default = $true }
            @{ Key = 'CheckDiskSpace';           Type = 'Bool';  Default = $true }
            @{ Key = 'CheckEventLogs';           Type = 'Bool';  Default = $true }
            @{ Key = 'CheckUnexpectedRestarts';  Type = 'Bool';  Default = $true }
            @{ Key = 'CheckStoppedServices';     Type = 'Bool';  Default = $true }
            @{ Key = 'CheckAntivirus';           Type = 'Bool';  Default = $false }
            @{ Key = 'CheckStorageCraft';        Type = 'Bool';  Default = $false }
            @{ Key = 'CheckWindowsUpdates';      Type = 'Bool';  Default = $false }
        )
        'Disk Settings' = @(
            @{ Key = 'DiskSpaceWarningPercent';  Type = 'Int';  Default = 15 }
            @{ Key = 'DiskSpaceCriticalPercent'; Type = 'Int';  Default = 10 }
            @{ Key = 'DiskSpaceDecimalPlaces';   Type = 'Int';  Default = 2 }
        )
        'Event Settings' = @(
            @{ Key = 'EventLogs';       Type = 'Array';  Default = '' }
            @{ Key = 'EventExcludeIds'; Type = 'Array';  Default = '' }
            @{ Key = 'Events';          Type = 'String'; Default = '' }
            @{ Key = 'EventThreshold';  Type = 'String'; Default = '' }
        )
        'Service Settings' = @(
            @{ Key = 'ServiceExcludeNames'; Type = 'Array';  Default = '' }
            @{ Key = 'RestartServices';     Type = 'Bool';   Default = $false }
        )
        'Antivirus' = @(
            @{ Key = 'AntivirusVendor';         Type = 'String'; Default = '' }
            @{ Key = 'AntivirusMinimumVersion';  Type = 'String'; Default = '' }
        )
        'Time/Uptime' = @(
            @{ Key = 'UpTimeThreshold';         Type = 'String'; Default = '' }
            @{ Key = 'TimeDifferenceThreshold'; Type = 'String'; Default = '' }
            @{ Key = 'TimeSource';              Type = 'String'; Default = '' }
        )
        'Commands' = @(
            @{ Key = 'PreCommand';  Type = 'String'; Default = '' }
            @{ Key = 'PostCommand'; Type = 'String'; Default = '' }
        )
        'Windows Update' = @(
            @{ Key = 'WindowsUpdateSource';           Type = 'String'; Default = '' }
            @{ Key = 'WsusServer';                    Type = 'String'; Default = '' }
            @{ Key = 'WsusPort';                      Type = 'Int';    Default = 8530 }
            @{ Key = 'WsusUseSsl';                    Type = 'Bool';   Default = $false }
            @{ Key = 'WindowsUpdateRecentDays';       Type = 'Int';    Default = 30 }
            @{ Key = 'WindowsUpdateFailedIsCritical'; Type = 'Bool';   Default = $true }
            @{ Key = 'WindowsUpdatePendingThreshold'; Type = 'Int';    Default = 0 }
            @{ Key = 'PendingUpdatesThreshold';       Type = 'Int';    Default = 1 }
        )
    }

    $editorControls = @{}
    $enableChecks = @{}

    foreach ($category in $overrideKeys.Keys) {
        $grp = New-Object System.Windows.Forms.GroupBox
        $grp.Text = $category
        $grp.Location = [System.Drawing.Point]::new(10, $y)
        $grpY = 20
        $items = $overrideKeys[$category]

        foreach ($item in $items) {
            $key = $item.Key
            $hasOverride = $settings.ContainsKey($key)

            # Enable checkbox
            $chkEnable = New-Object System.Windows.Forms.CheckBox
            $chkEnable.Location = [System.Drawing.Point]::new(10, ($grpY + 2))
            $chkEnable.Size = [System.Drawing.Size]::new(20, 20)
            $chkEnable.Checked = $hasOverride
            $chkEnable.Tag = $key
            $grp.Controls.Add($chkEnable)
            $enableChecks[$key] = $chkEnable

            $lbl = New-Object System.Windows.Forms.Label
            $lbl.Location = [System.Drawing.Point]::new(35, ($grpY + 3))
            $lbl.Size = [System.Drawing.Size]::new(200, 20)
            $lbl.Text = $key
            $grp.Controls.Add($lbl)

            $ctrl = $null
            switch ($item.Type) {
                'Bool' {
                    $ctrl = New-Object System.Windows.Forms.CheckBox
                    $ctrl.Location = [System.Drawing.Point]::new(240, ($grpY + 2))
                    $ctrl.Size = [System.Drawing.Size]::new(20, 20)
                    $ctrl.Checked = if ($hasOverride) { [bool]$settings[$key] } else { [bool]$item.Default }
                    $ctrl.Enabled = $hasOverride
                }
                'Int' {
                    $ctrl = New-Object System.Windows.Forms.NumericUpDown
                    $ctrl.Location = [System.Drawing.Point]::new(240, $grpY)
                    $ctrl.Size = [System.Drawing.Size]::new(80, 23)
                    $ctrl.Minimum = 0
                    $ctrl.Maximum = 99999
                    $ctrl.Value = if ($hasOverride) { [int]$settings[$key] } else { [int]$item.Default }
                    $ctrl.Enabled = $hasOverride
                }
                'String' {
                    $ctrl = New-Object System.Windows.Forms.TextBox
                    $ctrl.Location = [System.Drawing.Point]::new(240, $grpY)
                    $ctrl.Size = [System.Drawing.Size]::new(310, 23)
                    $ctrl.Text = if ($hasOverride) { [string]$settings[$key] } else { '' }
                    $ctrl.Enabled = $hasOverride
                }
                'Array' {
                    $ctrl = New-Object System.Windows.Forms.TextBox
                    $ctrl.Location = [System.Drawing.Point]::new(240, $grpY)
                    $ctrl.Size = [System.Drawing.Size]::new(310, 23)
                    $ctrl.Text = if ($hasOverride -and $settings[$key] -is [array]) { $settings[$key] -join ', ' } else { '' }
                    $ctrl.Enabled = $hasOverride
                }
            }
            if ($ctrl) {
                $grp.Controls.Add($ctrl)
                $editorControls[$key] = $ctrl
                # Wire enable toggle via closure
                $capturedKey = $key
                $capturedCtrl = $ctrl
                $chkEnable.Add_CheckedChanged(
                    [scriptblock]::Create("param(`$s,`$e); `$editorControls['$capturedKey'].Enabled = `$s.Checked")
                )
            }
            $grpY += 27
        }

        $grp.Size = [System.Drawing.Size]::new(580, ($grpY + 10))
        $panel.Controls.Add($grp)
        $y += $grp.Height + 5
    }

    # DiskOverrides section
    $grpDisk = New-Object System.Windows.Forms.GroupBox
    $grpDisk.Text = 'Disk Overrides (per-drive thresholds)'
    $grpDisk.Location = [System.Drawing.Point]::new(10, $y)
    $grpDisk.Size = [System.Drawing.Size]::new(580, 150)
    $panel.Controls.Add($grpDisk)

    $dgvDisk = New-Object System.Windows.Forms.DataGridView
    $dgvDisk.Location = [System.Drawing.Point]::new(10, 20)
    $dgvDisk.Size = [System.Drawing.Size]::new(450, 120)
    $dgvDisk.AllowUserToResizeRows = $false
    $dgvDisk.RowHeadersVisible = $false
    $dgvDisk.AutoSizeColumnsMode = 'Fill'
    $colDrive = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colDrive.HeaderText = 'Drive'
    $colDrive.Name = 'Drive'
    $colWarn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colWarn.HeaderText = 'Warning %'
    $colWarn.Name = 'Warning'
    $colCritDisk = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colCritDisk.HeaderText = 'Critical %'
    $colCritDisk.Name = 'Critical'
    [void]$dgvDisk.Columns.AddRange(@($colDrive, $colWarn, $colCritDisk))

    if ($settings.ContainsKey('DiskOverrides') -and $settings.DiskOverrides -is [hashtable]) {
        foreach ($drive in $settings.DiskOverrides.Keys) {
            $dv = $settings.DiskOverrides[$drive]
            [void]$dgvDisk.Rows.Add($drive, $dv.Warning, $dv.Critical)
        }
    }
    $grpDisk.Controls.Add($dgvDisk)

    $btnAddDisk = New-Object System.Windows.Forms.Button
    $btnAddDisk.Text = 'Add'
    $btnAddDisk.Location = [System.Drawing.Point]::new(470, 20)
    $btnAddDisk.Size = [System.Drawing.Size]::new(100, 28)
    $btnAddDisk.Add_Click({ [void]$dgvDisk.Rows.Add('C:', '10', '5') })
    $grpDisk.Controls.Add($btnAddDisk)

    $btnRemDisk = New-Object System.Windows.Forms.Button
    $btnRemDisk.Text = 'Remove'
    $btnRemDisk.Location = [System.Drawing.Point]::new(470, 55)
    $btnRemDisk.Size = [System.Drawing.Size]::new(100, 28)
    $btnRemDisk.Add_Click({
        if ($dgvDisk.CurrentRow -and -not $dgvDisk.CurrentRow.IsNewRow) {
            $dgvDisk.Rows.Remove($dgvDisk.CurrentRow)
        }
    })
    $grpDisk.Controls.Add($btnRemDisk)
    $y += 160

    # OK/Cancel
    $btnOK = New-Object System.Windows.Forms.Button
    $btnOK.Text = 'OK'
    $btnOK.Location = [System.Drawing.Point]::new(380, $y)
    $btnOK.Size = [System.Drawing.Size]::new(90, 30)
    $btnOK.DialogResult = 'OK'
    $panel.Controls.Add($btnOK)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.Location = [System.Drawing.Point]::new(480, $y)
    $btnCancel.Size = [System.Drawing.Size]::new(90, 30)
    $btnCancel.DialogResult = 'Cancel'
    $panel.Controls.Add($btnCancel)

    $editorForm.AcceptButton = $btnOK
    $editorForm.CancelButton = $btnCancel

    $result = $editorForm.ShowDialog()
    if ($result -ne 'OK') { return $null }

    $newPattern = $txtPattern.Text.Trim()
    if (-not $newPattern) {
        [System.Windows.Forms.MessageBox]::Show('Pattern cannot be empty.', 'Validation', 'OK', 'Warning')
        return $null
    }

    $newSettings = @{}
    foreach ($category in $overrideKeys.Keys) {
        foreach ($item in $overrideKeys[$category]) {
            $key = $item.Key
            if (-not $enableChecks[$key].Checked) { continue }
            $ctrl = $editorControls[$key]
            switch ($item.Type) {
                'Bool'   { $newSettings[$key] = $ctrl.Checked }
                'Int'    { $newSettings[$key] = [int]$ctrl.Value }
                'String' { $newSettings[$key] = $ctrl.Text }
                'Array'  {
                    $arr = ($ctrl.Text -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
                    $newSettings[$key] = @($arr)
                }
            }
        }
    }

    # DiskOverrides
    $diskOverrides = @{}
    foreach ($row in $dgvDisk.Rows) {
        if (-not $row.IsNewRow -and $row.Cells[0].Value) {
            $diskOverrides[$row.Cells[0].Value] = @{
                Warning  = [int]$row.Cells[1].Value
                Critical = [int]$row.Cells[2].Value
            }
        }
    }
    if ($diskOverrides.Count -gt 0) { $newSettings['DiskOverrides'] = $diskOverrides }

    return @{ Pattern = $newPattern; Settings = $newSettings }
}
#endregion Override Editor

#region Main Form
$mainForm = New-Object System.Windows.Forms.Form
$mainForm.Text = 'ServerHealthChecks Configuration Editor'
$mainForm.Size = [System.Drawing.Size]::new(960, 900)
$mainForm.StartPosition = 'CenterScreen'
$mainForm.KeyPreview = $true
$mainForm.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { $mainForm.Close() } })
$mainForm.Add_FormClosing({
    if ($script:isDirty) {
        $answer = [System.Windows.Forms.MessageBox]::Show(
            'You have unsaved changes. Save before closing?',
            'Unsaved Changes', 'YesNoCancel', 'Warning')
        if ($answer -eq 'Yes') {
            if (-not (Save-Config $script:currentConfigPath)) { $_.Cancel = $true }
        }
        elseif ($answer -eq 'Cancel') { $_.Cancel = $true }
    }
})

# MenuStrip
$menuStrip = New-Object System.Windows.Forms.MenuStrip
$menuFile = New-Object System.Windows.Forms.ToolStripMenuItem('&File')
$menuOpen = New-Object System.Windows.Forms.ToolStripMenuItem('&Open...')
$menuOpen.ShortcutKeys = [System.Windows.Forms.Keys]::Control -bor [System.Windows.Forms.Keys]::O
$menuOpen.Add_Click({
    $path = Show-OpenFileDialog -InitialDirectory $script:configDir
    if ($path -and (Load-Config $path)) { Populate-Controls }
})
$menuSave = New-Object System.Windows.Forms.ToolStripMenuItem('&Save')
$menuSave.ShortcutKeys = [System.Windows.Forms.Keys]::Control -bor [System.Windows.Forms.Keys]::S
$menuSave.Add_Click({ Save-Config $script:currentConfigPath })
$menuSaveAs = New-Object System.Windows.Forms.ToolStripMenuItem('Save &As...')
$menuSaveAs.Add_Click({
    $path = Show-SaveFileDialog -InitialDirectory $script:configDir
    if ($path) { Save-Config $path }
})
$menuExit = New-Object System.Windows.Forms.ToolStripMenuItem('E&xit')
$menuExit.Add_Click({ $mainForm.Close() })
[void]$menuFile.DropDownItems.AddRange(@($menuOpen, $menuSave, $menuSaveAs, (New-Object System.Windows.Forms.ToolStripSeparator), $menuExit))
[void]$menuStrip.Items.Add($menuFile)
$mainForm.MainMenuStrip = $menuStrip
$mainForm.Controls.Add($menuStrip)

# StatusStrip
$statusStrip = New-Object System.Windows.Forms.StatusStrip
$script:statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$script:statusLabel.Spring = $true
$script:statusLabel.TextAlign = 'MiddleLeft'
[void]$statusStrip.Items.Add($script:statusLabel)
$mainForm.Controls.Add($statusStrip)

# TabControl
$tabControl = New-Object System.Windows.Forms.TabControl
$tabControl.Dock = 'Fill'
$mainForm.Controls.Add($tabControl)
$tabControl.BringToFront()
#endregion Main Form

#region Tab 1 - General
$tabGeneral = New-Object System.Windows.Forms.TabPage
$tabGeneral.Text = 'General'
$tabGeneral.AutoScroll = $true
$tabControl.TabPages.Add($tabGeneral)

# --- Left column: Core Settings ---
$grpCore = New-Object System.Windows.Forms.GroupBox
$grpCore.Text = 'Core Settings'
$grpCore.Location = [System.Drawing.Point]::new(10, 10)
$grpCore.Size = [System.Drawing.Size]::new(440, 195)
$tabGeneral.Controls.Add($grpCore)

$y = 22
$script:txtClientName = New-LabeledControl $grpCore 'Client Name:' 10 $y -ControlWidth 240
$y += 28
$script:nudThrottleLimit = New-LabeledControl $grpCore 'Throttle Limit:' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 1; Max = 100; Value = 20 }
$y += 28
$script:nudTimeout = New-LabeledControl $grpCore 'Timeout (seconds):' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 30; Max = 3600; Value = 300 }
$y += 28
$script:txtOutputDir = New-LabeledControl $grpCore 'Output Directory:' 10 $y -ControlWidth 190
$btnOutputDir = New-Object System.Windows.Forms.Button
$btnOutputDir.Text = '...'
$btnOutputDir.Location = [System.Drawing.Point]::new(375, $y)
$btnOutputDir.Size = [System.Drawing.Size]::new(40, 23)
$btnOutputDir.Add_Click({ $f = Show-FolderDialog; if ($f) { $script:txtOutputDir.Text = $f } })
$grpCore.Controls.Add($btnOutputDir)
$y += 28
$script:txtArchiveDir = New-LabeledControl $grpCore 'Archive Directory:' 10 $y -ControlWidth 190
$btnArchiveDir = New-Object System.Windows.Forms.Button
$btnArchiveDir.Text = '...'
$btnArchiveDir.Location = [System.Drawing.Point]::new(375, $y)
$btnArchiveDir.Size = [System.Drawing.Size]::new(40, 23)
$btnArchiveDir.Add_Click({ $f = Show-FolderDialog; if ($f) { $script:txtArchiveDir.Text = $f } })
$grpCore.Controls.Add($btnArchiveDir)
$y += 28
$script:txtLogDir = New-LabeledControl $grpCore 'Log Directory:' 10 $y -ControlWidth 190
$btnLogDir = New-Object System.Windows.Forms.Button
$btnLogDir.Text = '...'
$btnLogDir.Location = [System.Drawing.Point]::new(375, $y)
$btnLogDir.Size = [System.Drawing.Size]::new(40, 23)
$btnLogDir.Add_Click({ $f = Show-FolderDialog; if ($f) { $script:txtLogDir.Text = $f } })
$grpCore.Controls.Add($btnLogDir)

# --- Discovery ---
$grpDiscovery = New-Object System.Windows.Forms.GroupBox
$grpDiscovery.Text = 'Server Discovery'
$grpDiscovery.Location = [System.Drawing.Point]::new(10, 210)
$grpDiscovery.Size = [System.Drawing.Size]::new(440, 195)
$tabGeneral.Controls.Add($grpDiscovery)

$y = 22
$script:cboDiscovery = New-LabeledControl $grpDiscovery 'Method:' 10 $y -ControlType 'ComboBox' -ControlWidth 150 -Props @{ Items = @('StaticList', 'ActiveDirectory') }
$script:cboDiscovery.Add_SelectedIndexChanged({ Update-DiscoveryVisibility; Set-Dirty })
$y += 30

$script:lblServerList = New-Object System.Windows.Forms.Label
$script:lblServerList.Location = [System.Drawing.Point]::new(10, ($y + 3))
$script:lblServerList.Size = [System.Drawing.Size]::new(170, 20)
$script:lblServerList.Text = 'Server List Path:'
$grpDiscovery.Controls.Add($script:lblServerList)
$script:txtServerList = New-Object System.Windows.Forms.TextBox
$script:txtServerList.Location = [System.Drawing.Point]::new(180, $y)
$script:txtServerList.Size = [System.Drawing.Size]::new(190, 23)
$script:txtServerList.Add_TextChanged({ Set-Dirty })
$grpDiscovery.Controls.Add($script:txtServerList)
$script:btnServerList = New-Object System.Windows.Forms.Button
$script:btnServerList.Text = '...'
$script:btnServerList.Location = [System.Drawing.Point]::new(375, $y)
$script:btnServerList.Size = [System.Drawing.Size]::new(40, 23)
$script:btnServerList.Add_Click({
    $f = Show-OpenFileDialog -Filter 'Text files (*.txt)|*.txt|All files (*.*)|*.*'
    if ($f) { $script:txtServerList.Text = $f }
})
$grpDiscovery.Controls.Add($script:btnServerList)

$script:lblSources = New-Object System.Windows.Forms.Label
$script:lblSources.Location = [System.Drawing.Point]::new(10, ($y + 3))
$script:lblSources.Size = [System.Drawing.Size]::new(170, 20)
$script:lblSources.Text = 'AD Sources:'
$grpDiscovery.Controls.Add($script:lblSources)
$script:dgvSources = New-Object System.Windows.Forms.DataGridView
$script:dgvSources.Location = [System.Drawing.Point]::new(10, ($y + 25))
$script:dgvSources.Size = [System.Drawing.Size]::new(420, 110)
$script:dgvSources.AllowUserToResizeRows = $false
$script:dgvSources.RowHeadersVisible = $false
$script:dgvSources.AutoSizeColumnsMode = 'Fill'
$colType = New-Object System.Windows.Forms.DataGridViewComboBoxColumn
$colType.HeaderText = 'Type'
$colType.Name = 'Type'
$colType.Items.AddRange(@('OU', 'Group'))
$colType.FlatStyle = 'Flat'
$colPath = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colPath.HeaderText = 'Path / Name'
$colPath.Name = 'PathName'
[void]$script:dgvSources.Columns.AddRange(@($colType, $colPath))
$script:dgvSources.Add_CellValueChanged({ Set-Dirty })
$grpDiscovery.Controls.Add($script:dgvSources)

# --- Check Toggles ---
$grpChecks = New-Object System.Windows.Forms.GroupBox
$grpChecks.Text = 'Check Toggles'
$grpChecks.Location = [System.Drawing.Point]::new(10, 410)
$grpChecks.Size = [System.Drawing.Size]::new(440, 130)
$tabGeneral.Controls.Add($grpChecks)

$y = 18
$script:chkServerDetails     = New-LabeledControl $grpChecks 'Server Details' 10 $y -ControlType 'CheckBox'
$script:chkDiskSpace          = New-LabeledControl $grpChecks 'Disk Space' 230 $y -ControlType 'CheckBox' -LabelWidth 150
$y += 24
$script:chkEventLogs          = New-LabeledControl $grpChecks 'Event Logs' 10 $y -ControlType 'CheckBox'
$script:chkUnexpectedRestarts = New-LabeledControl $grpChecks 'Unexpected Restarts' 230 $y -ControlType 'CheckBox' -LabelWidth 150
$y += 24
$script:chkStoppedServices    = New-LabeledControl $grpChecks 'Stopped Services' 10 $y -ControlType 'CheckBox'
$script:chkAntivirus          = New-LabeledControl $grpChecks 'Antivirus' 230 $y -ControlType 'CheckBox' -LabelWidth 150
$y += 24
$script:chkStorageCraft       = New-LabeledControl $grpChecks 'StorageCraft' 10 $y -ControlType 'CheckBox'
$script:chkWindowsUpdates     = New-LabeledControl $grpChecks 'Windows Updates' 230 $y -ControlType 'CheckBox' -LabelWidth 150

# --- Right column: Check Parameters ---
$grpParams = New-Object System.Windows.Forms.GroupBox
$grpParams.Text = 'Check Parameters'
$grpParams.Location = [System.Drawing.Point]::new(460, 10)
$grpParams.Size = [System.Drawing.Size]::new(460, 390)
$tabGeneral.Controls.Add($grpParams)

$y = 22
$script:nudDiskWarn = New-LabeledControl $grpParams 'Disk Space Warning %:' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 0; Max = 100; Value = 15 }
$y += 26
$script:nudDiskCrit = New-LabeledControl $grpParams 'Disk Space Critical %:' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 0; Max = 100; Value = 10 }
$y += 26
$script:nudDiskDecimal = New-LabeledControl $grpParams 'Disk Space Decimals:' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 0; Max = 5; Value = 2 }
$y += 28
$script:txtEventLogs = New-LabeledControl $grpParams 'Event Logs (csv):' 10 $y -ControlWidth 250
$y += 26
$script:txtEventExcludeIds = New-LabeledControl $grpParams 'Exclude Event IDs (csv):' 10 $y -ControlWidth 250
$y += 26
$script:txtServiceExcludes = New-LabeledControl $grpParams 'Exclude Services (csv):' 10 $y -ControlWidth 250
$y += 28
$script:cboAvVendor = New-LabeledControl $grpParams 'Antivirus Vendor:' 10 $y -ControlType 'ComboBox' -ControlWidth 150 -Props @{ Items = @('N/A', 'McAfee', 'Trend', 'SEP', 'Defender', 'CrowdStrike') }
$y += 26
$script:txtAvVersion = New-LabeledControl $grpParams 'AV Minimum Version:' 10 $y -ControlWidth 150
$y += 26
$script:chkRestartServices = New-LabeledControl $grpParams 'Restart Services:' 10 $y -ControlType 'CheckBox'
$y += 26
$script:txtEvents = New-LabeledControl $grpParams 'Events:' 10 $y -ControlWidth 250
$y += 26
$script:txtEventThreshold = New-LabeledControl $grpParams 'Event Threshold:' 10 $y -ControlWidth 150
$y += 26
$script:txtUptimeThreshold = New-LabeledControl $grpParams 'Uptime Threshold:' 10 $y -ControlWidth 150
$y += 26
$script:txtTimeDiffThreshold = New-LabeledControl $grpParams 'Time Diff Threshold:' 10 $y -ControlWidth 150
$y += 26
$script:txtTimeSource = New-LabeledControl $grpParams 'Time Source:' 10 $y -ControlWidth 250

# Pre/Post commands and pending threshold
$grpCommands = New-Object System.Windows.Forms.GroupBox
$grpCommands.Text = 'Commands & Thresholds'
$grpCommands.Location = [System.Drawing.Point]::new(460, 405)
$grpCommands.Size = [System.Drawing.Size]::new(460, 110)
$tabGeneral.Controls.Add($grpCommands)

$y = 22
$script:txtPreCommand = New-LabeledControl $grpCommands 'Pre Command:' 10 $y -ControlWidth 250
$y += 26
$script:txtPostCommand = New-LabeledControl $grpCommands 'Post Command:' 10 $y -ControlWidth 250
$y += 26
$script:nudPendingUpdates = New-LabeledControl $grpCommands 'Pending Updates Threshold:' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 0; Max = 999; Value = 1 }

# Disk Cleanup
$grpDiskCleanup = New-Object System.Windows.Forms.GroupBox
$grpDiskCleanup.Text = 'Disk Cleanup'
$grpDiskCleanup.Location = [System.Drawing.Point]::new(460, 520)
$grpDiskCleanup.Size = [System.Drawing.Size]::new(220, 110)
$tabGeneral.Controls.Add($grpDiskCleanup)

$y = 22
$script:chkDcEnabled = New-LabeledControl $grpDiskCleanup 'Enabled:' 10 $y -ControlType 'CheckBox' -LabelWidth 120
$y += 26
$script:nudDcRetention = New-LabeledControl $grpDiskCleanup 'Retention Days:' 10 $y -ControlType 'NumericUpDown' -LabelWidth 120 -Props @{ Min = 1; Max = 365; Value = 10 }
$y += 26
$script:chkDcDism = New-LabeledControl $grpDiskCleanup 'Run DISM:' 10 $y -ControlType 'CheckBox' -LabelWidth 120

# Windows Update
$grpWinUpdate = New-Object System.Windows.Forms.GroupBox
$grpWinUpdate.Text = 'Windows Update'
$grpWinUpdate.Location = [System.Drawing.Point]::new(690, 520)
$grpWinUpdate.Size = [System.Drawing.Size]::new(230, 195)
$tabGeneral.Controls.Add($grpWinUpdate)

$y = 22
$script:cboWuSource = New-LabeledControl $grpWinUpdate 'Source:' 10 $y -ControlType 'ComboBox' -LabelWidth 110 -ControlWidth 100 -Props @{ Items = @('MECM', 'WSUS', 'WUA') }
$y += 26
$script:txtWsusServer = New-LabeledControl $grpWinUpdate 'WSUS Server:' 10 $y -LabelWidth 110 -ControlWidth 100
$y += 26
$script:nudWsusPort = New-LabeledControl $grpWinUpdate 'WSUS Port:' 10 $y -ControlType 'NumericUpDown' -LabelWidth 110 -Props @{ Min = 1; Max = 65535; Value = 8530 }
$y += 26
$script:chkWsusSsl = New-LabeledControl $grpWinUpdate 'WSUS SSL:' 10 $y -ControlType 'CheckBox' -LabelWidth 110
$y += 26
$script:nudWuRecent = New-LabeledControl $grpWinUpdate 'Recent Days:' 10 $y -ControlType 'NumericUpDown' -LabelWidth 110 -Props @{ Min = 1; Max = 365; Value = 30 }
$y += 26
$script:chkWuFailedCrit = New-LabeledControl $grpWinUpdate 'Failed = Critical:' 10 $y -ControlType 'CheckBox' -LabelWidth 110
$y += 26
$script:nudWuPending = New-LabeledControl $grpWinUpdate 'Pending Threshold:' 10 $y -ControlType 'NumericUpDown' -LabelWidth 110 -Props @{ Min = 0; Max = 999; Value = 0 }

# Retry Settings
$grpRetry = New-Object System.Windows.Forms.GroupBox
$grpRetry.Text = 'Retry Settings'
$grpRetry.Location = [System.Drawing.Point]::new(10, 545)
$grpRetry.Size = [System.Drawing.Size]::new(440, 80)
$tabGeneral.Controls.Add($grpRetry)

$y = 22
$script:nudRetryAttempts = New-LabeledControl $grpRetry 'Retry Attempts:' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 0; Max = 10; Value = 3 }
$y += 28
$script:nudRetryDelay = New-LabeledControl $grpRetry 'Retry Delay (sec):' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 0; Max = 300; Value = 5 }

# Save buttons at bottom of General tab
$btnSave = New-Object System.Windows.Forms.Button
$btnSave.Text = 'Save'
$btnSave.Location = [System.Drawing.Point]::new(10, 640)
$btnSave.Size = [System.Drawing.Size]::new(120, 35)
$btnSave.Add_Click({
    if (Save-Config $script:currentConfigPath) {
        # Also save any modified plugin configs
        foreach ($pName in $script:pluginDefinitions.Keys) {
            Save-PluginConfig $pName
        }
    }
})
$tabGeneral.Controls.Add($btnSave)

$btnSaveExit = New-Object System.Windows.Forms.Button
$btnSaveExit.Text = 'Save and Exit'
$btnSaveExit.Location = [System.Drawing.Point]::new(140, 640)
$btnSaveExit.Size = [System.Drawing.Size]::new(120, 35)
$btnSaveExit.Add_Click({
    if (Save-Config $script:currentConfigPath) {
        foreach ($pName in $script:pluginDefinitions.Keys) {
            Save-PluginConfig $pName
        }
        $mainForm.Close()
    }
})
$tabGeneral.Controls.Add($btnSaveExit)
#endregion Tab 1

#region Tab 2 - Email & Report
$tabEmailReport = New-Object System.Windows.Forms.TabPage
$tabEmailReport.Text = 'Email && Report'
$tabEmailReport.AutoScroll = $true
$tabControl.TabPages.Add($tabEmailReport)

# Email Settings
$grpEmail = New-Object System.Windows.Forms.GroupBox
$grpEmail.Text = 'Email Settings'
$grpEmail.Location = [System.Drawing.Point]::new(10, 10)
$grpEmail.Size = [System.Drawing.Size]::new(900, 195)
$tabEmailReport.Controls.Add($grpEmail)

$y = 22
$script:chkEmailEnabled = New-LabeledControl $grpEmail 'Enabled:' 10 $y -ControlType 'CheckBox'
$y += 28
$script:txtSmtpServer = New-LabeledControl $grpEmail 'SMTP Server:' 10 $y -ControlWidth 300
$y += 28
$script:txtEmailTo = New-LabeledControl $grpEmail 'To (csv):' 10 $y -ControlWidth 500
$y += 28
$script:txtEmailCC = New-LabeledControl $grpEmail 'CC (csv):' 10 $y -ControlWidth 500
$y += 28
$script:txtEmailFrom = New-LabeledControl $grpEmail 'From:' 10 $y -ControlWidth 300
$y += 28
$script:chkAttachLog = New-LabeledControl $grpEmail 'Attach Error Log:' 10 $y -ControlType 'CheckBox'

# Report Settings
$grpReport = New-Object System.Windows.Forms.GroupBox
$grpReport.Text = 'Report Settings'
$grpReport.Location = [System.Drawing.Point]::new(10, 215)
$grpReport.Size = [System.Drawing.Size]::new(440, 140)
$tabEmailReport.Controls.Add($grpReport)

$y = 22
$script:chkReportEnabled = New-LabeledControl $grpReport 'Enabled:' 10 $y -ControlType 'CheckBox'
$y += 28
$script:cboReportFormat = New-LabeledControl $grpReport 'Format:' 10 $y -ControlType 'ComboBox' -ControlWidth 100 -Props @{ Items = @('HTML') }
$y += 28
$script:chkComparePrev = New-LabeledControl $grpReport 'Compare Previous Results:' 10 $y -ControlType 'CheckBox'
$y += 28
$script:nudDsChange = New-LabeledControl $grpReport 'Disk Change Threshold %:' 10 $y -ControlType 'NumericUpDown' -Props @{ Min = 0; Max = 100; Value = 20 }

# Plugin Enables
$grpPluginEnable = New-Object System.Windows.Forms.GroupBox
$grpPluginEnable.Text = 'Plugins (enable/disable)'
$grpPluginEnable.Location = [System.Drawing.Point]::new(460, 215)
$grpPluginEnable.Size = [System.Drawing.Size]::new(450, 140)
$tabEmailReport.Controls.Add($grpPluginEnable)

$script:pluginEnableChecks = @{}
$y = 22
$col = 0
foreach ($pName in @('AD','DFS','DHCP','Exchange','NetApp','VMware','EOM')) {
    $x = 10 + ($col * 210)
    $chk = New-LabeledControl $grpPluginEnable "${pName}:" $x $y -ControlType 'CheckBox' -LabelWidth 100
    $script:pluginEnableChecks[$pName] = $chk
    $col++
    if ($col -ge 2) { $col = 0; $y += 28 }
}
#endregion Tab 2

#region Tab 3 - Server Overrides
$tabOverrides = New-Object System.Windows.Forms.TabPage
$tabOverrides.Text = 'Server Overrides'
$tabControl.TabPages.Add($tabOverrides)

$script:dgvOverrides = New-Object System.Windows.Forms.DataGridView
$script:dgvOverrides.Location = [System.Drawing.Point]::new(10, 10)
$script:dgvOverrides.Size = [System.Drawing.Size]::new(800, 560)
$script:dgvOverrides.AllowUserToAddRows = $false
$script:dgvOverrides.AllowUserToDeleteRows = $false
$script:dgvOverrides.ReadOnly = $true
$script:dgvOverrides.SelectionMode = 'FullRowSelect'
$script:dgvOverrides.MultiSelect = $false
$script:dgvOverrides.RowHeadersVisible = $false
$script:dgvOverrides.AutoSizeColumnsMode = 'Fill'
$colOvPattern = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colOvPattern.HeaderText = 'Pattern'
$colOvPattern.Name = 'Pattern'
$colOvPattern.FillWeight = 30
$colOvSettings = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colOvSettings.HeaderText = 'Overridden Settings'
$colOvSettings.Name = 'Settings'
$colOvSettings.FillWeight = 70
[void]$script:dgvOverrides.Columns.AddRange(@($colOvPattern, $colOvSettings))
$tabOverrides.Controls.Add($script:dgvOverrides)

$btnAddOverride = New-Object System.Windows.Forms.Button
$btnAddOverride.Text = 'Add...'
$btnAddOverride.Location = [System.Drawing.Point]::new(820, 10)
$btnAddOverride.Size = [System.Drawing.Size]::new(100, 30)
$btnAddOverride.Add_Click({
    $result = Show-OverrideEditor
    if ($result) {
        [void]$script:overridesList.Add($result)
        Refresh-OverridesGrid
        Set-Dirty
    }
})
$tabOverrides.Controls.Add($btnAddOverride)

$btnEditOverride = New-Object System.Windows.Forms.Button
$btnEditOverride.Text = 'Edit...'
$btnEditOverride.Location = [System.Drawing.Point]::new(820, 45)
$btnEditOverride.Size = [System.Drawing.Size]::new(100, 30)
$btnEditOverride.Add_Click({
    $idx = $script:dgvOverrides.CurrentRow.Index
    if ($idx -ge 0 -and $idx -lt $script:overridesList.Count) {
        $result = Show-OverrideEditor -ExistingOverride $script:overridesList[$idx]
        if ($result) {
            $script:overridesList[$idx] = $result
            Refresh-OverridesGrid
            Set-Dirty
        }
    }
})
$tabOverrides.Controls.Add($btnEditOverride)

$btnRemoveOverride = New-Object System.Windows.Forms.Button
$btnRemoveOverride.Text = 'Remove'
$btnRemoveOverride.Location = [System.Drawing.Point]::new(820, 80)
$btnRemoveOverride.Size = [System.Drawing.Size]::new(100, 30)
$btnRemoveOverride.Add_Click({
    $idx = $script:dgvOverrides.CurrentRow.Index
    if ($idx -ge 0 -and $idx -lt $script:overridesList.Count) {
        $script:overridesList.RemoveAt($idx)
        Refresh-OverridesGrid
        Set-Dirty
    }
})
$tabOverrides.Controls.Add($btnRemoveOverride)

$btnMoveUp = New-Object System.Windows.Forms.Button
$btnMoveUp.Text = 'Move Up'
$btnMoveUp.Location = [System.Drawing.Point]::new(820, 125)
$btnMoveUp.Size = [System.Drawing.Size]::new(100, 30)
$btnMoveUp.Add_Click({
    $idx = $script:dgvOverrides.CurrentRow.Index
    if ($idx -gt 0) {
        $item = $script:overridesList[$idx]
        $script:overridesList.RemoveAt($idx)
        $script:overridesList.Insert($idx - 1, $item)
        Refresh-OverridesGrid
        $script:dgvOverrides.Rows[$idx - 1].Selected = $true
        Set-Dirty
    }
})
$tabOverrides.Controls.Add($btnMoveUp)

$btnMoveDown = New-Object System.Windows.Forms.Button
$btnMoveDown.Text = 'Move Down'
$btnMoveDown.Location = [System.Drawing.Point]::new(820, 160)
$btnMoveDown.Size = [System.Drawing.Size]::new(100, 30)
$btnMoveDown.Add_Click({
    $idx = $script:dgvOverrides.CurrentRow.Index
    if ($idx -ge 0 -and $idx -lt ($script:overridesList.Count - 1)) {
        $item = $script:overridesList[$idx]
        $script:overridesList.RemoveAt($idx)
        $script:overridesList.Insert($idx + 1, $item)
        Refresh-OverridesGrid
        $script:dgvOverrides.Rows[$idx + 1].Selected = $true
        Set-Dirty
    }
})
$tabOverrides.Controls.Add($btnMoveDown)
#endregion Tab 3

#region Tab 4 - Credentials
$tabCredentials = New-Object System.Windows.Forms.TabPage
$tabCredentials.Text = 'Credentials'
$tabControl.TabPages.Add($tabCredentials)

# Create Credential
$grpCreateCred = New-Object System.Windows.Forms.GroupBox
$grpCreateCred.Text = 'Create Credential'
$grpCreateCred.Location = [System.Drawing.Point]::new(10, 10)
$grpCreateCred.Size = [System.Drawing.Size]::new(440, 160)
$tabCredentials.Controls.Add($grpCreateCred)

$y = 25
$script:txtCredName = New-LabeledControl $grpCreateCred 'Name:' 10 $y -ControlWidth 250
$y += 30
$script:txtCredUser = New-LabeledControl $grpCreateCred 'Username:' 10 $y -ControlWidth 250
$y += 30
$script:txtCredPass = New-LabeledControl $grpCreateCred 'Password:' 10 $y -ControlWidth 250
$script:txtCredPass.UseSystemPasswordChar = $true

$btnCreateCred = New-Object System.Windows.Forms.Button
$btnCreateCred.Text = 'Create Credential File'
$btnCreateCred.Location = [System.Drawing.Point]::new(10, 120)
$btnCreateCred.Size = [System.Drawing.Size]::new(200, 30)
$btnCreateCred.Add_Click({
    $name = $script:txtCredName.Text.Trim()
    $pass = $script:txtCredPass.Text
    if (-not $name) {
        [System.Windows.Forms.MessageBox]::Show('Please enter a file name.', 'Error', 'OK', 'Error')
        return
    }
    if (-not $pass) {
        [System.Windows.Forms.MessageBox]::Show('Please enter a password.', 'Error', 'OK', 'Error')
        return
    }
    if (-not (Test-Path $script:storeDir)) {
        New-Item $script:storeDir -ItemType Directory -Force | Out-Null
    }
    $filePath = Join-Path $script:storeDir "$name.txt"
    if (Test-Path $filePath) {
        [System.Windows.Forms.MessageBox]::Show('File name already exists. Choose a different name.', 'Error', 'OK', 'Error')
        return
    }
    try {
        $secure = ConvertTo-SecureString $pass -AsPlainText -Force
        $secure | ConvertFrom-SecureString | Out-File -FilePath $filePath -Force
        [System.Windows.Forms.MessageBox]::Show("Credential file created:`n$filePath", 'Success', 'OK', 'Information')
        $script:txtCredName.Text = ''
        $script:txtCredUser.Text = ''
        $script:txtCredPass.Text = ''
        Refresh-CredentialList
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Failed to create credential file:`n$($_.Exception.Message)", 'Error', 'OK', 'Error')
    }
})
$grpCreateCred.Controls.Add($btnCreateCred)

# Existing Credentials
$grpExistCred = New-Object System.Windows.Forms.GroupBox
$grpExistCred.Text = 'Existing Credentials'
$grpExistCred.Location = [System.Drawing.Point]::new(460, 10)
$grpExistCred.Size = [System.Drawing.Size]::new(460, 300)
$tabCredentials.Controls.Add($grpExistCred)

$script:lvCredentials = New-Object System.Windows.Forms.ListView
$script:lvCredentials.Location = [System.Drawing.Point]::new(10, 22)
$script:lvCredentials.Size = [System.Drawing.Size]::new(340, 265)
$script:lvCredentials.View = 'Details'
$script:lvCredentials.FullRowSelect = $true
[void]$script:lvCredentials.Columns.Add('File', 200)
[void]$script:lvCredentials.Columns.Add('Modified', 130)
$grpExistCred.Controls.Add($script:lvCredentials)

$btnRefreshCred = New-Object System.Windows.Forms.Button
$btnRefreshCred.Text = 'Refresh'
$btnRefreshCred.Location = [System.Drawing.Point]::new(360, 22)
$btnRefreshCred.Size = [System.Drawing.Size]::new(90, 30)
$btnRefreshCred.Add_Click({ Refresh-CredentialList })
$grpExistCred.Controls.Add($btnRefreshCred)

$btnDeleteCred = New-Object System.Windows.Forms.Button
$btnDeleteCred.Text = 'Delete'
$btnDeleteCred.Location = [System.Drawing.Point]::new(360, 58)
$btnDeleteCred.Size = [System.Drawing.Size]::new(90, 30)
$btnDeleteCred.Add_Click({
    if ($script:lvCredentials.SelectedItems.Count -gt 0) {
        $fileName = $script:lvCredentials.SelectedItems[0].Text
        $filePath = Join-Path $script:storeDir $fileName
        $answer = [System.Windows.Forms.MessageBox]::Show(
            "Delete credential file '$fileName'?", 'Confirm', 'YesNo', 'Warning')
        if ($answer -eq 'Yes') {
            Remove-Item $filePath -Force -ErrorAction SilentlyContinue
            Refresh-CredentialList
        }
    }
})
$grpExistCred.Controls.Add($btnDeleteCred)

function Refresh-CredentialList {
    $script:lvCredentials.Items.Clear()
    if (Test-Path $script:storeDir) {
        Get-ChildItem $script:storeDir -Filter '*.txt' | ForEach-Object {
            $item = New-Object System.Windows.Forms.ListViewItem($_.Name)
            [void]$item.SubItems.Add($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
            [void]$script:lvCredentials.Items.Add($item)
        }
    }
}
#endregion Tab 4

#region Plugin Tabs
function New-PluginTab {
    param([string]$PluginName)
    $def = $script:pluginDefinitions[$PluginName]

    $tab = New-Object System.Windows.Forms.TabPage
    $tab.Text = $PluginName
    $tab.AutoScroll = $true

    $grp = New-Object System.Windows.Forms.GroupBox
    $grp.Text = "$PluginName Plugin Configuration"
    $grp.Location = [System.Drawing.Point]::new(10, 10)
    $grp.Size = [System.Drawing.Size]::new(900, 25 + ($def.Controls.Count * 30) + 20)
    $tab.Controls.Add($grp)

    $script:pluginControls[$PluginName] = @{}
    $y = 25

    foreach ($ctrlDef in $def.Controls) {
        $key = $ctrlDef.Key
        $ctrl = $null

        switch ($ctrlDef.Type) {
            'Bool' {
                $ctrl = New-LabeledControl $grp $ctrlDef.Label 10 $y -ControlType 'CheckBox'
            }
            'Int' {
                $props = @{ Min = 0; Max = 99999; Value = 0 }
                if ($ctrlDef.ContainsKey('Min')) { $props.Min = $ctrlDef.Min }
                if ($ctrlDef.ContainsKey('Max')) { $props.Max = $ctrlDef.Max }
                $ctrl = New-LabeledControl $grp $ctrlDef.Label 10 $y -ControlType 'NumericUpDown' -Props $props
            }
            'String' {
                $ctrl = New-LabeledControl $grp $ctrlDef.Label 10 $y -ControlWidth 400
            }
            'Combo' {
                $ctrl = New-LabeledControl $grp $ctrlDef.Label 10 $y -ControlType 'ComboBox' -ControlWidth 150 -Props @{ Items = $ctrlDef.Items }
            }
            'Array' {
                $ctrl = New-LabeledControl $grp $ctrlDef.Label 10 $y -ControlWidth 400
            }
        }

        if ($ctrl) {
            $script:pluginControls[$PluginName][$key] = $ctrl
        }
        $y += 30
    }

    # Plugin save button
    $btnPluginSave = New-Object System.Windows.Forms.Button
    $btnPluginSave.Text = "Save $PluginName Config"
    $btnPluginSave.Location = [System.Drawing.Point]::new(10, $y + 20)
    $btnPluginSave.Size = [System.Drawing.Size]::new(200, 30)
    $btnPluginSave.Tag = $PluginName
    $btnPluginSave.Add_Click({
        param($sender)
        $pn = $sender.Tag
        Save-PluginConfig $pn
        [System.Windows.Forms.MessageBox]::Show("$pn plugin config saved.", 'Saved', 'OK', 'Information')
    })
    $tab.Controls.Add($btnPluginSave)

    return $tab
}

# Create a tab for each plugin
foreach ($pluginName in $script:pluginDefinitions.Keys) {
    $pluginTab = New-PluginTab $pluginName
    $tabControl.TabPages.Add($pluginTab)
}
#endregion Plugin Tabs

#region Form Init
# Load main config
if (Load-Config $script:currentConfigPath) {
    Populate-Controls
}

# Load plugin configs
foreach ($pName in $script:pluginDefinitions.Keys) {
    Load-PluginConfig $pName
    Populate-PluginControls $pName
}

# Load credential list
Refresh-CredentialList

Update-StatusBar

$mainForm.Add_Shown({ $mainForm.Activate() })
[void]$mainForm.ShowDialog()
#endregion Form Init

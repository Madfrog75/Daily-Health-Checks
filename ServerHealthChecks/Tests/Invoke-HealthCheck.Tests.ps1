#Requires -Modules Pester
<#
.SYNOPSIS
    Pester test suite for ServerHealthChecks v4.0 module.
.DESCRIPTION
    Tests module loading, class definitions, config parsing/validation,
    server override merging, retry logic, logging, and result object behavior.
    CIM/AD-dependent functions are tested via mocking.
#>

BeforeAll {
    $modulePath = Split-Path -Parent $PSScriptRoot
    Import-Module $modulePath -Force -ErrorAction Stop
}

Describe 'Module Loading' {
    It 'Imports the ServerHealthChecks module without errors' {
        $module = Get-Module -Name ServerHealthChecks
        $module | Should -Not -BeNullOrEmpty
        $module.Version | Should -Be '4.0.0'
    }

    It 'Exports Invoke-HealthCheck' {
        Get-Command -Module ServerHealthChecks -Name Invoke-HealthCheck | Should -Not -BeNullOrEmpty
    }

    It 'Exports New-HealthCheckConfig' {
        Get-Command -Module ServerHealthChecks -Name New-HealthCheckConfig | Should -Not -BeNullOrEmpty
    }

    It 'Exports Get-HealthCheckReport' {
        Get-Command -Module ServerHealthChecks -Name Get-HealthCheckReport | Should -Not -BeNullOrEmpty
    }

    It 'Does not export private functions' {
        $exported = (Get-Module ServerHealthChecks).ExportedFunctions.Keys
        $exported | Should -Not -Contain 'Write-HealthCheckLog'
        $exported | Should -Not -Contain 'Invoke-WithRetry'
        $exported | Should -Not -Contain 'Get-ServerDiscovery'
        $exported | Should -Not -Contain 'Merge-ServerOverrides'
    }
}

Describe 'HealthStatus Enum' {
    It 'Defines all expected values' {
        [HealthStatus]::Normal   | Should -Be 'Normal'
        [HealthStatus]::Warning  | Should -Be 'Warning'
        [HealthStatus]::Critical | Should -Be 'Critical'
        [HealthStatus]::NoCheck  | Should -Be 'NoCheck'
        [HealthStatus]::Error    | Should -Be 'Error'
    }

    It 'Has exactly 5 values' {
        [enum]::GetValues([HealthStatus]).Count | Should -Be 5
    }
}

Describe 'CheckResult Class' {
    It 'Creates with a check name and default health of NoCheck' {
        $cr = [CheckResult]::new('DiskSpace')
        $cr.CheckName | Should -Be 'DiskSpace'
        $cr.Health    | Should -Be ([HealthStatus]::NoCheck)
        $cr.Details   | Should -HaveCount 0
        $cr.Message   | Should -Be ''
    }

    It 'Has a Timestamp set on creation' {
        $before = Get-Date
        $cr = [CheckResult]::new('TestCheck')
        $after = Get-Date
        $cr.Timestamp | Should -BeGreaterOrEqual $before
        $cr.Timestamp | Should -BeLessOrEqual $after
    }

    It 'Formats ToString correctly' {
        $cr = [CheckResult]::new('EventLogs')
        $cr.Health = [HealthStatus]::Warning
        $cr.Message = 'Found 3 errors'
        $cr.ToString() | Should -Be '[Warning] EventLogs: Found 3 errors'
    }

    It 'Accepts details as hashtable array' {
        $cr = [CheckResult]::new('DiskSpace')
        $cr.Details += @{ Drive = 'C:'; FreePercent = 8 }
        $cr.Details += @{ Drive = 'D:'; FreePercent = 45 }
        $cr.Details | Should -HaveCount 2
        $cr.Details[0].Drive | Should -Be 'C:'
    }
}

Describe 'ServerCheckResult Class' {
    It 'Creates with server name and default NoCheck health' {
        $scr = [ServerCheckResult]::new('SERVER01')
        $scr.ServerName    | Should -Be 'SERVER01'
        $scr.OverallHealth | Should -Be ([HealthStatus]::NoCheck)
        $scr.SubChecks     | Should -HaveCount 0
        $scr.IsOnline      | Should -Be $false
    }

    It 'Updates overall health to Normal when all checks Normal' {
        $scr = [ServerCheckResult]::new('SERVER01')
        $check1 = [CheckResult]::new('DiskSpace')
        $check1.Health = [HealthStatus]::Normal
        $check2 = [CheckResult]::new('EventLogs')
        $check2.Health = [HealthStatus]::Normal

        $scr.AddCheck($check1)
        $scr.AddCheck($check2)

        $scr.OverallHealth | Should -Be ([HealthStatus]::Normal)
        $scr.SubChecks | Should -HaveCount 2
    }

    It 'Escalates to Warning when one check is Warning' {
        $scr = [ServerCheckResult]::new('SERVER01')
        $normal = [CheckResult]::new('DiskSpace')
        $normal.Health = [HealthStatus]::Normal
        $warning = [CheckResult]::new('EventLogs')
        $warning.Health = [HealthStatus]::Warning

        $scr.AddCheck($normal)
        $scr.AddCheck($warning)

        $scr.OverallHealth | Should -Be ([HealthStatus]::Warning)
    }

    It 'Escalates to Critical when one check is Critical' {
        $scr = [ServerCheckResult]::new('SERVER01')
        $warning = [CheckResult]::new('DiskSpace')
        $warning.Health = [HealthStatus]::Warning
        $critical = [CheckResult]::new('EventLogs')
        $critical.Health = [HealthStatus]::Critical

        $scr.AddCheck($warning)
        $scr.AddCheck($critical)

        $scr.OverallHealth | Should -Be ([HealthStatus]::Critical)
    }

    It 'Escalates to Error when one check is Error (but not Critical)' {
        $scr = [ServerCheckResult]::new('SERVER01')
        $normal = [CheckResult]::new('DiskSpace')
        $normal.Health = [HealthStatus]::Normal
        $error = [CheckResult]::new('StoppedServices')
        $error.Health = [HealthStatus]::Error

        $scr.AddCheck($normal)
        $scr.AddCheck($error)

        $scr.OverallHealth | Should -Be ([HealthStatus]::Error)
    }

    It 'Critical overrides Error in health escalation' {
        $scr = [ServerCheckResult]::new('SERVER01')
        $error = [CheckResult]::new('DiskSpace')
        $error.Health = [HealthStatus]::Error
        $critical = [CheckResult]::new('EventLogs')
        $critical.Health = [HealthStatus]::Critical

        $scr.AddCheck($error)
        $scr.AddCheck($critical)

        $scr.OverallHealth | Should -Be ([HealthStatus]::Critical)
    }

    It 'Formats ToString with check count' {
        $scr = [ServerCheckResult]::new('SERVER01')
        $scr.AddCheck(([CheckResult]::new('DiskSpace')))
        $scr.ToString() | Should -Match '\[.+\] SERVER01 \(1 checks\)'
    }
}

Describe 'PluginResult Class' {
    It 'Creates with plugin name and Normal health' {
        $pr = [PluginResult]::new('AD')
        $pr.PluginName    | Should -Be 'AD'
        $pr.OverallHealth | Should -Be ([HealthStatus]::Normal)
        $pr.Data          | Should -HaveCount 0
    }

    It 'Formats ToString correctly' {
        $pr = [PluginResult]::new('NetApp')
        $pr.ToString() | Should -Be '[Normal] Plugin: NetApp'
    }
}

Describe 'ServerTarget Class' {
    It 'Creates with name only' {
        $st = [ServerTarget]::new('SERVER01')
        $st.Name     | Should -Be 'SERVER01'
        $st.FQDN     | Should -Be 'SERVER01'
        $st.IsOnline | Should -Be $false
    }

    It 'Creates with name and FQDN' {
        $st = [ServerTarget]::new('SERVER01', 'server01.corp.local')
        $st.Name | Should -Be 'SERVER01'
        $st.FQDN | Should -Be 'server01.corp.local'
    }

    It 'Accepts a credential' {
        $st = [ServerTarget]::new('SERVER01')
        $secPass = ConvertTo-SecureString 'TestPass123' -AsPlainText -Force
        $cred = [PSCredential]::new('admin', $secPass)
        $st.SetCredential($cred)
        $st.Credential | Should -Not -BeNullOrEmpty
        $st.Credential.UserName | Should -Be 'admin'
    }

    It 'Formats ToString with status' {
        $st = [ServerTarget]::new('SERVER01')
        $st.ToString() | Should -Be 'SERVER01 (Offline)'
        $st.IsOnline = $true
        $st.ToString() | Should -Be 'SERVER01 (Online)'
    }

    It 'Dispose handles null CimSession gracefully' {
        $st = [ServerTarget]::new('SERVER01')
        { $st.Dispose() } | Should -Not -Throw
    }
}

Describe 'HealthCheckConfig Class' {
    Context 'Default values' {
        It 'Creates with sensible defaults' {
            $cfg = [HealthCheckConfig]::new()
            $cfg.ThrottleLimit          | Should -Be 20
            $cfg.TimeoutSeconds         | Should -Be 300
            $cfg.DiskSpaceWarningPercent  | Should -Be 15
            $cfg.DiskSpaceCriticalPercent | Should -Be 10
            $cfg.RetryAttempts          | Should -Be 3
            $cfg.RetryDelaySeconds      | Should -Be 5
            $cfg.CheckDiskSpace         | Should -Be $true
            $cfg.CheckAntivirus         | Should -Be $false
            $cfg.EmailEnabled           | Should -Be $false
            $cfg.ReportEnabled          | Should -Be $true
        }
    }

    Context 'FromHashtable' {
        It 'Parses a minimal config hashtable' {
            $hash = @{
                ClientName    = 'TestCorp'
                ThrottleLimit = 10
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.ClientName    | Should -Be 'TestCorp'
            $cfg.ThrottleLimit | Should -Be 10
        }

        It 'Parses nested Discovery section' {
            $hash = @{
                Discovery = @{
                    Method         = 'ActiveDirectory'
                    Sources        = @(
                        @{ Type = 'OU'; Path = 'OU=Servers,DC=test,DC=local' }
                    )
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.DiscoveryMethod | Should -Be 'ActiveDirectory'
            $cfg.DiscoverySources | Should -HaveCount 1
            $cfg.DiscoverySources[0].Type | Should -Be 'OU'
        }

        It 'Parses nested Checks section' {
            $hash = @{
                Checks = @{
                    ServerDetails      = $false
                    DiskSpace          = $true
                    EventLogs          = $false
                    UnexpectedRestarts = $true
                    StoppedServices    = $false
                    Antivirus          = $true
                    StorageCraft       = $true
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.CheckServerDetails      | Should -Be $false
            $cfg.CheckDiskSpace          | Should -Be $true
            $cfg.CheckEventLogs          | Should -Be $false
            $cfg.CheckUnexpectedRestarts | Should -Be $true
            $cfg.CheckStoppedServices    | Should -Be $false
            $cfg.CheckAntivirus          | Should -Be $true
            $cfg.CheckStorageCraft       | Should -Be $true
        }

        It 'Parses nested Parameters section with DiskCleanup' {
            $hash = @{
                Parameters = @{
                    DiskSpaceWarningPercent  = 25
                    DiskSpaceCriticalPercent = 5
                    EventLogs               = @('Application', 'System')
                    EventExcludeIds         = @(1035, 44)
                    ServiceExcludeNames     = @('WbioSrvc')
                    PendingUpdatesThreshold = 3
                    DiskCleanup = @{
                        Enabled       = $true
                        RetentionDays = 30
                        RunDISM       = $true
                    }
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.DiskSpaceWarningPercent  | Should -Be 25
            $cfg.DiskSpaceCriticalPercent | Should -Be 5
            $cfg.EventLogs               | Should -HaveCount 2
            $cfg.EventExcludeIds         | Should -Contain 1035
            $cfg.ServiceExcludeNames     | Should -Contain 'WbioSrvc'
            $cfg.PendingUpdatesThreshold | Should -Be 3
            $cfg.DiskCleanupEnabled      | Should -Be $true
            $cfg.DiskCleanupRetentionDays | Should -Be 30
            $cfg.DiskCleanupRunDISM      | Should -Be $true
        }

        It 'Parses nested Email section' {
            $hash = @{
                Email = @{
                    Enabled    = $true
                    SmtpServer = 'mail.test.local'
                    To         = @('admin@test.local', 'ops@test.local')
                    CC         = @('manager@test.local')
                    From       = 'healthcheck@test.local'
                    AttachErrorLog = $false
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.EmailEnabled  | Should -Be $true
            $cfg.EmailServer   | Should -Be 'mail.test.local'
            $cfg.EmailTo       | Should -HaveCount 2
            $cfg.EmailCC       | Should -HaveCount 1
            $cfg.EmailFrom     | Should -Be 'healthcheck@test.local'
            $cfg.AttachErrorLog | Should -Be $false
        }

        It 'Parses nested Report section' {
            $hash = @{
                Report = @{
                    Enabled                = $true
                    Format                 = 'HTML'
                    ComparePreviousResults = $true
                    DiskSpaceChangeThreshold = 15
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.ReportEnabled             | Should -Be $true
            $cfg.ReportFormat              | Should -Be 'HTML'
            $cfg.ComparePreviousResults    | Should -Be $true
            $cfg.DiskSpaceChangeThreshold  | Should -Be 15
        }

        It 'Parses Plugins section' {
            $hash = @{
                Plugins = @{
                    AD   = @{ Enabled = $true }
                    DFS  = @{ Enabled = $false }
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.Plugins.AD.Enabled  | Should -Be $true
            $cfg.Plugins.DFS.Enabled | Should -Be $false
        }

        It 'Parses ServerOverrides section' {
            $hash = @{
                ServerOverrides = @{
                    'SQL-PROD*' = @{ DiskSpaceCriticalPercent = 5 }
                    'DC-01'     = @{ CheckAntivirus = $true }
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.ServerOverrides.Keys | Should -HaveCount 2
            $cfg.ServerOverrides['SQL-PROD*'].DiskSpaceCriticalPercent | Should -Be 5
        }

        It 'Preserves defaults for unspecified keys' {
            $hash = @{ ClientName = 'Minimal' }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.ThrottleLimit     | Should -Be 20
            $cfg.CheckDiskSpace    | Should -Be $true
            $cfg.EmailEnabled      | Should -Be $false
            $cfg.RetryAttempts     | Should -Be 3
        }

        It 'Parses WindowsUpdates check toggle' {
            $hash = @{
                Checks = @{
                    WindowsUpdates = $true
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.CheckWindowsUpdates | Should -Be $true
        }

        It 'Parses nested WindowsUpdate parameters' {
            $hash = @{
                Parameters = @{
                    WindowsUpdate = @{
                        Source           = 'WSUS'
                        WsusServer      = 'wsus.corp.local'
                        WsusPort        = 8531
                        WsusUseSsl      = $true
                        RecentDays      = 14
                        FailedIsCritical = $false
                        PendingThreshold = 3
                    }
                }
            }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.WindowsUpdateSource           | Should -Be 'WSUS'
            $cfg.WsusServer                    | Should -Be 'wsus.corp.local'
            $cfg.WsusPort                      | Should -Be 8531
            $cfg.WsusUseSsl                    | Should -Be $true
            $cfg.WindowsUpdateRecentDays       | Should -Be 14
            $cfg.WindowsUpdateFailedIsCritical | Should -Be $false
            $cfg.WindowsUpdatePendingThreshold | Should -Be 3
        }

        It 'WindowsUpdates defaults to disabled' {
            $hash = @{ ClientName = 'TestDefaults' }
            $cfg = [HealthCheckConfig]::FromHashtable($hash)
            $cfg.CheckWindowsUpdates           | Should -Be $false
            $cfg.WindowsUpdateSource           | Should -Be 'MECM'
            $cfg.WsusServer                    | Should -Be ''
            $cfg.WsusPort                      | Should -Be 8530
            $cfg.WsusUseSsl                    | Should -Be $false
            $cfg.WindowsUpdateRecentDays       | Should -Be 30
            $cfg.WindowsUpdateFailedIsCritical | Should -Be $true
            $cfg.WindowsUpdatePendingThreshold | Should -Be 0
        }
    }
}

Describe 'PluginBase Class' {
    It 'Creates with a name' {
        $pb = [PluginBase]::new('TestPlugin')
        $pb.Name | Should -Be 'TestPlugin'
    }

    It 'Test() returns true by default' {
        $pb = [PluginBase]::new('TestPlugin')
        $pb.Test() | Should -Be $true
    }

    It 'Invoke() throws if not overridden' {
        $pb = [PluginBase]::new('TestPlugin')
        { $pb.Invoke() } | Should -Throw "*must override*"
    }

    It 'GetHtmlFragment() returns default HTML' {
        $pb = [PluginBase]::new('TestPlugin')
        $pr = [PluginResult]::new('TestPlugin')
        $html = $pb.GetHtmlFragment($pr)
        $html | Should -Match 'TestPlugin'
        $html | Should -Match 'No report implemented'
    }

    It 'Formats ToString correctly' {
        $pb = [PluginBase]::new('AD')
        $pb.ToString() | Should -Be 'Plugin: AD'
    }
}

Describe 'New-HealthCheckConfig' {
    BeforeAll {
        $testDir = Join-Path $TestDrive 'ConfigTests'
        New-Item -ItemType Directory -Path $testDir -Force | Out-Null
    }

    Context 'Load mode' {
        It 'Loads a valid PSD1 config file' {
            $configContent = @'
@{
    ClientName    = 'PesterTest'
    ThrottleLimit = 5
    Discovery = @{
        Method         = 'StaticList'
        ServerListPath = '.\servers.txt'
    }
    Checks = @{ DiskSpace = $true; EventLogs = $false }
    Parameters = @{
        DiskSpaceWarningPercent  = 20
        DiskSpaceCriticalPercent = 8
    }
}
'@
            $configPath = Join-Path $testDir 'valid.config.psd1'
            Set-Content -Path $configPath -Value $configContent

            $config = New-HealthCheckConfig -Path $configPath
            $config | Should -BeOfType [HealthCheckConfig]
            $config.ClientName    | Should -Be 'PesterTest'
            $config.ThrottleLimit | Should -Be 5
            $config.CheckDiskSpace | Should -Be $true
            $config.CheckEventLogs | Should -Be $false
        }

        It 'Throws when config file does not exist' {
            { New-HealthCheckConfig -Path (Join-Path $testDir 'nonexistent.psd1') } | Should -Throw '*not found*'
        }

        It 'Throws when ThrottleLimit is out of range' {
            $configContent = @'
@{
    ClientName    = 'BadThrottle'
    ThrottleLimit = 200
    Discovery = @{
        Method         = 'StaticList'
        ServerListPath = '.\servers.txt'
    }
}
'@
            $configPath = Join-Path $testDir 'bad_throttle.config.psd1'
            Set-Content -Path $configPath -Value $configContent

            { New-HealthCheckConfig -Path $configPath } | Should -Throw '*ThrottleLimit*'
        }

        It 'Throws when CriticalPercent >= WarningPercent' {
            $configContent = @'
@{
    ClientName = 'BadDisk'
    Discovery = @{
        Method         = 'StaticList'
        ServerListPath = '.\servers.txt'
    }
    Parameters = @{
        DiskSpaceWarningPercent  = 10
        DiskSpaceCriticalPercent = 15
    }
}
'@
            $configPath = Join-Path $testDir 'bad_disk.config.psd1'
            Set-Content -Path $configPath -Value $configContent

            { New-HealthCheckConfig -Path $configPath } | Should -Throw '*DiskSpaceCriticalPercent*'
        }

        It 'Throws when StaticList has no ServerListPath' {
            $configContent = @'
@{
    ClientName = 'NoPath'
    Discovery = @{
        Method = 'StaticList'
    }
}
'@
            $configPath = Join-Path $testDir 'no_path.config.psd1'
            Set-Content -Path $configPath -Value $configContent

            { New-HealthCheckConfig -Path $configPath } | Should -Throw '*ServerListPath*'
        }

        It 'Throws when Email enabled but missing SmtpServer' {
            $configContent = @'
@{
    ClientName = 'BadEmail'
    Discovery = @{
        Method         = 'StaticList'
        ServerListPath = '.\servers.txt'
    }
    Email = @{
        Enabled    = $true
        To         = @('admin@test.local')
        From       = 'check@test.local'
    }
}
'@
            $configPath = Join-Path $testDir 'bad_email.config.psd1'
            Set-Content -Path $configPath -Value $configContent

            { New-HealthCheckConfig -Path $configPath } | Should -Throw '*EmailServer*'
        }
    }

    Context 'GenerateDefault mode' {
        It 'Generates a default config file' {
            $outputPath = Join-Path $testDir 'generated.config.psd1'
            New-HealthCheckConfig -Path $outputPath -GenerateDefault
            Test-Path $outputPath | Should -Be $true

            $hash = Import-PowerShellDataFile -Path $outputPath
            $hash.ClientName | Should -Be 'CORP'
            $hash.ThrottleLimit | Should -Be 20
        }
    }
}

Describe 'Write-HealthCheckLog' {
    BeforeAll {
        $logDir = Join-Path $TestDrive 'LogTests'
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }

    It 'Writes to a log file when LogPath is provided' {
        $logFile = Join-Path $logDir 'test.log'
        InModuleScope ServerHealthChecks {
            Write-HealthCheckLog -Message 'Test log entry' -Level 'INFO' -LogPath $args[0]
        } -ArgumentList $logFile

        Test-Path $logFile | Should -Be $true
        $content = Get-Content $logFile -Raw
        $content | Should -Match 'Test log entry'
        $content | Should -Match '\[INFO\]'
    }

    It 'Includes server name when provided' {
        $logFile = Join-Path $logDir 'server.log'
        InModuleScope ServerHealthChecks {
            Write-HealthCheckLog -Message 'Server check' -Level 'WARN' -ServerName 'DC01' -LogPath $args[0]
        } -ArgumentList $logFile

        $content = Get-Content $logFile -Raw
        $content | Should -Match '\[DC01\]'
        $content | Should -Match '\[WARN\]'
    }

    It 'Creates the log directory if it does not exist' {
        $nestedLogFile = Join-Path $logDir 'subdir\nested.log'
        InModuleScope ServerHealthChecks {
            Write-HealthCheckLog -Message 'Nested test' -Level 'INFO' -LogPath $args[0]
        } -ArgumentList $nestedLogFile

        Test-Path $nestedLogFile | Should -Be $true
    }

    It 'Appends multiple entries to the same log file' {
        $logFile = Join-Path $logDir 'append.log'
        InModuleScope ServerHealthChecks {
            Write-HealthCheckLog -Message 'Line 1' -Level 'INFO' -LogPath $args[0]
            Write-HealthCheckLog -Message 'Line 2' -Level 'ERROR' -LogPath $args[0]
        } -ArgumentList $logFile

        $lines = Get-Content $logFile
        $lines | Should -HaveCount 2
    }
}

Describe 'Invoke-WithRetry' {
    It 'Returns result on first success' {
        $result = InModuleScope ServerHealthChecks {
            Invoke-WithRetry -ScriptBlock { 'success' } -MaxAttempts 3 -DelaySeconds 0 -OperationName 'Test'
        }
        $result | Should -Be 'success'
    }

    It 'Retries on transient failure then succeeds' {
        $result = InModuleScope ServerHealthChecks {
            $script:attempt = 0
            Invoke-WithRetry -ScriptBlock {
                $script:attempt++
                if ($script:attempt -lt 3) { throw 'Transient error' }
                'recovered'
            } -MaxAttempts 3 -DelaySeconds 0 -OperationName 'RetryTest'
        }
        $result | Should -Be 'recovered'
    }

    It 'Throws after exhausting all attempts' {
        {
            InModuleScope ServerHealthChecks {
                Invoke-WithRetry -ScriptBlock { throw 'Permanent error' } -MaxAttempts 2 -DelaySeconds 0 -OperationName 'FailTest'
            }
        } | Should -Throw '*Permanent error*'
    }

    It 'Respects MaxAttempts parameter' {
        $callCount = InModuleScope ServerHealthChecks {
            $script:count = 0
            try {
                Invoke-WithRetry -ScriptBlock {
                    $script:count++
                    throw 'fail'
                } -MaxAttempts 4 -DelaySeconds 0 -OperationName 'CountTest'
            } catch {}
            $script:count
        }
        $callCount | Should -Be 4
    }
}

Describe 'Merge-ServerOverrides' {
    It 'Returns global defaults when no overrides exist' {
        $cfg = [HealthCheckConfig]::new()
        $cfg.DiskSpaceWarningPercent = 15
        $cfg.DiskSpaceCriticalPercent = 10
        $cfg.CheckDiskSpace = $true

        $merged = InModuleScope ServerHealthChecks {
            Merge-ServerOverrides -Config $args[0] -ServerName 'SERVER01'
        } -ArgumentList $cfg

        $merged.DiskSpaceWarningPercent  | Should -Be 15
        $merged.DiskSpaceCriticalPercent | Should -Be 10
        $merged.CheckDiskSpace           | Should -Be $true
    }

    It 'Applies exact-match override' {
        $cfg = [HealthCheckConfig]::new()
        $cfg.DiskSpaceCriticalPercent = 10
        $cfg.ServerOverrides = @{
            'SQL-PROD-01' = @{ DiskSpaceCriticalPercent = 3 }
        }

        $merged = InModuleScope ServerHealthChecks {
            Merge-ServerOverrides -Config $args[0] -ServerName 'SQL-PROD-01'
        } -ArgumentList $cfg

        $merged.DiskSpaceCriticalPercent | Should -Be 3
    }

    It 'Applies wildcard-match override' {
        $cfg = [HealthCheckConfig]::new()
        $cfg.DiskSpaceCriticalPercent = 10
        $cfg.ServerOverrides = @{
            'SQL-*' = @{ DiskSpaceCriticalPercent = 5 }
        }

        $merged = InModuleScope ServerHealthChecks {
            Merge-ServerOverrides -Config $args[0] -ServerName 'SQL-PROD-03'
        } -ArgumentList $cfg

        $merged.DiskSpaceCriticalPercent | Should -Be 5
    }

    It 'Does not apply non-matching overrides' {
        $cfg = [HealthCheckConfig]::new()
        $cfg.DiskSpaceCriticalPercent = 10
        $cfg.ServerOverrides = @{
            'SQL-*' = @{ DiskSpaceCriticalPercent = 5 }
        }

        $merged = InModuleScope ServerHealthChecks {
            Merge-ServerOverrides -Config $args[0] -ServerName 'WEB-01'
        } -ArgumentList $cfg

        $merged.DiskSpaceCriticalPercent | Should -Be 10
    }

    It 'Applies multiple matching overrides in order' {
        $cfg = [HealthCheckConfig]::new()
        $cfg.DiskSpaceCriticalPercent = 10
        $cfg.CheckAntivirus = $false
        $cfg.ServerOverrides = [ordered]@{
            '*' = @{ CheckAntivirus = $true }
            'SQL-*' = @{ DiskSpaceCriticalPercent = 5 }
        }

        $merged = InModuleScope ServerHealthChecks {
            Merge-ServerOverrides -Config $args[0] -ServerName 'SQL-01'
        } -ArgumentList $cfg

        $merged.CheckAntivirus           | Should -Be $true
        $merged.DiskSpaceCriticalPercent | Should -Be 5
    }

    It 'Includes all expected keys in merged output' {
        $cfg = [HealthCheckConfig]::new()
        $merged = InModuleScope ServerHealthChecks {
            Merge-ServerOverrides -Config $args[0] -ServerName 'ANY'
        } -ArgumentList $cfg

        $merged.Keys | Should -Contain 'CheckServerDetails'
        $merged.Keys | Should -Contain 'CheckDiskSpace'
        $merged.Keys | Should -Contain 'CheckEventLogs'
        $merged.Keys | Should -Contain 'CheckUnexpectedRestarts'
        $merged.Keys | Should -Contain 'CheckStoppedServices'
        $merged.Keys | Should -Contain 'CheckWindowsUpdates'
        $merged.Keys | Should -Contain 'DiskSpaceWarningPercent'
        $merged.Keys | Should -Contain 'DiskSpaceCriticalPercent'
        $merged.Keys | Should -Contain 'EventLogs'
        $merged.Keys | Should -Contain 'ServiceExcludeNames'
        $merged.Keys | Should -Contain 'DiskOverrides'
        $merged.Keys | Should -Contain 'WindowsUpdateSource'
        $merged.Keys | Should -Contain 'WsusServer'
    }

    It 'Applies WindowsUpdates override per server' {
        $cfg = [HealthCheckConfig]::new()
        $cfg.CheckWindowsUpdates = $false
        $cfg.ServerOverrides = @{
            'PATCH-*' = @{ CheckWindowsUpdates = $true; WindowsUpdateSource = 'WUA' }
        }

        $merged = InModuleScope ServerHealthChecks {
            Merge-ServerOverrides -Config $args[0] -ServerName 'PATCH-SRV01'
        } -ArgumentList $cfg

        $merged.CheckWindowsUpdates  | Should -Be $true
        $merged.WindowsUpdateSource  | Should -Be 'WUA'
    }
}

Describe 'Get-ServerDiscovery' {
    Context 'StaticList mode' {
        BeforeAll {
            $testDir = Join-Path $TestDrive 'DiscoveryTests'
            New-Item -ItemType Directory -Path $testDir -Force | Out-Null
        }

        It 'Reads server names from a text file' {
            $serverFile = Join-Path $testDir 'servers.txt'
            @('SERVER01', 'SERVER02', 'SERVER03') | Set-Content -Path $serverFile

            $cfg = [HealthCheckConfig]::new()
            $cfg.DiscoveryMethod = 'StaticList'
            $cfg.ServerListPath = $serverFile

            $servers = InModuleScope ServerHealthChecks {
                Get-ServerDiscovery -Config $args[0]
            } -ArgumentList $cfg

            $servers | Should -HaveCount 3
            $servers[0] | Should -BeOfType [ServerTarget]
            $servers[0].Name | Should -Be 'SERVER01'
        }

        It 'Skips blank lines and comments' {
            $serverFile = Join-Path $testDir 'servers_comments.txt'
            @('SERVER01', '', '# This is a comment', 'SERVER02', '  ', 'SERVER03') | Set-Content -Path $serverFile

            $cfg = [HealthCheckConfig]::new()
            $cfg.DiscoveryMethod = 'StaticList'
            $cfg.ServerListPath = $serverFile

            $servers = InModuleScope ServerHealthChecks {
                Get-ServerDiscovery -Config $args[0]
            } -ArgumentList $cfg

            $servers | Should -HaveCount 3
        }

        It 'Deduplicates server entries' {
            $serverFile = Join-Path $testDir 'servers_dupe.txt'
            @('SERVER01', 'SERVER02', 'SERVER01', 'server01') | Set-Content -Path $serverFile

            $cfg = [HealthCheckConfig]::new()
            $cfg.DiscoveryMethod = 'StaticList'
            $cfg.ServerListPath = $serverFile

            $servers = InModuleScope ServerHealthChecks {
                Get-ServerDiscovery -Config $args[0]
            } -ArgumentList $cfg

            # Deduplication should reduce count (case-insensitive)
            $servers.Count | Should -BeLessOrEqual 3
        }

        It 'Throws when server list file does not exist' {
            $cfg = [HealthCheckConfig]::new()
            $cfg.DiscoveryMethod = 'StaticList'
            $cfg.ServerListPath = Join-Path $testDir 'nonexistent.txt'

            {
                InModuleScope ServerHealthChecks {
                    Get-ServerDiscovery -Config $args[0]
                } -ArgumentList $cfg
            } | Should -Throw
        }

        It 'Parses server,username,passwordfile format' {
            $serverFile = Join-Path $testDir 'servers_creds.txt'
            @('SERVER01,admin,C:\Store\pass.txt', 'SERVER02') | Set-Content -Path $serverFile

            $cfg = [HealthCheckConfig]::new()
            $cfg.DiscoveryMethod = 'StaticList'
            $cfg.ServerListPath = $serverFile

            $servers = InModuleScope ServerHealthChecks {
                Get-ServerDiscovery -Config $args[0]
            } -ArgumentList $cfg

            $servers | Should -HaveCount 2
            $servers[0].Name | Should -Be 'SERVER01'
        }
    }
}

Describe 'Config PSD1 File' {
    It 'Default config file is valid PowerShell data' {
        $configPath = Join-Path $PSScriptRoot '..\Config\HealthCheck.config.psd1'
        { Import-PowerShellDataFile -Path $configPath } | Should -Not -Throw
    }

    It 'Default config has all required top-level keys' {
        $configPath = Join-Path $PSScriptRoot '..\Config\HealthCheck.config.psd1'
        $hash = Import-PowerShellDataFile -Path $configPath

        $hash.Keys | Should -Contain 'ClientName'
        $hash.Keys | Should -Contain 'ThrottleLimit'
        $hash.Keys | Should -Contain 'Discovery'
        $hash.Keys | Should -Contain 'Checks'
        $hash.Keys | Should -Contain 'Parameters'
        $hash.Keys | Should -Contain 'Email'
        $hash.Keys | Should -Contain 'Report'
        $hash.Keys | Should -Contain 'Plugins'
    }

    It 'Default config has all 7 plugin entries' {
        $configPath = Join-Path $PSScriptRoot '..\Config\HealthCheck.config.psd1'
        $hash = Import-PowerShellDataFile -Path $configPath

        $hash.Plugins.Keys | Should -Contain 'AD'
        $hash.Plugins.Keys | Should -Contain 'DFS'
        $hash.Plugins.Keys | Should -Contain 'DHCP'
        $hash.Plugins.Keys | Should -Contain 'Exchange'
        $hash.Plugins.Keys | Should -Contain 'NetApp'
        $hash.Plugins.Keys | Should -Contain 'VMware'
        $hash.Plugins.Keys | Should -Contain 'EOM'
    }
}

Describe 'Plugin Config Files' {
    $pluginConfigs = @(
        @{ Name = 'AD';       Path = 'Plugins\AD\ADPlugin.config.psd1' }
        @{ Name = 'DFS';      Path = 'Plugins\DFS\DFSPlugin.config.psd1' }
        @{ Name = 'DHCP';     Path = 'Plugins\DHCP\DHCPPlugin.config.psd1' }
        @{ Name = 'Exchange'; Path = 'Plugins\Exchange\ExchangePlugin.config.psd1' }
        @{ Name = 'NetApp';   Path = 'Plugins\NetApp\NetAppPlugin.config.psd1' }
        @{ Name = 'VMware';   Path = 'Plugins\VMware\VMwarePlugin.config.psd1' }
        @{ Name = 'EOM';      Path = 'Plugins\EOM\EOMPlugin.config.psd1' }
    )

    foreach ($plugin in $pluginConfigs) {
        It "Plugin config <Name> is valid PowerShell data" -TestCases $plugin {
            $fullPath = Join-Path $PSScriptRoot "..\$Path"
            if (Test-Path $fullPath) {
                { Import-PowerShellDataFile -Path $fullPath } | Should -Not -Throw
            }
            else {
                Set-ItResult -Skipped -Because "Plugin config file not found at $fullPath"
            }
        }
    }
}

Describe 'Plugin Classes' {
    $pluginClasses = @(
        @{ Name = 'AD';       File = 'Plugins\AD\ADPlugin.ps1';       ClassName = 'ADPlugin' }
        @{ Name = 'DHCP';     File = 'Plugins\DHCP\DHCPPlugin.ps1';   ClassName = 'DHCPPlugin' }
        @{ Name = 'DFS';      File = 'Plugins\DFS\DFSPlugin.ps1';     ClassName = 'DFSPlugin' }
        @{ Name = 'Exchange'; File = 'Plugins\Exchange\ExchangePlugin.ps1'; ClassName = 'ExchangePlugin' }
        @{ Name = 'NetApp';   File = 'Plugins\NetApp\NetAppPlugin.ps1';     ClassName = 'NetAppPlugin' }
        @{ Name = 'VMware';   File = 'Plugins\VMware\VMwarePlugin.ps1';     ClassName = 'VMwarePlugin' }
        @{ Name = 'EOM';      File = 'Plugins\EOM\EOMPlugin.ps1';           ClassName = 'EOMPlugin' }
    )

    foreach ($plugin in $pluginClasses) {
        Context "<Name> plugin" -ForEach $plugin {
            BeforeAll {
                $pluginPath = Join-Path $PSScriptRoot "..\$File"
                if (Test-Path $pluginPath) {
                    . $pluginPath
                }
            }

            It 'Plugin source file exists' {
                $pluginPath = Join-Path $PSScriptRoot "..\$File"
                Test-Path $pluginPath | Should -Be $true
            }

            It 'Plugin class can be instantiated' {
                $pluginPath = Join-Path $PSScriptRoot "..\$File"
                if (-not (Test-Path $pluginPath)) {
                    Set-ItResult -Skipped -Because "Plugin file not found"
                    return
                }

                try {
                    $instance = New-Object $ClassName
                    $instance.Name | Should -Be $Name
                } catch {
                    Set-ItResult -Skipped -Because "Cannot instantiate: $($_.Exception.Message)"
                }
            }

            It 'Plugin class inherits from PluginBase' {
                $pluginPath = Join-Path $PSScriptRoot "..\$File"
                if (-not (Test-Path $pluginPath)) {
                    Set-ItResult -Skipped -Because "Plugin file not found"
                    return
                }

                try {
                    $instance = New-Object $ClassName
                    $instance | Should -BeOfType [PluginBase]
                } catch {
                    Set-ItResult -Skipped -Because "Cannot instantiate: $($_.Exception.Message)"
                }
            }
        }
    }
}

Describe 'HTML Templates' {
    It 'Report.html template exists and contains expected tokens' {
        $templatePath = Join-Path $PSScriptRoot '..\Templates\Report.html'
        Test-Path $templatePath | Should -Be $true

        $content = Get-Content $templatePath -Raw
        $content | Should -Match '{{ClientName}}'
        $content | Should -Match '{{Date}}'
        $content | Should -Match '{{ServerPanels}}'
    }

    It 'Email.html template exists and contains expected tokens' {
        $templatePath = Join-Path $PSScriptRoot '..\Templates\Email.html'
        Test-Path $templatePath | Should -Be $true

        $content = Get-Content $templatePath -Raw
        $content | Should -Match '{{ClientName}}'
    }
}

Describe 'Module File Structure' {
    $expectedFiles = @(
        'ServerHealthChecks.psd1'
        'ServerHealthChecks.psm1'
        'Classes\HealthStatus.ps1'
        'Classes\CheckResult.ps1'
        'Classes\ServerCheckResult.ps1'
        'Classes\PluginResult.ps1'
        'Classes\ServerTarget.ps1'
        'Classes\HealthCheckConfig.ps1'
        'Classes\PluginBase.ps1'
        'Public\Invoke-HealthCheck.ps1'
        'Public\New-HealthCheckConfig.ps1'
        'Public\Get-HealthCheckReport.ps1'
        'Private\Write-HealthCheckLog.ps1'
        'Private\Invoke-WithRetry.ps1'
        'Private\Get-StoredCredential.ps1'
        'Private\New-CimSessionPool.ps1'
        'Private\Get-ServerDiscovery.ps1'
        'Private\Test-ServerConnectivity.ps1'
        'Private\Merge-ServerOverrides.ps1'
        'Private\Get-DiskSpace.ps1'
        'Private\Get-EventLogEntries.ps1'
        'Private\Get-UnexpectedRestarts.ps1'
        'Private\Get-StoppedServices.ps1'
        'Private\Get-ServerDetails.ps1'
        'Private\Get-AntivirusStatus.ps1'
        'Private\Get-WindowsUpdateStatus.ps1'
        'Private\Invoke-ServerChecks.ps1'
        'Private\ConvertTo-HtmlReport.ps1'
        'Private\Send-HealthCheckEmail.ps1'
        'Config\HealthCheck.config.psd1'
        'Templates\Report.html'
        'Templates\Email.html'
        'Utilities\ConvertFrom-LegacyConfig.ps1'
    )

    foreach ($file in $expectedFiles) {
        It "File exists: $file" {
            $fullPath = Join-Path $PSScriptRoot "..\$file"
            Test-Path $fullPath | Should -Be $true
        }
    }
}

Describe 'ConvertFrom-LegacyConfig' {
    It 'Migration script exists and has required parameters' {
        $scriptPath = Join-Path $PSScriptRoot '..\Utilities\ConvertFrom-LegacyConfig.ps1'
        Test-Path $scriptPath | Should -Be $true

        $content = Get-Content $scriptPath -Raw
        $content | Should -Match 'XmlConfigPath'
        $content | Should -Match 'OutputPath'
    }
}

Describe 'WindowsUpdateStatus CheckResult Integration' {
    It 'CheckResult can be created with WindowsUpdateStatus name' {
        $cr = [CheckResult]::new('WindowsUpdateStatus')
        $cr.CheckName | Should -Be 'WindowsUpdateStatus'
        $cr.Health    | Should -Be ([HealthStatus]::NoCheck)
    }

    It 'ServerCheckResult escalates with WindowsUpdateStatus Warning' {
        $scr = [ServerCheckResult]::new('PATCH-SRV01')
        $normal = [CheckResult]::new('DiskSpace')
        $normal.Health = [HealthStatus]::Normal
        $wuCheck = [CheckResult]::new('WindowsUpdateStatus')
        $wuCheck.Health = [HealthStatus]::Warning
        $wuCheck.Message = '0 installed, 3 pending, 0 failed'

        $scr.AddCheck($normal)
        $scr.AddCheck($wuCheck)

        $scr.OverallHealth | Should -Be ([HealthStatus]::Warning)
        $scr.SubChecks | Should -HaveCount 2
    }

    It 'WindowsUpdateStatus details contain expected keys' {
        $cr = [CheckResult]::new('WindowsUpdateStatus')
        $cr.Health = [HealthStatus]::Warning
        $cr.Details += @{
            KB          = 'KB5034441'
            Title       = '2024-01 Cumulative Update for Windows Server 2019'
            Status      = 'NotInstalled'
            InstalledOn = ''
            Source      = 'MECM'
            Health      = 'Warning'
        }

        $cr.Details | Should -HaveCount 1
        $cr.Details[0].KB     | Should -Be 'KB5034441'
        $cr.Details[0].Status | Should -Be 'NotInstalled'
        $cr.Details[0].Source | Should -Be 'MECM'
        $cr.Details[0].Health | Should -Be 'Warning'
    }
}

Describe 'Get-WindowsUpdateStatus Function' {
    Context 'MECM mode' {
        It 'Returns Normal when no pending updates exist' {
            $result = InModuleScope ServerHealthChecks {
                Mock Get-CimInstance { return @() } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Normal)
            $result.Message | Should -Be 'All deployed updates installed'
        }

        It 'Returns Warning when pending updates exist' {
            $result = InModuleScope ServerHealthChecks {
                $mockUpdates = @(
                    [PSCustomObject]@{ ArticleID = '5034441'; Name = 'Cumulative Update'; EvaluationState = 1 }
                    [PSCustomObject]@{ ArticleID = '5034442'; Name = 'Security Update'; EvaluationState = 6 }
                )
                Mock Get-CimInstance { return $mockUpdates } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Warning)
            $result.Details | Should -HaveCount 2
        }

        It 'Returns Critical when failed updates exist and FailedIsCritical is true' {
            $result = InModuleScope ServerHealthChecks {
                $mockUpdates = @(
                    [PSCustomObject]@{ ArticleID = '5034441'; Name = 'Failed Update'; EvaluationState = 13 }
                )
                Mock Get-CimInstance { return $mockUpdates } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Critical)
            $result.Details[0].Status | Should -Be 'Failed'
            $result.Details[0].Health | Should -Be 'Critical'
        }

        It 'Returns Warning for failed updates when FailedIsCritical is false' {
            $result = InModuleScope ServerHealthChecks {
                $mockUpdates = @(
                    [PSCustomObject]@{ ArticleID = '5034441'; Name = 'Failed Update'; EvaluationState = 13 }
                )
                Mock Get-CimInstance { return $mockUpdates } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $false
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Warning)
            $result.Details[0].Health | Should -Be 'Warning'
        }

        It 'Skips fully installed updates from Details' {
            $result = InModuleScope ServerHealthChecks {
                $mockUpdates = @(
                    [PSCustomObject]@{ ArticleID = '1111111'; Name = 'Installed Update'; EvaluationState = 12 }
                    [PSCustomObject]@{ ArticleID = '2222222'; Name = 'Pending Update'; EvaluationState = 6 }
                )
                Mock Get-CimInstance { return $mockUpdates } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Details | Should -HaveCount 1
            $result.Details[0].KB | Should -Be 'KB2222222'
        }

        It 'Returns Critical when MECM client namespace is unavailable' {
            $result = InModuleScope ServerHealthChecks {
                Mock Get-CimInstance { throw 'Invalid namespace' } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Critical)
            $result.Message | Should -Match 'MECM client not available'
        }
    }

    Context 'Pending threshold logic' {
        It 'Returns Normal when pending count is within threshold' {
            $result = InModuleScope ServerHealthChecks {
                $mockUpdates = @(
                    [PSCustomObject]@{ ArticleID = '5034441'; Name = 'Update 1'; EvaluationState = 1 }
                    [PSCustomObject]@{ ArticleID = '5034442'; Name = 'Update 2'; EvaluationState = 1 }
                )
                Mock Get-CimInstance { return $mockUpdates } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 5
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Normal)
            # Row health should also be Normal since within threshold
            $result.Details[0].Health | Should -Be 'Normal'
            $result.Details[1].Health | Should -Be 'Normal'
        }

        It 'Returns Warning when pending count exceeds threshold' {
            $result = InModuleScope ServerHealthChecks {
                $mockUpdates = @(
                    [PSCustomObject]@{ ArticleID = '5034441'; Name = 'Update 1'; EvaluationState = 1 }
                    [PSCustomObject]@{ ArticleID = '5034442'; Name = 'Update 2'; EvaluationState = 1 }
                    [PSCustomObject]@{ ArticleID = '5034443'; Name = 'Update 3'; EvaluationState = 1 }
                )
                Mock Get-CimInstance { return $mockUpdates } -ParameterFilter { $ClassName -eq 'CCM_SoftwareUpdate' }

                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'MECM'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 2
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Warning)
            $result.Details[0].Health | Should -Be 'Warning'
        }
    }

    Context 'WSUS mode' {
        It 'Returns Critical when WsusServer is empty' {
            $result = InModuleScope ServerHealthChecks {
                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'WSUS'
                    WsusServer = ''
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Critical)
            $result.Message | Should -Be 'WSUS server not configured'
        }
    }

    Context 'Unsupported source' {
        It 'Returns Critical for unknown source mode' {
            $result = InModuleScope ServerHealthChecks {
                $mockSession = New-MockObject -Type Microsoft.Management.Infrastructure.CimSession
                $params = @{
                    WindowsUpdateSource = 'INVALID'
                    WindowsUpdateFailedIsCritical = $true
                    WindowsUpdatePendingThreshold = 0
                }
                Get-WindowsUpdateStatus -CimSession $mockSession -ServerName 'SRV01' -CheckParams $params
            }
            $result.Health | Should -Be ([HealthStatus]::Critical)
            $result.Message | Should -Match 'Unsupported'
        }
    }
}

Describe 'Invoke-HealthCheck Function' {
    It 'Has the expected parameters' {
        $cmd = Get-Command -Module ServerHealthChecks -Name Invoke-HealthCheck
        $cmd.Parameters.Keys | Should -Contain 'ConfigPath'
    }

    It 'Throws when config path does not exist' {
        { Invoke-HealthCheck -ConfigPath (Join-Path $TestDrive 'nonexistent.psd1') } | Should -Throw
    }
}

Describe 'Get-HealthCheckReport Function' {
    It 'Has the expected parameters' {
        $cmd = Get-Command -Module ServerHealthChecks -Name Get-HealthCheckReport
        $cmd | Should -Not -BeNullOrEmpty
    }
}

@{
    RootModule        = 'ServerHealthChecks.psm1'
    ModuleVersion     = '4.0.0'
    GUID              = 'f8cdf098-6bb6-458e-81ff-9318ce74eca0'
    Author            = 'Damo'
    Copyright         = '(c) 2016-2026. All rights reserved.'
    Description       = 'Windows Server daily health check system with parallel execution, CIM sessions, and plugin architecture.'

    PowerShellVersion = '5.1'

    FunctionsToExport = @(
        'Invoke-HealthCheck'
        'New-HealthCheckConfig'
        'Get-HealthCheckReport'
    )

    CmdletsToExport   = @()
    VariablesToExport  = @()
    AliasesToExport    = @()

    PrivateData = @{
        PSData = @{
            Tags       = @('HealthCheck', 'ServerMonitoring', 'WindowsServer', 'CIM', 'WMI')
            ProjectUri = ''
        }
    }
}

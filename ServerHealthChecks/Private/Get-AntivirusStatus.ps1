function Get-AntivirusStatus {
    <#
    .SYNOPSIS
        Check antivirus status via CIM StdRegProv registry queries.
    .DESCRIPTION
        Replaces v3.2's [WMIClass] StdRegProv approach with CIM Invoke-CimMethod.
        Supports McAfee, Trend Micro, Symantec Endpoint Protection (SEP),
        and Windows Defender.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [CimSession]$CimSession,

        [Parameter(Mandatory)]
        [string]$ServerName,

        [Parameter(Mandatory)]
        [hashtable]$CheckParams,

        [string]$LogPath
    )

    $result = [CheckResult]::new('Antivirus')
    $result.Health = [HealthStatus]::Normal

    $HKLM = [uint32]2147483650

    $details = @{
        Vendor           = $CheckParams.AntivirusVendor
        ProductName      = ''
        ClientVersion    = ''
        ClientVersionHealth = 'Normal'
        EngineVersion    = ''
        DefsVersion      = ''
        DefsDate         = ''
        DefsDateHealth   = 'Normal'
        Architecture     = ''
    }

    # Helper: read registry string value via CIM
    $getStringValue = {
        param([string]$SubKey, [string]$ValueName)
        $regResult = Invoke-CimMethod -Namespace 'root/default' -ClassName StdRegProv `
            -MethodName GetStringValue -Arguments @{ hDefKey = $HKLM; sSubKeyName = $SubKey; sValueName = $ValueName } `
            -CimSession $CimSession -ErrorAction Stop
        if ($regResult.ReturnValue -eq 0) { return $regResult.sValue }
        return $null
    }

    # Helper: read registry DWORD value via CIM
    $getDwordValue = {
        param([string]$SubKey, [string]$ValueName)
        $regResult = Invoke-CimMethod -Namespace 'root/default' -ClassName StdRegProv `
            -MethodName GetDWORDValue -Arguments @{ hDefKey = $HKLM; sSubKeyName = $SubKey; sValueName = $ValueName } `
            -CimSession $CimSession -ErrorAction Stop
        if ($regResult.ReturnValue -eq 0) { return $regResult.uValue }
        return $null
    }

    # Helper: check if registry key exists
    $testKey = {
        param([string]$SubKey)
        $regResult = Invoke-CimMethod -Namespace 'root/default' -ClassName StdRegProv `
            -MethodName EnumValues -Arguments @{ hDefKey = $HKLM; sSubKeyName = $SubKey } `
            -CimSession $CimSession -ErrorAction Stop
        return ($regResult.ReturnValue -eq 0)
    }

    try {
        switch ($CheckParams.AntivirusVendor) {
            'McAfee' {
                $subKeys = @(
                    @{ Key = 'SOFTWARE\Wow6432Node\McAfee\DesktopProtection'; Arch = '64bit' }
                    @{ Key = 'SOFTWARE\McAfee\DesktopProtection'; Arch = '32bit' }
                )

                $regKey = $null
                foreach ($sk in $subKeys) {
                    if (& $testKey $sk.Key) {
                        $regKey = $sk.Key
                        $details.Architecture = $sk.Arch
                        break
                    }
                }

                if (-not $regKey) {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = 'McAfee not installed'
                    $result.Details += $details
                    return $result
                }

                $details.ProductName = & $getStringValue $regKey 'Product'
                $details.ClientVersion = & $getStringValue $regKey 'szProductVer'

                # Engine key
                $engineKey = if ($details.Architecture -eq '64bit') { 'SOFTWARE\Wow6432Node\McAfee\AVEngine' } else { 'SOFTWARE\McAfee\AVEngine' }
                $engineMajor = & $getDwordValue $engineKey 'EngineVersionMajor'
                $engineMinor = & $getDwordValue $engineKey 'EngineVersionMinor'
                $details.EngineVersion = "$engineMajor.$engineMinor"
                $details.DefsVersion = [string](& $getDwordValue $engineKey 'AVDatVersion')
                $defsDateStr = & $getStringValue $engineKey 'AVDatDate'
                if ($defsDateStr -and $defsDateStr.Length -ge 10) {
                    $details.DefsDate = Get-Date -Year $defsDateStr.Substring(0,4) -Month $defsDateStr.Substring(5,2) -Day $defsDateStr.Substring(8,2) -Format 'd'
                }
            }

            'Trend' {
                $subKeys = @(
                    @{ Key = 'SOFTWARE\Wow6432Node\TrendMicro\PC-cillinNTCorp\CurrentVersion\Misc.'; Arch = '64bit' }
                    @{ Key = 'SOFTWARE\TrendMicro\PC-cillinNTCorp\CurrentVersion\Misc.'; Arch = '32bit' }
                )

                $regKey = $null
                foreach ($sk in $subKeys) {
                    if (& $testKey $sk.Key) {
                        $regKey = $sk.Key
                        $details.Architecture = $sk.Arch
                        break
                    }
                }

                if (-not $regKey) {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = 'Trend Micro not installed'
                    $result.Details += $details
                    return $result
                }

                $details.ProductName = & $getStringValue $regKey 'ProductName'
                $baseVersion = & $getStringValue $regKey 'ProgramVer'
                $buildNum = & $getDwordValue $regKey 'BuildNum'
                $details.ClientVersion = "$baseVersion.$buildNum"
                $details.EngineVersion = & $getStringValue $regKey 'VsApiNT-Ver'
                $details.DefsVersion = [string](& $getDwordValue $regKey 'PatternVer')
                $defsDateStr = & $getStringValue $regKey 'PatternDate'
                if ($defsDateStr -and $defsDateStr.Length -ge 8) {
                    $details.DefsDate = Get-Date -Year $defsDateStr.Substring(0,4) -Month $defsDateStr.Substring(4,2) -Day $defsDateStr.Substring(6,2) -Format 'd'
                }
            }

            'SEP' {
                $subKeys = @(
                    @{ Key = 'SOFTWARE\Wow6432Node\Symantec\Symantec Endpoint Protection'; Arch = '64bit' }
                    @{ Key = 'SOFTWARE\Symantec\Symantec Endpoint Protection'; Arch = '32bit' }
                )

                $regKey = $null
                foreach ($sk in $subKeys) {
                    if (& $testKey $sk.Key) {
                        $regKey = $sk.Key
                        $details.Architecture = $sk.Arch
                        break
                    }
                }

                if (-not $regKey) {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = 'SEP not installed'
                    $result.Details += $details
                    return $result
                }

                # Read CurrentVersion subkey
                $details.ProductName = 'Symantec Endpoint Protection'
                $currentVersionKey = "$regKey\CurrentVersion"
                $details.ClientVersion = & $getStringValue $currentVersionKey 'PRODUCTVERSION'

                # Defs from Shared Statistics key
                $statsKey = if ($details.Architecture -eq '64bit') {
                    'SOFTWARE\Wow6432Node\Symantec\SharedDefs\Statistics'
                } else {
                    'SOFTWARE\Symantec\SharedDefs\Statistics'
                }
                $defsDateStr = & $getStringValue $statsKey 'DefsDate'
                if ($defsDateStr) { $details.DefsDate = $defsDateStr }
            }

            'Defender' {
                try {
                    $defender = Get-CimInstance -Namespace 'root/Microsoft/Windows/Defender' `
                        -ClassName MSFT_MpComputerStatus -CimSession $CimSession -ErrorAction Stop

                    $details.ProductName = 'Windows Defender'
                    $details.EngineVersion = $defender.AMEngineVersion
                    $details.DefsVersion = $defender.AntivirusSignatureVersion
                    if ($defender.AntivirusSignatureLastUpdated) {
                        $details.DefsDate = $defender.AntivirusSignatureLastUpdated.ToString('d')
                    }
                }
                catch {
                    $result.Health = [HealthStatus]::Critical
                    $result.Message = 'Windows Defender not available'
                    $result.Details += $details
                    return $result
                }
            }

            default {
                $result.Health = [HealthStatus]::NoCheck
                $result.Message = "Unsupported AV vendor: $($CheckParams.AntivirusVendor)"
                $result.Details += $details
                return $result
            }
        }

        # Check definitions age (3 days is critical)
        if ($details.DefsDate -and $details.DefsDate -ne '') {
            try {
                $defsDateTime = Get-Date -Date $details.DefsDate
                if ($defsDateTime -lt (Get-Date).AddDays(-3)) {
                    $details.DefsDateHealth = 'Critical'
                    $result.Health = [HealthStatus]::Critical
                }
            }
            catch {
                Write-HealthCheckLog -Message "Could not parse defs date: $($details.DefsDate)" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
            }
        }

        # Check minimum version
        if ($CheckParams.AntivirusMinimumVersion -and $CheckParams.AntivirusMinimumVersion -ne '' -and $details.ClientVersion) {
            try {
                if ([version]$details.ClientVersion -lt [version]$CheckParams.AntivirusMinimumVersion) {
                    $details.ClientVersionHealth = 'Critical'
                    if ($result.Health -ne [HealthStatus]::Critical) { $result.Health = [HealthStatus]::Warning }
                }
            }
            catch {
                Write-HealthCheckLog -Message "Could not compare AV versions" -Level 'WARN' -ServerName $ServerName -LogPath $LogPath
            }
        }

        $result.Details += $details
        $result.Message = "$($details.ProductName) v$($details.ClientVersion)"
    }
    catch {
        $result.Health = [HealthStatus]::Critical
        $result.Message = "Failed: $($_.Exception.Message)"
        $result.Details += $details
        Write-HealthCheckLog -Message "Antivirus check failed: $($_.Exception.Message)" -Level 'ERROR' -ServerName $ServerName -LogPath $LogPath
    }

    return $result
}

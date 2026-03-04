function Get-StoredCredential {
    <#
    .SYNOPSIS
        Import PSCredential from an Export-Clixml file (DPAPI-protected).
    .DESCRIPTION
        Reads a PSCredential object previously exported with Export-Clixml.
        Also supports legacy Store/*.txt password files from v3.x (ConvertTo-SecureString format)
        when a username is provided.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [string]$UserName,

        [string]$LogPath
    )

    if (-not (Test-Path $Path)) {
        Write-HealthCheckLog -Message "Credential file not found: $Path" -Level 'ERROR' -LogPath $LogPath
        throw "Credential file not found: $Path"
    }

    $extension = [System.IO.Path]::GetExtension($Path).ToLower()

    try {
        if ($extension -eq '.xml') {
            # Modern Export-Clixml format
            $credential = Import-Clixml -Path $Path
            if ($credential -isnot [PSCredential]) {
                throw "File does not contain a PSCredential object: $Path"
            }
            Write-HealthCheckLog -Message "Loaded credential for '$($credential.UserName)' from $Path" -Level 'DEBUG' -LogPath $LogPath
            return $credential
        }
        else {
            # Legacy v3.x Store/*.txt format (ConvertTo-SecureString string)
            if (-not $UserName) {
                throw "UserName is required when loading legacy password files (.txt)"
            }
            $secureString = Get-Content -Path $Path | ConvertTo-SecureString
            $credential = New-Object System.Management.Automation.PSCredential($UserName, $secureString)
            Write-HealthCheckLog -Message "Loaded legacy credential for '$UserName' from $Path" -Level 'DEBUG' -LogPath $LogPath
            return $credential
        }
    }
    catch {
        Write-HealthCheckLog -Message "Failed to load credential from '$Path': $($_.Exception.Message)" -Level 'ERROR' -LogPath $LogPath
        throw
    }
}

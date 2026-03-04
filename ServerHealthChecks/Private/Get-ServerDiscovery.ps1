function Get-ServerDiscovery {
    <#
    .SYNOPSIS
        Build server target list from Active Directory or static file.
    .DESCRIPTION
        AD mode: queries OU paths and/or security groups with Get-ADComputer / Get-ADGroupMember.
        Static mode: reads text file (supports server,username,passwordfile format).
        Returns deduplicated, sorted [ServerTarget] objects.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [HealthCheckConfig]$Config,

        [string]$LogPath
    )

    $servers = @{}  # Hashtable for deduplication by name

    switch ($Config.DiscoveryMethod) {
        'ActiveDirectory' {
            Write-HealthCheckLog -Message "Discovering servers from Active Directory" -Level 'INFO' -LogPath $LogPath

            # Check AD module availability
            if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
                Write-HealthCheckLog -Message "ActiveDirectory module not available. Falling back to static list." -Level 'WARN' -LogPath $LogPath
                return (Get-StaticServerDiscovery -Config $Config -LogPath $LogPath)
            }

            Import-Module ActiveDirectory -ErrorAction Stop

            foreach ($source in $Config.DiscoverySources) {
                switch ($source.Type) {
                    'OU' {
                        Write-HealthCheckLog -Message "Querying OU: $($source.Path)" -Level 'INFO' -LogPath $LogPath
                        try {
                            $computers = Get-ADComputer -Filter 'OperatingSystem -like "*Server*"' -SearchBase $source.Path -Properties DNSHostName, OperatingSystem -ErrorAction Stop
                            foreach ($computer in $computers) {
                                $name = $computer.Name.ToUpper()
                                if (-not $servers.ContainsKey($name)) {
                                    $target = [ServerTarget]::new($name, $computer.DNSHostName)
                                    $servers[$name] = $target
                                }
                            }
                            Write-HealthCheckLog -Message "Found $($computers.Count) servers in OU" -Level 'INFO' -LogPath $LogPath
                        }
                        catch {
                            Write-HealthCheckLog -Message "Failed to query OU '$($source.Path)': $($_.Exception.Message)" -Level 'ERROR' -LogPath $LogPath
                        }
                    }
                    'Group' {
                        Write-HealthCheckLog -Message "Querying group: $($source.Name)" -Level 'INFO' -LogPath $LogPath
                        try {
                            $members = Get-ADGroupMember -Identity $source.Name -Recursive -ErrorAction Stop | Where-Object { $_.objectClass -eq 'computer' }
                            foreach ($member in $members) {
                                $computer = Get-ADComputer -Identity $member -Properties DNSHostName -ErrorAction SilentlyContinue
                                if ($computer) {
                                    $name = $computer.Name.ToUpper()
                                    if (-not $servers.ContainsKey($name)) {
                                        $target = [ServerTarget]::new($name, $computer.DNSHostName)
                                        $servers[$name] = $target
                                    }
                                }
                            }
                            Write-HealthCheckLog -Message "Found $($members.Count) members in group" -Level 'INFO' -LogPath $LogPath
                        }
                        catch {
                            Write-HealthCheckLog -Message "Failed to query group '$($source.Name)': $($_.Exception.Message)" -Level 'ERROR' -LogPath $LogPath
                        }
                    }
                }
            }
        }

        'StaticList' {
            return (Get-StaticServerDiscovery -Config $Config -LogPath $LogPath)
        }

        default {
            throw "Unknown discovery method: $($Config.DiscoveryMethod)"
        }
    }

    $result = $servers.Values | Sort-Object -Property Name
    Write-HealthCheckLog -Message "Discovery complete: $($result.Count) unique servers" -Level 'INFO' -LogPath $LogPath
    return $result
}

function Get-StaticServerDiscovery {
    <#
    .SYNOPSIS
        Parse static server list file. Supports legacy format: server,username,passwordfile
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [HealthCheckConfig]$Config,

        [string]$LogPath
    )

    $servers = @{}

    if (-not $Config.ServerListPath -or -not (Test-Path $Config.ServerListPath)) {
        Write-HealthCheckLog -Message "Server list file not found: $($Config.ServerListPath)" -Level 'ERROR' -LogPath $LogPath
        throw "Server list file not found: $($Config.ServerListPath)"
    }

    Write-HealthCheckLog -Message "Reading server list from: $($Config.ServerListPath)" -Level 'INFO' -LogPath $LogPath

    $lines = Get-Content -Path $Config.ServerListPath | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }

    foreach ($line in $lines) {
        $parts = $line.Trim().Split(',')
        $serverName = $parts[0].Trim().ToUpper()

        if (-not $servers.ContainsKey($serverName)) {
            $target = [ServerTarget]::new($serverName)

            # Handle legacy credential format: server,username,passwordfile
            if ($parts.Count -ge 3) {
                $userName = $parts[1].Trim()
                $passwordFile = $parts[2].Trim()
                $target.CredentialPath = $passwordFile
                $target.CredentialUserName = $userName
                try {
                    $credential = Get-StoredCredential -Path $passwordFile -UserName $userName -LogPath $LogPath
                    $target.SetCredential($credential)
                }
                catch {
                    Write-HealthCheckLog -Message "Failed to load credential for '$serverName': $($_.Exception.Message)" -Level 'WARN' -ServerName $serverName -LogPath $LogPath
                }
            }

            $servers[$serverName] = $target
        }
    }

    $result = $servers.Values | Sort-Object -Property Name
    Write-HealthCheckLog -Message "Static list loaded: $($result.Count) servers" -Level 'INFO' -LogPath $LogPath
    return $result
}

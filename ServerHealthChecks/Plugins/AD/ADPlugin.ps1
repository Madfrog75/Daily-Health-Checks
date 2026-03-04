class ADPlugin : PluginBase {

    ADPlugin() : base('AD') {
        $this.Description = 'Active Directory health checks'
    }

    [bool] Test() {
        return [bool](Get-Module -ListAvailable -Name ActiveDirectory)
    }

    [PluginResult] Invoke() {
        $result = [PluginResult]::new('AD')
        Import-Module ActiveDirectory -ErrorAction Stop

        $cfg = $this.Config
        $now = Get-Date

        # --- Domain Information ---
        if ($cfg.CheckDomainInformation) {
            try {
                $forestInfo = Get-ADForest
                foreach ($domain in $forestInfo.Domains) {
                    $domainInfo = Get-ADDomain $domain
                    $dcServers = Get-ADDomainController -Filter * -Server $domain | Sort-Object Name
                    $dcs = @()
                    foreach ($dc in $dcServers) {
                        $dcs += @{
                            Name          = $dc.Name
                            ReadOnly      = [string]$dc.IsReadOnly
                            GlobalCatalog = [string]$dc.IsGlobalCatalog
                            Site          = $dc.Site
                        }
                    }
                    $result.Data += @{
                        Section           = 'DomainInfo'
                        DomainName        = $domain
                        ForestLevel       = [string]$forestInfo.ForestMode
                        DomainLevel       = [string]$domainInfo.DomainMode
                        RIDMaster         = [string]$domainInfo.RIDMaster
                        PDCEmulator       = [string]$domainInfo.PDCEmulator
                        InfrastructureMaster = [string]$domainInfo.InfrastructureMaster
                        DomainNamingMaster   = [string]$forestInfo.DomainNamingMaster
                        SchemaMaster         = [string]$forestInfo.SchemaMaster
                        DomainControllers    = $dcs
                    }
                }
            }
            catch {
                $result.Data += @{ Section = 'DomainInfo'; Error = $_.Exception.Message }
                $result.OverallHealth = [HealthStatus]::Warning
            }
        }

        # --- Replication Errors ---
        if ($cfg.CheckReplication) {
            try {
                $replication = ConvertFrom-Csv -Delimiter ',' (repadmin /showrepl * /csv)
                $errors = @()

                foreach ($entry in $replication) {
                    $failures = [int]$entry.'Number of Failures'
                    $lastSuccess = [datetime]$entry.'Last Success Time'
                    $delta = [Math]::Round(($now - $lastSuccess).TotalMinutes, 0)
                    $type = $entry.showrepl_COLUMNS

                    $isError = ($failures -gt 0) -or ($type -like '*ERROR*') -or ($delta -gt $cfg.ReplicationDeltaCritical)

                    if ($isError) {
                        $health = 'Normal'
                        $deltaHealth = 'Normal'

                        if ($failures -ge $cfg.ReplicationErrorsCritical -or $type -like '*ERROR*') {
                            $health = 'Critical'
                            $result.OverallHealth = [HealthStatus]::Critical
                        }
                        elseif ($failures -gt 0) {
                            $health = 'Warning'
                            if ($result.OverallHealth -eq [HealthStatus]::Normal) { $result.OverallHealth = [HealthStatus]::Warning }
                        }

                        if ($delta -ge $cfg.ReplicationDeltaCritical) { $deltaHealth = 'Critical' }

                        $errors += @{
                            Type            = $type
                            Source          = $entry.'Source DSA'
                            Destination     = $entry.'Destination DSA'
                            NamingContext   = $entry.'Naming Context'
                            Failures        = $failures
                            Delta           = $delta
                            LastSuccessTime = [string]$lastSuccess
                            Health          = $health
                            DeltaHealth     = $deltaHealth
                        }
                    }
                }

                $result.Data += @{
                    Section = 'Replication'
                    Errors  = if ($errors.Count -gt 0) { $errors } else { @(@{ Source = 'No errors found' }) }
                }
            }
            catch {
                $result.Data += @{ Section = 'Replication'; Error = $_.Exception.Message }
            }
        }

        # --- Netlogon ---
        if ($cfg.CheckNetlogon) {
            try {
                [regex]$regex = "^(?<Date>\d{1,2}/\d{1,2})\s{1}(?<Time>\d{1,2}:\d{1,2}:\d{1,2})\s{1}(?<Message>.*[:])\s{1}(?<Computer>[-a-zA-Z0-9_']{1,15})\s{1}(?<Address>(?:\d{1,3}\.){3}\d{1,3})"
                $log = @()
                $forestInfo = Get-ADForest

                foreach ($domain in $forestInfo.Domains) {
                    $dcServers = Get-ADDomainController -Filter * -Server $domain | Sort-Object Name
                    foreach ($dc in $dcServers) {
                        $logPath = "\\$($dc.Name)\c`$\Windows\Debug\netlogon.log"
                        if (Test-Path $logPath) {
                            # Use -Tail to avoid reading full file (fixes v3.2 performance bug)
                            $lines = Get-Content -Path $logPath -Tail 500 -ErrorAction SilentlyContinue
                            foreach ($line in $lines) {
                                if ($line -match $regex) {
                                    $log += @{
                                        DateTime = "$($Matches.Date) $($Matches.Time)"
                                        Message  = $Matches.Message
                                        Computer = $Matches.Computer
                                        Address  = $Matches.Address
                                    }
                                }
                            }
                        }
                    }
                }

                # Deduplicate
                $uniqueLog = $log | Sort-Object { $_.Message + $_.Computer + $_.Address } -Unique
                if ($uniqueLog.Count -eq 0) {
                    $uniqueLog = @(@{ DateTime = 'No errors found'; Message = ''; Computer = ''; Address = '' })
                }

                $result.Data += @{ Section = 'Netlogon'; Entries = $uniqueLog }
            }
            catch {
                $result.Data += @{ Section = 'Netlogon'; Error = $_.Exception.Message }
            }
        }

        # --- Locked Accounts ---
        if ($cfg.CheckLockedAccounts) {
            try {
                $locked = @(Search-ADAccount -LockedOut | Sort-Object Name)
                $accounts = @()
                foreach ($user in $locked) { $accounts += @{ Name = $user.Name } }

                if ($cfg.UnlockAccounts -and $locked.Count -gt 0) {
                    $locked | Unlock-ADAccount -ErrorAction SilentlyContinue
                }

                $result.Data += @{
                    Section  = 'LockedAccounts'
                    Count    = $locked.Count
                    Accounts = if ($accounts.Count -gt 0) { $accounts } else { @(@{ Name = 'No locked accounts' }) }
                }
            }
            catch {
                $result.Data += @{ Section = 'LockedAccounts'; Error = $_.Exception.Message }
            }
        }

        # --- Groups ---
        if ($cfg.CheckGroups -and $cfg.GroupListPath -and (Test-Path $cfg.GroupListPath)) {
            try {
                $groups = Get-Content $cfg.GroupListPath | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }
                foreach ($group in $groups) {
                    $members = @(Get-ADGroupMember $group -Recursive -ErrorAction Stop | Sort-Object Name)
                    $memberList = @()
                    foreach ($member in $members) {
                        $adObj = Get-ADObject $member -Property Description -ErrorAction SilentlyContinue
                        $enabled = $true
                        switch ($member.objectClass) {
                            'user'     { $enabled = (Get-ADUser $member -ErrorAction SilentlyContinue).Enabled }
                            'computer' { $enabled = (Get-ADComputer $member -ErrorAction SilentlyContinue).Enabled }
                        }
                        $memberList += @{
                            Name        = $member.Name
                            Description = if ($adObj) { [string]$adObj.Description } else { '' }
                            Status      = if (-not $enabled) { 'Disabled' } else { 'Active' }
                        }
                    }
                    $result.Data += @{
                        Section = 'Group'
                        Name    = $group
                        Count   = $members.Count
                        Members = $memberList
                    }
                }
            }
            catch {
                $result.Data += @{ Section = 'Group'; Error = $_.Exception.Message }
            }
        }

        # --- Stale Objects ---
        if ($cfg.CheckStaleObjects) {
            try {
                $staleDate = (Get-Date).AddDays(-$cfg.StaleObjectsAge)
                # Server-side LDAP filter for stale objects (more efficient than client-side Where)
                $ldapFilter = "(&(objectCategory=computer)(lastLogonTimestamp<=$([datetime]::UtcNow.AddDays(-$cfg.StaleObjectsAge).ToFileTimeUtc())))"

                $staleComputers = @(Get-ADComputer -Filter { LastLogonDate -lt $staleDate } -Properties LastLogonDate -ErrorAction Stop | Sort-Object Name)
                $staleUsers = @(Get-ADUser -Filter { LastLogonDate -lt $staleDate } -Properties LastLogonDate -ErrorAction Stop | Sort-Object Name)

                $result.Data += @{
                    Section         = 'StaleObjects'
                    ComputerCount   = $staleComputers.Count
                    Computers       = @($staleComputers | ForEach-Object { @{ Name = $_.Name; LastLogon = [string]$_.LastLogonDate } })
                    UserCount       = $staleUsers.Count
                    Users           = @($staleUsers | ForEach-Object { @{ Name = $_.Name; LastLogon = [string]$_.LastLogonDate } })
                }
            }
            catch {
                $result.Data += @{ Section = 'StaleObjects'; Error = $_.Exception.Message }
            }
        }

        # --- Password Never Expire ---
        if ($cfg.CheckPasswordNeverExpire) {
            try {
                $users = @(Get-ADUser -Filter { PasswordNeverExpires -eq $true } -Properties PasswordNeverExpires -ErrorAction Stop | Sort-Object Name)
                $result.Data += @{
                    Section = 'PasswordNeverExpire'
                    Count   = $users.Count
                    Users   = @($users | ForEach-Object { @{ Name = $_.Name } })
                }
            }
            catch {
                $result.Data += @{ Section = 'PasswordNeverExpire'; Error = $_.Exception.Message }
            }
        }

        return $result
    }

    [string] GetHtmlFragment([PluginResult]$result) {
        $sb = [System.Text.StringBuilder]::new(8192)

        foreach ($section in $result.Data) {
            switch ($section.Section) {
                'DomainInfo' {
                    if ($section.Error) {
                        $sb.Append("<h4>Domain Information</h4><p class='text-danger'>$($section.Error)</p>") | Out-Null
                        continue
                    }
                    $sb.Append("<h4>Domain: $($section.DomainName)</h4>") | Out-Null
                    $sb.Append("<table><tr><th>Forest Level</th><td>$($section.ForestLevel)</td><th>Domain Level</th><td>$($section.DomainLevel)</td></tr>") | Out-Null
                    $sb.Append("<tr><th>RID Master</th><td>$($section.RIDMaster)</td><th>PDC Emulator</th><td>$($section.PDCEmulator)</td></tr>") | Out-Null
                    $sb.Append("<tr><th>Infrastructure</th><td>$($section.InfrastructureMaster)</td><th>Schema</th><td>$($section.SchemaMaster)</td></tr></table>") | Out-Null

                    if ($section.DomainControllers) {
                        $sb.Append("<table><tr><th>DC Name</th><th>Read-Only</th><th>Global Catalog</th><th>Site</th></tr>") | Out-Null
                        foreach ($dc in $section.DomainControllers) {
                            $sb.Append("<tr><td>$($dc.Name)</td><td>$($dc.ReadOnly)</td><td>$($dc.GlobalCatalog)</td><td>$($dc.Site)</td></tr>") | Out-Null
                        }
                        $sb.Append("</table>") | Out-Null
                    }
                }
                'Replication' {
                    $sb.Append("<h4>Replication</h4>") | Out-Null
                    if ($section.Error) {
                        $sb.Append("<p class='text-danger'>$($section.Error)</p>") | Out-Null
                        continue
                    }
                    $sb.Append("<table><tr><th>Source</th><th>Destination</th><th>Failures</th><th>Delta (min)</th><th>Last Success</th><th>Health</th></tr>") | Out-Null
                    foreach ($err in $section.Errors) {
                        $rowClass = if ($err.Health -eq 'Critical') { " class='row-Critical'" } elseif ($err.Health -eq 'Warning') { " class='row-Warning'" } else { '' }
                        $sb.Append("<tr$rowClass><td>$($err.Source)</td><td>$($err.Destination)</td><td>$($err.Failures)</td><td>$($err.Delta)</td><td>$($err.LastSuccessTime)</td><td><span class='badge badge-$($err.Health)'>$($err.Health)</span></td></tr>") | Out-Null
                    }
                    $sb.Append("</table>") | Out-Null
                }
                'Netlogon' {
                    $sb.Append("<h4>Netlogon</h4>") | Out-Null
                    if ($section.Error) { $sb.Append("<p class='text-danger'>$($section.Error)</p>") | Out-Null; continue }
                    $sb.Append("<table><tr><th>Date/Time</th><th>Message</th><th>Computer</th><th>Address</th></tr>") | Out-Null
                    foreach ($entry in $section.Entries) {
                        $sb.Append("<tr><td>$($entry.DateTime)</td><td>$($entry.Message)</td><td>$($entry.Computer)</td><td>$($entry.Address)</td></tr>") | Out-Null
                    }
                    $sb.Append("</table>") | Out-Null
                }
                'LockedAccounts' {
                    $sb.Append("<h4>Locked Accounts ($($section.Count))</h4>") | Out-Null
                    if ($section.Error) { $sb.Append("<p class='text-danger'>$($section.Error)</p>") | Out-Null; continue }
                    $sb.Append("<table><tr><th>Account</th></tr>") | Out-Null
                    foreach ($acct in $section.Accounts) { $sb.Append("<tr><td>$($acct.Name)</td></tr>") | Out-Null }
                    $sb.Append("</table>") | Out-Null
                }
                'Group' {
                    $sb.Append("<h4>Group: $($section.Name) ($($section.Count) members)</h4>") | Out-Null
                    if ($section.Error) { $sb.Append("<p class='text-danger'>$($section.Error)</p>") | Out-Null; continue }
                    $sb.Append("<table><tr><th>Name</th><th>Description</th><th>Status</th></tr>") | Out-Null
                    foreach ($m in $section.Members) {
                        $rowClass = if ($m.Status -eq 'Disabled') { " class='row-Warning'" } elseif ($m.Status -eq 'New') { " style='background:#dff0d8'" } else { '' }
                        $sb.Append("<tr$rowClass><td>$($m.Name)</td><td>$($m.Description)</td><td>$($m.Status)</td></tr>") | Out-Null
                    }
                    $sb.Append("</table>") | Out-Null
                }
                'StaleObjects' {
                    $sb.Append("<h4>Stale Objects</h4>") | Out-Null
                    if ($section.Error) { $sb.Append("<p class='text-danger'>$($section.Error)</p>") | Out-Null; continue }
                    $sb.Append("<h5>Computers ($($section.ComputerCount))</h5><table><tr><th>Name</th><th>Last Logon</th></tr>") | Out-Null
                    foreach ($c in $section.Computers) { $sb.Append("<tr><td>$($c.Name)</td><td>$($c.LastLogon)</td></tr>") | Out-Null }
                    $sb.Append("</table>") | Out-Null
                    $sb.Append("<h5>Users ($($section.UserCount))</h5><table><tr><th>Name</th><th>Last Logon</th></tr>") | Out-Null
                    foreach ($u in $section.Users) { $sb.Append("<tr><td>$($u.Name)</td><td>$($u.LastLogon)</td></tr>") | Out-Null }
                    $sb.Append("</table>") | Out-Null
                }
                'PasswordNeverExpire' {
                    $sb.Append("<h4>Password Never Expire ($($section.Count))</h4>") | Out-Null
                    if ($section.Error) { $sb.Append("<p class='text-danger'>$($section.Error)</p>") | Out-Null; continue }
                    $sb.Append("<table><tr><th>User</th></tr>") | Out-Null
                    foreach ($u in $section.Users) { $sb.Append("<tr><td>$($u.Name)</td></tr>") | Out-Null }
                    $sb.Append("</table>") | Out-Null
                }
            }
        }

        return $sb.ToString()
    }
}

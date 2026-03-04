@{
    CheckDomainInformation   = $true
    CheckReplication         = $true
    CheckNetlogon            = $true
    CheckLockedAccounts      = $true
    CheckGroups              = $true
    CheckStaleObjects        = $true
    CheckPasswordNeverExpire = $true

    StaleObjectsAge            = 365     # Days
    ReplicationErrorsCritical  = 5       # Failure count
    ReplicationDeltaCritical   = 60      # Minutes since last success
    UnlockAccounts             = $false
    GroupListPath              = ''       # Path to GroupList.txt (optional)
}

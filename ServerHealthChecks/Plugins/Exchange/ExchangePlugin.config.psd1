@{
    CheckDatabaseStats    = $true
    CheckDatabaseTopUsers = $true
    CheckDAGHealth        = $true
    CheckMessageQueues    = $true
    CheckCertificates     = $true

    ConnectionUri  = ''       # e.g., 'https://exchange.corp.local/PowerShell/'  (empty = local snapin)
    TopUsersCount  = 10
    QueueThreshold = 10
}

@{
    CheckDFSR       = $true
    CheckFileShares = $true
    CheckLatestFile = $true

    DFSListPath       = ''    # Path to DFS group list (or empty for auto-generate from domain)
    FileShareListPath = ''    # Path to file share test list
    LatestFileListPath = ''   # Path to source,destination pairs

    BacklogDirection = 'Incoming'  # 'Incoming' or 'Outgoing'
    BacklogWarning   = 50
    BacklogCritical  = 500
    SkipDisabledConnections = $true

    ExcludeReplicationGroups = @()
}

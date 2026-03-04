@{
    VMwareListPath = ''   # Path to vCenter list (one per line: server OR server,user,passwordfile)

    CheckHosts          = $true
    CheckDatastores     = $true
    CheckOrphanedVMDKs  = $false   # Opt-in (can be slow)
    CheckVMs            = $true

    SnapshotCriticalDays       = 7
    ProvisionedSpaceWarningPct = 0
    ProvisionedSpaceCriticalPct = 20
    OrphanedVMDKTimeoutMinutes = 10

    ExcludeHosts      = @()
    ExcludeDatastores = @()
    ExcludeVMDKs      = @()
    ExcludeVMs        = @()
}

@{
    NetAppListPath = ''    # Path to filer list (one per line)
    Account        = ''    # Username for NetApp auth
    PasswordFile   = ''    # Path to encrypted password file

    CheckSnapMirrors = $true

    LagTimeWarningSeconds  = 3600     # 1 hour
    LagTimeCriticalSeconds = 14400    # 4 hours
}

@{
    GetDiskSpace       = $false
    BuildSpreadSheet   = $false
    GetVMwareStats     = $false
    GetExchangeStats   = $false
    GetTopFolderSizes  = $true

    ForceRun            = $true    # Run regardless of date (default: only runs on last day of month)
    ReportFormat        = 'XLSX'   # 'XLSX' or 'CSV'
    TopFolderMinimumSizeGB = 1
    FolderListPath      = ''       # Path to folder list for top folder sizes

    # Requires ImportExcel module (replaces Excel COM objects)
}

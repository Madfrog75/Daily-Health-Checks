class EOMPlugin : PluginBase {

    EOMPlugin() : base('EOM') {
        $this.Description = 'End of Month reporting with ImportExcel (replaces fragile Excel COM)'
    }

    [bool] Test() {
        $cfg = $this.Config

        # Only run on last day of month unless ForceRun is set
        if (-not $cfg.ForceRun) {
            $today = Get-Date
            $lastDayOfMonth = [DateTime]::DaysInMonth($today.Year, $today.Month)
            if ($today.Day -ne $lastDayOfMonth) {
                return $false
            }
        }

        # Require ImportExcel module for XLSX format
        if ($cfg.ReportFormat -eq 'XLSX') {
            if (-not (Get-Module -ListAvailable -Name ImportExcel)) {
                Write-Warning "ImportExcel module required for XLSX output. Install with: Install-Module ImportExcel"
                return $false
            }
        }

        return $true
    }

    [PluginResult] Invoke() {
        $result = [PluginResult]::new('EOM')
        $cfg = $this.Config
        $outputDir = $this.GlobalConfig.OutputDirectory

        if ($cfg.ReportFormat -eq 'XLSX') {
            Import-Module ImportExcel -ErrorAction Stop
        }

        $currentDate = Get-Date -Format 'yyyyMMdd'
        $reportData = @{}

        # --- Disk Space Summary ---
        if ($cfg.GetDiskSpace) {
            try {
                # Collect from recent daily check results if available
                $latestResultsFile = Get-ChildItem -Path $outputDir -Filter 'HealthCheck_*.json' -ErrorAction SilentlyContinue |
                    Sort-Object LastWriteTime -Descending | Select-Object -First 1

                if ($latestResultsFile) {
                    $dailyData = Get-Content $latestResultsFile.FullName -Raw | ConvertFrom-Json
                    $diskData = @()

                    foreach ($server in $dailyData.ServerResults) {
                        $diskCheck = $server.SubChecks | Where-Object { $_.CheckName -eq 'DiskSpace' }
                        if ($diskCheck) {
                            foreach ($disk in $diskCheck.Details) {
                                $diskData += [PSCustomObject]@{
                                    Server      = $server.ServerName
                                    Drive       = $disk.DriveLetter
                                    'Size (GB)' = $disk.DiskSizeGB
                                    'Free (GB)' = $disk.FreeSpaceGB
                                    'Free %'    = $disk.PercentFree
                                    Health      = $disk.Health
                                }
                            }
                        }
                    }

                    $reportData['DiskSpace'] = $diskData
                    $result.Data += @{ Section = 'DiskSpace'; Count = $diskData.Count }
                }
            }
            catch {
                $result.Data += @{ Section = 'DiskSpace'; Error = $_.Exception.Message }
            }
        }

        # --- Top Folder Sizes ---
        if ($cfg.GetTopFolderSizes -and $cfg.FolderListPath -and (Test-Path $cfg.FolderListPath)) {
            try {
                $folders = Get-Content $cfg.FolderListPath | Where-Object { $_.Trim() -and -not $_.StartsWith('#') }
                $folderData = @()

                foreach ($folderPath in $folders) {
                    $folderPath = $folderPath.Trim()
                    if (-not (Test-Path $folderPath)) { continue }

                    $subFolders = Get-ChildItem -Path $folderPath -Directory -ErrorAction SilentlyContinue
                    foreach ($sub in $subFolders) {
                        try {
                            $sizeBytes = (Get-ChildItem -Path $sub.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                            $sizeGB = [Math]::Round($sizeBytes / 1GB, 2)

                            if ($sizeGB -ge $cfg.TopFolderMinimumSizeGB) {
                                $folderData += [PSCustomObject]@{
                                    ParentPath = $folderPath
                                    FolderName = $sub.Name
                                    'Size (GB)' = $sizeGB
                                    Files      = (Get-ChildItem -Path $sub.FullName -Recurse -File -ErrorAction SilentlyContinue).Count
                                    Modified   = $sub.LastWriteTime.ToString('dd/MM/yyyy')
                                }
                            }
                        }
                        catch {}
                    }
                }

                $reportData['TopFolders'] = $folderData | Sort-Object 'Size (GB)' -Descending
                $result.Data += @{ Section = 'TopFolders'; Count = $folderData.Count }
            }
            catch {
                $result.Data += @{ Section = 'TopFolders'; Error = $_.Exception.Message }
            }
        }

        # --- Export Report ---
        try {
            $reportFileName = "${currentDate}-$($this.GlobalConfig.ClientName)EOMReport"

            if ($cfg.ReportFormat -eq 'XLSX' -and $reportData.Count -gt 0) {
                $xlsxPath = Join-Path $outputDir "$reportFileName.xlsx"

                # Remove existing file
                if (Test-Path $xlsxPath) { Remove-Item $xlsxPath -Force }

                foreach ($sheetName in $reportData.Keys) {
                    $data = $reportData[$sheetName]
                    if ($data.Count -gt 0) {
                        $data | Export-Excel -Path $xlsxPath -WorksheetName $sheetName -AutoSize -FreezeTopRow -BoldTopRow
                    }
                }

                $result.Data += @{ Section = 'Export'; Path = $xlsxPath; Format = 'XLSX' }
                $result.Message = "EOM report saved: $xlsxPath"

                # Archive
                $archivePath = Join-Path $this.GlobalConfig.ArchiveDirectory "$reportFileName.xlsx"
                Copy-Item -Path $xlsxPath -Destination $archivePath -Force -ErrorAction SilentlyContinue
            }
            elseif ($cfg.ReportFormat -eq 'CSV' -and $reportData.Count -gt 0) {
                foreach ($sheetName in $reportData.Keys) {
                    $csvPath = Join-Path $outputDir "${reportFileName}_${sheetName}.csv"
                    $reportData[$sheetName] | Export-Csv -Path $csvPath -NoTypeInformation -Force
                    $result.Data += @{ Section = 'Export'; Path = $csvPath; Format = 'CSV' }
                }
                $result.Message = "EOM CSV reports saved to: $outputDir"
            }
        }
        catch {
            $result.Data += @{ Section = 'Export'; Error = $_.Exception.Message }
            $result.OverallHealth = [HealthStatus]::Warning
        }

        return $result
    }

    [string] GetHtmlFragment([PluginResult]$result) {
        $sb = [System.Text.StringBuilder]::new(2048)
        $sb.Append("<h4>End of Month Report</h4>") | Out-Null

        foreach ($section in $result.Data) {
            if ($section.Error) {
                $sb.Append("<p class='text-danger'>$($section.Section): $($section.Error)</p>") | Out-Null
                continue
            }

            switch ($section.Section) {
                'DiskSpace'  { $sb.Append("<p>Disk space data collected: $($section.Count) entries</p>") | Out-Null }
                'TopFolders' { $sb.Append("<p>Top folders analyzed: $($section.Count) folders</p>") | Out-Null }
                'Export'     { $sb.Append("<p>Report exported: <strong>$($section.Path)</strong> ($($section.Format))</p>") | Out-Null }
            }
        }

        return $sb.ToString()
    }
}

function Get-HealthCheckReport {
    <#
    .SYNOPSIS
        Generate HTML report from health check results.
    .DESCRIPTION
        Takes server results and plugin results, generates an HTML report file.
        Can also regenerate from saved JSON results.
    .EXAMPLE
        Get-HealthCheckReport -ServerResults $results -Config $config
    .EXAMPLE
        Get-HealthCheckReport -ResultsPath '.\Output\HealthCheck_20260303.json' -ConfigPath '.\HealthCheck.config.psd1'
    #>
    [CmdletBinding(DefaultParameterSetName = 'FromObjects')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'FromObjects')]
        [object[]]$ServerResults,

        [Parameter(ParameterSetName = 'FromObjects')]
        [object[]]$PluginResults = @(),

        [Parameter(Mandatory, ParameterSetName = 'FromObjects')]
        [HealthCheckConfig]$Config,

        [Parameter(Mandatory, ParameterSetName = 'FromFile')]
        [string]$ResultsPath,

        [Parameter(Mandatory, ParameterSetName = 'FromFile')]
        [string]$ConfigPath,

        [TimeSpan]$StartTime,

        [string]$LogPath
    )

    # Load from file if needed
    if ($PSCmdlet.ParameterSetName -eq 'FromFile') {
        if (-not (Test-Path $ResultsPath)) { throw "Results file not found: $ResultsPath" }
        $data = Get-Content -Path $ResultsPath -Raw | ConvertFrom-Json
        $ServerResults = $data.ServerResults
        $PluginResults = if ($data.PluginResults) { $data.PluginResults } else { @() }
        $Config = New-HealthCheckConfig -Path $ConfigPath
    }

    # Generate HTML
    $convertParams = @{
        ServerResults = $ServerResults
        PluginResults = $PluginResults
        Config        = $Config
        LogPath       = $LogPath
    }
    if ($StartTime) { $convertParams['StartTime'] = $StartTime }
    $html = ConvertTo-HtmlReport @convertParams

    # Write to output directory
    $outputDir = $Config.OutputDirectory
    if (-not (Test-Path $outputDir)) {
        New-Item -ItemType Directory -Path $outputDir -Force | Out-Null
    }

    $reportFileName = "{0}-{1}DailyChecks.html" -f (Get-Date -Format 'yyyyMMdd'), $Config.ClientName
    $reportPath = Join-Path $outputDir $reportFileName

    $html | Out-File -FilePath $reportPath -Encoding UTF8 -Force

    # Archive
    $archiveDir = $Config.ArchiveDirectory
    if ($archiveDir -and (Test-Path $archiveDir -IsValid)) {
        if (-not (Test-Path $archiveDir)) {
            New-Item -ItemType Directory -Path $archiveDir -Force | Out-Null
        }
        Copy-Item -Path $reportPath -Destination (Join-Path $archiveDir $reportFileName) -Force -ErrorAction SilentlyContinue
    }

    Write-HealthCheckLog -Message "Report written to: $reportPath" -Level 'INFO' -LogPath $LogPath

    return $reportPath
}

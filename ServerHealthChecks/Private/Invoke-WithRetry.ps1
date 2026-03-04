function Invoke-WithRetry {
    <#
    .SYNOPSIS
        Retry wrapper with configurable attempts and delay for transient failures.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock,

        [int]$MaxAttempts = 3,

        [int]$DelaySeconds = 5,

        [string]$OperationName = 'Operation',

        [string]$LogPath
    )

    $attempt = 0
    $lastError = $null

    while ($attempt -lt $MaxAttempts) {
        $attempt++
        try {
            $result = & $ScriptBlock
            if ($attempt -gt 1) {
                Write-HealthCheckLog -Message "$OperationName succeeded on attempt $attempt" -Level 'INFO' -LogPath $LogPath
            }
            return $result
        }
        catch {
            $lastError = $_
            Write-HealthCheckLog -Message "$OperationName failed (attempt $attempt/$MaxAttempts): $($_.Exception.Message)" -Level 'WARN' -LogPath $LogPath

            if ($attempt -lt $MaxAttempts) {
                Start-Sleep -Seconds $DelaySeconds
            }
        }
    }

    Write-HealthCheckLog -Message "$OperationName failed after $MaxAttempts attempts: $($lastError.Exception.Message)" -Level 'ERROR' -LogPath $LogPath
    throw $lastError
}

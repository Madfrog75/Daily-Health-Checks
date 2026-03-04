#Requires -Version 5.1

# ServerHealthChecks v4.0 - Root Module
# Dot-source classes first (order matters for dependencies), then functions.

$moduleRoot = $PSScriptRoot

# --- Classes (order matters: enums first, then base types, then dependents) ---
$classFiles = @(
    'Classes\HealthStatus.ps1'
    'Classes\CheckResult.ps1'
    'Classes\ServerCheckResult.ps1'
    'Classes\PluginResult.ps1'
    'Classes\ServerTarget.ps1'
    'Classes\HealthCheckConfig.ps1'
    'Classes\PluginBase.ps1'
)

foreach ($file in $classFiles) {
    $filePath = Join-Path $moduleRoot $file
    if (Test-Path $filePath) {
        . $filePath
    }
    else {
        Write-Warning "Class file not found: $filePath"
    }
}

# --- Private Functions ---
$privatePath = Join-Path $moduleRoot 'Private'
if (Test-Path $privatePath) {
    $privateFiles = Get-ChildItem -Path $privatePath -Filter '*.ps1' -ErrorAction SilentlyContinue
    foreach ($file in $privateFiles) {
        . $file.FullName
    }
}

# --- Public Functions ---
$publicPath = Join-Path $moduleRoot 'Public'
if (Test-Path $publicPath) {
    $publicFiles = Get-ChildItem -Path $publicPath -Filter '*.ps1' -ErrorAction SilentlyContinue
    foreach ($file in $publicFiles) {
        . $file.FullName
    }
}

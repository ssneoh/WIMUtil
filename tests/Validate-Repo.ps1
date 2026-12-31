[CmdletBinding()]
param(
    [switch]$CheckUrls,
    [int]$UrlRetryCount = 5,
    [int]$UrlRetryDelaySeconds = 10
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $repoRoot "src\WIMUtil.ps1"
$xamlPath = Join-Path $repoRoot "xaml\WIMUtilGUI.xaml"
$configPath = Join-Path $repoRoot "config\wimutil-settings.json"
$oscdimgPath = Join-Path $repoRoot "assets\executables\oscdimg.exe"

$expectedRepoPrefix = "https://raw.githubusercontent.com/ssneoh/WIMUtil/main/"

$failures = New-Object System.Collections.Generic.List[string]

function Add-Failure {
    param([string]$Message)
    $failures.Add($Message)
    Write-Host "[FAIL] $Message" -ForegroundColor Red
}

function Add-Pass {
    param([string]$Message)
    Write-Host "[PASS] $Message" -ForegroundColor Green
}

function Get-BytesSha256 {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes)) -replace '-', '')
    }
    finally {
        $sha.Dispose()
    }
}

# 1. Required files exist
foreach ($requiredFile in @($scriptPath, $xamlPath, $configPath, $oscdimgPath)) {
    if (Test-Path -Path $requiredFile) {
        Add-Pass "File exists: $($requiredFile.Substring($repoRoot.Length + 1))"
    }
    else {
        Add-Failure "Missing required file: $requiredFile"
    }
}

if ($failures.Count -gt 0) {
    Write-Host "Aborting validation: required files are missing." -ForegroundColor Red
    exit 1
}

# 2. PowerShell syntax check for the main script
$tokens = $null
$parseErrors = $null
[System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$parseErrors) | Out-Null
if ($parseErrors.Count -gt 0) {
    $errorSummary = ($parseErrors | ForEach-Object { "L$($_.Extent.StartLineNumber): $($_.Message)" }) -join "; "
    Add-Failure "src/WIMUtil.ps1 has syntax errors: $errorSummary"
}
else {
    Add-Pass "src/WIMUtil.ps1 parses without syntax errors"
}

# 3. XAML is well-formed XML
try {
    [xml]$xamlDocument = Get-Content -Path $xamlPath -Raw
    Add-Pass "xaml/WIMUtilGUI.xaml is well-formed XML"
}
catch {
    Add-Failure "xaml/WIMUtilGUI.xaml is not well-formed XML: $($_.Exception.Message)"
}

# 4. Configuration parses and has the required keys
$config = $null
try {
    $config = (Get-Content -Path $configPath -Raw) | ConvertFrom-Json
}
catch {
    Add-Failure "config/wimutil-settings.json is not valid JSON: $($_.Exception.Message)"
}

if ($config) {
    foreach ($key in @('xamlUrl', 'xamlHash', 'oscdimgURL', 'expectedHash')) {
        if ($config.$key) {
            Add-Pass "Config key present: $key"
        }
        else {
            Add-Failure "Config key missing or empty: $key"
        }
    }

    foreach ($hashKey in @('xamlHash', 'expectedHash')) {
        if ($config.$hashKey -and $config.$hashKey -notmatch '^[0-9A-Fa-f]{64}$') {
            Add-Failure "Config value $hashKey is not a valid SHA-256 hex string"
        }
    }

    # 5. URL ownership: runtime assets must be served by this fork
    foreach ($urlKey in @('xamlUrl', 'oscdimgURL')) {
        $url = $config.$urlKey
        if ($url -and $url.StartsWith($expectedRepoPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            Add-Pass "$urlKey points at ssneoh/WIMUtil main: $url"
        }
        else {
            Add-Failure "$urlKey does not point at $expectedRepoPrefix : $url"
        }
    }

    # 6. Local asset hashes match the configuration
    $localXamlHash = (Get-FileHash -Path $xamlPath -Algorithm SHA256).Hash
    if ($config.xamlHash -and $localXamlHash -eq $config.xamlHash) {
        Add-Pass "xaml/WIMUtilGUI.xaml SHA-256 matches config xamlHash"
    }
    else {
        Add-Failure "xaml/WIMUtilGUI.xaml SHA-256 ($localXamlHash) does not match config xamlHash ($($config.xamlHash))"
    }

    $localOscdimgHash = (Get-FileHash -Path $oscdimgPath -Algorithm SHA256).Hash
    if ($config.expectedHash -and $localOscdimgHash -eq $config.expectedHash) {
        Add-Pass "assets/executables/oscdimg.exe SHA-256 matches config expectedHash"
    }
    else {
        Add-Failure "assets/executables/oscdimg.exe SHA-256 ($localOscdimgHash) does not match config expectedHash ($($config.expectedHash))"
    }
}

# 7. No upstream WIMUtil repository URLs remain in runtime files
foreach ($runtimeFile in @($scriptPath, $configPath)) {
    $content = Get-Content -Path $runtimeFile -Raw
    if ($content -match 'memstechtips/WIMUtil') {
        Add-Failure "Upstream WIMUtil repository reference found in $($runtimeFile.Substring($repoRoot.Length + 1))"
    }
    else {
        Add-Pass "No upstream WIMUtil repository references in $($runtimeFile.Substring($repoRoot.Length + 1))"
    }
}

# 8. Optional live check of the published raw URLs
if ($CheckUrls -and $config) {
    $configUrl = "https://raw.githubusercontent.com/ssneoh/WIMUtil/main/config/wimutil-settings.json"
    $urlChecks = @(
        @{ Name = 'config'; Url = $configUrl },
        @{ Name = 'xaml'; Url = $config.xamlUrl },
        @{ Name = 'oscdimg'; Url = $config.oscdimgURL }
    )

    foreach ($urlCheck in $urlChecks) {
        $downloadedBytes = $null
        for ($attempt = 1; $attempt -le $UrlRetryCount -and -not $downloadedBytes; $attempt++) {
            try {
                $webClient = New-Object System.Net.WebClient
                $downloadedBytes = $webClient.DownloadData($urlCheck.Url)
            }
            catch {
                if ($attempt -ge $UrlRetryCount) {
                    Add-Failure "Live URL check failed for $($urlCheck.Name) ($($urlCheck.Url)): $($_.Exception.Message)"
                }
                else {
                    Start-Sleep -Seconds $UrlRetryDelaySeconds
                }
            }
        }

        if ($downloadedBytes) {
            Add-Pass "Live URL reachable: $($urlCheck.Name)"
            if ($urlCheck.Name -eq 'xaml') {
                $remoteHash = Get-BytesSha256 -Bytes $downloadedBytes
                if ($remoteHash -eq $config.xamlHash) {
                    Add-Pass "Live XAML SHA-256 matches config xamlHash"
                }
                else {
                    Add-Failure "Live XAML SHA-256 ($remoteHash) does not match config xamlHash ($($config.xamlHash))"
                }
            }
            elseif ($urlCheck.Name -eq 'oscdimg') {
                $remoteHash = Get-BytesSha256 -Bytes $downloadedBytes
                if ($remoteHash -eq $config.expectedHash) {
                    Add-Pass "Live oscdimg SHA-256 matches config expectedHash"
                }
                else {
                    Add-Failure "Live oscdimg SHA-256 ($remoteHash) does not match config expectedHash ($($config.expectedHash))"
                }
            }
            elseif ($urlCheck.Name -eq 'config') {
                try {
                    $remoteConfig = ([System.Text.Encoding]::UTF8.GetString($downloadedBytes)) | ConvertFrom-Json
                    if ($remoteConfig.xamlHash -eq $config.xamlHash -and $remoteConfig.expectedHash -eq $config.expectedHash -and $remoteConfig.xamlUrl -eq $config.xamlUrl -and $remoteConfig.oscdimgURL -eq $config.oscdimgURL) {
                        Add-Pass "Live config matches local config"
                    }
                    else {
                        Add-Failure "Live config on main differs from local config"
                    }
                }
                catch {
                    Add-Failure "Live config is not valid JSON: $($_.Exception.Message)"
                }
            }
        }
    }
}

Write-Host ""
if ($failures.Count -gt 0) {
    Write-Host "Validation failed with $($failures.Count) error(s)." -ForegroundColor Red
    exit 1
}

Write-Host "Validation passed." -ForegroundColor Green
exit 0
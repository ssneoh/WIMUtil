[CmdletBinding()]
param(
    [switch]$CheckUrls,
    [int]$UrlRetryCount = 5,
    [int]$UrlRetryDelaySeconds = 10
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $repoRoot "src\WIMUtil.ps1"
$coreModulePath = Join-Path $repoRoot "src\WIMUtil.Core.psm1"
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
foreach ($requiredFile in @($scriptPath, $coreModulePath, $xamlPath, $configPath, $oscdimgPath)) {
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

# 2. PowerShell syntax check for the main script and core module
foreach ($psFile in @($scriptPath, $coreModulePath)) {
    $relativePath = $psFile.Substring($repoRoot.Length + 1)
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($psFile, [ref]$tokens, [ref]$parseErrors) | Out-Null
    if ($parseErrors.Count -gt 0) {
        $errorSummary = ($parseErrors | ForEach-Object { "L$($_.Extent.StartLineNumber): $($_.Message)" }) -join "; "
        Add-Failure "$relativePath has syntax errors: $errorSummary"
    }
    else {
        Add-Pass "$relativePath parses without syntax errors"
    }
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
    foreach ($key in @('xamlUrl', 'xamlHash', 'oscdimgURL', 'expectedHash', 'coreModuleUrl', 'coreModuleHash')) {
        if ($config.$key) {
            Add-Pass "Config key present: $key"
        }
        else {
            Add-Failure "Config key missing or empty: $key"
        }
    }

    foreach ($hashKey in @('xamlHash', 'expectedHash', 'coreModuleHash')) {
        if ($config.$hashKey -and $config.$hashKey -notmatch '^[0-9A-Fa-f]{64}$') {
            Add-Failure "Config value $hashKey is not a valid SHA-256 hex string"
        }
    }

    # 5. URL ownership: runtime assets must be served by this fork
    foreach ($urlKey in @('xamlUrl', 'oscdimgURL', 'coreModuleUrl')) {
        $url = $config.$urlKey
        if ($url -and $url.StartsWith($expectedRepoPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            Add-Pass "$urlKey points at ssneoh/WIMUtil main: $url"
        }
        else {
            Add-Failure "$urlKey does not point at $expectedRepoPrefix : $url"
        }
    }

    # 6. Local asset hashes match the configuration
    $localAssets = @(
        @{ Key = 'xamlHash'; Path = $xamlPath; Label = 'xaml/WIMUtilGUI.xaml' },
        @{ Key = 'coreModuleHash'; Path = $coreModulePath; Label = 'src/WIMUtil.Core.psm1' },
        @{ Key = 'expectedHash'; Path = $oscdimgPath; Label = 'assets/executables/oscdimg.exe' }
    )
    foreach ($asset in $localAssets) {
        $localHash = (Get-FileHash -Path $asset.Path -Algorithm SHA256).Hash
        $configHash = $config.($asset.Key)
        if ($configHash -and $localHash -eq $configHash) {
            Add-Pass "$($asset.Label) SHA-256 matches config $($asset.Key)"
        }
        else {
            Add-Failure "$($asset.Label) SHA-256 ($localHash) does not match config $($asset.Key) ($configHash)"
        }
    }
}

# 7. No upstream WIMUtil repository URLs remain in runtime files
foreach ($runtimeFile in @($scriptPath, $coreModulePath, $configPath)) {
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
        @{ Name = 'xaml'; Url = $config.xamlUrl; HashKey = 'xamlHash'; Label = 'XAML' },
        @{ Name = 'core'; Url = $config.coreModuleUrl; HashKey = 'coreModuleHash'; Label = 'core module' },
        @{ Name = 'oscdimg'; Url = $config.oscdimgURL; HashKey = 'expectedHash'; Label = 'oscdimg' }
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
            if ($urlCheck.HashKey) {
                $remoteHash = Get-BytesSha256 -Bytes $downloadedBytes
                $expectedHash = $config.($urlCheck.HashKey)
                if ($remoteHash -eq $expectedHash) {
                    Add-Pass "Live $($urlCheck.Label) SHA-256 matches config $($urlCheck.HashKey)"
                }
                else {
                    Add-Failure "Live $($urlCheck.Label) SHA-256 ($remoteHash) does not match config $($urlCheck.HashKey) ($expectedHash)"
                }
            }
            elseif ($urlCheck.Name -eq 'config') {
                try {
                    $remoteConfig = ([System.Text.Encoding]::UTF8.GetString($downloadedBytes)) | ConvertFrom-Json
                    $configFields = @('xamlUrl', 'xamlHash', 'oscdimgURL', 'expectedHash', 'coreModuleUrl', 'coreModuleHash')
                    $mismatchedFields = @($configFields | Where-Object { $remoteConfig.$_ -ne $config.$_ })
                    if ($mismatchedFields.Count -eq 0) {
                        Add-Pass "Live config matches local config"
                    }
                    else {
                        Add-Failure "Live config on main differs from local config: $($mismatchedFields -join ', ')"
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
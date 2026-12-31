[CmdletBinding()]
param(
    [string]$PackagePath
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $PackagePath) {
    $PackagePath = Join-Path $repoRoot "dist\WIMUtil-Portable.zip"
}

if (-not (Test-Path -LiteralPath $PackagePath)) {
    throw "Portable package not found: $PackagePath. Run build\New-PortablePackage.ps1 first."
}

$workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("WIMUtil-OfflineTest-" + [guid]::NewGuid().ToString("N"))
try {
    Expand-Archive -Path $PackagePath -DestinationPath $workDir -Force
    $appRoot = Join-Path $workDir "WIMUtil-Portable"
    $scriptPath = Join-Path $appRoot "src\WIMUtil.ps1"
    $configPath = Join-Path $appRoot "config\wimutil-settings.json"

    if (-not (Test-Path -LiteralPath $scriptPath) -or -not (Test-Path -LiteralPath $configPath)) {
        throw "Portable package structure is missing src\WIMUtil.ps1 or config\wimutil-settings.json."
    }

    # Point every URL at an unreachable local endpoint: local-first mode must not need the network.
    $config = (Get-Content -Path $configPath -Raw) | ConvertFrom-Json
    $config.xamlUrl = "http://127.0.0.1:9/unreachable/WIMUtilGUI.xaml"
    $config.oscdimgURL = "http://127.0.0.1:9/unreachable/oscdimg.exe"
    $config.coreModuleUrl = "http://127.0.0.1:9/unreachable/WIMUtil.Core.psm1"
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

    # Patch a temporary copy of the script to skip UAC self-elevation and the modal dialog.
    $scriptText = [System.IO.File]::ReadAllText($scriptPath)
    $adminStart = $scriptText.IndexOf("# Check if script is running as Administrator")
    $adminEnd = $scriptText.IndexOf("# Load required WPF assemblies")
    if ($adminStart -lt 0 -or $adminEnd -le $adminStart) {
        throw "Could not locate the administrator check block for test patching."
    }
    $scriptText = $scriptText.Substring(0, $adminStart) + $scriptText.Substring($adminEnd)
    if (-not $scriptText.Contains('$window.ShowDialog()')) {
        throw "Could not locate `$window.ShowDialog() for test patching."
    }
    $scriptText = $scriptText.Replace('$window.ShowDialog()', 'Write-Host "WIMUTIL_BOOTSTRAP_OK"; exit 0')
    $testScriptPath = Join-Path $appRoot "src\WIMUtil.OfflineTest.ps1"
    [System.IO.File]::WriteAllText($testScriptPath, $scriptText, (New-Object System.Text.UTF8Encoding($false)))

    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $testScriptPath -ConfigUrl $configPath 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
    Write-Host $output

    if ($exitCode -ne 0 -or $output -notmatch "WIMUTIL_BOOTSTRAP_OK") {
        throw "Offline bootstrap test failed (exit code $exitCode)."
    }

    Write-Host "Portable offline bootstrap test passed." -ForegroundColor Green
    exit 0
}
finally {
    if (Test-Path -LiteralPath $workDir) {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
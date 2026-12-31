[CmdletBinding()]
param(
    [string]$OutputPath
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $OutputPath) {
    $OutputPath = Join-Path $repoRoot "dist\WIMUtil-Portable.zip"
}

# Validate the repository first so the package cannot be built from stale hashes/files
$validateScript = Join-Path $repoRoot "tests\Validate-Repo.ps1"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $validateScript
if ($LASTEXITCODE -ne 0) {
    throw "Repository validation failed. Portable package was not built."
}

$stagingParent = Join-Path ([System.IO.Path]::GetTempPath()) ("WIMUtil-Package-" + [guid]::NewGuid().ToString("N"))
$packageRoot = Join-Path $stagingParent "WIMUtil-Portable"

try {
    foreach ($directory in @("src", "config", "xaml", "assets\executables")) {
        New-Item -ItemType Directory -Path (Join-Path $packageRoot $directory) -Force | Out-Null
    }

    $filesToCopy = @(
        @{ Source = "src\WIMUtil.ps1"; Destination = "src\WIMUtil.ps1" },
        @{ Source = "src\WIMUtil.Core.psm1"; Destination = "src\WIMUtil.Core.psm1" },
        @{ Source = "config\wimutil-settings.json"; Destination = "config\wimutil-settings.json" },
        @{ Source = "xaml\WIMUtilGUI.xaml"; Destination = "xaml\WIMUtilGUI.xaml" },
        @{ Source = "assets\executables\oscdimg.exe"; Destination = "assets\executables\oscdimg.exe" },
        @{ Source = "packaging\WIMUtil.cmd"; Destination = "WIMUtil.cmd" },
        @{ Source = "LICENSE.txt"; Destination = "LICENSE.txt" },
        @{ Source = "README.md"; Destination = "README.md" }
    )

    foreach ($entry in $filesToCopy) {
        $sourcePath = Join-Path $repoRoot $entry.Source
        if (-not (Test-Path -LiteralPath $sourcePath)) {
            throw "Required file not found: $sourcePath"
        }
        Copy-Item -LiteralPath $sourcePath -Destination (Join-Path $packageRoot $entry.Destination) -Force
    }

    # Verify the packaged assets against the packaged configuration
    $config = (Get-Content -Path (Join-Path $packageRoot "config\wimutil-settings.json") -Raw) | ConvertFrom-Json
    $hashChecks = @(
        @{ Key = 'xamlHash'; Path = "xaml\WIMUtilGUI.xaml" },
        @{ Key = 'coreModuleHash'; Path = "src\WIMUtil.Core.psm1" },
        @{ Key = 'expectedHash'; Path = "assets\executables\oscdimg.exe" }
    )
    foreach ($check in $hashChecks) {
        $actualHash = (Get-FileHash -Path (Join-Path $packageRoot $check.Path) -Algorithm SHA256).Hash
        if ($actualHash -ne $config.($check.Key)) {
            throw "Packaged $($check.Path) hash ($actualHash) does not match config $($check.Key) ($($config.($check.Key)))."
        }
    }

    $outputDirectory = Split-Path -Parent $OutputPath
    if (-not (Test-Path -LiteralPath $outputDirectory)) {
        New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
    }
    if (Test-Path -LiteralPath $OutputPath) {
        Remove-Item -LiteralPath $OutputPath -Force
    }

    Compress-Archive -Path $packageRoot -DestinationPath $OutputPath -Force
    Write-Host "Portable package created: $OutputPath" -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $stagingParent) {
        Remove-Item -LiteralPath $stagingParent -Recurse -Force -ErrorAction SilentlyContinue
    }
}
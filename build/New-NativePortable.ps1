[CmdletBinding()]
param(
    [string]$OutputPath
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $OutputPath) {
    $OutputPath = Join-Path $repoRoot "dist\WIMUtil.exe"
}

$cscPath = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$frameworkDir = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319"
$wpfDir = Join-Path $frameworkDir "WPF"

if (-not (Test-Path -LiteralPath $cscPath)) {
    throw "C# compiler not found: $cscPath"
}

$referencePaths = @(
    (Join-Path $frameworkDir "System.dll"),
    (Join-Path $frameworkDir "System.Core.dll"),
    (Join-Path $frameworkDir "System.Xml.dll"),
    (Join-Path $frameworkDir "System.Windows.Forms.dll"),
    (Join-Path $frameworkDir "System.Drawing.dll"),
    (Join-Path $frameworkDir "System.Xaml.dll"),
    (Join-Path $frameworkDir "System.Web.Extensions.dll"),
    (Join-Path $wpfDir "PresentationFramework.dll"),
    (Join-Path $wpfDir "PresentationCore.dll"),
    (Join-Path $wpfDir "WindowsBase.dll")
)

foreach ($referencePath in $referencePaths) {
    if (-not (Test-Path -LiteralPath $referencePath)) {
        throw "Required reference assembly not found: $referencePath"
    }
}

$outputDirectory = Split-Path -Parent $OutputPath
if (-not (Test-Path -LiteralPath $outputDirectory)) {
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
}

$sourcePath = Join-Path $repoRoot "native\WIMUtil.cs"
$xamlPath = Join-Path $repoRoot "xaml\WIMUtilGUI.xaml"
$configPath = Join-Path $repoRoot "config\wimutil-settings.json"
$oscdimgPath = Join-Path $repoRoot "assets\executables\oscdimg.exe"

$compilerArguments = @(
    "/nologo",
    "/noconfig",
    "/target:winexe",
    "/platform:anycpu",
    "/optimize+",
    "/out:$OutputPath",
    "/resource:$xamlPath,WIMUtilGUI.xaml",
    "/resource:$configPath,wimutil-settings.json",
    "/resource:$oscdimgPath,oscdimg.exe",
    $sourcePath
)

foreach ($referencePath in $referencePaths) {
    $compilerArguments += "/r:$referencePath"
}

Write-Host "Compiling native portable executable with $cscPath ..."
& $cscPath @compilerArguments 2>&1 | ForEach-Object { Write-Host $_ }
if ($LASTEXITCODE -ne 0) {
    throw "Native compilation failed (csc exit code $LASTEXITCODE)."
}

if (-not (Test-Path -LiteralPath $OutputPath)) {
    throw "Compilation reported success but output was not created: $OutputPath"
}

$outputItem = Get-Item -LiteralPath $OutputPath
Write-Host ("Native portable executable created: {0} ({1:N0} bytes)" -f $outputItem.FullName, $outputItem.Length) -ForegroundColor Green

$selfTestErrorFile = Join-Path ([System.IO.Path]::GetTempPath()) "WIMUtil-selftest-error.txt"
if (Test-Path -LiteralPath $selfTestErrorFile) {
    Remove-Item -LiteralPath $selfTestErrorFile -Force
}

& $OutputPath --selftest
$selfTestExitCode = $LASTEXITCODE
if ($selfTestExitCode -ne 0) {
    $details = if (Test-Path -LiteralPath $selfTestErrorFile) { Get-Content -LiteralPath $selfTestErrorFile -Raw } else { "(no error details written)" }
    throw "Native self-test failed (exit code $selfTestExitCode): $details"
}
Write-Host "Native self-test passed." -ForegroundColor Green
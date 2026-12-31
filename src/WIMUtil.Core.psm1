#Requires -Version 5.1

# Core logic for WIMUtil: configuration-independent helpers, hashing, DISM wrappers,
# driver staging/injection, and ISO argument building. The WPF GUI script (WIMUtil.ps1)
# keeps presentation and wizard flow and calls into this module.

function Get-WimUtilBytesSha256 {
    param (
        [Parameter(Mandatory = $true)]
        [byte[]]$Bytes
    )

    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($Bytes)) -replace '-', '')
    }
    finally {
        $sha.Dispose()
    }
}

function Get-WimUtilFileSha256 {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "File not found: $Path"
    }

    $resolvedPath = (Resolve-Path -LiteralPath $Path).Path
    $bytes = [System.IO.File]::ReadAllBytes($resolvedPath)
    return Get-WimUtilBytesSha256 -Bytes $bytes
}

function Quote-WimUtilPath {
    param (
        [string]$Path
    )

    if ($Path -match '\s' -and $Path -notmatch '^".*"$') {
        return '"' + $Path + '"'
    }
    return $Path
}

function Test-WimUtilDismSuccess {
    param (
        [int]$ExitCode
    )

    # 0 = success, 3010 = success but a reboot is required to complete the operation
    return ($ExitCode -eq 0 -or $ExitCode -eq 3010)
}

function Invoke-WimUtilDismCommand {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Arguments
    )

    if (-not (Get-Command 'dism.exe' -ErrorAction SilentlyContinue)) {
        throw "DISM is not available. Please ensure it is installed."
    }

    Write-Host "Executing DISM command: dism $Arguments"
    $process = Start-Process -FilePath 'dism.exe' -ArgumentList $Arguments -NoNewWindow -Wait -PassThru
    return $process.ExitCode
}

function Get-WimUtilDismInfoOutput {
    param (
        [Parameter(Mandatory = $true)]
        [string]$ImageFile
    )

    if (-not (Get-Command 'dism.exe' -ErrorAction SilentlyContinue)) {
        throw "DISM is not available. Please ensure it is installed."
    }

    $output = & dism.exe /English /Get-WimInfo "/WimFile:$ImageFile" 2>&1
    $exitCode = $LASTEXITCODE
    return [pscustomobject]@{
        ExitCode = $exitCode
        Output   = @($output | ForEach-Object { [string]$_ })
    }
}

function ConvertFrom-WimUtilDismInfoOutput {
    param (
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [string[]]$Output
    )

    $indexes = @()
    foreach ($line in $Output) {
        if ($line -match '^\s*Index\s*:\s*(\d+)') {
            $indexes += [int]$Matches[1]
        }
    }
    return $indexes
}

function Get-WimUtilWimImageIndexes {
    param (
        [Parameter(Mandatory = $true)]
        [string]$ImageFile
    )

    if (-not (Test-Path -LiteralPath $ImageFile)) {
        throw "Image file not found: $ImageFile"
    }

    $capture = Get-WimUtilDismInfoOutput -ImageFile $ImageFile
    if ($capture.ExitCode -ne 0) {
        throw "DISM failed to read image information from $ImageFile (exit code $($capture.ExitCode)): $($capture.Output -join [Environment]::NewLine)"
    }

    $indexes = @(ConvertFrom-WimUtilDismInfoOutput -Output $capture.Output)
    if ($indexes.Count -eq 0) {
        throw "Unable to determine the image indexes in $ImageFile."
    }
    return $indexes
}

function Get-WimUtilDriversDirectory {
    param (
        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory
    )

    return Join-Path -Path $WorkingDirectory -ChildPath 'Sources\$OEM$\$1\Drivers'
}

function Get-WimUtilWinPeDriverDirectory {
    param (
        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory
    )

    return Join-Path -Path $WorkingDirectory -ChildPath '$WinpeDriver$'
}

function Get-WimUtilInstallImagePath {
    param (
        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory
    )

    $sourcesDir = Join-Path -Path $WorkingDirectory -ChildPath 'sources'
    $wimPath = Join-Path -Path $sourcesDir -ChildPath 'install.wim'
    if (Test-Path -LiteralPath $wimPath) {
        return $wimPath
    }

    $esdPath = Join-Path -Path $sourcesDir -ChildPath 'install.esd'
    if (Test-Path -LiteralPath $esdPath) {
        return $esdPath
    }

    return $null
}

function Export-WimUtilOnlineDrivers {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    if (-not (Test-Path -LiteralPath $Destination)) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    }

    $quotedDestination = Quote-WimUtilPath -Path $Destination
    $dismCommand = "/English /Online /Export-Driver /Destination:$quotedDestination"
    $exitCode = Invoke-WimUtilDismCommand -Arguments $dismCommand
    if (-not (Test-WimUtilDismSuccess -ExitCode $exitCode)) {
        throw "DISM exited with code $exitCode while exporting drivers."
    }

    return $Destination
}

function Convert-WimUtilEsdToWim {
    param (
        [Parameter(Mandatory = $true)]
        [string]$ImageFile,
        [scriptblock]$OnStatus
    )

    if ($ImageFile -notmatch '\.esd$') {
        return $ImageFile
    }

    if (-not (Test-Path -LiteralPath $ImageFile)) {
        throw "ESD image not found: $ImageFile"
    }

    $convertedWimFile = [System.IO.Path]::ChangeExtension($ImageFile, '.wim')
    if (Test-Path -LiteralPath $convertedWimFile) {
        Remove-Item -LiteralPath $convertedWimFile -Force -ErrorAction SilentlyContinue
    }

    $indexes = @(Get-WimUtilWimImageIndexes -ImageFile $ImageFile)
    $quotedImageFile = Quote-WimUtilPath -Path $ImageFile
    $quotedConvertedWimFile = Quote-WimUtilPath -Path $convertedWimFile
    $position = 0

    foreach ($index in $indexes) {
        $position++
        if ($OnStatus) {
            & $OnStatus "Converting ESD to WIM (index $index, $position of $($indexes.Count)). This might take a while, please wait..."
        }
        Write-Host "Exporting image index $index from $ImageFile to $convertedWimFile"

        $dismCommand = "/English /Export-Image /SourceImageFile:$quotedImageFile /SourceIndex:$index /DestinationImageFile:$quotedConvertedWimFile /Compress:recovery /CheckIntegrity"
        $exitCode = Invoke-WimUtilDismCommand -Arguments $dismCommand
        if (-not (Test-WimUtilDismSuccess -ExitCode $exitCode)) {
            if (Test-Path -LiteralPath $convertedWimFile) {
                Remove-Item -LiteralPath $convertedWimFile -Force -ErrorAction SilentlyContinue
            }
            throw "ESD-to-WIM conversion failed (DISM exit code $exitCode, image index $index)."
        }
    }

    # Remove the original .esd only after every index converted successfully
    try {
        Remove-Item -LiteralPath $ImageFile -Force -ErrorAction Stop
        Write-Host "Original .esd file deleted successfully."
    }
    catch {
        Write-Host "Warning: could not delete the original .esd file: $($_.Exception.Message)"
    }

    return $convertedWimFile
}

function Mount-WimUtilImage {
    param (
        [Parameter(Mandatory = $true)]
        [string]$WimFile,
        [Parameter(Mandatory = $true)]
        [string]$MountDir,
        [int]$Index = 1
    )

    if (-not (Test-Path -LiteralPath $WimFile)) {
        throw "WIM file not found at $WimFile"
    }

    if (-not (Test-Path -LiteralPath $MountDir)) {
        New-Item -ItemType Directory -Path $MountDir -Force | Out-Null
    }
    elseif (Get-ChildItem -LiteralPath $MountDir -Force -ErrorAction SilentlyContinue) {
        throw "Mount directory is not empty: $MountDir"
    }

    $quotedWimFile = Quote-WimUtilPath -Path $WimFile
    $quotedMountDir = Quote-WimUtilPath -Path $MountDir
    $dismCommand = "/English /Mount-Wim /WimFile:$quotedWimFile /Index:$Index /MountDir:$quotedMountDir"
    $exitCode = Invoke-WimUtilDismCommand -Arguments $dismCommand
    if (-not (Test-WimUtilDismSuccess -ExitCode $exitCode)) {
        throw "WIM mounting failed (DISM exit code $exitCode, image index $Index)."
    }
}

function Add-WimUtilDriversToImage {
    param (
        [Parameter(Mandatory = $true)]
        [string]$DriversDir,
        [Parameter(Mandatory = $true)]
        [string]$MountDir
    )

    if (-not (Test-Path -LiteralPath $DriversDir)) {
        throw "Driver path not found: $DriversDir"
    }

    $quotedDriversDir = Quote-WimUtilPath -Path $DriversDir
    $quotedMountDir = Quote-WimUtilPath -Path $MountDir
    $dismCommand = "/English /Image:$quotedMountDir /Add-Driver /Driver:$quotedDriversDir /Recurse"
    $exitCode = Invoke-WimUtilDismCommand -Arguments $dismCommand
    if (-not (Test-WimUtilDismSuccess -ExitCode $exitCode)) {
        throw "Adding drivers to the image failed (DISM exit code $exitCode)."
    }
}

function Unmount-WimUtilImage {
    param (
        [Parameter(Mandatory = $true)]
        [string]$MountDir,
        [switch]$Discard
    )

    $mode = if ($Discard) { '/Discard' } else { '/Commit' }
    $quotedMountDir = Quote-WimUtilPath -Path $MountDir
    try {
        $dismCommand = "/English /Unmount-Wim /MountDir:$quotedMountDir $mode"
        $exitCode = Invoke-WimUtilDismCommand -Arguments $dismCommand
        return (Test-WimUtilDismSuccess -ExitCode $exitCode)
    }
    catch {
        Write-Host "Error unmounting WIM image: $($_.Exception.Message)"
        return $false
    }
}

function Copy-WimUtilDriverFolder {
    param (
        [Parameter(Mandatory = $true)]
        [string]$SourceFolder,
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    if (-not (Test-Path -LiteralPath $SourceFolder)) {
        throw "Driver folder not found: $SourceFolder"
    }

    $driverCount = @(Get-ChildItem -LiteralPath $SourceFolder -Recurse -Filter '*.inf' -File -ErrorAction SilentlyContinue).Count
    if ($driverCount -eq 0) {
        throw "No .inf driver files were found in the selected folder: $SourceFolder"
    }

    if (Test-Path -LiteralPath $Destination) {
        Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction Stop
    }
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null

    foreach ($item in @(Get-ChildItem -LiteralPath $SourceFolder -Force -ErrorAction Stop)) {
        Copy-Item -LiteralPath $item.FullName -Destination $Destination -Recurse -Force -ErrorAction Stop
    }

    return $driverCount
}

function Invoke-WimUtilInstallImageInjection {
    param (
        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory,
        [Parameter(Mandatory = $true)]
        [string]$DriversDir,
        [scriptblock]$OnStatus
    )

    if (-not $WorkingDirectory -or -not (Test-Path -LiteralPath $WorkingDirectory)) {
        throw "Working directory is not set or does not exist. Please select and extract a Windows ISO first."
    }
    if (-not $DriversDir -or -not (Test-Path -LiteralPath $DriversDir)) {
        throw "Drivers folder not found: $DriversDir"
    }

    $imageFile = Get-WimUtilInstallImagePath -WorkingDirectory $WorkingDirectory
    if (-not $imageFile) {
        $sourcesDir = Join-Path -Path $WorkingDirectory -ChildPath 'sources'
        throw "No install.wim or install.esd was found in $sourcesDir. Please extract a Windows ISO first."
    }

    if ($imageFile -imatch '\.esd$') {
        if ($OnStatus) { & $OnStatus 'Converting install.esd to install.wim...' }
        $imageFile = Convert-WimUtilEsdToWim -ImageFile $imageFile -OnStatus $OnStatus
    }

    $indexes = @(Get-WimUtilWimImageIndexes -ImageFile $imageFile)
    # Always mount on the local system temp drive (NTFS); the working directory may be on an exFAT USB drive.
    $mountDir = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('WIMUtil\Mount_' + [guid]::NewGuid().ToString('N'))
    $completedIndexes = 0

    foreach ($index in $indexes) {
        $position = $completedIndexes + 1
        if ($OnStatus) {
            & $OnStatus "Injecting drivers into image index $index ($position of $($indexes.Count))..."
        }

        $mounted = $false
        try {
            Mount-WimUtilImage -WimFile $imageFile -MountDir $mountDir -Index $index
            $mounted = $true
            Add-WimUtilDriversToImage -DriversDir $DriversDir -MountDir $mountDir
            if (-not (Unmount-WimUtilImage -MountDir $mountDir)) {
                throw "Failed to commit and unmount image index $index."
            }
            $mounted = $false
            $completedIndexes++
        }
        catch {
            if ($mounted -and -not (Unmount-WimUtilImage -MountDir $mountDir -Discard)) {
                Write-Host "Warning: could not discard the mounted WIM image at $mountDir. Clean it up manually with: dism /Unmount-Wim /MountDir:`"$mountDir`" /Discard"
            }
            throw "Error injecting drivers into image index ${index}: $($_.Exception.Message)"
        }
    }

    if (Test-Path -LiteralPath $mountDir) {
        try {
            Remove-Item -LiteralPath $mountDir -Recurse -Force -ErrorAction Stop
            Write-Host "Mount directory cleaned up successfully."
        }
        catch {
            Write-Host "Warning: could not clean up the mount directory ${mountDir}: $($_.Exception.Message)"
        }
    }

    return $completedIndexes
}

function Get-WimUtilOscdimgCachePath {
    $baseDirectory = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [System.IO.Path]::GetTempPath() }
    return Join-Path -Path (Join-Path -Path $baseDirectory -ChildPath 'WIMUtil') -ChildPath 'oscdimg.exe'
}

function Get-WimUtilOscdimgPath {
    param (
        [string]$AppRoot,
        [string]$CachePath,
        [string]$AdkPath,
        [string]$ExpectedHash
    )

    # Prefer the bundled copy (portable) only when its hash matches the configured hash
    if ($AppRoot) {
        $bundledPath = Join-Path -Path $AppRoot -ChildPath 'assets\executables\oscdimg.exe'
        if (Test-Path -LiteralPath $bundledPath) {
            if (-not $ExpectedHash -or (Get-WimUtilFileSha256 -Path $bundledPath) -eq $ExpectedHash) {
                return $bundledPath
            }
        }
    }

    # Next prefer a previously downloaded copy in the per-user cache (hash verified)
    if ($CachePath -and (Test-Path -LiteralPath $CachePath)) {
        if (-not $ExpectedHash -or (Get-WimUtilFileSha256 -Path $CachePath) -eq $ExpectedHash) {
            return $CachePath
        }
    }

    # Finally fall back to an installed Windows ADK copy
    if ($AdkPath -and (Test-Path -LiteralPath $AdkPath)) {
        return $AdkPath
    }

    return $null
}

function Get-WimUtilOscdimgArguments {
    param (
        [Parameter(Mandatory = $true)]
        [string]$SourceDir,
        [Parameter(Mandatory = $true)]
        [string]$IsoPath
    )

    $etfsbootPath = Join-Path -Path $SourceDir -ChildPath 'boot\etfsboot.com'
    $efisysPath = Join-Path -Path $SourceDir -ChildPath 'efi\microsoft\boot\efisys.bin'

    return "-m -o -u2 -udfver102 -bootdata:2#p0,e,b`"$etfsbootPath`"#pEF,e,b`"$efisysPath`" `"$SourceDir`" `"$IsoPath`""
}

Export-ModuleMember -Function @(
    'Get-WimUtilBytesSha256',
    'Get-WimUtilFileSha256',
    'Quote-WimUtilPath',
    'Test-WimUtilDismSuccess',
    'Invoke-WimUtilDismCommand',
    'Get-WimUtilDismInfoOutput',
    'ConvertFrom-WimUtilDismInfoOutput',
    'Get-WimUtilWimImageIndexes',
    'Get-WimUtilDriversDirectory',
    'Get-WimUtilWinPeDriverDirectory',
    'Get-WimUtilInstallImagePath',
    'Export-WimUtilOnlineDrivers',
    'Convert-WimUtilEsdToWim',
    'Mount-WimUtilImage',
    'Add-WimUtilDriversToImage',
    'Unmount-WimUtilImage',
    'Copy-WimUtilDriverFolder',
    'Invoke-WimUtilInstallImageInjection',
    'Get-WimUtilOscdimgCachePath',
    'Get-WimUtilOscdimgPath',
    'Get-WimUtilOscdimgArguments'
)
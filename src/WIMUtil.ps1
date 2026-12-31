param(
    [string]$Branch = "main",
    [string]$ConfigUrl
)

# Check if script is running as Administrator
If (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]"Administrator")) {
    if (-not $PSCommandPath) {
        Write-Host "This script must be run as Administrator. Please open an elevated PowerShell session and run it again." -ForegroundColor Red
        Exit 1
    }
    Try {
        $relaunchArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
        if ($Branch -ne "main") { $relaunchArgs += @("-Branch", "`"$Branch`"") }
        if ($ConfigUrl) { $relaunchArgs += @("-ConfigUrl", "`"$ConfigUrl`"") }
        Start-Process PowerShell.exe -ArgumentList $relaunchArgs -Verb RunAs
        Exit
    }
    Catch {
        Write-Host "Failed to run as Administrator. Please rerun with elevated privileges." -ForegroundColor Red
        Exit 1
    }
}

# Load required WPF assemblies
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName System.Windows.Forms

# Define global variables
# Text Colors
$Script:NeutralColor = "White"
$Script:SuccessColor = "Green"
$Script:ErrorColor = "Red"

# Define the helper functions
function SetStatusText {
    param (
        [string]$message,
        [string]$color,
        [ref]$textBlock
    )
    $textBlock.Value.Text = $message
    $textBlock.Value.Foreground = $color
}

$script:currentScreenIndex = 1

# Fix Internet Explorer Engine is Missing to Ensure GUI Launches
Set-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Internet Explorer\Main" -Name "DisableFirstRunCustomize" -Value 2 -Force

# Repository and branch configuration (single source of truth)
$RepoOwner = "ssneoh"
$RepoName = "WIMUtil"

# Build the configuration URL for the selected branch unless explicitly overridden
if (-not $ConfigUrl) {
    $ConfigUrl = "https://raw.githubusercontent.com/$RepoOwner/$RepoName/$Branch/config/wimutil-settings.json"
}

Write-Host "Using Configuration URL: $ConfigUrl" -ForegroundColor Cyan
Write-Host "Using branch: $Branch" -ForegroundColor Cyan

# Load the configuration from a URL or a local file
try {
    if ($ConfigUrl -match '^https?://') {
        $configContent = (Invoke-WebRequest -Uri $ConfigUrl -UseBasicParsing -ErrorAction Stop).Content
    }
    elseif (Test-Path -Path $ConfigUrl) {
        $configContent = Get-Content -Path $ConfigUrl -Raw -ErrorAction Stop
    }
    else {
        throw "Configuration location not found: $ConfigUrl"
    }
    $config = $configContent | ConvertFrom-Json
    Write-Host "Configuration loaded successfully from $ConfigUrl" -ForegroundColor Green
}
catch {
    Write-Host "Failed to load configuration from $($ConfigUrl): $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# Extract configuration settings
$xamlUrl = $config.xamlUrl
$xamlHash = $config.xamlHash
$oscdimgURL = $config.oscdimgURL
$expectedHash = $config.expectedHash

# Validate that required keys are present in the configuration
$missingSettings = @()
foreach ($settingName in @('xamlUrl', 'xamlHash', 'oscdimgURL', 'expectedHash')) {
    if (-not $config.$settingName) {
        $missingSettings += $settingName
    }
}
if ($missingSettings.Count -gt 0) {
    Write-Host "Configuration file is missing required settings: $($missingSettings -join ', '). Exiting script." -ForegroundColor Red
    exit 1
}

# Load XAML GUI
try {
    if ($xamlUrl -notmatch '^https?://') {
        throw "XAML URL is not a valid HTTP(S) URL: $xamlUrl"
    }
    # Download XAML content as raw bytes so the hash is computed over the exact bytes served
    $webClient = New-Object System.Net.WebClient
    $xamlBytes = $webClient.DownloadData($xamlUrl)
}
catch {
    Write-Host "Error downloading XAML from URL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# Verify the SHA-256 hash of the downloaded XAML before loading it
$sha256 = [System.Security.Cryptography.SHA256]::Create()
try {
    $actualXamlHash = ([BitConverter]::ToString($sha256.ComputeHash($xamlBytes)) -replace '-', '')
}
finally {
    $sha256.Dispose()
}

if ($actualXamlHash -ne $xamlHash) {
    Write-Host "XAML hash mismatch! Downloaded XAML may not be from $RepoOwner/$RepoName." -ForegroundColor Red
    Write-Host "Expected Hash: $xamlHash"
    Write-Host "Actual Hash: $actualXamlHash"
    exit 1
}

try {
    # Load the XAML using XamlReader.Load with a MemoryStream
    $xamlStream = [System.IO.MemoryStream]::new($xamlBytes)

    # Parse the XAML content
    $window = [System.Windows.Markup.XamlReader]::Load($xamlStream)
    $readerOperationSuccessful = $true

    # Clean up stream
    $xamlStream.Close()
    Write-Host "XAML GUI loaded successfully." -ForegroundColor Green
}
catch {
    Write-Host "Error loading XAML from URL: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

# Define the drag behavior for the window
function Window_MouseLeftButtonDown {
    param (
        $sender, 
        $eventArgs
    )
    # Start dragging the window
    $window.DragMove()
}

function Update-ProgressIndicator {
    param (
        [int]$currentScreen
    )
    # Set colors based on the current screen
    $ProgressStep1.Fill = if ($currentScreen -ge 1) { "#FFDE00" } else { "#FFEB99" }
    $ProgressStep2.Fill = if ($currentScreen -ge 2) { "#FFDE00" } else { "#FFEB99" }
    $ProgressStep3.Fill = if ($currentScreen -ge 3) { "#FFDE00" } else { "#FFEB99" }
    $ProgressStep4.Fill = if ($currentScreen -ge 4) { "#FFDE00" } else { "#FFEB99" }
}

# Check if XAML loaded successfully
if ($readerOperationSuccessful) {
    # Define Controls consistently using $window
    $ProgressStep1 = $window.FindName("ProgressStep1")
    $ProgressStep2 = $window.FindName("ProgressStep2")
    $ProgressStep3 = $window.FindName("ProgressStep3")
    $ProgressStep4 = $window.FindName("ProgressStep4")
    $SelectISOScreen = $window.FindName("SelectISOScreen")
    $ISOPathTextBox = $window.FindName("ISOPathTextBox")
    $WorkingDirectoryTextBox = $window.FindName("WorkingDirectoryTextBox")
    $DownloadWin10Button = $window.FindName("DownloadWin10Button")
    $DownloadWin11Button = $window.FindName("DownloadWin11Button")
    $AddXMLFileScreen = $window.FindName("AddXMLFileScreen")
    $DownloadUWTextBox = $window.FindName("DownloadUWTextBox")
    $ManualXMLPathTextBox = $window.FindName("ManualXMLPathTextBox")
    $AddDriversScreen = $window.FindName("AddDriversScreen")
    $CreateISOScreen = $window.FindName("CreateISOScreen")
    $CloseButton = $window.FindName("CloseButton")
    $NextButton = $window.FindName("NextButton")
    $NextButton.IsEnabled = $false
    $BackButton = $window.FindName("BackButton")
    $SelectISOButton = $window.FindName("SelectISOButton")
    $SelectWorkingDirectoryButton = $window.FindName("SelectWorkingDirectoryButton")
    $StartISOExtractionButton = $window.FindName("StartISOExtractionButton")
    $ExtractISOStatusText = $window.FindName("ExtractISOStatusText")
    $AddXMLStatusText = $window.FindName("AddXMLStatusText")
    $DownloadUWXMLButton = $window.FindName("DownloadUWXMLButton")
    $SelectXMLFileButton = $window.FindName("SelectXMLFileButton")
    $AddDriversStatusText = $window.FindName("AddDriversStatusText")
    $AddDriversToImageButton = $window.FindName("AddDriversToImageButton")
    $AddRecDriversButton = $window.FindName("AddRecDriversButton")
    $AddDriversToImageTextBox = $window.FindName("AddDriversToImageTextBox")
    $AddRecDriversTextBox = $window.FindName("AddRecDriversTextBox")
    $CreateISOStatusText = $window.FindName("CreateISOStatusText")
    $GetoscdimgButton = $window.FindName("GetoscdimgButton")
    $CreateISOButton = $window.FindName("CreateISOButton")
    $SelectISOLocationButton = $window.FindName("SelectISOLocationButton")
    $CreateISOTextBox = $window.FindName("CreateISOTextBox")

    function RefreshGUI {
        [System.Windows.Forms.Application]::DoEvents()
    }

    function ShowScreen {
        Write-Host "Current Screen Index: $script:currentScreenIndex"  # Debugging line
    
        # Update the progress indicator
        Update-ProgressIndicator -currentScreen $script:currentScreenIndex
    
        # Hide all screens initially
        $SelectISOScreen.Visibility = [System.Windows.Visibility]::Collapsed
        $AddXMLFileScreen.Visibility = [System.Windows.Visibility]::Collapsed
        $AddDriversScreen.Visibility = [System.Windows.Visibility]::Collapsed
        $CreateISOScreen.Visibility = [System.Windows.Visibility]::Collapsed
    
        # Show the target screen based on the current index
        switch ($script:currentScreenIndex) {
            1 { 
                $SelectISOScreen.Visibility = [System.Windows.Visibility]::Visible
                $BackButton.IsEnabled = $false 
                $NextButton.Content = "Next"
                $NextButton.IsEnabled = $true  
            }
            2 { 
                $AddXMLFileScreen.Visibility = [System.Windows.Visibility]::Visible
                $BackButton.IsEnabled = $true  
                $NextButton.Content = "Next"
                $NextButton.IsEnabled = $true
            }
            3 { 
                $AddDriversScreen.Visibility = [System.Windows.Visibility]::Visible
                $BackButton.IsEnabled = $true  
                $NextButton.Content = "Next"
                $NextButton.IsEnabled = $true
            }
            4 { 
                $CreateISOScreen.Visibility = [System.Windows.Visibility]::Visible
                $BackButton.IsEnabled = $true  
                $NextButton.Content = "Exit"  # Change "Next" to "Exit" on the last screen
                $NextButton.IsEnabled = $true
    
                # Check if oscdimg is available when the "Create New ISO" screen loads
                CheckOscdimg
            }
        }

        RefreshGUI 
    }
    
    ShowScreen    

    # Close button function
    function CleanupAndExit {
        # Check if the working directory exists
        $workingDirExists = $Script:WorkingDirectory -and (Test-Path -Path $Script:WorkingDirectory)
    
        # If the directory doesn't exist, skip the cleanup prompt
        if (-not $workingDirExists) {
            Write-Host "No directories to clean up. Exiting without cleanup prompt."
            $window.Close()  # Close the window
            return
        }
    
        # Show a confirmation popup with Yes, No, and Cancel options
        $result = [System.Windows.MessageBox]::Show(
            "Do you want to clean up the working directory to free up space? 
            - Selecting 'Yes' will delete the working directory. 
            - Selecting 'No' will exit without cleanup. 
            - Selecting 'Cancel' will allow you to return to the application.", 
            "Cleanup Confirmation", 
            [System.Windows.MessageBoxButton]::YesNoCancel, 
            [System.Windows.MessageBoxImage]::Question
        )
    
        # Handle the user's response
        if ($result -eq [System.Windows.MessageBoxResult]::Yes) {
            # Attempt to delete the working directory
            if ($workingDirExists) {
                try {
                    Write-Host "Attempting to delete the working directory: $Script:WorkingDirectory"
                    Remove-Item -Path $Script:WorkingDirectory -Recurse -Force -ErrorAction Stop
                    Write-Host "Working directory cleaned up successfully."
                }
                catch {
                    Write-Host "Failed to clean up the working directory: $_"
                    [System.Windows.MessageBox]::Show(
                        "Failed to delete the working directory. Error: $($_.Exception.Message)", 
                        "Cleanup Error", 
                        [System.Windows.MessageBoxButton]::OK, 
                        [System.Windows.MessageBoxImage]::Error
                    )
                }
            }
            # Close the application after cleanup
            $window.Close()
        }
        elseif ($result -eq [System.Windows.MessageBoxResult]::No) {
            # Close the application without cleanup
            Write-Host "User chose not to clean up. Exiting without cleanup."
            $window.Close()
        }
        elseif ($result -eq [System.Windows.MessageBoxResult]::Cancel) {
            # Allow the user to continue the application
            Write-Host "User canceled the cleanup process. Returning to the application."
        }
    }
    
    # Helper Functions
    function QuotePath {
        param (
            [string]$Path
        )
        if ($Path -match '\s' -and $Path -notmatch '^".*"$') {
            return '"' + $Path + '"'
        }
        return $Path
    }      
    
    function UpdateStartISOExtractionButtonState {
        if ($Script:SelectedISO -and $Script:WorkingDirectory) {
            $StartISOExtractionButton.IsEnabled = $true
        }
        else {
            $StartISOExtractionButton.IsEnabled = $false
        }
    }
    

    function SelectLocation {
        param (
            [string]$Mode = "Folder", # Accepts "Folder", "File", or "Save"
            [string]$Title = "Select a location",
            [string]$Filter = "All Files (*.*)|*.*" # Applicable only for File or Save modes
        )
    
        if ($Mode -eq "Folder") {
            $FolderBrowserDialog = New-Object System.Windows.Forms.FolderBrowserDialog
            $FolderBrowserDialog.Description = $Title
            $FolderBrowserDialog.ShowNewFolderButton = $true
    
            if ($FolderBrowserDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                return $FolderBrowserDialog.SelectedPath
            }
        }
        elseif ($Mode -eq "File") {
            $OpenFileDialog = New-Object System.Windows.Forms.OpenFileDialog
            $OpenFileDialog.Title = $Title
            $OpenFileDialog.Filter = $Filter
    
            if ($OpenFileDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                return $OpenFileDialog.FileName
            }
        }
        elseif ($Mode -eq "Save") {
            $SaveFileDialog = New-Object System.Windows.Forms.SaveFileDialog
            $SaveFileDialog.Title = $Title
            $SaveFileDialog.Filter = $Filter
    
            if ($SaveFileDialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                return $SaveFileDialog.FileName
            }
        }
    
        return $null # User canceled
    }
    
    

    function SelectWorkingDirectory {
        # Prompt the user to select a working directory
        $baseDirectory = SelectLocation -Mode "Folder" -Title "Select a directory for working files"
    
        if ($baseDirectory) {
            $Script:WorkingDirectory = Join-Path -Path $baseDirectory -ChildPath "WIMUtil"
    
            # Extract the drive letter and ensure it's valid
            $driveLetter = (Split-Path -Qualifier $baseDirectory).TrimEnd(":")
            try {
                $drive = Get-PSDrive -Name $driveLetter
                if (-not $drive) {
                    throw "Drive not found for the selected directory."
                }
            }
            catch {
                $Script:WorkingDirectory = $null
                $WorkingDirectoryTextBox.Text = "Error determining drive space. Please try again."
                [System.Windows.MessageBox]::Show(
                    "Could not determine free space for the selected directory. Please try again.", 
                    "Error", 
                    [System.Windows.MessageBoxButton]::OK, 
                    [System.Windows.MessageBoxImage]::Error
                )
                return
            }
    
            # Free space validation
            $requiredSpace = 10GB
            if ($drive.Free -ge $requiredSpace) {
                # Create the WIMUtil directory if it doesn't already exist
                if (-not (Test-Path -Path $Script:WorkingDirectory)) {
                    New-Item -ItemType Directory -Path $Script:WorkingDirectory -Force | Out-Null
                }
    
                # Update the TextBox with the actual working directory path
                SetStatusText -message "Working directory created. Click Start to continue." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
                $WorkingDirectoryTextBox.Text = "Working directory created: $Script:WorkingDirectory"
                RefreshGUI
            }
            else {
                $Script:WorkingDirectory = $null
                $WorkingDirectoryTextBox.Text = "Insufficient space. Please select a directory with at least 10GB of free space."
                [System.Windows.MessageBox]::Show(
                    "The selected drive/partition does not have enough space. Please select a different directory.", 
                    "Insufficient Space", 
                    [System.Windows.MessageBoxButton]::OK, 
                    [System.Windows.MessageBoxImage]::Error
                )
            }
        }
        UpdateStartISOExtractionButtonState
    }
    
    # Select ISO function
    function SelectISO {
        $Script:SelectedISO = SelectLocation -Mode "File" -Title "Select an ISO file" -Filter "ISO Files (*.iso)|*.iso"
        if ($Script:SelectedISO) {
            Write-Host "Selected ISO: $Script:SelectedISO"
            SetStatusText -message "Windows ISO file selected. Select a working directory next." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
            $ISOPathTextBox.Text = "Windows ISO file selected at $Script:SelectedISO"
            RefreshGUI
        }
        UpdateStartISOExtractionButtonState
    }
    
    
    # Function to extract ISO
    function ExtractISO {
        # Ensure the working directory is set and exists
        if (-not $Script:WorkingDirectory -or -not (Test-Path -Path $Script:WorkingDirectory)) {
            SetStatusText -message "Please select a working directory first." -color $Script:ErrorColor -textBlock ([ref]$ExtractISOStatusText)
            return
        }
    
        # Extract and validate the drive
        $driveLetter = (Split-Path -Qualifier $Script:WorkingDirectory).TrimEnd(":")
        try {
            $drive = Get-PSDrive -Name $driveLetter
            if (-not $drive) {
                throw "Drive not found for the selected directory."
            }
        }
        catch {
            SetStatusText -message "Error determining free space for the selected directory. Please try again." -color $Script:ErrorColor -textBlock ([ref]$ExtractISOStatusText)
            return
        }
    
        # Check if the drive has enough free space
        $requiredSpace = 10GB
        if ($drive.Free -ge $requiredSpace) {
            SetStatusText -message "Sufficient space available. Preparing working directory..." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
            RefreshGUI
    
            # Clear the working directory if it already exists
            if (Test-Path -Path $Script:WorkingDirectory) {
                SetStatusText -message "Deleting existing working directory..." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
                RefreshGUI
                Remove-Item -Path $Script:WorkingDirectory -Recurse -Force
            }
    
            # Create a fresh working directory
            SetStatusText -message "Creating new working directory..." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
            RefreshGUI
            New-Item -ItemType Directory -Path $Script:WorkingDirectory -Force | Out-Null
    
            try {
                # Mount the ISO
                SetStatusText -message "Mounting $Script:SelectedISO..." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
                RefreshGUI
                $mountResult = Mount-DiskImage -ImagePath $Script:SelectedISO -PassThru
                $driveLetter = ($mountResult | Get-Volume).DriveLetter + ":"
    
                # Copy files from the mounted ISO to the working directory
                SetStatusText -message "Copying files from ISO. This might take a while, please wait..." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
                RefreshGUI
                Copy-Item -Path "$driveLetter\*" -Destination $Script:WorkingDirectory -Recurse -Force
    
                # Remove autounattend.xml if it exists
                $autounattendPath = Join-Path -Path $Script:WorkingDirectory -ChildPath "autounattend.xml"
                if (Test-Path -Path $autounattendPath) {
                    try {
                        Remove-Item -Path $autounattendPath -Force -ErrorAction Stop
                        SetStatusText -message "autounattend.xml from the ISO was successfully removed from the working directory." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
                    }
                    catch {
                        SetStatusText -message "Failed to delete autounattend.xml: $_" -color $Script:ErrorColor -textBlock ([ref]$ExtractISOStatusText)
                    }
                }
    
                # Dismount the ISO
                SetStatusText -message "Dismounting ISO, please wait..." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
                RefreshGUI
                Dismount-DiskImage -ImagePath $Script:SelectedISO
    
                # Mark extraction as completed
                SetStatusText -message "Extraction completed. Click Next to Continue." -color $Script:SuccessColor -textBlock ([ref]$ExtractISOStatusText)
                RefreshGUI
    
                # Enable the Next Button now that extraction is complete
                $NextButton.IsEnabled = $true
            }
            catch {
                SetStatusText -message "Extraction failed: $_" -color $Script:ErrorColor -textBlock ([ref]$ExtractISOStatusText)
                RefreshGUI
                Dismount-DiskImage -ImagePath $Script:SelectedISO -ErrorAction SilentlyContinue
            }
        }
        else {
            SetStatusText -message "Not enough space on the selected drive for extraction." -color $Script:ErrorColor -textBlock ([ref]$ExtractISOStatusText)
            RefreshGUI
        }
    }
    
    
    # Download ISO functions
    function DownloadWindows10ISO {
        Start-Process "https://www.microsoft.com/software-download/windows10"
    }
    
    function DownloadWindows11ISO {
        Start-Process "https://www.microsoft.com/software-download/windows11"
    }
    
    

    # Download UnattendedWinstall XML File function
    function DownloadUWXML {
        SetStatusText -message "Downloading the latest UnattendedWinstall XML file..." -color $Script:SuccessColor -textBlock ([ref]$AddXMLStatusText)
        RefreshGUI
    
        $url = "https://github.com/memstechtips/UnattendedWinstall/raw/main/autounattend.xml"
        $destination = Join-Path -Path $Script:WorkingDirectory -ChildPath "autounattend.xml"
    
        try {
            (New-Object System.Net.WebClient).DownloadFile($url, $destination)
            SetStatusText -message "Latest UnattendedWinstall XML file added. Click Next to Continue." -color $Script:SuccessColor -textBlock ([ref]$AddXMLStatusText)
    
            # Update the DownloadUWTextBox content with the success message
            $DownloadUWTextBox.Text = "Answer file added to: $destination"
        }
        catch {
            SetStatusText -message "Failed to download the file: $_" -color $Script:ErrorColor -textBlock ([ref]$AddXMLStatusText)
        }
        RefreshGUI
    }
    


    # SelectXMLFile function
    function SelectXMLFile {
        SetStatusText -message "Please select an XML file..." -color $Script:SuccessColor -textBlock ([ref]$AddXMLStatusText)
        RefreshGUI
    
        # Use the SelectLocation function for file selection
        $selectedFile = SelectLocation -Mode "File" -Title "Select an XML file" -Filter "XML Files (*.xml)|*.xml"
    
        if ($selectedFile) {
            $destination = Join-Path -Path $Script:WorkingDirectory -ChildPath "autounattend.xml"
    
            # Check if an existing autounattend.xml file is present and delete it
            if (Test-Path -Path $destination) {
                try {
                    Remove-Item -Path $destination -Force
                    Write-Host "Existing autounattend.xml file deleted."
                }
                catch {
                    SetStatusText -message "Failed to delete existing autounattend.xml file: $_" -color $Script:ErrorColor -textBlock ([ref]$AddXMLStatusText)
                    return
                }
            }
    
            try {
                # Copy the selected file to the destination
                Copy-Item -Path $selectedFile -Destination $destination -Force
                SetStatusText -message "Selected XML file added successfully. Click Next to Continue." -color $Script:SuccessColor -textBlock ([ref]$AddXMLStatusText)
    
                # Update the ManualXMLPathTextBox with the success message
                $ManualXMLPathTextBox.Text = "Answer file added to: $destination"
            }
            catch {
                SetStatusText -message "Failed to add the selected file: $_" -color $Script:ErrorColor -textBlock ([ref]$AddXMLStatusText)
            }
        }
        RefreshGUI
    }
    
    
    function Invoke-DismCommand {
        param (
            [string]$Arguments
        )

        Write-Host "Executing DISM command: dism $Arguments"
        $process = Start-Process -FilePath 'dism.exe' -ArgumentList $Arguments -NoNewWindow -Wait -PassThru
        return $process.ExitCode
    }

    function Test-DismSuccess {
        param (
            [int]$ExitCode
        )

        # 0 = success, 3010 = success but a reboot is required to complete the operation
        return ($ExitCode -eq 0 -or $ExitCode -eq 3010)
    }

    function Get-WimImageIndexes {
        param (
            [string]$ImageFile
        )

        if (-not (Test-Path -Path $ImageFile)) {
            return @()
        }

        $output = & dism.exe /English /Get-WimInfo "/WimFile:$ImageFile" 2>&1
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            Write-Host "DISM failed to read image information from $ImageFile (exit code $exitCode): $($output -join [Environment]::NewLine)"
            return @()
        }

        $indexes = @()
        foreach ($line in $output) {
            if (([string]$line) -match '^\s*Index\s*:\s*(\d+)') {
                $indexes += [int]$Matches[1]
            }
        }
        return $indexes
    }

    function ExportDrivers {
        # Validate that the working directory is set and exists
        if (-not $Script:WorkingDirectory -or -not (Test-Path -Path $Script:WorkingDirectory)) {
            $message = "Error: Working directory is not set or does not exist. Please select and extract a Windows ISO first."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $false
        }

        if (-not (Get-Command 'dism' -ErrorAction SilentlyContinue)) {
            $message = "DISM is not available. Please ensure it is installed."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $false
        }

        # Construct the DriversDir path with literal $OEM$ and $1
        $DriversDir = Join-Path -Path $Script:WorkingDirectory -ChildPath 'Sources\$OEM$\$1\Drivers'

        try {
            # Ensure the target directory exists, create it if necessary
            if (-not (Test-Path -Path $DriversDir)) {
                Write-Host "Directory does not exist. Creating directory: $DriversDir"
                New-Item -ItemType Directory -Path $DriversDir -Force | Out-Null
            }
            else {
                Write-Host "Directory already exists: $DriversDir"
            }

            # Notify the user about the export process
            SetStatusText -message "Exporting drivers from the current Windows installation, please wait..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI
            Write-Host "Exporting drivers to $DriversDir, please wait..."

            # Quote the DriversDir path to handle spaces
            $quotedDriversDir = QuotePath -Path $DriversDir
            $dismCommand = "/English /Online /Export-Driver /Destination:$quotedDriversDir"
            $exitCode = Invoke-DismCommand -Arguments $dismCommand
            if (-not (Test-DismSuccess -ExitCode $exitCode)) {
                throw "DISM exited with code $exitCode while exporting drivers."
            }

            # Notify the user about successful completion
            SetStatusText -message "Drivers exported successfully. Click Next to Continue." -color $Script:SuccessColor -textBlock ([ref]$AddDriversStatusText)
            Write-Host "Drivers exported successfully to $DriversDir."
            RefreshGUI
            return $true
        }
        catch {
            # Handle any errors during the process
            $errorMessage = "Error exporting drivers: $($_.Exception.Message)"
            SetStatusText -message $errorMessage -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $errorMessage
            RefreshGUI
            return $false
        }
    }

    function ConvertEsdToWim {
        param (
            [string]$ImageFile
        )

        if ($ImageFile -notmatch '\.esd$') {
            # If the file is not .esd, return it unmodified
            Write-Host "Debug: Returning original ImageFile path: $ImageFile"
            return $ImageFile
        }

        $convertedWimFile = [System.IO.Path]::ChangeExtension($ImageFile, '.wim')

        # Remove a leftover WIM from an earlier failed conversion
        if (Test-Path -Path $convertedWimFile) {
            Remove-Item -Path $convertedWimFile -Force -ErrorAction SilentlyContinue
        }

        $indexes = @(Get-WimImageIndexes -ImageFile $ImageFile)
        if ($indexes.Count -eq 0) {
            $message = "Unable to determine the image indexes in $ImageFile. Conversion to WIM was skipped."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $null
        }

        $quotedImageFile = QuotePath -Path $ImageFile
        $quotedConvertedWimFile = QuotePath -Path $convertedWimFile
        $position = 0

        foreach ($index in $indexes) {
            $position++
            SetStatusText -message "Converting ESD to WIM (index $index, $position of $($indexes.Count)). This might take a while, please wait..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI
            Write-Host "Exporting image index $index from $ImageFile to $convertedWimFile"

            $dismCommand = "/English /Export-Image /SourceImageFile:$quotedImageFile /SourceIndex:$index /DestinationImageFile:$quotedConvertedWimFile /Compress:recovery /CheckIntegrity"
            $exitCode = Invoke-DismCommand -Arguments $dismCommand
            if (-not (Test-DismSuccess -ExitCode $exitCode)) {
                if (Test-Path -Path $convertedWimFile) {
                    Remove-Item -Path $convertedWimFile -Force -ErrorAction SilentlyContinue
                }
                $message = "Error during ESD-to-WIM conversion (DISM exit code $exitCode, image index $index)."
                SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
                Write-Error $message
                return $null
            }
        }

        Write-Host "Conversion completed successfully."
        SetStatusText -message "Conversion completed successfully." -color $Script:SuccessColor -textBlock ([ref]$AddDriversStatusText)

        # Remove the original .esd file only after every index converted successfully
        try {
            Remove-Item -Path $ImageFile -Force -ErrorAction Stop
            Write-Host "Original .esd file deleted successfully."
        }
        catch {
            Write-Host "Warning: could not delete the original .esd file: $($_.Exception.Message)"
        }

        Write-Host "Debug: Returning converted WIM file path: $convertedWimFile"
        return $convertedWimFile
    }
    
    function MountWimImage {
        param (
            [string]$WimFile,
            [string]$MountDir,
            [int]$Index = 1
        )
    
        if (-not (Get-Command 'dism' -ErrorAction SilentlyContinue)) {
            $message = "DISM is not available. Please ensure it is installed."
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    
        # Verify that the WIM file exists
        if ($WimFile -isnot [string] -or -not $WimFile -or !(Test-Path -Path $WimFile)) {
            $message = "Error: WIM file not found at $WimFile"
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    
        # Ensure the mount directory exists and is empty
        if (!(Test-Path -Path $MountDir)) {
            New-Item -ItemType Directory -Path $MountDir -Force | Out-Null
        }
        elseif (Get-ChildItem -Path $MountDir -Force -ErrorAction SilentlyContinue) {
            $message = "Error: mount directory is not empty: $MountDir"
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    
        try {
            # Properly quote paths
            $quotedWimFile = QuotePath -Path $WimFile
            $quotedMountDir = QuotePath -Path $MountDir
    
            SetStatusText -message "Mounting WIM image (index $Index)..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI

            $dismCommand = "/English /Mount-Wim /WimFile:$quotedWimFile /Index:$Index /MountDir:$quotedMountDir"
            $exitCode = Invoke-DismCommand -Arguments $dismCommand
            if (-not (Test-DismSuccess -ExitCode $exitCode)) {
                $message = "Error during WIM mounting (DISM exit code $exitCode, image index $Index)."
                Write-Error $message
                SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
                return $false
            }
    
            Write-Host "WIM mounted successfully."
            SetStatusText -message "WIM mounted successfully." -color $Script:SuccessColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI
            return $true
        }
        catch {
            $message = "Error during WIM mounting: $($_.Exception.Message)"
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    }

    function AddDriversToDriverStore {
        param (
            [string]$DriverPath,
            [string]$MountDir
        )

        if (-not (Get-Command 'dism' -ErrorAction SilentlyContinue)) {
            $message = "DISM is not available. Please ensure it is installed."
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }

        if (-not (Test-Path -Path $DriverPath)) {
            $message = "Driver path not found: $DriverPath"
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    
        try {
            $quotedDriverPath = QuotePath -Path $DriverPath
            $quotedMountDir = QuotePath -Path $MountDir
    
            Write-Host "Adding drivers from $DriverPath to the Driver Store in $MountDir..."
            SetStatusText -message "Adding drivers to the Driver Store..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI

            $dismCommand = "/English /Image:$quotedMountDir /Add-Driver /Driver:$quotedDriverPath /Recurse"
            $exitCode = Invoke-DismCommand -Arguments $dismCommand
            if (-not (Test-DismSuccess -ExitCode $exitCode)) {
                $message = "Error adding drivers to the Driver Store (DISM exit code $exitCode)."
                Write-Error $message
                SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
                return $false
            }
    
            Write-Host "Drivers added to the Driver Store successfully."
            SetStatusText -message "Drivers added to the Driver Store successfully." -color $Script:SuccessColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI
            return $true
        }
        catch {
            $message = "Error adding drivers to the Driver Store: $($_.Exception.Message)"
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    }
    
    function CommitAndUnmountWim {
        param (
            [string]$MountDir
        )
    
        if (-not (Get-Command 'dism' -ErrorAction SilentlyContinue)) {
            $message = "DISM is not available. Please ensure it is installed."
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    
        try {
            $quotedMountDir = QuotePath -Path $MountDir
    
            Write-Host "Committing changes and unmounting WIM image..."
            SetStatusText -message "Committing changes and unmounting WIM image..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI

            $dismCommand = "/English /Unmount-Wim /MountDir:$quotedMountDir /Commit"
            $exitCode = Invoke-DismCommand -Arguments $dismCommand
            if (-not (Test-DismSuccess -ExitCode $exitCode)) {
                $message = "Error committing and unmounting WIM image (DISM exit code $exitCode)."
                Write-Error $message
                SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
                return $false
            }
    
            Write-Host "WIM image unmounted and changes committed successfully."
            SetStatusText -message "WIM image unmounted and changes committed successfully." -color $Script:SuccessColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI
            return $true
        }
        catch {
            $message = "Error unmounting WIM image: $($_.Exception.Message)"
            Write-Error $message
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            return $false
        }
    }

    function Dismount-WimImage {
        param (
            [string]$MountDir,
            [switch]$Discard
        )

        if (-not (Get-Command 'dism' -ErrorAction SilentlyContinue)) {
            return $false
        }

        $mode = if ($Discard) { "/Discard" } else { "/Commit" }
        try {
            $quotedMountDir = QuotePath -Path $MountDir
            Write-Host "Unmounting WIM image ($mode)..."
            $dismCommand = "/English /Unmount-Wim /MountDir:$quotedMountDir $mode"
            $exitCode = Invoke-DismCommand -Arguments $dismCommand
            return (Test-DismSuccess -ExitCode $exitCode)
        }
        catch {
            Write-Host "Error unmounting WIM image: $($_.Exception.Message)"
            return $false
        }
    }
    
    function Add-DriversToInstallImage {
        param (
            [string]$DriversDir
        )

        # Validate prerequisites
        if (-not $Script:WorkingDirectory -or -not (Test-Path -Path $Script:WorkingDirectory)) {
            $message = "Error: Working directory is not set or does not exist. Please select and extract a Windows ISO first."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return 0
        }

        if (-not (Get-Command 'dism' -ErrorAction SilentlyContinue)) {
            $message = "DISM is not available. Please ensure it is installed."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return 0
        }

        if (-not $DriversDir -or -not (Test-Path -Path $DriversDir)) {
            $message = "Drivers folder not found: $DriversDir"
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return 0
        }

        # Locate the Windows installation image (prefer an existing WIM, otherwise use the ESD)
        $sourcesDir = Join-Path -Path $Script:WorkingDirectory -ChildPath 'sources'
        $wimPath = Join-Path -Path $sourcesDir -ChildPath 'install.wim'
        $esdPath = Join-Path -Path $sourcesDir -ChildPath 'install.esd'

        $imageFile = $null
        if (Test-Path -Path $wimPath) {
            $imageFile = $wimPath
        }
        elseif (Test-Path -Path $esdPath) {
            $imageFile = $esdPath
        }
        else {
            $message = "No install.wim or install.esd was found in $sourcesDir. Please extract a Windows ISO first."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return 0
        }

        $mountDir = Join-Path -Path (Split-Path -Parent $Script:WorkingDirectory) -ChildPath ('WIMMount_' + [guid]::NewGuid().ToString('N'))

        # Convert ESD to WIM if needed
        if ($imageFile -imatch '\.esd$') {
            SetStatusText -message "Converting install.esd to install.wim..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI
            $imageFile = ConvertEsdToWim -ImageFile $imageFile
            if (-not $imageFile) {
                SetStatusText -message "Error: Failed to convert ESD to WIM." -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
                Write-Error "Error: Failed to convert ESD to WIM."
                return 0
            }
        }

        # Determine which image indexes to inject into
        $indexes = @(Get-WimImageIndexes -ImageFile $imageFile)
        if ($indexes.Count -eq 0) {
            $message = "Unable to determine the image indexes in $imageFile."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return 0
        }

        # Mount, inject, and commit each image index
        $completedIndexes = 0
        foreach ($index in $indexes) {
            $position = $completedIndexes + 1
            SetStatusText -message "Injecting drivers into image index $index ($position of $($indexes.Count))..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI

            $mounted = $false
            try {
                if (-not (MountWimImage -WimFile $imageFile -MountDir $mountDir -Index $index)) {
                    throw "Failed to mount image index $index."
                }
                $mounted = $true

                if (-not (AddDriversToDriverStore -DriverPath $DriversDir -MountDir $mountDir)) {
                    throw "Failed to add drivers to image index $index."
                }

                if (-not (CommitAndUnmountWim -MountDir $mountDir)) {
                    throw "Failed to commit and unmount image index $index."
                }
                $mounted = $false
                $completedIndexes++
            }
            catch {
                if ($mounted -and -not (Dismount-WimImage -MountDir $mountDir -Discard)) {
                    Write-Host "Warning: could not discard the mounted WIM image at $mountDir. Clean it up manually with: dism /Unmount-Wim /MountDir:`"$mountDir`" /Discard"
                }
                $message = "Error injecting drivers into image index ${index}: $($_.Exception.Message)"
                SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
                Write-Error $message
                Write-Host "The drivers are still available in $DriversDir."
                return 0
            }
        }

        # Clean up the mount directory
        if (Test-Path -Path $mountDir) {
            try {
                Remove-Item -Path $mountDir -Recurse -Force -ErrorAction Stop
                Write-Host "Mount directory cleaned up successfully."
            }
            catch {
                Write-Host "Warning: could not clean up the mount directory ${mountDir}: $($_.Exception.Message)"
            }
        }

        return $completedIndexes
    }

    function AddDriversToImage {
        # Step 1: Export drivers from the current Windows installation
        if (-not (ExportDrivers)) {
            SetStatusText -message "Error: Failed to export drivers from the current Windows installation." -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error "Error: Failed to export drivers."
            return $false
        }

        $driversDir = Join-Path -Path $Script:WorkingDirectory -ChildPath 'Sources\$OEM$\$1\Drivers'
        $exportedDriverCount = @(Get-ChildItem -Path $driversDir -Recurse -Filter '*.inf' -File -ErrorAction SilentlyContinue).Count
        if ($exportedDriverCount -eq 0) {
            $message = "No driver packages were exported from the current Windows installation. Nothing was injected into the image."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $false
        }
        Write-Host "Exported $exportedDriverCount driver package(s) to $driversDir."

        # Step 2: Inject the exported drivers into every image index
        $completedIndexes = Add-DriversToInstallImage -DriversDir $driversDir
        if ($completedIndexes -le 0) {
            return $false
        }

        $message = "Drivers exported and injected into $completedIndexes image edition(s). Click Next to Continue."
        SetStatusText -message $message -color $Script:SuccessColor -textBlock ([ref]$AddDriversStatusText)
        $AddDriversToImageTextBox.Text = "Drivers injected into $completedIndexes image edition(s) and exported to Sources\`$OEM`$\`$1\Drivers"
        RefreshGUI
        Write-Host "Driver injection process completed successfully! Injected into $completedIndexes image edition(s)."
        return $true
    }

    function AddDriversFromFolder {
        # Validate the working directory
        if (-not $Script:WorkingDirectory -or -not (Test-Path -Path $Script:WorkingDirectory)) {
            $message = "Error: Working directory is not set or does not exist. Please select and extract a Windows ISO first."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $false
        }

        if (-not (Get-Command 'dism' -ErrorAction SilentlyContinue)) {
            $message = "DISM is not available. Please ensure it is installed."
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $false
        }

        # Ask the user to select a folder containing driver packages (.inf files)
        $selectedFolder = SelectLocation -Mode "Folder" -Title "Select a folder containing driver files (.inf)"
        if (-not $selectedFolder) {
            Write-Host "No driver folder selected."
            return $false
        }

        $folderDriverCount = @(Get-ChildItem -Path $selectedFolder -Recurse -Filter '*.inf' -File -ErrorAction SilentlyContinue).Count
        if ($folderDriverCount -eq 0) {
            $message = "No .inf driver files were found in the selected folder: $selectedFolder"
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $false
        }
        Write-Host "Found $folderDriverCount driver package(s) in $selectedFolder."

        # Stage the driver folder at the media root, where Windows Setup looks for storage/network drivers
        $winpeDriverDir = Join-Path -Path $Script:WorkingDirectory -ChildPath '$WinpeDriver$'
        try {
            SetStatusText -message "Copying drivers to `$WinpeDriver`$..." -color $Script:NeutralColor -textBlock ([ref]$AddDriversStatusText)
            RefreshGUI
            if (Test-Path -Path $winpeDriverDir) {
                Remove-Item -Path $winpeDriverDir -Recurse -Force -ErrorAction Stop
            }
            New-Item -ItemType Directory -Path $winpeDriverDir -Force | Out-Null
            foreach ($item in @(Get-ChildItem -Path $selectedFolder -Force -ErrorAction Stop)) {
                Copy-Item -Path $item.FullName -Destination $winpeDriverDir -Recurse -Force -ErrorAction Stop
            }
        }
        catch {
            $message = "Error copying drivers to `$WinpeDriver`$: $($_.Exception.Message)"
            SetStatusText -message $message -color $Script:ErrorColor -textBlock ([ref]$AddDriversStatusText)
            Write-Error $message
            return $false
        }
        Write-Host "Copied $folderDriverCount driver package(s) to $winpeDriverDir."

        # Inject the staged drivers into every image index
        $completedIndexes = Add-DriversToInstallImage -DriversDir $winpeDriverDir
        if ($completedIndexes -le 0) {
            return $false
        }

        $message = "Folder drivers copied to `$WinpeDriver`$ and injected into $completedIndexes image edition(s). Click Next to Continue."
        SetStatusText -message $message -color $Script:SuccessColor -textBlock ([ref]$AddDriversStatusText)
        $AddRecDriversTextBox.Text = "Drivers injected into $completedIndexes image edition(s) from folder: $selectedFolder"
        RefreshGUI
        Write-Host "Folder driver injection completed successfully! Injected into $completedIndexes image edition(s)."
        return $true
    }
    
    
    # Function to get the SHA-256 hash of a file
    function Get-FileHashValue {
        param (
            [string]$filePath
        )

        if (Test-Path -Path $filePath) {
            $hashObject = Get-FileHash -Path $filePath -Algorithm SHA256
            return $hashObject.Hash
        }
        else {
            Write-Host "File not found at path: $filePath"
            return $null
        }
    }

    # Check if oscdimg exists on the system without checking hash or date
    function CheckOscdimg {
        $oscdimgPath = "C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe"

        if (Test-Path -Path $oscdimgPath) {
            SetStatusText -message "oscdimg detected. Select a save location to Continue." -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
            $GetoscdimgButton.IsEnabled = $false
            $CreateISOButton.IsEnabled = $true
        }
        else {
            SetStatusText -message "oscdimg not found. Please download it." -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
            $GetoscdimgButton.IsEnabled = $true
            $CreateISOButton.IsEnabled = $false
        }

        RefreshGUI  # Refresh the UI
    }

    # Function to download and validate oscdimg
    function DownloadOscdimg {
        SetStatusText -message "Preparing to download oscdimg..." -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
        RefreshGUI

        $adkOscdimgPath = "C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg"
        $oscdimgFullPath = Join-Path -Path $adkOscdimgPath -ChildPath "oscdimg.exe"

        # Ensure the ADK directory exists
        if (!(Test-Path -Path $adkOscdimgPath)) {
            New-Item -ItemType Directory -Path $adkOscdimgPath -Force | Out-Null
            SetStatusText -message "Created directory for oscdimg at: $adkOscdimgPath" -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
            RefreshGUI
        }

        # Download oscdimg to a temporary file, verify its hash, then move it into the ADK path
        $tempOscdimg = $null
        try {
            if ($oscdimgURL -notmatch '^https?://') {
                throw "oscdimg URL is not a valid HTTP(S) URL: $oscdimgURL"
            }

            SetStatusText -message "Downloading oscdimg from: $oscdimgURL" -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
            RefreshGUI

            $tempOscdimg = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ("oscdimg-{0}.exe" -f [guid]::NewGuid().ToString("N"))
            (New-Object System.Net.WebClient).DownloadFile($oscdimgURL, $tempOscdimg)
            Write-Host "oscdimg downloaded successfully from: $oscdimgURL"

            # Verify the file's hash before placing it in the ADK directory
            $actualHash = Get-FileHashValue -filePath $tempOscdimg
            if ($actualHash -ne $expectedHash) {
                SetStatusText -message "Hash mismatch! oscdimg may not be from Microsoft." -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
                Write-Host "Expected Hash: $expectedHash"
                Write-Host "Actual Hash: $actualHash"
                Remove-Item -Path $tempOscdimg -Force -ErrorAction SilentlyContinue
                $tempOscdimg = $null
                return
            }

            Move-Item -Path $tempOscdimg -Destination $oscdimgFullPath -Force
            $tempOscdimg = $null

            # File is valid, enable the Create ISO button
            SetStatusText -message "oscdimg verified. Select a save location to Continue." -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
            $GetoscdimgButton.IsEnabled = $false
            $CreateISOButton.IsEnabled = $true
        }
        catch {
            if ($tempOscdimg -and (Test-Path -Path $tempOscdimg)) {
                Remove-Item -Path $tempOscdimg -Force -ErrorAction SilentlyContinue
            }
            SetStatusText -message "Failed to download oscdimg: $($_.Exception.Message)" -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
        }

        RefreshGUI
    }
 
    function SelectNewISOLocation {
        # Ensure the working directory is set and exists
        if (-not $Script:WorkingDirectory -or -not (Test-Path -Path $Script:WorkingDirectory)) {
            [System.Windows.MessageBox]::Show(
                "Working directory is not set or does not exist. Please select a valid working directory first.", 
                "Missing Working Directory", 
                [System.Windows.MessageBoxButton]::OK, 
                [System.Windows.MessageBoxImage]::Error
            )
            return
        }
    
        # Calculate the size of the working directory
        $workingDirSize = (Get-ChildItem -Path $Script:WorkingDirectory -Recurse | Measure-Object -Property Length -Sum).Sum
        $requiredSpace = $workingDirSize + 1GB
    
        # Prompt the user to select the save location for the new ISO file
        $Script:ISOPath = SelectLocation -Mode "Save" -Title "Save the new ISO file" -Filter "ISO Files (*.iso)|*.iso"
    
        if ($Script:ISOPath) {
            # Extract the drive letter from the ISO path
            $driveLetter = (Split-Path -Qualifier $Script:ISOPath).TrimEnd(":")
    
            try {
                # Validate that the drive exists
                $drive = Get-PSDrive -Name $driveLetter
                if (-not $drive) {
                    throw "Drive not found for the selected ISO save location."
                }
    
                # Check if there's sufficient space available
                if ($drive.Free -ge $requiredSpace) {
                    # Update the TextBox with the selected save location
                    SetStatusText -message "Location Selected. Click Create ISO to continue." -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
                    $CreateISOTextBox.Text = "Location selected at $Script:ISOPath"
                    $CreateISOButton.IsEnabled = $true
                }
                else {
                    # Reset the ISO path and show an error message
                    $Script:ISOPath = $null
                    $CreateISOTextBox.Text = "Insufficient space. Please select a location with at least $([math]::Round($requiredSpace / 1GB, 2)) GB free space."
    
                    # Display a popup message
                    [System.Windows.MessageBox]::Show(
                        "The selected drive/partition does not have enough space. Please select a different location.", 
                        "Insufficient Space", 
                        [System.Windows.MessageBoxButton]::OK, 
                        [System.Windows.MessageBoxImage]::Error
                    )
                }
            }
            catch {
                # Handle cases where the drive cannot be found
                $Script:ISOPath = $null
                [System.Windows.MessageBox]::Show(
                    "Could not determine the selected drive. Please select a valid location.", 
                    "Drive Error", 
                    [System.Windows.MessageBoxButton]::OK, 
                    [System.Windows.MessageBoxImage]::Error
                )
                Write-Error "Error: $_"
            }
        }
    }
       
    # Updated CreateISO function
    function CreateISO {
        # Ensure ISO path is set
        if (-not $Script:ISOPath) {
            SetStatusText -message "No save location selected." -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
            return
        }
    
        # Ensure working directory is set
        if (-not $Script:WorkingDirectory -or -not (Test-Path -Path $Script:WorkingDirectory)) {
            SetStatusText -message "Working directory is not set or does not exist." -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
            return
        }
    
        SetStatusText -message "Creating ISO file. This might take a while, please wait..." -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
        RefreshGUI
    
        # Define paths dynamically
        $sourceDir = "$Script:WorkingDirectory"
        $oscdimgPath = "C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe"
        $etfsbootPath = "$sourceDir\boot\etfsboot.com"         # BIOS boot image
        $efisysPath = "$sourceDir\efi\microsoft\boot\efisys.bin"  # UEFI boot image
    
        # Validate paths
        if (-not (Test-Path -Path $oscdimgPath)) {
            SetStatusText -message "Oscdimg.exe not found at $oscdimgPath. Please ensure it is installed." -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
            return
        }
        if (-not (Test-Path -Path $etfsbootPath)) {
            SetStatusText -message "Boot file not found: $etfsbootPath. Ensure your working directory is correct." -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
            return
        }
        if (-not (Test-Path -Path $efisysPath)) {
            SetStatusText -message "UEFI boot file not found: $efisysPath. Ensure your working directory is correct." -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
            return
        }
    
        # Construct the arguments with dual boot support
        $arguments = "-m -o -u2 -udfver102 -bootdata:2#p0,e,b`"$etfsbootPath`"#pEF,e,b`"$efisysPath`" `"$sourceDir`" `"$Script:ISOPath`""
    
        try {
            # Use Start-Process to run oscdimg with the correct arguments for dual boot support
            Start-Process -FilePath $oscdimgPath -ArgumentList $arguments -NoNewWindow -Wait
            SetStatusText -message "Done! ISO file successfully saved at $Script:ISOPath." -color $Script:SuccessColor -textBlock ([ref]$CreateISOStatusText)
            RefreshGUI
        }
        catch {
            # Handle errors during the process
            SetStatusText -message "Failed to create ISO: $($_.Exception.Message)" -color $Script:ErrorColor -textBlock ([ref]$CreateISOStatusText)
            RefreshGUI
        }
    }

    # Attach Event Handlers after functions are defined
    $window.Add_MouseLeftButtonDown({ Window_MouseLeftButtonDown $args[0] $args[1] })
    $SelectWorkingDirectoryButton.Add_Click({ SelectWorkingDirectory })
    $SelectISOButton.Add_Click({ SelectISO })
    $StartISOExtractionButton.Add_Click({ ExtractISO })
    $DownloadWin10Button.Add_Click({ DownloadWindows10ISO })
    $DownloadWin11Button.Add_Click({ DownloadWindows11ISO })
    $CloseButton.Add_Click({ CleanupAndExit })
    $DownloadUWXMLButton.Add_Click({ DownloadUWXML })
    $SelectXMLFileButton.Add_Click({ SelectXMLFile })
    $AddDriversToImageButton.Add_Click({ AddDriversToImage })
    $AddRecDriversButton.Add_Click({ AddDriversFromFolder })
    $GetoscdimgButton.Add_Click({ DownloadOscdimg })
    $SelectISOLocationButton.Add_Click({ SelectNewISOLocation })
    $CreateISOButton.Add_Click({ CreateISO })

    # Event handler for the Next button
    $NextButton.Add_Click({
            if ($script:currentScreenIndex -eq 4) {
                # On the last screen, execute the CleanupAndExit function for "Exit"
                CleanupAndExit
            }
            else {
                # Increment to the next screen and show it
                $script:currentScreenIndex++
                ShowScreen
            }
        })
    
    
    # Event handler for the Back button
    $BackButton.Add_Click({
            Write-Host "Back button clicked"
            Write-Host "Current Screen Index before decrement: $script:currentScreenIndex"  # Debugging line
    
            if ($script:currentScreenIndex -gt 0) {
                $script:currentScreenIndex--  # Decrement the screen index to move backward
                Write-Host "Current Screen Index after decrement: $script:currentScreenIndex"  # Debugging line
                ShowScreen  # Update the visible screen
            }
            else {
                Write-Host "Back button cannot decrement as currentScreenIndex is already 0"
            }
        })

    # Force disable NextButton before showing the window
    $NextButton.IsEnabled = $false
    $window.ShowDialog()

}
else {
    Write-Host "Failed to load the XAML file. Exiting script." -ForegroundColor Red
    Pause
    exit 1
}
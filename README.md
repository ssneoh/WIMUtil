# Memory's Windows Installation Media Utility 🧰

> **Note:** This repository is a fork of the original [memstechtips/WIMUtil](https://github.com/memstechtips/WIMUtil) project by Memory, maintained at [ssneoh/WIMUtil](https://github.com/ssneoh/WIMUtil). The original repository was archived in November 2025, with its functionality integrated into [Winhance](https://github.com/memstechtips/Winhance).

---

The **Windows Installation Media Utility** (*not .WIM - Windows Imaging Format Utility*) is a simple tool designed to help optimize and customize Windows Installation Media, streamlining your Windows installs.

## Features 🛠️

- **Select Windows 10/11 ISO File** from your computer
- **Extract the ISO** to a working directory (requires at least 10 GB of free space)
- **Add `autounattend.xml` Answer File** — either the latest UnattendedWinstall file or your own custom file
- **Extract and Inject Drivers** from the current Windows installation, or add drivers from a folder you choose, into the installation media
- **Create New ISO File** with [`oscdimg.exe`](https://docs.microsoft.com/en-us/windows-hardware/manufacture/desktop/oscdimg-command-line-options), downloaded automatically and verified with a SHA-256 hash
- **Cleanup on Exit** — optionally delete the working directory to free up space

> [!NOTE]
> This tool is in alpha and a work in progress.

## Requirements 💻

- Windows 10/11
- PowerShell (run as Administrator)
- At least 10 GB of free space on the drive used for the working directory, plus additional space for the output ISO
- An internet connection (the script downloads its configuration, GUI, `oscdimg.exe`, and optionally the answer file)

## Usage Instructions 📜

1. **Open PowerShell as Administrator:**
   - **Windows 10/11**: Right-click on the **Start** button and select **Windows PowerShell (Admin)** or **Windows Terminal (Admin)**. </br> PowerShell will open in a new window.

2. **Confirm Administrator Privileges**:
   - If prompted by the User Account Control (UAC), click **Yes** to allow PowerShell to run as an administrator.

3. **Paste and Run the Command**:
   - Copy the following command:
     ```powershell
     irm "https://github.com/ssneoh/WIMUtil/raw/main/src/WIMUtil.ps1" | iex
     ```
   - To paste into PowerShell, **Right-Click** or press **Ctrl + V** in the PowerShell or Terminal window. </br> This should automatically paste your copied command.
   - Press **Enter** to execute the command.

This command downloads and executes the **WIMUtil** script directly from this repository.

## Portable / Offline Usage 📦

> **Downloads:** prebuilt [`WIMUtil-Portable.zip`](https://github.com/ssneoh/WIMUtil/releases) and `WIMUtil.exe` are attached to **GitHub Releases**, and every CI run also uploads them as the `WIMUtil-Portable` workflow artifact under **Actions**.

WIMUtil can be packaged as a self-contained, offline-capable folder/zip that uses bundled configuration, XAML GUI, core module, and `oscdimg.exe`:

```powershell
powershell -ExecutionPolicy Bypass -File .\build\New-PortablePackage.ps1
```

This creates `dist\WIMUtil-Portable.zip`. Extract it anywhere (including a USB drive) and run **`WIMUtil.cmd`**.

- No internet connection is required for the wizard, ISO extraction, driver injection, or ISO creation; all runtime assets are loaded locally and verified by SHA-256.
- `oscdimg.exe` is used from the bundled package (falling back to `%LOCALAPPDATA%\WIMUtil\oscdimg.exe` or a Windows ADK installation).
- Portable mode does not write to the registry, and the DISM mount directory is created on the local system temp drive (NTFS), so the working directory can live on an exFAT USB drive. The system drive needs enough free space for the image mount.
- The latest UnattendedWinstall answer file still requires internet access; offline, use **Select an Answer File** to add a local `.xml` file.
- If Windows blocks the extracted files, run `Unblock-File .\WIMUtil.cmd` (or unblock the ZIP before extracting).

## Native Portable App (C# WPF) 🪟

A native single-file `WIMUtil.exe` is also available (unsigned, .NET Framework 4.8 WPF — the runtime is built into Windows 10/11):

```powershell
powershell -ExecutionPolicy Bypass -File .\build\New-NativePortable.ps1
```

This creates `dist\WIMUtil.exe` (~230 KB) with the XAML GUI, configuration, and `oscdimg.exe` embedded as resources.

- No installation and no PowerShell script dependency: double-click `WIMUtil.exe`; it prompts for Administrator (UAC) when needed.
- Fully offline for the wizard, ISO extraction, driver injection, and ISO creation. `oscdimg.exe` is verified against the configured SHA-256 and extracted to `%LOCALAPPDATA%\WIMUtil\oscdimg.exe`. Only "Download the Latest UnattendedWinstall Answer File" needs the internet (use **Select an Answer File** offline).
- ISO mounting uses Windows' built-in `Mount-DiskImage` / `Dismount-DiskImage` through `powershell.exe`; driver injection uses `dism.exe`; ISO creation uses the embedded `oscdimg.exe`.
- Run `WIMUtil.exe --selftest` to verify embedded resources and core helpers without opening the UI.
- The exe is not code-signed, so SmartScreen may warn when it is downloaded from the internet (use *More info → Run anyway*, or run from a local/USB folder).

## Application Overview 🧩

Once launched, **WIMUtil** guides you through a four-part wizard:

1. **Select Windows ISO**:
   - Select a Windows ISO file already on your computer.
   - Select a working directory. WIMUtil creates a `WIMUtil` folder inside it and requires at least 10 GB of free space on that drive.
   - Click **Start** to mount the ISO and copy its contents into the working directory. Any `autounattend.xml` already present in the root of the ISO is removed.
   - If you don't have an ISO, the **Download Windows 10** and **Download Windows 11** buttons open Microsoft's official download pages in your browser.

2. **Add Answer File (`autounattend.xml`)**:
   - **Download and Add the Latest UnattendedWinstall Answer File**: downloads the latest `autounattend.xml` from [UnattendedWinstall](https://github.com/memstechtips/UnattendedWinstall) and places it in the root of the working directory.
   - **Select an Answer File**: copies a custom `.xml` file to the working directory as `autounattend.xml` (not `unattend.xml`).

3. **Add Drivers**:
   - **Extract drivers from this PC and inject them into the Windows image**: exports the drivers from the current PC with DISM to `Sources\$OEM$\$1\Drivers` in the working directory and injects them into every edition (image index) of `sources\install.wim`. If the ISO uses `install.esd`, it is converted to `install.wim` first. This step can take several minutes.
   - **Select and add drivers from a folder on your computer**: select a folder containing driver packages (`.inf` files). The folder is copied to `$WinpeDriver$` at the root of the installation media (where Windows Setup looks for storage and network drivers) and injected into every edition (image index) of `sources\install.wim`. You supply the drivers yourself (for example from your PC or motherboard vendor), so no third-party driver packages are redistributed with WIMUtil.

4. **Create New ISO**:
   - WIMUtil checks for `oscdimg.exe` under `C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg`. If it is missing, WIMUtil downloads it from the repository and verifies its SHA-256 hash before using it.
   - Select a save location for the new ISO. The target drive must have at least as much free space as the working directory plus 1 GB.
   - Click **Create ISO** to build a bootable BIOS/UEFI ISO using `oscdimg.exe`.

5. **Cleanup on Exit**:
   - After creating your ISO, WIMUtil prompts to clean up the working directory. Selecting **Yes** deletes the working directory to free up space, **No** exits without cleanup, and **Cancel** returns to the application.

## Using the Bootable ISO 🖥️

Once your bootable ISO is created, it can be used to install Windows on a Virtual Machine or create a bootable USB flash drive. I recommend using [Ventoy](https://github.com/ventoy/Ventoy). Here’s a quick guide:

- **Ventoy**
  - Download and Run `Ventoy2Disk.exe`.
  - Format your USB drive with Ventoy.
  - Simply copy the ISO to the USB drive.
  - Boot from the USB flash drive and choose your ISO.
  - Install Windows.

## Repository Layout 🗂️

| Path | Description |
| --- | --- |
| `src/WIMUtil.ps1` | Main PowerShell script: bootstrap (configuration, hash checks, module loading), WPF GUI logic, and wizard flow |
| `src/WIMUtil.Core.psm1` | Core logic module: hashing, DISM wrappers, driver staging and offline image injection, ISO argument building |
| `xaml/WIMUtilGUI.xaml` | GUI layout, downloaded at runtime |
| `config/wimutil-settings.json` | URLs and expected SHA-256 hashes for the XAML GUI, `WIMUtil.Core.psm1`, and `oscdimg.exe` |
| `assets/executables/oscdimg.exe` | Bundled copy of Microsoft's `oscdimg.exe` |
| `build/New-PortablePackage.ps1` | Builds `dist\WIMUtil-Portable.zip` from the validated repository files |
| `build/New-NativePortable.ps1` | Compiles the native C# WPF portable `dist\WIMUtil.exe` and runs its `--selftest` |
| `native/WIMUtil.cs` | Native C# (.NET Framework 4.8 WPF) port: wizard UI, ISO extraction, DISM driver injection, ISO creation |
| `packaging/WIMUtil.cmd` | Launcher included at the root of the portable package |
| `tests/Validate-Repo.ps1` | Offline repository validation (syntax, config keys, hashes, URL ownership) and optional live URL checks |
| `tests/WIMUtil.Core.Tests.ps1` | Pester tests for `WIMUtil.Core.psm1` |
| `tests/Test-PortableOffline.ps1` | Builds/unpacks the portable package and smoke-tests bootstrap with network URLs deliberately unreachable |

## Development Notes 🛠️

- The script fetches its configuration, XAML GUI, core module, and `oscdimg.exe` from `ssneoh/WIMUtil` on the branch being run (`main` by default). To test another branch or a local configuration file, run the script with `-Branch <name>` or `-ConfigUrl <path-or-url>`.
- Portable/local mode is selected automatically when `-ConfigUrl` points to a local `wimutil-settings.json` (this is what `WIMUtil.cmd` passes). In that mode the script loads `src\WIMUtil.Core.psm1` and `xaml\WIMUtilGUI.xaml` from the app folder, verifies their hashes, skips the IE registry tweak, and resolves `oscdimg.exe` from the bundled `assets\executables\oscdimg.exe` first. Pass `-Online` to allow downloading a missing local resource from the configured URL.
- The native exe (`native\WIMUtil.cs`) mirrors the PowerShell wizard/logic and embeds the same `xaml\WIMUtilGUI.xaml`, `config\wimutil-settings.json`, and `assets\executables\oscdimg.exe` at compile time. Rebuild it (`build\New-NativePortable.ps1`) whenever those files change. `native\WIMUtil.cs` targets C# 5 / .NET Framework 4.8 so it compiles with the in-box `csc.exe` and needs no paid toolchain; its `--selftest` validates the embedded resources and argument helpers.
- `oscdimg.exe` resolution order: hash-verified bundled copy → hash-verified per-user cache (`%LOCALAPPDATA%\WIMUtil\oscdimg.exe`) → installed Windows ADK path. The Download button now writes only to the per-user cache instead of Program Files.
- When the script is run from a checkout (`src\WIMUtil.ps1`) or the portable package with a local config, the local `src\WIMUtil.Core.psm1` is loaded; when run remotely via `irm ... | iex`, the core module is downloaded. In every case the module's SHA-256 is verified against `coreModuleHash` before it is imported.
- `config/wimutil-settings.json` contains the URLs and expected SHA-256 hashes for the XAML GUI, the core module, and `oscdimg.exe` (`xamlHash`, `coreModuleHash`, `expectedHash`). Whenever `xaml/WIMUtilGUI.xaml`, `src/WIMUtil.Core.psm1`, or `assets/executables/oscdimg.exe` changes, update the matching hash in the same commit.
- Run `tests/Validate-Repo.ps1` locally before committing to check script syntax, configuration keys, file hashes, and that no upstream WIMUtil URLs remain. Run `tests/WIMUtil.Core.Tests.ps1` with Pester (PowerShell 7 recommended) to test the core module. Build the portable zip with `build/New-PortablePackage.ps1` and run `tests/Test-PortableOffline.ps1` to verify the offline bootstrap path.
- Driver actions run `dism.exe` and require Administrator rights. Offline injection targets `sources\install.wim` (converting `install.esd` first) for every image index. Drivers added from a folder are also staged at the media root in `$WinpeDriver$` so Windows Setup can detect storage and network hardware before installation; `sources\boot.wim` itself is not modified.

## Original Project & Community

This fork is based on the original project by Memory. For the original project's discussions and Discord community, see:

[![Join the Discussion](https://img.shields.io/badge/Join-the%20Discussion-2D9F2D?style=for-the-badge&logo=github&logoColor=white)](https://github.com/memstechtips/WIMUtil/discussions)
[![Join Discord Community](https://img.shields.io/badge/Join-Discord%20Community-5865F2?style=for-the-badge&logo=discord&logoColor=white)](https://www.discord.gg/zWGANV8QAX)

## License

Licensed under [CC BY-NC-SA 4.0](LICENSE.txt). Original work by [memstechtips](https://github.com/memstechtips).
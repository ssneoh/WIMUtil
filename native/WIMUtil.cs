using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Threading;
using Rectangle = System.Windows.Shapes.Rectangle;

namespace WIMUtilNative
{
    internal sealed class Config
    {
        public string XamlUrl;
        public string XamlHash;
        public string OscdimgUrl;
        public string ExpectedHash;
        public string CoreModuleUrl;
        public string CoreModuleHash;

        public static Config LoadEmbedded()
        {
            byte[] bytes = Core.GetResourceBytes("wimutil-settings.json");
            string json = Encoding.UTF8.GetString(bytes);
            JavaScriptSerializer serializer = new JavaScriptSerializer();
            Dictionary<string, object> values = serializer.Deserialize<Dictionary<string, object>>(json);

            Config config = new Config();
            config.XamlUrl = values.ContainsKey("xamlUrl") ? Convert.ToString(values["xamlUrl"]) : null;
            config.XamlHash = values.ContainsKey("xamlHash") ? Convert.ToString(values["xamlHash"]) : null;
            config.OscdimgUrl = values.ContainsKey("oscdimgURL") ? Convert.ToString(values["oscdimgURL"]) : null;
            config.ExpectedHash = values.ContainsKey("expectedHash") ? Convert.ToString(values["expectedHash"]) : null;
            config.CoreModuleUrl = values.ContainsKey("coreModuleUrl") ? Convert.ToString(values["coreModuleUrl"]) : null;
            config.CoreModuleHash = values.ContainsKey("coreModuleHash") ? Convert.ToString(values["coreModuleHash"]) : null;

            if (string.IsNullOrEmpty(config.ExpectedHash) || string.IsNullOrEmpty(config.XamlHash))
            {
                throw new InvalidOperationException("Embedded configuration is missing required settings.");
            }
            return config;
        }
    }

    internal static class Core
    {
        public const string UnattendedWinstallUrl = "https://github.com/memstechtips/UnattendedWinstall/raw/main/autounattend.xml";

        public static byte[] GetResourceBytes(string resourceName)
        {
            Assembly assembly = Assembly.GetExecutingAssembly();
            using (Stream stream = assembly.GetManifestResourceStream(resourceName))
            {
                if (stream == null)
                {
                    throw new InvalidOperationException("Embedded resource not found: " + resourceName);
                }
                using (MemoryStream memory = new MemoryStream())
                {
                    stream.CopyTo(memory);
                    return memory.ToArray();
                }
            }
        }

        public static string GetBytesSha256(byte[] bytes)
        {
            using (SHA256 sha = SHA256.Create())
            {
                return BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", string.Empty);
            }
        }

        public static string GetFileSha256(string path)
        {
            return GetBytesSha256(File.ReadAllBytes(path));
        }

        public static bool IsDismSuccess(int exitCode)
        {
            return exitCode == 0 || exitCode == 3010;
        }

        public static string QuotePath(string path)
        {
            if (path == null) return path;
            bool hasWhitespace = path.IndexOfAny(new char[] { ' ', '\t', '\r', '\n' }) >= 0;
            bool alreadyQuoted = path.StartsWith("\"") && path.EndsWith("\"");
            if (hasWhitespace && !alreadyQuoted)
            {
                return "\"" + path + "\"";
            }
            return path;
        }

        public static string EscapePowerShellSingleQuoted(string value)
        {
            return value.Replace("'", "''");
        }

        public static int RunProcess(string fileName, string arguments, bool captureOutput, out string output)
        {
            ProcessStartInfo startInfo = new ProcessStartInfo(fileName, arguments);
            startInfo.UseShellExecute = false;
            startInfo.CreateNoWindow = true;
            startInfo.RedirectStandardOutput = captureOutput;
            startInfo.RedirectStandardError = captureOutput;

            using (Process process = Process.Start(startInfo))
            {
                string stdout = string.Empty;
                string stderr = string.Empty;
                if (captureOutput)
                {
                    Task<string> stdoutTask = process.StandardOutput.ReadToEndAsync();
                    Task<string> stderrTask = process.StandardError.ReadToEndAsync();
                    process.WaitForExit();
                    stdout = stdoutTask.Result;
                    stderr = stderrTask.Result;
                }
                else
                {
                    process.WaitForExit();
                }
                output = stdout + (stderr.Length > 0 ? Environment.NewLine + stderr : string.Empty);
                return process.ExitCode;
            }
        }

        public static int RunPowerShell(string script, out string output)
        {
            string arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \"$ErrorActionPreference='Stop'; " + script.Replace("\"", "\\\"") + "\"";
            return RunProcess("powershell.exe", arguments, true, out output);
        }

        public static int RunDism(string dismArguments, out string output)
        {
            string arguments = dismArguments;
            int exitCode = RunProcess("dism.exe", arguments, true, out output);
            return exitCode;
        }

        public static void RunDismChecked(string dismArguments)
        {
            string output;
            int exitCode = RunDism(dismArguments, out output);
            if (!IsDismSuccess(exitCode))
            {
                throw new InvalidOperationException("DISM exited with code " + exitCode + ": " + Truncate(output.Trim(), 600));
            }
        }

        private static string Truncate(string value, int maxLength)
        {
            if (string.IsNullOrEmpty(value)) return value;
            if (value.Length <= maxLength) return value;
            return value.Substring(0, maxLength) + "...";
        }

        public static List<int> GetWimImageIndexes(string imageFile)
        {
            if (!File.Exists(imageFile))
            {
                throw new FileNotFoundException("Image file not found", imageFile);
            }
            string output;
            int exitCode = RunDism("/English /Get-WimInfo /WimFile:" + QuotePath(imageFile), out output);
            if (exitCode != 0)
            {
                throw new InvalidOperationException("DISM failed to read image information from " + imageFile + " (exit code " + exitCode + ").");
            }
            List<int> indexes = new List<int>();
            MatchCollection matches = Regex.Matches(output, @"(?m)^\s*Index\s*:\s*(\d+)");
            foreach (Match match in matches)
            {
                int index;
                if (int.TryParse(match.Groups[1].Value, out index))
                {
                    indexes.Add(index);
                }
            }
            if (indexes.Count == 0)
            {
                throw new InvalidOperationException("Unable to determine the image indexes in " + imageFile + ".");
            }
            return indexes;
        }

        public static string GetDriversDirectory(string workingDirectory)
        {
            return Path.Combine(workingDirectory, "Sources\\$OEM$\\$1\\Drivers");
        }

        public static string GetWinPeDriverDirectory(string workingDirectory)
        {
            return Path.Combine(workingDirectory, "$WinpeDriver$");
        }

        public static string GetInstallImagePath(string workingDirectory)
        {
            string sources = Path.Combine(workingDirectory, "sources");
            string wim = Path.Combine(sources, "install.wim");
            if (File.Exists(wim)) return wim;
            string esd = Path.Combine(sources, "install.esd");
            if (File.Exists(esd)) return esd;
            return null;
        }

        public static int CountInfFiles(string directory)
        {
            if (string.IsNullOrEmpty(directory) || !Directory.Exists(directory)) return 0;
            return Directory.GetFiles(directory, "*.inf", SearchOption.AllDirectories).Length;
        }

        public static void DeleteDirectoryIfExists(string directory)
        {
            if (!string.IsNullOrEmpty(directory) && Directory.Exists(directory))
            {
                Directory.Delete(directory, true);
            }
        }

        public static void CopyDirectoryContents(string sourceDirectory, string destinationDirectory)
        {
            Directory.CreateDirectory(destinationDirectory);
            foreach (string directory in Directory.GetDirectories(sourceDirectory, "*", SearchOption.AllDirectories))
            {
                string relative = directory.Substring(sourceDirectory.Length).TrimStart('\\', '/');
                Directory.CreateDirectory(Path.Combine(destinationDirectory, relative));
            }
            foreach (string file in Directory.GetFiles(sourceDirectory, "*", SearchOption.AllDirectories))
            {
                string relative = file.Substring(sourceDirectory.Length).TrimStart('\\', '/');
                string target = Path.Combine(destinationDirectory, relative);
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                File.Copy(file, target, true);
                try { File.SetAttributes(target, FileAttributes.Normal); }
                catch { }
            }
        }

        public static int CopyDriverFolder(string sourceFolder, string destination)
        {
            if (!Directory.Exists(sourceFolder))
            {
                throw new DirectoryNotFoundException("Driver folder not found: " + sourceFolder);
            }
            int driverCount = CountInfFiles(sourceFolder);
            if (driverCount == 0)
            {
                throw new InvalidOperationException("No .inf driver files were found in the selected folder: " + sourceFolder);
            }
            if (Directory.Exists(destination))
            {
                Directory.Delete(destination, true);
            }
            CopyDirectoryContents(sourceFolder, destination);
            return driverCount;
        }

        public static string GetMountDirectory()
        {
            return Path.Combine(Path.Combine(Path.GetTempPath(), "WIMUtil"), "Mount_" + Guid.NewGuid().ToString("N"));
        }

        public static void ExportOnlineDrivers(string destination)
        {
            if (!Directory.Exists(destination))
            {
                Directory.CreateDirectory(destination);
            }
            RunDismChecked("/English /Online /Export-Driver /Destination:" + QuotePath(destination));
        }

        public static string ConvertEsdToWim(string imageFile, Action<string> onStatus)
        {
            if (!imageFile.EndsWith(".esd", StringComparison.OrdinalIgnoreCase))
            {
                return imageFile;
            }
            string convertedWim = Path.ChangeExtension(imageFile, ".wim");
            if (File.Exists(convertedWim))
            {
                try { File.Delete(convertedWim); }
                catch { }
            }

            List<int> indexes = GetWimImageIndexes(imageFile);
            int position = 0;
            foreach (int index in indexes)
            {
                position++;
                if (onStatus != null)
                {
                    onStatus("Converting ESD to WIM (index " + index + ", " + position + " of " + indexes.Count + "). This might take a while, please wait...");
                }
                string output;
                string dismArguments = "/English /Export-Image /SourceImageFile:" + QuotePath(imageFile) +
                    " /SourceIndex:" + index +
                    " /DestinationImageFile:" + QuotePath(convertedWim) +
                    " /Compress:recovery /CheckIntegrity";
                int exitCode = RunDism(dismArguments, out output);
                if (!IsDismSuccess(exitCode))
                {
                    if (File.Exists(convertedWim))
                    {
                        try { File.Delete(convertedWim); }
                        catch { }
                    }
                    throw new InvalidOperationException("ESD-to-WIM conversion failed (DISM exit code " + exitCode + ", image index " + index + ").");
                }
            }

            try { File.Delete(imageFile); }
            catch { }
            return convertedWim;
        }

        public static bool UnmountImage(string mountDirectory, bool discard)
        {
            try
            {
                string output;
                string dismArguments = "/English /Unmount-Wim /MountDir:" + QuotePath(mountDirectory) + (discard ? " /Discard" : " /Commit");
                int exitCode = RunDism(dismArguments, out output);
                return IsDismSuccess(exitCode);
            }
            catch
            {
                return false;
            }
        }

        public static int InjectIntoInstallImage(string workingDirectory, string driversDirectory, Action<string> onStatus)
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                throw new InvalidOperationException("Working directory is not set or does not exist. Please select and extract a Windows ISO first.");
            }
            if (string.IsNullOrEmpty(driversDirectory) || !Directory.Exists(driversDirectory))
            {
                throw new InvalidOperationException("Drivers folder not found: " + driversDirectory);
            }

            string imageFile = GetInstallImagePath(workingDirectory);
            if (imageFile == null)
            {
                throw new InvalidOperationException("No install.wim or install.esd was found in " + Path.Combine(workingDirectory, "sources") + ". Please extract a Windows ISO first.");
            }

            if (imageFile.EndsWith(".esd", StringComparison.OrdinalIgnoreCase))
            {
                if (onStatus != null) onStatus("Converting install.esd to install.wim...");
                imageFile = ConvertEsdToWim(imageFile, onStatus);
            }

            List<int> indexes = GetWimImageIndexes(imageFile);
            string mountDirectory = GetMountDirectory();
            int completed = 0;
            foreach (int index in indexes)
            {
                int position = completed + 1;
                if (onStatus != null)
                {
                    onStatus("Injecting drivers into image index " + index + " (" + position + " of " + indexes.Count + ")...");
                }

                bool mounted = false;
                try
                {
                    Directory.CreateDirectory(mountDirectory);
                    RunDismChecked("/English /Mount-Wim /WimFile:" + QuotePath(imageFile) + " /Index:" + index + " /MountDir:" + QuotePath(mountDirectory));
                    mounted = true;
                    RunDismChecked("/English /Image:" + QuotePath(mountDirectory) + " /Add-Driver /Driver:" + QuotePath(driversDirectory) + " /Recurse");
                    if (!UnmountImage(mountDirectory, false))
                    {
                        throw new InvalidOperationException("Failed to commit and unmount image index " + index + ".");
                    }
                    mounted = false;
                    completed++;
                }
                catch (Exception ex)
                {
                    if (mounted)
                    {
                        UnmountImage(mountDirectory, true);
                    }
                    throw new InvalidOperationException("Error injecting drivers into image index " + index + ": " + ex.Message, ex);
                }
            }

            try
            {
                if (Directory.Exists(mountDirectory))
                {
                    Directory.Delete(mountDirectory, true);
                }
            }
            catch { }

            return completed;
        }

        public static string GetOscdimgArguments(string sourceDirectory, string isoPath)
        {
            string etfsbootPath = Path.Combine(sourceDirectory, "boot\\etfsboot.com");
            string efisysPath = Path.Combine(sourceDirectory, "efi\\microsoft\\boot\\efisys.bin");
            return "-m -o -u2 -udfver102 -bootdata:2#p0,e,b\"" + etfsbootPath + "\"#pEF,e,b\"" + efisysPath + "\" \"" + sourceDirectory + "\" \"" + isoPath + "\"";
        }

        public static string EnsureOscdimg(Config config)
        {
            byte[] embeddedBytes = GetResourceBytes("oscdimg.exe");
            string embeddedHash = GetBytesSha256(embeddedBytes);
            if (!string.Equals(embeddedHash, config.ExpectedHash, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("Embedded oscdimg.exe hash mismatch. Expected " + config.ExpectedHash + ", got " + embeddedHash + ".");
            }

            string baseDirectory = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (string.IsNullOrEmpty(baseDirectory))
            {
                baseDirectory = Path.GetTempPath();
            }
            string cacheDirectory = Path.Combine(baseDirectory, "WIMUtil");
            string cachePath = Path.Combine(cacheDirectory, "oscdimg.exe");

            if (File.Exists(cachePath))
            {
                try
                {
                    if (string.Equals(GetFileSha256(cachePath), config.ExpectedHash, StringComparison.OrdinalIgnoreCase))
                    {
                        return cachePath;
                    }
                }
                catch { }
            }

            Directory.CreateDirectory(cacheDirectory);
            string tempPath = cachePath + ".tmp";
            File.WriteAllBytes(tempPath, embeddedBytes);
            if (File.Exists(cachePath))
            {
                File.Delete(cachePath);
            }
            File.Move(tempPath, cachePath);
            return cachePath;
        }

        public static long GetDirectorySize(string directory)
        {
            long total = 0;
            foreach (string file in Directory.GetFiles(directory, "*", SearchOption.AllDirectories))
            {
                try { total += new FileInfo(file).Length; }
                catch { }
            }
            return total;
        }

        public static bool IsAdministrator()
        {
            using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
            {
                WindowsPrincipal principal = new WindowsPrincipal(identity);
                return principal.IsInRole(WindowsBuiltInRole.Administrator);
            }
        }
    }

    internal sealed class Wizard
    {
        private readonly Window window;
        private readonly Config config;

        private string workingDirectory;
        private string selectedIso;
        private string isoPath;
        private int currentScreen = 1;

        private FrameworkElement selectIsoScreen;
        private FrameworkElement addXmlFileScreen;
        private FrameworkElement addDriversScreen;
        private FrameworkElement createIsoScreen;

        private TextBlock extractIsoStatusText;
        private TextBlock addXmlStatusText;
        private TextBlock addDriversStatusText;
        private TextBlock createIsoStatusText;

        private TextBox isoPathTextBox;
        private TextBox workingDirectoryTextBox;
        private TextBox downloadUwTextBox;
        private TextBox manualXmlPathTextBox;
        private TextBox addDriversToImageTextBox;
        private TextBox addRecDriversTextBox;
        private TextBox createIsoTextBox;

        private Button nextButton;
        private Button backButton;
        private Button selectIsoButton;
        private Button selectWorkingDirectoryButton;
        private Button startIsoExtractionButton;
        private Button downloadWin10Button;
        private Button downloadWin11Button;
        private Button closeButton;
        private Button downloadUwXmlButton;
        private Button selectXmlFileButton;
        private Button addDriversToImageButton;
        private Button addRecDriversButton;
        private Button getOscdimgButton;
        private Button createIsoButton;
        private Button selectIsoLocationButton;

        private Rectangle progressStep1;
        private Rectangle progressStep2;
        private Rectangle progressStep3;
        private Rectangle progressStep4;

        public Wizard(Window window, Config config)
        {
            this.window = window;
            this.config = config;
            InitializeControls();
            WireEvents();
            ShowScreen();
            nextButton.IsEnabled = false;
        }

        private T Find<T>(string name) where T : class
        {
            object result = window.FindName(name);
            if (result == null)
            {
                throw new InvalidOperationException("XAML control not found: " + name);
            }
            T typed = result as T;
            if (typed == null)
            {
                throw new InvalidOperationException("XAML control has unexpected type: " + name);
            }
            return typed;
        }

        private void InitializeControls()
        {
            selectIsoScreen = Find<FrameworkElement>("SelectISOScreen");
            addXmlFileScreen = Find<FrameworkElement>("AddXMLFileScreen");
            addDriversScreen = Find<FrameworkElement>("AddDriversScreen");
            createIsoScreen = Find<FrameworkElement>("CreateISOScreen");

            extractIsoStatusText = Find<TextBlock>("ExtractISOStatusText");
            addXmlStatusText = Find<TextBlock>("AddXMLStatusText");
            addDriversStatusText = Find<TextBlock>("AddDriversStatusText");
            createIsoStatusText = Find<TextBlock>("CreateISOStatusText");

            isoPathTextBox = Find<TextBox>("ISOPathTextBox");
            workingDirectoryTextBox = Find<TextBox>("WorkingDirectoryTextBox");
            downloadUwTextBox = Find<TextBox>("DownloadUWTextBox");
            manualXmlPathTextBox = Find<TextBox>("ManualXMLPathTextBox");
            addDriversToImageTextBox = Find<TextBox>("AddDriversToImageTextBox");
            addRecDriversTextBox = Find<TextBox>("AddRecDriversTextBox");
            createIsoTextBox = Find<TextBox>("CreateISOTextBox");

            nextButton = Find<Button>("NextButton");
            backButton = Find<Button>("BackButton");
            selectIsoButton = Find<Button>("SelectISOButton");
            selectWorkingDirectoryButton = Find<Button>("SelectWorkingDirectoryButton");
            startIsoExtractionButton = Find<Button>("StartISOExtractionButton");
            downloadWin10Button = Find<Button>("DownloadWin10Button");
            downloadWin11Button = Find<Button>("DownloadWin11Button");
            closeButton = Find<Button>("CloseButton");
            downloadUwXmlButton = Find<Button>("DownloadUWXMLButton");
            selectXmlFileButton = Find<Button>("SelectXMLFileButton");
            addDriversToImageButton = Find<Button>("AddDriversToImageButton");
            addRecDriversButton = Find<Button>("AddRecDriversButton");
            getOscdimgButton = Find<Button>("GetoscdimgButton");
            createIsoButton = Find<Button>("CreateISOButton");
            selectIsoLocationButton = Find<Button>("SelectISOLocationButton");

            progressStep1 = Find<Rectangle>("ProgressStep1");
            progressStep2 = Find<Rectangle>("ProgressStep2");
            progressStep3 = Find<Rectangle>("ProgressStep3");
            progressStep4 = Find<Rectangle>("ProgressStep4");
        }

        private void WireEvents()
        {
            window.MouseLeftButtonDown += delegate
            {
                try { window.DragMove(); }
                catch { }
            };
            selectWorkingDirectoryButton.Click += delegate { SelectWorkingDirectory(); };
            selectIsoButton.Click += delegate { SelectIso(); };
            startIsoExtractionButton.Click += delegate { ExtractIso(); };
            downloadWin10Button.Click += delegate { Process.Start("https://www.microsoft.com/software-download/windows10"); };
            downloadWin11Button.Click += delegate { Process.Start("https://www.microsoft.com/software-download/windows11"); };
            closeButton.Click += delegate { CleanupAndExit(); };
            downloadUwXmlButton.Click += delegate { DownloadUwXml(); };
            selectXmlFileButton.Click += delegate { SelectXmlFile(); };
            addDriversToImageButton.Click += delegate { AddDriversToImage(); };
            addRecDriversButton.Click += delegate { AddDriversFromFolder(); };
            getOscdimgButton.Click += delegate { EnsureOscdimgAndUpdateUi(); };
            selectIsoLocationButton.Click += delegate { SelectNewIsoLocation(); };
            createIsoButton.Click += delegate { CreateIso(); };

            nextButton.Click += delegate
            {
                if (currentScreen == 4)
                {
                    CleanupAndExit();
                }
                else
                {
                    currentScreen++;
                    ShowScreen();
                }
            };
            backButton.Click += delegate
            {
                if (currentScreen > 1)
                {
                    currentScreen--;
                    ShowScreen();
                }
            };
        }

        private void DoEvents()
        {
            window.Dispatcher.Invoke(DispatcherPriority.Background, new Action(delegate { }));
        }

        private void SetStatus(TextBlock textBlock, string message, System.Windows.Media.Brush color)
        {
            textBlock.Text = message;
            textBlock.Foreground = color;
        }

        private void SetStatusAndRefresh(TextBlock textBlock, string message, System.Windows.Media.Brush color)
        {
            SetStatus(textBlock, message, color);
            DoEvents();
        }

        private static System.Windows.Media.Brush NeutralBrush { get { return System.Windows.Media.Brushes.White; } }
        private static System.Windows.Media.Brush SuccessBrush { get { return System.Windows.Media.Brushes.Green; } }
        private static System.Windows.Media.Brush ErrorBrush { get { return System.Windows.Media.Brushes.Red; } }

        private void UpdateProgressIndicator(int screen)
        {
            System.Windows.Media.Brush active = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xFF, 0xDE, 0x00));
            System.Windows.Media.Brush inactive = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xFF, 0xEB, 0x99));
            progressStep1.Fill = screen >= 1 ? active : inactive;
            progressStep2.Fill = screen >= 2 ? active : inactive;
            progressStep3.Fill = screen >= 3 ? active : inactive;
            progressStep4.Fill = screen >= 4 ? active : inactive;
        }

        private void ShowScreen()
        {
            UpdateProgressIndicator(currentScreen);
            selectIsoScreen.Visibility = Visibility.Collapsed;
            addXmlFileScreen.Visibility = Visibility.Collapsed;
            addDriversScreen.Visibility = Visibility.Collapsed;
            createIsoScreen.Visibility = Visibility.Collapsed;

            switch (currentScreen)
            {
                case 1:
                    selectIsoScreen.Visibility = Visibility.Visible;
                    backButton.IsEnabled = false;
                    nextButton.Content = "Next";
                    nextButton.IsEnabled = true;
                    break;
                case 2:
                    addXmlFileScreen.Visibility = Visibility.Visible;
                    backButton.IsEnabled = true;
                    nextButton.Content = "Next";
                    nextButton.IsEnabled = true;
                    break;
                case 3:
                    addDriversScreen.Visibility = Visibility.Visible;
                    backButton.IsEnabled = true;
                    nextButton.Content = "Next";
                    nextButton.IsEnabled = true;
                    break;
                case 4:
                    createIsoScreen.Visibility = Visibility.Visible;
                    backButton.IsEnabled = true;
                    nextButton.Content = "Exit";
                    nextButton.IsEnabled = true;
                    CheckOscdimg();
                    break;
            }
            DoEvents();
        }

        private void UpdateStartButtonState()
        {
            startIsoExtractionButton.IsEnabled = !string.IsNullOrEmpty(selectedIso) && !string.IsNullOrEmpty(workingDirectory);
        }

        private void SelectWorkingDirectory()
        {
            using (System.Windows.Forms.FolderBrowserDialog dialog = new System.Windows.Forms.FolderBrowserDialog())
            {
                dialog.Description = "Select a directory for working files";
                dialog.ShowNewFolderButton = true;
                if (dialog.ShowDialog() != System.Windows.Forms.DialogResult.OK)
                {
                    UpdateStartButtonState();
                    return;
                }

                string baseDirectory = dialog.SelectedPath;
                string candidate = Path.Combine(baseDirectory, "WIMUtil");
                try
                {
                    string root = Path.GetPathRoot(baseDirectory);
                    DriveInfo drive = new DriveInfo(root);
                    long requiredSpace = 10L * 1024 * 1024 * 1024;
                    if (drive.AvailableFreeSpace >= requiredSpace)
                    {
                        if (!Directory.Exists(candidate))
                        {
                            Directory.CreateDirectory(candidate);
                        }
                        workingDirectory = candidate;
                        SetStatusAndRefresh(extractIsoStatusText, "Working directory created. Click Start to continue.", SuccessBrush);
                        workingDirectoryTextBox.Text = "Working directory created: " + workingDirectory;
                    }
                    else
                    {
                        workingDirectory = null;
                        workingDirectoryTextBox.Text = "Insufficient space. Please select a directory with at least 10GB of free space.";
                        MessageBox.Show(window, "The selected drive/partition does not have enough space. Please select a different directory.", "Insufficient Space", MessageBoxButton.OK, MessageBoxImage.Error);
                    }
                }
                catch (Exception ex)
                {
                    workingDirectory = null;
                    workingDirectoryTextBox.Text = "Error determining drive space. Please try again.";
                    MessageBox.Show(window, "Could not determine free space for the selected directory: " + ex.Message, "Error", MessageBoxButton.OK, MessageBoxImage.Error);
                }
            }
            UpdateStartButtonState();
        }

        private void SelectIso()
        {
            Microsoft.Win32.OpenFileDialog dialog = new Microsoft.Win32.OpenFileDialog();
            dialog.Title = "Select an ISO file";
            dialog.Filter = "ISO Files (*.iso)|*.iso";
            if (dialog.ShowDialog(window) == true)
            {
                selectedIso = dialog.FileName;
                SetStatusAndRefresh(extractIsoStatusText, "Windows ISO file selected. Select a working directory next.", SuccessBrush);
                isoPathTextBox.Text = "Windows ISO file selected at " + selectedIso;
            }
            UpdateStartButtonState();
        }

        private void ExtractIso()
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                SetStatusAndRefresh(extractIsoStatusText, "Please select a working directory first.", ErrorBrush);
                return;
            }

            try
            {
                string root = Path.GetPathRoot(workingDirectory);
                DriveInfo drive = new DriveInfo(root);
                long requiredSpace = 10L * 1024 * 1024 * 1024;
                if (drive.AvailableFreeSpace < requiredSpace)
                {
                    SetStatusAndRefresh(extractIsoStatusText, "Not enough space on the selected drive for extraction.", ErrorBrush);
                    return;
                }

                SetStatusAndRefresh(extractIsoStatusText, "Sufficient space available. Preparing working directory...", SuccessBrush);
                if (Directory.Exists(workingDirectory))
                {
                    SetStatusAndRefresh(extractIsoStatusText, "Deleting existing working directory...", SuccessBrush);
                    Directory.Delete(workingDirectory, true);
                }
                Directory.CreateDirectory(workingDirectory);

                string mountedDriveLetter = null;
                try
                {
                    SetStatusAndRefresh(extractIsoStatusText, "Mounting " + selectedIso + "...", SuccessBrush);
                    string mountScript = "(Mount-DiskImage -ImagePath '" + Core.EscapePowerShellSingleQuoted(selectedIso) + "' -PassThru | Get-Volume).DriveLetter";
                    string mountOutput;
                    int mountCode = Core.RunPowerShell(mountScript, out mountOutput);
                    mountedDriveLetter = (mountOutput ?? string.Empty).Trim();
                    if (mountCode != 0 || mountedDriveLetter.Length == 0)
                    {
                        throw new InvalidOperationException("Could not mount the ISO: " + mountOutput.Trim());
                    }

                    SetStatusAndRefresh(extractIsoStatusText, "Copying files from ISO. This might take a while, please wait...", SuccessBrush);
                    Core.CopyDirectoryContents(mountedDriveLetter + ":\\", workingDirectory);

                    string autoUnattend = Path.Combine(workingDirectory, "autounattend.xml");
                    if (File.Exists(autoUnattend))
                    {
                        File.Delete(autoUnattend);
                    }

                    SetStatusAndRefresh(extractIsoStatusText, "Dismounting ISO, please wait...", SuccessBrush);
                    DismountIso(selectedIso);
                    mountedDriveLetter = null;

                    SetStatusAndRefresh(extractIsoStatusText, "Extraction completed. Click Next to Continue.", SuccessBrush);
                    nextButton.IsEnabled = true;
                }
                catch (Exception ex)
                {
                    SetStatusAndRefresh(extractIsoStatusText, "Extraction failed: " + ex.Message, ErrorBrush);
                }
                finally
                {
                    if (mountedDriveLetter != null)
                    {
                        DismountIso(selectedIso);
                    }
                }
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(extractIsoStatusText, "Extraction failed: " + ex.Message, ErrorBrush);
            }
        }

        private void DismountIso(string iso)
        {
            try
            {
                string output;
                Core.RunPowerShell("Dismount-DiskImage -ImagePath '" + Core.EscapePowerShellSingleQuoted(iso) + "'", out output);
            }
            catch { }
        }

        private void DownloadUwXml()
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                SetStatusAndRefresh(addXmlStatusText, "Please select and extract a Windows ISO first.", ErrorBrush);
                return;
            }

            SetStatusAndRefresh(addXmlStatusText, "Downloading the latest UnattendedWinstall XML file...", SuccessBrush);
            string destination = Path.Combine(workingDirectory, "autounattend.xml");
            try
            {
                using (WebClient client = new WebClient())
                {
                    client.DownloadFile(Core.UnattendedWinstallUrl, destination);
                }
                SetStatusAndRefresh(addXmlStatusText, "Latest UnattendedWinstall XML file added. Click Next to Continue.", SuccessBrush);
                downloadUwTextBox.Text = "Answer file added to: " + destination;
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(addXmlStatusText, "Failed to download the UnattendedWinstall answer file (an internet connection is required). Use 'Select an Answer File' to add a local XML offline. Error: " + ex.Message, ErrorBrush);
            }
        }

        private void SelectXmlFile()
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                SetStatusAndRefresh(addXmlStatusText, "Please select and extract a Windows ISO first.", ErrorBrush);
                return;
            }

            Microsoft.Win32.OpenFileDialog dialog = new Microsoft.Win32.OpenFileDialog();
            dialog.Title = "Select an XML file";
            dialog.Filter = "XML Files (*.xml)|*.xml";
            if (dialog.ShowDialog(window) != true)
            {
                return;
            }

            string destination = Path.Combine(workingDirectory, "autounattend.xml");
            try
            {
                if (File.Exists(destination))
                {
                    File.SetAttributes(destination, FileAttributes.Normal);
                    File.Delete(destination);
                }
                File.Copy(dialog.FileName, destination, true);
                SetStatusAndRefresh(addXmlStatusText, "Selected XML file added successfully. Click Next to Continue.", SuccessBrush);
                manualXmlPathTextBox.Text = "Answer file added to: " + destination;
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(addXmlStatusText, "Failed to add the selected file: " + ex.Message, ErrorBrush);
            }
        }

        private bool ExportDrivers()
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                SetStatusAndRefresh(addDriversStatusText, "Error: Working directory is not set or does not exist. Please select and extract a Windows ISO first.", ErrorBrush);
                return false;
            }
            string driversDirectory = Core.GetDriversDirectory(workingDirectory);
            try
            {
                SetStatusAndRefresh(addDriversStatusText, "Exporting drivers from the current Windows installation, please wait...", NeutralBrush);
                Core.ExportOnlineDrivers(driversDirectory);
                SetStatusAndRefresh(addDriversStatusText, "Drivers exported successfully. Click Next to Continue.", SuccessBrush);
                return true;
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(addDriversStatusText, "Error exporting drivers: " + ex.Message, ErrorBrush);
                return false;
            }
        }

        private int InjectWithStatus(string driversDirectory)
        {
            try
            {
                int completed = Core.InjectIntoInstallImage(workingDirectory, driversDirectory, delegate(string message)
                {
                    SetStatusAndRefresh(addDriversStatusText, message, NeutralBrush);
                });
                return completed;
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(addDriversStatusText, "Error injecting drivers: " + ex.Message, ErrorBrush);
                return 0;
            }
        }

        private void AddDriversToImage()
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                SetStatusAndRefresh(addDriversStatusText, "Error: Working directory is not set or does not exist. Please select and extract a Windows ISO first.", ErrorBrush);
                return;
            }
            if (!ExportDrivers())
            {
                SetStatusAndRefresh(addDriversStatusText, "Error: Failed to export drivers from the current Windows installation.", ErrorBrush);
                return;
            }

            string driversDirectory = Core.GetDriversDirectory(workingDirectory);
            int exportedDriverCount = Core.CountInfFiles(driversDirectory);
            if (exportedDriverCount == 0)
            {
                SetStatusAndRefresh(addDriversStatusText, "No driver packages were exported from the current Windows installation. Nothing was injected into the image.", ErrorBrush);
                return;
            }

            int completed = InjectWithStatus(driversDirectory);
            if (completed <= 0)
            {
                return;
            }

            SetStatusAndRefresh(addDriversStatusText, "Drivers exported and injected into " + completed + " image edition(s). Click Next to Continue.", SuccessBrush);
            addDriversToImageTextBox.Text = "Drivers injected into " + completed + " image edition(s) and exported to Sources\\$OEM$\\$1\\Drivers";
        }

        private void AddDriversFromFolder()
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                SetStatusAndRefresh(addDriversStatusText, "Error: Working directory is not set or does not exist. Please select and extract a Windows ISO first.", ErrorBrush);
                return;
            }

            string selectedFolder;
            using (System.Windows.Forms.FolderBrowserDialog dialog = new System.Windows.Forms.FolderBrowserDialog())
            {
                dialog.Description = "Select a folder containing driver files (.inf)";
                if (dialog.ShowDialog() != System.Windows.Forms.DialogResult.OK)
                {
                    return;
                }
                selectedFolder = dialog.SelectedPath;
            }

            if (Core.CountInfFiles(selectedFolder) == 0)
            {
                SetStatusAndRefresh(addDriversStatusText, "No .inf driver files were found in the selected folder: " + selectedFolder, ErrorBrush);
                return;
            }

            string winpeDriverDirectory = Core.GetWinPeDriverDirectory(workingDirectory);
            int copiedCount;
            try
            {
                SetStatusAndRefresh(addDriversStatusText, "Copying drivers to $WinpeDriver$...", NeutralBrush);
                copiedCount = Core.CopyDriverFolder(selectedFolder, winpeDriverDirectory);
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(addDriversStatusText, "Error copying drivers to $WinpeDriver$: " + ex.Message, ErrorBrush);
                return;
            }

            int completed = InjectWithStatus(winpeDriverDirectory);
            if (completed <= 0)
            {
                return;
            }

            SetStatusAndRefresh(addDriversStatusText, "Folder drivers copied to $WinpeDriver$ and injected into " + completed + " image edition(s). Click Next to Continue.", SuccessBrush);
            addRecDriversTextBox.Text = "Drivers injected into " + completed + " image edition(s) from folder: " + selectedFolder;
        }

        private void EnsureOscdimgAndUpdateUi()
        {
            try
            {
                Core.EnsureOscdimg(config);
                SetStatusAndRefresh(createIsoStatusText, "oscdimg verified. Select a save location to Continue.", SuccessBrush);
                getOscdimgButton.IsEnabled = false;
                createIsoButton.IsEnabled = true;
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(createIsoStatusText, "Failed to prepare oscdimg: " + ex.Message, ErrorBrush);
            }
        }

        private void CheckOscdimg()
        {
            try
            {
                Core.EnsureOscdimg(config);
                SetStatusAndRefresh(createIsoStatusText, "oscdimg detected. Select a save location to Continue.", SuccessBrush);
                getOscdimgButton.IsEnabled = false;
                createIsoButton.IsEnabled = true;
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(createIsoStatusText, "oscdimg not available: " + ex.Message, ErrorBrush);
                getOscdimgButton.IsEnabled = true;
                createIsoButton.IsEnabled = false;
            }
        }

        private void SelectNewIsoLocation()
        {
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                MessageBox.Show(window, "Working directory is not set or does not exist. Please select a valid working directory first.", "Missing Working Directory", MessageBoxButton.OK, MessageBoxImage.Error);
                return;
            }

            long requiredSpace = Core.GetDirectorySize(workingDirectory) + 1073741824L;

            Microsoft.Win32.SaveFileDialog dialog = new Microsoft.Win32.SaveFileDialog();
            dialog.Title = "Save the new ISO file";
            dialog.Filter = "ISO Files (*.iso)|*.iso";
            if (dialog.ShowDialog(window) != true)
            {
                return;
            }

            try
            {
                DriveInfo drive = new DriveInfo(Path.GetPathRoot(dialog.FileName));
                if (drive.AvailableFreeSpace >= requiredSpace)
                {
                    isoPath = dialog.FileName;
                    SetStatusAndRefresh(createIsoStatusText, "Location Selected. Click Create ISO to continue.", SuccessBrush);
                    createIsoTextBox.Text = "Location selected at " + isoPath;
                    createIsoButton.IsEnabled = true;
                }
                else
                {
                    isoPath = null;
                    createIsoTextBox.Text = "Insufficient space. Please select a location with at least " + Math.Round(requiredSpace / 1073741824.0, 2) + " GB free space.";
                    MessageBox.Show(window, "The selected drive/partition does not have enough space. Please select a different location.", "Insufficient Space", MessageBoxButton.OK, MessageBoxImage.Error);
                }
            }
            catch (Exception ex)
            {
                isoPath = null;
                MessageBox.Show(window, "Could not determine the selected drive. Please select a valid location. Error: " + ex.Message, "Drive Error", MessageBoxButton.OK, MessageBoxImage.Error);
            }
        }

        private void CreateIso()
        {
            if (string.IsNullOrEmpty(isoPath))
            {
                SetStatusAndRefresh(createIsoStatusText, "No save location selected.", ErrorBrush);
                return;
            }
            if (string.IsNullOrEmpty(workingDirectory) || !Directory.Exists(workingDirectory))
            {
                SetStatusAndRefresh(createIsoStatusText, "Working directory is not set or does not exist.", ErrorBrush);
                return;
            }

            SetStatusAndRefresh(createIsoStatusText, "Creating ISO file. This might take a while, please wait...", SuccessBrush);

            string oscdimgPath;
            try
            {
                oscdimgPath = Core.EnsureOscdimg(config);
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(createIsoStatusText, "Oscdimg.exe not found: " + ex.Message, ErrorBrush);
                return;
            }

            string etfsbootPath = Path.Combine(workingDirectory, "boot\\etfsboot.com");
            string efisysPath = Path.Combine(workingDirectory, "efi\\microsoft\\boot\\efisys.bin");
            if (!File.Exists(etfsbootPath))
            {
                SetStatusAndRefresh(createIsoStatusText, "Boot file not found: " + etfsbootPath + ". Ensure your working directory is correct.", ErrorBrush);
                return;
            }
            if (!File.Exists(efisysPath))
            {
                SetStatusAndRefresh(createIsoStatusText, "UEFI boot file not found: " + efisysPath + ". Ensure your working directory is correct.", ErrorBrush);
                return;
            }

            string arguments = Core.GetOscdimgArguments(workingDirectory, isoPath);
            try
            {
                string output;
                int exitCode = Core.RunProcess(oscdimgPath, arguments, true, out output);
                if (exitCode != 0)
                {
                    throw new InvalidOperationException("oscdimg.exe exited with code " + exitCode + ": " + output.Trim());
                }
                SetStatusAndRefresh(createIsoStatusText, "Done! ISO file successfully saved at " + isoPath + ".", SuccessBrush);
            }
            catch (Exception ex)
            {
                SetStatusAndRefresh(createIsoStatusText, "Failed to create ISO: " + ex.Message, ErrorBrush);
            }
        }

        private void CleanupAndExit()
        {
            bool workingDirectoryExists = !string.IsNullOrEmpty(workingDirectory) && Directory.Exists(workingDirectory);
            if (!workingDirectoryExists)
            {
                window.Close();
                return;
            }

            MessageBoxResult result = MessageBox.Show(window,
                "Do you want to clean up the working directory to free up space? \n- Selecting 'Yes' will delete the working directory. \n- Selecting 'No' will exit without cleanup. \n- Selecting 'Cancel' will allow you to return to the application.",
                "Cleanup Confirmation", MessageBoxButton.YesNoCancel, MessageBoxImage.Question);

            if (result == MessageBoxResult.Yes)
            {
                try
                {
                    Directory.Delete(workingDirectory, true);
                }
                catch (Exception ex)
                {
                    MessageBox.Show(window, "Failed to delete the working directory. Error: " + ex.Message, "Cleanup Error", MessageBoxButton.OK, MessageBoxImage.Error);
                }
                window.Close();
            }
            else if (result == MessageBoxResult.No)
            {
                window.Close();
            }
        }
    }

    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            bool selfTest = args.Length > 0 && string.Equals(args[0], "--selftest", StringComparison.OrdinalIgnoreCase);
            if (selfTest)
            {
                return RunSelfTest();
            }

            if (!Core.IsAdministrator())
            {
                try
                {
                    ProcessStartInfo startInfo = new ProcessStartInfo(Assembly.GetExecutingAssembly().Location);
                    startInfo.UseShellExecute = true;
                    startInfo.Verb = "runas";
                    Process.Start(startInfo);
                    return 0;
                }
                catch
                {
                    MessageBox.Show("WIMUtil must be run as Administrator. Please approve the UAC prompt or run it from an elevated prompt.", "WIMUtil", MessageBoxButton.OK, MessageBoxImage.Error);
                    return 1;
                }
            }

            try
            {
                Config config = Config.LoadEmbedded();
                Window window;
                byte[] xamlBytes = Core.GetResourceBytes("WIMUtilGUI.xaml");
                using (MemoryStream xamlStream = new MemoryStream(xamlBytes))
                {
                    window = (Window)XamlReader.Load(xamlStream);
                }

                Wizard wizard = new Wizard(window, config);
                System.Windows.Application application = new System.Windows.Application();
                application.ShutdownMode = ShutdownMode.OnMainWindowClose;
                application.Run(window);
                GC.KeepAlive(wizard);
                return 0;
            }
            catch (Exception ex)
            {
                MessageBox.Show("WIMUtil failed to start: " + ex.Message, "WIMUtil", MessageBoxButton.OK, MessageBoxImage.Error);
                return 1;
            }
        }

        private static int RunSelfTest()
        {
            try
            {
                Config config = Config.LoadEmbedded();
                if (string.IsNullOrEmpty(config.XamlHash) || string.IsNullOrEmpty(config.ExpectedHash))
                {
                    throw new InvalidOperationException("Embedded config is incomplete.");
                }

                byte[] oscdimgBytes = Core.GetResourceBytes("oscdimg.exe");
                string oscdimgHash = Core.GetBytesSha256(oscdimgBytes);
                if (!string.Equals(oscdimgHash, config.ExpectedHash, StringComparison.OrdinalIgnoreCase))
                {
                    throw new InvalidOperationException("Embedded oscdimg.exe hash mismatch.");
                }

                byte[] xamlBytes = Core.GetResourceBytes("WIMUtilGUI.xaml");
                using (MemoryStream stream = new MemoryStream(xamlBytes))
                {
                    Window window = (Window)XamlReader.Load(stream);
                    if (window == null)
                    {
                        throw new InvalidOperationException("Embedded XAML did not produce a Window.");
                    }
                }

                string expectedArguments = "-m -o -u2 -udfver102 -bootdata:2#p0,e,b\"C:\\Media\\boot\\etfsboot.com\"#pEF,e,b\"C:\\Media\\efi\\microsoft\\boot\\efisys.bin\" \"C:\\Media\" \"C:\\Out\\new.iso\"";
                string actualArguments = Core.GetOscdimgArguments("C:\\Media", "C:\\Out\\new.iso");
                if (actualArguments != expectedArguments)
                {
                    throw new InvalidOperationException("oscdimg argument generation mismatch.");
                }

                if (Core.QuotePath("C:\\My Media\\install.wim") != "\"C:\\My Media\\install.wim\"")
                {
                    throw new InvalidOperationException("QuotePath test failed.");
                }
                if (Core.QuotePath("C:\\Media\\install.wim") != "C:\\Media\\install.wim")
                {
                    throw new InvalidOperationException("QuotePath test failed.");
                }

                return 0;
            }
            catch (Exception ex)
            {
                try
                {
                    File.WriteAllText(Path.Combine(Path.GetTempPath(), "WIMUtil-selftest-error.txt"), ex.ToString());
                }
                catch { }
                return 1;
            }
        }
    }
}
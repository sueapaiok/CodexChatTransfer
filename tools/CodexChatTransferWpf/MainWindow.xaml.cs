using Microsoft.Win32;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace CodexChatTransferWpf;

public partial class MainWindow : Window
{
    private const string AppVersion = "0.6.0";
    private readonly ObservableCollection<ThreadEntry> _visibleThreads = [];
    private readonly List<ThreadEntry> _allThreads = [];
    private readonly string _toolsDir;
    private string _codexHome;

    public MainWindow()
    {
        InitializeComponent();

        var args = Environment.GetCommandLineArgs();
        _toolsDir = GetOption(args, "--tools-dir") ?? AppContext.BaseDirectory;
        _codexHome = GetOption(args, "--codex-home") ?? ResolveCodexHome(_toolsDir);

        ThreadGrid.ItemsSource = _visibleThreads;
        VersionText.Text = $"v{AppVersion}";
        UpdatePathText();
        SearchBox.TextChanged += (_, _) => ApplyFilter();
        Loaded += async (_, _) => await RefreshThreadListAsync();
    }

    private static string? GetOption(string[] args, string name)
    {
        for (var i = 0; i < args.Length - 1; i++)
        {
            if (string.Equals(args[i], name, StringComparison.OrdinalIgnoreCase))
            {
                return args[i + 1];
            }
        }

        return null;
    }

    private static string ResolveCodexHome(string toolsDir)
    {
        var envHome = Environment.GetEnvironmentVariable("CODEX_HOME");
        if (!string.IsNullOrWhiteSpace(envHome))
        {
            return Path.GetFullPath(envHome);
        }

        var userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var userCodex = Path.GetFullPath(Path.Combine(userProfile, ".codex"));
        if (Directory.Exists(userCodex))
        {
            return userCodex;
        }

        var candidates = new[]
        {
            Environment.CurrentDirectory,
            toolsDir,
            Directory.GetParent(toolsDir)?.FullName,
            Directory.GetParent(Directory.GetParent(toolsDir)?.FullName ?? toolsDir)?.FullName
        };

        foreach (var root in candidates.Where(static x => !string.IsNullOrWhiteSpace(x)).Distinct(StringComparer.OrdinalIgnoreCase))
        {
            var candidate = Path.GetFullPath(Path.Combine(root!, ".codex"));
            if (Directory.Exists(candidate))
            {
                return candidate;
            }
        }

        return userCodex;
    }

    private async Task RefreshThreadListAsync()
    {
        await RunBusyAsync(async () =>
        {
            var json = await RunCliAsync(["-CommandName", "List", "-CodexHome", _codexHome]);
            var threads = JsonSerializer.Deserialize<List<ThreadEntry>>(json, JsonOptions()) ?? [];
            _allThreads.Clear();
            _allThreads.AddRange(threads.Where(static x => !string.IsNullOrWhiteSpace(x.Id)));
            ApplyFilter();
            var hiddenCount = _allThreads.Count(static x => !x.HasFolder);
            StatusText.Text = hiddenCount > 0 && ShowNoFolderCheckBox.IsChecked != true
                ? $"Loaded {_allThreads.Count} chat(s). Hidden No Folder: {hiddenCount}."
                : $"Loaded {_allThreads.Count} chat(s).";
        });
    }

    private void ApplyFilter()
    {
        var query = SearchBox.Text.Trim();
        var showNoFolder = ShowNoFolderCheckBox.IsChecked == true;
        var filtered = _allThreads.Where(item =>
            (showNoFolder || item.HasFolder) &&
            (string.IsNullOrWhiteSpace(query) ||
             Contains(item.ThreadName, query) ||
             Contains(item.ProjectName, query) ||
             Contains(item.ProjectPath, query) ||
             Contains(item.Id, query) ||
             Contains(item.UpdatedAtDisplay, query) ||
             Contains(item.CreatedAtDisplay, query))).ToList();

        _visibleThreads.Clear();
        foreach (var item in filtered)
        {
            _visibleThreads.Add(item);
        }

        var hiddenCount = _allThreads.Count(static x => !x.HasFolder);
        var hiddenText = hiddenCount > 0 && !showNoFolder ? $" Hidden No Folder: {hiddenCount}." : "";
        StatusText.Text = string.IsNullOrWhiteSpace(query)
            ? $"Showing {filtered.Count} chat(s).{hiddenText}"
            : $"Showing {filtered.Count} chat(s) matching '{query}'.{hiddenText}";
    }

    private void UpdatePathText()
    {
        PathText.Text = $"Codex data folder: {_codexHome}";
    }

    private static bool Contains(string? value, string query)
    {
        return value?.Contains(query, StringComparison.OrdinalIgnoreCase) == true;
    }

    private async void RefreshButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            await RefreshThreadListAsync();
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
        }
    }

    private async void ChooseFolderButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var dialog = new OpenFolderDialog
            {
                Title = "Choose Codex data folder",
                InitialDirectory = Directory.Exists(_codexHome) ? _codexHome : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile)
            };

            if (dialog.ShowDialog(this) != true)
            {
                return;
            }

            _codexHome = Path.GetFullPath(dialog.FolderName);
            UpdatePathText();
            await RefreshThreadListAsync();
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
        }
    }

    private void SelectAllButton_Click(object sender, RoutedEventArgs e)
    {
        foreach (var item in _visibleThreads)
        {
            item.IsSelected = true;
        }
        UpdateSelectionStatus();
    }

    private void ClearSelectionButton_Click(object sender, RoutedEventArgs e)
    {
        foreach (var item in _visibleThreads)
        {
            item.IsSelected = false;
        }
        UpdateSelectionStatus();
    }

    private void SelectionCheckBox_Changed(object sender, RoutedEventArgs e)
    {
        UpdateSelectionStatus();
    }

    private void ShowNoFolderCheckBox_Changed(object sender, RoutedEventArgs e)
    {
        ApplyFilter();
    }

    private void UpdateSelectionStatus()
    {
        var selectedCount = _visibleThreads.Count(static x => x.IsSelected);
        StatusText.Text = selectedCount > 0 ? $"{selectedCount} chat(s) selected." : "Selection cleared.";
    }

    private async void ExportButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var selected = _visibleThreads.Where(static x => x.IsSelected).ToList();
            if (selected.Count == 0)
            {
                ShowInfo("Select one or more chats first.");
                return;
            }

            var safeName = selected.Count == 1 && !string.IsNullOrWhiteSpace(selected[0].ThreadName)
                ? MakeSafeFileName(selected[0].ThreadName!)
                : $"selected-{selected.Count}-chats";

            List<AttachmentEntry> attachments = [];
            await RunBusyAsync(async () =>
            {
                var previewArgs = new List<string> { "-CommandName", "PreviewAttachments", "-CodexHome", _codexHome, "-ThreadIds" };
                previewArgs.AddRange(selected.Select(static x => x.Id).Where(static x => !string.IsNullOrWhiteSpace(x))!);
                var previewJson = await RunCliAsync(previewArgs);
                attachments = JsonSerializer.Deserialize<List<AttachmentEntry>>(previewJson, JsonOptions()) ?? [];
            });

            var useAttachmentSelection = true;
            List<string> selectedAttachmentPaths = [];
            if (attachments.Count > 0)
            {
                var attachmentResult = ShowAttachmentSelectionWindow(attachments);
                if (attachmentResult is null)
                {
                    return;
                }

                selectedAttachmentPaths = attachmentResult;
            }

            var dialog = new SaveFileDialog
            {
                Filter = "Zip package (*.zip)|*.zip",
                FileName = $"codex-chats-{safeName}.zip"
            };
            if (dialog.ShowDialog(this) != true)
            {
                return;
            }

            await RunBusyAsync(async () =>
            {
                var args = new List<string> { "-CommandName", "Export", "-CodexHome", _codexHome, "-DestinationZip", dialog.FileName, "-ThreadIds" };
                args.AddRange(selected.Select(static x => x.Id).Where(static x => !string.IsNullOrWhiteSpace(x))!);
                if (useAttachmentSelection)
                {
                    args.Add("-UseAttachmentSelection");
                    if (selectedAttachmentPaths.Count > 0)
                    {
                        args.Add("-IncludedAttachmentPaths");
                        args.AddRange(selectedAttachmentPaths);
                    }
                }
                var json = await RunCliAsync(args);
                var result = JsonSerializer.Deserialize<TransferResult>(json, JsonOptions()) ?? new TransferResult();
                StatusText.Text = $"Exported: {result.PackagePath}";
                ShowInfo($"Export complete.\r\nChats: {result.ThreadCount}\r\nAttachments: {result.AttachmentCount}\r\n\r\n{result.PackagePath}");
            });
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
        }
    }

    private async void ImportButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var dialog = new OpenFileDialog
            {
                Filter = "Zip package (*.zip)|*.zip"
            };
            if (dialog.ShowDialog(this) != true)
            {
                return;
            }

            var confirm = MessageBox.Show(
                this,
                "Close Codex before importing if it is open on this device.\r\n\r\nImport this package now?",
                "Codex Chat Transfer",
                MessageBoxButton.OKCancel,
                MessageBoxImage.Warning);
            if (confirm != MessageBoxResult.OK)
            {
                return;
            }

            await RunBusyAsync(async () =>
            {
                var json = await RunCliAsync(["-CommandName", "Import", "-CodexHome", _codexHome, "-PackageZip", dialog.FileName]);
                var result = JsonSerializer.Deserialize<TransferResult>(json, JsonOptions()) ?? new TransferResult();
                await RefreshThreadListAsync();
                StatusText.Text = $"Imported {result.ThreadCount} chat(s).";

                var backupText = string.IsNullOrWhiteSpace(result.BackupPath) ? "" : $"\r\nBackup: {result.BackupPath}";
                var desktopText = BuildDesktopText(result.DesktopSync);
                ShowInfo($"Import complete.\r\nChats: {result.ThreadCount}\r\nFirst thread: {result.ThreadName}\r\nSession: {result.SessionPath}{backupText}{desktopText}");
            });
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
        }
    }

    private async void DetailButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            if ((sender as FrameworkElement)?.DataContext is not ThreadEntry thread || string.IsNullOrWhiteSpace(thread.Id))
            {
                return;
            }

            await RunBusyAsync(async () =>
            {
                var json = await RunCliAsync(["-CommandName", "Detail", "-CodexHome", _codexHome, "-ThreadId", thread.Id]);
                var detail = JsonSerializer.Deserialize<ThreadDetail>(json, JsonOptions()) ?? new ThreadDetail();
                ShowDetailWindow(detail);
            });
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
        }
    }

    private async void UpdateButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            await RunBusyAsync(CheckForUpdatesAsync);
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
        }
    }

    private async Task CheckForUpdatesAsync()
    {
        var configPath = Path.Combine(_toolsDir, "CodexChatTransfer.update.json");
        if (!File.Exists(configPath))
        {
            var template = new UpdateConfig
            {
                UpdateUrl = "https://github.com/sueapaiok/CodexChatTransfer/releases/latest/download/latest.json"
            };
            await File.WriteAllTextAsync(configPath, JsonSerializer.Serialize(template, new JsonSerializerOptions { WriteIndented = true }), Encoding.UTF8);
            ShowInfo($"Update config was created.\r\nEdit this file and set your update URL:\r\n\r\n{configPath}");
            return;
        }

        var config = JsonSerializer.Deserialize<UpdateConfig>(await File.ReadAllTextAsync(configPath, Encoding.UTF8), JsonOptions()) ?? new UpdateConfig();
        if (string.IsNullOrWhiteSpace(config.UpdateUrl) ||
            config.UpdateUrl.Contains("example.com", StringComparison.OrdinalIgnoreCase) ||
            config.UpdateUrl.Contains("OWNER/REPO", StringComparison.OrdinalIgnoreCase))
        {
            ShowInfo($"Set updateUrl before checking updates:\r\n\r\n{configPath}");
            return;
        }

        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        var manifestJson = await http.GetStringAsync(config.UpdateUrl);
        var manifest = JsonSerializer.Deserialize<UpdateManifest>(manifestJson, JsonOptions()) ?? throw new InvalidOperationException("Update manifest was empty.");
        if (string.IsNullOrWhiteSpace(manifest.Version) || string.IsNullOrWhiteSpace(manifest.Url))
        {
            throw new InvalidOperationException("Update manifest must include version and url.");
        }

        if (!IsNewerVersion(manifest.Version, AppVersion))
        {
            ShowInfo($"You are already on the latest version.\r\nCurrent: v{AppVersion}");
            return;
        }

        var notes = string.IsNullOrWhiteSpace(manifest.Notes) ? "" : $"\r\n\r\n{manifest.Notes}";
        var confirm = MessageBox.Show(
            this,
            $"New version available: v{manifest.Version}\r\nCurrent version: v{AppVersion}{notes}\r\n\r\nDownload and install now?",
            "Codex Chat Transfer",
            MessageBoxButton.OKCancel,
            MessageBoxImage.Information);
        if (confirm != MessageBoxResult.OK)
        {
            return;
        }

        StatusText.Text = $"Downloading update v{manifest.Version}...";
        var updateRoot = Path.Combine(Path.GetTempPath(), $"codex-chat-transfer-update-{Guid.NewGuid():N}");
        var packagePath = Path.Combine(updateRoot, "update.zip");
        var extractRoot = Path.Combine(updateRoot, "extract");
        var stagedRoot = Path.Combine(updateRoot, "staged");
        Directory.CreateDirectory(updateRoot);
        Directory.CreateDirectory(extractRoot);
        Directory.CreateDirectory(stagedRoot);

        await using (var packageStream = File.Create(packagePath))
        await using (var downloadStream = await http.GetStreamAsync(manifest.Url))
        {
            await downloadStream.CopyToAsync(packageStream);
        }

        if (!string.IsNullOrWhiteSpace(manifest.Sha256))
        {
            var actualHash = await ComputeSha256Async(packagePath);
            if (!string.Equals(actualHash, manifest.Sha256.Trim(), StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException($"Downloaded update hash did not match.\r\nExpected: {manifest.Sha256}\r\nActual: {actualHash}");
            }
        }

        ZipFile.ExtractToDirectory(packagePath, extractRoot);
        StageUpdateFiles(extractRoot, stagedRoot);
        var updaterPath = WriteUpdaterScript(updateRoot, stagedRoot, _toolsDir);

        var startInfo = new ProcessStartInfo
        {
            FileName = "powershell.exe",
            UseShellExecute = false,
            CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden
        };
        startInfo.ArgumentList.Add("-NoProfile");
        startInfo.ArgumentList.Add("-ExecutionPolicy");
        startInfo.ArgumentList.Add("Bypass");
        startInfo.ArgumentList.Add("-File");
        startInfo.ArgumentList.Add(updaterPath);
        startInfo.ArgumentList.Add("-ProcessId");
        startInfo.ArgumentList.Add(Environment.ProcessId.ToString());

        Process.Start(startInfo);
        Application.Current.Shutdown();
    }

    private static bool IsNewerVersion(string candidate, string current)
    {
        static Version Parse(string value)
        {
            var normalized = value.Trim().TrimStart('v', 'V');
            return Version.TryParse(normalized, out var version) ? version : new Version(0, 0, 0);
        }

        return Parse(candidate) > Parse(current);
    }

    private static async Task<string> ComputeSha256Async(string path)
    {
        await using var stream = File.OpenRead(path);
        var hash = await SHA256.HashDataAsync(stream);
        return Convert.ToHexString(hash).ToLowerInvariant();
    }

    private static void StageUpdateFiles(string extractRoot, string stagedRoot)
    {
        var requiredFiles = new[]
        {
            "CodexChatTransfer.exe",
            "CodexChatTransfer.Cli.ps1",
            "CodexChatTransfer.psm1"
        };

        foreach (var fileName in requiredFiles)
        {
            var match = Directory.GetFiles(extractRoot, fileName, SearchOption.AllDirectories)
                .OrderBy(static x => x.Length)
                .FirstOrDefault();
            if (string.IsNullOrWhiteSpace(match))
            {
                throw new InvalidOperationException($"Update package is missing {fileName}.");
            }

            File.Copy(match, Path.Combine(stagedRoot, fileName), overwrite: true);
        }
    }

    private static string WriteUpdaterScript(string updateRoot, string stagedRoot, string targetRoot)
    {
        var updaterPath = Path.Combine(updateRoot, "apply-update.ps1");
        var script = """
param(
    [Parameter(Mandatory = $true)]
    [int]$ProcessId
)

$ErrorActionPreference = 'Stop'
$stagedRoot = '__STAGED_ROOT__'
$targetRoot = '__TARGET_ROOT__'
$exePath = Join-Path $targetRoot 'CodexChatTransfer.exe'

try {
    Wait-Process -Id $ProcessId -Timeout 30 -ErrorAction SilentlyContinue
}
catch {
}

Start-Sleep -Milliseconds 500
Copy-Item -Force -LiteralPath (Join-Path $stagedRoot 'CodexChatTransfer.exe') -Destination $exePath
Copy-Item -Force -LiteralPath (Join-Path $stagedRoot 'CodexChatTransfer.Cli.ps1') -Destination (Join-Path $targetRoot 'CodexChatTransfer.Cli.ps1')
Copy-Item -Force -LiteralPath (Join-Path $stagedRoot 'CodexChatTransfer.psm1') -Destination (Join-Path $targetRoot 'CodexChatTransfer.psm1')
Start-Process -FilePath $exePath -WorkingDirectory $targetRoot
""";
        script = script
            .Replace("__STAGED_ROOT__", EscapePowerShellSingleQuoted(stagedRoot))
            .Replace("__TARGET_ROOT__", EscapePowerShellSingleQuoted(targetRoot));
        File.WriteAllText(updaterPath, script, Encoding.UTF8);
        return updaterPath;
    }

    private static string EscapePowerShellSingleQuoted(string value)
    {
        return value.Replace("'", "''");
    }

    private void ShowDetailWindow(ThreadDetail detail)
    {
        var window = new Window
        {
            Title = "Chat Details",
            Owner = this,
            Width = 720,
            Height = 520,
            MinWidth = 560,
            MinHeight = 380,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = System.Windows.Media.Brushes.White
        };

        var root = new Grid { Margin = new Thickness(18) };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var title = new TextBlock
        {
            Text = string.IsNullOrWhiteSpace(detail.ThreadName) ? "(no title)" : detail.ThreadName,
            FontSize = 18,
            FontWeight = FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 0, 0, 8)
        };
        root.Children.Add(title);

        var meta = new TextBlock
        {
            Text = $"Folder: {DisplayValue(detail.ProjectName)}    Created: {FormatTimestamp(detail.CreatedAt)}    Updated: {FormatTimestamp(detail.UpdatedAt)}",
            Foreground = System.Windows.Media.Brushes.DimGray,
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 0, 0, 12)
        };
        Grid.SetRow(meta, 1);
        root.Children.Add(meta);

        var textBox = new TextBox
        {
            Text = string.IsNullOrWhiteSpace(detail.FirstUserMessage) ? "(No first user message found.)" : detail.FirstUserMessage,
            IsReadOnly = true,
            TextWrapping = TextWrapping.Wrap,
            AcceptsReturn = true,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Padding = new Thickness(12),
            BorderBrush = System.Windows.Media.Brushes.LightGray,
            Background = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(248, 250, 252))
        };
        Grid.SetRow(textBox, 2);
        root.Children.Add(textBox);

        window.Content = root;
        window.ShowDialog();
    }

    private List<string>? ShowAttachmentSelectionWindow(List<AttachmentEntry> attachments)
    {
        foreach (var attachment in attachments)
        {
            attachment.IsSelected = attachment.Exists && attachment.DefaultSelected;
        }

        var items = new ObservableCollection<AttachmentEntry>(attachments);
        var window = new Window
        {
            Title = "Select Attachments",
            Owner = this,
            Width = 960,
            Height = 620,
            MinWidth = 760,
            MinHeight = 460,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = System.Windows.Media.Brushes.White
        };

        var root = new Grid { Margin = new Thickness(18) };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var title = new TextBlock
        {
            Text = "Select attachments to include",
            FontSize = 18,
            FontWeight = FontWeights.SemiBold,
            Margin = new Thickness(0, 0, 0, 6)
        };
        root.Children.Add(title);

        var summary = new TextBlock
        {
            Foreground = System.Windows.Media.Brushes.DimGray,
            Margin = new Thickness(0, 0, 0, 12)
        };
        Grid.SetRow(summary, 1);
        root.Children.Add(summary);

        void UpdateSummary()
        {
            var selectedCount = items.Count(static x => x.IsSelected);
            var missingCount = items.Count(static x => !x.Exists);
            summary.Text = $"{items.Count} attachment(s), {selectedCount} selected, {missingCount} missing.";
        }

        var grid = new DataGrid
        {
            ItemsSource = items,
            AutoGenerateColumns = false,
            CanUserAddRows = false,
            CanUserDeleteRows = false,
            IsReadOnly = false,
            GridLinesVisibility = DataGridGridLinesVisibility.Horizontal,
            HeadersVisibility = DataGridHeadersVisibility.Column,
            SelectionMode = DataGridSelectionMode.Extended
        };
        grid.Columns.Add(new DataGridCheckBoxColumn
        {
            Header = "",
            Width = 42,
            Binding = new System.Windows.Data.Binding(nameof(AttachmentEntry.IsSelected)) { Mode = System.Windows.Data.BindingMode.TwoWay }
        });
        grid.Columns.Add(new DataGridTextColumn { Header = "File", Binding = new System.Windows.Data.Binding(nameof(AttachmentEntry.FileName)), Width = new DataGridLength(220) });
        grid.Columns.Add(new DataGridTextColumn { Header = "Type", Binding = new System.Windows.Data.Binding(nameof(AttachmentEntry.Kind)), Width = new DataGridLength(90) });
        grid.Columns.Add(new DataGridTextColumn { Header = "Size", Binding = new System.Windows.Data.Binding(nameof(AttachmentEntry.SizeDisplay)), Width = new DataGridLength(90) });
        grid.Columns.Add(new DataGridTextColumn { Header = "Chat", Binding = new System.Windows.Data.Binding(nameof(AttachmentEntry.ThreadNameDisplay)), Width = new DataGridLength(180) });
        grid.Columns.Add(new DataGridTextColumn { Header = "Status", Binding = new System.Windows.Data.Binding(nameof(AttachmentEntry.StatusDisplay)), Width = new DataGridLength(90) });
        grid.Columns.Add(new DataGridTextColumn { Header = "Path", Binding = new System.Windows.Data.Binding(nameof(AttachmentEntry.OriginalPath)), Width = new DataGridLength(1, DataGridLengthUnitType.Star) });
        Grid.SetRow(grid, 2);
        root.Children.Add(grid);

        var footer = new Grid { Margin = new Thickness(0, 14, 0, 0) };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var tools = new StackPanel { Orientation = Orientation.Horizontal };
        footer.Children.Add(tools);

        Button MakeToolButton(string text, Action action)
        {
            var button = new Button { Content = text, Padding = new Thickness(12, 6, 12, 6), Margin = new Thickness(0, 0, 8, 0) };
            button.Click += (_, _) =>
            {
                action();
                UpdateSummary();
            };
            return button;
        }

        tools.Children.Add(MakeToolButton("Select All", () =>
        {
            foreach (var item in items.Where(static x => x.Exists))
            {
                item.IsSelected = true;
            }
        }));
        tools.Children.Add(MakeToolButton("Clear", () =>
        {
            foreach (var item in items)
            {
                item.IsSelected = false;
            }
        }));
        tools.Children.Add(MakeToolButton("Images Only", () =>
        {
            foreach (var item in items)
            {
                item.IsSelected = item.Exists && string.Equals(item.Kind, "Image", StringComparison.OrdinalIgnoreCase);
            }
        }));
        tools.Children.Add(MakeToolButton("Documents Only", () =>
        {
            foreach (var item in items)
            {
                item.IsSelected = item.Exists && string.Equals(item.Kind, "Document", StringComparison.OrdinalIgnoreCase);
            }
        }));

        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        Grid.SetColumn(actions, 2);
        footer.Children.Add(actions);

        var cancel = new Button { Content = "Cancel", Padding = new Thickness(14, 6, 14, 6), Margin = new Thickness(0, 0, 8, 0), IsCancel = true };
        var ok = new Button { Content = "Continue", Padding = new Thickness(14, 6, 14, 6), IsDefault = true };
        actions.Children.Add(cancel);
        actions.Children.Add(ok);

        List<string>? result = null;
        cancel.Click += (_, _) =>
        {
            window.DialogResult = false;
            window.Close();
        };
        ok.Click += (_, _) =>
        {
            result = items.Where(static x => x.IsSelected && x.Exists && !string.IsNullOrWhiteSpace(x.OriginalPath))
                .Select(static x => x.OriginalPath!)
                .ToList();
            window.DialogResult = true;
            window.Close();
        };

        foreach (var item in items)
        {
            item.PropertyChanged += (_, e) =>
            {
                if (e.PropertyName == nameof(AttachmentEntry.IsSelected))
                {
                    UpdateSummary();
                }
            };
        }

        Grid.SetRow(footer, 3);
        root.Children.Add(footer);
        window.Content = root;
        UpdateSummary();

        return window.ShowDialog() == true ? result ?? [] : null;
    }

    private static string DisplayValue(string? value)
    {
        return string.IsNullOrWhiteSpace(value) ? "No folder" : value;
    }

    private static string FormatTimestamp(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return "";
        }

        if (DateTimeOffset.TryParse(value, out var parsed))
        {
            return parsed.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss");
        }

        return value;
    }

    private static string BuildDesktopText(DesktopSyncResult? sync)
    {
        if (sync is null)
        {
            return "";
        }

        return sync.Status switch
        {
            "Updated" => $"\r\nDesktop list updated: {sync.UpdatedThreads} chat(s)." +
                         (sync.ProjectPaths is { Count: > 0 } ? "\r\nProjects:\r\n" + string.Join("\r\n", sync.ProjectPaths.Select(static x => $" - {x}")) : "") +
                         (string.IsNullOrWhiteSpace(sync.BackupPath) ? "" : $"\r\nDesktop DB backup: {sync.BackupPath}"),
            "Skipped" => $"\r\nDesktop list update skipped: {sync.Reason}",
            "Failed" => $"\r\nDesktop list update failed: {sync.Reason}",
            _ => ""
        };
    }

    private async Task RunBusyAsync(Func<Task> action)
    {
        SetBusy(true);
        try
        {
            await action();
        }
        finally
        {
            SetBusy(false);
        }
    }

    private void SetBusy(bool busy)
    {
        RefreshButton.IsEnabled = !busy;
        UpdateButton.IsEnabled = !busy;
        ChooseFolderButton.IsEnabled = !busy;
        ExportButton.IsEnabled = !busy;
        SelectAllButton.IsEnabled = !busy;
        ClearSelectionButton.IsEnabled = !busy;
        ImportButton.IsEnabled = !busy;
        SearchBox.IsEnabled = !busy;
        ShowNoFolderCheckBox.IsEnabled = !busy;
        Cursor = busy ? Cursors.Wait : null;
    }

    private async Task<string> RunCliAsync(IEnumerable<string> args)
    {
        var cliPath = Path.Combine(_toolsDir, "CodexChatTransfer.Cli.ps1");
        if (!File.Exists(cliPath))
        {
            throw new FileNotFoundException("CLI bridge was not found.", cliPath);
        }

        var startInfo = new ProcessStartInfo
        {
            FileName = "powershell.exe",
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
            CreateNoWindow = true
        };
        startInfo.ArgumentList.Add("-NoProfile");
        startInfo.ArgumentList.Add("-ExecutionPolicy");
        startInfo.ArgumentList.Add("Bypass");
        startInfo.ArgumentList.Add("-File");
        startInfo.ArgumentList.Add(cliPath);
        foreach (var arg in args)
        {
            startInfo.ArgumentList.Add(arg);
        }

        using var process = Process.Start(startInfo) ?? throw new InvalidOperationException("Failed to start PowerShell.");
        var stdoutTask = process.StandardOutput.ReadToEndAsync();
        var stderrTask = process.StandardError.ReadToEndAsync();
        await process.WaitForExitAsync();

        var stdout = await stdoutTask;
        var stderr = await stderrTask;
        if (process.ExitCode != 0)
        {
            var message = string.Join("\n", new[] { stdout, stderr }.Where(static x => !string.IsNullOrWhiteSpace(x)));
            throw new InvalidOperationException(string.IsNullOrWhiteSpace(message) ? $"PowerShell exited with code {process.ExitCode}." : message);
        }

        return stdout;
    }

    private static JsonSerializerOptions JsonOptions()
    {
        return new JsonSerializerOptions
        {
            PropertyNameCaseInsensitive = true
        };
    }

    private static string MakeSafeFileName(string value)
    {
        foreach (var invalid in Path.GetInvalidFileNameChars())
        {
            value = value.Replace(invalid, '_');
        }

        return string.IsNullOrWhiteSpace(value) ? "chat" : value;
    }

    private void ShowInfo(string message)
    {
        MessageBox.Show(this, message, "Codex Chat Transfer", MessageBoxButton.OK, MessageBoxImage.Information);
    }

    private void ShowError(string message)
    {
        MessageBox.Show(this, message, "Codex Chat Transfer", MessageBoxButton.OK, MessageBoxImage.Error);
    }
}

public sealed class ThreadEntry : INotifyPropertyChanged
{
    private bool _isSelected;

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool IsSelected
    {
        get => _isSelected;
        set
        {
            if (_isSelected == value)
            {
                return;
            }

            _isSelected = value;
            OnPropertyChanged();
        }
    }

    public string Id { get; set; } = "";
    public string? ThreadName { get; set; }
    public string? UpdatedAt { get; set; }
    public string? CreatedAt { get; set; }
    public string? ProjectName { get; set; }
    public string? ProjectPath { get; set; }

    public bool HasFolder => !string.IsNullOrWhiteSpace(ProjectName);
    public string ProjectNameDisplay => string.IsNullOrWhiteSpace(ProjectName) ? "No folder" : ProjectName;
    public string UpdatedAtDisplay => FormatTimestamp(UpdatedAt);
    public string CreatedAtDisplay => FormatTimestamp(CreatedAt);

    private static string FormatTimestamp(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return "";
        }

        if (DateTimeOffset.TryParse(value, out var parsed))
        {
            return parsed.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss");
        }

        return value;
    }

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
    }
}

public sealed class TransferResult
{
    public string? ThreadId { get; set; }
    public string? ThreadName { get; set; }
    public int ThreadCount { get; set; }
    public int AttachmentCount { get; set; }
    public int MissingAttachmentCount { get; set; }
    public string? PackagePath { get; set; }
    public string? SessionPath { get; set; }
    public string? BackupPath { get; set; }
    public DesktopSyncResult? DesktopSync { get; set; }
}

public sealed class UpdateConfig
{
    public string? UpdateUrl { get; set; }
}

public sealed class UpdateManifest
{
    public string? Version { get; set; }
    public string? Url { get; set; }
    public string? Notes { get; set; }
    public string? Sha256 { get; set; }
}

public sealed class AttachmentEntry : INotifyPropertyChanged
{
    private bool _isSelected;

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool IsSelected
    {
        get => _isSelected;
        set
        {
            if (_isSelected == value)
            {
                return;
            }

            _isSelected = value;
            OnPropertyChanged();
        }
    }

    public string? ThreadId { get; set; }
    public string? ThreadName { get; set; }
    public string? OriginalPath { get; set; }
    public string? FileName { get; set; }
    public string? Extension { get; set; }
    public string? Kind { get; set; }
    public bool Exists { get; set; }
    public long Length { get; set; }
    public bool DefaultSelected { get; set; }

    public string ThreadNameDisplay => string.IsNullOrWhiteSpace(ThreadName) ? "(no title)" : ThreadName;
    public string StatusDisplay => Exists ? "Ready" : "Missing";
    public string SizeDisplay => Exists ? FormatBytes(Length) : "";

    private static string FormatBytes(long bytes)
    {
        string[] units = ["B", "KB", "MB", "GB"];
        var size = (double)Math.Max(0, bytes);
        var unit = 0;
        while (size >= 1024 && unit < units.Length - 1)
        {
            size /= 1024;
            unit++;
        }

        return unit == 0 ? $"{size:0} {units[unit]}" : $"{size:0.##} {units[unit]}";
    }

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
    }
}

public sealed class ThreadDetail
{
    public string? Id { get; set; }
    public string? ThreadName { get; set; }
    public string? UpdatedAt { get; set; }
    public string? CreatedAt { get; set; }
    public string? ProjectName { get; set; }
    public string? ProjectPath { get; set; }
    public string? SessionPath { get; set; }
    public string? FirstUserMessage { get; set; }
}

public sealed class DesktopSyncResult
{
    public string? Status { get; set; }
    public string? Reason { get; set; }
    public int UpdatedThreads { get; set; }
    public string? BackupPath { get; set; }
    public List<string> ProjectPaths { get; set; } = [];
}

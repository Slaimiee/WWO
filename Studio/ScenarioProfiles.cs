using System.IO;
using System.IO.Compression;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Windows.Controls;
using Microsoft.Win32;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private const string ProfileFile = "Wolvesville.Studio.json";
    private const long ProfileSizeLimit = 256L * 1024 * 1024;
    private string? defaultProfile;
    private string? selectedProfile;

    private async Task ConnectProfile(string? directory = null)
    {
        var worker = await PipeServerManager.StartAsync(directory);
        if (closing)
        {
            worker.Dispose();
            return;
        }
        connection = worker;
        workspaceSequence = 0;
        monitorSnapshotSequence = -1;
        ClearWorkspaceFeedback();
        defaultProfile ??= worker.ProfileDirectory;
        selectedProfile = directory;
        worker.EventReceived += message => Dispatcher.BeginInvoke(async () =>
        {
            if (connection != worker)
                return;
            if (message.GetProperty("type").GetString() is "EVENT_RECORD_FRAME" or "EVENT_RECORD_STOPPED")
                await HandleRecordingEvent(message);
            else
                ApplyWorkspaceEvent(ScenarioAdapter.DecodeEvent(message));
        });
        worker.Disconnected += () => Dispatcher.BeginInvoke(() =>
        {
            if (connection != worker)
                return;
            RestoreAfterRecording();
            ClearWorkspaceFeedback();
        });
    }

    private WrapPanel ProfileToolbar()
    {
        var panel = new WrapPanel();
        panel.Children.Add(new TextBlock { Text = selectedProfile is null ? "Hồ sơ mặc định" : Path.GetFileName(selectedProfile),
            ToolTip = connection?.ProfileDirectory, VerticalAlignment = System.Windows.VerticalAlignment.Center,
            Margin = new System.Windows.Thickness(0, 0, 12, 0) });
        panel.Children.Add(BlockButton("Đổi hồ sơ…", async () =>
        {
            if (!CanChangeProfile()) return;
            var picker = new OpenFolderDialog { Title = "Chọn thư mục hồ sơ hoặc thư mục trống để tạo mới", InitialDirectory = defaultProfile };
            if (picker.ShowDialog(this) == true)
                await SwitchProfile(picker.FolderName);
        }));
        if (selectedProfile is not null)
            panel.Children.Add(BlockButton("Hồ sơ mặc định", () => SwitchProfile(null)));
        panel.Children.Add(BlockButton("Xuất hồ sơ…", () => RunProfileCommand(ExportProfile)));
        panel.Children.Add(BlockButton("Nhập hồ sơ…", () => RunProfileCommand(ImportProfile)));
        return panel;
    }

    private bool CanChangeProfile()
    {
        if (!busy && !running && !recording && !reviewingRecording && !restoringCapture)
            return true;
        ShowNotice("Dừng phiên đang chạy hoặc đóng công cụ chụp trước khi thao tác với hồ sơ.", error: true);
        return false;
    }

    private async Task RunProfileCommand(Func<Task> action)
    {
        if (!CanChangeProfile()) return;
        try { await action(); }
        catch (Exception ex) { ShowNotice(ex.Message, error: true); }
    }

    private async Task SwitchProfile(string? path)
    {
        if (!CanChangeProfile()) return;
        if (string.Equals(path, defaultProfile, StringComparison.OrdinalIgnoreCase))
            path = null;
        if (connection is not null && string.Equals(path, selectedProfile, StringComparison.OrdinalIgnoreCase))
            return;
        if (path is not null && !File.Exists(Path.Combine(path, ProfileFile)) && Directory.EnumerateFileSystemEntries(path).Any())
        {
            ShowNotice("Chọn một thư mục trống hoặc thư mục đã có hồ sơ Wolvesville.", error: true);
            return;
        }
        var previous = connection;
        busy = true;
        heartbeat.Stop();
        try
        {
            await ConnectProfile(path);
            previous?.Dispose();
            selectedProfile = path;
            monitorEntries.Clear();
            monitorProblems.Clear();
            recentMonitorEntries.Clear();
            lastMonitorProblem = lastRuntimeNote = null;
            ClearWorkspaceFeedback();
        }
        catch (Exception ex)
        {
            ShowNotice(ex.Message, error: true);
            return;
        }
        finally { busy = false; if (!closing) heartbeat.Start(); }
        if (!closing) await SelectMainTab("connect");
    }

    private Task ExportProfile()
    {
        if (connection is null) return Task.CompletedTask;
        var picker = new SaveFileDialog { Title = "Xuất kịch bản và ảnh mẫu", Filter = "Hồ sơ ZIP|*.zip", DefaultExt = ".zip", FileName = "Wolvesville-profile.zip" };
        if (picker.ShowDialog(this) != true) return Task.CompletedTask;
        var root = connection.ProfileDirectory;
        var assets = connection.ResourceDirectory;
        var temporary = picker.FileName + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var zip = ZipFile.Open(temporary, ZipArchiveMode.Create))
            {
                zip.CreateEntryFromFile(Path.Combine(root, ProfileFile), ProfileFile);
                if (Directory.Exists(assets))
                    foreach (var name in Directory.EnumerateFiles(assets, "*.png", new EnumerationOptions { RecurseSubdirectories = true,
                        AttributesToSkip = FileAttributes.ReparsePoint }))
                    {
                        var entry = Path.GetRelativePath(root, name).Replace('\\', '/');
                        if (IsAssetEntry(entry)) zip.CreateEntryFromFile(name, entry);
                    }
            }
            File.Move(temporary, picker.FileName, overwrite: true);
        }
        finally { File.Delete(temporary); }
        ShowNotice("Đã xuất hồ sơ và ảnh mẫu.");
        return Task.CompletedTask;
    }

    private async Task ImportProfile()
    {
        var picker = new OpenFileDialog { Title = "Nhập hồ sơ", Filter = "Hồ sơ ZIP|*.zip" };
        if (picker.ShowDialog(this) != true) return;
        var folder = new OpenFolderDialog { Title = "Chọn thư mục trống để nhập hồ sơ", InitialDirectory = defaultProfile };
        if (folder.ShowDialog(this) != true) return;
        var destination = Path.GetFullPath(folder.FolderName);
        if (Directory.EnumerateFileSystemEntries(destination).Any())
            throw new IOException("Chọn thư mục trống để nhập hồ sơ.");
        using (var zip = ZipFile.OpenRead(picker.FileName))
        {
            var manifest = zip.GetEntry(ProfileFile) ?? throw new IOException("Thiếu kịch bản trong gói hồ sơ.");
            if (manifest.Length > 4 * 1024 * 1024 || zip.Entries.Count > 4096 || zip.Entries.Sum(entry => entry.Length) > ProfileSizeLimit)
                throw new IOException("Gói hồ sơ vượt giới hạn kích thước.");
            using (var stream = manifest.Open())
            using (var document = JsonDocument.Parse(stream, new JsonDocumentOptions { MaxDepth = 96 }))
            {
                _ = document.RootElement.GetProperty("revision").GetInt32();
                _ = ScenarioPrograms.ToRuntime(JsonNode.Parse(document.RootElement.GetProperty("scenario").GetRawText())!.AsObject());
            }
            var files = zip.Entries.Where(entry => IsAssetEntry(entry.FullName)).Append(manifest).ToArray();
            if (files.Select(entry => entry.FullName).Distinct(StringComparer.OrdinalIgnoreCase).Count() != files.Length)
                throw new IOException("Gói hồ sơ chứa ảnh mẫu trùng tên.");
            var extracted = new List<string>();
            var directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                foreach (var entry in files)
                {
                    var file = Path.Combine(destination, entry.FullName);
                    var parent = Path.GetDirectoryName(file)!;
                    for (var current = parent; !Directory.Exists(current); current = Path.GetDirectoryName(current)!)
                        directories.Add(current);
                    Directory.CreateDirectory(parent);
                    using var target = new FileStream(file, FileMode.CreateNew);
                    extracted.Add(file);
                    using var source = entry.Open();
                    source.CopyTo(target);
                }
            }
            catch
            {
                foreach (var file in extracted) File.Delete(file);
                foreach (var directory in directories.OrderByDescending(path => path.Length))
                    if (Directory.Exists(directory) && !Directory.EnumerateFileSystemEntries(directory).Any()) Directory.Delete(directory);
                throw;
            }
        }
        await SwitchProfile(destination);
    }

    private static bool IsAssetEntry(string path) => Regex.IsMatch(path,
        "\\AResources/(?:[^/\\\\:*?\"<>|\\x00-\\x1f]+\\.png|Variants/[a-z0-9_-]+/[1-9][0-9]{0,8}\\.png|VoteDigits/(?:[0-9]|1[0-6])(?:-[0-9]+)?\\.png)\\z",
        RegexOptions.IgnoreCase);
}

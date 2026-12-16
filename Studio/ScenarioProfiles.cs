using System.IO;
using System.Windows.Controls;
using Microsoft.Win32;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private string? defaultProfile;
    private string? selectedProfile;

    private async Task ConnectProfile(string? directory = null)
    {
        var worker = await PipeServerManager.StartAsync(directory, matchReportDirectory);
        if (reportSettings.Enabled)
        {
            try { await ConfigureReports(worker, true); }
            catch (Exception ex) when (ex is IOException or InvalidOperationException or OperationCanceledException)
            {
                AppendMonitorProblem("Worker chưa bật được tính năng chụp báo cáo Discord.");
            }
        }
        if (closing)
        {
            worker.Dispose();
            return;
        }
        connection = worker;
        workspaceSequence = 0;
        finishedWorkspaceRunId = null;
        monitorSnapshotSequence = -1;
        ClearWorkspaceFeedback();
        defaultProfile ??= worker.ProfileDirectory;
        selectedProfile = directory;
        worker.EventReceived += message => Dispatcher.BeginInvoke(async () =>
        {
            if (closing || connection != worker)
                return;
            var type = message.GetProperty("type").GetString();
            if (type is "EVENT_MATCH_OVERVIEW" or "EVENT_RUN_STATE")
                ObserveOverview(message);
            if (type == "EVENT_MATCH_OVERVIEW")
                return;
            if (type == "EVENT_MATCH_REPORT_READY")
                WakeReportQueue();
            else if (type is "EVENT_RECORD_FRAME" or "EVENT_RECORD_STOPPED")
                await HandleRecordingEvent(message);
            else
                ApplyWorkspaceEvent(ScenarioAdapter.DecodeEvent(message));
        });
        worker.Disconnected += () => Dispatcher.BeginInvoke(() =>
        {
            if (closing || connection != worker)
                return;
            TrackOverview(overview.LeaveForRecovery);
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
        if (!busy && !savingReportSettings && !running && !recording && !reviewingRecording && !restoringCapture)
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
        if (path is not null && !File.Exists(Path.Combine(path, ScenarioProfileArchive.ProfileFile))
            && !PipeServerManager.HasLegacyProfile(path) && Directory.EnumerateFileSystemEntries(path).Any())
        {
            ShowNotice("Chọn thư mục trống hoặc thư mục có hồ sơ Wolvesville JSON hay INI.", error: true);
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

    private async Task ExportProfile()
    {
        if (connection is not { } worker) return;
        var picker = new SaveFileDialog { Title = "Xuất kịch bản và ảnh mẫu", Filter = "Hồ sơ ZIP|*.zip", DefaultExt = ".zip", FileName = "Wolvesville-profile.zip" };
        if (picker.ShowDialog(this) != true) return;
        busy = true;
        try { await Task.Run(() => ScenarioProfileArchive.Export(worker.ProfileDirectory, picker.FileName)); }
        finally { busy = false; }
        if (!closing)
            ShowNotice("Đã xuất hồ sơ và ảnh mẫu.");
    }

    private async Task ImportProfile()
    {
        var picker = new OpenFileDialog { Title = "Nhập hồ sơ", Filter = "Hồ sơ ZIP|*.zip" };
        if (picker.ShowDialog(this) != true) return;
        var folder = new OpenFolderDialog { Title = "Chọn thư mục trống để nhập hồ sơ", InitialDirectory = defaultProfile };
        if (folder.ShowDialog(this) != true) return;
        var destination = Path.GetFullPath(folder.FolderName);
        busy = true;
        try { await Task.Run(() => ScenarioProfileArchive.Import(picker.FileName, destination)); }
        finally { busy = false; }
        if (!closing)
            await SwitchProfile(destination);
    }
}

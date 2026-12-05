using System.Windows;
using System.Globalization;
using System.Windows.Controls;
using System.Windows.Media;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private readonly Dictionary<string, bool> liveGroups = new(StringComparer.OrdinalIgnoreCase);
    private StackPanel? runChecklist;
    private bool startAfterCapture;
    private bool stoppingRun;
    private long monitorSnapshotSequence = -1;
    private string? lastMonitorProblem;
    private readonly System.Collections.ObjectModel.ObservableCollection<string> monitorProblems = [];
    private ListBox? monitorProblemView;
    private readonly Dictionary<string, long> recentMonitorEntries = new(StringComparer.Ordinal);
    private ScenarioAdapter.ScanProgress? monitorScan;
    private ScenarioAdapter.ScanProgress? lastCompletedScan;
    private WrapPanel? monitorSignalIndicators;
    private StackPanel? monitorFlow;
    private TextBlock? monitorScanStatus;

    private async Task StopMonitoredRun()
    {
        if (stoppingRun || connection is not { } worker)
            return;
        stoppingRun = true;
        ShowNotice("Đang yêu cầu AutoHotkey dừng quét…");
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var reply = await worker.SendAsync("CMD_STOP", new { }, timeout.Token);
            while (reply.GetProperty("state").GetString() != "idle")
            {
                await Task.Delay(100, timeout.Token);
                var state = await worker.SendAsync("GET_AUTHORING_VIEW", new { page = "state" }, timeout.Token);
                if (state.GetProperty("sections").GetProperty("state")[0][0].GetString() == "idle")
                    break;
            }
            if (!closing && connection == worker)
            {
                await ShowPage("control");
                ShowNotice("Đã kết thúc macro.");
            }
        }
        catch (Exception ex) when (ex is OperationCanceledException or System.IO.IOException or ObjectDisposedException)
        {
            if (closing || connection != worker)
                return;
            connection = null;
            heartbeat.Stop();
            await Task.Run(worker.Dispose);
            if (closing)
                return;
            try
            {
                await ConnectProfile(selectedProfile);
                if (!closing)
                {
                    await ShowPage("control");
                    heartbeat.Start();
                    ShowNotice("Đã dừng phiên quét bị treo và kết nối lại. Hãy khóa lại cửa sổ trước khi chạy.");
                }
            }
            catch (Exception reconnectError) { ShowNotice(reconnectError.Message, error: true); }
        }
        catch (Exception ex) { ShowNotice(ex.Message, error: true); }
        finally { stoppingRun = false; }
    }

    private void RenderMonitor()
    {
        var card = Card("Phiên chạy");
        card.Children.Add(Buttons(("start", "Bắt đầu"), ("pause", "Tạm ngưng"), ("stop", "Kết thúc")));
        macroStatus = Caption();
        liveStatus = Caption();
        card.Children.Add(macroStatus);
        card.Children.Add(liveStatus);
        runChecklist = new StackPanel();
        card.Children.Add(runChecklist);
        monitorIndicators = new WrapPanel();
        monitorSignalIndicators = new WrapPanel();
        var signalsCard = Card("Nhóm và tín hiệu");
        monitorScanStatus = Caption();
        monitorScanStatus.TextWrapping = TextWrapping.Wrap;
        signalsCard.Children.Add(monitorScanStatus);
        signalsCard.Children.Add(new TextBlock { Text = "Nhóm", FontWeight = FontWeights.SemiBold });
        signalsCard.Children.Add(monitorIndicators);
        signalsCard.Children.Add(new TextBlock { Text = "Tín hiệu", FontWeight = FontWeights.SemiBold });
        signalsCard.Children.Add(monitorSignalIndicators);
        monitorFlow = Card("Luồng phòng và bước nhóm");
        monitorLogView = new ListBox { ItemsSource = monitorEntries, Height = 235 };
        Card("Nhật ký hoạt động").Children.Add(monitorLogView);
        monitorProblemView = new ListBox { ItemsSource = monitorProblems, MaxHeight = 180, Foreground = Brush("Danger"),
            Visibility = monitorProblems.Count > 0 ? Visibility.Visible : Visibility.Collapsed };
        ScrollViewer.SetHorizontalScrollBarVisibility(monitorProblemView, ScrollBarVisibility.Disabled);
        var problemText = new FrameworkElementFactory(typeof(TextBlock));
        problemText.SetValue(TextBlock.TextWrappingProperty, TextWrapping.Wrap);
        problemText.SetBinding(TextBlock.TextProperty, new System.Windows.Data.Binding());
        monitorProblemView.ItemTemplate = new DataTemplate { VisualTree = problemText };
        Card("Lỗi và cảnh báo").Children.Add(monitorProblemView);
        DrawMonitorIndicators();
    }

    private async Task StartMonitoredRun(bool startWhenReady = true, string? captureNote = null)
    {
        if (running || stoppingRun || connection is null)
            return;
        var before = records;
        await ShowPage("control");
        if (closing || ReferenceEquals(before, records) || activeTab != "monitor" || page != "control" || runChecklist is null || running)
            return;
        runChecklist.Children.Clear();
        if (captureNote is not null)
            ShowNotice(captureNote);
        var tasks = records.Where(row => row[0] == "setupMissing").ToArray();
        if (tasks.Length == 0)
        {
            if (records.FirstOrDefault(row => row[0] == "setupIncomplete") is { } missing)
            {
                ShowNotice(missing[1], error: true);
                runChecklist?.Children.Add(BlockButton("Mở Luồng phòng", () =>
                {
                    blockSection = "flow";
                    return SelectMainTab("design");
                }));
            }
            else if (startWhenReady)
            {
                var previousWindowState = WindowState;
                var foreground = records.Any(row => row is ["monitorSnapshot", _, "0"]);
                if (foreground)
                {
                    connection?.GrantForeground();
                    WindowState = WindowState.Minimized;
                }
                try { await Command("start"); }
                finally
                {
                    if (!closing && foreground && !running)
                    {
                        WindowState = previousWindowState;
                        Activate();
                    }
                }
            }
            return;
        }

        AppendMonitorProblem("Thiếu vùng hoặc ảnh mẫu · " + string.Join(", ", tasks.Select(task => Details(task[1], task[2], task[3]))));
        runChecklist.Children.Add(new TextBlock { Text = "Hoàn tất các mục này trước khi chạy", FontWeight = FontWeights.SemiBold });
        for (var index = 0; index < tasks.Length; index++)
        {
            var task = tasks[index];
            var row = index + 1;
            var line = new DockPanel { Margin = new Thickness(0, 6, 0, 0) };
            var capture = BlockButton("Chụp ngay", async () =>
            {
                if (busy || restoringCapture)
                    return;
                startAfterCapture = true;
                connection?.GrantForeground();
                await Exchange(ScenarioAdapter.WorkspaceCommand("captureMissing", row, 0).Rows, render: false, hide: true);
            });
            DockPanel.SetDock(capture, Dock.Right);
            line.Children.Add(capture);
            line.Children.Add(new TextBlock { Text = Details(task[1], task[2], task[3]), TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) });
            runChecklist.Children.Add(line);
        }
    }

    private void UpdateMonitor(string[] state)
    {
        if (state[3] != lastRuntimeNote)
        {
            lastRuntimeNote = state[3];
            if (state[3].Contains("lỗi", StringComparison.OrdinalIgnoreCase) || state[3].Contains("thiếu", StringComparison.OrdinalIgnoreCase))
                AppendMonitorProblem(state[3]);
            else
                AppendMonitorEntry(state[3]);
        }
    }

    private void ApplyMonitorSnapshot(List<string[]> response)
    {
        var snapshot = response.FirstOrDefault(row => row[0] == "monitorSnapshot");
        if (snapshot is null || !long.TryParse(snapshot[1], CultureInfo.InvariantCulture, out var sequence) || sequence < workspaceSequence)
            return;
        monitorSnapshotSequence = sequence;
        liveGroups.Clear();
        foreach (var row in response.Where(row => row[0] == "monitorGroup"))
            liveGroups[row[1]] = row[2] == "1";
        var previous = new Dictionary<string, string?>(runtimeSignals, StringComparer.OrdinalIgnoreCase);
        runtimeSignals.Clear();
        foreach (var row in response.Where(row => row[0] == "monitorSignal" && row[2] == "1"))
            runtimeSignals[row[1]] = previous.GetValueOrDefault(row[1]);
    }

    private void AppendMonitorProblem(string? text)
    {
        if (string.IsNullOrWhiteSpace(text) || text == lastMonitorProblem)
            return;
        lastMonitorProblem = text;
        monitorProblems.Add($"{DateTime.Now:HH:mm:ss}  {text}");
        if (monitorProblems.Count > 100)
            monitorProblems.RemoveAt(0);
        if (monitorProblemView is { } view)
        {
            view.Visibility = Visibility.Visible;
            view.ScrollIntoView(monitorProblems[^1]);
        }
    }

    private void AppendMonitorEntry(string? text, bool throttle = false)
    {
        if (string.IsNullOrWhiteSpace(text))
            return;
        if (throttle)
        {
            var now = Environment.TickCount64;
            if (recentMonitorEntries.TryGetValue(text, out var previous) && now - previous < 5000)
                return;
            recentMonitorEntries[text] = now;
        }
        monitorEntries.Add($"{DateTime.Now:HH:mm:ss}  {text}");
        if (monitorEntries.Count > 250)
            monitorEntries.RemoveAt(0);
        monitorLogView?.ScrollIntoView(monitorEntries[^1]);
    }

    private void DrawMonitorIndicators()
    {
        if (monitorIndicators is null || monitorSignalIndicators is null || monitorFlow is null || monitorScanStatus is null)
            return;
        monitorIndicators.Children.Clear();
        monitorSignalIndicators.Children.Clear();
        var items = lastCompletedScan?.Items ?? monitorScan?.Items;
        var focus = monitorScan?.Items.GetValueOrDefault(monitorScan.Focus);
        monitorScanStatus.Text = workspacePaused ? "Đã tạm ngưng quét"
            : monitorScan is null ? "Tiến độ quét sẽ hiện khi chạy."
            : focus is null ? monitorScan.Stage
            : $"{monitorScan.Stage} · Đang quét {focus.Name} · {focus.Detail}";
        var groups = records.Where(row => row[0] == "monitorGroup").Select(row => row[1]).Concat(liveGroups.Keys)
            .Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (var group in groups)
        {
            var active = liveGroups.GetValueOrDefault(group);
            var scanning = focus is { Kind: "rule" or "groupStep" or "signal" } &&
                string.Equals(focus.Group, group, StringComparison.OrdinalIgnoreCase);
            var checks = items?.Values.Where(item => item.Kind is "rule" or "groupStep" &&
                string.Equals(item.Group, group, StringComparison.OrdinalIgnoreCase)).ToArray() ?? [];
            var detail = string.Join("\n", checks.Select(item => $"{item.Name} · {ScanState(item.State)} · {item.Detail}"));
            var state = scanning ? "đang quét" : active ? "bật" : "chờ";
            AddIndicator(monitorIndicators, group, state, detail, scanning ? "scanning" : active ? "matched" : "waiting");
        }
        var signals = records.Where(row => row[0] == "monitorSignal").Select(row => row[1]).Concat(runtimeSignals.Keys)
            .Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (var signal in signals)
        {
            var item = items?.Values.FirstOrDefault(value => value.Kind == "signal" &&
                string.Equals(value.Name, signal, StringComparison.OrdinalIgnoreCase));
            if (focus is { Kind: "signal" } && string.Equals(focus.Name, signal, StringComparison.OrdinalIgnoreCase))
                item = focus;
            var active = runtimeSignals.TryGetValue(signal, out var payload);
            var state = item?.State == "scanning" || item?.State == "error" ? item.State
                : active ? "active" : item?.State ?? "idle";
            AddIndicator(monitorSignalIndicators, signal, ScanState(state),
                string.Join("\n", new[] { item?.Detail, payload }.Where(text => !string.IsNullOrWhiteSpace(text))), state);
        }

        if (monitorIndicators.Children.Count == 0)
            monitorIndicators.Children.Add(EmptyBlocks("Chưa có nhóm."));
        if (monitorSignalIndicators.Children.Count == 0)
            monitorSignalIndicators.Children.Add(EmptyBlocks("Chưa có tín hiệu."));

        // Card owns its heading. Keep it when refreshing the rows.
        while (monitorFlow.Children.Count > 1)
            monitorFlow.Children.RemoveAt(monitorFlow.Children.Count - 1);
        var steps = items?.Where(entry => entry.Value.Kind is "flow" or "groupStep").ToList() ?? [];
        if (focus is { Kind: "flow" or "groupStep" } && !steps.Any(entry => entry.Key == monitorScan!.Focus))
            steps.Add(new(monitorScan!.Focus, focus));
        foreach (var (key, previous) in steps)
        {
            var step = key == monitorScan?.Focus && focus is not null ? focus : previous;
            monitorFlow.Children.Add(new TextBlock
            {
                Text = $"{step.Name} · {ScanState(step.State)} · {step.Detail}", Foreground = ScanColors(step.State).Ink,
                TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 4)
            });
        }
        if (monitorScan is { LastStep.Length: > 0 } progress)
            monitorFlow.Children.Add(new TextBlock { Text = $"Bước vừa thực hiện · {progress.LastStep}",
                Foreground = Brushes.DarkGreen, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 4) });
        else if (steps.Count == 0)
            monitorFlow.Children.Add(EmptyBlocks(workspacePaused ? "Đã tạm ngưng." : "Chưa có bước được kiểm tra."));

        static void AddIndicator(WrapPanel panel, string name, string status, string detail, string state)
        {
            var (ink, fill) = ScanColors(state);
            panel.Children.Add(new Border { Margin = new Thickness(0, 0, 6, 6), Padding = new Thickness(7, 4, 7, 4),
                Background = fill, CornerRadius = new CornerRadius(5),
                ToolTip = string.IsNullOrWhiteSpace(detail) ? null : new TextBlock
                    { Text = detail, MaxWidth = 450, TextWrapping = TextWrapping.Wrap },
                Child = new TextBlock { Text = $"{name} · {status}", Foreground = ink, TextWrapping = TextWrapping.Wrap } });
        }
    }

    private static string ScanState(string state) => state switch
    {
        "scanning" => "đang quét", "active" => "đang phát", "matched" => "đã khớp",
        "miss" => "chưa khớp", "waiting" => "đang chờ", "done" => "đã thực hiện",
        "error" => "lỗi", _ => "chưa quét"
    };

    private static (Brush Ink, Brush Fill) ScanColors(string state) => state switch
    {
        "scanning" => (Brushes.DarkBlue, Brushes.AliceBlue),
        "active" or "matched" or "done" => (Brushes.DarkGreen, Brushes.Honeydew),
        "waiting" => (Brushes.SaddleBrown, Brushes.FloralWhite),
        "error" => (Brushes.Firebrick, Brushes.MistyRose),
        _ => (Brushes.DimGray, Brushes.WhiteSmoke)
    };
}

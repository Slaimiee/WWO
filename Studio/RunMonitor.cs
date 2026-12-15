using System.Windows;
using System.Globalization;
using System.Windows.Automation;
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
    private StackPanel? monitorRules;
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
                if (ScenarioAdapter.DecodeAuthoringView(state).State.Status == "idle")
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
        AutomationProperties.SetLiveSetting(monitorScanStatus, AutomationLiveSetting.Polite);
        signalsCard.Children.Add(monitorScanStatus);
        signalsCard.Children.Add(new TextBlock { Text = "Nhóm", FontWeight = FontWeights.SemiBold });
        signalsCard.Children.Add(monitorIndicators);
        signalsCard.Children.Add(new TextBlock { Text = "Tín hiệu", FontWeight = FontWeights.SemiBold });
        signalsCard.Children.Add(monitorSignalIndicators);
        monitorFlow = Card("Luồng phòng và bước nhóm");
        monitorRules = Card("Luật trong trận");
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
        RenderMatchReportSettings();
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

    private void UpdateMonitor(string message)
    {
        if (message != lastRuntimeNote)
        {
            lastRuntimeNote = message;
            if (message.Contains("lỗi", StringComparison.OrdinalIgnoreCase) || message.Contains("thiếu", StringComparison.OrdinalIgnoreCase))
                AppendMonitorProblem(message);
            else
                AppendMonitorEntry(message);
        }
    }

    private void ApplyMonitorSnapshot(ScenarioAdapter.AuthoringView response)
    {
        var snapshot = response.OfKind("monitorSnapshot").FirstOrDefault();
        if (snapshot is null || !long.TryParse(snapshot.Text("sequence"), CultureInfo.InvariantCulture, out var sequence)
            || sequence < workspaceSequence || sequence < monitorSnapshotSequence
            || (response.RunId.Length != 0 && response.RunId == finishedWorkspaceRunId)
            || (workspaceRunId is not null && (response.RunId != workspaceRunId || response.Revision != workspaceRevision)))
            return;
        monitorSnapshotSequence = sequence;
        liveGroups.Clear();
        foreach (var group in response.OfKind("monitorGroup"))
            liveGroups[group.Text("name")] = group.Text("active") == "1";
        var previous = new Dictionary<string, string?>(runtimeSignals, StringComparer.OrdinalIgnoreCase);
        runtimeSignals.Clear();
        foreach (var signal in response.OfKind("monitorSignal").Where(item => item.Text("active") == "1"))
            runtimeSignals[signal.Text("name")] = previous.GetValueOrDefault(signal.Text("name"));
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
        if (monitorIndicators is null || monitorSignalIndicators is null || monitorFlow is null
            || monitorRules is null || monitorScanStatus is null)
            return;
        monitorIndicators.Children.Clear();
        monitorSignalIndicators.Children.Clear();
        var items = lastCompletedScan?.Items ?? monitorScan?.Items;
        var focus = monitorScan?.Items.GetValueOrDefault(monitorScan.Focus);
        ScenarioAdapter.ScanItem? Item(string key) =>
            monitorScan?.Items.GetValueOrDefault(key) ?? items?.GetValueOrDefault(key);
        monitorScanStatus.Text = workspacePaused ? "Đã tạm ngưng quét"
            : monitorScan is null ? "Tiến độ quét sẽ hiện khi chạy."
            : focus is null ? monitorScan.Stage
            : $"{monitorScan.Stage} · Đang quét {focus.Name} · {focus.Detail}";
        var groupRows = records.Where(row => row[0] == "monitorGroup")
            .GroupBy(row => row[1], StringComparer.OrdinalIgnoreCase)
            .ToDictionary(rows => rows.Key, rows => rows.First(), StringComparer.OrdinalIgnoreCase);
        var groups = groupRows.Keys.Concat(liveGroups.Keys)
            .Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (var group in groups)
        {
            var active = liveGroups.GetValueOrDefault(group);
            var scanning = focus is { Kind: "rule" or "groupStep" or "signal" } &&
                string.Equals(focus.Group, group, StringComparison.OrdinalIgnoreCase);
            var checks = items?.Values.Where(item => item.Kind is "rule" or "groupStep" &&
                string.Equals(item.Group, group, StringComparison.OrdinalIgnoreCase)).ToArray() ?? [];
            var first = groupRows.GetValueOrDefault(group);
            var note = first is { Length: > 4 }
                ? Details(first[3], first[4].Length == 0 ? "" : $"Nhóm cha {first[4]}") : "";
            var detail = string.Join("\n", checks.Select(item => $"{item.Name} · {ScanState(item.State)} · {item.Detail}")
                .Prepend(note).Where(text => text.Length != 0));
            var state = scanning ? "đang quét" : active ? "bật" : "chờ";
            AddIndicator(monitorIndicators, group, state, detail, scanning ? "scanning" : active ? "matched" : "waiting");
        }
        var signals = records.Where(row => row[0] == "monitorSignal").Select(row => row[1]).Concat(runtimeSignals.Keys)
            .Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (var signal in signals)
        {
            var item = Item($"signal/{signal}");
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
        var stages = records.Where(row => row[0] == "monitorStep").ToLookup(row => row[2]);
        foreach (var stage in new[] { "1", "2", "3", "4", "5", "6" })
        {
            var rows = stages[stage];
            var first = rows.FirstOrDefault();
            if (first is null && stage != "3")
                continue;
            monitorFlow.Children.Add(new TextBlock
            {
                Text = first?[3] ?? "Sau trận", FontWeight = FontWeights.SemiBold,
                Margin = new Thickness(0, 6, 0, 2)
            });
            if (first is null)
                monitorFlow.Children.Add(EmptyBlocks("Chưa cấu hình bước sau trận."));
            foreach (var row in rows)
            {
                var scan = Item(row[1]);
                var state = row[5] == "0" ? "disabled" : scan?.State ?? "idle";
                var detail = scan?.Detail ?? row[6];
                monitorFlow.Children.Add(new TextBlock
                {
                    Text = $"{row[4]} · {ScanState(state)} · {detail}", Foreground = ScanColors(state).Ink,
                    TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 4)
                });
            }
        }
        if (monitorScan is { LastStep.Length: > 0 } progress)
            monitorFlow.Children.Add(new TextBlock { Text = $"Bước vừa thực hiện · {progress.LastStep}",
                Foreground = Brushes.DarkGreen, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 4) });

        while (monitorRules.Children.Count > 1)
            monitorRules.Children.RemoveAt(monitorRules.Children.Count - 1);
        var ruleRows = records.Where(row => row is ["monitorRule", _, _, _, ..]).ToArray();
        if (ruleRows.Length == 0)
            monitorRules.Children.Add(EmptyBlocks("Chưa có luật."));
        foreach (var row in ruleRows)
        {
            var scan = Item($"rule/{row[1]}");
            var state = row[3] == "0" ? "disabled" : scan?.State ?? "idle";
            var title = Details(row[1], row[2], ScanState(state));
            monitorRules.Children.Add(new TextBlock
            {
                Text = Details(title, scan?.Detail ?? ""), Foreground = ScanColors(state).Ink,
                TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 4)
            });
        }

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
        "miss" => "chưa khớp", "waiting" => "đang chờ", "pending" => "quét tiếp lượt sau",
        "queued" => "đã vào hàng đợi", "done" => "đã thực hiện",
        "error" => "lỗi", "disabled" => "đã tắt", _ => "chưa quét"
    };

    private static (Brush Ink, Brush Fill) ScanColors(string state) => state switch
    {
        "scanning" or "pending" => (Brushes.DarkBlue, Brushes.AliceBlue),
        "active" or "matched" or "done" => (Brushes.DarkGreen, Brushes.Honeydew),
        "waiting" or "queued" => (Brushes.SaddleBrown, Brushes.FloralWhite),
        "error" => (Brushes.Firebrick, Brushes.MistyRose),
        _ => (Brushes.DimGray, Brushes.WhiteSmoke)
    };
}

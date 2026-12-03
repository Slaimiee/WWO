using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private readonly Dictionary<string, bool> liveGroups = new(StringComparer.OrdinalIgnoreCase);
    private StackPanel? runChecklist;
    private bool startAfterCapture;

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
        Card("Nhóm và tín hiệu").Children.Add(monitorIndicators);
        monitorLogView = new ListBox { ItemsSource = monitorEntries, Height = 235 };
        Card("Nhật ký hoạt động").Children.Add(monitorLogView);
        DrawMonitorIndicators();
    }

    private async Task StartMonitoredRun()
    {
        if (busy || running || connection is null)
            return;
        await ShowPage("control");
        if (activeTab != "monitor" || page != "control")
            return;
        var tasks = records.Where(row => row[0] == "setupMissing").ToArray();
        if (tasks.Length == 0)
        {
            if (records.FirstOrDefault(row => row[0] == "setupIncomplete") is { } missing)
            {
                ShowNotice(missing[1]);
                runChecklist?.Children.Add(BlockButton("Mở Luồng phòng", () =>
                {
                    blockSection = "flow";
                    return SelectMainTab("design");
                }));
            }
            else
                await Command("start");
            return;
        }

        runChecklist!.Children.Clear();
        runChecklist.Children.Add(new TextBlock { Text = "Hoàn tất các mục này trước khi chạy", FontWeight = FontWeights.SemiBold });
        for (var index = 0; index < tasks.Length; index++)
        {
            var task = tasks[index];
            var row = index + 1;
            var line = new DockPanel { Margin = new Thickness(0, 6, 0, 0) };
            var capture = BlockButton("Chụp ngay", async () =>
            {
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
            AppendMonitorEntry(state[3]);
        }
        if (state[4] != lastPhaseNote)
        {
            lastPhaseNote = state[4];
            if (running)
                AppendMonitorEntry(state[4]);
        }
    }

    private void AppendMonitorEntry(string? text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return;
        monitorEntries.Add($"{DateTime.Now:HH:mm:ss}  {text}");
        if (monitorEntries.Count > 250)
            monitorEntries.RemoveAt(0);
        monitorLogView?.ScrollIntoView(monitorEntries[^1]);
    }

    private void DrawMonitorIndicators()
    {
        if (monitorIndicators is null)
            return;
        monitorIndicators.Children.Clear();
        var groups = records.Where(row => row[0] == "monitorGroup").Select(row => row[1]).Concat(liveGroups.Keys)
            .Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (var group in groups)
            AddIndicator(group, liveGroups.GetValueOrDefault(group), "Nhóm");
        var signals = records.Where(row => row[0] == "monitorSignal").Select(row => row[1]).Concat(runtimeSignals.Keys)
            .Distinct(StringComparer.OrdinalIgnoreCase);
        foreach (var signal in signals)
            AddIndicator(signal, runtimeSignals.ContainsKey(signal), "Tín hiệu");

        if (monitorIndicators.Children.Count == 0)
            monitorIndicators.Children.Add(EmptyBlocks("Chưa có nhóm hoặc tín hiệu."));

        void AddIndicator(string name, bool active, string type)
        {
            monitorIndicators.Children.Add(new Border { Margin = new Thickness(0, 0, 6, 6), Padding = new Thickness(7, 4, 7, 4),
                Background = active ? Brushes.Honeydew : Brushes.WhiteSmoke, CornerRadius = new CornerRadius(5),
                ToolTip = $"{type} {(active ? "đang bật" : "đang chờ")}",
                Child = new TextBlock { Text = $"●  {name}", Foreground = active ? Brushes.DarkGreen : Brushes.DimGray } });
        }
    }
}

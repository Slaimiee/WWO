using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private const string BlockDragFormat = "WolvesvilleStudio.ConfigBlock";
    private const string SignalDragFormat = "WolvesvilleStudio.BooleanSignal";
    private sealed record BlockOrder(string Action, string Lane, int Row);
    private sealed record BlockColor(Brush Ink, Brush Fill, Brush Line);
    private static readonly BlockColor Blue = MakeColor(0x204C89, 0xEEF5FF, 0x91B9EF);
    private static readonly BlockColor Violet = MakeColor(0x523695, 0xF4EFFF, 0xC2A9EE);
    private static readonly BlockColor Teal = MakeColor(0x175A50, 0xE9F7F1, 0x8FCFBD);
    private static readonly BlockColor Amber = MakeColor(0x794913, 0xFFF5E1, 0xE5C38A);
    private string blockSection = "flow";
    private bool stopSequenceTest;
    private BlockOrder? draggedBlock;
    private readonly Dictionary<string, HashSet<string>> activeBlocks = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Border> renderedBlocks = new(StringComparer.Ordinal);
    private readonly HashSet<string> actionHighlightKeys = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string?> runtimeSignals = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, string> recognitionErrors = new(StringComparer.Ordinal);
    private readonly List<(Border Tile, string Id, bool Signal, TextBlock Status)> runtimeTiles = [];
    private string? workspaceRunId;
    private string? finishedWorkspaceRunId;
    private int workspaceRevision;
    private long workspaceSequence;
    private bool workspacePaused;

    private void ApplyWorkspaceEvent(ScenarioAdapter.RuntimeEvent update)
    {
        if (closing || update.Sequence <= workspaceSequence)
            return;
        if (update.Type != "EVENT_RUN_STATE"
            && (update.RunId != workspaceRunId || update.Revision != workspaceRevision))
            return;
        workspaceSequence = update.Sequence;
        if (update.Type == "EVENT_RUN_STATE")
        {
            if (update.State == "idle")
            {
                if (update.RunId == workspaceRunId)
                {
                    finishedWorkspaceRunId = update.RunId;
                    ClearWorkspaceFeedback();
                }
                return;
            }
            if (update.RunId != workspaceRunId || update.Revision != workspaceRevision)
            {
                activeBlocks.Clear();
                runtimeSignals.Clear();
                liveGroups.Clear();
                recognitionErrors.Clear();
                monitorScan = null;
                lastCompletedScan = null;
                workspaceRunId = update.RunId;
                workspaceRevision = update.Revision;
            }
            workspacePaused = update.State == "paused";
            if (workspacePaused)
            {
                monitorScan = null;
                lastCompletedScan = null;
            }
        }
        else
        {
            if (update.Scan is { } scan)
            {
                monitorScan = scan;
                if (scan.Finished)
                    lastCompletedScan = scan;
                DrawMonitorIndicators();
                return;
            }
            if (update.Type == "EVENT_GROUP_UPDATE")
            {
                if (update.Sequence <= monitorSnapshotSequence)
                    return;
                var wasActive = liveGroups.GetValueOrDefault(update.Key);
                liveGroups[update.Key] = update.State == "active";
                if (wasActive != (update.State == "active"))
                    AppendMonitorEntry($"Nhóm {update.Key} · {(update.State == "active" ? "bật" : "chờ")}", throttle: true);
            }
            else if (update.Type == "EVENT_RECOGNITION_DIAGNOSTIC")
            {
                if (string.IsNullOrEmpty(update.Detail))
                    recognitionErrors.Remove(update.Key);
                else
                {
                    if (recognitionErrors.GetValueOrDefault(update.Key) != update.Detail)
                        AppendMonitorProblem($"Nhận diện {update.Key} · {update.Detail}");
                    recognitionErrors[update.Key] = update.Detail;
                }
            }
            else if (update.Type == "EVENT_TX_UPDATE")
            {
                if (update.Sequence <= monitorSnapshotSequence)
                    return;
                var alreadyActive = runtimeSignals.ContainsKey(update.Key);
                if (update.State == "active")
                    runtimeSignals[update.Key] = update.Detail;
                else
                    runtimeSignals.Remove(update.Key);
                if (alreadyActive != (update.State == "active"))
                    AppendMonitorEntry($"Tín hiệu {update.Key} · {(update.State == "active" ? "phát" : "tắt")}", throttle: true);
            }
            else if (update.Type == "EVENT_BLOCK_ACTIVE")
            {
                if (update.State == "entered")
                {
                    if (!activeBlocks.TryGetValue(update.Key, out var stacks))
                        activeBlocks[update.Key] = stacks = new(StringComparer.Ordinal);
                    stacks.Add(update.Detail!);
                }
                else if (activeBlocks.TryGetValue(update.Key, out var stacks))
                {
                    stacks.Remove(update.Detail!);
                    if (stacks.Count == 0)
                        activeBlocks.Remove(update.Key);
                }
            }
        }
        RefreshWorkspaceFeedback();
    }

    private void ClearWorkspaceFeedback()
    {
        workspaceRunId = null;
        workspacePaused = false;
        activeBlocks.Clear();
        runtimeSignals.Clear();
        liveGroups.Clear();
        recognitionErrors.Clear();
        monitorScan = null;
        lastCompletedScan = null;
        RefreshWorkspaceFeedback();
    }

    private double BlockHighlight(string key) => activeBlocks.ContainsKey(key) ? workspacePaused ? 0.4 : 1 : 0;

    private Border TrackRuntimeTile(Border tile, string id, bool signal = false)
    {
        if (id.Length != 0)
        {
            tile.BorderThickness = new Thickness(2);
            tile.CornerRadius = new CornerRadius(8);
            tile.BorderBrush = Brushes.Transparent;
            var status = new TextBlock { Visibility = Visibility.Collapsed, Foreground = Brushes.Firebrick,
                FontSize = 11, Margin = new Thickness(8, 0, 8, 4), TextWrapping = TextWrapping.Wrap };
            ((StackPanel)tile.Child).Children.Add(status);
            var entry = (tile, id, signal, status);
            runtimeTiles.Add(entry);
            UpdateRuntimeTile(entry);
        }
        return tile;
    }

    private void UpdateRuntimeTile((Border Tile, string Id, bool Signal, TextBlock Status) entry)
    {
        string? payload = null;
        var active = entry.Signal ? runtimeSignals.TryGetValue(entry.Id, out payload)
            : activeBlocks.Keys.Any(key => key.StartsWith(entry.Id + "/", StringComparison.Ordinal));
        var error = recognitionErrors.GetValueOrDefault(entry.Signal ? "tx/" + entry.Id : entry.Id);
        var brush = error is not null ? Brushes.IndianRed : !active ? Brushes.Transparent
            : entry.Signal ? Brushes.MediumSeaGreen : workspacePaused ? Brushes.DarkGoldenrod : Brushes.Gold;
        if (entry.Tile.BorderBrush != brush)
        {
            entry.Tile.BorderBrush = brush;
            entry.Tile.Effect = null;
            if (active && !workspacePaused && error is null)
            {
                var glow = new System.Windows.Media.Effects.DropShadowEffect { Color = brush.Color, BlurRadius = 11,
                    ShadowDepth = 0, Opacity = 0.55 };
                entry.Tile.Effect = glow;
                if (!entry.Signal)
                    glow.BeginAnimation(System.Windows.Media.Effects.DropShadowEffect.OpacityProperty,
                        new DoubleAnimation(0.25, 0.85, TimeSpan.FromSeconds(0.85))
                        { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
            }
        }
        entry.Status.Text = error ?? "";
        entry.Status.Visibility = error is null ? Visibility.Collapsed : Visibility.Visible;
        entry.Tile.ToolTip = error ?? (active
            ? Details(workspacePaused ? "Tạm ngưng" : entry.Signal ? "Đang phát" : "Đang chạy khối", payload ?? "")
            : entry.Tile.Tag);
    }

    private void RefreshWorkspaceFeedback()
    {
        DrawMonitorIndicators();
        foreach (var (key, border) in renderedBlocks)
            ApplyBlockHighlight(key, border);
        foreach (var entry in runtimeTiles)
            UpdateRuntimeTile(entry);
        Connection.ToolTip = runtimeSignals.Count == 0 ? null
            : string.Join("\n", runtimeSignals.Select(entry => $"{entry.Key} · {entry.Value ?? "Đang phát"}"));
    }

    private void ApplyBlockHighlight(string key, Border border)
    {
        var opacity = BlockHighlight(key);
        if (opacity == 1 && actionHighlightKeys.Contains(key))
        {
            if (!border.HasAnimatedProperties)
                border.BeginAnimation(OpacityProperty, new DoubleAnimation(0.35, 1, TimeSpan.FromSeconds(0.7))
                { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever });
        }
        else
        {
            if (border.HasAnimatedProperties)
                border.BeginAnimation(OpacityProperty, null);
            border.Opacity = opacity;
        }
    }

    private static BlockColor MakeColor(int ink, int fill, int line)
    {
        static Brush Solid(int rgb)
        {
            var brush = new SolidColorBrush(Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));
            brush.Freeze();
            return brush;
        }
        return new BlockColor(Solid(ink), Solid(fill), Solid(line));
    }

    private Task BlockCommand(string command, int row = 0, int target = 0)
    {
        if (command is "newProgram" or "editProgram")
            programCategory = null;
        return Exchange(ScenarioAdapter.WorkspaceCommand(command, row, target));
    }

    private IEnumerable<string[]> Blocks(string kind) => records.Where(record => record[0] == kind);

    private static int Index(string[] record) => int.Parse(record[1], CultureInfo.InvariantCulture);

    private async Task ProbeBlock(string kind, int row, int target = 0, System.Text.Json.JsonElement? program = null, bool execute = false)
    {
        if (connection is null || busy)
            return;
        busy = true;
        try
        {
            connection.GrantForeground();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            var body = program.HasValue ? (object)new { kind, row, target, execute, program = program.Value }
                : new { kind, row, target, execute };
            var reply = await connection.SendAsync("TEST_BLOCK", body, timeout.Token);
            ShowNotice(reply.GetProperty("message").GetString() ?? "");
        }
        catch (Exception ex) { ShowNotice(ex.Message, error: true); }
        finally { busy = false; }
    }

    private Border AddBlockTools(Border tile, string? picker, int row, int target = 0, string? probe = null)
    {
        if (picker is not null && tile.Child is StackPanel stack && stack.Children[0] is Border { Child: Grid content })
        {
            var tools = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            var edit = content.Children.OfType<Button>().Single();
            content.Children.Remove(edit);
            Grid.SetColumn(tools, 2);
            content.Children.Add(tools);
            tools.Children.Add(TargetButton(() =>
            {
                connection?.GrantForeground();
                return Exchange(ScenarioAdapter.WorkspaceCommand(picker, row, target).Rows, render: false, hide: true);
            }));
            tools.Children.Add(edit);
        }
        if (probe is not null)
            AddProbeMenu(tile, () => ProbeBlock(probe, row, target),
                probe is "action" or "step" ? () => ProbeBlock(probe, row, target, execute: true) : null, step: probe == "step");
        return tile;
    }

    private Button TestClickButton(string kind, int row)
    {
        var button = BlockButton(kind == "step" ? "▶ Bấm thử bước" : "▶ Bấm thử luật",
            () => ProbeBlock(kind, row, execute: true));
        button.HorizontalAlignment = HorizontalAlignment.Left;
        button.ToolTip = "Bấm một lần trên cửa sổ đã khóa nếu nhận diện khớp. Cần dừng macro trước khi thử.";
        return button;
    }

    private Button TestSequenceButton(string scope, IEnumerable<string[]> rows)
    {
        var steps = rows.OrderBy(row => IndexStage(row)).Select(row => (Index: Index(row), Name: row[3], Stage: row[2])).ToArray();
        var label = "▶ Chạy thử " + scope;
        var button = new Button { Content = label, HorizontalAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(9, 4, 9, 4), MinHeight = 30, IsEnabled = steps.Length != 0,
            ToolTip = "Thử nhận diện và bấm từng bước trên cửa sổ đã khóa. Chế độ thử bỏ qua điều kiện nhận tín hiệu. Chờ tối đa 12 giây cho mỗi bước." };
        button.Click += async (_, _) =>
        {
            if (Equals(button.Content, "■ Dừng chạy thử"))
            {
                stopSequenceTest = true;
                return;
            }
            if (busy || running || recording || reviewingRecording || connection is not { } worker)
            {
                ShowNotice("Dừng macro hoặc chờ thao tác hiện tại xong rồi thử lại.", error: true);
                return;
            }

            busy = true;
            stopSequenceTest = false;
            button.Content = "■ Dừng chạy thử";
            var current = "";
            try
            {
                worker.GrantForeground();
                var activate = true;
                for (var i = 0; i < steps.Length && !stopSequenceTest && !closing; i++)
                {
                    var step = steps[i];
                    current = step.Name;
                    ShowNotice($"Chạy thử {i + 1}/{steps.Length} · {current}");
                    var deadline = Environment.TickCount64 + 12000;
                    var readyToClick = step.Stage != "2";
                    var matched = false;
                    while (!stopSequenceTest && !closing && Environment.TickCount64 < deadline)
                    {
                        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
                        var reply = await worker.SendAsync("TEST_BLOCK", new { kind = "step", row = step.Index,
                            execute = readyToClick, activate }, timeout.Token);
                        activate = false;
                        matched = reply.GetProperty("matched").GetBoolean();
                        if (matched && readyToClick)
                            break;
                        readyToClick = step.Stage != "2" || matched;
                        matched = false;
                        await Task.Delay(step.Stage == "2" && readyToClick ? 1500 : 400);
                    }
                    if (stopSequenceTest || closing)
                        break;
                    if (!matched)
                    {
                        ShowNotice($"Dừng ở bước {i + 1}/{steps.Length} · {current}. Chưa nhận diện được trong 12 giây.", error: true);
                        return;
                    }
                    if (i + 1 < steps.Length)
                        await Task.Delay(700);
                }
                if (!closing)
                    ShowNotice(stopSequenceTest ? "Đã dừng chạy thử." : $"Đã chạy thử xong {steps.Length} bước.");
            }
            catch (Exception ex)
            {
                if (!closing)
                    ShowNotice($"Dừng ở bước {current}. {ex.Message}", error: true);
            }
            finally
            {
                busy = false;
                button.Content = label;
            }
        };
        return button;

        static int IndexStage(string[] row) => int.Parse(row[2], CultureInfo.InvariantCulture);
    }

    private Button TargetButton(Func<Task> action)
    {
        var button = BlockButton(ActualWidth >= 1050 ? "⌖ Chọn vùng" : "⌖", action);
        var label = new Binding(nameof(ActualWidth)) { Source = this, Converter = new TargetLabelConverter() };
        button.SetBinding(ContentControl.ContentProperty, label);
        button.ToolTip = "Chọn trực tiếp trên cửa sổ đã khóa";
        button.Margin = new Thickness(0, 0, 6, 0);
        AutomationProperties.SetName(button, "Chụp nhanh tại chỗ");
        GiveHelp(button, "⌖ — Chụp nhanh tại chỗ", "Khoanh vùng hoặc lấy tọa độ trực tiếp trên cửa sổ đã khóa.",
            "Bấm Chọn vùng, khoanh biểu tượng rồi trở lại Studio để xem vùng vừa lưu.");
        return button;
    }

    private sealed class TargetLabelConverter : IValueConverter
    {
        public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
            value is double width && width >= 1050 ? "⌖ Chọn vùng" : "⌖";
        public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
            Binding.DoNothing;
    }

    private void AddProbeMenu(FrameworkElement tile, Func<Task> action, Func<Task>? execute = null, bool step = false)
    {
        var menu = new ContextMenu();
        var item = new MenuItem { Header = step ? "▶ Quét thử bước" : "Chạy thử khối này" };
        item.Click += async (_, _) => await action();
        menu.Items.Add(item);
        if (execute is not null)
        {
            var gesture = new MenuItem { Header = step ? "▶ Bấm thử bước" : "Thử bấm hoặc kéo thật…" };
            gesture.Click += async (_, _) =>
            {
                if (step || MessageBox.Show(this, "Thực hiện một thao tác trên cửa sổ đã khóa nếu điều kiện khớp?",
                    "Chạy thử Action", MessageBoxButton.OKCancel, MessageBoxImage.Question) == MessageBoxResult.OK)
                    await execute();
            };
            menu.Items.Add(gesture);
        }
        tile.ContextMenu = menu;
    }

    private void RenderBlocks(bool withInspector = false)
    {
        var designTabs = new WrapPanel { Margin = new Thickness(0, 0, 0, 10) };
        ContentPane.Children.Add(designTabs);
        var workspace = new Grid();
        workspace.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(135) });
        workspace.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
        workspace.ColumnDefinitions.Add(new ColumnDefinition());
        workspace.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(10) });
        workspace.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.75, GridUnitType.Star), MinWidth = 172, MaxWidth = 315 });
        ContentPane.Children.Add(workspace);
        var palette = new StackPanel();
        workspace.Children.Add(palette);
        var quick = BlockButton("+ Tạo tín hiệu từ màn hình", () => Task.CompletedTask);
        var captureChoices = new ContextMenu();
        foreach (var (label, action) in new[] { ("Ảnh PNG", "quickImage"), ("Chữ OCR", "quickOcr") })
        {
            var item = new MenuItem { Header = label };
            item.Click += async (_, _) =>
            {
                blockSection = "signals";
                await StartWorkspaceCapture(action);
            };
            captureChoices.Items.Add(item);
        }
        quick.ContextMenu = captureChoices;
        quick.Click += (_, _) =>
        {
            captureChoices.PlacementTarget = quick;
            captureChoices.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
            captureChoices.IsOpen = true;
        };
        quick.IsEnabled = !running;
        GiveHelp(quick, "+ Tạo tín hiệu từ màn hình", "Tạo cùng lúc vùng nhận diện và một Transmit.",
            "Khoanh chữ Voting rồi chọn OCR để phát tín hiệu khi chữ đó xuất hiện.");
        quick.Margin = new Thickness(0, 0, 0, 14);
        palette.Children.Add(quick);
        palette.Children.Add(new TextBlock
        {
            Text = "Kho linh kiện", FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 8)
        });
        var blank = BlockButton("Workspace mới", () => BlockCommand("newProgram"));
        blank.Style = (Style)FindResource("PrimaryButton");
        blank.Margin = new Thickness(0, 0, 0, 14);
        palette.Children.Add(blank);
        var canvas = new StackPanel();
        Grid.SetColumn(canvas, 2);
        workspace.Children.Add(canvas);
        var categories = new[]
        {
            ("flow", "Luồng phòng", Blue), ("groups", "Nhóm", Teal),
            ("signals", "Tín hiệu", Teal), ("rules", "Luật & Điều kiện", Violet)
        };
        var selector = new List<(string Key, BlockColor Color, Button Button)>();
        foreach (var (key, title, color) in categories)
        {
            var button = BlockButton(title, () =>
            {
                blockSection = key;
                Populate();
                PageScroll.ScrollToTop();
                return Task.CompletedTask;
            });
            button.HorizontalContentAlignment = HorizontalAlignment.Left;
            button.Margin = new Thickness(0, 0, 6, 4);
            AutomationProperties.SetAutomationId(button, $"ScenarioSection-{key}");
            designTabs.Children.Add(button);
            selector.Add((key, color, button));
        }
        AddLibrary("Nhóm", "blockGroup", "editGroup");
        AddLibrary("Tín hiệu", "blockTransmit", "editTransmit");
        var properties = new StackPanel();
        properties.Children.Add(new TextBlock { Text = "Thuộc tính nhanh", FontWeight = FontWeights.Bold,
            Margin = new Thickness(0, 0, 0, 9) });
        var frame = new Border { Child = properties, Background = Brush("Card"), Padding = new Thickness(9),
            BorderThickness = new Thickness(1), BorderBrush = Brush("Border"), CornerRadius = new CornerRadius(8),
            VerticalAlignment = VerticalAlignment.Top };
        Grid.SetColumn(frame, 4);
        workspace.Children.Add(frame);
        if (withInspector)
            inspectorHost = properties;
        else
            properties.Children.Add(new TextBlock { Text = "Chọn một thẻ trên bàn làm việc để sửa hoặc chạy thử.",
                TextWrapping = TextWrapping.Wrap, Foreground = Brush("Muted") });
        Populate();

        void AddLibrary(string label, string section, string edit)
        {
            var items = Blocks(section).ToArray();
            if (items.Length == 0)
                return;
            palette.Children.Add(new TextBlock { Text = label, FontWeight = FontWeights.SemiBold,
                Margin = new Thickness(0, 12, 0, 5) });
            var entries = new StackPanel();
            foreach (var item in items)
            {
                var button = BlockButton(item[2], async () =>
                {
                    blockSection = "groups";
                    await BlockCommand(edit, Index(item));
                });
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                button.ToolTip = item[2];
                if (edit == "editTransmit")
                    EnableSignalDrag(button, Index(item));
                entries.Children.Add(button);
            }
            palette.Children.Add(new ScrollViewer { Content = entries, MaxHeight = 155,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        }

        void Populate()
        {
            foreach (var (key, color, button) in selector)
            {
                button.Background = key == blockSection ? color.Fill : Brushes.White;
                button.BorderBrush = key == blockSection ? color.Line : Brush("Border");
                button.Foreground = color.Ink;
            }
            canvas.Children.Clear();
            runtimeTiles.Clear();
            switch (blockSection)
            {
                case "flow": RenderBlockFlow(canvas); break;
                case "groups": RenderBlockGroups(canvas); break;
                case "signals": RenderBlockSignals(canvas); break;
                case "rules": RenderBlockRules(canvas); break;
                case "library": RenderBlockLibrary(canvas); break;
            }
        }
    }

    private void RenderBlockFlow(Panel canvas)
    {
        var setup = BlockLane(canvas, "Cài đặt nhanh theo từng bước", Blue);
        BlockToolbar(setup, "Khóa cửa sổ trong Kết nối & Thư viện để bắt đầu.",
            ("Nạp mẫu chuẩn Wolvesville", () =>
            {
                if (running || MessageBox.Show(this, "Thay danh sách bước ngoài trận bằng mẫu Wolvesville gồm 5 bước?",
                    "Nạp mẫu Wolvesville", MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK)
                    return Task.CompletedTask;
                return BlockCommand("loadStandard");
            }),
            ("Chụp lần lượt", () => StartWorkspaceCapture("setupWizard")));
        var missing = Blocks("setupMissing").ToArray();
        foreach (var item in missing)
            setup.Children.Add(EmptyBlocks(Details(item[1], item[2].Length > 0 ? $"Chưa có vùng {item[2]}" : "",
                item[3].Length > 0 ? $"Chưa có ảnh {item[3]}" : "")));
        if (missing.Length == 0)
            setup.Children.Add(EmptyBlocks("Không có vùng hoặc ảnh còn thiếu trong danh sách."));
        BlockToolbar(canvas, "Giữ tay nắm rồi kéo bước trong cùng giai đoạn.", ("+ Bước", () => BlockCommand("newStep")),
            ("Mở Set up", () => ShowPage("setup")));
        var roomGroups = Blocks("blockGroupRoom").ToLookup(row => row[2], row => row[1]);
        var groups = Blocks("blockGroup").ToDictionary(row => row[1]);
        canvas.Children.Add(TestSequenceButton("luồng phòng", Blocks("blockStep").Where(row => row[2] is "1" or "2" or "3" or "4" && row[9] == "1")));
        foreach (var stage in Blocks("stage").Where(row => row[1] != "6"))
        {
            var steps = Blocks("blockStep").Where(row => row[2] == stage[1]).ToArray();
            var section = BlockLane(canvas, stage[2], Blue);
            if (steps.Length == 0)
                section.Children.Add(EmptyBlocks("Chưa có bước cho giai đoạn này."));
            else
                section.Children.Add(TestSequenceButton("giai đoạn", steps.Where(row => row[9] == "1")));
            for (var position = 0; position < steps.Length; position++)
            {
                var row = steps[position];
                var details = Details(row[9] == "0" ? "Đã tắt theo nhóm" : "", row[8] == "1" ? "Chỉ chờ" : "Bấm",
                    row[4].Length > 0 ? $"Nhóm {row[4]}" : "", row[7].Length > 0 ? $"Vùng {row[7]}" : "Toàn cửa sổ",
                    row[5] == "1" ? $"PNG {row[6]}" : $"OCR {row[6]}", row.Length > 10 && row[10].Length > 0 ? $"Khi nhận {row[10]}" : "");
                var order = steps.Length > 1 ? new BlockOrder("moveStep", stage[1], Index(row)) : null;
                var step = AddBlockTools(BlockTile(row[3], details, Blue, () => BlockCommand("editStep", Index(row)), order,
                    position > 0 ? Index(steps[position - 1]) : 0, position + 1 < steps.Length ? Index(steps[position + 1]) : 0),
                    "pickStep", Index(row), probe: "step");
                if (row[5] == "1") AttachAssetPreview(step, row[6]);
                if (row[8] != "1") ((StackPanel)step.Child).Children.Add(TestClickButton("step", Index(row)));
                section.Children.Add(step);
            }
            foreach (var id in roomGroups[stage[1]])
                if (groups.TryGetValue(id, out var group))
                    section.Children.Add(BlockTile(group[2], "Nhóm thuộc giai đoạn này", Teal, () =>
                    {
                        blockSection = "groups";
                        return BlockCommand("editGroup", Index(group));
                    }, verb: "Mở nhóm"));
        }
    }

    private Task StartWorkspaceCapture(string action)
    {
        if (running)
            return Task.CompletedTask;
        connection?.GrantForeground();
        return Exchange(ScenarioAdapter.WorkspaceCommand(action, 0, 0).Rows, render: false, hide: true);
    }

    private void RenderBlockGroups(Panel canvas)
    {
        BlockToolbar(canvas, "Mở chuỗi lệnh ngay trong nhóm. Các luật nhận diện phát tín hiệu cho chuỗi.",
            ("+ Nhóm", () => BlockCommand("newGroup")), ("+ Transmit", () => BlockCommand("newTransmit")),
            ("Mở Quản lý nhóm", () => ShowPage("groups")));
        if (!Blocks("blockRule").Any(row => row[2] == "Mẫu · Ghi trạng thái khi nhận tín hiệu"))
            canvas.Children.Add(AnnotatedDemoButton());
        var groups = Blocks("blockGroup").ToArray();
        var transmits = Blocks("blockTransmit").ToArray();
        var rules = Blocks("blockRule").ToLookup(row => row[3], StringComparer.OrdinalIgnoreCase);
        var steps = Blocks("blockStep").ToLookup(row => row[4], StringComparer.OrdinalIgnoreCase);
        var stages = Blocks("stage").ToDictionary(row => row[1], row => row[2]);
        var parentStages = Blocks("blockGroupRoom").ToDictionary(row => row[1], row => row[2]);
        var names = groups.Select(row => row[2]).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var visited = new HashSet<int>();
        foreach (var row in groups.Where(row => !names.Contains(row[3])))
            AddGroup(canvas, row);
        foreach (var row in groups)
            AddGroup(canvas, row);
        void AddGroup(Panel host, string[] group, int depth = 0)
        {
            var number = Index(group);
            if (!visited.Add(number))
                return;
            var children = BlockLane(host, $"Nhóm   {group[2]}", Teal);
            children.Children.Add(TestSequenceButton("nhóm", steps[group[2]]));
            var receive = group[5] == "4" ? "None" : group[5] == "3" ? "Always Active" : group.Length > 6
                ? $"Receive {(group[5] == "2" ? "tất cả" : "bất kỳ")} · {string.Join(", ", group.Skip(6))}"
                : "Receive mở";
            var roomStage = parentStages.TryGetValue(group[1], out var stageId) && stages.TryGetValue(stageId, out var stageName)
                ? $"Luồng phòng cha · {stageName}" : "";
            children.Children.Add(BlockTile("Cấu hình nhóm", Details(group[4] == "1" ? "Đang bật" : "Đã tắt", receive, roomStage),
                Teal, () => BlockCommand("editGroup", number)));
            AddSignalSocket(children, number, isGroup: true);
            foreach (var step in steps[group[2]])
            {
                var stepIndex = Index(step);
                var tile = AddBlockTools(BlockTile(step[3], Details(stages.GetValueOrDefault(step[2], "Bước Set up"),
                    step[8] == "1" ? "Chỉ chờ" : "Bấm"), Blue, () => BlockCommand("editStep", stepIndex)),
                    "pickStep", stepIndex, probe: "step");
                if (step[5] == "1") AttachAssetPreview(tile, step[6]);
                if (step[8] != "1") ((StackPanel)tile.Child).Children.Add(TestClickButton("step", stepIndex));
                children.Children.Add(tile);
            }
            foreach (var row in transmits.Where(row => row[3].Equals(group[2], StringComparison.OrdinalIgnoreCase)))
                children.Children.Add(TransmitTile(row));
            foreach (var row in rules[group[2]])
            {
                var hasProgram = row[9] != "0";
                var tile = TrackRuntimeTile(BlockTile(row[2], Details(row[8] == "1" ? "Đang bật" : "Đã tắt", row[5],
                    hasProgram ? $"{row[9]} khối" : "", row.Length > 11 && row[11].Length > 0 ? $"Tín hiệu · {row[11]}" : ""), Violet,
                    () => BlockCommand("editRule", Index(row)), verb: "Xem luật"), row.Length > 10 ? row[10] : "");
                ((StackPanel)tile.Child).Children.Add(BlockButton("Ghép khối", () => BlockCommand("editProgram", Index(row))));
                if (row[5] == "Bấm ô" && !hasProgram)
                    ((StackPanel)tile.Child).Children.Add(TestClickButton("action", Index(row)));
                AddSignalSocket((StackPanel)tile.Child, Index(row));
                children.Children.Add(tile);
            }
            foreach (var child in groups.Where(row => row[3].Equals(group[2], StringComparison.OrdinalIgnoreCase)))
                AddGroup(depth < 3 ? children : canvas, child, depth + 1);
        }

    }

    private void RenderBlockSignals(Panel canvas)
    {
        BlockToolbar(canvas, "Mở tín hiệu để chỉnh cách nhận diện và nhóm phát.",
            ("+ Tín hiệu", () => BlockCommand("newTransmit")), ("Quản lý tín hiệu", () => ShowPage("transmit")));
        var sources = Blocks("blockTransmit").GroupBy(row => row[3], StringComparer.OrdinalIgnoreCase).ToArray();
        if (sources.Length == 0)
            canvas.Children.Add(EmptyBlocks("Chưa có tín hiệu. Bấm + Tín hiệu để tạo."));
        foreach (var source in sources.OrderBy(group => group.Key.Length != 0))
        {
            var lane = BlockLane(canvas, source.Key.Length == 0 ? "Phát độc lập" : $"Nhóm phát · {source.Key}", Teal);
            foreach (var row in source)
                lane.Children.Add(TransmitTile(row));
        }
    }

    private Border TransmitTile(string[] row)
    {
        var match = row[5] switch { "1" => $"thấy ảnh {row[7]}", "3" => $"thấy điểm ảnh {row[7]}",
            "4" => "thấy mẫu FindText", _ => $"đọc được chữ khớp {row[7]}" };
        var hold = row[8].Length > 0 ? $" và giữ đến khi có tín hiệu {row[8]}" : "";
        var tile = TrackRuntimeTile(AddBlockTools(BlockTile($"Phát tín hiệu {row[2]}",
            $"Phát khi {match} tại vùng {row[6]}{hold}.", Teal,
            () => BlockCommand("editTransmit", Index(row))), "pickTransmit", Index(row), probe: "transmit"), row[2], signal: true);
        if (row[5] == "1") AttachAssetPreview(tile, row[7]);
        var source = BlockButton("⬡ Kéo tín hiệu", () => Task.CompletedTask);
        source.HorizontalAlignment = HorizontalAlignment.Left;
        source.IsEnabled = !running;
        EnableSignalDrag(source, Index(row));
        ((StackPanel)tile.Child).Children.Add(source);
        return tile;
    }

    private void EnableSignalDrag(Button source, int signal)
    {
        GiveHelp(source, "⬡ Kéo tín hiệu", "Kéo tín hiệu vào khe Nhận tín hiệu của một nhóm hoặc khe Điều kiện của một luật.",
            "Thả tín hiệu Đang bỏ phiếu vào khe Nhận tín hiệu của nhóm Trong trận.");
        Point? origin = null;
        source.PreviewMouseLeftButtonDown += (_, e) => origin = e.GetPosition(source);
        source.PreviewMouseLeftButtonUp += (_, _) => origin = null;
        source.PreviewMouseMove += (_, e) =>
        {
            if (running || origin is not Point start || e.LeftButton != MouseButtonState.Pressed
                || (e.GetPosition(source) - start).Length < SystemParameters.MinimumHorizontalDragDistance)
                return;
            origin = null;
            source.ReleaseMouseCapture();
            DragDrop.DoDragDrop(source, new DataObject(SignalDragFormat, signal), DragDropEffects.Copy);
        };
    }

    private void AddSignalSocket(Panel host, int item, bool isGroup = false)
    {
        var label = isGroup ? "⬡ Thả tín hiệu nhóm cần nhận" : "⬡ Thả Transmit vào Điều kiện";
        var socket = new Border { AllowDrop = true, Padding = new Thickness(6), Background = Brushes.Transparent,
            Child = new TextBlock { Text = label, Foreground = Brush("Muted"), TextWrapping = TextWrapping.Wrap } };
        AutomationProperties.SetName(socket, label);
        GiveHelp(socket, "⬡ Khe điều kiện", "Nhận một Transmit làm điều kiện đúng/sai.",
            "Thả tín hiệu Đang bỏ phiếu để luật xét trạng thái tín hiệu đó.");
        socket.DragOver += (_, e) =>
        {
            var canDrop = !running && e.Data.GetDataPresent(SignalDragFormat, false);
            e.Effects = canDrop ? DragDropEffects.Copy : DragDropEffects.None;
            socket.Background = canDrop ? Brushes.Honeydew : Brushes.Transparent;
            e.Handled = true;
        };
        socket.DragLeave += (_, _) => socket.Background = Brushes.Transparent;
        socket.Drop += async (_, e) =>
        {
            socket.Background = Brushes.Transparent;
            if (!running && e.Data.GetDataPresent(SignalDragFormat, false) && e.Data.GetData(SignalDragFormat, false) is int signal)
                await BlockCommand(isGroup ? "attachReceive" : "attachTransmit", item, signal);
            e.Handled = true;
        };
        host.Children.Add(socket);
    }

    private void RenderBlockRules(Panel canvas)
    {
        BlockToolbar(canvas, "Kéo luật để đổi ưu tiên. Luật phụ thuộc vẫn phải nằm sau luật trước.",
            ("+ Luật", () => BlockCommand("newRule")), ("Mở Điều kiện", () => ShowPage("rules")));
        var rules = Blocks("blockRule").ToArray();
        var conditions = Blocks("blockCondition").ToLookup(row => row[1]);
        if (rules.Length == 0)
            canvas.Children.Add(AnnotatedDemoButton());
        for (var position = 0; position < rules.Length; position++)
        {
            var row = rules[position];
            var id = Index(row);
            var lane = BlockLane(canvas, "", Violet);
            var details = Details(row[8] == "1" ? "" : "Đã tắt", $"Nhóm {row[3]}", row[4], row[5],
                row[6].Length > 0 ? $"Đích {row[6]}" : "", row[7].Length > 0 ? $"Sau {row[7]}" : "");
            lane.Children.Add(TrackRuntimeTile(AddBlockTools(BlockTile(row[2], Details(details, row[9] != "0" ? $"{row[9]} khối" : ""), Violet, () => BlockCommand("editRule", id),
                rules.Length > 1 ? new BlockOrder("moveRule", "rules", id) : null,
                position > 0 ? Index(rules[position - 1]) : 0, position + 1 < rules.Length ? Index(rules[position + 1]) : 0),
                row[5] == "Bấm ô" && row[6] != "auto" ? "pickRule" : null, id, probe: "action"),
                row.Length > 10 ? row[10] : ""));
            var program = BlockButton("Ghép khối", () => BlockCommand("editProgram", id));
            AutomationProperties.SetName(program, $"Ghép khối {row[2]}");
            program.HorizontalAlignment = HorizontalAlignment.Left;
            program.Margin = new Thickness(20, 0, 0, 7);
            lane.Children.Add(program);
            var nested = new StackPanel { Margin = new Thickness(20, 0, 0, 0) };
            lane.Children.Add(nested);
            foreach (var condition in conditions[row[1]])
            {
                var number = int.Parse(condition[2], CultureInfo.InvariantCulture);
                var conditionTile = TrackRuntimeTile(AddBlockTools(BlockTile(condition[3], Details(condition[7] == "1" ? "" : "Đã tắt",
                    condition[4], condition[5], condition[6].Length > 0 ? $"Khi nhận {condition[6]}" : ""),
                    Violet, () => BlockCommand("editCondition", id, number)),
                    condition.Length > 8 && condition[8] is "1" or "2" or "3" or "4" or "5" or "10" or "11"
                        && !condition[4].EndsWith('*') ? "pickCondition" : null, id, number, "condition"),
                    row.Length > 10 ? $"condition/{row[10]}/{number}" : "");
                if (condition.Length > 8 && condition[8] is "1" or "2" or "9") AttachAssetPreview(conditionTile, condition[5]);
                nested.Children.Add(conditionTile);
            }
        }
    }

    private void RenderBlockLibrary(Panel canvas)
    {
        BlockToolbar(canvas, "Mở một khối để chọn đúng mục trong thư viện.", ("Mở Vùng và ảnh", () => ShowPage("library")));
        var images = BlockLane(canvas, "Ảnh mẫu", Amber);
        foreach (var row in Blocks("blockImage"))
            images.Children.Add(BlockTile(row[2], row[3] == "0" ? "Chưa chụp" : $"{row[3]} mẫu PNG", Amber,
                () => BlockCommand("image", Index(row)), verb: "Mở"));
        if (images.Children.Count == 1)
            images.Children.Add(EmptyBlocks("Chưa có ảnh mẫu."));
        var regions = BlockLane(canvas, "Vùng nhận diện", Amber);
        foreach (var row in Blocks("blockRegion"))
            regions.Children.Add(BlockTile(row[2], $"({row[3]}, {row[4]}) · {row[5]} × {row[6]}", Amber,
                () => BlockCommand("region", Index(row)), verb: "Mở"));
        if (regions.Children.Count == 1)
            regions.Children.Add(EmptyBlocks("Chưa có vùng nhận diện."));
    }

    private StackPanel BlockLane(Panel host, string title, BlockColor color)
    {
        var body = new StackPanel();
        var frame = new Border
        {
            Child = body, BorderBrush = color.Line, BorderThickness = new Thickness(2, 0, 0, 0),
            Background = Brush("Card"), CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 9, 12, 5),
            Margin = new Thickness(0, 0, 0, 10)
        };
        host.Children.Add(frame);
        if (title.Length > 0)
            body.Children.Add(new TextBlock
            {
                Text = title, FontSize = 15, Foreground = color.Ink, FontWeight = FontWeights.SemiBold,
                Margin = new Thickness(0, 0, 0, 7)
            });
        return body;
    }

    private Border BlockTile(string title, string details, BlockColor color, Func<Task> edit,
        BlockOrder? order = null, int up = 0, int down = 0, string verb = "Sửa")
    {
        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        body.ColumnDefinitions.Add(new ColumnDefinition());
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var card = new Border
        {
            Background = color.Fill, BorderBrush = color.Line, BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(7), Padding = new Thickness(8, 5, 7, 5), Child = body
        };
        var stack = new StackPanel { Margin = new Thickness(0, 0, 0, 5) };
        stack.Children.Add(card);
        stack.Children.Add(new Path
        {
            Data = Geometry.Parse("M 0,0 L 20,0 16,5 4,5 Z"), Fill = color.Fill, Stroke = color.Line,
            StrokeThickness = 1, Margin = new Thickness(20, -1, 0, 0), HorizontalAlignment = HorizontalAlignment.Left,
            IsHitTestVisible = false
        });
        var texts = new StackPanel { Margin = new Thickness(0, 1, 8, 1), VerticalAlignment = VerticalAlignment.Center };
        texts.Children.Add(new TextBlock { Text = title, Foreground = color.Ink, FontWeight = FontWeights.SemiBold, FontSize = 14 });
        if (details.Length > 0)
            texts.Children.Add(new TextBlock { Text = details, Foreground = Brush("Muted"), TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 2, 0, 0) });
        Grid.SetColumn(texts, 1);
        body.Children.Add(texts);
        var button = BlockButton(verb, edit);
        AutomationProperties.SetName(button, $"{verb} {title}");
        button.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(button, 2);
        body.Children.Add(button);
        if (order is not null)
            WireBlockOrder(card, body, order, color, up, down);
        var tile = new Border { Child = stack };
        if (verb is "Sửa" or "Xem luật")
            texts.MouseLeftButtonUp += async (_, e) =>
            {
                e.Handled = true;
                await edit();
            };
        GiveHelp(tile, title, string.IsNullOrEmpty(details) ? "Mở thẻ để xem hoặc sửa cấu hình của khối." : details,
            $"Bấm {verb} để chỉnh khối {title}.");
        return tile;
    }

    private void WireBlockOrder(Border card, Grid body, BlockOrder order, BlockColor color, int up, int down)
    {
        var handle = new TextBlock
        {
            Text = "⠿", FontSize = 19, Padding = new Thickness(2, 2, 7, 2), Foreground = color.Ink,
            Background = Brushes.Transparent, Cursor = Cursors.SizeNS, VerticalAlignment = VerticalAlignment.Center,
            ToolTip = "Giữ và kéo để đổi thứ tự"
        };
        GiveHelp(handle, "⠿ — Kéo đổi thứ tự", "Đổi vị trí bước hoặc độ ưu tiên của luật.",
            "Kéo luật nhận diện sói lên trước luật đọc chat.");
        body.Children.Add(handle);
        Point? start = null;
        handle.PreviewMouseLeftButtonDown += (_, e) =>
        {
            start = e.GetPosition(this);
            handle.CaptureMouse();
        };
        handle.PreviewMouseLeftButtonUp += (_, _) => handle.ReleaseMouseCapture();
        handle.LostMouseCapture += (_, _) => start = null;
        handle.MouseMove += (_, e) =>
        {
            if (start is not Point origin || e.LeftButton != MouseButtonState.Pressed
                || Math.Abs(e.GetPosition(this).Y - origin.Y) < SystemParameters.MinimumVerticalDragDistance)
                return;
            handle.ReleaseMouseCapture();
            draggedBlock = order;
            try { DragDrop.DoDragDrop(handle, new DataObject(BlockDragFormat, order.Lane), DragDropEffects.Move); }
            finally { draggedBlock = null; }
        };
        card.AllowDrop = true;
        card.DragOver += (_, e) =>
        {
            var valid = CanDrop(e);
            e.Effects = valid ? DragDropEffects.Move : DragDropEffects.None;
            card.BorderBrush = valid ? color.Ink : color.Line;
            e.Handled = true;
        };
        card.DragLeave += (_, _) => card.BorderBrush = color.Line;
        card.Drop += async (_, e) =>
        {
            card.BorderBrush = color.Line;
            e.Handled = true;
            if (!CanDrop(e))
                return;
            e.Effects = DragDropEffects.Move;
            await BlockCommand(order.Action, draggedBlock!.Row, order.Row);
        };
        var menu = new ContextMenu();
        if (up > 0)
            AddMove("Chuyển lên", up);
        if (down > 0)
            AddMove("Chuyển xuống", down);
        card.ContextMenu = menu;

        bool CanDrop(DragEventArgs e) => draggedBlock is { } source && source != order
            && source.Action == order.Action && source.Lane == order.Lane && e.Data.GetDataPresent(BlockDragFormat, false);

        void AddMove(string label, int target)
        {
            var item = new MenuItem { Header = label };
            item.Click += async (_, _) => await BlockCommand(order.Action, order.Row, target);
            menu.Items.Add(item);
        }
    }

    private void BlockToolbar(Panel canvas, string help, params (string Label, Func<Task> Action)[] items)
    {
        var bar = new WrapPanel { Margin = new Thickness(0, 0, 0, 5) };
        foreach (var (label, action) in items)
        {
            var button = BlockButton(label, action);
            button.Margin = new Thickness(0, 0, 7, 4);
            bar.Children.Add(button);
        }
            if (canvas.Parent is not Border)
            bar.Children.Add(TourMenuButton());
        canvas.Children.Add(bar);
        canvas.Children.Add(new TextBlock { Text = help, Foreground = Brush("Muted"), Margin = new Thickness(0, 0, 0, 11) });
    }

    private Button BlockButton(string title, Func<Task> action)
    {
        var button = new Button { Content = title, Padding = new Thickness(9, 4, 9, 4), MinHeight = 30 };
        button.Click += async (_, _) => await action();
        return button;
    }

    private TextBlock EmptyBlocks(string text) => new()
    {
        Text = text, Foreground = Brush("Muted"), Margin = new Thickness(0, 2, 0, 7)
    };

    private Button AnnotatedDemoButton() => BlockButton("+ Tạo kịch bản mẫu có chú thích", () =>
    {
        if (running)
            return Task.CompletedTask;
        blockSection = "groups";
        return BlockCommand("annotatedDemo");
    });

    private static string Details(params string[] items) => string.Join("  ·  ", items.Where(item => item.Length > 0));
}

using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace WolvesvilleStudio;

public partial class MainWindow : Window
{
    private sealed record TableRow(string Key, string[] Cells)
    {
        public string Label => Cells[0];
    }

    private readonly DispatcherTimer heartbeat = new() { Interval = TimeSpan.FromMilliseconds(400) };
    private readonly Dictionary<string, Func<string>> inputs = new();
    private readonly Dictionary<string, Action<string>> setInput = new();
    private readonly Dictionary<string, ListView> lists = new();
    private readonly Dictionary<string, Button> controls = new();
    private readonly Dictionary<string, Button> navigation = new();
    private ComboBox? receiveModePicker;
    private ComboBox? conditionKindPicker;
    private ComboBox? ruleActionPicker;
    private PipeServerManager? connection;
    private List<string[]> records = [];
    private string page = "control";
    private bool busy;
    private bool restoringCapture;
    private Action<int, int>? pointPicked;
    private bool running;
    private bool closing;
    private string activeTab = "connect";
    private StackPanel? inspectorHost;
    private WrapPanel? monitorIndicators;
    private ListBox? monitorLogView;
    private readonly System.Collections.ObjectModel.ObservableCollection<string> monitorEntries = [];
    private string? lastRuntimeNote;
    private TextBlock? boundStatus;
    private TextBlock? macroStatus;
    private TextBlock? liveStatus;

    private static readonly (string Key, string Title, string Description, string Icon)[] Pages =
    [
        ("connect", "Kết nối & Thư viện", "Khóa cửa sổ, ghi thao tác và quản lý vùng nhận diện.", "\uE8B7"),
        ("design", "Kịch bản", "Chỉnh luồng phòng, nhóm, tín hiệu và luật.", "\uE943"),
        ("monitor", "Chạy & Giám sát", "Điều khiển phiên và theo dõi tiến độ quét.", "\uE768"),
        ("reports", "Báo cáo", "Thiết lập Discord và theo dõi việc gửi báo cáo.", "\uE9D9")
    ];
    private readonly List<TextBlock> navigationLabels = [];
    private bool sidebarCollapsed;

    public MainWindow() : this(DefaultMatchReportDirectory) { }

    internal MainWindow(string reportDirectory)
    {
        matchReportDirectory = reportDirectory;
        overview = new SessionOverviewJournal(reportDirectory);
        InitializeComponent();
        InstallStudioHelp();
        var settingsPath = FindStudioSettings();
        if (settingsPath is not null)
            RestoreStudioSettings(settingsPath);
        foreach (var item in Pages)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            var icon = new TextBlock { Text = item.Icon, FontFamily = new FontFamily("Segoe MDL2 Assets"),
                VerticalAlignment = VerticalAlignment.Center };
            row.Children.Add(icon);
            var label = new TextBlock { Text = item.Title, Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            row.Children.Add(label);
            navigationLabels.Add(label);
            var button = new Button { Content = row, Style = (Style)FindResource("NavButton"),
                ToolTip = item.Title, Padding = new Thickness(9, 4, 9, 4) };
            icon.SetBinding(TextBlock.ForegroundProperty, new Binding(nameof(Foreground)) { Source = button });
            label.SetBinding(TextBlock.ForegroundProperty, new Binding(nameof(Foreground)) { Source = button });
            AutomationProperties.SetName(button, item.Title);
            AutomationProperties.SetAutomationId(button, $"StudioNavigation-{item.Key}");
            button.Click += async (_, _) => await SelectMainTab(item.Key);
            navigation.Add(item.Key, button);
            Navigation.Children.Add(button);
        }
        SidebarToggle.Click += (_, _) =>
        {
            sidebarCollapsed = !sidebarCollapsed;
            Sidebar.Width = sidebarCollapsed ? 62 : 208;
            SidebarTitle.Visibility = sidebarCollapsed ? Visibility.Collapsed : Visibility.Visible;
            foreach (var label in navigationLabels)
                label.Visibility = SidebarTitle.Visibility;
            var labelText = sidebarCollapsed ? "Mở rộng thanh điều hướng" : "Thu gọn thanh điều hướng";
            AutomationProperties.SetName(SidebarToggle, labelText);
            SidebarToggle.ToolTip = labelText;
        };
        Loaded += async (_, _) =>
        {
            StartReportQueue();
            try
            {
                await ConnectProfile();
                if (closing)
                {
                    connection?.Dispose();
                    return;
                }
                await ShowPage("control");
                heartbeat.Start();
            }
            catch (Exception ex)
            {
                Connection.Text = "Chưa kết nối";
                ShowNotice(ex.Message, error: true);
            }
        };
        heartbeat.Tick += async (_, _) =>
        {
            if (!recording && !reviewingRecording && (running || restoringCapture || activeTab != "design"))
                await Exchange([["state"]], render: false);
        };
        Closed += (_, _) =>
        {
            closing = true;
            StopReportQueue();
            heartbeat.Stop();
            connection?.Dispose();
            if (settingsPath is not null)
                SaveStudioSettings(settingsPath);
        };
    }

    private static string? FindStudioSettings()
    {
        if (PackagedRuntime.IsBundled)
            return Path.Combine(PackagedRuntime.ProfilePath, "StudioSettings.ini");
        var directory = PipeServerManager.FindProjectRoot();
        return directory is null ? null : Path.Combine(directory, "StudioSettings.ini");
    }

    private void RestoreStudioSettings(string path)
    {
        try
        {
            if (!File.Exists(path))
                return;
            foreach (var line in File.ReadLines(path))
            {
                var pair = line.Split('=', 2);
                if (pair.Length != 2 || !double.TryParse(pair[1], CultureInfo.InvariantCulture, out var value)
                    || !double.IsFinite(value))
                    continue;
                if (pair[0] == "Width" && value >= MinWidth)
                    Width = Math.Min(value, Math.Max(MinWidth, SystemParameters.WorkArea.Width));
                if (pair[0] == "Height" && value >= MinHeight)
                    Height = Math.Min(value, Math.Max(MinHeight, SystemParameters.WorkArea.Height));
                if (pair[0] == "Maximized" && value == 1)
                    WindowState = WindowState.Maximized;
            }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private void SaveStudioSettings(string path)
    {
        try
        {
            var bounds = RestoreBounds;
            var width = bounds.IsEmpty ? Width : bounds.Width;
            var height = bounds.IsEmpty ? Height : bounds.Height;
            File.WriteAllText(path, FormattableString.Invariant($"[Window]\nWidth={width}\nHeight={height}\nMaximized={(WindowState == WindowState.Maximized ? 1 : 0)}\n"));
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private Task SelectMainTab(string tab)
    {
        activeTab = tab;
        return ShowPage(tab == "design" ? "blocks" : "control");
    }

    private Task ShowPage(string name)
    {
        if (name == "library")
        {
            activeTab = "connect";
            name = "control";
        }
        else if (name is "blocks" or "groups" or "rules" or "setup" or "program")
            activeTab = "design";
        return Exchange([["view", name]]);
    }

    private Task Exchange(ScenarioAdapter.Request request) => Exchange(request.Rows, program: request.Program);

    private Task Command(string action, string? list = null, int? row = null, bool hide = false)
    {
        var index = row ?? (list is not null ? lists[list].SelectedIndex + 1 : 0);
        var destination = page == "control" && (action is "capture" or "draw" or "test" or "deleteImage" or "deleteRegion" or "renameImage" or "renameRegion")
            ? "library" : page;
        List<string[]> request = [["do", destination, action, index.ToString(CultureInfo.InvariantCulture)]];
        request.AddRange(inputs.Select(pair => new[] { pair.Key, pair.Value() }));
        if (action is "deleteImage" or "renameImage" or "renameRegion")
        {
            if (list is null || lists[list].SelectedItem is not TableRow selected)
            {
                ShowNotice(action == "deleteImage" ? "Chọn ảnh trong danh sách trước khi xóa."
                    : "Chọn mục trong danh sách, sửa tên bên dưới rồi bấm Đổi tên.", error: true);
                return Task.CompletedTask;
            }
            request.Add(["oldName", selected.Key]);
        }
        if (hide || action is "start" or "pause" or "restore" or "offscreen" or "bottom")
            connection?.GrantForeground();
        return Exchange(request.ToArray(), hide: hide);
    }

    private async Task Exchange(string[][] request, bool render = true, bool hide = false, System.Text.Json.JsonElement? program = null)
    {
        if ((busy && !render) || closing || recording || connection is null)
            return;
        while (busy && !closing)
            await Task.Delay(12);
        if (closing)
            return;
        if (connection is not { } worker)
            return;
        busy = true;
        if (render)
        {
            ContentPane.IsEnabled = false;
            ProgramPane.IsEnabled = false;
        }
        if (hide)
        {
            restoringCapture = true;
            Hide();
        }
        try
        {
            var response = await worker.RequestSnapshotAsync(new ScenarioAdapter.Request(request, program));
            if (closing || connection != worker)
                return;
            if (render)
            {
                records = response.EditorRows();
                ApplyMonitorSnapshot(response);
                Render();
            }
            var state = response.State;
            if (response.RunId.Length == 0 || response.RunId != finishedWorkspaceRunId)
                UpdateState(state);
            if (request[0] is ["deleteSample", ..] or ["do", "library", "deleteImage" or "deleteRegion" or "renameImage" or "renameRegion", ..])
                ShowNotice(state.LibraryStatus);
        }
        catch (OperationCanceledException) when (!closing && connection == worker)
        {
            if (hide)
            {
                RestoreWindow();
                startAfterCapture = false;
            }
            if (render || hide)
                ShowNotice("AutoHotkey chưa trả lời yêu cầu. Bạn vẫn có thể bấm Kết thúc để dừng quét.", error: true);
        }
        catch (Exception ex)
        {
            if (closing || connection != worker)
                return;
            ShowNotice(ex.Message, error: true);
            if (ex is System.IO.IOException)
            {
                Connection.Text = "Mất kết nối";
                heartbeat.Stop();
            }
            RestoreWindow();
            startAfterCapture = false;
        }
        finally
        {
            ContentPane.IsEnabled = true;
            ProgramPane.IsEnabled = true;
            busy = false;
        }
    }

    private void UpdateState(ScenarioAdapter.RuntimeState state)
    {
        running = state.Status != "idle";
        var capturing = state.Capturing;
        Connection.Text = capturing ? "Đang chọn vùng" : state.Status switch
        {
            "running" => "Đang chạy", "paused" => "Tạm ngưng", _ => "Đã kết nối AHK"
        };
        foreach (var item in navigation)
            item.Value.IsEnabled = !capturing;
        StatusLine.Text = page == "control" && activeTab == "connect" ? state.WindowStatus : "";
        StatusLine.Visibility = string.IsNullOrWhiteSpace(StatusLine.Text) ? Visibility.Collapsed : Visibility.Visible;
        if (boundStatus is not null)
            boundStatus.Text = state.BoundTarget;
        if (macroStatus is not null)
            macroStatus.Text = state.Message;
        if (liveStatus is not null)
        {
            liveStatus.Text = state.LiveStatus;
            liveStatus.Visibility = string.IsNullOrWhiteSpace(state.LiveStatus) ? Visibility.Collapsed : Visibility.Visible;
        }
        UpdateMonitor(state.Message);
        foreach (var (key, enabled) in new[] { ("start", state.CanStart), ("pause", state.CanPause), ("stop", state.CanStop),
            ("bind", state.CanBind), ("unlock", state.CanUnbind), ("offscreen", state.CanOffscreen),
            ("bottom", state.CanOffscreen), ("restore", state.CanRestore) })
            if (controls.TryGetValue(key, out var button))
                button.IsEnabled = enabled;
        if (controls.TryGetValue("pause", out var pause))
            pause.Content = state.Status == "paused" ? "Tiếp tục" : "Tạm ngưng";
        if (restoringCapture && !capturing)
        {
            var refreshRunChecklist = startAfterCapture;
            var resume = refreshRunChecklist && state.CompletedQuickCapture;
            startAfterCapture = false;
            ShowNotice(state.LibraryStatus);
            RestoreWindow();
            var picked = pointPicked;
            pointPicked = null;
            if (picked is not null)
            {
                var point = state.PickedPoint.Split(',');
                if (point.Length == 2 && int.TryParse(point[0], CultureInfo.InvariantCulture, out var x)
                    && int.TryParse(point[1], CultureInfo.InvariantCulture, out var y))
                    picked(x, y);
            }
            if (page is "control" or "library" or "blocks" or "step" or "transmit" or "rule" or "condition")
            {
                var capturePage = page;
                var captureNote = state.LibraryStatus;
                var inspector = records.FirstOrDefault(row => row[0] == "inspector");
                _ = Dispatcher.InvokeAsync(async () =>
                {
                    if (capturePage == "control" && activeTab == "monitor" && refreshRunChecklist)
                        await StartMonitoredRun(startWhenReady: resume, captureNote: captureNote);
                    else
                    {
                        if (inspector is not null && inspector[2] != "0" && capturePage is "step" or "transmit" or "rule" or "condition")
                        {
                            var action = capturePage switch { "step" => "editStep", "transmit" => "editTransmit",
                                "condition" => "editCondition", _ => "editRule" };
                            await BlockCommand(action, int.Parse(inspector[2], CultureInfo.InvariantCulture),
                                int.Parse(inspector[3], CultureInfo.InvariantCulture));
                        }
                        else
                            await ShowPage(capturePage);
                        ShowNotice(captureNote);
                    }
                }, DispatcherPriority.Background);
            }
        }
    }

    private void RestoreWindow()
    {
        if (!restoringCapture)
            return;
        restoringCapture = false;
        Show();
        Activate();
    }

    private void Render()
    {
        var header = records.First(row => row[0] == "page");
        var earlierPage = page;
        page = header[1];
        if (page == "library")
            activeTab = "connect";
        else if (page != "control")
            activeTab = "design";
        blockSection = page switch
        {
            "setup" => "flow",
            "groups" => "groups",
            "transmit" => "signals",
            "rules" => "rules",
            _ => blockSection
        };
        var editingProgram = page == "program";
        PageScroll.Visibility = editingProgram ? Visibility.Collapsed : Visibility.Visible;
        ProgramPane.Visibility = editingProgram ? Visibility.Visible : Visibility.Collapsed;
        ProgramPane.Children.Clear();
        renderedBlocks.Clear();
        actionHighlightKeys.Clear();
        runtimeTiles.Clear();
        var definition = Pages.First(item => item.Key == activeTab);
        Heading.Text = definition.Title;
        Description.Text = page switch
        {
            "transmit" => "Nhận diện rồi phát tín hiệu và kết quả cho nhóm có Receive tương ứng.",
            "condition" => "Chọn kiểu nhận diện và giá trị cần khớp. Trường tín hiệu là tùy chọn.",
            "program" => "Kéo khối vào workspace của luật. Lưu để macro chạy chuỗi này khi luật khớp.",
            _ => definition.Description
        };
        foreach (var item in navigation)
        {
            item.Value.Background = Brush(item.Key == activeTab ? "AccentSoft" : "Card");
            item.Value.Foreground = Brush(item.Key == activeTab ? "Accent" : "Ink");
        }
        ShowNotice(page is "rules" or "control" ? "" : header[2]);
        ContentPane.Children.Clear();
        inputs.Clear();
        receiveModePicker = null;
        conditionKindPicker = null;
        ruleActionPicker = null;
        setInput.Clear();
        lists.Clear();
        controls.Clear();
        inspectorHost = null;
        monitorIndicators = null;
        monitorSignalIndicators = null;
        monitorFlow = null;
        monitorRules = null;
        monitorScanStatus = null;
        monitorLogView = null;
        monitorProblemView = null;
        runChecklist = null;
        boundStatus = macroStatus = liveStatus = null;
        if (page != earlierPage)
            PageScroll.ScrollToTop();
        switch (page)
        {
            case "control":
                if (activeTab == "reports")
                {
                    RenderMatchReportSettings();
                    break;
                }
                if (activeTab == "monitor")
                {
                    RenderMonitor();
                    break;
                }
                var target = Card("Cửa sổ mục tiêu");
                target.Children.Add(ProfileToolbar());
                target.Children.Add(Table("windows", 200, "bind"));
                target.Children.Add(Buttons(("refresh", "Quét lại"), ("bind", "Khóa HWND"), ("unlock", "Bỏ khóa")));
                boundStatus = Caption();
                target.Children.Add(boundStatus);
                var session = PairedCards();
                var run = Card("Ghi thao tác", session, 0);
                var recordText = new CheckBox { Content = "Ghi cả ký tự nhập trong cửa sổ đã khóa", Margin = new Thickness(0, 4, 0, 8) };
                run.Children.Add(recordText);
                run.Children.Add(BlockButton("Ghi thao tác", () => StartRecordingAsync(recordText.IsChecked == true)));
                run.Children.Add(BlockButton("Dừng ghi · F10", StopRecordingAsync));
                run.Children.Add(TourMenuButton());
                run.Children.Add(BlockButton("Cài đặt nhanh theo từng bước", () =>
                {
                    blockSection = "flow";
                    return ShowPage("blocks");
                }));
                var visibility = Card("Hiển thị cửa sổ", session, 2);
                visibility.Children.Add(Buttons(("offscreen", "Đẩy khỏi màn hình"), ("bottom", "Đưa xuống đáy"), ("restore", "Khôi phục")));
                goto case "library";
            case "library":
                var assets = PairedCards();
                var images = Card("Ảnh trong Resources", assets, 0);
                images.Children.Add(TourMenuButton());
                images.Children.Add(Table("images", 232, fill: "file"));
                var imageField = Field("file");
                images.Children.Add(imageField);
                images.Children.Add(AssetGallery(imageField));
                images.Children.Add(Buttons(("capture", "Chụp thêm mẫu"), ("test", "Quét thử"), ("renameImage", "Đổi tên ảnh"), ("deleteImage", "Xóa ảnh")));
                GiveHelp(controls["deleteImage"], "Xóa ảnh", "Chuyển ảnh PNG và mọi biến thể của ảnh đã chọn vào Thùng rác.", "");
                var captureHint = Caption();
                captureHint.Text = "Để đổi tên, chọn ảnh hoặc vùng trong danh sách, sửa tên bên dưới rồi bấm Đổi tên.";
                captureHint.TextWrapping = TextWrapping.Wrap;
                images.Children.Add(captureHint);
                var areas = Card("Vùng đã vẽ", assets, 2);
                areas.Children.Add(Table("regions", 232, fill: "region"));
                areas.Children.Add(Field("region"));
                areas.Children.Add(Buttons(("draw", "Vẽ vùng"), ("renameRegion", "Đổi tên vùng"), ("deleteRegion", "Xóa vùng")));
                break;
            case "setup":
                RenderBlocks(withInspector: true);
                var steps = Card("Bước ngoài trận");
                steps.Children.Add(Table("steps", 298, "edit"));
                steps.Children.Add(EmptyBlocks("Ctrl+C sao chép bước đang chọn · Ctrl+V tạo bản sao"));
                steps.Children.Add(Buttons(("new", "+ Bước"), ("edit", "Sửa bước"), ("delete", "Xóa bước"), ("up", "Lên"), ("down", "Xuống")));
                break;
            case "step":
                RenderBlocks(withInspector: true);
                FormCard("Thông tin bước", "name", "stage", "group", "stepReceive", "source", "file", "region", "pattern", "wait");
                inspectorHost!.Children.Add(Buttons(("save", "Lưu bước"), ("back", "Quay lại")));
                break;
            case "groups":
                RenderBlocks(withInspector: true);
                var groups = Card("Nhóm và nhóm con");
                groups.Children.Add(Table("groups", 172, choose: true));
                var group = FormCard("Nhóm đang chỉnh sửa", "name", "parent", "roomParent", "enabled", "mode", "receive");
                group.Children.Add(TourMenuButton());
                group.Children.Add(Buttons(("new", "+ Nhóm"), ("save", "Lưu nhóm"), ("delete", "Xóa nhóm"), ("transmit", "Quản lý Transmit")));
                GiveHelp(controls["delete"], "Xóa nhóm đang chọn", "Nhóm con, luật và bước được chuyển lên một cấp. Tín hiệu của nhóm trở thành tín hiệu độc lập.", "");
                var scan = FormCard("Thiết lập quét", "interval", "tolerance", "background");
                scan.Children.Add(Buttons(("settings", "Lưu thiết lập")));
                break;
            case "transmit":
                RenderBlocks(withInspector: true);
                var transmit = Card("Tín hiệu đã tạo");
                transmit.Children.Add(Table("transmits", 178, choose: true));
                var signal = Card("Phát tín hiệu");
                signal.Children.Add(Field("name", showLabel: false));
                signal.Children.Add(EmptyBlocks("khi cửa sổ"));
                signal.Children.Add(Field("source", showLabel: false));
                signal.Children.Add(Field("value", showLabel: false));
                signal.Children.Add(EmptyBlocks("tại vùng"));
                signal.Children.Add(Field("region", showLabel: false));
                signal.Children.Add(EmptyBlocks("và phát theo cách"));
                signal.Children.Add(Field("mode", showLabel: false));
                signal.Children.Add(EmptyBlocks("giữ đến khi có tín hiệu"));
                signal.Children.Add(Field("stop", showLabel: false));
                var advanced = new Expander { Header = "Nhóm phát và dữ liệu gửi kèm" };
                var fields = new StackPanel();
                fields.Children.Add(Field("owner"));
                fields.Children.Add(Field("payload"));
                advanced.Content = fields;
                signal.Children.Add(advanced);
                signal.Children.Add(Buttons(("new", "+ Transmit"), ("save", "Lưu Transmit"), ("delete", "Xóa"), ("back", "Về nhóm")));
                break;
            case "rules":
                RenderBlocks(withInspector: true);
                var rules = Card("Luật theo thứ tự ưu tiên");
                rules.Children.Add(Table("rules", 315, "edit"));
                rules.Children.Add(Buttons(("new", "+ Luật"), ("edit", "Sửa luật"), ("delete", "Xóa luật"), ("up", "Lên"), ("down", "Xuống")));
                break;
            case "rule":
                RenderBlocks(withInspector: true);
                FormCard("Hành động của luật", "name", "group", "action", "outputSignal", "target", "after", "mode", "enabled", "once", "skill", "opening", "exclude");
                var conditions = Card("Các điều kiện");
                conditions.Children.Add(Table("conditions", 175, "editCondition"));
                conditions.Children.Add(Buttons(("newCondition", "+ Điều kiện"), ("editCondition", "Sửa"), ("deleteCondition", "Xóa")));
                inspectorHost!.Children.Add(Buttons(("save", "Lưu luật"), ("back", "Quay lại")));
                break;
            case "condition":
                RenderBlocks(withInspector: true);
                FormCard("Nhận diện", "kind", "region", "value", "negated", "gate", "enabled");
                inspectorHost!.Children.Add(Buttons(("save", "Lưu điều kiện"), ("back", "Quay lại")));
                break;
            case "blocks":
                RenderBlocks();
                break;
            case "program":
                RenderProgram();
                break;
        }
        AddInspectorTools();
    }

    private void AddInspectorTools()
    {
        var target = records.FirstOrDefault(row => row[0] == "inspector");
        if (inspectorHost is null || target is null || target[2] == "0"
            || (target[1] == "condition" && target[3] == "0"))
            return;
        var row = int.Parse(target[2], CultureInfo.InvariantCulture);
        var condition = int.Parse(target[3], CultureInfo.InvariantCulture);
        var tools = new WrapPanel();
        var picker = target[1] switch
        {
            "step" => "pickStep",
            "transmit" => "pickTransmit",
            "action" when records.Any(record => record[0] == "blockRule" && record[1] == target[2]
                && record[5] == "Bấm ô" && record[6] != "auto") => "pickRule",
            "condition" when records.Any(record => record[0] == "blockCondition" && record[1] == target[2]
                && record[2] == target[3] && !record[4].EndsWith('*') && record[8] is "1" or "2" or "3" or "4" or "5" or "10" or "11") => "pickCondition",
            _ => null
        };
        if (picker is not null)
            tools.Children.Add(TargetButton(() =>
            {
                connection?.GrantForeground();
                return Exchange(ScenarioAdapter.WorkspaceCommand(picker, row, condition).Rows, render: false, hide: true);
            }));
        var isStep = target[1] == "step";
        tools.Children.Add(BlockButton("Quét thử · chỉ xem", () => ProbeBlock(target[1], row, condition)));
        var canClick = isStep
            ? records.Any(record => record[0] == "blockStep" && record[1] == target[2] && record[8] != "1")
            : target[1] == "action" && records.Any(record => record[0] == "blockRule" && record[1] == target[2]
                && record[5] == "Bấm ô" && record[9] == "0");
        if (canClick)
            tools.Children.Add(TestClickButton(target[1], row));
        inspectorHost.Children.Insert(1, tools);
        var regionField = target[1] == "action" ? "target" : "region";
        if (inputs.TryGetValue(regionField, out var regionValue))
        {
            var preview = new StackPanel { Margin = new Thickness(0, 5, 0, 10) };
            tools.Children.Add(BlockButton("Xem vùng đã vẽ", () => PreviewInspectorRegion(regionValue(), preview)));
            inspectorHost.Children.Insert(2, preview);
        }
    }

    private async Task PreviewInspectorRegion(string name, StackPanel preview)
    {
        preview.Children.Clear();
        var caption = Caption();
        caption.TextWrapping = TextWrapping.Wrap;
        preview.Children.Add(caption);
        if (string.IsNullOrWhiteSpace(name) || name == "auto" || name.EndsWith('*'))
        {
            caption.Text = "Chọn tên một vùng cụ thể để xem ảnh hiện tại.";
            return;
        }
        if (busy || connection is not { } worker)
            return;
        busy = true;
        caption.Text = "Đang đọc vùng đã khóa…";
        try
        {
            worker.GrantForeground();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            var reply = await worker.SendAsync("TEST_BLOCK", new { kind = "region", row = 1, region = name }, timeout.Token);
            var width = reply.GetProperty("width").GetInt32();
            var height = reply.GetProperty("height").GetInt32();
            if (width is < 1 or > 440 || height is < 1 or > 250)
                throw new InvalidDataException("Kích thước ảnh xem trước không hợp lệ.");
            var pixels = Convert.FromBase64String(reply.GetProperty("pixels").GetString()!);
            if (pixels.Length != width * height * 4)
                throw new InvalidDataException("Dữ liệu ảnh xem trước không hợp lệ.");
            var bitmap = System.Windows.Media.Imaging.BitmapSource.Create(width, height, 96, 96,
                System.Windows.Media.PixelFormats.Bgr32, null, pixels, width * 4);
            bitmap.Freeze();
            caption.Text = $"{reply.GetProperty("region").GetString()} · X {reply.GetProperty("x").GetInt32()} · Y {reply.GetProperty("y").GetInt32()}"
                + $" · {reply.GetProperty("regionWidth").GetInt32()} × {reply.GetProperty("regionHeight").GetInt32()} px";
            var image = new Image { Source = bitmap, Stretch = Stretch.Uniform, MaxHeight = 250,
                HorizontalAlignment = HorizontalAlignment.Left };
            System.Windows.Automation.AutomationProperties.SetName(image, $"Ảnh vùng {name}");
            preview.Children.Add(image);
            if (!closing && preview.IsVisible)
                Activate();
        }
        catch (Exception ex) { caption.Text = ex.Message; }
        finally { busy = false; }
    }

    private StackPanel Card(string title, Panel? host = null, int column = 0)
    {
        var body = new StackPanel();
        body.Children.Add(new TextBlock { Text = title, FontSize = 17, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 12) });
        var card = new Border { Child = body, Background = Brush("Card"), BorderBrush = Brush("Border"),
            BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10), Padding = new Thickness(16), Margin = new Thickness(0, 0, 0, 14) };
        if (host is null)
            (inspectorHost ?? ContentPane).Children.Add(card);
        else
        {
            Grid.SetColumn(card, column);
            host.Children.Add(card);
        }
        return body;
    }

    private Grid PairedCards()
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        ContentPane.Children.Add(grid);
        return grid;
    }

    private StackPanel FormCard(string title, params string[] fields)
    {
        var body = Card(title);
        if (inspectorHost is not null)
        {
            foreach (var field in fields.Where(field => field != "receive"))
                body.Children.Add(Field(field));
        }
        else
        {
            var grid = new System.Windows.Controls.Primitives.UniformGrid { Columns = 2 };
            foreach (var field in fields.Where(field => field != "receive"))
                grid.Children.Add(Field(field));
            body.Children.Add(grid);
        }
        if (fields.Contains("receive"))
            body.Children.Add(Field("receive"));
        return body;
    }

    private FrameworkElement Field(string id, bool showLabel = true)
    {
        var record = records.First(row => row[0] == "field" && row[1] == id);
        var field = new StackPanel { Margin = new Thickness(0, 4, 12, 9) };
        var label = record[3];
        var value = record[4];
        System.Windows.Automation.AutomationProperties.SetName(field, label);
        var help = id switch
        {
            "receive" => Concepts[1], "payload" => Concepts[2], "gate" => Concepts[3], "stage" => Concepts[6],
            "roomParent" => new HelpNote(label, "Đặt nhóm dưới một giai đoạn trong Luồng phòng. Chọn một cấp cha cho mỗi nhóm.", "Chọn Vào phòng cho nhóm Tạo phòng."),
            "region" => new HelpNote(label, "Chỉ định vùng đã vẽ mà khối cần đọc.", "Chọn vùng phase để đọc tiêu đề pha."),
            "target" => new HelpNote(label, "Chọn một vùng đã vẽ. Với Bấm ô, auto lấy ô từ kết quả của điều kiện.", "Chọn chatbox cho hành động gửi vào chat."),
            "mode" when page == "rule" => new HelpNote(label, "OR · Ưu tiên phiếu cao nhất kiểm tra timer trước, rồi chọn ô có phiếu cao nhất hoặc ô đầu tiên khớp ảnh.", "Dùng với Bấm ô và đích auto."),
            "file" => new HelpNote(label, "Ghép khối với ảnh PNG trong Resources.", "Chọn start-game.png cho bước Start Game."),
            _ => new HelpNote(label, "Chỉnh giá trị dùng cho mục đang mở.", $"Chọn hoặc nhập {label.ToLowerInvariant()} rồi lưu mục này.")
        };
        GiveHelp(field, label, help.Use, help.Example);
        if (record[2] == "check")
        {
            var check = new CheckBox { Content = label, IsChecked = value == "1" };
            inputs[id] = () => check.IsChecked == true && field.Visibility == Visibility.Visible ? "1" : "0";
            field.Children.Add(check);
            if (id == "negated" && conditionKindPicker is { } picker)
            {
                void UpdateNot() => field.Visibility = picker.SelectedIndex == 0 ? Visibility.Visible : Visibility.Collapsed;
                picker.SelectionChanged += (_, _) => UpdateNot();
                UpdateNot();
            }
            return field;
        }
        if (showLabel)
            field.Children.Add(new TextBlock { Text = label, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 0, 0, 5) });
        var options = records.FirstOrDefault(row => row[0] == "options" && row[1] == id)?.Skip(2).ToArray() ?? [];
        switch (record[2])
        {
            case "choice":
                var choice = new ComboBox { ItemsSource = options, SelectedIndex = int.Parse(value, CultureInfo.InvariantCulture) - 1 };
                if (page == "groups" && id == "mode")
                    receiveModePicker = choice;
                if (page == "condition" && id == "kind")
                    conditionKindPicker = choice;
                if (page == "rule" && id == "action")
                    ruleActionPicker = choice;
                inputs[id] = () => (choice.SelectedIndex + 1).ToString(CultureInfo.InvariantCulture);
                field.Children.Add(choice);
                break;
            case "editable":
                var editable = new ComboBox { IsEditable = true, IsTextSearchEnabled = false, ItemsSource = options, Text = value };
                if (id is "file" or "value")
                    DecorateAssetPicker(editable);
                inputs[id] = () => editable.Text;
                setInput[id] = newValue => editable.Text = newValue;
                var editableHint = id switch
                {
                    "file" => "Ví dụ abc.png", "region" => "Chọn vùng hoặc nhập tên", "gate" or "stop" => "Tên tín hiệu • tùy chọn",
                    "stepReceive" => "Bỏ trống để bước tự nhận diện",
                    "target" => "Chọn vùng đã vẽ hoặc nhập tên",
                    "outputSignal" => "Để trống để phát theo tên luật",
                    _ => "Chọn giá trị hoặc nhập trực tiếp"
                };
                var editableFrame = WithCue(editable, editableHint, () => editable.Text, out var updateEditable);
                editable.AddHandler(TextBox.TextChangedEvent, new TextChangedEventHandler((_, _) => updateEditable()));
                editable.SelectionChanged += (_, _) => updateEditable();
                field.Children.Add(editableFrame);
                if (id is "target" or "outputSignal" && ruleActionPicker is { } actionPicker)
                {
                    void UpdateActionField()
                    {
                        var visible = id == "outputSignal" ? actionPicker.SelectedIndex == 1 : actionPicker.SelectedIndex is 0 or 2;
                        field.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
                    }
                    actionPicker.SelectionChanged += (_, _) => UpdateActionField();
                    UpdateActionField();
                }
                break;
            case "checks":
                var items = new StackPanel { Margin = new Thickness(10, 5, 8, 5) };
                var checks = records.Where(row => row[0] == "check" && row[1] == id)
                    .Select(row => new CheckBox { IsChecked = row[2] == "1", Margin = new Thickness(0, 3, 0, 3),
                        Content = new TextBlock { Text = row[3], TextWrapping = TextWrapping.Wrap } }).ToArray();
                foreach (var item in checks)
                    items.Children.Add(item);
                inputs[id] = () => string.Join(',', checks.Select((item, index) => (item, index))
                    .Where(pair => pair.item.IsChecked == true).Select(pair => pair.index + 1));
                var list = new Border { BorderBrush = Brush("Border"), BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(6), Child = new ScrollViewer { MaxHeight = 180,
                        VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = items } };
                var hint = new TextBlock { Foreground = Brush("Muted"), TextWrapping = TextWrapping.Wrap };
                field.Children.Add(hint);
                field.Children.Add(list);
                var mode = id == "receive" ? receiveModePicker : null;
                void UpdateChecks()
                {
                    hint.Text = mode?.SelectedIndex switch
                    {
                        2 => "Always Active không yêu cầu tín hiệu. Chọn OR hoặc AND để chọn tín hiệu cần nhận.",
                        3 => "None tắt nhận tín hiệu cho nhóm. Chọn OR hoặc AND để chọn tín hiệu cần nhận.",
                        _ when checks.Length == 0 => "Chưa có tín hiệu. Tạo một Transmit trong Nhóm và tín hiệu rồi quay lại đây.",
                        _ => ""
                    };
                    hint.Visibility = hint.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
                    list.Visibility = hint.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
                }
                if (mode is not null)
                    mode.SelectionChanged += (_, _) => UpdateChecks();
                UpdateChecks();
                break;
            default:
                var box = new TextBox { Text = value };
                System.Windows.Automation.AutomationProperties.SetName(box, label);
                inputs[id] = () => box.Text;
                setInput[id] = newValue => box.Text = newValue;
                var frame = WithCue(box, record[5], () => box.Text, out var update);
                box.TextChanged += (_, _) => update();
                field.Children.Add(frame);
                break;
        }
        return field;
    }

    private Grid WithCue(Control control, string hint, Func<string> text, out Action update)
    {
        var frame = new Grid();
        frame.Children.Add(control);
        var cue = new TextBlock { Text = hint, Foreground = Brush("Muted"), Margin = new Thickness(10, 0, 23, 0),
            TextWrapping = TextWrapping.NoWrap, TextTrimming = TextTrimming.CharacterEllipsis,
            VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false };
        frame.Children.Add(cue);
        update = () => cue.Visibility = text().Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        update();
        return frame;
    }

    private ListView Table(string id, double height, string? edit = null, string? fill = null, bool choose = false)
    {
        var definition = records.First(row => row[0] == "table" && row[1] == id);
        var entries = records.Where(row => row[0] == "row" && row[1] == id)
            .Select(row => new TableRow(row[2], row[3..])).ToArray();
        var list = new ListView { ItemsSource = entries, Height = height, SelectedIndex = int.Parse(definition[2]) - 1,
            DisplayMemberPath = definition[3].Length == 0 && id != "images" ? nameof(TableRow.Label) : "" };
        if (id == "images")
            list.ItemTemplate = AssetTemplate(nameof(TableRow.Key), nameof(TableRow.Label));
        if (definition[3].Length > 0)
        {
            var view = new GridView();
            for (var index = 3; index < definition.Length; index++)
            {
                var cell = new FrameworkElementFactory(typeof(TextBlock));
                cell.SetValue(TextBlock.TextWrappingProperty, TextWrapping.NoWrap);
                cell.SetValue(TextBlock.TextTrimmingProperty, TextTrimming.CharacterEllipsis);
                cell.SetBinding(TextBlock.TextProperty, new Binding($"Cells[{index - 3}]"));
                cell.SetBinding(FrameworkElement.ToolTipProperty, new Binding($"Cells[{index - 3}]"));
                view.Columns.Add(new GridViewColumn { Header = definition[index], CellTemplate = new DataTemplate { VisualTree = cell } });
            }
            list.View = view;
            double[] weights = id switch
            {
                "windows" => [.16, .44, .23, .17],
                "groups" => [.48, .36, .16],
                "transmits" => [.42, .28, .30],
                "rules" => [.31, .20, .11, .25, .13],
                "conditions" => [.33, .23, .44],
                _ => []
            };
            list.SizeChanged += (_, _) =>
            {
                var available = Math.Max(0, list.ActualWidth - 23);
                for (var index = 0; index < weights.Length; index++)
                    view.Columns[index].Width = available * weights[index];
            };
        }
        var lastClick = 0L;
        var lastIndex = -1;
        list.PreviewMouseLeftButtonDown += async (_, e) =>
        {
            var item = ItemsControl.ContainerFromElement(list, e.OriginalSource as DependencyObject) as ListViewItem;
            if (item is null)
                return;
            var index = list.ItemContainerGenerator.IndexFromContainer(item);
            var now = Environment.TickCount64;
            if (edit is not null && lastIndex == index && now - lastClick <= 250)
            {
                e.Handled = true;
                lastIndex = -1;
                await Command(edit, row: index + 1);
                return;
            }
            lastClick = now;
            lastIndex = index;
            var selected = list.SelectedIndex == index ? -1 : index;
            list.SelectedIndex = selected;
            list.Focus();
            e.Handled = true;
            if (fill is not null && setInput.TryGetValue(fill, out var setter))
                setter(selected < 0 ? "" : entries[selected].Key);
            if (choose)
                await Command("select", row: selected + 1);
        };
        list.KeyDown += async (_, e) =>
        {
            if (id == "steps" && Keyboard.Modifiers == ModifierKeys.Control && e.Key is Key.C or Key.V)
            {
                e.Handled = true;
                await Command(e.Key == Key.C ? "copy" : "paste", row: list.SelectedIndex + 1);
                if (lists.TryGetValue("steps", out var refreshedList))
                {
                    if (refreshedList.SelectedItem is { } selected)
                        refreshedList.ScrollIntoView(selected);
                    refreshedList.Focus();
                }
                return;
            }
            if (e.Key != Key.Enter || list.SelectedIndex < 0)
                return;
            e.Handled = true;
            if (choose)
                await Command("select", row: list.SelectedIndex + 1);
            else if (edit is not null)
                await Command(edit, row: list.SelectedIndex + 1);
            else if (fill is not null)
                setInput[fill](entries[list.SelectedIndex].Key);
        };
        lists[id] = list;
        return list;
    }

    private WrapPanel Buttons(params (string Action, string Label)[] actions)
    {
        var panel = new WrapPanel { Margin = new Thickness(0, 10, 0, 0) };
        foreach (var (action, label) in actions)
        {
            var button = new Button { Content = label, Margin = new Thickness(0, 0, 8, 6) };
            if (action is "new" or "start" or "save" or "newCondition" or "capture")
                button.Style = (Style)FindResource("PrimaryButton");
            if (action.StartsWith("delete", StringComparison.Ordinal))
                button.Foreground = Brush("Danger");
            button.Click += async (_, _) =>
            {
                if (action == "start")
                    await StartMonitoredRun();
                else if (action == "stop")
                    await StopMonitoredRun();
                else
                    await Command(action, ButtonList(action), hide: action is "capture" or "draw" or "test");
            };
            controls[action] = button;
            panel.Children.Add(button);
        }
        return panel;
    }

    private string? ButtonList(string action) => (page, action) switch
    {
        ("control", "bind") => "windows",
        ("library" or "control", "deleteImage" or "renameImage") => "images",
        ("library" or "control", "deleteRegion" or "renameRegion") => "regions",
        ("setup", "edit" or "delete" or "up" or "down") => "steps",
        ("rules", "edit" or "delete" or "up" or "down") => "rules",
        ("rule", "editCondition" or "deleteCondition") => "conditions",
        _ => null
    };

    private TextBlock Caption() => new() { Foreground = Brush("Muted"), Margin = new Thickness(0, 6, 0, 0) };
    private Brush Brush(string name) => (Brush)FindResource(name);

    private void ShowNotice(string text, bool error = false)
    {
        Notice.Text = text;
        Notice.Foreground = Brush(error ? "Danger" : "Ink");
        NoticePanel.Visibility = string.IsNullOrWhiteSpace(text) ? Visibility.Collapsed : Visibility.Visible;
        if (error && activeTab == "monitor")
            AppendMonitorProblem(text);
    }
}

using System.Globalization;
using System.IO;
using System.Windows;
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
    private PipeServerManager? connection;
    private List<string[]> records = [];
    private string page = "control";
    private bool busy;
    private bool restoringCapture;
    private Action<int, int>? pointPicked;
    private bool running;
    private bool closing;
    private TextBlock? boundStatus;
    private TextBlock? macroStatus;
    private TextBlock? liveStatus;

    private static readonly (string Key, string Title, string Description)[] Pages =
    [
        ("control", "Điều khiển", "Chọn cửa sổ Wolvesville, kiểm tra khóa HWND và điều khiển phiên chạy."),
        ("library", "Vùng và ảnh", "Vẽ vùng nhận diện, quản lý ảnh mẫu và quét thử trên cửa sổ đã khóa."),
        ("setup", "Set up", "Sắp xếp các bước vào phòng, bắt đầu trận và quay lại phòng."),
        ("groups", "Quản lý nhóm", "Tổ chức nhóm cha–con và định tuyến tín hiệu Transmit / Receive."),
        ("rules", "Điều kiện", "Xếp ưu tiên luật, ghép điều kiện và chọn hành động."),
        ("blocks", "Khối macro", "Xem và chỉnh sửa luồng macro bằng các khối liên kết với cấu hình hiện có.")
    ];

    public MainWindow()
    {
        InitializeComponent();
        InstallStudioHelp();
        var settingsPath = FindStudioSettings();
        if (settingsPath is not null)
            RestoreStudioSettings(settingsPath);
        foreach (var item in Pages)
        {
            var button = new Button { Content = item.Title, Style = (Style)FindResource("NavButton") };
            button.Click += async (_, _) => await ShowPage(item.Key);
            navigation.Add(item.Key, button);
            Navigation.Children.Add(button);
        }
        Loaded += async (_, _) =>
        {
            try
            {
                connection = await PipeServerManager.StartAsync();
                connection.EventReceived += message =>
                {
                    if (message.GetProperty("type").GetString() is "EVENT_RECORD_FRAME" or "EVENT_RECORD_STOPPED")
                    {
                        Dispatcher.BeginInvoke(async () => await HandleRecordingEvent(message));
                        return;
                    }
                    var update = ScenarioAdapter.DecodeEvent(message);
                    Dispatcher.BeginInvoke(() => ApplyWorkspaceEvent(update));
                };
                connection.Disconnected += () => Dispatcher.BeginInvoke(() =>
                {
                    RestoreAfterRecording();
                    ClearWorkspaceFeedback();
                });
                if (closing)
                {
                    connection.Dispose();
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
            if (!recording && !reviewingRecording && (running || restoringCapture || page == "control"))
                await Exchange([["state"]], render: false);
        };
        Closed += (_, _) =>
        {
            closing = true;
            heartbeat.Stop();
            connection?.Dispose();
            if (settingsPath is not null)
                SaveStudioSettings(settingsPath);
        };
    }

    private static string? FindStudioSettings()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !File.Exists(Path.Combine(directory.FullName, "wolvesville-studio-engine.ahk")))
            directory = directory.Parent;
        return directory is null ? null : Path.Combine(directory.FullName, "StudioSettings.ini");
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

    private Task ShowPage(string name) => Exchange([["view", name]]);

    private Task Exchange(ScenarioAdapter.Request request) => Exchange(request.Rows, program: request.Program);

    private Task Command(string action, string? list = null, int? row = null, bool hide = false)
    {
        var index = row ?? (list is not null ? lists[list].SelectedIndex + 1 : 0);
        List<string[]> request = [["do", page, action, index.ToString(CultureInfo.InvariantCulture)]];
        request.AddRange(inputs.Select(pair => new[] { pair.Key, pair.Value() }));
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
            var response = await connection.RequestAsync(new ScenarioAdapter.Request(request, program));
            if (closing)
                return;
            if (render)
            {
                records = response;
                Render();
            }
            var state = response.FirstOrDefault(row => row[0] == "state");
            if (state is not null)
                UpdateState(state);
        }
        catch (Exception ex)
        {
            if (closing)
                return;
            ShowNotice(ex.Message, error: true);
            if (ex is System.IO.IOException or OperationCanceledException)
            {
                Connection.Text = "Mất kết nối";
                heartbeat.Stop();
            }
            RestoreWindow();
        }
        finally
        {
            ContentPane.IsEnabled = true;
            ProgramPane.IsEnabled = true;
            busy = false;
        }
    }

    private void UpdateState(string[] state)
    {
        running = state[1] != "idle";
        var capturing = state[2] == "1";
        Connection.Text = capturing ? "Đang chọn vùng" : state[1] switch
        {
            "running" => "Đang chạy", "paused" => "Tạm ngưng", _ => "Đã kết nối AHK"
        };
        foreach (var item in navigation)
            item.Value.IsEnabled = item.Key == "control" || (!capturing && (item.Key == "blocks" || !running));
        StatusLine.Text = page == "control" ? state[6] : "";
        if (boundStatus is not null)
            boundStatus.Text = state[5];
        if (macroStatus is not null)
            macroStatus.Text = state[3];
        if (liveStatus is not null)
            liveStatus.Text = state[4];
        foreach (var (key, index) in new[] { ("start", 7), ("pause", 8), ("stop", 9), ("bind", 10), ("unlock", 11),
            ("offscreen", 12), ("bottom", 12), ("restore", 13) })
            if (controls.TryGetValue(key, out var button))
                button.IsEnabled = state[index] == "1";
        if (controls.TryGetValue("pause", out var pause))
            pause.Content = state[1] == "paused" ? "Tiếp tục" : "Tạm ngưng";
        if (restoringCapture && !capturing)
        {
            ShowNotice(state[14]);
            RestoreWindow();
            var picked = pointPicked;
            pointPicked = null;
            if (picked is not null && state.Length > 15)
            {
                var point = state[15].Split(',');
                if (point.Length == 2 && int.TryParse(point[0], CultureInfo.InvariantCulture, out var x)
                    && int.TryParse(point[1], CultureInfo.InvariantCulture, out var y))
                    picked(x, y);
            }
            if (page is "library" or "blocks")
            {
                var capturePage = page;
                var captureNote = state[14];
                _ = Dispatcher.InvokeAsync(async () =>
                {
                    await ShowPage(capturePage);
                    ShowNotice(captureNote);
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
        var editingProgram = page == "program";
        ShellNavWidth.Width = new GridLength(editingProgram ? 0 : 210);
        ShellNavigation.Visibility = editingProgram ? Visibility.Collapsed : Visibility.Visible;
        PageScroll.Visibility = editingProgram ? Visibility.Collapsed : Visibility.Visible;
        ProgramPane.Visibility = editingProgram ? Visibility.Visible : Visibility.Collapsed;
        ProgramPane.Children.Clear();
        renderedBlocks.Clear();
        actionHighlightKeys.Clear();
        runtimeTiles.Clear();
        var activePage = page switch { "step" => "setup", "transmit" => "groups", "rule" or "condition" => "rules",
            "program" => "blocks", _ => page };
        var definition = Pages.First(item => item.Key == activePage);
        Heading.Text = page switch { "step" => "Chỉnh sửa bước", "transmit" => "Transmit", "rule" => "Chỉnh sửa luật",
            "condition" => "Điều kiện của luật", "program" => "Ghép khối", _ => definition.Title };
        Description.Text = page switch
        {
            "transmit" => "Nhận diện rồi phát tín hiệu và kết quả cho nhóm có Receive tương ứng.",
            "condition" => "Chọn kiểu nhận diện và giá trị cần khớp. Trường tín hiệu là tùy chọn.",
            "program" => "Kéo khối vào workspace của luật. Lưu để macro chạy chuỗi này khi luật khớp.",
            _ => definition.Description
        };
        foreach (var item in navigation)
        {
            item.Value.Background = Brush(item.Key == activePage ? "AccentSoft" : "Card");
            item.Value.Foreground = Brush(item.Key == activePage ? "Accent" : "Ink");
        }
        ShowNotice(page == "rules" ? "" : header[2]);
        ContentPane.Children.Clear();
        inputs.Clear();
        setInput.Clear();
        lists.Clear();
        controls.Clear();
        boundStatus = macroStatus = liveStatus = null;
        if (page != earlierPage)
            PageScroll.ScrollToTop();
        switch (page)
        {
            case "control":
                var target = Card("Cửa sổ mục tiêu");
                target.Children.Add(Table("windows", 200, "bind"));
                target.Children.Add(Buttons(("refresh", "Quét lại"), ("bind", "Khóa HWND"), ("unlock", "Bỏ khóa")));
                boundStatus = Caption();
                target.Children.Add(boundStatus);
                var session = PairedCards();
                var run = Card("Phiên chạy", session, 0);
                run.Children.Add(Buttons(("start", "Bắt đầu"), ("pause", "Tạm ngưng"), ("stop", "Kết thúc")));
                run.Children.Add(BlockButton("Ghi thao tác", StartRecordingAsync));
                run.Children.Add(BlockButton("Dừng ghi · F10", StopRecordingAsync));
                run.Children.Add(TourMenuButton());
                run.Children.Add(BlockButton("Cài đặt nhanh theo từng bước", () =>
                {
                    blockSection = "flow";
                    return ShowPage("blocks");
                }));
                macroStatus = Caption();
                liveStatus = Caption();
                run.Children.Add(macroStatus);
                run.Children.Add(liveStatus);
                var visibility = Card("Hiển thị cửa sổ", session, 2);
                visibility.Children.Add(Buttons(("offscreen", "Đẩy khỏi màn hình"), ("bottom", "Đưa xuống đáy"), ("restore", "Khôi phục")));
                break;
            case "library":
                var assets = PairedCards();
                var images = Card("Ảnh trong Resources", assets, 0);
                images.Children.Add(TourMenuButton());
                images.Children.Add(Table("images", 232, fill: "file"));
                images.Children.Add(Field("file"));
                images.Children.Add(Buttons(("capture", "Chụp thêm mẫu"), ("test", "Quét thử"), ("deleteImage", "Xóa mẫu mới nhất")));
                var captureHint = Caption();
                captureHint.Text = "Giữ cùng tên ảnh để chụp thêm biến thể. Quét thử báo mẫu khớp.";
                captureHint.TextWrapping = TextWrapping.Wrap;
                images.Children.Add(captureHint);
                var areas = Card("Vùng đã vẽ", assets, 2);
                areas.Children.Add(Table("regions", 232, fill: "region"));
                areas.Children.Add(Field("region"));
                areas.Children.Add(Buttons(("draw", "Vẽ vùng"), ("deleteRegion", "Xóa vùng")));
                break;
            case "setup":
                var steps = Card("Bước ngoài trận");
                steps.Children.Add(Table("steps", 298, "edit"));
                steps.Children.Add(Buttons(("new", "+ Bước"), ("edit", "Sửa bước"), ("delete", "Xóa bước"), ("up", "Lên"), ("down", "Xuống")));
                break;
            case "step":
                FormCard("Thông tin bước", "name", "stage", "group", "source", "file", "region", "pattern", "wait");
                ContentPane.Children.Add(Buttons(("save", "Lưu bước"), ("back", "Quay lại")));
                break;
            case "groups":
                var groups = Card("Nhóm và nhóm con");
                groups.Children.Add(Table("groups", 172, choose: true));
                var group = FormCard("Nhóm đang chỉnh sửa", "name", "parent", "enabled", "mode", "receive");
                group.Children.Add(TourMenuButton());
                group.Children.Add(Buttons(("new", "+ Nhóm"), ("save", "Lưu nhóm"), ("delete", "Xóa nhóm"), ("transmit", "Quản lý Transmit")));
                var scan = FormCard("Thiết lập quét", "interval", "tolerance", "background");
                scan.Children.Add(Buttons(("settings", "Lưu thiết lập")));
                break;
            case "transmit":
                var transmit = Card("Tín hiệu đã tạo");
                transmit.Children.Add(Table("transmits", 178, choose: true));
                var signal = FormCard("Nguồn tín hiệu", "name", "owner", "source", "region", "value", "mode", "stop", "payload");
                signal.Children.Add(Buttons(("new", "+ Transmit"), ("save", "Lưu Transmit"), ("delete", "Xóa"), ("back", "Về nhóm")));
                break;
            case "rules":
                var rules = Card("Luật theo thứ tự ưu tiên");
                rules.Children.Add(Table("rules", 315, "edit"));
                rules.Children.Add(Buttons(("new", "+ Luật"), ("edit", "Sửa luật"), ("delete", "Xóa luật"), ("up", "Lên"), ("down", "Xuống")));
                break;
            case "rule":
                FormCard("Hành động của luật", "name", "group", "action", "target", "after", "mode", "enabled", "once", "skill", "opening", "exclude");
                var conditions = Card("Các điều kiện");
                conditions.Children.Add(Table("conditions", 175, "editCondition"));
                conditions.Children.Add(Buttons(("newCondition", "+ Điều kiện"), ("editCondition", "Sửa"), ("deleteCondition", "Xóa")));
                ContentPane.Children.Add(Buttons(("save", "Lưu luật"), ("back", "Quay lại")));
                break;
            case "condition":
                FormCard("Nhận diện", "kind", "region", "value", "gate", "enabled");
                ContentPane.Children.Add(Buttons(("save", "Lưu điều kiện"), ("back", "Quay lại")));
                break;
            case "blocks":
                RenderBlocks();
                break;
            case "program":
                RenderProgram();
                break;
        }
    }

    private StackPanel Card(string title, Grid? host = null, int column = 0)
    {
        var body = new StackPanel();
        body.Children.Add(new TextBlock { Text = title, FontSize = 17, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 12) });
        var card = new Border { Child = body, Background = Brush("Card"), BorderBrush = Brush("Border"),
            BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10), Padding = new Thickness(16), Margin = new Thickness(0, 0, 0, 14) };
        if (host is null)
            ContentPane.Children.Add(card);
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
        var grid = new System.Windows.Controls.Primitives.UniformGrid { Columns = 2 };
        foreach (var field in fields.Where(field => field != "receive"))
            grid.Children.Add(Field(field));
        body.Children.Add(grid);
        if (fields.Contains("receive"))
            body.Children.Add(Field("receive"));
        return body;
    }

    private FrameworkElement Field(string id)
    {
        var record = records.First(row => row[0] == "field" && row[1] == id);
        var field = new StackPanel { Margin = new Thickness(0, 4, 12, 9) };
        var label = record[3];
        var value = record[4];
        System.Windows.Automation.AutomationProperties.SetName(field, label);
        var help = id switch
        {
            "receive" => Concepts[1], "payload" => Concepts[2], "gate" => Concepts[3], "stage" => Concepts[6],
            "region" => new HelpNote(label, "Chỉ định vùng đã vẽ mà khối cần đọc.", "Chọn vùng phase để đọc tiêu đề pha."),
            "file" => new HelpNote(label, "Ghép khối với ảnh PNG trong Resources.", "Chọn start-game.png cho bước Start Game."),
            _ => new HelpNote(label, "Chỉnh giá trị dùng cho mục đang mở.", $"Chọn hoặc nhập {label.ToLowerInvariant()} rồi lưu mục này.")
        };
        GiveHelp(field, label, help.Use, help.Example);
        if (record[2] == "check")
        {
            var check = new CheckBox { Content = label, IsChecked = value == "1" };
            inputs[id] = () => check.IsChecked == true ? "1" : "0";
            field.Children.Add(check);
            return field;
        }
        field.Children.Add(new TextBlock { Text = label, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 5) });
        var options = records.FirstOrDefault(row => row[0] == "options" && row[1] == id)?.Skip(2).ToArray() ?? [];
        switch (record[2])
        {
            case "choice":
                var choice = new ComboBox { ItemsSource = options, SelectedIndex = int.Parse(value, CultureInfo.InvariantCulture) - 1 };
                inputs[id] = () => (choice.SelectedIndex + 1).ToString(CultureInfo.InvariantCulture);
                field.Children.Add(choice);
                break;
            case "editable":
                var editable = new ComboBox { IsEditable = true, IsTextSearchEnabled = false, ItemsSource = options, Text = value };
                inputs[id] = () => editable.Text;
                setInput[id] = newValue => editable.Text = newValue;
                var editableHint = id switch
                {
                    "file" => "Ví dụ abc.png", "region" => "Chọn vùng hoặc nhập tên", "gate" or "stop" => "Tên tín hiệu • tùy chọn",
                    _ => "Chọn giá trị hoặc nhập trực tiếp"
                };
                var editableFrame = WithCue(editable, editableHint, () => editable.Text, out var updateEditable);
                editable.AddHandler(TextBox.TextChangedEvent, new TextChangedEventHandler((_, _) => updateEditable()));
                editable.SelectionChanged += (_, _) => updateEditable();
                field.Children.Add(editableFrame);
                break;
            case "checks":
                var items = new StackPanel { Margin = new Thickness(10, 5, 8, 5) };
                var checks = records.Where(row => row[0] == "check" && row[1] == id)
                    .Select(row => new CheckBox { IsChecked = row[2] == "1", Content = row[3] }).ToArray();
                foreach (var item in checks)
                    items.Children.Add(item);
                inputs[id] = () => string.Join(',', checks.Select((item, index) => (item, index))
                    .Where(pair => pair.item.IsChecked == true).Select(pair => pair.index + 1));
                field.Children.Add(new Border { BorderBrush = Brush("Border"), BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(6), Child = new ScrollViewer { MaxHeight = 150,
                        VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = items } });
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
            DisplayMemberPath = definition[3].Length == 0 ? nameof(TableRow.Label) : "" };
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
            button.Click += async (_, _) => await Command(action, ButtonList(action), hide: action is "capture" or "draw" or "test");
            controls[action] = button;
            panel.Children.Add(button);
        }
        return panel;
    }

    private string? ButtonList(string action) => (page, action) switch
    {
        ("control", "bind") => "windows",
        ("library", "deleteImage") => "images",
        ("library", "deleteRegion") => "regions",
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
    }
}

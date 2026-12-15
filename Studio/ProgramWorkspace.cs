using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private const string ProgramDragFormat = "WolvesvilleStudio.ProgramBlock";
    private sealed record ProgramTemplate(string Kind, string Title, string Category, BlockColor Color, string A = "", string B = "", string C = "");
    private sealed class ProgramNode(string kind, string a = "", string b = "", string c = "")
    {
        public string Id { get; init; } = $"block-{Guid.NewGuid():N}";
        public string Kind { get; } = kind;
        public string[] Values { get; } = [a, b, c];
        public List<ProgramNode> Children { get; } = [];
        public List<ProgramNode> Otherwise { get; } = [];
        public Point? Position { get; set; }
    }
    private sealed record ProgramDrag(ProgramNode Node, List<ProgramNode>? Parent, Expression? Expression = null);
    private sealed record ProgramStack(Point Position, List<ProgramNode> Nodes);
    private sealed record ProgramTarget(string Number, string Name);
    private ProgramDrag? programDrag;
    private string? programCategory;
    private static readonly BlockColor Basic = MakeColor(0x155D9D, 0xE8F4FF, 0x1E88E5);
    private static readonly BlockColor Schedule = MakeColor(0x08678C, 0xE4F7FF, 0x03A9F4);
    private static readonly BlockColor LoopColor = MakeColor(0x27682B, 0xEAF8EA, 0x4CAF50);
    private static readonly BlockColor Logic = MakeColor(0x155D9E, 0xE7F3FF, 0x2196F3);
    private static readonly BlockColor Variables = MakeColor(0x864D05, 0xFFF3DF, 0xFF9800);
    private static readonly BlockColor Advanced = MakeColor(0x51318E, 0xF3ECFD, 0x5E35B1);
    private static readonly (string Name, string Icon, BlockColor Color)[] Categories =
    [
        ("CƠ BẢN", "◈", Basic), ("SỰ KIỆN / TÍN HIỆU", "◷", Schedule), ("VÒNG LẶP", "↻", LoopColor),
        ("LOGIC", "◇", Logic), ("BIẾN / BIỂU THỨC", "▣", Variables), ("HÀNH ĐỘNG", "✦", Advanced)
    ];

    private static readonly ProgramTemplate[] ProgramTemplates =
    [
        new("forever", "lặp lại mãi", "CƠ BẢN", Basic),
        new("every", "sau mỗi … giây thực hiện", "CƠ BẢN", Basic, "1"),
        new("waitSeconds", "tạm dừng … giây", "CƠ BẢN", Basic, "1"),
        new("untilExpr", "chờ cho đến khi", "CƠ BẢN", Basic, "@b1:0"),
        new("expr:e", "thời gian chạy (milli giây)", "CƠ BẢN", Basic),
        new("when", "mỗi khi", "SỰ KIỆN / TÍN HIỆU", Schedule, "@b1:0"),
        new("emit", "gửi ra thông điệp", "SỰ KIỆN / TÍN HIỆU", Schedule),
        new("onSignal", "khi nhận thông điệp", "SỰ KIỆN / TÍN HIỆU", Schedule),
        new("expr:s", "tín hiệu đang có", "SỰ KIỆN / TÍN HIỆU", Schedule),
        new("repeat", "lặp lại … lần", "VÒNG LẶP", LoopColor, "10"),
        new("while", "lặp lại trong khi / cho đến khi", "VÒNG LẶP", LoopColor, "@b1:0", "while"),
        new("count", "đếm theo biến", "VÒNG LẶP", LoopColor, "i", "1", "@r0:n2:10n1:1"),
        new("each", "với mỗi thành phần", "VÒNG LẶP", LoopColor, "i", "@l5:1,2,3"),
        new("break", "thoát vòng lặp", "VÒNG LẶP", LoopColor),
        new("ifExpr", "nếu", "LOGIC", Logic, "@b1:1"),
        new("ifElse", "nếu / nếu không", "LOGIC", Logic, "@b1:1"),
        new("ifNumber", "nếu số … = 0", "LOGIC", Logic, "@c1:=n1:0n1:0"),
        new("ifText", "nếu chữ … = « »", "LOGIC", Logic, "@c1:=t0:t0:"),
        new("expr:c", "so sánh … = …", "LOGIC", Logic, "@c1:=n1:0n1:0"),
        new("expr:j", "… và / hoặc …", "LOGIC", Logic, "@j3:andb1:1b1:0"),
        new("expr:!", "không …", "LOGIC", Logic, "@!0:b1:0"),
        new("expr:b", "đúng / sai", "LOGIC", Logic, "@b1:1"),
        new("set", "cho biến … bằng …", "BIẾN / BIỂU THỨC", Variables, "dem", "0"),
        new("add", "cộng vào biến …", "BIẾN / BIỂU THỨC", Variables, "dem", "1"),
        new("expr:v", "giá trị biến", "BIẾN / BIỂU THỨC", Variables),
        new("action", "Click / Swipe", "HÀNH ĐỘNG", Advanced),
        new("typeText", "Nhập dữ liệu", "HÀNH ĐỘNG", Advanced, "@t0:"),
        new("key", "Bấm phím", "HÀNH ĐỘNG", Advanced, "M"),
        new("wolfChat", "Gửi số ô Sói", "HÀNH ĐỘNG", Advanced, "chat-input", "couple.png", "ingame-role.png"),
        new("expr:p", "tọa độ X, Y", "HÀNH ĐỘNG", Advanced, "@p0:n1:0n1:0"),
        new("log", "hiện trạng thái", "HÀNH ĐỘNG", Advanced, "Giá trị: $dem"),
        new("stop", "kết thúc chuỗi", "HÀNH ĐỘNG", Advanced),
        new("expr:n", "số nguyên", "BIẾN / BIỂU THỨC", Variables, "0"),
        new("expr:t", "văn bản", "BIẾN / BIỂU THỨC", Variables),
        new("expr:l", "danh sách", "BIẾN / BIỂU THỨC", Variables, "1,2,3"),
        new("wait", "tạm dừng (ms)", "", Basic),
        new("waitSignal", "chờ tín hiệu", "", Schedule),
        new("ifSignal", "nếu có tín hiệu", "", Logic),
        new("ifCompare", "nếu so sánh số", "", Logic)
    ];

    private void RenderProgram()
    {
        var program = records.First(row => row[0] == "program");
        var availableSignals = records.First(row => row[0] == "signals").Skip(1).ToArray();
        var regionNames = records.FirstOrDefault(row => row[0] == "programRegions")?.Skip(1).ToArray() ?? [];
        var tree = new List<ProgramNode>();
        var parents = new List<ProgramNode>();
        var keys = new Dictionary<ProgramNode, string>();
        foreach (var row in records.Where(row => row[0] == "instruction"))
        {
            var depth = int.Parse(row[1], CultureInfo.InvariantCulture);
            if (depth < 0 || depth > parents.Count)
                throw new InvalidOperationException("Cấu trúc khối trong cấu hình không hợp lệ.");
            var node = row.Length > 9 ? new ProgramNode(row[3], row[4], row[5], row[6]) { Id = row[9] }
                : new ProgramNode(row[3], row[4], row[5], row[6]);
            if (program.Length > 4)
                keys[node] = $"{program[4]}/{node.Id}";
            if (depth == 0 && row.Length > 8 && int.TryParse(row[7], out var x) && int.TryParse(row[8], out var y))
                node.Position = new Point(x, y);
            var owner = depth == 0 ? tree : row[2] == "1" ? parents[depth - 1].Otherwise : parents[depth - 1].Children;
            owner.Add(node);
            parents.RemoveRange(depth, parents.Count - depth);
            parents.Add(node);
        }
        var stacks = new List<ProgramStack>();
        foreach (var node in tree)
        {
            if (node.Position is not null || stacks.Count == 0)
                stacks.Add(new ProgramStack(node.Position ?? new Point(18, 16), []));
            stacks[^1].Nodes.Add(node);
        }
        var variables = new SortedSet<string>(StringComparer.OrdinalIgnoreCase) { "dem", "i" };
        CollectVariables(tree);
        var signals = availableSignals.Length > 0 ? availableSignals : ["1"];

        void CollectVariables(IEnumerable<ProgramNode> nodes)
        {
            foreach (var node in nodes)
            {
                if ((node.Kind is "set" or "add" or "each" or "count") && node.Values[0].Length > 0)
                    variables.Add(node.Values[0]);
                foreach (var value in node.Values.Where(value => value.StartsWith('@') || value.StartsWith('$')))
                {
                    try { CollectExpressionVariables(Expression.Decode(value)); }
                    catch (InvalidOperationException) { }
                }
                CollectVariables(node.Children);
                CollectVariables(node.Otherwise);
            }
        }

        void CollectExpressionVariables(Expression expression)
        {
            if (expression.Kind == 'v' && expression.Value.Length > 0)
                variables.Add(expression.Value);
            foreach (var operand in expression.Operands)
                CollectExpressionVariables(operand);
        }

        var draft = program[1].Length == 0;
        var choices = records.Where(row => row[0] == "programTarget").Select(row => new ProgramTarget(row[1], row[2])).ToArray();
        var destination = new ComboBox { ItemsSource = choices, DisplayMemberPath = nameof(ProgramTarget.Name),
            MinWidth = 185, MaxWidth = 320, Margin = new Thickness(0, 0, 8, 8) };
        AutomationProperties.SetName(destination, "Gắn vào luật");
        var save = BlockButton(running && !draft ? "Lưu bản nháp" : "Lưu khối", Save);
        save.Style = (Style)FindResource("PrimaryButton");
        save.Margin = new Thickness(0, 0, 8, 8);
        var bar = new WrapPanel();
        var back = BlockButton("Về Khối macro", () => Command("back"));
        back.Margin = new Thickness(0, 0, 8, 8);
        bar.Children.Add(back);
        if (draft && choices.Length > 0)
        {
            bar.Children.Add(new TextBlock { Text = "Gắn vào luật", VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 8, 8) });
            bar.Children.Add(destination);
        }
        bar.Children.Add(save);
        var json = new TextBox
        {
            FontFamily = new FontFamily("Consolas"), AcceptsReturn = true, AcceptsTab = true,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            Visibility = Visibility.Collapsed
        };
        var jsonButton = new Button { Content = "Program editor · JSON" };
        var sync = new Button { Content = "Sync → Khối" };
        var cancelJson = new Button { Content = "Bỏ chỉnh JSON", Visibility = Visibility.Collapsed };
        sync.Visibility = Visibility.Collapsed;
        bar.Children.Add(jsonButton);
        bar.Children.Add(sync);
        bar.Children.Add(cancelJson);
        bar.Children.Add(TourMenuButton());
        if (draft && choices.Length == 0)
            bar.Children.Add(new TextBlock { Text = "Tạo luật mới trong Khối macro để gắn chuỗi này.",
                Foreground = Brush("Muted"), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 0, 8) });

        ProgramPane.RowDefinitions.Clear();
        ProgramPane.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        ProgramPane.RowDefinitions.Add(new RowDefinition());
        ProgramPane.Children.Add(bar);
        var workspace = new Grid { Margin = new Thickness(0, 4, 0, 0) };
        workspace.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(215) });
        workspace.ColumnDefinitions.Add(new ColumnDefinition());
        workspace.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(225) });
        Grid.SetRow(workspace, 1);
        ProgramPane.Children.Add(workspace);
        Grid.SetRow(json, 1);
        ProgramPane.Children.Add(json);

        var library = new DockPanel { Margin = new Thickness(0, 0, 10, 0) };
        var categories = new StackPanel();
        workspace.Children.Add(new Border { Child = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = library
        } });
        DockPanel.SetDock(categories, Dock.Top);
        library.Children.Add(categories);
        categories.Children.Add(new TextBlock { Text = "Danh mục khối", FontWeight = FontWeights.SemiBold,
            Margin = new Thickness(0, 2, 0, 10) });
        var categoryButtons = new List<(string Name, BlockColor Color, Button Button)>();
        var palette = new StackPanel { Margin = new Thickness(11, 11, 11, 11) };
        var flyout = new Border { Background = new SolidColorBrush(Color.FromArgb(231, 227, 242, 253)), BorderBrush = Brush("Border"), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10), Margin = new Thickness(0, 8, 0, 0), Child = palette };
        library.Children.Add(flyout);

        var surface = new Grid { Background = Brushes.White };
        surface.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        surface.RowDefinitions.Add(new RowDefinition());
        var title = new TextBlock
        {
            Text = draft ? "Workspace mới"
                : program.Length > 3 && program[3].Length > 0 ? $"{program[3]}  /  {program[1]}" : program[1],
            FontSize = 17, FontWeight = FontWeights.SemiBold, Margin = new Thickness(15, 13, 14, 8)
        };
        surface.Children.Add(title);
        if (!draft)
            title.ToolTip = $"Hành động cấu hình: {program[2]}";
        var canvas = new Grid { Background = Brushes.Transparent };
        Grid.SetRow(canvas, 1);
        surface.Children.Add(canvas);
        var content = new Canvas { Background = Brushes.Transparent };
        var canvasScroll = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto };
        canvas.Children.Add(canvasScroll);
        var empty = new TextBlock { Text = "Kéo khối từ danh mục vào workspace", Foreground = Brush("Muted"),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, TextAlignment = TextAlignment.Center,
            Margin = new Thickness(14), IsHitTestVisible = false };
        canvas.Children.Add(empty);
        var frame = new Border { Background = Brushes.White, BorderBrush = Brush("Border"), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10), Child = surface, ClipToBounds = true };
        Grid.SetColumn(frame, 1);
        workspace.Children.Add(frame);
        var properties = new StackPanel { Margin = new Thickness(8, 0, 0, 0) };
        var propertiesScroll = new ScrollViewer { Content = properties, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetColumn(propertiesScroll, 2);
        workspace.Children.Add(propertiesScroll);
        ProgramNode? inspectedNode = null;
        WrapPanel? inspectedValues = null;
        StackPanel? inspectedCard = null;
        void ResetInspector()
        {
            properties.Children.Clear();
            properties.Children.Add(new TextBlock { Text = "Thuộc tính nhanh", FontWeight = FontWeights.Bold,
                Margin = new Thickness(4, 0, 0, 9) });
            inspectedValues = null;
            inspectedCard = null;
        }
        var example = new Button { Content = "Mẫu minh họa", Margin = new Thickness(0, 0, 8, 8) };
        bar.Children.Insert(bar.Children.IndexOf(save) + 1, example);
        example.Click += (_, _) =>
        {
            var first = new ProgramNode("repeat", "10");
            first.Children.Add(new ProgramNode("add", "dem", "1"));
            first.Children.Add(new ProgramNode("waitSeconds", "1"));
            stacks.Add(new ProgramStack(new Point(24, 28), [new ProgramNode("set", "dem", "0"), first]));
            var condition = new Expression('c', ">=", new Expression('v', "dem"), new Expression('n', "10"));
            var second = new ProgramNode("ifElse", condition.Encode());
            second.Children.Add(new ProgramNode("log", "Đã hoàn thành: $dem"));
            second.Otherwise.Add(new ProgramNode("log", "Đang đếm: $dem"));
            var periodic = new ProgramNode("every", "1");
            periodic.Children.Add(second);
            stacks.Add(new ProgramStack(new Point(478, 46), [periodic]));
            Draw();
        };
        jsonButton.Click += async (_, _) => await ToggleJson();
        sync.Click += async (_, _) => await SyncJson();
        cancelJson.Click += (_, _) => ShowCanvas();
        destination.SelectionChanged += (_, _) => UpdateSave();
        canvasScroll.SizeChanged += (_, _) => Draw();
        canvas.AllowDrop = true;
        canvas.DragOver += (_, e) =>
        {
            e.Effects = programDrag is { Expression: null } && e.Data.GetDataPresent(ProgramDragFormat, false)
                ? DragDropEffects.Move : DragDropEffects.None;
            e.Handled = true;
        };
        canvas.Drop += (_, e) =>
        {
            e.Handled = true;
            if (programDrag is not { Expression: null } drag || !e.Data.GetDataPresent(ProgramDragFormat, false))
                return;
            var point = e.GetPosition(content);
            var x = Math.Clamp(Math.Round(point.X - 14), 0, 12000);
            var y = Math.Clamp(Math.Round(point.Y - 12), 0, 12000);
            drag.Parent?.Remove(drag.Node);
            stacks.Add(new ProgramStack(new Point(x, y), [drag.Node]));
            e.Effects = DragDropEffects.Move;
            Draw();
        };
        foreach (var (name, icon, color) in Categories)
        {
            var button = BlockButton($"{icon}   {name}", () =>
            {
                programCategory = programCategory == name ? null : name;
                DrawPalette();
                return Task.CompletedTask;
            });
            button.HorizontalContentAlignment = HorizontalAlignment.Left;
            button.MinHeight = 40;
            AutomationProperties.SetName(button, name);
            button.Margin = new Thickness(0, 0, 0, 6);
            categories.Children.Add(button);
            categoryButtons.Add((name, color, button));
        }

        DrawPalette();
        Draw();

        void DrawPalette()
        {
            foreach (var (name, color, button) in categoryButtons)
            {
                var selected = name == programCategory;
                button.Background = selected ? color.Ink : color.Line;
                button.BorderBrush = selected ? color.Ink : color.Line;
                button.Foreground = Brushes.White;
                AutomationProperties.SetHelpText(button, selected ? "Đang mở. Bấm lại để đóng." : "Mở danh mục.");
            }
            flyout.Visibility = programCategory is null ? Visibility.Collapsed : Visibility.Visible;
            palette.Children.Clear();
            if (programCategory is null)
                return;
            palette.Children.Add(new TextBlock { Text = programCategory, FontWeight = FontWeights.SemiBold,
                Margin = new Thickness(1, 2, 0, 11) });
            if (programCategory == "BIẾN / BIỂU THỨC")
                palette.Children.Add(BlockButton("Tạo biến…", () => { CreateVariable(); return Task.CompletedTask; }));
            string? heading = null;
            foreach (var template in ProgramTemplates.Where(item => item.Category == programCategory))
            {
                if (programCategory == "SỰ KIỆN / TÍN HIỆU" && (heading is null || template.Kind == "emit")) {
                    heading = template.Kind == "emit" ? "Theo thông điệp" : "Theo sự kiện";
                    palette.Children.Add(new TextBlock { Text = heading, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 7, 0, 5) });
                }
                ProgramNode Create() => new(template.Kind,
                    template.Kind is "emit" or "onSignal" ? signals[0] : template.A, template.B, template.C);
                var expression = template.Kind.StartsWith("expr:", StringComparison.Ordinal);
                var button = BlockButton(template.Title, () =>
                {
                    if (!expression) {
                        stacks.Add(new ProgramStack(new Point(24 + stacks.Count * 28, 24 + stacks.Count * 34), [Create()]));
                        Draw();
                    }
                    return Task.CompletedTask;
                });
                var display = template.Kind switch
                {
                    "every" => "sau mỗi   1   giây thực hiện",
                    "waitSeconds" => "tạm dừng   1   giây",
                    "repeat" => "lặp lại   10   lần",
                    "emit" => $"gửi ra thông điệp   {signals[0]} ▾",
                    "onSignal" => $"khi nhận thông điệp\n{signals[0]} ▾ thực hiện",
                    "expr:v" => $"{variables.First()} ▾",
                    "count" => "đếm theo i từ 1 đến 10, bước 1",
                    "each" => "với mỗi i trong danh sách",
                    "add" => "cộng vào dem giá trị 1",
                    _ => template.Title
                };
                button.Content = (expression ? IsBooleanExpression(template.Kind[^1]) ? "⬡  " : "⬭  " : "") + display;
                AutomationProperties.SetName(button, template.Title);
                button.Background = template.Color.Ink;
                button.BorderBrush = template.Color.Ink;
                button.Foreground = Brushes.White;
                button.HorizontalContentAlignment = HorizontalAlignment.Left;
                button.ToolTip = expression ? "Kéo vào ô ghép" : "Kéo vào workspace hoặc bấm để thêm";
                GiveHelp(button, template.Title, expression ? "Kéo vào khe có kiểu dữ liệu tương ứng."
                    : "Đưa khối vào chuỗi lệnh đang thiết kế.",
                    expression ? "Đưa khối đúng/sai vào khe lục giác của Nếu."
                    : $"Kéo {template.Title} vào vùng làm việc để thêm vào chương trình.");
                AttachDrag(button, () => new ProgramDrag(Create(), null, expression
                    ? template.A.StartsWith('@') ? Expression.Decode(template.A)
                        : new Expression(template.Kind[^1], template.Kind[^1] == 'v' ? variables.First() : template.Kind[^1] == 's' ? signals[0] : template.A)
                    : null));
                var preview = new Grid { Margin = new Thickness(0, 0, 0, 8) };
                var shape = new StackPanel();
                shape.Children.Add(button);
                preview.Children.Add(shape);
                if (!expression)
                {
                    if (IsContainer(template.Kind))
                    {
                        var arms = new Border
                        {
                            BorderBrush = template.Color.Ink, BorderThickness = new Thickness(12, 0, 0, 8),
                            Width = 76, Height = 22, HorizontalAlignment = HorizontalAlignment.Left,
                            CornerRadius = new CornerRadius(0, 0, 0, 5), Margin = new Thickness(2, -1, 0, 0),
                            IsHitTestVisible = false
                        };
                        shape.Children.Add(arms);
                    }
                    preview.Children.Add(Notch(template.Color.Ink, false));
                    preview.Children.Add(Notch(template.Color.Ink, true));
                }
                palette.Children.Add(preview);
            }
        }

        void UpdateSave()
        {
            save.IsEnabled = (!running || !draft) && (!draft || (stacks.Count > 0 && destination.SelectedItem is ProgramTarget));
            example.IsEnabled = stacks.Count == 0;
        }

        void CreateVariable()
        {
            var nameBox = new TextBox { MinWidth = 230, Margin = new Thickness(0, 8, 0, 8) };
            var panel = new StackPanel { Margin = new Thickness(18) };
            var dialog = new Window { Title = "Tạo biến", Owner = this, SizeToContent = SizeToContent.WidthAndHeight,
                WindowStartupLocation = WindowStartupLocation.CenterOwner, ResizeMode = ResizeMode.NoResize, Content = panel };
            panel.Children.Add(new TextBlock { Text = "Tên biến (chữ, số và dấu _)" });
            panel.Children.Add(nameBox);
            var error = new TextBlock { Foreground = Brush("Danger"), Margin = new Thickness(0, 0, 0, 8) };
            panel.Children.Add(error);
            var create = new Button { Content = "Tạo biến", IsDefault = true, HorizontalAlignment = HorizontalAlignment.Right };
            panel.Children.Add(create);
            create.Click += (_, _) =>
            {
                var name = nameBox.Text.Trim();
                if (!System.Text.RegularExpressions.Regex.IsMatch(name, @"^[A-Za-z_][A-Za-z0-9_]{0,31}$")
                    || name.Equals("elapsed", StringComparison.OrdinalIgnoreCase) || !variables.Add(name))
                {
                    error.Text = "Chọn tên hợp lệ và chưa được dùng.";
                    return;
                }
                dialog.DialogResult = true;
            };
            dialog.Loaded += (_, _) => nameBox.Focus();
            if (dialog.ShowDialog() == true)
            {
                DrawPalette();
                Draw();
            }
        }

        List<string[]> CurrentRows()
        {
            List<string[]> nodesToSave = [];
            foreach (var stack in stacks)
                Write(stack.Nodes, 0, false, stack.Position);
            return nodesToSave;

            void Write(List<ProgramNode> nodes, int depth, bool otherwise, Point? position = null)
            {
                foreach (var node in nodes)
                {
                    nodesToSave.Add(["node", depth.ToString(CultureInfo.InvariantCulture), otherwise ? "1" : "0",
                        node.Kind, .. node.Values, position?.X.ToString("0", CultureInfo.InvariantCulture) ?? "",
                        position?.Y.ToString("0", CultureInfo.InvariantCulture) ?? "", node.Id]);
                    position = null;
                    Write(node.Children, depth + 1, false);
                    Write(node.Otherwise, depth + 1, true);
                }
            }
        }

        Task Save()
        {
            var target = destination.SelectedItem as ProgramTarget;
            var draftRuleId = running && !draft && program.Length > 4 ? program[4] : null;
            return Exchange(ScenarioAdapter.ProgramCommand(target?.Number ?? "0", draftRuleId, CurrentRows()));
        }

        Task ToggleJson()
        {
            if (json.Visibility == Visibility.Visible)
                return SyncJson();
            try
            {
                json.Text = System.Text.Json.JsonSerializer.Serialize(ScenarioAdapter.ProgramTree(CurrentRows()),
                    new System.Text.Json.JsonSerializerOptions { WriteIndented = true });
                workspace.Visibility = Visibility.Collapsed;
                json.Visibility = sync.Visibility = cancelJson.Visibility = Visibility.Visible;
                jsonButton.Visibility = save.Visibility = Visibility.Collapsed;
                example.Visibility = Visibility.Collapsed;
                json.Focus();
            }
            catch (Exception ex) { ShowNotice(ex.Message, error: true); }
            return Task.CompletedTask;
        }

        void ShowCanvas()
        {
            json.Visibility = sync.Visibility = cancelJson.Visibility = Visibility.Collapsed;
            workspace.Visibility = jsonButton.Visibility = save.Visibility = example.Visibility = Visibility.Visible;
        }

        async Task SyncJson()
        {
            if (connection is null)
                return;
            sync.IsEnabled = false;
            cancelJson.IsEnabled = false;
            json.IsReadOnly = true;
            try
            {
                using var doc = System.Text.Json.JsonDocument.Parse(json.Text,
                    new System.Text.Json.JsonDocumentOptions { MaxDepth = 96, AllowDuplicateProperties = false });
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
                var reply = await connection.SendAsync("VALIDATE_PROGRAM", new { program = doc.RootElement }, timeout.Token);
                var rebuilt = new List<ProgramStack>();
                var ancestors = new List<ProgramNode>();
                foreach (var row in reply.GetProperty("program").EnumerateArray())
                {
                    string Get(string key) => row.TryGetProperty(key, out var v) ? v.ToString() : "";
                    var depth = row.GetProperty("depth").GetInt32();
                    var node = new ProgramNode(Get("kind"), Get("a"), Get("b"), Get("c")) { Id = Get("id") };
                    if (depth == 0 && (rebuilt.Count == 0 || Get("x").Length > 0))
                        rebuilt.Add(new ProgramStack(new Point(int.Parse(Get("x"), CultureInfo.InvariantCulture),
                            int.Parse(Get("y"), CultureInfo.InvariantCulture)), []));
                    var owner = depth == 0 ? rebuilt[^1].Nodes
                        : Get("branch") == "1" ? ancestors[depth - 1].Otherwise : ancestors[depth - 1].Children;
                    owner.Add(node);
                    ancestors.RemoveRange(depth, ancestors.Count - depth);
                    ancestors.Add(node);
                }
                stacks.Clear();
                stacks.AddRange(rebuilt);
                keys.Clear();
                if (program.Length > 4)
                    foreach (var stack in stacks)
                        IndexNodes(stack.Nodes);
                CollectVariables(stacks.SelectMany(stack => stack.Nodes));
                ShowCanvas();
                Draw();
                ShowNotice("Đã đồng bộ JSON vào workspace. Bấm Lưu khối để ghi lại.");
            }
            catch (Exception ex) { ShowNotice(ex.Message, error: true); }
            finally { sync.IsEnabled = cancelJson.IsEnabled = true; json.IsReadOnly = false; }

            void IndexNodes(IEnumerable<ProgramNode> nodes)
            {
                foreach (var node in nodes)
                {
                    keys[node] = $"{program[4]}/{node.Id}";
                    IndexNodes(node.Children);
                    IndexNodes(node.Otherwise);
                }
            }
        }

        void Draw()
        {
            ResetInspector();
            renderedBlocks.Clear();
            actionHighlightKeys.Clear();
            content.Children.Clear();
            stacks.RemoveAll(stack => stack.Nodes.Count == 0);
            empty.Visibility = stacks.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
            var visibleWidth = double.IsNaN(canvasScroll.ActualWidth) ? 570 : canvasScroll.ActualWidth;
            var width = Math.Clamp(visibleWidth - 54, 270, 435);
            content.Width = Math.Max(Math.Max(0, visibleWidth - 20),
                stacks.Select(stack => stack.Position.X + width + 25).DefaultIfEmpty(0).Max());
            content.Height = Math.Max(0, canvasScroll.ActualHeight - 20);
            foreach (var stack in stacks)
            {
                var chain = new StackPanel { Width = width };
                Canvas.SetLeft(chain, stack.Position.X);
                Canvas.SetTop(chain, stack.Position.Y);
                chain.SizeChanged += (_, e) => content.Height = Math.Max(content.Height, stack.Position.Y + e.NewSize.Height + 24);
                content.Children.Add(chain);
                DrawList(chain, stack.Nodes, 0);
            }
            UpdateSave();
        }

        void DrawList(Panel host, List<ProgramNode> nodes, int depth)
        {
            for (var index = 0; index <= nodes.Count; index++)
            {
                var target = index;
                var zone = new Border
                {
                    Height = index == nodes.Count ? 26 : 12, Margin = new Thickness(0, 1, 0, 1),
                    BorderBrush = index == nodes.Count ? Brush("Border") : Brushes.Transparent,
                    BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(4),
                    Background = Brushes.Transparent, AllowDrop = true
                };
                if (index == nodes.Count)
                    zone.Child = new TextBlock
                    {
                        Text = depth == 0 ? "Nối khối tiếp theo" : "Thả khối vào đây", Foreground = Brush("Muted"),
                        HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
                    };
                AddDropHandlers(zone, background => zone.Background = background, nodes, () => target, depth);
                host.Children.Add(zone);
                if (index < nodes.Count)
                    host.Children.Add(NodeCard(nodes[index], nodes, depth));
            }
        }

        void AddDropHandlers(UIElement surface, Action<Brush> highlight, List<ProgramNode> nodes, Func<int> position, int depth)
        {
            surface.AllowDrop = true;
            surface.DragOver += (_, e) =>
            {
                var valid = CanInsert(e, nodes, depth);
                e.Effects = valid ? DragDropEffects.Move : DragDropEffects.None;
                highlight(valid ? Brush("AccentSoft") : Brushes.Transparent);
                e.Handled = true;
            };
            surface.DragLeave += (_, _) => highlight(Brushes.Transparent);
            surface.Drop += (_, e) =>
            {
                e.Handled = true;
                highlight(Brushes.Transparent);
                if (!CanInsert(e, nodes, depth) || programDrag is not { } drag)
                    return;
                var insert = position();
                if (drag.Parent is not null)
                {
                    if (ReferenceEquals(drag.Parent, nodes) && nodes.IndexOf(drag.Node) < insert)
                        insert--;
                    drag.Parent.Remove(drag.Node);
                }
                nodes.Insert(insert, drag.Node);
                e.Effects = DragDropEffects.Move;
                Draw();
            };
        }

        Border NodeCard(ProgramNode node, List<ProgramNode> owner, int depth)
        {
            var template = ProgramTemplates.FirstOrDefault(item => item.Kind == node.Kind)
                ?? throw new InvalidOperationException("Kiểu khối trong cấu hình không hợp lệ.");
            var panel = new StackPanel();
            var header = new DockPanel();
            panel.Children.Add(header);
            var remove = BlockButton("×", () => { owner.Remove(node); Draw(); return Task.CompletedTask; });
            AutomationProperties.SetName(remove, $"Xóa khối {template.Title}");
            DockPanel.SetDock(remove, Dock.Right);
            header.Children.Add(remove);
            var grip = new TextBlock
            {
                Text = "⠿", Foreground = template.Color.Ink, FontSize = 19, Cursor = Cursors.SizeNS,
                Padding = new Thickness(0, 0, 8, 0), Background = Brushes.Transparent, VerticalAlignment = VerticalAlignment.Center
            };
            DockPanel.SetDock(grip, Dock.Left);
            GiveHelp(grip, "⠿ — Kéo khối", "Di chuyển khối sang vị trí hoặc chuỗi khác.",
                "Kéo khối Log xuống dưới khối Nếu để thay đổi thứ tự.");
            header.Children.Add(grip);
            AttachDrag(grip, () => new ProgramDrag(node, owner));
            var title = new TextBlock
            {
                Text = template.Title, Foreground = template.Color.Ink, FontWeight = FontWeights.SemiBold,
                VerticalAlignment = VerticalAlignment.Center
            };
            if (node.Kind is "ifExpr" or "ifElse" or "ifNumber" or "ifText")
                title.Text = "⚙  " + title.Text;
            if (node.Kind == "break" && depth == 0)
                title.Opacity = 0.65;
            header.Children.Add(title);
            var values = new WrapPanel { Margin = new Thickness(0, 5, 0, 0) };
            switch (node.Kind)
            {
                case "wait": Input(0, "Số ms hoặc $biến"); break;
                case "waitSeconds" or "every": Socket(0, "Giây", 'n'); break;
                case "repeat": Socket(0, "Số lần", 'n'); break;
                case "untilExpr" or "when" or "ifExpr" or "ifElse" or "ifNumber" or "ifText":
                    Socket(0, "Điều kiện", 'b'); break;
                case "while":
                    Input(1, "Kiểu lặp", ["while", "until"], labels: ["trong khi", "cho đến khi"]);
                    Socket(0, "Điều kiện", 'b'); break;
                case "waitSignal" or "ifSignal" or "emit" or "onSignal":
                    Input(0, "Transmit", signals, editable: true); break;
                case "set" or "add" or "each":
                    Input(0, "Biến", variables.ToArray());
                    Socket(1, node.Kind == "each" ? "Danh sách" : "Giá trị",
                        node.Kind == "each" ? 'l' : node.Kind == "set" ? '*' : 'n');
                    break;
                case "count":
                    Input(0, "Biến", variables.ToArray());
                    Socket(1, "Từ", 'n');
                    var range = Expression.Decode(node.Values[2]);
                    values.Children.Add(ExpressionField("Đến", range.Operands[0], replacement =>
                    {
                        range.Operands[0] = replacement;
                        node.Values[2] = range.Encode();
                    }, 'n'));
                    values.Children.Add(ExpressionField("Bước tăng", range.Operands[1], replacement =>
                    {
                        range.Operands[1] = replacement;
                        node.Values[2] = range.Encode();
                    }, 'n'));
                    break;
                case "ifCompare":
                    Input(0, "Vế trái"); Input(1, "Toán tử", ["=", "!=", ">", ">=", "<", "<="]); Input(2, "Vế phải"); break;
                case "log": Input(0, "Nội dung", width: 250); break;
                case "key":
                    Input(0, "Phím A–Z hoặc 0–9");
                    Input(1, "Vùng nhập chữ (tùy chọn)");
                    Input(2, "Sau khi nhập", ["", "enter"], labels: ["Chỉ nhập", "Nhấn Enter"]);
                    break;
                case "wolfChat":
                    Input(0, "Vùng ô nhập chat");
                    Input(1, "Ảnh cặp đôi");
                    Input(2, "Ảnh vai Sói");
                    break;
                case "typeText":
                    values.Children.Add(ExpressionField("Nội dung cần nhập", Expression.Decode(node.Values[0], 't'),
                        replacement => node.Values[0] = replacement.Encode(), 't'));
                    break;
                case "action":
                    Input(0, "Thao tác", ["", "click", "swipe"], labels: ["Theo luật", "Click", "Swipe"]);
                    if (node.Values[0].Length > 0)
                    {
                        Coordinate(1, node.Values[0] == "swipe" ? "Điểm đầu" : "Điểm bấm");
                        if (node.Values[0] == "swipe")
                            Coordinate(2, "Điểm cuối");
                    }
                    break;
            }
            if (values.Children.Count > 0)
                panel.Children.Add(values);
            if (IsContainer(node.Kind))
                DrawBranch("Thực hiện", node.Children);
            if (node.Kind is "ifSignal" or "ifCompare" or "ifElse")
                DrawBranch("Nếu không", node.Otherwise);
            var block = new Border
            {
                Background = template.Color.Fill, BorderBrush = template.Color.Line,
                BorderThickness = new Thickness(1, 1, 1, 2), CornerRadius = new CornerRadius(6),
                Padding = new Thickness(8, 7, 7, 6), Child = panel,
                Effect = new DropShadowEffect { BlurRadius = 5, ShadowDepth = 2, Opacity = 0.19 }
            };
            var marked = new Grid();
            marked.Children.Add(block);
            marked.Children.Add(Notch(template.Color.Line, false));
            marked.Children.Add(Notch(template.Color.Line, true));
            if (keys.TryGetValue(node, out var key))
            {
                var highlight = new Border { BorderBrush = Brushes.Gold, BorderThickness = new Thickness(3),
                    CornerRadius = new CornerRadius(6), IsHitTestVisible = false,
                    Opacity = BlockHighlight(key) };
                marked.Children.Add(highlight);
                renderedBlocks[key] = highlight;
                if (node.Kind == "action")
                    actionHighlightKeys.Add(key);
                ApplyBlockHighlight(key, highlight);
            }
            var card = new Border { Child = marked };
            GiveHelp(card, template.Title, "Chỉnh tham số hoặc nối khối tiếp theo vào chuỗi lệnh.",
                node.Kind == "action" ? "Chọn Click, rồi dùng Chọn vùng để lấy tọa độ."
                    : "Kéo khối vào nhánh phù hợp rồi bấm Lưu khối.");
            if (node.Kind == "action" && program.Length > 5 && int.TryParse(program[5], out var ruleIndex))
                AddProbeMenu(card, () => TestAction(false), () => TestAction(true));
            title.MouseLeftButtonUp += (_, e) => { e.Handled = true; Inspect(); };
            if (ReferenceEquals(inspectedNode, node))
                Inspect();
            return card;

            void Inspect()
            {
                if (inspectedValues is not null && inspectedCard is not null)
                {
                    properties.Children.Remove(inspectedValues);
                    inspectedCard.Children.Insert(1, inspectedValues);
                }
                ResetInspector();
                inspectedNode = node;
                properties.Children.Add(new TextBlock { Text = template.Title, TextWrapping = TextWrapping.Wrap,
                    FontWeight = FontWeights.SemiBold, Margin = new Thickness(4, 0, 0, 6) });
                if (values.Children.Count > 0)
                {
                    panel.Children.Remove(values);
                    properties.Children.Add(values);
                    inspectedValues = values;
                    inspectedCard = panel;
                }
                if (node.Kind == "action" && program.Length > 5)
                {
                    properties.Children.Add(BlockButton("▶ Chạy thử khối", () => TestAction(false)));
                    if (node.Values[0] == "click")
                        properties.Children.Add(BlockButton("▶ Bấm thử Click", () => TestAction(true)));
                }
                if (values.Children.Count > 0)
                    properties.Children.Add(BlockButton("Kiểm tra biểu thức", async () =>
                    {
                        if (connection is null || busy) return;
                        try
                        {
                            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                            await connection.SendAsync("VALIDATE_PROGRAM", new { program = ScenarioAdapter.ProgramTree(CurrentRows()) }, timeout.Token);
                            ShowNotice("Các khối và biểu thức trong bản nháp hợp lệ.");
                        }
                        catch (Exception ex) { ShowNotice(ex.Message, error: true); }
                    }));
                properties.Children.Add(BlockButton("Đưa ô chỉnh sửa về khối", () =>
                {
                    inspectedNode = null;
                    Draw();
                    return Task.CompletedTask;
                }));
            }

            Task TestAction(bool execute)
            {
                try
                {
                    var tree = ScenarioAdapter.ProgramTree([["node", "0", "0", node.Kind, .. node.Values, "24", "22", node.Id]]);
                    return ProbeBlock("action", int.Parse(program[5], CultureInfo.InvariantCulture), program: tree, execute: execute);
                }
                catch (Exception ex) { ShowNotice(ex.Message, error: true); return Task.CompletedTask; }
            }

            void Coordinate(int index, string label)
            {
                var row = new StackPanel { Orientation = Orientation.Horizontal };
                var expression = node.Values[index].Length == 0 ? "@p0:n1:0n1:0" : node.Values[index];
                row.Children.Add(ExpressionField(label, Expression.Decode(expression), change => node.Values[index] = change.Encode(), 'p'));
                row.Children.Add(TargetButton(async () =>
                {
                    connection?.GrantForeground();
                    pointPicked = (x, y) =>
                    {
                        var point = new Expression('p', "", new Expression('n', x.ToString(CultureInfo.InvariantCulture)),
                            new Expression('n', y.ToString(CultureInfo.InvariantCulture)));
                        node.Values[index] = point.Encode();
                        Draw();
                    };
                    await Exchange(ScenarioAdapter.WorkspaceCommand("pickPoint", 0, 0).Rows, render: false, hide: true);
                }));
                values.Children.Add(row);
            }

            void Socket(int index, string label, char accepted) =>
                values.Children.Add(ExpressionField(label, Expression.Decode(node.Values[index], accepted == '*' ? 'n' : accepted),
                    replacement => node.Values[index] = replacement.Encode(), accepted));

            void Input(int index, string label, string[]? choices = null, double width = 124, bool editable = false,
                string[]? labels = null)
            {
                var field = new StackPanel { Width = width, Margin = new Thickness(0, 0, 6, 5) };
                field.Children.Add(new TextBlock { Text = label, Foreground = Brush("Muted") });
                if (choices is not null)
                {
                    var selector = new ComboBox { ItemsSource = labels ?? choices, SelectedIndex = Array.IndexOf(choices, node.Values[index]),
                        IsEditable = editable };
                    if (editable)
                        selector.Text = node.Values[index];
                    AutomationProperties.SetName(selector, label);
                    selector.SelectionChanged += (_, _) =>
                    {
                        if (selector.SelectedIndex >= 0)
                        {
                            node.Values[index] = choices[selector.SelectedIndex];
                            if (node.Kind == "action")
                            {
                                node.Values[1] = node.Values[0].Length > 0 ? "@p0:n1:0n1:0" : "";
                                node.Values[2] = node.Values[0] == "swipe" ? "@p0:n1:0n1:0" : "";
                                Dispatcher.BeginInvoke(Draw);
                            }
                        }
                    };
                    if (editable)
                        selector.LostKeyboardFocus += (_, _) => node.Values[index] = selector.Text;
                    field.Children.Add(Pill(selector));
                }
                else
                {
                    var text = new TextBox { Text = node.Values[index], ToolTip = label, BorderThickness = new Thickness(0) };
                    AutomationProperties.SetName(text, label);
                    text.TextChanged += (_, _) => node.Values[index] = text.Text;
                    field.Children.Add(Pill(text));
                }
                values.Children.Add(field);
            }

            void DrawBranch(string title, List<ProgramNode> actions)
            {
                panel.Children.Add(new TextBlock { Text = title, Foreground = template.Color.Ink,
                    FontWeight = FontWeights.SemiBold, Margin = new Thickness(8, 7, 0, 0) });
                var nested = new StackPanel();
                panel.Children.Add(new Border { Child = nested, Background = Brushes.White, CornerRadius = new CornerRadius(5),
                    BorderBrush = template.Color.Line, BorderThickness = new Thickness(3, 0, 0, 2), Padding = new Thickness(8, 3, 4, 2),
                    Margin = new Thickness(9, 3, 0, 3) });
                DrawList(nested, actions, depth + 1);
            }
        }

        FrameworkElement ExpressionField(string label, Expression expression, Action<Expression> change, char accepted)
        {
            var content = new StackPanel();
            var heading = new StackPanel { Orientation = Orientation.Horizontal };
            heading.Children.Add(Connector(accepted == 'b'));
            heading.Children.Add(new TextBlock { Text = label, Foreground = Brush("Muted") });
            content.Children.Add(heading);
            var tile = new Border { Child = content, Padding = new Thickness(6, 3, 6, 3), Margin = new Thickness(0, 2, 5, 2),
                Background = Brushes.White, BorderBrush = Logic.Line, BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(9), AllowDrop = true, MinWidth = 69 };
            tile.DragOver += (_, e) =>
            {
                var valid = CanUse(e);
                tile.Background = valid ? Logic.Fill : Brushes.White;
                e.Effects = valid ? DragDropEffects.Move : DragDropEffects.None;
                e.Handled = true;
            };
            tile.DragLeave += (_, _) => tile.Background = Brushes.White;
            tile.Drop += (_, e) =>
            {
                e.Handled = true;
                if (!CanUse(e) || programDrag?.Expression is not { } value)
                    return;
                change(value);
                e.Effects = DragDropEffects.Move;
                Draw();
            };
            switch (expression.Kind)
            {
                case 'e':
                    content.Children.Add(new TextBlock { Text = "◀ thời gian chạy (ms)" });
                    break;
                case 'b':
                    Pick(["1", "0"], ["đúng", "sai"]);
                    break;
                case 'v':
                    Pick(variables.ToArray());
                    break;
                case 's':
                    Pick(signals);
                    break;
                case 'p':
                    var regionPicker = new ComboBox { ItemsSource = new[] { "Toàn vùng client" }.Concat(regionNames),
                        SelectedIndex = expression.Value.Length == 0 ? 0 : Array.IndexOf(regionNames, expression.Value) + 1,
                        ToolTip = "Vùng gốc của tọa độ X/Y" };
                    regionPicker.SelectionChanged += (_, _) =>
                    {
                        if (regionPicker.SelectedIndex < 0)
                            return;
                        expression.Value = regionPicker.SelectedIndex == 0 ? "" : regionNames[regionPicker.SelectedIndex - 1];
                        change(expression);
                    };
                    content.Children.Add(Pill(regionPicker));
                    var coordinates = new WrapPanel();
                    coordinates.Children.Add(Child(0, "X"));
                    coordinates.Children.Add(Child(1, "Y"));
                    content.Children.Add(coordinates);
                    break;
                case 'c' or 'j' or '!':
                    var row = new WrapPanel();
                    if (expression.Kind is 'c' or 'j') {
                        row.Children.Add(Child(0, "Vế trái"));
                        var options = expression.Kind == 'c' ? new[] { "=", "!=", ">", ">=", "<", "<=" } : ["and", "or"];
                        Pick(options, expression.Kind == 'j' ? ["và", "hoặc"] : null, row);
                    }
                    row.Children.Add(Child(expression.Kind == '!' ? 0 : 1, expression.Kind == '!' ? "không" : "Vế phải"));
                    content.Children.Add(row);
                    break;
                default:
                    var text = new TextBox { Text = expression.Value, MinWidth = 50,
                        MaxWidth = 155, BorderThickness = new Thickness(0) };
                    AutomationProperties.SetName(text, label);
                    var hint = new TextBlock { Foreground = Brush("Danger"), TextWrapping = TextWrapping.Wrap };
                    void RefreshHint()
                    {
                        var valid = expression.Kind != 'n' || System.Text.RegularExpressions.Regex.IsMatch(text.Text, @"\A-?[0-9]{1,9}\z");
                        hint.Text = valid ? "" : "Nhập số nguyên, tối đa 9 chữ số.";
                        hint.Visibility = valid ? Visibility.Collapsed : Visibility.Visible;
                        tile.BorderBrush = valid ? Logic.Line : Brush("Danger");
                    }
                    text.TextChanged += (_, _) => { expression.Value = text.Text; change(expression); RefreshHint(); };
                    content.Children.Add(Pill(text));
                    content.Children.Add(hint);
                    RefreshHint();
                    break;
            }
            return tile;

            bool CanUse(DragEventArgs e) => programDrag?.Expression is { } candidate
                && e.Data.GetDataPresent(ProgramDragFormat, false) && AcceptsExpression(accepted, candidate.Kind);

            FrameworkElement Child(int index, string childLabel) => ExpressionField(childLabel, expression.Operands[index],
                replacement =>
                {
                    expression.Operands[index] = replacement;
                    change(expression);
                }, expression.Kind == 'c' ? '*' : expression.Kind == 'p' ? 'n' : 'b');

            void Pick(string[] options, string[]? labels = null, Panel? target = null)
            {
                var box = new ComboBox { ItemsSource = labels ?? options, SelectedIndex = Array.IndexOf(options, expression.Value) };
                AutomationProperties.SetName(box, label);
                box.SelectionChanged += (_, _) =>
                {
                    if (box.SelectedIndex >= 0)
                    {
                        expression.Value = options[box.SelectedIndex];
                        change(expression);
                    }
                };
                (target ?? content).Children.Add(Pill(box));
            }
        }
    }

    private static bool IsBooleanExpression(char kind) => kind is 'b' or 'j' or 'c' or '!' or 's';

    private static bool AcceptsExpression(char socket, char kind) => socket switch
    {
        'b' => IsBooleanExpression(kind),
        'n' => kind is 'n' or 'e' or 'v',
        '*' => kind != 'p',
        _ => socket == kind
    };

    private static Shape Connector(bool boolean) => boolean
        ? new Polygon { Points = new PointCollection([new(0, 5), new(4, 0), new(12, 0), new(16, 5), new(12, 10), new(4, 10)]),
            Fill = Brushes.MediumSeaGreen, Margin = new Thickness(0, 0, 5, 0), VerticalAlignment = VerticalAlignment.Center }
        : new Ellipse { Width = 16, Height = 10, Fill = Brushes.SteelBlue, Margin = new Thickness(0, 0, 5, 0),
            VerticalAlignment = VerticalAlignment.Center };

    private static bool IsContainer(string kind) => kind is "repeat" or "ifSignal" or "ifCompare" or "forever" or "every"
        or "while" or "count" or "each" or "when" or "onSignal" or "ifExpr" or "ifElse" or "ifNumber" or "ifText";

    private static Border Pill(Control input) => new()
    {
        CornerRadius = new CornerRadius(11), Background = Brushes.White, BorderBrush = Brushes.Gainsboro,
        BorderThickness = new Thickness(1), Padding = new Thickness(3, 0, 3, 0), Child = input
    };

    private static Path Notch(Brush color, bool bottom) => new()
    {
        Data = Geometry.Parse(bottom ? "M0,0 L5,5 16,5 21,0 Z" : "M0,0 L5,4 16,4 21,0 Z"),
        Fill = bottom ? color : Brushes.White, IsHitTestVisible = false, HorizontalAlignment = HorizontalAlignment.Left,
        VerticalAlignment = bottom ? VerticalAlignment.Bottom : VerticalAlignment.Top,
        Margin = new Thickness(22, 0, 0, bottom ? -4 : 0)
    };

    private void AttachDrag(FrameworkElement source, Func<ProgramDrag> create)
    {
        Point? start = null;
        source.PreviewMouseLeftButtonDown += (_, e) =>
        {
            start = e.GetPosition(this);
            if (source is not Button)
                source.CaptureMouse();
        };
        source.PreviewMouseLeftButtonUp += (_, _) =>
        {
            start = null;
            if (source is not Button)
                source.ReleaseMouseCapture();
        };
        source.PreviewMouseMove += (_, e) =>
        {
            if (start is not Point origin || e.LeftButton != MouseButtonState.Pressed)
                return;
            var distance = e.GetPosition(this) - origin;
            if (Math.Abs(distance.X) < SystemParameters.MinimumHorizontalDragDistance
                && Math.Abs(distance.Y) < SystemParameters.MinimumVerticalDragDistance)
                return;
            start = null;
            source.ReleaseMouseCapture();
            programDrag = create();
            try { DragDrop.DoDragDrop(source, new DataObject(ProgramDragFormat, "program"), DragDropEffects.Move); }
            finally { programDrag = null; }
        };
    }

    private bool CanInsert(DragEventArgs e, List<ProgramNode> target, int depth) =>
        programDrag is { Expression: null } drag && e.Data.GetDataPresent(ProgramDragFormat, false)
        && depth + Nesting(drag.Node) <= 8 && !ContainsBranch(drag.Node, target);

    private static int Nesting(ProgramNode node) => node.Children.Concat(node.Otherwise)
        .Select(child => 1 + Nesting(child)).DefaultIfEmpty(0).Max();

    private static bool ContainsBranch(ProgramNode node, List<ProgramNode> branch) =>
        ReferenceEquals(node.Children, branch) || ReferenceEquals(node.Otherwise, branch)
        || node.Children.Concat(node.Otherwise).Any(child => ContainsBranch(child, branch));
}

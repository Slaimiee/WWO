using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private sealed record HelpNote(string Name, string Use, string Example);
    private sealed record TourStep(string Page, string Target, string Instruction, string? Section = null);
    private static readonly DependencyProperty HelpNoteProperty = DependencyProperty.RegisterAttached(
        "HelpNote", typeof(HelpNote), typeof(MainWindow));
    private readonly Popup helpCard = new() { AllowsTransparency = true, Placement = PlacementMode.Bottom };
    private FrameworkElement? helpTarget;
    private int tourVersion;

    private static readonly HelpNote[] Concepts =
    [
        new("Transmit — tín hiệu phát", "Đặt một dấu hiệu để luật khác biết khi nào nó xuất hiện.",
            "Thấy chữ Voting thì phát tín hiệu Đang bỏ phiếu."),
        new("Receive — cổng nhận tín hiệu", "Chọn tín hiệu cần có trước khi kích hoạt nhóm.",
            "AND cần đủ tín hiệu. OR cần một tín hiệu. None tắt cổng."),
        new("Payload — dữ liệu đính kèm", "Gửi kèm chữ, tọa độ hoặc giá trị với tín hiệu.",
            "OCR đọc tên vai và gửi tên đó trong payload."),
        new("Gate — tín hiệu cho phép", "Chỉ xét một điều kiện khi tín hiệu được chọn đang bật.",
            "Chỉ đọc phiếu trong pha Voting."),
        new("Ưu tiên — thứ tự xét luật", "Đưa luật cần xét trước lên trên bằng tay nắm.",
            "Xét biểu tượng sói trước khi đọc chat."),
        new("Expression — biểu thức", "Tính một giá trị hoặc kiểm tra đúng/sai trong khối.",
            "So sánh số giây còn lại với 5 trong khối Nếu."),
        new("Giai đoạn — Stage", "Chọn thời điểm bước phòng được xét.",
            "Gắn Start Game vào giai đoạn Bắt đầu trận.")
    ];

    private static readonly (string Title, TourStep[] Steps)[] QuickTours =
    [
        ("Khóa cửa sổ và chụp mẫu", [
            new("control", "Quét lại", "Mở cửa sổ game rồi bấm Quét lại để Studio liệt kê cửa sổ."),
            new("control", "Khóa HWND", "Chọn một dòng trong danh sách rồi bấm Khóa HWND để chọn cửa sổ đích."),
            new("library", "Chụp mẫu", "Chọn tên PNG, bấm Chụp mẫu và kéo khoanh biểu tượng trên cửa sổ đã khóa.")
        ]),
        ("Tạo Transmit", [
            new("blocks", "+ Tạo tín hiệu từ màn hình", "Dùng nút này để khoanh một dấu hiệu đang hiện trên cửa sổ đã khóa.", "groups"),
            new("blocks", "+ Tạo tín hiệu từ màn hình", "Sau khi khoanh, chọn PNG cho biểu tượng hoặc OCR cho chữ.", "groups"),
            new("blocks", "+ Transmit", "Dùng + Transmit để cấu hình thủ công nguồn, vùng và chế độ phát.", "groups"),
            new("groups", "Tín hiệu cần nhận", "Ở nhóm đích, chọn tín hiệu vừa tạo trong Receive rồi lưu nhóm.")
        ]),
        ("Nối Transmit vào Điều kiện", [
            new("blocks", "⬡ Kéo tín hiệu", "Giữ nút Kéo tín hiệu trên thẻ Transmit. Nếu chưa có thẻ, hãy tạo một Transmit trước.", "groups"),
            new("blocks", "⬡ Thả Transmit vào Điều kiện", "Thả vào khe lục giác dưới luật. Studio tạo điều kiện Tín hiệu đang đúng cho luật đó.", "groups")
        ])
    ];

    private void InstallStudioHelp()
    {
        GiveHelp(HelpModeButton, "? Hướng dẫn", "Bật chế độ soi khi muốn biết một nút hoặc khối dùng để làm gì.",
            "Nhấn F1 rồi rê lên nút ⌖ để xem cách chọn vùng.");
        HelpModeButton.Checked += (_, _) => SetHelpMode(true);
        HelpModeButton.Unchecked += (_, _) => SetHelpMode(false);
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.F1 && TourLayer.Visibility != Visibility.Visible)
            {
                HelpModeButton.IsChecked = HelpModeButton.IsChecked != true;
                e.Handled = true;
            }
            else if (e.Key == Key.Escape && TourLayer.Visibility == Visibility.Visible)
            {
                EndTour();
                e.Handled = true;
            }
        };
        PreviewMouseMove += (_, e) =>
        {
            if (HelpModeButton.IsChecked != true || TourLayer.Visibility == Visibility.Visible)
                return;
            var target = FindHelpTarget(e.OriginalSource as DependencyObject);
            if (target == helpTarget)
                return;
            CloseHelpCard();
            helpTarget = target;
            if (target is null)
                return;
            var note = GetHelp(target);
            helpCard.PlacementTarget = target;
            var body = new StackPanel();
            body.Children.Add(new TextBlock { Text = note.Name, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap });
            body.Children.Add(HelpLine("", note.Use.Split(". ", 2)[0].TrimEnd('.') + "."));
            var card = HelpSurface(body);
            card.IsHitTestVisible = false;
            helpCard.Child = card;
            helpCard.IsOpen = true;
        };
        MouseLeave += (_, _) => CloseHelpCard();
        Deactivated += (_, _) => CloseHelpCard();
        SizeChanged += (_, _) =>
        {
            if (TourLayer.Visibility == Visibility.Visible && currentTour is { } tour)
                DrawCoachmark(tour);
        };
    }

    private void SetHelpMode(bool enabled)
    {
        Cursor = enabled ? Cursors.Help : null;
        ForceCursor = enabled;
        if (!enabled)
            CloseHelpCard();
    }

    private void CloseHelpCard()
    {
        helpCard.IsOpen = false;
        helpTarget = null;
    }

    private static FrameworkElement? FindHelpTarget(DependencyObject? source)
    {
        while (source is not null)
        {
            if (source is FrameworkElement element && (element.GetValue(HelpNoteProperty) is HelpNote
                || element is ButtonBase or TextBox or ComboBox or ListBox or MenuItem))
                return element;
            source = source is Visual ? VisualTreeHelper.GetParent(source) : LogicalTreeHelper.GetParent(source);
        }
        return null;
    }

    private static void GiveHelp(FrameworkElement target, string title, string use, string example) =>
        target.SetValue(HelpNoteProperty, new HelpNote(title, use, example));

    private static string HelpName(FrameworkElement element)
    {
        var name = AutomationProperties.GetName(element);
        if (!string.IsNullOrWhiteSpace(name))
            return name;
        return element switch
        {
            ContentControl { Content: string content } => content,
            TextBlock text => text.Text,
            _ => ""
        };
    }

    private static HelpNote GetHelp(FrameworkElement element)
    {
        if (element.GetValue(HelpNoteProperty) is HelpNote note)
            return note;
        var title = HelpName(element);
        if (title.Length == 0 && FindTaggedParent(element) is { } inherited)
            return inherited;
        var concept = Concepts.FirstOrDefault(candidate => candidate.Name.Split(' ')[0] is var term
            && title.Contains(term, StringComparison.OrdinalIgnoreCase));
        if (concept is not null)
            return new(title.Length > 0 ? title : concept.Name, concept.Use, concept.Example);
        if (title is "Khóa HWND")
            return new(title, "Gắn kịch bản với cửa sổ bạn đã chọn.", "Chọn cửa sổ Wolvesville rồi bấm Khóa HWND.");
        if (title is "Chụp mẫu")
            return new(title, "Lưu phần ảnh đang thấy để Studio tìm lại biểu tượng.", "Nhập tên wolf.png và khoanh biểu tượng sói.");
        if (title is "Ghép khối" or "Workspace mới" || title.StartsWith("Ghép khối ", StringComparison.Ordinal))
            return new(title, "Tạo hoặc sửa chuỗi chạy của một luật.", "Nối khối Nếu với Hành động rồi bấm Lưu khối.");
        if (element is TextBox or ComboBox)
            return new(title.Length == 0 ? "Ô tham số" : title, "Nhập hoặc chọn giá trị cho mục đang sửa.",
                "Chọn một giá trị có sẵn trong danh sách hoặc dùng giá trị gợi ý.");
        if (element is ListBox or ListView)
            return new(title.Length == 0 ? "Danh sách" : title, "Chọn mục để dùng các nút bên dưới.", "Chọn một cửa sổ trước khi khóa HWND.");
        return new(title.Length == 0 ? "Điều khiển Studio" : title,
            element.ToolTip as string ?? "Dùng khi muốn thực hiện thao tác này trong mục đang mở.",
            title.Length == 0 ? "Chọn mục cần sửa trong danh sách rồi dùng nút thao tác." : $"Chọn mục cần xử lý rồi bấm {title}.");
    }

    private static HelpNote? FindTaggedParent(DependencyObject child)
    {
        for (var node = VisualTreeHelper.GetParent(child); node is not null; node = VisualTreeHelper.GetParent(node))
            if (node.GetValue(HelpNoteProperty) is HelpNote note)
                return note;
        return null;
    }

    private TextBlock HelpLine(string heading, string text) => new()
    {
        Text = heading.Length == 0 ? text : $"{heading} · {text}", TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 7, 0, 0),
        Foreground = Brush("Muted")
    };

    private Border HelpSurface(UIElement body) => new()
    {
        Background = Brushes.White, BorderBrush = Brush("Border"), BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(10), Width = 340, Padding = new Thickness(14), Child = body
    };

    private (int Lesson, int Step)? currentTour;

    private Button TourMenuButton()
    {
        var button = BlockButton("Xem lại hướng dẫn", () => Task.CompletedTask);
        GiveHelp(button, "Xem lại hướng dẫn", "Mở bài hướng dẫn ngắn có đánh dấu từng nút.",
            "Chọn bài Khóa cửa sổ và chụp mẫu để xem 3 bước.");
        var menu = new ContextMenu();
        for (var i = 0; i < QuickTours.Length; i++)
        {
            var lesson = i;
            var item = new MenuItem { Header = QuickTours[i].Title };
            item.Click += async (_, _) => await ShowTourStep(lesson, 0);
            menu.Items.Add(item);
        }
        button.ContextMenu = menu;
        button.Click += (_, _) =>
        {
            menu.PlacementTarget = button;
            menu.Placement = PlacementMode.Bottom;
            menu.IsOpen = true;
        };
        return button;
    }

    private async Task ShowTourStep(int lesson, int step)
    {
        if (running || connection is null)
        {
            EndTour();
            ShowNotice(running ? "Dừng macro để mở hướng dẫn." : "Đợi Studio kết nối AHK để mở bài hướng dẫn.", error: true);
            return;
        }
        var version = ++tourVersion;
        CloseHelpCard();
        HelpModeButton.IsChecked = false;
        var entry = QuickTours[lesson].Steps[step];
        if (entry.Section is not null)
            blockSection = entry.Section;
        if (entry.Page is "control" or "library")
            await SelectMainTab("connect");
        else
            await ShowPage(entry.Page);
        if (version != tourVersion)
            return;
        var match = TourTarget(entry.Target);
        match?.BringIntoView();
        await Dispatcher.InvokeAsync(() => { }, DispatcherPriority.Loaded);
        if (version != tourVersion)
            return;
        currentTour = (lesson, step);
        TourLayer.Visibility = Visibility.Visible;
        DrawCoachmark((lesson, step));
    }

    private FrameworkElement? TourTarget(string label) => Find(StudioRoot, label);

    private void DrawCoachmark((int Lesson, int Step) selected)
    {
        var (title, steps) = QuickTours[selected.Lesson];
        var entry = steps[selected.Step];
        var size = new Rect(0, 0, StudioRoot.ActualWidth, StudioRoot.ActualHeight);
        if (size.Width <= 0 || size.Height <= 0)
            return;
        TourLayer.Children.Clear();
        var target = TourTarget(entry.Target);
        var hole = Rect.Empty;
        if (target is not null)
        {
            hole = target.TransformToAncestor(StudioRoot).TransformBounds(new Rect(target.RenderSize));
            var viewport = PageScroll.TransformToAncestor(StudioRoot).TransformBounds(new Rect(PageScroll.RenderSize));
            hole.Intersect(viewport);
            if (!hole.IsEmpty)
            {
                hole.Inflate(4, 4);
                hole.Intersect(size);
            }
        }
        Geometry shade = new RectangleGeometry(size);
        if (!hole.IsEmpty)
            shade = new CombinedGeometry(GeometryCombineMode.Exclude, shade, new RectangleGeometry(hole, 7, 7));
        TourLayer.Children.Add(new Path { Data = shade, Fill = new SolidColorBrush(Color.FromArgb(155, 20, 25, 40)) });
        if (!hole.IsEmpty)
            TourLayer.Children.Add(new Path { Data = new RectangleGeometry(hole, 7, 7), Stroke = Brushes.CornflowerBlue, StrokeThickness = 2 });
        var body = new StackPanel();
        body.Children.Add(new TextBlock { Text = $"{title} · {selected.Step + 1}/{steps.Length}",
            FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap });
        body.Children.Add(HelpLine("Thao tác", entry.Instruction));
        if (target is null)
            body.Children.Add(HelpLine("Trong trang này", "Mục minh họa sẽ hiện khi bạn tạo dữ liệu tương ứng."));
        var actions = new WrapPanel { Margin = new Thickness(0, 12, 0, 0) };
        if (selected.Step > 0)
            actions.Children.Add(BlockButton("Quay lại", () => ShowTourStep(selected.Lesson, selected.Step - 1)));
        var last = selected.Step + 1 == steps.Length;
        actions.Children.Add(BlockButton(last ? "Xong" : "Tiếp theo", () =>
        {
            if (!last)
                return ShowTourStep(selected.Lesson, selected.Step + 1);
            EndTour();
            return Task.CompletedTask;
        }));
        if (!last)
            actions.Children.Add(BlockButton("Đóng", () => { EndTour(); return Task.CompletedTask; }));
        body.Children.Add(actions);
        var card = HelpSurface(body);
        card.Measure(new Size(340, double.PositiveInfinity));
        var left = hole.IsEmpty ? (size.Width - 340) / 2 : Math.Clamp(hole.Left, 12, Math.Max(12, size.Width - 352));
        var top = hole.IsEmpty ? (size.Height - card.DesiredSize.Height) / 2
            : hole.Bottom + card.DesiredSize.Height + 12 <= size.Height ? hole.Bottom + 8
            : Math.Max(8, hole.Top - card.DesiredSize.Height - 8);
        Canvas.SetLeft(card, left);
        Canvas.SetTop(card, top);
        TourLayer.Children.Add(card);
    }

    private FrameworkElement? Find(DependencyObject node, string label)
    {
        if (node is FrameworkElement element && element.IsVisible && HelpName(element).Equals(label, StringComparison.Ordinal))
            return element;
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
        {
            var match = Find(VisualTreeHelper.GetChild(node, i), label);
            if (match is not null)
                return match;
        }
        return null;
    }

    private void EndTour()
    {
        tourVersion++;
        currentTour = null;
        TourLayer.Children.Clear();
        TourLayer.Visibility = Visibility.Collapsed;
    }
}

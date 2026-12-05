using System.Collections.ObjectModel;
using System.IO;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace WolvesvilleStudio;

internal sealed record RecordedFrame(int FrameIndex, string ImagePath, string ActionType, string Key, int ClientX, int ClientY,
    int EndX, int EndY, int TimestampMs, int ClientW, int ClientH, string Text)
{
    public static RecordedFrame Read(JsonElement body) => new(
        body.GetProperty("frameIndex").GetInt32(), body.GetProperty("imagePath").GetString()!,
        body.GetProperty("actionType").GetString()!, body.GetProperty("key").GetString()!,
        body.GetProperty("clientX").GetInt32(), body.GetProperty("clientY").GetInt32(),
        body.GetProperty("endX").GetInt32(), body.GetProperty("endY").GetInt32(), body.GetProperty("timestampMs").GetInt32(),
        body.GetProperty("clientW").GetInt32(), body.GetProperty("clientH").GetInt32(),
        body.TryGetProperty("text", out var text) ? text.GetString() ?? "" : "");
}

public partial class RecordingExtractorWindow : Window
{
    private sealed record TimelineItem(RecordedFrame Frame, BitmapSource Thumbnail, int Count = 1)
    {
        public string Label => $"#{Frame.FrameIndex:000} · {Frame.TimestampMs / 1000.0:F2}s · "
            + (Frame.Text.Length > 0 ? $"Nhập: {Frame.Text}" : Frame.ActionType == "key" ? Frame.Key : Frame.ActionType == "drag" ? "Kéo" : "Bấm")
            + (Count > 1 ? $" ×{Count}" : "");
    }

    private sealed record FrameDraft(Int32Rect Crop, Point? Pixel, string PixelColor, int Recognition, string Value,
        string RegionName, string Name, int Component, int Stage, int StepGroup, int RuleGroup,
        int RuleTrigger, int ExistingSignal, int RuleAction, string NewSignal, string RuleText);

    private readonly PipeServerManager connection;
    private readonly string sessionId;
    private readonly ObservableCollection<TimelineItem> entries = [];
    private readonly Dictionary<int, FrameDraft> drafts = [];
    private RecordedFrame? frame;
    private BitmapSource? bitmap;
    private Point? dragStart;
    private Int32Rect crop;
    private Point? pixel;
    private string pixelColor = "";
    private bool working;
    private bool restoringDraft;

    internal string? LastComponent { get; private set; }

    internal RecordingExtractorWindow(PipeServerManager connection, string sessionId, IEnumerable<RecordedFrame> frames,
        IEnumerable<string> groups, IEnumerable<string> signals)
    {
        this.connection = connection;
        this.sessionId = sessionId;
        InitializeComponent();
        StepGroup.ItemsSource = groups.ToArray();
        StepGroup.SelectedIndex = 0;
        RuleGroup.ItemsSource = StepGroup.Items.Count == 0 ? new[] { "Trích xuất (tạo nhóm mới)" } : StepGroup.ItemsSource;
        RuleGroup.SelectedIndex = 0;
        ExistingRuleSignal.ItemsSource = signals.ToArray();
        ExistingRuleSignal.SelectedIndex = 0;
        UpdateStepFields();
        Closing += (_, e) => e.Cancel = working;
        foreach (var entry in frames)
            entries.Add(new(entry, Load(entry, 156)));
        Timeline.ItemsSource = entries;
        if (entries.Count > 0)
            Timeline.SelectedIndex = 0;
    }

    private BitmapImage Load(RecordedFrame item, int width = 0)
    {
        if (!Regex.IsMatch(sessionId, "^[a-f0-9]{32}$") || item.ImagePath != $"Recordings/{sessionId}/frame_{item.FrameIndex:000}.png")
            throw new InvalidDataException("Đường dẫn khung hình không hợp lệ.");
        using var stream = File.OpenRead(connection.RecordingPath(item.ImagePath));
        var image = new BitmapImage();
        image.BeginInit();
        image.CacheOption = BitmapCacheOption.OnLoad;
        image.StreamSource = stream;
        image.DecodePixelWidth = width;
        image.EndInit();
        image.Freeze();
        return image;
    }

    private void SelectFrame(object sender, SelectionChangedEventArgs args)
    {
        var selected = Timeline.SelectedItems.Cast<TimelineItem>().ToArray();
        var item = args.AddedItems.OfType<TimelineItem>().LastOrDefault()
            ?? selected.FirstOrDefault(candidate => candidate.Frame.FrameIndex == frame?.FrameIndex)
            ?? selected.FirstOrDefault();
        if (item?.Frame.FrameIndex == frame?.FrameIndex && frame is not null)
        {
            UpdateTimelineStatus();
            return;
        }
        if (frame is not null && bitmap is not null)
            drafts[frame.FrameIndex] = ReadDraft();
        if (item is null)
        {
            frame = null;
            bitmap = null;
            FrameImage.Source = null;
            ClickMarker.Visibility = DragMarker.Visibility = Selection.Visibility = PixelMarker.Visibility = Visibility.Collapsed;
            CanvasStatus.Text = "Chọn một khung hình trong timeline.";
            UpdateTimelineStatus();
            return;
        }
        frame = item.Frame;
        try
        {
            bitmap = Load(frame);
            if (bitmap.PixelWidth != frame.ClientW || bitmap.PixelHeight != frame.ClientH)
                throw new InvalidDataException("Độ phân giải ảnh khác với bản ghi.");
            FrameImage.Source = bitmap;
            ImageCanvas.Width = FrameImage.Width = frame.ClientW;
            ImageCanvas.Height = FrameImage.Height = frame.ClientH;
            var diameter = Math.Max(14, frame.ClientW / 65.0);
            ClickMarker.Width = ClickMarker.Height = PixelMarker.Width = PixelMarker.Height = diameter;
            ClickMarker.StrokeThickness = PixelMarker.StrokeThickness = Math.Max(2, diameter / 8);
            PlaceMarker(ClickMarker, frame.ClientX, frame.ClientY, frame.ActionType != "key");
            DragMarker.X1 = frame.ClientX;
            DragMarker.Y1 = frame.ClientY;
            DragMarker.X2 = frame.EndX;
            DragMarker.Y2 = frame.EndY;
            DragMarker.StrokeThickness = diameter / 5;
            DragMarker.Visibility = frame.ActionType == "drag" ? Visibility.Visible : Visibility.Collapsed;
            RestoreDraft(drafts.GetValueOrDefault(frame.FrameIndex) ?? DefaultDraft(frame));
        }
        catch (Exception ex) { Result.Text = ex.Message; bitmap = null; }
        UpdateTimelineStatus();
    }

    private FrameDraft DefaultDraft(RecordedFrame source)
    {
        var suffix = $"{sessionId[..6]}-{source.FrameIndex:000}";
        return new(default, null, "", 0, $"rec-{suffix}.png", $"rec-{suffix}", $"Bước ghi {source.FrameIndex:000}",
            0, 0, StepGroup.Items.Count > 0 ? 0 : -1, 0, 0, ExistingRuleSignal.Items.Count > 0 ? 0 : -1, 0, "", source.Text);
    }

    private FrameDraft ReadDraft() => new(crop, pixel, pixelColor, Recognition.SelectedIndex, RecognitionValue.Text,
        RegionName.Text, ComponentName.Text, Component.SelectedIndex, Stage.SelectedIndex, StepGroup.SelectedIndex,
        RuleGroup.SelectedIndex, RuleTrigger.SelectedIndex, ExistingRuleSignal.SelectedIndex, RuleAction.SelectedIndex,
        NewRuleSignal.Text, RuleText.Text);

    private void RestoreDraft(FrameDraft draft)
    {
        restoringDraft = true;
        try
        {
            pixel = draft.Pixel;
            pixelColor = draft.PixelColor;
            Recognition.SelectedIndex = draft.Recognition;
            RegionName.Text = draft.RegionName;
            ComponentName.Text = draft.Name;
            Component.SelectedIndex = draft.Component;
            Stage.SelectedIndex = draft.Stage;
            StepGroup.SelectedIndex = draft.StepGroup;
            RuleGroup.SelectedIndex = draft.RuleGroup;
            RuleTrigger.SelectedIndex = draft.RuleTrigger;
            ExistingRuleSignal.SelectedIndex = draft.ExistingSignal;
            RuleAction.SelectedIndex = draft.RuleAction;
            NewRuleSignal.Text = draft.NewSignal;
            RuleText.Text = draft.RuleText;
            if (draft.Crop.Width > 0)
                SetCrop(draft.Crop);
            else
                SuggestRegion(this, new RoutedEventArgs());
            UpdateRecognition();
            RecognitionValue.Text = draft.Value;
            UpdateStepFields();
        }
        finally { restoringDraft = false; }
    }

    private void UpdateTimelineStatus()
    {
        var count = Timeline.SelectedItems.Count;
        ApplyToSelected.Visibility = count > 1 ? Visibility.Visible : Visibility.Collapsed;
        EditingFrame.Text = frame is null ? "Chọn một bước để xem." : $"Đang sửa #{frame.FrameIndex:000} · Đã chọn {count} bước";
    }

    private void ApplySettingsToSelected(object sender, RoutedEventArgs e)
    {
        if (working || frame is null || bitmap is null || Timeline.SelectedItems.Count < 2)
            return;
        var source = ReadDraft();
        foreach (var item in Timeline.SelectedItems.Cast<TimelineItem>().Where(item => item.Frame.FrameIndex != frame.FrameIndex))
        {
            var target = drafts.GetValueOrDefault(item.Frame.FrameIndex) ?? DefaultDraft(item.Frame);
            var value = source.Recognition switch
            {
                1 => source.Value,
                _ when source.Recognition == target.Recognition => target.Value,
                0 => DefaultDraft(item.Frame).Value,
                _ => ""
            };
            drafts[item.Frame.FrameIndex] = target with { Recognition = source.Recognition, Value = value,
                Component = source.Component, Stage = source.Stage, StepGroup = source.StepGroup, RuleGroup = source.RuleGroup,
                RuleTrigger = source.RuleTrigger, ExistingSignal = source.ExistingSignal, RuleAction = source.RuleAction,
                Pixel = source.Recognition == 2 ? target.Pixel : null,
                PixelColor = source.Recognition == 2 ? target.PixelColor : "" };
        }
        Result.Text = $"Đã áp dụng cài đặt chung cho {Timeline.SelectedItems.Count} bước. Bấm Tạo thành phần trên từng bước để lưu vào kịch bản.";
    }

    private void DeleteSteps(object sender, RoutedEventArgs e)
    {
        if (working) return;
        foreach (var item in Timeline.SelectedItems.Cast<TimelineItem>().ToArray())
            entries.Remove(item);
        if (entries.Count > 0)
            Timeline.SelectedIndex = 0;
    }

    private void MergeSteps(object sender, RoutedEventArgs e)
    {
        if (working) return;
        var selected = Timeline.SelectedItems.Cast<TimelineItem>().OrderBy(item => entries.IndexOf(item)).ToArray();
        if (selected.Length < 2 || selected.Skip(1).Where((item, i) =>
            entries.IndexOf(item) != entries.IndexOf(selected[0]) + i + 1 || !SameAction(selected[0].Frame, item.Frame)).Any())
        {
            Result.Text = "Chọn từ hai bước liên tiếp có cùng thao tác và vị trí để gộp.";
            return;
        }
        var first = entries.IndexOf(selected[0]);
        foreach (var item in selected)
            entries.Remove(item);
        entries.Insert(first, selected[0] with { Count = selected.Sum(item => item.Count) });
        Timeline.SelectedIndex = first;
    }

    private static bool SameAction(RecordedFrame a, RecordedFrame b) =>
        a.ActionType == b.ActionType && a.Key == b.Key && a.Text == b.Text && a.ClientW == b.ClientW && a.ClientH == b.ClientH
        && Math.Abs(a.ClientX - b.ClientX) <= 6 && Math.Abs(a.ClientY - b.ClientY) <= 6
        && Math.Abs(a.EndX - b.EndX) <= 6 && Math.Abs(a.EndY - b.EndY) <= 6;

    private void SuggestRegion(object sender, RoutedEventArgs e)
    {
        if (frame is null || bitmap is null || working)
            return;
        var wide = RegionPreset.SelectedIndex == 1;
        var center = frame.ActionType == "key" ? new Point(frame.ClientW / 2, frame.ClientH / 2) : new Point(frame.ClientX, frame.ClientY);
        var w = Math.Min(wide ? 160 : 80, frame.ClientW);
        var h = Math.Min(wide ? 50 : 80, frame.ClientH);
        SetCrop(new Int32Rect(Math.Clamp((int)center.X - w / 2, 0, frame.ClientW - w),
            Math.Clamp((int)center.Y - h / 2, 0, frame.ClientH - h), w, h));
    }

    private void StartSelection(object sender, MouseButtonEventArgs e)
    {
        if (frame is null || bitmap is null || working)
            return;
        dragStart = e.GetPosition(ImageCanvas);
        ImageCanvas.CaptureMouse();
    }

    private void MoveSelection(object sender, MouseEventArgs e)
    {
        if (dragStart is Point start && frame is not null && e.LeftButton == MouseButtonState.Pressed
            && (e.GetPosition(ImageCanvas) - start).Length > 3)
            SetCrop(RegionBetween(start, e.GetPosition(ImageCanvas)));
    }

    private void EndSelection(object sender, MouseButtonEventArgs e)
    {
        if (dragStart is not Point start || frame is null || bitmap is null)
            return;
        dragStart = null;
        ImageCanvas.ReleaseMouseCapture();
        var point = e.GetPosition(ImageCanvas);
        if ((point - start).Length > 3)
            SetCrop(RegionBetween(start, point));
        else if (Recognition.SelectedIndex == 2)
        {
            var x = Math.Clamp((int)point.X, 0, frame.ClientW - 1);
            var y = Math.Clamp((int)point.Y, 0, frame.ClientH - 1);
            if (x < crop.X || x >= crop.X + crop.Width || y < crop.Y || y >= crop.Y + crop.Height)
                SetCrop(new Int32Rect(x, y, 1, 1));
            var color = new FormatConvertedBitmap(bitmap, PixelFormats.Bgra32, null, 0);
            byte[] colorBytes = new byte[4];
            color.CopyPixels(new Int32Rect(x, y, 1, 1), colorBytes, 4, 0);
            pixel = new Point(x, y);
            pixelColor = $"#{colorBytes[2]:X2}{colorBytes[1]:X2}{colorBytes[0]:X2}";
            ShowPixel();
        }
    }

    private Int32Rect RegionBetween(Point a, Point b)
    {
        var left = Math.Clamp((int)Math.Floor(Math.Min(a.X, b.X)), 0, frame!.ClientW - 1);
        var top = Math.Clamp((int)Math.Floor(Math.Min(a.Y, b.Y)), 0, frame.ClientH - 1);
        var right = Math.Clamp((int)Math.Ceiling(Math.Max(a.X, b.X)), left + 1, frame.ClientW);
        var bottom = Math.Clamp((int)Math.Ceiling(Math.Max(a.Y, b.Y)), top + 1, frame.ClientH);
        return new(left, top, right - left, bottom - top);
    }

    private void SetCrop(Int32Rect area)
    {
        crop = area;
        Canvas.SetLeft(Selection, area.X);
        Canvas.SetTop(Selection, area.Y);
        Selection.Width = area.Width;
        Selection.Height = area.Height;
        Selection.StrokeThickness = Math.Max(2, frame!.ClientW / 500.0);
        Selection.Visibility = Visibility.Visible;
        CanvasStatus.Text = $"{frame.ClientW} × {frame.ClientH} · Vùng ({area.X}, {area.Y}) · {area.Width} × {area.Height}";
        if (Recognition.SelectedIndex == 2)
            ShowPixel();
    }

    private void ShowPixel()
    {
        var available = pixel is Point p && p.X >= crop.X && p.X < crop.X + crop.Width && p.Y >= crop.Y && p.Y < crop.Y + crop.Height;
        var point = pixel.GetValueOrDefault();
        PlaceMarker(PixelMarker, point.X, point.Y, available);
        RecognitionValue.Text = available ? $"{point.X - crop.X:0},{point.Y - crop.Y:0},{pixelColor},0" : "";
    }

    private static void PlaceMarker(FrameworkElement marker, double x, double y, bool show)
    {
        Canvas.SetLeft(marker, x - marker.Width / 2);
        Canvas.SetTop(marker, y - marker.Height / 2);
        marker.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
    }

    private void RecognitionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (ValueCaption is not null && frame is not null && !restoringDraft)
            UpdateRecognition();
    }

    private void UpdateRecognition()
    {
        ValueCaption.Text = Recognition.SelectedIndex switch { 1 => "Biểu thức Regex", 2 => "X,Y,#HEX,dung sai", _ => "Tên ảnh PNG" };
        OcrButton.Visibility = Recognition.SelectedIndex == 1 ? Visibility.Visible : Visibility.Collapsed;
        PixelMarker.Visibility = Visibility.Collapsed;
        if (Recognition.SelectedIndex == 2)
            ShowPixel();
        else
            RecognitionValue.Text = Recognition.SelectedIndex == 0 ? "rec-" + sessionId[..6] + $"-{frame!.FrameIndex:000}.png" : "";
    }

    private void ComponentChanged(object sender, SelectionChangedEventArgs e)
    {
        if (StepHint is not null && IsInitialized)
            UpdateStepFields();
    }

    private void UpdateStepFields()
    {
        var groupStep = Component.SelectedIndex == 3;
        var rule = Component.SelectedIndex == 2;
        var trigger = RuleTrigger.SelectedIndex;
        RuleOptions.Visibility = rule ? Visibility.Visible : Visibility.Collapsed;
        RuleTextFields.Visibility = rule && RuleAction.SelectedIndex == 2 ? Visibility.Visible : Visibility.Collapsed;
        RecognitionFields.Visibility = rule && trigger == 2 ? Visibility.Collapsed : Visibility.Visible;
        SignalOptions.Visibility = trigger == 0 ? Visibility.Collapsed : Visibility.Visible;
        NewRuleSignal.Visibility = trigger == 1 ? Visibility.Visible : Visibility.Collapsed;
        ExistingRuleSignal.Visibility = trigger == 2 ? Visibility.Visible : Visibility.Collapsed;
        var setup = Component.SelectedIndex == 0 || groupStep;
        Stage.Visibility = groupStep || !setup ? Visibility.Collapsed : Visibility.Visible;
        StepGroup.Visibility = groupStep ? Visibility.Visible : Visibility.Collapsed;
        StepHint.Visibility = setup ? Visibility.Visible : Visibility.Collapsed;
        StepHint.Text = groupStep && StepGroup.Items.Count == 0
            ? "Chưa có nhóm. Tạo nhóm trong Thiết kế Kịch bản trước khi xuất bước nhóm."
            : groupStep ? "Bước sẽ hiện trong nhóm đã chọn. Dùng Chạy thử nhóm để chạy các bước theo thứ tự."
            : "Xác nhận về phòng và Dấu hiệu màn chính chỉ nhận diện, không bấm.";
    }

    private object RegionBody() => new { x = crop.X, y = crop.Y, width = crop.Width, height = crop.Height };

    private async void TestOcr(object sender, RoutedEventArgs e)
    {
        if (frame is null || crop.Width == 0 || working)
            return;
        await RunRequest(async token =>
        {
            var reply = await connection.SendAsync("TEST_OCR_IMAGE", new { sessionId, frameIndex = frame.FrameIndex, region = RegionBody() }, token);
            var lines = reply.GetProperty("lines").EnumerateArray().Select(x => x.GetString()?.Trim())
                .Where(line => !string.IsNullOrWhiteSpace(line)).ToArray();
            if (lines.Length == 0)
            {
                Result.Text = "OCR chưa đọc được chữ trong vùng này.";
                return;
            }
            RecognitionValue.Text = "i)^\\s*" + Regex.Escape(lines[0]!) + "\\s*$";
            Result.Text = "OCR đọc: " + string.Join(" / ", lines);
        });
    }

    private async void CreateComponent(object sender, RoutedEventArgs e)
    {
        if (frame is null || working)
            return;
        var component = Component.SelectedIndex switch { 1 => "transmit", 2 => "rule", 3 => "groupStep", _ => "setup" };
        var ruleTrigger = RuleTrigger.SelectedIndex switch { 1 => "new", 2 => "existing", _ => "direct" };
        var existing = component == "rule" && ruleTrigger == "existing";
        var ruleClick = RuleAction.SelectedIndex == 1;
        var typeText = component == "rule" && RuleAction.SelectedIndex == 2;
        if (typeText && string.IsNullOrWhiteSpace(RuleText.Text))
        {
            Result.Text = "Nhập nội dung cần gõ.";
            return;
        }
        if (!existing && crop.Width == 0)
        {
            Result.Text = "Khoanh vùng nhận diện trên ảnh trước khi tạo.";
            return;
        }
        if (existing && ExistingRuleSignal.SelectedItem is not string)
        {
            Result.Text = "Chọn tín hiệu có sẵn hoặc đổi cách kích hoạt luật.";
            return;
        }
        var isStep = component is "setup" or "groupStep";
        var stage = component == "groupStep" ? 6 : Stage.SelectedIndex + 1;
        var group = StepGroup.SelectedItem as string ?? "";
        if (component == "groupStep" && group.Length == 0)
        {
            Result.Text = "Chọn nhóm cho bước này.";
            return;
        }
        if (frame.ActionType == "key" && (component == "rule" ? ruleClick : isStep && stage is not (4 or 5)))
        {
            Result.Text = "Khung phím dùng để xem nhận diện. Chọn khung bấm hoặc kéo để xuất thao tác Click.";
            return;
        }
        var open = OpenAfterCreate.IsChecked == true;
        var exported = false;
        if (isStep && (stage is 2 or 4 or 5) && Stage.SelectedItem is ComboBoxItem { Content: string stageName })
            if (MessageBox.Show(this, $"Tạo bước {stageName}? Nếu đã có bước ở giai đoạn này, Studio sẽ thay thế bước đó.",
                stageName, MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK)
                return;
        await RunRequest(async token =>
        {
            var recognition = Recognition.SelectedIndex switch { 1 => "ocr", 2 => "pixel", _ => "image" };
            if (!existing)
                RegionName.Text = Regex.Replace(RegionName.Text.Trim(), @"[\t\p{Zs}]+", "-").ToLowerInvariant();
            if (!existing && recognition == "image")
            {
                var file = Regex.Replace(RecognitionValue.Text.Trim(), @"[\t\p{Zs}]+", "-").ToLowerInvariant();
                RecognitionValue.Text = file.Length > 0 && !file.Contains('.') ? file + ".png" : file;
            }
            var reply = await connection.ImportRecordingAsync(new { sessionId, frameIndex = frame.FrameIndex,
                region = RegionBody(), regionName = RegionName.Text.Trim(), recognition, value = RecognitionValue.Text.Trim(),
                name = ComponentName.Text.Trim(), component, stage,
                group = component == "groupStep" ? group : component == "rule" && StepGroup.Items.Count > 0 ? RuleGroup.SelectedItem as string ?? "" : "",
                ruleTrigger, ruleClick, ruleText = typeText ? RuleText.Text : "",
                signalName = existing ? ExistingRuleSignal.SelectedItem as string ?? "" : NewRuleSignal.Text.Trim() }, token);
            LastComponent = component;
            exported = true;
            Result.Text = "Đã tạo " + reply.GetProperty("name").GetString()
                + (component == "rule" ? ". Luật đang tắt để bạn kiểm tra cấu hình." : ".");
        });
        if (open && exported)
            Close();
    }

    private async Task RunRequest(Func<CancellationToken, Task> action)
    {
        working = true;
        var wasEnabled = IsEnabled;
        IsEnabled = false;
        Result.Text = "Đang xử lý…";
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            await action(timeout.Token);
        }
        catch (Exception ex) { Result.Text = ex.Message; }
        finally { working = false; IsEnabled = wasEnabled; }
    }

    private void OpenWorkspace(object sender, RoutedEventArgs e)
    {
        if (!working)
            Close();
    }
}

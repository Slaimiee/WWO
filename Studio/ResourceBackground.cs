using System.IO;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private async Task EditResourceBackground(string file, BitmapSource original)
    {
        if (running || busy || recording || connection is not { } worker)
        {
            ShowNotice("Dừng macro và chờ thao tác hiện tại xong trước khi sửa ảnh.", error: true);
            return;
        }
        if (original.PixelWidth * (long)original.PixelHeight > 4_000_000 || !Regex.IsMatch(file, @"\A[a-zA-Z0-9_-]+\.png\z", RegexOptions.IgnoreCase))
        {
            ShowNotice("Tách nền cần ảnh dưới 4 triệu điểm ảnh và tên PNG chỉ gồm chữ không dấu, số, dấu - hoặc _.", error: true);
            return;
        }

        var source = new FormatConvertedBitmap(original, PixelFormats.Bgra32, null, 0);
        var width = source.PixelWidth;
        var height = source.PixelHeight;
        var stride = width * 4;
        var pixels = new byte[stride * height];
        source.CopyPixels(pixels, stride, 0);
        var editor = new Window { Title = $"Tách nền · {file}", Owner = this, Width = 700, Height = 520,
            MinWidth = 540, MinHeight = 360, WindowStartupLocation = WindowStartupLocation.CenterOwner };
        var layout = new DockPanel { Margin = new Thickness(16) };
        editor.Content = layout;
        var tool = new StackPanel();
        DockPanel.SetDock(tool, Dock.Bottom);
        layout.Children.Add(tool);
        tool.Children.Add(new TextBlock { Text = "Tự nhận nền từ viền ảnh. Bấm vào ảnh gốc để chọn vùng nền khác.", TextWrapping = TextWrapping.Wrap });
        var settings = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 8) };
        tool.Children.Add(settings);
        var tolerance = new Slider { Minimum = 0, Maximum = 120, Value = 24, Width = 160, TickFrequency = 1,
            IsSnapToTickEnabled = true, VerticalAlignment = VerticalAlignment.Center };
        var amount = new TextBlock { Width = 108, VerticalAlignment = VerticalAlignment.Center };
        settings.Children.Add(amount);
        settings.Children.Add(tolerance);
        var automatic = new Button { Content = "Tự chọn nền", Margin = new Thickness(12, 0, 0, 0) };
        settings.Children.Add(automatic);
        var status = new TextBlock { TextWrapping = TextWrapping.Wrap };
        tool.Children.Add(status);
        var save = new Button { Content = "Lưu thành biến thể PNG", HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(0, 8, 0, 0), IsDefault = true };
        tool.Children.Add(save);

        var images = new System.Windows.Controls.Primitives.UniformGrid { Columns = 2, Margin = new Thickness(0, 0, 0, 12) };
        layout.Children.Add(images);
        var raw = AddPane("Ảnh gốc", source);
        var preview = AddPane("Xem trước", null);
        int? seed = null;
        raw.Cursor = Cursors.Cross;
        raw.MouseLeftButtonDown += (_, e) =>
        {
            var point = e.GetPosition(raw);
            seed = Math.Clamp((int)(point.X * width / raw.ActualWidth), 0, width - 1)
                + Math.Clamp((int)(point.Y * height / raw.ActualHeight), 0, height - 1) * width;
            Refresh();
        };
        tolerance.ValueChanged += (_, _) => Refresh();
        automatic.Click += (_, _) => { seed = null; Refresh(); };
        save.Click += (_, _) =>
        {
            try
            {
                var directory = Path.Combine(worker.ResourceDirectory, "Variants", Path.GetFileNameWithoutExtension(file));
                Directory.CreateDirectory(directory);
                var index = ImageSamples(file).Select(sample => sample.Number).DefaultIfEmpty().Max() + 1;
                if (index > 999999999)
                    throw new IOException("Đã hết số thứ tự cho biến thể của ảnh này.");
                var path = Path.Combine(directory, $"{index}.png");
                var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                try
                {
                    using (var stream = new FileStream(temporary, FileMode.CreateNew))
                    {
                        var encoder = new PngBitmapEncoder();
                        encoder.Frames.Add(BitmapFrame.Create((BitmapSource)preview.Source));
                        encoder.Save(stream);
                    }
                    File.Move(temporary, path);
                }
                finally { File.Delete(temporary); }
                editor.DialogResult = true;
            }
            catch (Exception ex) { status.Text = ex.Message; }
        };
        Refresh();
        if (editor.ShowDialog() == true)
        {
            await ShowPage("control");
            if (setInput.TryGetValue("file", out var select)) select(file);
            ShowNotice($"Đã lưu biến thể tách nền cho {file}.");
        }

        Image AddPane(string title, BitmapSource? image)
        {
            var pane = new DockPanel { Margin = new Thickness(4) };
            var caption = new TextBlock { Text = title, Margin = new Thickness(0, 0, 0, 6) };
            DockPanel.SetDock(caption, Dock.Top);
            pane.Children.Add(caption);
            var view = new Image { Source = image, Width = width, Height = height };
            pane.Children.Add(new Border { Background = Checkerboard(), Child = new Viewbox { Child = view } });
            images.Children.Add(pane);
            return view;
        }

        void Refresh()
        {
            var limit = (int)tolerance.Value;
            amount.Text = $"Dung sai {limit}";
            var cleaned = RemoveEdgeBackground(pixels, width, height, seed, limit, out var removed, out var remaining);
            preview.Source = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgra32, null, cleaned, stride);
            save.IsEnabled = removed > 0 && remaining > 0;
            status.Text = remaining == 0 ? "Toàn bộ ảnh đã trong suốt. Giảm dung sai hoặc chọn lại nền."
                : removed == 0 ? "Chưa tách được phần nền nào." : $"Đã làm trong suốt {removed:N0} điểm ảnh.";
        }
    }

    private static Brush Checkerboard()
    {
        var pattern = new DrawingGroup();
        pattern.Children.Add(new GeometryDrawing(Brushes.White, null, new RectangleGeometry(new Rect(0, 0, 16, 16))));
        pattern.Children.Add(new GeometryDrawing(Brushes.LightGray, null, new RectangleGeometry(new Rect(0, 0, 8, 8))));
        pattern.Children.Add(new GeometryDrawing(Brushes.LightGray, null, new RectangleGeometry(new Rect(8, 8, 8, 8))));
        return new DrawingBrush(pattern) { TileMode = TileMode.Tile, ViewportUnits = BrushMappingMode.Absolute,
            Viewport = new Rect(0, 0, 16, 16) };
    }

    private static byte[] RemoveEdgeBackground(byte[] input, int width, int height, int? seed, int tolerance, out int removed, out int remaining)
    {
        var output = (byte[])input.Clone();
        var count = width * height;
        var edge = Enumerable.Range(0, width).Concat(Enumerable.Range(count - width, width))
            .Concat(Enumerable.Range(0, height).SelectMany(y => new[] { y * width, y * width + width - 1 })).ToArray();
        var reference = seed ?? edge.Where(i => input[i * 4 + 3] != 0).GroupBy(i =>
            ((input[i * 4] / 32) << 6) | ((input[i * 4 + 1] / 32) << 3) | (input[i * 4 + 2] / 32))
            .OrderByDescending(group => group.Count()).Select(group => group.First()).FirstOrDefault();
        var queue = new Queue<int>();
        var visited = new bool[count];
        var deleted = 0;
        if (seed is int selected) Enqueue(selected);
        else foreach (var index in edge) Enqueue(index);
        while (queue.TryDequeue(out var index))
        {
            if (index % width > 0) Enqueue(index - 1);
            if (index % width + 1 < width) Enqueue(index + 1);
            if (index >= width) Enqueue(index - width);
            if (index + width < count) Enqueue(index + width);
        }
        removed = deleted;
        remaining = Enumerable.Range(0, count).Count(i => output[i * 4 + 3] != 0);
        return output;

        void Enqueue(int index)
        {
            if (visited[index]) return;
            visited[index] = true;
            var offset = index * 4;
            if (input[offset + 3] != 0)
            {
                var key = reference * 4;
                if (Math.Abs(input[offset] - input[key]) > tolerance || Math.Abs(input[offset + 1] - input[key + 1]) > tolerance
                    || Math.Abs(input[offset + 2] - input[key + 2]) > tolerance) return;
                output[offset + 3] = 0;
                deleted++;
            }
            queue.Enqueue(index);
        }
    }
}

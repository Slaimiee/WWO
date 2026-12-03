using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private sealed record ImageSample(int Number, string Path);

    private IEnumerable<ImageSample> ImageSamples(string file)
    {
        if (connection is null || !Regex.IsMatch(file, "^[^\\\\/:*?\"<>|]+\\.png$", RegexOptions.IgnoreCase))
            yield break;
        var root = connection.ResourceDirectory;
        var primary = Path.Combine(root, file);
        if (File.Exists(primary))
            yield return new ImageSample(0, primary);
        if (!Regex.IsMatch(file, "^[a-z0-9_-]+\\.png$", RegexOptions.IgnoreCase))
            yield break;
        var variants = Path.Combine(root, "Variants", Path.GetFileNameWithoutExtension(file));
        if (!Directory.Exists(variants))
            yield break;
        foreach (var sample in Directory.EnumerateFiles(variants, "*.png")
            .Select(path => (Path: path, Name: Path.GetFileNameWithoutExtension(path)))
            .Where(item => Regex.IsMatch(item.Name, "^[1-9][0-9]{0,8}$"))
            .Select(item => new ImageSample(int.Parse(item.Name, CultureInfo.InvariantCulture), item.Path)).OrderBy(item => item.Number))
            yield return sample;
    }

    private static BitmapSource? ReadPreview(string path, int limit = 0)
    {
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var bitmap = new BitmapImage();
            bitmap.BeginInit();
            bitmap.CacheOption = BitmapCacheOption.OnLoad;
            bitmap.StreamSource = stream;
            bitmap.DecodePixelWidth = limit;
            bitmap.EndInit();
            bitmap.Freeze();
            return bitmap;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException or InvalidOperationException or ArgumentException)
        {
            return null;
        }
    }

    private sealed class PreviewBinding(MainWindow window, bool gallery) : IValueConverter
    {
        public object Convert(object value, Type type, object parameter, CultureInfo culture)
        {
            if (value is not string name)
                return DependencyProperty.UnsetValue;
            if (gallery)
                return (object?)window.PreviewTip(name) ?? DependencyProperty.UnsetValue;
            var sample = window.ImageSamples(name).FirstOrDefault();
            return sample is null ? DependencyProperty.UnsetValue : (object?)ReadPreview(sample.Path, 72) ?? DependencyProperty.UnsetValue;
        }

        public object ConvertBack(object value, Type type, object parameter, CultureInfo culture) => Binding.DoNothing;
    }

    private DataTemplate AssetTemplate(string path, string label)
    {
        var row = new FrameworkElementFactory(typeof(StackPanel));
        row.SetValue(StackPanel.OrientationProperty, Orientation.Horizontal);
        row.SetBinding(FrameworkElement.ToolTipProperty, new Binding(path) { Converter = new PreviewBinding(this, true) });
        var thumb = new FrameworkElementFactory(typeof(Image));
        thumb.SetValue(FrameworkElement.WidthProperty, 36d);
        thumb.SetValue(FrameworkElement.HeightProperty, 36d);
        thumb.SetValue(FrameworkElement.MarginProperty, new Thickness(0, 0, 8, 0));
        thumb.SetBinding(Image.SourceProperty, new Binding(path) { Converter = new PreviewBinding(this, false) });
        row.AppendChild(thumb);
        var text = new FrameworkElementFactory(typeof(TextBlock));
        text.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        text.SetBinding(TextBlock.TextProperty, new Binding(label));
        row.AppendChild(text);
        return new DataTemplate { VisualTree = row };
    }

    private void DecorateAssetPicker(ComboBox picker)
    {
        if (picker.Items.Cast<string>().Any(item => item.EndsWith(".png", StringComparison.OrdinalIgnoreCase)))
            picker.ItemTemplate = AssetTemplate(".", ".");
    }

    private ToolTip? PreviewTip(string file)
    {
        if (!ImageSamples(file).Any())
            return null;
        var tip = new ToolTip { MinWidth = 160, MaxWidth = 420 };
        tip.Opened += (_, _) => tip.Content = SampleGrid(file, false);
        tip.Closed += (_, _) => tip.Content = null;
        return tip;
    }

    private void AttachAssetPreview(Border tile, string file)
    {
        var sample = ImageSamples(file).FirstOrDefault();
        if (sample is null)
            return;
        tile.Tag = tile.ToolTip = PreviewTip(file);
        if (tile.Child is Panel body && ReadPreview(sample.Path, 72) is { } preview)
            body.Children.Add(new Image { Source = preview, Width = 36, Height = 36, HorizontalAlignment = HorizontalAlignment.Left,
                ToolTip = PreviewTip(file) });
    }

    private FrameworkElement AssetGallery(FrameworkElement imageField)
    {
        var gallery = new ScrollViewer { MaxHeight = 236, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        void Update() => gallery.Content = SampleGrid(inputs["file"](), true);
        imageField.AddHandler(TextBox.TextChangedEvent, new TextChangedEventHandler((_, _) => Update()));
        gallery.Loaded += (_, _) => Update();
        return gallery;
    }

    private WrapPanel SampleGrid(string file, bool allowDelete)
    {
        var panel = new WrapPanel();
        foreach (var sample in ImageSamples(file))
        {
            var card = new StackPanel { Width = 116, Margin = new Thickness(3) };
            var photo = ReadPreview(sample.Path);
            if (photo is not null)
                card.Children.Add(new Image { Source = photo, Width = 108, Height = 80, Stretch = Stretch.Uniform });
            var label = sample.Number == 0 ? "Mẫu gốc" : $"Mẫu {sample.Number}";
            card.Children.Add(new TextBlock { Text = photo is null ? $"{label} · Lỗi đọc" : $"{label} · {photo.PixelWidth} × {photo.PixelHeight} px",
                TextWrapping = TextWrapping.Wrap });
            if (allowDelete)
            {
                var remove = BlockButton("× Xóa mẫu", async () =>
                {
                    if (busy || running || connection is null)
                        return;
                    try
                    {
                        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                        await connection.SendAsync("DELETE_IMAGE_SAMPLE", new { file, number = sample.Number }, timeout.Token);
                        await ShowPage("control");
                        if (setInput.TryGetValue("file", out var selectFile))
                            selectFile(file);
                        ShowNotice($"Đã chuyển {label.ToLowerInvariant()} của {file} vào Thùng rác.");
                    }
                    catch (Exception ex) { ShowNotice(ex.Message, error: true); }
                });
                remove.IsEnabled = !running;
                card.Children.Add(remove);
            }
            panel.Children.Add(card);
        }
        return panel;
    }
}

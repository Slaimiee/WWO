using System.Drawing.Imaging;
using System.Text.Json.Nodes;

namespace DesktopBaseline;

internal sealed class AssetScene : IDisposable
{
    private readonly JsonObject regions;
    private readonly string resources;
    private readonly Bitmap? voteScreenshot;
    private readonly Dictionary<string, Bitmap> samples = new(StringComparer.Ordinal);
    private readonly bool showHeading;

    internal AssetScene(string profile, bool showHeading)
    {
        this.showHeading = showHeading;
        regions = ReadProfile(profile)["scenario"]!["regions"]!.AsObject();
        resources = Path.Combine(profile, "Resources");
        var phase = regions["phase"]!;
        Size = new Size((int)phase["clientW"]!, (int)phase["clientH"]!);
        if (Environment.GetEnvironmentVariable("WOLVESVILLE_TEST_VOTE_IMAGE") is { Length: > 0 } screenshot)
            voteScreenshot = new Bitmap(screenshot);
    }

    internal Size Size { get; }

    internal void SaveFrame(string folder, string screen)
    {
        using var bitmap = new Bitmap(Size.Width, Size.Height);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            graphics.Clear(Color.White);
            Draw(graphics, screen);
        }
        bitmap.Save(Path.Combine(folder, $"fixture-{screen.ToLowerInvariant().Replace(' ', '-')}.png"), ImageFormat.Png);
    }

    internal static void CopyProfile(string output)
    {
        var root = new DirectoryInfo(AppContext.BaseDirectory);
        while (root is not null && !File.Exists(Path.Combine(root.FullName, "wolvesville-studio-engine.ahk")))
            root = root.Parent;
        if (root is null)
            throw new DirectoryNotFoundException("Could not find the Wolvesville workspace.");
        Directory.CreateDirectory(output);
        File.Copy(Path.Combine(root.FullName, "Wolvesville.Studio.json"), Path.Combine(output, "Wolvesville.Studio.json"));
        var src = Path.Combine(root.FullName, "Resources");
        foreach (var file in Directory.EnumerateFiles(src, "*.png", SearchOption.AllDirectories))
        {
            var dest = Path.Combine(output, "Resources", Path.GetRelativePath(src, file));
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            File.Copy(file, dest);
        }
    }

    private static JsonObject ReadProfile(string profile) =>
        JsonNode.Parse(File.ReadAllText(Path.Combine(profile, "Wolvesville.Studio.json")))!.AsObject();

    internal Rectangle Region(string name)
    {
        var value = regions[name] ?? throw new KeyNotFoundException($"Profile region missing: {name}");
        return new Rectangle((int)value["x"]!, (int)value["y"]!, (int)value["w"]!, (int)value["h"]!);
    }

    internal string? GetHit(string screen, Point at)
    {
        var target = screen switch
        {
            "Start" => "start-game",
            "Continue" => "continue",
            "Play again" => "play-again",
            "OK" => "ok",
            _ => null
        };
        if (target is not null && Region(target).Contains(at))
            return screen;
        if (screen is "Discussion" or "Voting" or "Voting hand" or "Voting confirmed" or "Voting hidden digit" or "Voting real" or "Couple discussion" or "Role card")
            for (var i = 1; i <= 4; i++)
                if (Region($"slot{i}").Contains(at))
                    return $"slot{i}";
        return null;
    }

    internal void Draw(Graphics g, string screen)
    {
        switch (screen)
        {
            case "Start":
                TextIn(g, Region("start-game"), "START", 24);
                break;
            case "Continue":
                DrawSample(g, "continue.png", Region("continue"));
                if (showHeading)
                    DrawSample(g, "result.png", Region("result"));
                break;
            case "Play again":
                DrawSample(g, "play-again.png", Region("play-again"));
                break;
            case "OK":
                DrawSample(g, "ok.png", Region("ok"));
                break;
            case "Role card":
                DrawSample(g, "soi.png", Region("role"));
                break;
            case "Discussion":
            case "Couple discussion":
            case "Voting":
            case "Voting hand":
            case "Voting confirmed":
            case "Voting hidden digit":
            case "Voting real":
                TextIn(g, Region("phase"), screen.StartsWith("Voting", StringComparison.Ordinal) ? "Voting 27s" : "Discussion 27s", 25);
                for (var i = 1; i <= 4; i++)
                    g.DrawRectangle(Pens.LightGray, Region($"slot{i}"));
                var own = Region(screen == "Voting real" ? "selfrole5" : "selfrole1");
                DrawSample(g, "name.png", new Rectangle(own.X, own.Y, own.Width, 40));
                if (screen == "Voting real")
                {
                    var frame = voteScreenshot ?? throw new InvalidOperationException("WOLVESVILLE_TEST_VOTE_IMAGE is required.");
                    var top = frame.Height - Size.Height;
                    for (var index = 1; index <= 16; index++)
                    {
                        var target = Region($"handvote{index}");
                        var x = target.X * frame.Width / Size.Width;
                        var right = target.Right * frame.Width / Size.Width;
                        g.DrawImage(frame, target, new Rectangle(x, top + target.Y, right - x, target.Height), GraphicsUnit.Pixel);
                    }
                    break;
                }
                if (screen is "Voting hand" or "Voting confirmed" or "Voting hidden digit")
                {
                    var hand = Region("handvote2");
                    DrawSample(g, "other_vote.png", hand);
                    if (screen == "Voting hidden digit")
                    {
                        using var skin = new SolidBrush(Color.FromArgb(247, 207, 170));
                        g.FillEllipse(skin, hand.X + 46, hand.Y + 42, 18, 20);
                    }
                    if (screen == "Voting confirmed")
                        DrawSample(g, "vote.png", Region("handvote3"));
                    break;
                }
                if (screen != "Couple discussion")
                    DrawSlotIcon(g, "ingame-role.png", 1, false);
                DrawSlotIcon(g, "ingame-role.png", 2, false);
                if (screen == "Couple discussion")
                    DrawSlotIcon(g, "couple.png", 2, true);
                if (screen == "Voting")
                {
                    DrawSlotIcon(g, "ingame-role.png", 3, false);
                    DrawSample(g, "vote.png", Region("handvote3"));
                }
                break;
        }
    }

    private void DrawSlotIcon(Graphics g, string filename, int index, bool left)
    {
        var slot = Region($"slot{index}");
        var offset = left ? 12 : slot.Width - 84;
        DrawSample(g, filename, new Rectangle(slot.X + offset, slot.Bottom - 72, 72, 72));
    }

    private void DrawSample(Graphics g, string filename, Rectangle area)
    {
        if (!samples.TryGetValue(filename, out var image))
        {
            image = new Bitmap(Path.Combine(resources, filename));
            samples.Add(filename, image);
        }
        // Draw oversized templates over the original search area's center intentionally.
        // The Continue regression must fail when recognition searches only the saved rectangle.
        g.DrawImageUnscaled(image, area.X + (area.Width - image.Width) / 2,
            area.Y + (area.Height - image.Height) / 2);
    }

    private static void TextIn(Graphics g, Rectangle area, string text, int size)
    {
        using var font = new Font("Segoe UI", size, FontStyle.Bold, GraphicsUnit.Pixel);
        using var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
        g.DrawString(text, font, Brushes.Black, area, format);
    }

    public void Dispose()
    {
        voteScreenshot?.Dispose();
        foreach (var image in samples.Values)
            image.Dispose();
    }
}

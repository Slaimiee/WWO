using System.Drawing.Imaging;
using System.Text.Json;

namespace DesktopBaseline;

internal sealed class Fixture : Form
{
    internal static readonly Size ReferenceSize = new(720, 500);
    internal static readonly Rectangle Primary = new(240, 110, 240, 55);
    internal static readonly Rectangle Gate = new(18, 16, 100, 36);
    internal static readonly Rectangle ReportRole = new(530, 70, 155, 46);
    internal static readonly Rectangle ReportTitle = new(225, 34, 270, 58);
    internal static readonly Point ReportMarker = new(28, 455);
    internal static readonly Rectangle StopGate = new(550, 16, 100, 36);
    internal static readonly Rectangle Role = new(18, 66, 110, 38);
    internal static readonly Rectangle Phase = new(200, 18, 320, 64);
    internal static readonly Rectangle KeyTarget = new(20, 370, 130, 45);
    internal static readonly Rectangle[] Slots = [new(190, 210, 155, 230), new(365, 210, 155, 230)];
    internal static readonly string[] Screens = ["Play", "Custom", "Create", "Start", "Continue", "Play again", "OK"];
    private static readonly Color[] Colors = [Color.RoyalBlue, Color.Teal, Color.Indigo, Color.SeaGreen,
        Color.DarkSlateBlue, Color.RosyBrown, Color.DarkMagenta, Color.DarkOliveGreen, Color.SaddleBrown];
    private static readonly Dictionary<string, string> Next = new()
    {
        ["Play"] = "Custom", ["Custom"] = "Create", ["Create"] = "Start", ["Start"] = "Discussion",
        ["Continue"] = "Play again", ["Play again"] = "OK", ["OK"] = "Start"
    };

    private readonly int sizePercent;
    private readonly bool holdStart;
    private bool holdContinue;
    private bool stopGate;
    private int seconds = 27;
    private string reportRole = "Priest";
    private readonly string? reportRoot = Environment.GetEnvironmentVariable("WOLVESVILLE_TEST_REPORTS");
    private readonly AssetScene? assetScene;
    private string chat = "";
    private Form? cover;
    private string screen;
    private bool gate;
    private string reportOutcome = "Victory";

    private Fixture(string title, string initial, int sizePercent, bool holdStart, bool gate, AssetScene? assetScene)
    {
        this.sizePercent = sizePercent;
        this.holdStart = holdStart;
        this.gate = gate;
        this.assetScene = assetScene;
        screen = initial;
        Text = title;
        AutoScaleMode = AutoScaleMode.None;
        if (assetScene is not null)
        {
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            Location = Screen.PrimaryScreen!.Bounds.Location;
            ClientSize = assetScene.Size;
        }
        else
        {
            ClientSize = new Size(ReferenceSize.Width * sizePercent / 100, ReferenceSize.Height * sizePercent / 100);
            StartPosition = FormStartPosition.CenterScreen;
        }
        BackColor = Color.White;
        DoubleBuffered = true;
    }

    internal static void Run(string[] args)
    {
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        using var assets = args.Length >= 7 ? new AssetScene(args[5], args[6] == "1") : null;
        using var form = new Fixture(args[0], args[1], int.Parse(args[2]), args[3] == "1", args[4] == "1", assets);
        form.Shown += (_, _) =>
        {
            form.Update();
            if (args.Length == 6)
            {
                using var preview = new Bitmap(form.ClientSize.Width, form.ClientSize.Height);
                using (var graphics = Graphics.FromImage(preview))
                {
                    graphics.Clear(form.BackColor);
                    form.OnPaint(new PaintEventArgs(graphics, form.ClientRectangle));
                }
                preview.Save(Path.Combine(args[5], "fixture-initial.png"), ImageFormat.Png);
            }
            form.Report("ready", form.Handle.ToInt64().ToString());
            _ = Task.Run(form.ReadCommands);
        };
        Application.Run(form);
    }

    private void ReadCommands()
    {
        while (Console.ReadLine() is { } command)
        {
            Invoke(() =>
            {
                if (command == "cover")
                {
                    cover ??= new Form { Text = "Fixture cover", Bounds = Bounds, StartPosition = FormStartPosition.Manual,
                        BackColor = Color.Black, TopMost = true, ShowInTaskbar = false };
                    cover.Show();
                    cover.Activate();
                }
                else if (command.StartsWith("gate=", StringComparison.Ordinal))
                    gate = command == "gate=1";
                else if (command.StartsWith("stop-gate=", StringComparison.Ordinal))
                    stopGate = command == "stop-gate=1";
                else if (command.StartsWith("seconds=", StringComparison.Ordinal))
                    seconds = int.Parse(command.AsSpan(8));
                else if (command.StartsWith("role=", StringComparison.Ordinal))
                    reportRole = command[5..];
                else if (command.StartsWith("outcome=", StringComparison.Ordinal))
                    reportOutcome = command[8..];
                else if (command == "hold-continue")
                    holdContinue = true;
                else
                    screen = command;
                Invalidate();
                Update();
                Report("set", command);
            });
        }
        if (!IsDisposed)
            BeginInvoke(Close);
    }

    private void Report(string kind, string value) => Console.WriteLine(JsonSerializer.Serialize(new { kind, value, screen }));

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        var point = new Point(e.X * 100 / sizePercent, e.Y * 100 / sizePercent);
        if (screen == "Plain custom" && Primary.Contains(point))
        {
            Report("click", "Plain custom");
            return;
        }
        if (assetScene is not null)
        {
            var hit = assetScene.GetHit(screen, point);
            if (hit is null)
                return;
            Report("click", hit);
            if (Next.TryGetValue(screen, out var assetNext))
            {
                screen = screen == "Start" && holdStart ? "Loading" : assetNext;
                Invalidate();
                Update();
            }
            return;
        }
        if (Primary.Contains(point) && Next.TryGetValue(screen, out var next))
        {
            Report("click", screen);
            screen = (screen == "Start" && holdStart) || (screen == "Continue" && holdContinue)
                ? "Loading" : next;
            Invalidate();
            Update();
        }
        else if (KeyTarget.Contains(point))
            Report("click", "discussion-target");
        else
        {
            for (var i = 0; i < Slots.Length; i++)
                if (Slots[i].Contains(point))
                    Report("click", $"slot{i + 1}");
        }
    }

    protected override void WndProc(ref Message message)
    {
        const int wmChar = 0x0102;
        if (assetScene is not null && message.Msg == wmChar)
        {
            var character = (char)message.WParam;
            if (character == '\r' && chat.Length != 0)
            {
                Report("chat", chat);
                chat = "";
            }
            else if (!char.IsControl(character))
                chat += character;
        }
        base.WndProc(ref message);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        var g = e.Graphics;
        if (assetScene is not null)
        {
            assetScene.Draw(g, screen);
            return;
        }
        var ratio = sizePercent / 100f;
        g.ScaleTransform(ratio, ratio);
        if (screen == "Plain custom")
            g.FillRectangle(Brushes.Teal, Primary);
        if (Array.IndexOf(Screens, screen) is var button && button >= 0)
            DrawBadge(g, Primary, screen, Colors[button]);
        if (gate)
            DrawBadge(g, Gate, "READY", Colors[7]);
        if (stopGate)
            DrawBadge(g, StopGate, "READY", Colors[7]);
        if (reportRoot is not null)
        {
            g.FillRectangle(Brushes.DeepSkyBlue, ReportMarker.X, ReportMarker.Y, 12, 12);
            if (screen is "Discussion" or "Voting")
                DrawLabel(g, ReportRole, reportRole, 28);
            if (screen == "Continue")
                DrawLabel(g, ReportTitle, reportOutcome, 32);
        }
        if (screen is "Discussion" or "Voting" or "Missing timer")
        {
            DrawBadge(g, Role, "WOLF", Colors[8]);
            if (screen != "Missing timer")
                DrawLabel(g, Phase, $"{screen} {seconds}s", 29);
            DrawLabel(g, KeyTarget, "M target", 17);
            for (var i = 0; i < Slots.Length; i++)
            {
                var slot = Slots[i];
                g.DrawRectangle(Pens.Gray, slot);
                DrawLabel(g, new Rectangle(slot.X, slot.Y, slot.Width, 35), $"Slot {i + 1}", 18);
                DrawHand(g, HandRegion(i), i == 0 ? "5" : "2");
                DrawLabel(g, VoteRegion(i), i == 0 ? "2" : "4", 24);
            }
        }
    }

    internal static Rectangle VoteRegion(int index)
    {
        var slot = Slots[index];
        return new Rectangle(slot.X + 57, slot.Y + 145, 50, 60);
    }

    internal static Rectangle HandRegion(int index)
    {
        var slot = Slots[index];
        return new Rectangle(slot.X + 8, slot.Y + 44, 95, 82);
    }

    private static void DrawHand(Graphics g, Rectangle area, string count)
    {
        using var outline = new SolidBrush(Color.LightGray);
        using var skin = new SolidBrush(Color.FromArgb(247, 207, 170));
        using var sleeve = new SolidBrush(Color.FromArgb(153, 159, 186));
        g.FillRectangle(outline, area);
        var saved = g.Save();
        g.TranslateTransform(area.X + 32, area.Y + 30);
        g.RotateTransform(42);
        g.FillRectangle(Brushes.White, -19, -15, 65, 30);
        g.FillRectangle(sleeve, -12, -10, 24, 20);
        g.FillEllipse(skin, 10, -10, 38, 26);
        DrawLabel(g, new Rectangle(10, -11, 26, 28), count, 18);
        g.Restore(saved);
    }

    internal static string ResourceName(string text) => text.ToLowerInvariant().Replace(' ', '-') + ".png";

    internal static void WriteSamples(string path)
    {
        for (var i = 0; i < Screens.Length; i++)
            WriteSample(path, Screens[i], Primary.Size, Colors[i]);
        WriteSample(path, "READY", Gate.Size, Colors[7]);
        WriteSample(path, "WOLF", Role.Size, Colors[8]);
    }

    private static void WriteSample(string path, string label, Size size, Color color)
    {
        using var bitmap = new Bitmap(size.Width, size.Height, PixelFormat.Format32bppRgb);
        using (var graphics = Graphics.FromImage(bitmap))
            DrawBadge(graphics, new Rectangle(Point.Empty, size), label, color);
        bitmap.Save(Path.Combine(path, ResourceName(label)), ImageFormat.Png);
    }

    private static void DrawBadge(Graphics g, Rectangle area, string label, Color color)
    {
        using var background = new SolidBrush(color);
        g.FillRectangle(background, area);
        using var font = new Font("Segoe UI", 21, FontStyle.Bold, GraphicsUnit.Pixel);
        using var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        g.DrawString(label, font, Brushes.White, area, format);
    }

    private static void DrawLabel(Graphics g, Rectangle area, string label, int size)
    {
        using var font = new Font("Segoe UI", size, FontStyle.Bold, GraphicsUnit.Pixel);
        using var format = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
        g.DrawString(label, font, Brushes.Black, area, format);
    }
}

using System.Text.Json;
using System.Text.RegularExpressions;
using WolvesvilleStudio;

namespace DesktopBaseline;

internal static partial class Program
{
    private static async Task CheckCompleteReport(Session session)
    {
        await session.Clicks("Start");
        await session.Phase("Discussion");
        await Task.Delay(1200);
        await session.Set("role=Gunner");
        await session.Set("Voting");
        await session.Phase("Voting");
        await Task.Delay(800);
        await session.Set("Continue");
        await session.Clicks("Continue");
        using var manifest = await CheckReportCapture(session);
        CheckMatchOutcome(session, "victory");
        var data = manifest.RootElement;
        ReportAssert(data.GetProperty("lobbyMs").GetInt64() > 0, "có thời gian chờ phòng");
        ReportAssert(data.GetProperty("matchMs").GetInt64() >= 1500, "có thời gian trong trận");
        ReportAssert(data.GetProperty("initialRole").GetString()?.Contains("Priest", StringComparison.OrdinalIgnoreCase) == true,
            "nhận vai đầu");
        ReportAssert(data.GetProperty("finalRole").GetString()?.Contains("Gunner", StringComparison.OrdinalIgnoreCase) == true,
            "ghi vai sau khi đổi");
        using var delay = new HeldWebhook();
        using var client = new HttpClient(delay);
        using var cancel = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        var upload = new DiscordReportQueue(session.Reports, client, _ => { })
            .PumpAsync(new Uri("https://example.test/report"), cancel.Token);
        try {
            await delay.Received.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await session.Set("Play again");
            await session.Clicks("Play again", "OK");
            ReportAssert(!upload.IsCompleted, "Play again và OK hoạt động khi Discord vẫn đang chờ phản hồi");
            await session.Clicks("Start");
            await session.Phase("Discussion");
            ReportAssert(!upload.IsCompleted, "worker tiếp tục nhận diện pha trận mới trong khi hàng đợi vẫn chờ");
        }
        finally {
            await cancel.CancelAsync();
            try { await upload; }
            catch (OperationCanceledException) when (cancel.IsCancellationRequested) { }
        }
    }

    private static async Task CheckPartialReport(Session session)
    {
        await session.Phase("Discussion");
        await session.Set("outcome=Defeat");
        await session.Set("Continue");
        await session.Clicks("Continue", "Play again", "OK");
        using var manifest = await CheckReportCapture(session);
        CheckMatchOutcome(session, "defeat");
        var data = manifest.RootElement;
        ReportAssert(data.GetProperty("lobbyMs").ValueKind == JsonValueKind.Null
            && data.GetProperty("matchMs").ValueKind == JsonValueKind.Null, "vào giữa trận giữ thời gian không xác định");
    }

    private static void CheckMatchOutcome(Session session, string result)
    {
        var events = session.Log.MatchOutcomes.ToArray();
        ReportAssert(events.Length == 2 && events[0].Result == "joined" && events[1].Result == result
            && events[0].MatchId == events[1].MatchId, "kết quả đọc từ ảnh trước Continue, cùng mã trận đã vào");
    }

    private static async Task<JsonDocument> CheckReportCapture(Session session)
    {
        await Session.Wait(() => !session.Log.ReadyReports.IsEmpty, "EVENT_MATCH_REPORT_READY");
        var readyId = session.Log.ReadyReports.Single();
        var path = Directory.EnumerateFiles(session.Reports, "report.json", SearchOption.AllDirectories).Single();
        var directory = Path.GetDirectoryName(path)!;
        using var image = new Bitmap(Path.Combine(directory, "image.png"));
        ReportAssert(image.Size == Fixture.ReferenceSize, "ảnh gồm toàn bộ cửa sổ client");
        ReportAssert(image.GetPixel(Fixture.ReportMarker.X + 4, Fixture.ReportMarker.Y + 4).ToArgb() == Color.DeepSkyBlue.ToArgb(),
            "ảnh chứa dấu ở phần dưới cửa sổ khớp đúng fixture");
        ReportAssert(image.GetPixel(Fixture.Primary.X + 5, Fixture.Primary.Y + 5).ToArgb() == Color.DarkSlateBlue.ToArgb(),
            "ảnh còn nút Continue trước khi chuyển trang");

        var result = JsonDocument.Parse(File.ReadAllText(path));
        var id = result.RootElement.GetProperty("id").GetString()!;
        if (id == readyId && id == Path.GetFileName(directory) && Regex.IsMatch(id, "^[0-9a-f]{32}$")
            && result.RootElement.GetProperty("capturedAtUnixMs").GetInt64() > 0)
            return result;
        result.Dispose();
        throw new InvalidOperationException("Manifest báo cáo thiếu ID ổn định hoặc mốc thời gian.");
    }

    private static void ReportAssert(bool condition, string detail)
    {
        if (!condition)
            throw new InvalidOperationException($"Kiểm tra báo cáo không đạt: {detail}.");
    }

    private sealed class HeldWebhook : HttpMessageHandler
    {
        internal TaskCompletionSource Received { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Received.TrySetResult();
            await Task.Delay(Timeout.InfiniteTimeSpan, token);
            throw new InvalidOperationException("Lượt kiểm tra cần hủy upload đang chờ.");
        }
    }
}

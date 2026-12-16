using System.Drawing.Imaging;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using WolvesvilleStudio;

namespace DesktopBaseline;

internal static partial class Program
{
    private static async Task CheckReportQueue()
    {
        CheckWebhookValidation();
        var root = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), "WolvesvilleReportsTest", Guid.NewGuid().ToString("N"))).FullName;
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        var token = deadline.Token;
        var clock = new ReportTestClock(new DateTimeOffset(2026, 12, 16, 0, 0, 0, TimeSpan.Zero));
        using var http = new HttpClient();
        using var server = new ReportHttpServer();
        var notices = new List<string>();
        DiscordReportQueue OpenQueue() => new(root, http, notices.Add, clock);
        var report = WriteQueuedMatch(root, clock.GetUtcNow());
        var image = Path.Combine(report, "image.png");
        var originalImage = await File.ReadAllBytesAsync(image, token);

        var rateLimit = server.Receive(429, "", token, "Retry-After: 11\r\n");
        await OpenQueue().PumpAsync(server.Endpoint, token);
        var request = await rateLimit;
        CheckDiscordRequest(request, originalImage);
        ReportAssert(File.Exists(image) && File.Exists(Path.Combine(report, "retry.json")), "giữ ảnh và ghi Retry-After khi bị giới hạn");

        clock.Advance(TimeSpan.FromSeconds(10));
        await OpenQueue().PumpAsync(server.Endpoint, token);
        ReportAssert(!server.HasWaitingConnection && File.Exists(image), "khởi động lại vẫn chờ đủ Retry-After");

        clock.Advance(TimeSpan.FromSeconds(1));
        var confirmation = server.Receive(200, """{"id":"12345678"}""", token);
        await OpenQueue().PumpAsync(server.Endpoint, token);
        CheckDiscordRequest(await confirmation, originalImage);
        ReportAssert(File.Exists(Path.Combine(report, "sent.json")) && !File.Exists(image), "xác nhận tin nhắn xóa PNG và giữ biên nhận");
        await File.WriteAllBytesAsync(image, originalImage, token);
        await OpenQueue().PumpAsync(server.Endpoint, token);
        ReportAssert(!server.HasWaitingConnection && !File.Exists(image), "biên nhận sau khởi động lại chặn gửi trùng");

        var failed = WriteQueuedMatch(root, clock.GetUtcNow());
        var rejected = server.Receive(503, "", token);
        await OpenQueue().PumpAsync(server.Endpoint, token);
        await rejected;
        ReportAssert(File.Exists(Path.Combine(failed, "image.png")) && File.Exists(Path.Combine(failed, "retry.json")),
            "HTTP lỗi giữ lại ảnh để gửi lại");
        clock.Advance(TimeSpan.FromSeconds(10));
        var missingId = server.Receive(200, "{}", token);
        await OpenQueue().PumpAsync(server.Endpoint, token);
        await missingId;
        ReportAssert(File.Exists(Path.Combine(failed, "image.png")) && notices.Any(note => note.Contains("tin trùng", StringComparison.Ordinal)),
            "xác nhận thiếu ID để lại ảnh và cảnh báo gửi trùng");

        clock.Advance(TimeSpan.FromHours(24));
        await OpenQueue().PumpAsync(null, token);
        ReportAssert(!Directory.Exists(failed), "quá 24 giờ xóa ảnh lỗi ngay khi không cấu hình webhook");
        WriteQueuedMatch(root, clock.GetUtcNow(), partial: true);
        var partialReport = server.Receive(200, """{"id":"12345679"}""", token);
        await OpenQueue().PumpAsync(server.Endpoint, token);
        using var partialPayload = ReadDiscordPayload(await partialReport);
        var partialText = partialPayload.RootElement.GetProperty("content").GetString()!;
        ReportAssert(partialText.Split("Không xác định", StringSplitOptions.None).Length == 4,
            "báo cáo thiếu dữ liệu hiển thị không xác định cho từng mục");
        ReportAssert(notices.All(note => !note.Contains("private-fixture-token", StringComparison.Ordinal)),
            "thông báo không lộ URL bí mật");
        await CheckReportBacklog(root, clock, server.Endpoint, token);
        await CheckSessionOverview(Path.Combine(root, "overview-check"), clock, http, token);
        Console.WriteLine("PASS REPORT-QUEUE: webhook validation, multipart PNG, 429, restart, backoff, deduplication, 24h expiry.");
    }

    private static async Task CheckSessionOverview(string root, ReportTestClock clock, HttpClient http, CancellationToken token)
    {
        var run = Guid.NewGuid().ToString("N");
        var one = Guid.NewGuid().ToString("N");
        var two = Guid.NewGuid().ToString("N");
        var three = Guid.NewGuid().ToString("N");
        using var server = new ReportHttpServer();
        using (var journal = new SessionOverviewJournal(root, clock))
        {
            journal.LoadInterval();
            ReportAssert(journal.IntervalMinutes == 30, "mặc định gửi tổng quan sau 30 phút thực chạy");
            journal.ObserveRun(run, "running");
            foreach (var match in new[] { one, one, two, three })
                journal.ObserveMatch(run, match, "joined");
            journal.ObserveMatch(run, one, "victory");
            journal.ObserveMatch(run, one, "defeat");
            journal.ObserveMatch(run, two, "defeat");
            clock.Advance(TimeSpan.FromSeconds(30));
            journal.ObserveRun(run, "paused");
            clock.Advance(TimeSpan.FromMinutes(2));
            ReportAssert(!journal.Tick(), "tạm ngưng dừng đồng hồ gửi");
            journal.ObserveRun(run, "running");
            journal.SetInterval(1);
            clock.Advance(TimeSpan.FromSeconds(59));
            ReportAssert(!journal.Tick(), "đổi khoảng gửi tính lại từ lúc lưu");
            clock.Advance(TimeSpan.FromSeconds(1));
            ReportAssert(journal.Tick(), "đến hạn tạo tổng quan");
            using var openBeside = new SessionOverviewJournal(root, clock);
            ReportAssert(!openBeside.RecoverInterrupted(), "bản Studio khác không thu hồi phiên còn mở");
        }

        using (var restored = new SessionOverviewJournal(root, clock))
        {
            restored.LoadInterval();
            ReportAssert(restored.IntervalMinutes == 1, "khoảng gửi còn sau khi mở lại");
            clock.Advance(TimeSpan.FromMinutes(10));
            ReportAssert(restored.RecoverInterrupted() && !restored.RecoverInterrupted(), "chỉ tạo một báo cáo gián đoạn");
        }

        var queue = new DiscordReportQueue(root, http, _ => { }, clock);
        var rejected = server.Receive(503, "", token);
        await queue.PumpAsync(server.Endpoint, token);
        var firstAttempt = await rejected;
        ReportAssert(!server.HasWaitingConnection, "lỗi tổng quan giữ khoảng chờ cho cả hàng đợi");
        clock.Advance(TimeSpan.FromSeconds(10));
        async Task<ReportHttpRequest[]> ReceivePair()
        {
            var first = server.Receive(200, """{"id":"12345678"}""", token);
            var second = server.Receive(200, """{"id":"12345679"}""", token);
            await queue.PumpAsync(server.Endpoint, token);
            return [await first, await second];
        }
        var received = await ReceivePair();
        ReportAssert(received.Any(request => request.Bytes.AsSpan().SequenceEqual(firstAttempt.Bytes)),
            "thử lại tổng quan giữ nguyên dữ liệu gửi");
        var contents = received.Select(request =>
        {
            ReportAssert(request.Headers.Contains("application/json", StringComparison.OrdinalIgnoreCase)
                && !request.Headers.Contains("multipart/form-data", StringComparison.OrdinalIgnoreCase), "tổng quan gửi dạng chữ");
            using var payload = JsonDocument.Parse(request.Bytes);
            return payload.RootElement.GetProperty("content").GetString()!;
        }).ToArray();
        ReportAssert(contents.Count(item => item.Contains("Phiên gián đoạn", StringComparison.Ordinal)) == 1,
            "một tin có nhãn phiên gián đoạn");
        foreach (var item in contents)
            ReportAssert(item.Contains("00:01:30", StringComparison.Ordinal) && item.Contains("00:02:00", StringComparison.Ordinal)
                && item.Contains("00:03:30", StringComparison.Ordinal) && item.Contains("Đã tham gia 3", StringComparison.Ordinal)
                && item.Contains("Victory 1 · Defeat 1 · Chưa rõ kết quả 1", StringComparison.Ordinal)
                && item.Contains("50,0", StringComparison.Ordinal), "giữ đúng thời gian, trận và tỷ lệ sau khi mở lại");
        await queue.PumpAsync(server.Endpoint, token);
        ReportAssert(!server.HasWaitingConnection, "gửi tổng quan có biên nhận chống gửi lại");
    }

    private static async Task CheckReportBacklog(string root, ReportTestClock clock, Uri endpoint, CancellationToken token)
    {
        var first = WriteQueuedMatch(root, clock.GetUtcNow());
        var second = WriteQueuedMatch(root, clock.GetUtcNow());
        var notices = new List<string>();
        using var handler = new OfflineWebhook();
        using var client = new HttpClient(handler);
        var queue = new DiscordReportQueue(root, client, notices.Add, clock);
        await queue.PumpAsync(endpoint, token);
        await queue.PumpAsync(endpoint, token);
        ReportAssert(handler.Attempts == 1 && notices.Count == 1 && notices[0].Contains("DNS", StringComparison.Ordinal),
            "mất DNS chỉ thử một lần cho cả hàng đợi và báo đúng nguyên nhân");
        ReportAssert(File.Exists(Path.Combine(first, "image.png")) && File.Exists(Path.Combine(second, "image.png"))
            && notices.All(note => !note.Contains("private-fixture-token", StringComparison.Ordinal)),
            "mất mạng vẫn giữ ảnh và che URL trong thông báo");
        handler.Online = true;
        clock.Advance(TimeSpan.FromMinutes(3));
        await queue.PumpAsync(endpoint, token);
        ReportAssert(handler.Attempts == 3 && !File.Exists(Path.Combine(first, "image.png"))
            && !File.Exists(Path.Combine(second, "image.png")), "hàng đợi gửi tiếp sau khi mạng phục hồi");
    }

    private sealed class OfflineWebhook : HttpMessageHandler
    {
        internal int Attempts { get; private set; }
        internal bool Online { get; set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Attempts++;
            return Online
                ? Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("""{"id":"12345678"}""") })
                : Task.FromException<HttpResponseMessage>(new HttpRequestException(HttpRequestError.NameResolutionError, request.RequestUri!.AbsoluteUri));
        }
    }

    private static void CheckWebhookValidation()
    {
        const string path = "/api/webhooks/123456789012345678/fixture-token";
        var canonical = "https://discord.com" + path;
        ReportAssert(MatchReportSettings.TryWebhook(canonical, out var parsed) && parsed?.AbsoluteUri == canonical,
            "chấp nhận URL webhook Discord chuẩn");
        string[] rejected =
        [
            "https://discord.com.example.test" + path,
            "https://discord.com@example.test" + path,
            "https://fixture@discord.com" + path,
            "http://discord.com" + path,
            "https://discord.com:1443" + path,
            canonical + "?next=https://example.test/",
            canonical + "#https://example.test/"
        ];
        foreach (var candidate in rejected)
            ReportAssert(!MatchReportSettings.TryWebhook(candidate, out parsed) && parsed is null,
                "từ chối địa chỉ ngoài webhook Discord hợp lệ");
    }

    private static string WriteQueuedMatch(string root, DateTimeOffset captured, bool partial = false)
    {
        var id = Guid.NewGuid().ToString("N");
        var folder = Directory.CreateDirectory(Path.Combine(root, id)).FullName;
        using var image = new Bitmap(24, 24);
        image.SetPixel(6, 6, Color.Orange);
        image.Save(Path.Combine(folder, "image.png"), ImageFormat.Png);
        File.WriteAllText(Path.Combine(folder, "report.json"), JsonSerializer.Serialize(new
        {
            id, capturedAtUnixMs = captured.ToUnixTimeMilliseconds(),
            lobbyMs = partial ? (int?)null : 61_000, matchMs = partial ? (int?)null : 183_000,
            initialRole = partial ? null : "Priest", finalRole = partial ? null : "Gunner"
        }));
        return folder;
    }

    private static void CheckDiscordRequest(ReportHttpRequest request, byte[] image)
    {
        ReportAssert(request.Headers.StartsWith("POST ", StringComparison.Ordinal) && request.Headers.Contains("wait=true", StringComparison.Ordinal)
            && request.Headers.Contains("multipart/form-data", StringComparison.OrdinalIgnoreCase), "POST multipart đợi xác nhận");
        ReportAssert(request.Bytes.AsSpan().IndexOf(image) >= 0, "multipart giữ nguyên PNG");
        ReportAssert(Encoding.UTF8.GetString(request.Bytes).Contains("files[0]", StringComparison.Ordinal), "PNG nằm trong files[0]");
        using var payload = ReadDiscordPayload(request);
        var content = payload.RootElement.GetProperty("content").GetString()!;
        ReportAssert(content.Contains("00:01:01", StringComparison.Ordinal) && content.Contains("00:03:03", StringComparison.Ordinal)
            && content.Contains("Priest", StringComparison.Ordinal) && content.Contains("Gunner", StringComparison.Ordinal),
            "multipart chứa thời gian và cả hai vai");
        ReportAssert(payload.RootElement.GetProperty("allowed_mentions").GetProperty("parse").GetArrayLength() == 0,
            "nội dung báo cáo không tạo mention");
    }

    private static JsonDocument ReadDiscordPayload(ReportHttpRequest request)
    {
        var start = request.Bytes.AsSpan().IndexOf("{\"content\""u8);
        ReportAssert(start >= 0, "multipart có payload_json");
        var end = request.Bytes.AsSpan(start).IndexOf("\r\n"u8);
        return JsonDocument.Parse(request.Bytes.AsMemory(start, end));
    }

    private sealed class ReportTestClock(DateTimeOffset current) : TimeProvider
    {
        public override DateTimeOffset GetUtcNow() => current;
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => current.UtcTicks;
        internal void Advance(TimeSpan duration) => current += duration;
    }

    private sealed record ReportHttpRequest(string Headers, byte[] Bytes);

    private sealed class ReportHttpServer : IDisposable
    {
        private readonly TcpListener listener = new(IPAddress.Loopback, 0);
        internal ReportHttpServer() => listener.Start();
        internal Uri Endpoint => new($"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/api/webhooks/1/private-fixture-token");
        internal bool HasWaitingConnection => listener.Pending();

        internal async Task<ReportHttpRequest> Receive(int status, string body, CancellationToken token, string extras = "")
        {
            using var client = await listener.AcceptTcpClientAsync(token);
            using var stream = client.GetStream();
            var bytes = new List<byte>();
            var current = new byte[1];
            while (bytes.Count < 16_384)
            {
                await stream.ReadExactlyAsync(current, token);
                bytes.Add(current[0]);
                if (bytes.Count >= 4 && bytes[^4] == 13 && bytes[^3] == 10 && bytes[^2] == 13 && bytes[^1] == 10)
                    break;
            }
            var headers = Encoding.ASCII.GetString(bytes.ToArray());
            var length = headers.Split("\r\n").Single(line => line.StartsWith("Content-Length:", StringComparison.OrdinalIgnoreCase));
            var request = new byte[int.Parse(length["Content-Length:".Length..])];
            await stream.ReadExactlyAsync(request, token);
            var response = Encoding.UTF8.GetBytes(body);
            var responseHeaders = Encoding.ASCII.GetBytes($"HTTP/1.1 {status} Test\r\nContent-Type: application/json\r\nContent-Length: {response.Length}\r\nConnection: close\r\n{extras}\r\n");
            await stream.WriteAsync(responseHeaders, token);
            await stream.WriteAsync(response, token);
            return new ReportHttpRequest(headers, request);
        }

        public void Dispose() => listener.Stop();
    }
}

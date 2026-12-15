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
        Console.WriteLine("PASS REPORT-QUEUE: webhook URL validation, multipart PNG, 429, restart, deduplication, uncertain delivery, 24h expiry.");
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

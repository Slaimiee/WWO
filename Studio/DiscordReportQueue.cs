using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace WolvesvilleStudio;

internal sealed class DiscordReportQueue(string root, HttpClient http, Action<string> notice, TimeProvider? time = null)
{
    private static readonly TimeSpan Retention = TimeSpan.FromHours(24);
    private static readonly byte[] PngSignature = [137, 80, 78, 71, 13, 10, 26, 10];
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly TimeProvider clock = time ?? TimeProvider.System;

    private sealed record Report(string? Id, long CapturedAtUnixMs, long? LobbyMs, long? MatchMs,
        string? InitialRole, string? FinalRole);
    private sealed record Retry(int Attempts, long NotBeforeUnixMs);
    private sealed record Receipt(string MessageId);
    private sealed record RateLimit(long NotBeforeUnixMs);
    private sealed record DiscordThrottle([property: JsonPropertyName("retry_after")] double RetryAfter);

    internal async Task PumpAsync(Uri? webhook, CancellationToken token)
    {
        if (!Directory.Exists(root) || IsLink(root))
            return;

        var lockPath = Path.Combine(root, "pump.lock");
        var rateLimitPath = Path.Combine(root, "rate-limit.json");
        if (IsLink(lockPath) || IsLink(rateLimitPath))
            return;
        FileStream guard;
        try { guard = new FileStream(lockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException) { return; }
        using (guard)
        {
            foreach (var folder in Directory.EnumerateDirectories(root).Order(StringComparer.Ordinal))
            {
                token.ThrowIfCancellationRequested();
                var id = Path.GetFileName(folder);
                if (!IsReportId(id) || IsLink(folder))
                    continue;
                try
                {
                    await ProcessAsync(folder, id, rateLimitPath, webhook, token).ConfigureAwait(false);
                }
                catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException)
                {
                    notice("Không thể đọc hoặc cập nhật một báo cáo Discord trong hàng đợi.");
                }
            }
        }
    }

    private async Task ProcessAsync(string folder, string id, string rateLimitPath, Uri? webhook, CancellationToken token)
    {
        var manifest = Path.Combine(folder, "report.json");
        var image = Path.Combine(folder, "image.png");
        var retryPath = Path.Combine(folder, "retry.json");
        var sentPath = Path.Combine(folder, "sent.json");
        if (new[] { manifest, image, retryPath, sentPath }.Any(IsLink))
            return;

        var now = clock.GetUtcNow();
        Report? report = null;
        if (File.Exists(manifest))
        {
            try { report = await ReadAsync<Report>(manifest, token).ConfigureAwait(false); }
            catch (Exception error) when (error is JsonException or IOException)
            {
                // An invalid manifest cannot extend the lifetime of its image.
            }
        }

        var validReport = report?.Id == id && report.CapturedAtUnixMs > 0
            && report.CapturedAtUnixMs <= now.ToUnixTimeMilliseconds() + 60_000;
        var captured = validReport
            ? DateTimeOffset.FromUnixTimeMilliseconds(report!.CapturedAtUnixMs)
            : new DateTimeOffset(File.Exists(image) ? File.GetLastWriteTimeUtc(image) : Directory.GetCreationTimeUtc(folder));
        if (now - captured >= Retention)
        {
            File.Delete(image);
            File.Delete(retryPath);
            File.Delete(manifest);
            File.Delete(sentPath);
            foreach (var temporary in Directory.EnumerateFiles(folder, "*.tmp"))
                File.Delete(temporary);
            if (!Directory.EnumerateFileSystemEntries(folder).Any())
                Directory.Delete(folder);
            return;
        }
        if (File.Exists(sentPath))
        {
            File.Delete(image);
            File.Delete(retryPath);
            return;
        }
        if (webhook is null || report is null || !validReport || !File.Exists(image))
            return;
        if (File.Exists(rateLimitPath))
        {
            var rateLimit = await ReadStateAsync<RateLimit>(rateLimitPath, token).ConfigureAwait(false);
            if (rateLimit is not null && rateLimit.NotBeforeUnixMs > now.ToUnixTimeMilliseconds())
                return;
            File.Delete(rateLimitPath);
        }

        // Validate the producer's PNG before including it in a request.
        await using var file = new FileStream(image, FileMode.Open, FileAccess.Read, FileShare.Read,
            bufferSize: 8192, FileOptions.Asynchronous | FileOptions.SequentialScan);
        if (file.Length < PngSignature.Length || file.Length > 25L * 1024 * 1024)
            return;
        var header = new byte[PngSignature.Length];
        await file.ReadExactlyAsync(header, token).ConfigureAwait(false);
        if (!header.AsSpan().SequenceEqual(PngSignature))
            return;
        file.Position = 0;

        var retry = await ReadStateAsync<Retry>(retryPath, token).ConfigureAwait(false);
        if (retry is not null && retry.NotBeforeUnixMs > now.ToUnixTimeMilliseconds())
            return;
        var attempts = Math.Clamp(retry?.Attempts ?? 0, 0, 20) + 1;
        var fallbackDelay = TimeSpan.FromSeconds(Math.Min(900, 5 * (1 << Math.Min(attempts, 8))));

        // Persist the retry before any I/O, including interruption after sending the request.
        await WriteAsync(retryPath, new Retry(attempts, (now + fallbackDelay).ToUnixTimeMilliseconds()), token)
            .ConfigureAwait(false);
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
            timeout.CancelAfter(TimeSpan.FromSeconds(30));
            using var form = new MultipartFormDataContent();
            form.Add(new StringContent(JsonSerializer.Serialize(new
            {
                content = FormatReport(report),
                allowed_mentions = new { parse = Array.Empty<string>() },
                attachments = new[] { new { id = 0, filename = "ket-qua.png" } }
            }), Encoding.UTF8, "application/json"), "payload_json");
            var photo = new StreamContent(file);
            photo.Headers.ContentType = new MediaTypeHeaderValue("image/png");
            form.Add(photo, "files[0]", "ket-qua.png");
            using var request = new HttpRequestMessage(HttpMethod.Post, WithWait(webhook)) { Content = form };
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token)
                .ConfigureAwait(false);
            if (response.StatusCode == HttpStatusCode.TooManyRequests)
            {
                var delay = await ReadRetryDelayAsync(response, fallbackDelay, timeout.Token).ConfigureAwait(false);
                var notBefore = (clock.GetUtcNow() + delay).ToUnixTimeMilliseconds();
                await WriteAsync(rateLimitPath, new RateLimit(notBefore), CancellationToken.None).ConfigureAwait(false);
                await WriteAsync(retryPath, new Retry(attempts, notBefore), CancellationToken.None)
                    .ConfigureAwait(false);
                return;
            }
            if (!response.IsSuccessStatusCode)
            {
                notice($"Discord chưa nhận báo cáo (HTTP {(int)response.StatusCode}). Sẽ thử lại.");
                return;
            }
            // Discord wait=true returns the posted message. A missing ID leaves delivery ambiguous.
            var content = await ReadLimitedAsync(await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false),
                64 * 1024, timeout.Token).ConfigureAwait(false);
            using var acknowledgment = JsonDocument.Parse(content);
            var messageId = acknowledgment.RootElement.ValueKind == JsonValueKind.Object
                && acknowledgment.RootElement.TryGetProperty("id", out var field) && field.ValueKind == JsonValueKind.String
                ? field.GetString() : null;
            if (messageId is null || messageId.Length is < 1 or > 32 || !messageId.All(char.IsAsciiDigit))
            {
                ReportAmbiguous();
                return;
            }
            // The receipt outlives the PNG so the item cannot be resent after a restart.
            await WriteAsync(sentPath, new Receipt(messageId), CancellationToken.None).ConfigureAwait(false);
        }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException
            || error is OperationCanceledException && !token.IsCancellationRequested)
        {
            ReportAmbiguous();
            return;
        }
        await file.DisposeAsync().ConfigureAwait(false);
        File.Delete(image);
        File.Delete(retryPath);
        notice("Đã gửi báo cáo trận tới Discord.");
    }

    private void ReportAmbiguous() =>
        notice("Chưa xác nhận Discord đã nhận báo cáo. Nếu Discord đã nhận ảnh, lần thử lại có thể tạo tin trùng.");

    private async Task<TimeSpan> ReadRetryDelayAsync(HttpResponseMessage response, TimeSpan fallback, CancellationToken token)
    {
        var header = response.Headers.RetryAfter;
        var seconds = header?.Delta?.TotalSeconds;
        if (header?.Date is { } date)
            seconds = (date - clock.GetUtcNow()).TotalSeconds;
        if (seconds is null)
        {
            try
            {
                var bytes = await ReadLimitedAsync(await response.Content.ReadAsStreamAsync(token).ConfigureAwait(false),
                    16 * 1024, token).ConfigureAwait(false);
                seconds = JsonSerializer.Deserialize<DiscordThrottle>(bytes, Json)?.RetryAfter;
            }
            catch (Exception error) when (error is IOException or JsonException)
            {
                return fallback;
            }
        }
        return TimeSpan.FromSeconds(Math.Clamp(seconds is { } value && double.IsFinite(value) && value > 0
            ? value : fallback.TotalSeconds, 1, Retention.TotalSeconds));
    }

    private static Uri WithWait(Uri endpoint)
    {
        var uri = new UriBuilder(endpoint);
        var parts = uri.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries)
            .Where(part => !string.Equals(Uri.UnescapeDataString(part.Split('=', 2)[0]), "wait", StringComparison.OrdinalIgnoreCase));
        uri.Query = string.Join('&', parts.Append("wait=true"));
        return uri.Uri;
    }

    private static string FormatReport(Report report)
    {
        static string Duration(long? milliseconds) => milliseconds is >= 0 and <= 86_400_000
            ? TimeSpan.FromMilliseconds(milliseconds.Value).ToString(@"hh\:mm\:ss", CultureInfo.InvariantCulture)
            : "Không xác định";
        static string Role(string? value)
        {
            if (string.IsNullOrWhiteSpace(value))
                return "Không xác định";
            return new string(value.Trim().Where(ch => !char.IsControl(ch)).Take(100).ToArray());
        }
        var initial = Role(report.InitialRole);
        var final = Role(report.FinalRole);
        var roles = initial == final ? initial : $"Đầu trận {initial}, cuối trận {final}";
        return $"**Kết quả Wolvesville**\nChờ trong phòng {Duration(report.LobbyMs)}\nTrong trận {Duration(report.MatchMs)}\nVai {roles}";
    }

    private static bool IsReportId(string name) =>
        name.Length == 32 && name.All(ch => ch is >= '0' and <= '9' or >= 'a' and <= 'f');

    private static bool IsLink(string path) =>
        (File.Exists(path) || Directory.Exists(path)) && (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0;

    private static async Task<T?> ReadAsync<T>(string path, CancellationToken token)
    {
        await using var input = File.OpenRead(path);
        var bytes = await ReadLimitedAsync(input, 16 * 1024, token).ConfigureAwait(false);
        return JsonSerializer.Deserialize<T>(bytes, Json);
    }

    private static async Task<T?> ReadStateAsync<T>(string path, CancellationToken token)
    {
        if (File.Exists(path))
        {
            try { return await ReadAsync<T>(path, token).ConfigureAwait(false); }
            catch (JsonException) { }
        }
        return default;
    }

    private static async Task<byte[]> ReadLimitedAsync(Stream source, int maxBytes, CancellationToken token)
    {
        using var destination = new MemoryStream();
        var buffer = new byte[8192];
        while (true)
        {
            var count = await source.ReadAsync(buffer, token).ConfigureAwait(false);
            if (count == 0)
                return destination.ToArray();
            if (destination.Length + count > maxBytes)
                throw new IOException("Phản hồi vượt giới hạn kích thước.");
            destination.Write(buffer, 0, count);
        }
    }

    private static async Task WriteAsync<T>(string path, T value, CancellationToken token)
    {
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            await File.WriteAllBytesAsync(temporary, JsonSerializer.SerializeToUtf8Bytes(value, Json), token).ConfigureAwait(false);
            File.Move(temporary, path, overwrite: true);
        }
        finally { File.Delete(temporary); }
    }
}

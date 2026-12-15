using System.Text.Json;
using System.Text.RegularExpressions;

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
        await session.Clicks("Continue", "Play again", "OK");
        using var manifest = await CheckReportCapture(session);
        var data = manifest.RootElement;
        ReportAssert(data.GetProperty("lobbyMs").GetInt64() > 0, "có thời gian chờ phòng");
        ReportAssert(data.GetProperty("matchMs").GetInt64() >= 1500, "có thời gian trong trận");
        ReportAssert(data.GetProperty("initialRole").GetString()?.Contains("Priest", StringComparison.OrdinalIgnoreCase) == true,
            "nhận vai đầu");
        ReportAssert(data.GetProperty("finalRole").GetString()?.Contains("Gunner", StringComparison.OrdinalIgnoreCase) == true,
            "ghi vai sau khi đổi");
    }

    private static async Task CheckPartialReport(Session session)
    {
        await session.Phase("Discussion");
        await session.Set("Continue");
        await session.Clicks("Continue", "Play again", "OK");
        using var manifest = await CheckReportCapture(session);
        var data = manifest.RootElement;
        ReportAssert(data.GetProperty("lobbyMs").ValueKind == JsonValueKind.Null
            && data.GetProperty("matchMs").ValueKind == JsonValueKind.Null, "vào giữa trận giữ thời gian không xác định");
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
}

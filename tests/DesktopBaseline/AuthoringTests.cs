using System.Text.Json;
using System.Text.Json.Nodes;
using WolvesvilleStudio;

namespace DesktopBaseline;

internal static partial class Program
{
    private const string FixtureRule = "rule-d243036fa227437792e5b2f4cd7eb7e6";
    private const string FixtureBlock = "block-60fca917a51b4b908adc3609a58f9ae8";
    private const string FixtureBranch = "block-860425e757a1459480de92bb6e5b2383";

    private static async Task CheckLegacyImport()
    {
        var root = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), "WolvesvilleLegacy-" + Guid.NewGuid().ToString("N"))).FullName;
        var setup = Path.Combine(root, "Wolvesville-setup.ini");
        var rules = Path.Combine(root, "Wolvesville.ini");
        await File.WriteAllTextAsync(setup, "[Steps]\nCount=1\n[Step1]\nLabel=Legacy fixture\nSource=2\nPattern=^Play$\n");
        await File.WriteAllTextAsync(rules, "[Groups]\nCount=0\nInterval=247\n[Rules]\nCount=0\n");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(12));
        async Task<JsonElement> StartAndRead()
        {
            using var worker = await PipeServerManager.StartAsync(root);
            var ack = await worker.SendAsync("READ_CONFIG", new { }, timeout.Token);
            return ack.GetProperty("config").Clone();
        }
        var first = await StartAndRead();
        AuthoringAssert(first.GetRawText().Contains("Legacy fixture", StringComparison.Ordinal)
            && first.GetProperty("scan").GetProperty("interval").GetInt32() == 247, "nhập bước và khoảng quét từ INI");
        AuthoringAssert(File.Exists(Path.Combine(root, ScenarioProfileArchive.ProfileFile))
            && (await File.ReadAllTextAsync(setup)).Contains("Legacy fixture", StringComparison.Ordinal), "tạo JSON và giữ INI gốc");
        await File.WriteAllTextAsync(rules, "[Groups]\nCount=0\nInterval=invalid\n");
        var second = await StartAndRead();
        AuthoringAssert(JsonElement.DeepEquals(first, second), "mở lại JSON dù INI cũ có lỗi");
        Console.WriteLine("PASS LEGACY-01: migration, source preservation and JSON-only reopen.");
    }

    private static object AuthoringRule() => new
    {
        id = FixtureRule, name = "Luật thử cấu trúc", mode = 1, target = "discussion-target", after = "", once = 1,
        skill = 0, opening = 0, exclude = 0, group = "Wolf", action = 1, enabled = 1,
        conditions = new[] { new { kind = 6, region = "", value = "Discussion", enabled = 1, gate = "" } },
        program = new[]
        {
            new { depth = 0, branch = 0, kind = "ifCompare", a = "@n1:2", b = ">", c = "@n1:1", x = "24", y = "32", id = FixtureBlock },
            new { depth = 1, branch = 1, kind = "log", a = "Lượt thử", b = "", c = "", x = "", y = "", id = FixtureBranch }
        }
    };

    private static async Task CheckAuthoring(Session session)
    {
        foreach (var (page, descriptor) in new[]
        {
            ("control", "monitorSnapshot"), ("library", "table"), ("setup", "row"), ("groups", "field"),
            ("transmit", "field"), ("rules", "row"), ("blocks", "blockRule"), ("program", "signals")
        })
        {
            var view = await session.Authoring(["view", page]);
            AuthoringAssert(view.OfKind("page").Any(row => row.Text("page") == page)
                && view.OfKind(descriptor).Any(), $"trang {page} có dữ liệu {descriptor}");
            await CheckAuthoringEnvelope(session, page);
        }

        var beforeMove = await ReadCustomStep(session);
        await session.Authoring(["do", "setup", "up", "2"]);
        var afterMove = await ReadCustomStep(session);
        AuthoringAssert(afterMove.Id == beforeMove.Id && afterMove.Text("index") != beforeMove.Text("index"),
            "ID bước ổn định khi đổi thứ tự");
        await session.Authoring(["do", "setup", "down", "1"]);

        var inspector = await session.Authoring(["do", "setup", "edit", "1"]);
        CheckInspector(inspector, "step", "0");
        inspector = await session.Authoring(["do", "step", "save", "0"], ["name", "Play thử sửa"]);
        AuthoringAssert(inspector.OfKind("row").Any(row => row.Text("tableId") == "steps"
            && row.Values("cells").Any(text => text.Contains("Play thử sửa", StringComparison.Ordinal))),
            "lưu tên bước và đọc lại");

        var rule = await session.Authoring(["do", "rules", "edit", "1"]);
        CheckInspector(rule, "action", "0");
        var condition = await session.Authoring(["do", "rule", "editCondition", "1"]);
        CheckInspector(condition, "condition", "1");
        var program = await session.Authoring(["do", "blocks", "editProgram", "1"]);
        var editor = program.EditorRows();
        AuthoringAssert(editor.Any(row => row is ["program", _, _, _, FixtureRule, "1"])
            && editor.Any(row => row is ["instruction", "0", "0", "ifCompare", "@n1:2", ">", "@n1:1", "24", "32", FixtureBlock])
            && editor.Any(row => row is ["instruction", "1", "1", "log", "Lượt thử", "", "", "", "", FixtureBranch]),
            "khôi phục ID, tọa độ, biểu thức và nhánh Else của chương trình cũ");
        var profilePath = Path.Combine(session.Profile, "Wolvesville.Studio.json");
        var persisted = JsonNode.Parse(await File.ReadAllTextAsync(profilePath))!;
        var saved = persisted["scenario"]!.AsObject();
        AuthoringAssert((string?)saved["format"] == "studio-compat-2", "lưu lại hồ sơ cũ ở định dạng hiện hành");
        var roundTrip = ScenarioPrograms.ToStorage(ScenarioPrograms.ToRuntime(saved.DeepClone().AsObject()));
        AuthoringAssert(JsonNode.DeepEquals(saved, roundTrip), "vòng lưu–nạp bảo toàn tham chiếu và cây biểu thức");
        var editedProgram = saved["rules"]![0]!["program"]!.DeepClone();
        editedProgram["stacks"]![0]!["blocks"]![0]!["else"]![0]!["inputs"]![0] = "Đã sửa nhánh";
        var updated = await session.SaveProgram(JsonSerializer.SerializeToElement(editedProgram));
        AuthoringAssert(updated.EditorRows().Any(row => row is ["instruction", "1", "1", "log", "Đã sửa nhánh", "", "", "", "", FixtureBranch]),
            "lưu biểu thức và đọc lại nhánh vừa sửa");
        persisted = JsonNode.Parse(await File.ReadAllTextAsync(profilePath))!;
        AuthoringAssert(JsonNode.DeepEquals(persisted["scenario"]!["rules"]![0]!["program"], editedProgram),
            "lưu cây khối đã chỉnh vào tệp");
        CheckProfileArchive(session.Profile);

        await RequireRevisionRejection(() => session.Send("CMD_START", new { revision = 0 }), "từ chối CMD_START revision cũ");
        var current = await session.Authoring(["state"]);
        AuthoringAssert(current.State.Status == "idle", "revision sai không mở phiên chạy");
        persisted["revision"] = (int)persisted["revision"]! + 1;
        await File.WriteAllTextAsync(profilePath, persisted.ToJsonString());
        try
        {
            await session.Authoring(["do", "control", "start", "0"]);
            throw new InvalidOperationException("Studio đã chạy với hồ sơ đã thay đổi trên đĩa.");
        }
        catch (IOException)
        {
            var unchanged = await session.Authoring(["state"]);
            AuthoringAssert(unchanged.State.Status == "idle", "xung đột revision giữ worker ở idle");
        }
        await session.NoClicks(350);
    }

    private static void CheckInspector(ScenarioAdapter.AuthoringView view, string kind, string target) =>
        AuthoringAssert(view.OfKind("inspector").Any(row => row.Text("kind") == kind
            && row.Text("index") == "1" && row.Text("target") == target), $"mở trình chỉnh sửa {kind}");

    private static async Task CheckAuthoringEnvelope(Session session, string page)
    {
        var envelope = await session.Send("GET_AUTHORING_VIEW", new { page });
        AuthoringAssert(envelope.GetProperty("type").GetString() == "AUTHORING_VIEW", "gói AUTHORING_VIEW");
        var decoded = ScenarioAdapter.DecodeAuthoringView(envelope);
        AuthoringAssert(decoded.Revision >= 1 && decoded.RunId.Length == 0 && decoded.State.Status == "idle",
            $"trang {page} có revision xác nhận và trạng thái idle");
        AuthoringAssert(envelope.GetProperty("version").GetInt32() == 1 && !envelope.TryGetProperty("sections", out _),
            $"trang {page} dùng bản ghi có tên trường");
        var records = envelope.GetProperty("records").EnumerateArray().ToArray();
        AuthoringAssert(records.Select(item => item.GetProperty("id").GetString()).Distinct().Count() == records.Length,
            $"ID bản ghi duy nhất trong trang {page}");
        AuthoringAssert(records.Single(item => item.GetProperty("kind").GetString() == "page")
            .GetProperty("fields").GetProperty("page").GetString() == page, "đúng tên trang trong payload");
    }

    private static async Task<ScenarioAdapter.AuthoringRecord> ReadCustomStep(Session session)
    {
        var envelope = await session.Send("GET_AUTHORING_VIEW", new { page = "blocks" });
        return ScenarioAdapter.DecodeAuthoringView(envelope).OfKind("blockStep")
            .Single(record => record.Text("label") == "Custom");
    }

    private static void CheckProfileArchive(string profile)
    {
        var workspace = PipeServerManager.FindProjectRoot();
        AuthoringAssert(workspace is not null, "tìm được bộ ảnh mẫu gốc");

        var representative = new[] { "Resources/other_vote.png", "Resources/Variants/vote/1.png", "Resources/VoteDigits/2.png" };
        foreach (var relative in representative)
        {
            var destination = Path.Combine(profile, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
            File.Copy(Path.Combine(workspace!, relative), destination);
        }
        var directory = Path.GetDirectoryName(profile)!;
        var zip = Path.Combine(directory, "typed-profile.zip");
        var imported = Directory.CreateDirectory(Path.Combine(directory, "imported")).FullName;
        ScenarioProfileArchive.Export(profile, zip);
        ScenarioProfileArchive.Import(zip, imported);
        foreach (var relative in representative.Append("Wolvesville.Studio.json"))
        {
            var source = File.ReadAllBytes(Path.Combine(profile, relative));
            var copy = File.ReadAllBytes(Path.Combine(imported, relative));
            AuthoringAssert(source.AsSpan().SequenceEqual(copy), $"bảo toàn {relative} khi xuất/nhập ZIP");
        }
    }

    private static async Task RequireRevisionRejection(Func<Task<JsonElement>> request, string note)
    {
        try
        {
            await request();
        }
        catch (InvalidOperationException ex) when (ex.Message.Contains("đồng bộ", StringComparison.OrdinalIgnoreCase))
        {
            return;
        }
        throw new InvalidOperationException(note);
    }

    private static void AuthoringAssert(bool value, string note)
    {
        if (!value)
            throw new InvalidOperationException($"Kiểm tra authoring không đạt: {note}.");
    }
}

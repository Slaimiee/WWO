using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace WolvesvilleStudio;

internal static partial class ScenarioAdapter
{
    internal sealed record Request(string[][] Rows, JsonElement? Program = null);
    internal sealed record RuntimeEvent(string Type, string RunId, int Revision, long Sequence,
        string Key, string State, string? Detail, ScanProgress? Scan = null);
    internal sealed record ScanItem(string Kind, string Name, string State, string Detail, string Group, int PendingMs = 0);
    internal sealed record ScanProgress(string Stage, string Focus, bool Finished, string LastStep,
        Dictionary<string, ScanItem> Items, int? ElapsedMs = null, Dictionary<string, int>? Timings = null, string? Phase = null);
    private static readonly JsonSerializerOptions ScanOptions = new() { PropertyNameCaseInsensitive = true };

    public static Request WorkspaceCommand(string command, int row, int target) =>
        new([["do", "blocks", command, row.ToString(CultureInfo.InvariantCulture)],
            ["target", target.ToString(CultureInfo.InvariantCulture)]]);

    public static Request ProgramCommand(string target, string? draftRuleId, IEnumerable<string[]> blocks)
    {
        string[] header = draftRuleId is null ? ["do", "program", "save", target] : ["draft", draftRuleId];
        return new([header], ProgramTree(blocks));
    }

    public static JsonElement ProgramTree(IEnumerable<string[]> rows)
    {
        var blocks = new JsonArray();
        foreach (var row in rows)
        {
            blocks.Add(new JsonObject
            {
                ["depth"] = int.Parse(row[1], CultureInfo.InvariantCulture), ["branch"] = int.Parse(row[2], CultureInfo.InvariantCulture),
                ["kind"] = row[3], ["a"] = row[4], ["b"] = row[5], ["c"] = row[6],
                ["x"] = row[7], ["y"] = row[8], ["id"] = row[9]
            });
        }
        return JsonSerializer.SerializeToElement(ScenarioPrograms.StoreProgram(blocks));
    }

    public static RuntimeEvent DecodeEvent(JsonElement message)
    {
        var body = message.GetProperty("body");
        var type = message.GetProperty("type").GetString()!;
        string Field(string field) => body.GetProperty(field).GetString()!;
        var (key, state, detail) = type switch
        {
            "EVENT_BLOCK_ACTIVE" => (Field("programId") + "/" + Field("blockId"), Field("state"), Field("stackId")),
            "EVENT_TX_UPDATE" => (Field("signalId"),
                body.GetProperty("active").GetBoolean() ? "active" : "inactive", FormatPayload(body.GetProperty("payload"))),
            "EVENT_RUN_STATE" => ("", Field("state"), null),
            "EVENT_GROUP_UPDATE" => (Field("name"), body.GetProperty("active").GetBoolean() ? "active" : "inactive", null),
            "EVENT_RECOGNITION_DIAGNOSTIC" => (Field("key"), "", Field("detail")),
            "EVENT_SCAN_PROGRESS" => ("", "", null),
            _ => throw new InvalidOperationException("Sự kiện AutoHotkey chưa được hỗ trợ.")
        };
        var scan = type == "EVENT_SCAN_PROGRESS" ? body.Deserialize<ScanProgress>(ScanOptions) : null;
        return new(type, Field("runId"), body.GetProperty("revision").GetInt32(), message.GetProperty("seq").GetInt64(),
            key, state, detail, scan);
    }

    private static string? FormatPayload(JsonElement payload)
    {
        if (payload.ValueKind == JsonValueKind.Null)
            return null;
        return payload.ValueKind == JsonValueKind.Object && payload.TryGetProperty("type", out var type) ? type.GetString() switch
        {
            "Text" => payload.GetProperty("text").GetString(),
            "Position" => $"Vùng {payload.GetProperty("regionId")} · ({payload.GetProperty("x")}, {payload.GetProperty("y")})",
            "Value" => payload.GetProperty("value").ToString(),
            _ => payload.ToString()
        } : payload.ToString();
    }
}

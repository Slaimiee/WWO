using System.IO;
using System.Text.Json;

namespace WolvesvilleStudio;

internal static partial class ScenarioAdapter
{
    internal sealed record AuthoringRecord(string Kind, string Id, JsonElement Fields)
    {
        internal string Text(string field) =>
            Fields.TryGetProperty(field, out var value) ? value.GetString() ?? "" : "";

        internal IEnumerable<string> Values(string field) =>
            Fields.TryGetProperty(field, out var value)
                ? value.EnumerateArray().Select(item => item.GetString() ?? "")
                : [];
    }

    internal sealed record RuntimeState(string Status, bool Capturing, string Message, string LiveStatus,
        string BoundTarget, string WindowStatus, bool CanStart, bool CanPause, bool CanStop, bool CanBind,
        bool CanUnbind, bool CanOffscreen, bool CanRestore, string LibraryStatus, string PickedPoint,
        bool CompletedQuickCapture)
    {
        internal static RuntimeState Read(AuthoringRecord record)
        {
            bool Enabled(string field) => record.Text(field) == "1";
            return new(record.Text("status"), Enabled("capturing"), record.Text("message"),
                record.Text("liveStatus"), record.Text("boundTarget"), record.Text("windowStatus"),
                Enabled("canStart"), Enabled("canPause"), Enabled("canStop"), Enabled("canBind"),
                Enabled("canUnbind"), Enabled("canOffscreen"), Enabled("canRestore"), record.Text("libraryStatus"),
                record.Text("pickedPoint"), Enabled("completedQuickCapture"));
        }
    }

    internal sealed record AuthoringView(int Revision, string RunId, IReadOnlyList<AuthoringRecord> Records)
    {
        internal RuntimeState State => RuntimeState.Read(Records.Single(record => record.Kind == "state"));

        internal IEnumerable<AuthoringRecord> OfKind(string kind) => Records.Where(record => record.Kind == kind);

        // The existing WPF form and palette renderers share this compact layout. Keep it local to the UI.
        internal List<string[]> EditorRows() => Records.Select(ProjectRow).ToList();
    }

    internal static AuthoringView DecodeAuthoringView(JsonElement body)
    {
        if (body.GetProperty("type").GetString() != "AUTHORING_VIEW"
            || !body.TryGetProperty("version", out var version) || version.GetInt32() != 1)
            throw new InvalidDataException("Phiên bản dữ liệu thiết kế của AutoHotkey không được hỗ trợ.");
        var entries = body.GetProperty("records").EnumerateArray().Select(entry => new AuthoringRecord(
            entry.GetProperty("kind").GetString()!, entry.GetProperty("id").GetString()!,
            entry.GetProperty("fields").Clone())).ToArray();
        return new(body.GetProperty("revision").GetInt32(), body.GetProperty("runId").GetString() ?? "", entries);
    }

    internal static AuthoringRecord MakeRecord(string kind, string id, object fields) =>
        new(kind, id, JsonSerializer.SerializeToElement(fields));

    private static string[] ProjectRow(AuthoringRecord item)
    {
        if (!EditorFields.TryGetValue(item.Kind, out var fields))
            throw new InvalidDataException($"Không hỗ trợ loại dữ liệu thiết kế {item.Kind}.");
        var values = new List<string> { item.Kind };
        foreach (var field in fields)
        {
            if (field[0] == '*')
                values.AddRange(item.Values(field[1..]));
            else if (item.Fields.TryGetProperty(field, out var value))
                values.Add(value.GetString() ?? "");
        }
        return [.. values];
    }

    private static readonly Dictionary<string, string[]> EditorFields = new(StringComparer.Ordinal)
    {
        ["page"] = ["page", "status"],
        ["state"] = ["status", "capturing", "message", "liveStatus", "boundTarget", "windowStatus", "canStart",
            "canPause", "canStop", "canBind", "canUnbind", "canOffscreen", "canRestore", "libraryStatus", "pickedPoint", "completedQuickCapture"],
        ["setupMissing"] = ["label", "region", "file"], ["setupIncomplete"] = ["message"],
        ["monitorSnapshot"] = ["sequence", "background"],
        ["monitorStep"] = ["scanKey", "stage", "stageName", "label", "enabled", "recognition"],
        ["monitorGroup"] = ["name", "active", "receive", "parent"],
        ["monitorRule"] = ["name", "group", "enabled"], ["monitorSignal"] = ["name", "active"],
        ["program"] = ["name", "action", "group", "ruleId", "index"],
        ["instruction"] = ["depth", "branch", "kind", "a", "b", "c", "x", "y", "blockId"],
        ["programTarget"] = ["index", "name"],
        ["signals"] = ["*values"], ["programRegions"] = ["*values"],
        ["inspector"] = ["kind", "index", "target"],
        ["field"] = ["fieldId", "kind", "label", "value", "hint"], ["check"] = ["fieldId", "checked", "label"],
        ["options"] = ["fieldId", "*values"], ["stage"] = ["index", "name"],
        ["blockStep"] = ["index", "stage", "label", "group", "source", "value", "region", "wait", "enabled", "receive"],
        ["blockGroup"] = ["index", "name", "parent", "enabled", "receiveMode", "*receives"], ["blockGroupRoom"] = ["index", "stage"],
        ["blockTransmit"] = ["index", "name", "owner", "mode", "source", "region", "value", "stop"],
        ["blockRule"] = ["index", "name", "group", "mode", "action", "target", "after", "enabled", "programLength", "ruleId", "outputSignal"],
        ["blockCondition"] = ["index", "number", "title", "region", "value", "gate", "enabled", "kind"],
        ["blockImage"] = ["index", "file", "sampleCount"], ["blockRegion"] = ["index", "name", "x", "y", "width", "height"],
        ["table"] = ["tableId", "selected", "*columns"], ["row"] = ["tableId", "key", "*cells"]
    };
}

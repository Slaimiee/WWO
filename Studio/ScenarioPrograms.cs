using System.Globalization;
using System.IO;
using System.Text.Json.Nodes;

namespace WolvesvilleStudio;

// The engine still uses compact expressions and a preorder instruction list.
// Keep the adapter at the disk boundary so neither representation can leak into the other.
internal static class ScenarioPrograms
{
    private sealed record Branch(JsonArray Body, JsonArray? Otherwise);

    public static JsonObject ToStorage(JsonObject runtime)
    {
        runtime["format"] = "studio-compat-2";
        foreach (var rule in runtime["rules"]!.AsArray().OfType<JsonObject>())
        {
            if (rule["program"] is not JsonArray rows)
                continue;
            var stacks = new JsonArray();
            var parents = new List<Branch>();
            JsonArray? root = null;
            foreach (var row in rows.OfType<JsonObject>())
            {
                var depth = Number(row, "depth");
                var id = Text(row, "id");
                if (depth < 0 || depth > parents.Count || id.Length == 0)
                    throw new InvalidDataException("Cấu trúc hoặc ID khối không hợp lệ.");
                if (depth == 0 && (root is null || Text(row, "x").Length != 0))
                {
                    root = [];
                    stacks.Add(new JsonObject { ["id"] = "stack-" + id, ["position"] = new JsonObject
                    {
                        ["x"] = Text(row, "x").Length == 0 ? 18 : Number(row, "x"),
                        ["y"] = Text(row, "y").Length == 0 ? 16 : Number(row, "y")
                    }, ["blocks"] = root });
                }
                var block = StoreBlock(row);
                var siblings = depth == 0 ? root! : Number(row, "branch") == 1
                    ? parents[depth - 1].Otherwise : parents[depth - 1].Body;
                if (siblings is null)
                    throw new InvalidDataException("Nhánh khối không hợp lệ.");
                siblings.Add(block);
                parents.RemoveRange(depth, parents.Count - depth);
                parents.Add(new Branch((block["body"] ?? block["then"]) as JsonArray ?? [], block["else"] as JsonArray));
            }
            rule["program"] = new JsonObject { ["stacks"] = stacks };
        }

        foreach (var transmit in runtime["transmits"]!.AsArray().OfType<JsonObject>())
        {
            var expression = Text(transmit, "payloadExpression");
            transmit.Remove("payloadExpression");
            if (expression.Length != 0)
                transmit["payload"] = JsonNode.Parse(expression);
        }
        return runtime;
    }

    public static JsonObject ToRuntime(JsonObject stored)
    {
        if (Text(stored, "format") == "studio-compat-1")
            return stored;
        if (Text(stored, "format") != "studio-compat-2")
            throw new InvalidDataException("Phiên bản tệp cấu hình chưa được hỗ trợ.");
        stored["format"] = "studio-compat-1";
        foreach (var rule in stored["rules"]!.AsArray().OfType<JsonObject>())
        {
            if (rule["program"] is not JsonObject program)
                continue;
            var rows = new JsonArray();
            foreach (var stack in program["stacks"]!.AsArray().OfType<JsonObject>())
                Flatten(stack["blocks"]!.AsArray(), rows, 0, 0, stack["position"]!.AsObject());
            rule["program"] = rows;
        }

        foreach (var transmit in stored["transmits"]!.AsArray().OfType<JsonObject>())
        {
            if (transmit["payload"] is JsonNode expression)
            {
                transmit["payloadExpression"] = expression.ToJsonString();
                transmit.Remove("payload");
            }
        }
        return stored;
    }

    private static void Flatten(JsonArray blocks, JsonArray rows, int depth, int branch, JsonObject? position = null)
    {
        if (blocks.Count == 0)
            return;
        if (depth > 8 || blocks.Count > 100)
            throw new InvalidDataException("Workspace lồng quá sâu hoặc chứa quá nhiều khối.");
        foreach (var block in blocks.OfType<JsonObject>())
        {
            var args = block["inputs"]!.AsArray();
            var row = new JsonObject { ["id"] = Text(block, "id"), ["kind"] = Text(block, "type"),
                ["depth"] = depth, ["branch"] = branch, ["a"] = RestoreInput(args[0]), ["b"] = RestoreInput(args[1]),
                ["c"] = RestoreInput(args[2]), ["x"] = "", ["y"] = "" };
            if (position is not null)
            {
                row["x"] = Number(position, "x");
                row["y"] = Number(position, "y");
                position = null;
            }
            rows.Add(row);
            if (block["body"] is JsonArray body)
                Flatten(body, rows, depth + 1, 0);
            if (block["then"] is JsonArray then)
                Flatten(then, rows, depth + 1, 0);
            if (block["else"] is JsonArray otherwise)
                Flatten(otherwise, rows, depth + 1, 1);
        }
    }

    private static JsonObject StoreBlock(JsonObject row)
    {
        var kind = Text(row, "kind");
        var block = new JsonObject { ["id"] = Text(row, "id"), ["type"] = kind,
            ["inputs"] = new JsonArray(StoreInput(Text(row, "a"), IsExpression(kind, 0)),
                StoreInput(Text(row, "b"), IsExpression(kind, 1)), StoreInput(Text(row, "c"), IsExpression(kind, 2))) };
        if (kind is "ifSignal" or "ifCompare" or "ifElse")
        {
            block["then"] = new JsonArray();
            block["else"] = new JsonArray();
        }
        else if (kind is "repeat" or "ifExpr" or "ifNumber" or "ifText" or "forever" or "every"
            or "while" or "count" or "each" or "when" or "onSignal")
            block["body"] = new JsonArray();
        return block;
    }

    private static bool IsExpression(string kind, int index) => (kind, index) switch
    {
        ("repeat" or "wait" or "waitSeconds" or "every" or "ifCompare", 0) => true,
        ("set" or "add" or "count", 1) => true,
        ("ifCompare", 2) => true,
        _ => false
    };

    private static JsonNode StoreInput(string text, bool expression)
    {
        if (!text.StartsWith('@'))
        {
            if (!expression)
                return JsonValue.Create(text)!;
            if (text == "$elapsed")
                return new JsonObject { ["kind"] = "e", ["value"] = "", ["operands"] = new JsonArray() };
            if (text.StartsWith('$'))
                return new JsonObject { ["kind"] = "v", ["value"] = text[1..], ["operands"] = new JsonArray() };
            var type = int.TryParse(text, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var num)
                && num is >= -999999999 and <= 999999999 ? "n" : "t";
            return new JsonObject { ["kind"] = type,
                ["value"] = type == "n" ? num.ToString(CultureInfo.InvariantCulture) : text, ["operands"] = new JsonArray() };
        }
        var index = 1;
        var value = ReadExpression(text, ref index, 0);
        if (index != text.Length)
            throw new InvalidDataException("Còn ký tự sau Expression.");
        return value;
    }

    private static JsonObject ReadExpression(string text, ref int index, int depth)
    {
        if (depth > 12 || index >= text.Length)
            throw new InvalidDataException("Expression bị thiếu hoặc lồng quá sâu.");
        var kind = text[index++];
        var colon = text.IndexOf(':', index);
        if (colon < 0 || !int.TryParse(text.AsSpan(index, colon - index), NumberStyles.None, CultureInfo.InvariantCulture,
                out var length) || length > text.Length - colon - 1)
            throw new InvalidDataException("Độ dài Expression không hợp lệ.");
        var value = text.Substring(colon + 1, length);
        index = colon + length + 1;
        var children = new JsonArray();
        for (var i = 0; i < Arity(kind); i++)
            children.Add(ReadExpression(text, ref index, depth + 1));
        return new JsonObject { ["kind"] = kind.ToString(), ["value"] = value, ["operands"] = children };
    }

    private static string RestoreInput(JsonNode? input)
    {
        if (input is JsonValue value)
            return value.GetValue<string>();
        return "@" + WriteExpression(input!.AsObject(), 0);
    }

    private static string WriteExpression(JsonObject expression, int depth)
    {
        var kind = Text(expression, "kind");
        var value = Text(expression, "value");
        var children = expression["operands"]!.AsArray();
        if (depth > 12 || kind.Length != 1 || children.Count != Arity(kind[0]))
            throw new InvalidDataException("Số toán hạng Expression không hợp lệ.");
        return kind + value.Length.ToString(CultureInfo.InvariantCulture) + ":" + value
            + string.Concat(children.Select(item => WriteExpression(item!.AsObject(), depth + 1)));
    }

    private static int Arity(char kind) => kind switch
    {
        'c' or 'j' or 'r' => 2,
        '!' => 1,
        'n' or 't' or 'b' or 'v' or 'e' or 'l' or 's' => 0,
        _ => throw new InvalidDataException("Kiểu Expression không hợp lệ.")
    };

    private static string Text(JsonObject value, string key) => value[key]?.ToString() ?? "";
    private static int Number(JsonObject value, string key) => int.Parse(Text(value, key), CultureInfo.InvariantCulture);
}

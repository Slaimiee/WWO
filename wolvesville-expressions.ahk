class WolvesvilleExpressions {
    Parse(text) {
        if StrLen(text) > 4000 || SubStr(text, 1, 1) != "@"
            throw Error("Biểu thức không hợp lệ.")
        offset := 2
        root := this.Read(text, &offset, 0)
        if offset != StrLen(text) + 1
            throw Error("Biểu thức có dữ liệu dư.")
        return root
    }

    Read(text, &offset, depth) {
        if depth > 12 || !RegExMatch(text, "\G([ntbvelscjrp!])(\d{1,4}):", &match, offset)
            throw Error("Biểu thức bị thiếu hoặc lồng quá sâu.")
        count := Integer(match[2])
        offset += StrLen(match[0])
        value := SubStr(text, offset, count)
        if StrLen(value) != count
            throw Error("Biểu thức bị thiếu giá trị.")
        offset += count
        kind := match[1]
        if kind = "n" && !RegExMatch(value, "^-?\d{1,9}$")
            throw Error("Khối số cần số nguyên.")
        if kind = "v" && !RegExMatch(value, "^[A-Za-z_][A-Za-z0-9_]{0,31}$")
            throw Error("Chọn tên biến hợp lệ.")
        if kind = "b" && value != "0" && value != "1"
            throw Error("Khối đúng/sai không hợp lệ.")
        if kind = "c" && !RegExMatch(value, "^(?:=|!=|>|>=|<|<=)$")
            throw Error("Chọn phép so sánh.")
        if kind = "j" && value != "and" && value != "or"
            throw Error("Chọn và hoặc hoặc.")
        operands := []
        Loop kind = "c" || kind = "j" || kind = "r" || kind = "p" ? 2 : kind = "!" ? 1 : 0
            operands.Push(this.Read(text, &offset, depth + 1))
        return {kind: kind, value: value, operands: operands}
    }

    Eval(node, programs, session) {
        switch node.kind {
            case "n": return Integer(node.value)
            case "t": return node.value
            case "b": return node.value = "1"
            case "v": return programs.variables.Get(node.value, 0)
            case "e": return A_TickCount - session.start
            case "s": return programs.rules.actions.live.Has(node.value)
            case "l": return node.value = "" ? [] : StrSplit(node.value, ",", " ")
            case "r": return [this.Eval(node.operands[1], programs, session), this.Eval(node.operands[2], programs, session)]
            case "p": return {x: programs.Numeric(this.Eval(node.operands[1], programs, session)),
                y: programs.Numeric(this.Eval(node.operands[2], programs, session)), region: node.value}
            case "!": return !this.Eval(node.operands[1], programs, session)
            case "j":
                left := this.Eval(node.operands[1], programs, session)
                return node.value = "and" ? (left && this.Eval(node.operands[2], programs, session))
                    : (left || this.Eval(node.operands[2], programs, session))
            case "c":
                left := this.Eval(node.operands[1], programs, session)
                right := this.Eval(node.operands[2], programs, session)
                if IsObject(left) || IsObject(right)
                    throw Error("Chỉ so sánh số, chữ hoặc đúng/sai.")
                return programs.Compare(left, node.value, right)
        }
    }

    ValidatePayload(node, depth := 0) {
        if !(node is Map) || depth > 12
            throw Error("Payload cần cây Expression JSON hợp lệ.")
        kind := node["type"]
        switch kind {
            case "Literal":
                if !node.Has("value") || node.Count != 2
                    throw Error("Literal cần trường value.")
                this.ValidateLiteral(node["value"], depth + 1)
            case "MatchField":
                if node.Count != 2 || !RegExMatch(node["field"], "^(text|capture|position|color|seats)$")
                    throw Error("Trường MatchField không hợp lệ.")
            case "SignalPayload", "SignalActive":
                if node.Count != 2 || Type(node["signalId"]) != "String" || node["signalId"] = ""
                    throw Error("Expression cần tên tín hiệu.")
            case "Variable":
                if node.Count != 2 || !RegExMatch(node["variableId"], "^[A-Za-z_][A-Za-z0-9_]{0,31}$")
                    throw Error("Tên biến trong Expression không hợp lệ.")
            case "Compare":
                if node.Count != 4 || !RegExMatch(node["operator"], "^(eq|ne|lt|le|gt|ge)$")
                    throw Error("Toán tử Compare không hợp lệ.")
                this.ValidatePayload(node["left"], depth + 1)
                this.ValidatePayload(node["right"], depth + 1)
            case "Logic":
                if node.Count != 3 || !RegExMatch(node["operator"], "^(and|or|xor)$") || !(node["args"] is Array)
                    || node["args"].Length < 2 || node["args"].Length > 16
                    throw Error("Logic cần toán tử và 2–16 biểu thức.")
                for child in node["args"]
                    this.ValidatePayload(child, depth + 1)
            case "Not":
                if node.Count != 2
                    throw Error("Not cần một toán hạng.")
                this.ValidatePayload(node["operand"], depth + 1)
            case "Phase", "SecondsRemaining":
                if node.Count != 1
                    throw Error("Expression pha không nhận tham số.")
            default: throw Error("Loại Expression payload chưa hỗ trợ: " kind)
        }
    }

    ValidateLiteral(value, depth) {
        if depth > 12
            throw Error("Literal lồng quá sâu.")
        if value is Array {
            if value.Length > 100
                throw Error("Mảng Literal quá dài.")
            for item in value
                this.ValidateLiteral(item, depth + 1)
        } else if IsObject(value) && value != WolvesvilleJson.True && value != WolvesvilleJson.False && value != WolvesvilleJson.Null
            throw Error("Literal chỉ nhận null, boolean, số, chuỗi hoặc mảng.")
    }

    PayloadValue(node, matched, actions) {
        switch node["type"] {
            case "Literal": return node["value"]
            case "SignalActive": return WolvesvilleJson.Bool(actions.live.Has(node["signalId"]))
            case "SignalPayload":
                item := actions.live.Get(node["signalId"], 0)
                return item && item.HasOwnProp("payload") ? item.payload : WolvesvilleJson.Null
            case "Variable": return actions.rules.programs.variables.Get(node["variableId"], WolvesvilleJson.Null)
            case "Not":
                return WolvesvilleJson.Bool(!this.PayloadTruth(this.PayloadValue(node["operand"], matched, actions)))
            case "Logic":
                count := 0
                for child in node["args"] {
                    truth := this.PayloadTruth(this.PayloadValue(child, matched, actions))
                    if node["operator"] = "or" && truth
                        return WolvesvilleJson.True
                    if node["operator"] = "and" && !truth
                        return WolvesvilleJson.False
                    count += truth
                }
                return WolvesvilleJson.Bool(node["operator"] = "and" || (node["operator"] = "xor" && count = 1))
            case "Compare":
                left := this.PayloadValue(node["left"], matched, actions)
                right := this.PayloadValue(node["right"], matched, actions)
                op := node["operator"]
                if IsObject(left) || IsObject(right)
                    return WolvesvilleJson.Bool(op = "eq" ? left == right : op = "ne" && left != right)
                return WolvesvilleJson.Bool(actions.rules.programs.Compare(left,
                    Map("eq", "=", "ne", "!=", "lt", "<", "le", "<=", "gt", ">", "ge", ">=")[op], right))
            case "Phase":
                return actions.clock.phase ? StrLower(actions.clock.phase) : WolvesvilleJson.Null
            case "SecondsRemaining":
                return actions.clock.time >= 0 ? actions.clock.time : WolvesvilleJson.Null
            case "MatchField":
                switch node["field"] {
                    case "text", "capture": return matched.type = "Text" ? matched.text : WolvesvilleJson.Null
                    case "position": return matched.type = "Position" ? matched : WolvesvilleJson.Null
                    case "color": return matched.HasOwnProp("color") ? matched.color : WolvesvilleJson.Null
                    default: return WolvesvilleJson.Null
                }
        }
    }

    PayloadTruth(value) {
        return IsObject(value) ? value == WolvesvilleJson.True : !!value
    }
}

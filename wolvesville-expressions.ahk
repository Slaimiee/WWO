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
        if depth > 12 || !RegExMatch(text, "\G([ntbvelscjr!])(\d{1,4}):", &match, offset)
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
        Loop kind = "c" || kind = "j" || kind = "r" ? 2 : kind = "!" ? 1 : 0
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
}

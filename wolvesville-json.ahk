class WolvesvilleJson {
    static Null := {}
    static True := {}
    static False := {}

    static Parse(text) {
        position := 1
        result := this.Read(text, &position, 0)
        if Trim(SubStr(text, position), " " Chr(9) Chr(10) Chr(13)) != ""
            throw Error("Dữ liệu sau object JSON.")
        return result
    }

    static Read(text, &position, depth) {
        if depth >= 96
            throw Error("JSON lồng quá sâu.")
        this.Space(text, &position)
        ch := SubStr(text, position, 1)
        if ch = '"'
            return this.ReadString(text, &position)
        if ch = "{" || ch = "[" {
            object := ch = "{"
            finish := object ? "}" : "]"
            value := object ? Map() : []
            if object
                value.CaseSense := "On"
            position += 1
            this.Space(text, &position)
            if SubStr(text, position, 1) = finish {
                position += 1
                return value
            }
            Loop {
                this.Space(text, &position)
                if object {
                    key := this.ReadString(text, &position)
                    this.Space(text, &position)
                    if SubStr(text, position, 1) != ":" || value.Has(key)
                        throw Error("Khóa JSON thiếu dấu : hoặc bị lặp.")
                    position += 1
                    value[key] := this.Read(text, &position, depth + 1)
                } else
                    value.Push(this.Read(text, &position, depth + 1))
                this.Space(text, &position)
                ch := SubStr(text, position, 1)
                position += 1
                if ch = finish
                    return value
                if ch != ","
                    throw Error("Thiếu dấu phân cách JSON.")
            }
        }
        if !RegExMatch(text, "\G(?:true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)", &token, position)
            throw Error("Giá trị JSON không hợp lệ.")
        position += StrLen(token[0])
        switch token[0] {
            case "true": return this.True
            case "false": return this.False
            case "null": return this.Null
            default: return Number(token[0])
        }
    }

    static Space(text, &position) {
        if RegExMatch(text, "\G[ \t\r\n]+", &token, position)
            position += StrLen(token[0])
    }

    static ReadString(text, &position) {
        if !RegExMatch(text, '\G"((?:[^"\\\x00-\x1f]|\\(?:["\\/bfnrt]|u[0-9A-Fa-f]{4}))*)"', &token, position)
            throw Error("Chuỗi JSON không hợp lệ.")
        position += StrLen(token[0])
        value := token[1]
        output := ""
        start := 1
        while found := RegExMatch(value, "\\(u[0-9A-Fa-f]{4}|.)", &escape, start) {
            output .= SubStr(value, start, found - start)
            start := found + StrLen(escape[0])
            code := escape[1]
            switch code {
                case "b": output .= Chr(8)
                case "f": output .= Chr(12)
                case "n": output .= Chr(10)
                case "r": output .= Chr(13)
                case "t": output .= Chr(9)
                default:
                    if StrLen(code) = 1
                        output .= code
                    else {
                        cp := Integer("0x" SubStr(code, 2))
                        if cp = 0
                            throw Error("Chuỗi JSON chứa ký tự NUL không hỗ trợ.")
                        if cp >= 0xD800 && cp <= 0xDBFF {
                            if !RegExMatch(value, "i)\G\\u(d[c-f][0-9a-f]{2})", &low, start)
                                throw Error("Chuỗi Unicode không hợp lệ.")
                            cp := 0x10000 + ((cp - 0xD800) << 10) + Integer("0x" low[1]) - 0xDC00
                            start += 6
                        } else if cp >= 0xDC00 && cp <= 0xDFFF
                            throw Error("Chuỗi Unicode không hợp lệ.")
                        output .= Chr(cp)
                    }
            }
        }
        return output SubStr(value, start)
    }

    static Dump(value) {
        if IsObject(value) {
            if value == this.True
                return "true"
            if value == this.False
                return "false"
            if value == this.Null
                return "null"
            result := ""
            if value is Array {
                for item in value
                    result .= (A_Index > 1 ? "," : "") this.Dump(item)
                return "[" result "]"
            }
            for key, item in (value is Map ? value : value.OwnProps())
                result .= (A_Index > 1 ? "," : "") this.Quote(key) ":" this.Dump(item)
            return "{" result "}"
        }
        return Type(value) = "String" ? this.Quote(value) : String(value)
    }

    static Quote(text) {
        output := '"'
        Loop Parse text {
            c := A_LoopField
            output .= c = '"' ? '\"' : c = "\" ? "\\" : Ord(c) < 32 ? Format("\u{:04X}", Ord(c)) : c
        }
        return output '"'
    }

    static Bool(value) {
        return value ? this.True : this.False
    }
}

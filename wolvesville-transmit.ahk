class WolvesvilleTransmit {
    __New(actions) {
        this.actions := actions
        this.macro := actions.macro
        this.items := []
        this.modes := ["Always transmit", "Transmit until", "Transmit once"]
        this.sources := ["Ảnh PNG", "OCR", "Điểm ảnh RGB", "Mẫu FindText v2"]
        this.Reset()
    }

    Load(path) {
        this.items := []
        Loop Min(200, Max(0, Integer(IniRead(path, "Transmit", "Count", "0")))) {
            section := "Transmit" A_Index
            this.items.Push({name: IniRead(path, section, "Name", section), owner: IniRead(path, section, "Owner", ""),
                source: Integer(IniRead(path, section, "Source", "1")), region: IniRead(path, section, "Region", ""),
                value: IniRead(path, section, "Value", ""), mode: Integer(IniRead(path, section, "Mode", "1")),
                stop: IniRead(path, section, "Stop", ""), payloadExpression: IniRead(path, section, "PayloadExpression", "")})
        }
    }

    Write(path) {
        IniWrite(this.items.Length, path, "Transmit", "Count")
        for index, item in this.items
            for key in ["Name", "Owner", "Source", "Region", "Value", "Mode", "Stop"]
                IniWrite(item.%StrLower(key)%, path, "Transmit" index, key)
        for index, item in this.items
            if item.HasOwnProp("payloadExpression") && item.payloadExpression
                IniWrite(item.payloadExpression, path, "Transmit" index, "PayloadExpression")
    }

    Has(name) {
        for item in this.items
            if item.name = name
                return true
        return false
    }

    Reset() {
        this.state := Map()
        this.Invalidate()
    }

    Invalidate() {
        this.imageSearches := Map()
        this.published := Map()
        this.nextScan := 0
        this.scopeKey := ""
    }

    Prepare() {
        this.templates := Map()
        this.payloads := Map()
        for item in this.items {
            if item.source = 1 && !this.templates.Has(item.value) {
                samples := this.macro.LoadSamples(item.value)
                if samples.Length
                    this.templates[item.value] := samples
            }
            if item.HasOwnProp("payloadExpression") && item.payloadExpression {
                expression := WolvesvilleJson.Parse(item.payloadExpression)
                this.actions.rules.programs.expressions.ValidatePayload(expression)
                this.payloads[item.name] := expression
            }
        }
    }

    Merge(background := false) {
        ; Rebuild from active publishers. A cached signal cannot activate its own group.
        Loop this.items.Length {
            count := this.actions.live.Count
            for item in this.items {
                if this.actions.live.Has(item.name) || !this.published.Has(item.name)
                    || (background && !this.CanScanBackground(item)) || !this.actions.IsActive(item.owner)
                    continue
                state := this.state.Get(item.name, 0)
                if state && item.mode = 3 && A_TickCount >= state.until
                    continue
                this.actions.live[item.name] := this.published[item.name]
            }
            if count = this.actions.live.Count
                break
        }
    }

    Sample(hwnd, client, cache, publishRules := 0, pruneRules := 0, background := false, scope := 0, sliceImages := true) {
        global studioBridge
        now := A_TickCount
        scopeKey := (scope ? "setup" : "all") (background ? "|covered" : "")
        if scope
            for name in scope
                scopeKey .= "|" name
        if scopeKey = this.scopeKey && now + 15 < this.nextScan {
            this.Merge(background)
            return
        }
        this.scopeKey := scopeKey
        for name in this.imageSearches.Clone()
            if (scope && !scope.Has(name)) || background
                this.imageSearches.Delete(name)
        this.nextScan := now + this.macro.interval
        for name in this.published
            if this.actions.live.Has(name)
                this.actions.live.Delete(name)
        this.published := Map()
        checked := Map()
        ; Start from current signals each pass, so circular Receives cannot activate themselves.
        Loop this.items.Length + 1 {
            count := this.actions.live.Count
            if !background
                this.PrimeText(hwnd, client, cache, scope, checked)
            for item in this.items {
                if (scope && !scope.Has(item.name)) || (background && !this.CanScanBackground(item)) || checked.Has(item.name)
                    continue
                if !this.actions.IsActive(item.owner) {
                    this.macro.ScanProgress("signal", item.name, item.name, "waiting", "Nhóm phát " item.owner " chưa bật", item.owner)
                    continue
                }
                checked[item.name] := true
                state := this.state.Get(item.name, {stopped: false, latched: false, until: 0})
                if state.stopped
                    continue
                if item.mode = 3 && state.until && now >= state.until
                    continue
                if !(item.mode = 2 && state.latched) && !(item.mode = 3 && state.until) {
                    source := ["Ảnh", "OCR", "Điểm ảnh", "FindText"][item.source]
                    detail := source " · " item.region " · " SubStr(item.value, 1, 130)
                    this.macro.ScanProgress("signal", item.name, item.name, "scanning", detail, item.owner)
                    try matched := this.Matches(item, hwnd, client, cache,
                        sliceImages && this.macro.scanning && this.macro.background)
                    catch as err {
                        this.macro.ScanCheckpoint()
                        if this.imageSearches.Has(item.name)
                            this.imageSearches.Delete(item.name)
                        this.macro.ScanProgress("signal", item.name, item.name, "error", err.Message, item.owner)
                        this.actions.signalError := item.name " — " err.Message
                        if IsSet(studioBridge)
                            studioBridge.Diagnostic("tx/" item.name, this.actions.rules.RecognitionError(err, item.region, cache))
                        continue
                    }
                    if IsSet(studioBridge)
                        studioBridge.Diagnostic("tx/" item.name)
                    if !IsObject(matched) && matched = -1 {
                        this.macro.ScanProgress("signal", item.name, item.name, "pending", detail, item.owner)
                        continue
                    }
                    if !matched {
                        this.macro.ScanProgress("signal", item.name, item.name, "miss", detail, item.owner)
                        continue
                    }
                    this.macro.ScanProgress("signal", item.name, item.name, "matched", detail, item.owner)
                }
                payload := state.HasOwnProp("payload") ? state.payload : matched
                if !state.HasOwnProp("payload") && this.HasOwnProp("payloads") && this.payloads.Has(item.name) {
                    value := this.actions.rules.programs.expressions.PayloadValue(this.payloads[item.name], matched, this.actions)
                    payload := Type(value) = "String" ? {type: "Text", text: value}
                        : IsObject(value) && value.HasOwnProp("type") && value.type = "Position" ? value
                        : {type: "Value", value: value}
                }
                if IsObject(payload) && payload.HasOwnProp("color")
                    payload.DeleteProp("color")
                value := {seat: 0, seats: Map(), signal: "", deadline: 0x7FFFFFFFFFFFFFFF, payload: payload}
                this.published[item.name] := value
                this.actions.live[item.name] := value
            }
            if publishRules
                publishRules.Call()
            if this.actions.live.Count = count
                break
        }
        stopped := []
        for item in this.items {
            if this.imageSearches.Has(item.name) && (!this.actions.IsActive(item.owner) || this.state.Has(item.name))
                this.imageSearches.Delete(item.name)
            if item.mode = 2 && item.stop && this.actions.live.Has(item.stop)
                && (this.published.Has(item.name) || this.state.Has(item.name))
                stopped.Push(item.name)
        }
        for name in stopped {
            this.state[name] := {stopped: true, latched: false, until: 0}
            this.RemoveSignal(name)
        }
        if stopped.Length {
            Loop this.actions.live.Count + 1 {
                count := this.actions.live.Count
                if pruneRules
                    pruneRules.Call()
                for item in this.items
                    if this.published.Has(item.name) && !this.actions.IsActive(item.owner)
                        this.RemoveSignal(item.name)
                if this.actions.live.Count = count
                    break
            }
        }
        for item in this.items {
            if !this.published.Has(item.name) || this.state.Has(item.name) || item.mode = 1
                continue
            this.state[item.name] := {stopped: false, latched: item.mode = 2,
                until: item.mode = 3 ? A_TickCount + Max(900, this.macro.interval * 2) : 0, payload: this.published[item.name].payload}
        }
    }

    PrimeText(hwnd, client, cache, scope, checked) {
        started := 0
        for item in this.items {
            if item.source != 2 || (scope && !scope.Has(item.name)) || checked.Has(item.name)
                || this.IsPngName(item.value) || !this.actions.IsActive(item.owner) || this.state.Has(item.name)
                continue
            this.macro.ScanCheckpoint()
            ; Errors still belong to the individual matcher and its normal diagnostics.
            try {
                if this.actions.rules.PrimeText(item.region, hwnd, client, cache, started + 1)
                    started += 1
            }
            if started >= 4
                break
        }
    }

    RemoveSignal(name) {
        if this.published.Has(name)
            this.published.Delete(name)
        if this.actions.live.Has(name)
            this.actions.live.Delete(name)
    }

    Matches(item, hwnd, client, cache, sliced := false) {
        if item.source = 2 && this.IsPngName(item.value)
            throw Error("Tín hiệu " item.name " đang dùng OCR nhưng giá trị là " item.value
                . ". Hãy chọn Ảnh PNG hoặc nhập chữ cần nhận diện.")
        area := this.actions.rules.ScreenArea(item.region, client)
        if !area
            return false
        if item.source = 4 {
            hit := this.FindBound(hwnd, area, item.value)
            return hit ? this.Position(item.region, client, hit.1, hit.2, hit.3, hit.4) : false
        }
        if item.source = 3
            return this.MatchPixel(item, hwnd, client, area, cache)
        if !this.macro.background && !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h)
            return false
        if item.source = 1 {
            if !this.templates.Has(item.value)
                throw Error("Chưa có " item.value ".")
            search := 0
            if sliced {
                bounds := Format("{}|{}|{}|{}|{}|{}", hwnd, area.x - client.x, area.y - client.y, area.w, area.h,
                    client.w "|" client.h)
                search := this.imageSearches.Get(item.name, 0)
                if !search || search.bounds != bounds
                    this.imageSearches[item.name] := search := {bounds: bounds, row: -1, attempt: 1}
                search.until := A_TickCount + 25
            }
            hit := this.macro.Find(hwnd, area, this.templates[item.value], cache, search)
            if !IsObject(hit) && hit = -1
                return -1
            return hit ? this.Position(item.region, client, hit.x, hit.y, hit.w, hit.h) : false
        }
        for line in this.actions.rules.ReadText(item.region, hwnd, client, cache).lines
            if RegExMatch(line, item.value, &match) {
                text := match[0]
                Loop match.Count
                    if match.Name(A_Index) = "payload" {
                        text := match[A_Index]
                        break
                    }
                return {type: "Text", text: text}
            }
        return false
    }

    IsPngName(value) => RegExMatch(value, "i)^[a-z0-9_-]+\.png$")

    FindBound(hwnd, area, pattern) {
        backend := this.RequireFindText()
        backend.BindWindow(hwnd, 2)
        try {
            x := y := 0
            hits := backend.Find(&x, &y, area.x, area.y, area.x + area.w - 1, area.y + area.h - 1,
                0, 0, pattern, 1, 0)
            return hits ? hits[1] : 0
        } finally backend.BindWindow(0)
    }

    RequireFindText() {
        if !(backend := this.BoundFindText())
            throw Error("Mẫu FindText cần Lib\FindText.ahk tương thích với AutoHotkey v2 (Find và BindWindow).")
        return backend
    }

    BoundFindText() {
        backend := this.FindTextBackend()
        return backend && HasMethod(backend, "Find") && HasMethod(backend, "BindWindow") ? backend : 0
    }

    Position(region, client, x, y, w, h) {
        return {type: "Position", regionId: region, x: x - client.x, y: y - client.y, width: w, height: h}
    }

    CanScanBackground(item) {
        backend := this.FindTextBackend()
        return backend && HasMethod(backend, "BindWindow") && (item.source = 4 && HasMethod(backend, "Find")
            || item.source = 3 && HasMethod(backend, "GetBitsFromScreen"))
    }

    FindTextBackend() {
        return IsSet(FindText) ? FindText : 0
    }

    MatchPixel(item, hwnd, client, area, cache) {
        this.ParsePixel(item.value, &dx, &dy, &color, &tolerance)
        if area.HasOwnProp("sx")
            dx := Round(dx * area.sx), dy := Round(dy * area.sy)
        if dx >= area.w || dy >= area.h
            throw Error("Điểm ảnh nằm ngoài vùng nhận diện.")
        x := area.x + dx, y := area.y + dy
        if this.macro.background {
            frame := this.macro.BackgroundFrame(hwnd, client, cache)
            actual := frame.ColorAt(x - client.x, y - client.y)
        } else if this.macro.OwnsArea(hwnd, x, y, 1, 1) {
            actual := Integer(PixelGetColor(x, y))
        } else if this.CanScanBackground(item) {
            backend := this.FindTextBackend()
            if WinGetMinMax(hwnd) = -1
                return false
            scanX := x, scanY := y, w := 1, h := 1
            backend.BindWindow(hwnd, 2)
            try {
                bits := backend.GetBitsFromScreen(&scanX, &scanY, &w, &h, 1, &originX, &originY, &width, &height)
                if !bits.Scan0 || w != 1 || h != 1 || scanX != x || scanY != y
                    return false
                actual := NumGet(bits.Scan0 + (y - originY) * bits.Stride + (x - originX) * 4, "UInt") & 0xFFFFFF
            } finally backend.BindWindow(0)
        } else {
            return false
        }
        for shift in [0, 8, 16]
            if Abs(((actual >> shift) & 255) - ((color >> shift) & 255)) > tolerance
                return false
        result := this.Position(item.region, client, x, y, 1, 1)
        result.color := Format("#{:06X}", actual)
        return result
    }

    ParsePixel(value, &x, &y, &color, &tolerance) {
        if !RegExMatch(value, "i)^\s*(\d{1,5})\s*,\s*(\d{1,5})\s*,\s*#([a-f0-9]{6})(?:\s*,\s*(\d{1,3}))?\s*$", &m)
            throw Error("Nhập điểm ảnh theo mẫu 12,8,#FFAA00,10.")
        x := Integer(m[1]), y := Integer(m[2]), color := Integer("0x" m[3])
        tolerance := m[4] = "" ? this.macro.tolerance : Integer(m[4])
        if tolerance > 255
            throw Error("Dung sai điểm ảnh phải nằm trong 0–255.")
    }

    Build(window) {
        panel := this.pane := WolvesvillePane(window)
        panel.AddText("x30 y55 w779", "Transmit • tín hiệu từ ảnh hoặc OCR")
        this.list := panel.AddListView("x30 y83 w392 h283 -Multi", ["Transmit", "Nhóm phát", "Chế độ"])
        for index, width in [128, 115, 128]
            this.list.ModifyCol(index, width)
        this.list.OnEvent("ItemSelect", (control, row, selected) => selected && this.Select(row))
        panel.AddText("x439 y83", "Tên Transmit")
        this.name := WolvesvilleEdit(panel, "x439 y106 w370", "Ví dụ Đã thấy vai Xạ thủ")
        this.owner := panel.AddDropDownList("x439 y146 w370", [])
        this.source := panel.AddDropDownList("x439 y184 w222 Choose1", this.sources)
        this.source.OnEvent("Change", (*) => this.RefreshSources())
        this.region := panel.AddComboBox("x439 y224 w370", [])
        WolvesvilleCue(this.region, "Tên vùng nhận diện")
        this.value := panel.AddComboBox("x439 y264 w370", [])
        WolvesvilleCue(this.value, "Tên PNG hoặc biểu thức OCR")
        this.mode := panel.AddDropDownList("x439 y304 w370 Choose1", this.modes)
        this.stop := panel.AddComboBox("x439 y344 w370", [])
        this.payload := WolvesvilleEdit(panel, "x439 y378 w370", "Expression JSON • để trống để gửi kết quả nhận diện")
        WolvesvilleCue(this.stop, "Tín hiệu dừng • chỉ dùng cho Until")
        this.mode.OnEvent("Change", (*) => this.DescribeMode())
        WolvesvilleLine(panel, 30, 408, 779)
        panel.AddButton("x30 y414 w122", "+ Transmit").OnEvent("Click", (*) => this.Select(0))
        panel.AddButton("x162 y414 w112", "Lưu").OnEvent("Click", ObjBindMethod(this, "Commit"))
        panel.AddButton("x284 y414 w112", "Xóa").OnEvent("Click", ObjBindMethod(this, "Delete"))
        panel.AddButton("x406 y414 w112", "Về nhóm").OnEvent("Click", (*) => this.actions.ShowTransmit(false))
        this.status := panel.AddText("x30 y465 w779 r4", "")
        panel.Show(false)
    }

    Refresh() {
        if !this.HasOwnProp("list")
            return
        this.list.Delete()
        for item in this.items
            this.list.Add("", item.name, item.owner ? item.owner : "Độc lập", this.modes[item.mode])
    }

    Select(index) {
        this.index := index
        if !index
            this.list.Modify(0, "-Select")
        item := index ? this.items[index] : {name: "", owner: "", source: 1, region: "", value: "", mode: 1, stop: ""}
        this.name.Value := item.name
        names := ["Độc lập"]
        for name in this.actions.Names()
            names.Push(name)
        WolvesvilleFill(this.owner, names)
        this.owner.Choose(this.actions.Find(item.owner) + 1)
        this.source.Choose(item.source)
        WolvesvilleFill(this.region, this.actions.rules.RegionNames())
        this.region.Text := item.region
        this.RefreshSources(item.value)
        this.mode.Choose(item.mode)
        WolvesvilleFill(this.stop, this.actions.rules.SignalNames())
        this.stop.Text := item.stop
        this.payload.Value := item.HasOwnProp("payloadExpression") ? item.payloadExpression : ""
        this.DescribeMode()
    }

    DescribeMode() {
        mode := this.mode.Value
        this.stop.Enabled := mode = 2
        this.status.Text := [
            "Always transmit • Phát khi ảnh hoặc OCR còn khớp.",
            "Transmit until • Phát từ lúc khớp cho đến khi nhận tín hiệu dừng. Để trống tín hiệu dừng để giữ tới hết lượt.",
            "Transmit once • Phát một lần mỗi lượt và giữ tín hiệu đủ lâu để nhóm nhận đọc được."
        ][mode]
    }

    RefreshSources(text?) {
        if !IsSet(text)
            text := this.value.Text
        WolvesvilleFill(this.value, this.source.Value = 1 ? this.macro.ResourceFiles(true) : [])
        this.value.Text := text
    }

    Commit(*) {
        name := Trim(this.name.Value)
        existing := this.index ? this.items[this.index].name : ""
        try {
            if !name || InStr(name, "|") || (name != existing && this.actions.rules.IsSignal(name))
                throw Error("Nhập tên tín hiệu chưa dùng và không chứa dấu |.")
            if existing && existing != name && this.actions.rules.HasDependent(existing)
                throw Error("Gỡ những liên kết đang dùng Transmit này trước khi đổi tên.")
            region := StrLower(Trim(this.region.Text))
            if !RegExMatch(region, "^[a-z][a-z0-9_-]{0,39}$")
                throw Error("Nhập hoặc chọn tên vùng nhận diện.")
            value := Trim(this.value.Text)
            source := this.source.Value
            if source = 1 {
                if !value
                    value := this.macro.NextResourceName("transmit")
                if !RegExMatch(value, "i)^[a-z0-9_-]+(?:\.png)?$")
                    throw Error("Nhập tên ảnh PNG trong Resources.")
                if !RegExMatch(value, "i)\.png$")
                    value .= ".png"
            } else if source = 2 {
                if !value
                    throw Error("Nhập biểu thức OCR.")
                if this.IsPngName(value)
                    throw Error("Đã nhập tên ảnh PNG. Chọn cách nhận diện Ảnh hoặc nhập chữ cần khớp với OCR.")
                RegExMatch("", value)
            } else if source = 3
                this.ParsePixel(value, &x, &y, &color, &tolerance)
            else if !value
                throw Error("Dán mẫu nhận diện FindText v2.")
            mode := this.mode.Value
            stop := mode = 2 ? Trim(this.stop.Text) : ""
            if stop && (stop = name || !this.actions.rules.IsSignal(stop))
                throw Error("Chọn một tín hiệu dừng khác đã tồn tại.")
            owner := this.owner.Value > 1 ? this.owner.Text : ""
            if owner && this.actions.GroupReceives(owner, name)
                throw Error("Nhóm phát cần một tín hiệu Receive khác để kích hoạt.")
            updated := this.items.Clone()
            expression := Trim(this.payload.Value)
            if expression {
                tree := WolvesvilleJson.Parse(expression)
                this.actions.rules.programs.expressions.ValidatePayload(tree)
                expression := WolvesvilleJson.Dump(tree)
            }
            item := {name: name, owner: owner, source: source, region: region, value: value, mode: mode, stop: stop,
                payloadExpression: expression}
            if this.index
                updated[this.index] := item
            else
                updated.Push(item)
            this.Save(updated)
            this.status.Text := "Đã lưu " name "."
        } catch as err {
            this.status.Text := err.Message
        }
    }

    Delete(*) {
        if !this.index
            return
        name := this.items[this.index].name
        if this.actions.rules.HasDependent(name) {
            this.status.Text := "Gỡ những liên kết dùng Transmit này trước khi xóa."
            return
        }
        updated := this.items.Clone()
        updated.RemoveAt(this.index)
        try {
            this.Save(updated)
            this.status.Text := "Đã xóa " name "."
        } catch as err {
            this.status.Text := err.Message
        }
    }

    Save(updated) {
        previous := this.items
        this.items := updated
        try this.actions.rules.Save()
        catch as err {
            this.items := previous
            throw err
        }
        this.Refresh()
        this.Select(0)
    }
}

class WolvesvilleTransmit {
    __New(actions) {
        this.actions := actions
        this.macro := actions.macro
        this.items := []
        this.modes := ["Always transmit", "Transmit until", "Transmit once"]
        this.Reset()
    }

    Load(path) {
        this.items := []
        Loop Min(200, Max(0, Integer(IniRead(path, "Transmit", "Count", "0")))) {
            section := "Transmit" A_Index
            this.items.Push({name: IniRead(path, section, "Name", section), owner: IniRead(path, section, "Owner", ""),
                source: Integer(IniRead(path, section, "Source", "1")), region: IniRead(path, section, "Region", ""),
                value: IniRead(path, section, "Value", ""), mode: Integer(IniRead(path, section, "Mode", "1")),
                stop: IniRead(path, section, "Stop", "")})
        }
    }

    Write(path) {
        IniWrite(this.items.Length, path, "Transmit", "Count")
        for index, item in this.items
            for key in ["Name", "Owner", "Source", "Region", "Value", "Mode", "Stop"]
                IniWrite(item.%StrLower(key)%, path, "Transmit" index, key)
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
        this.published := Map()
        this.nextScan := 0
    }

    Prepare() {
        this.templates := Map()
        for item in this.items {
            if item.source = 1 && !this.templates.Has(item.value) {
                samples := this.macro.LoadSamples(item.value)
                if samples.Length
                    this.templates[item.value] := samples
            }
        }
    }

    Merge() {
        for name, value in this.published
            this.actions.live[name] := value
    }

    Sample(hwnd, client, cache, publishRules := 0, pruneRules := 0) {
        now := A_TickCount
        if now + 15 < this.nextScan {
            this.Merge()
            return
        }
        this.nextScan := now + this.macro.interval
        for name in this.published
            if this.actions.live.Has(name)
                this.actions.live.Delete(name)
        this.published := Map()
        checked := Map()
        ; Start from current signals each pass, so circular Receives cannot activate themselves.
        Loop this.items.Length + 1 {
            count := this.actions.live.Count
            if publishRules
                publishRules.Call()
            for item in this.items {
                if checked.Has(item.name) || !this.actions.IsActive(item.owner)
                    continue
                checked[item.name] := true
                state := this.state.Get(item.name, {stopped: false, latched: false, until: 0})
                if state.stopped
                    continue
                if item.mode = 3 && state.until && now >= state.until
                    continue
                if !(item.mode = 2 && state.latched) && !(item.mode = 3 && state.until) {
                    try matched := this.Matches(item, hwnd, client, cache)
                    catch as err {
                        this.actions.signalError := item.name " — " err.Message
                        continue
                    }
                    if !matched
                        continue
                }
                value := {seat: 0, seats: Map(), signal: "", deadline: 0x7FFFFFFFFFFFFFFF}
                this.published[item.name] := value
                this.actions.live[item.name] := value
            }
            if this.actions.live.Count = count
                break
        }
        stopped := []
        for item in this.items {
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
                until: item.mode = 3 ? now + Max(900, this.macro.interval * 2) : 0}
        }
    }

    RemoveSignal(name) {
        if this.published.Has(name)
            this.published.Delete(name)
        if this.actions.live.Has(name)
            this.actions.live.Delete(name)
    }

    Matches(item, hwnd, client, cache) {
        area := this.actions.rules.ScreenArea(item.region, client)
        if !area || !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h)
            return false
        if item.source = 1 {
            if !this.templates.Has(item.value)
                throw Error("Chưa có " item.value ".")
            return !!this.macro.Find(hwnd, area, this.templates[item.value])
        }
        for line in this.actions.rules.ReadText(item.region, hwnd, client, cache).lines
            if RegExMatch(line, item.value)
                return true
        return false
    }

    Build(window) {
        panel := this.pane := WolvesvillePane(window)
        panel.AddText("x30 y55 w779", "Transmit • tín hiệu từ ảnh hoặc OCR")
        this.list := panel.AddListView("x30 y83 w392 h283 -Multi", ["Transmit", "Nhóm phát", "Chế độ"])
        for index, width in [128, 115, 128]
            this.list.ModifyCol(index, width)
        this.list.OnEvent("ItemSelect", (control, row, selected) => selected && this.Select(row))
        WolvesvilleLists.Register(this.list, (*) => this.Select(0))
        panel.AddText("x439 y83", "Tên Transmit")
        this.name := WolvesvilleEdit(panel, "x439 y106 w370", "Ví dụ Đã thấy vai Xạ thủ")
        this.owner := panel.AddDropDownList("x439 y146 w370", [])
        this.source := panel.AddDropDownList("x439 y184 w222 Choose1", ["Ảnh PNG", "OCR khớp biểu thức"])
        this.source.OnEvent("Change", (*) => this.RefreshSources())
        this.region := panel.AddComboBox("x439 y224 w370", [])
        WolvesvilleCue(this.region, "Tên vùng nhận diện")
        this.value := panel.AddComboBox("x439 y264 w370", [])
        WolvesvilleCue(this.value, "Tên PNG hoặc biểu thức OCR")
        this.mode := panel.AddDropDownList("x439 y304 w370 Choose1", this.modes)
        this.stop := panel.AddComboBox("x439 y344 w370", [])
        WolvesvilleCue(this.stop, "Tín hiệu dừng • chỉ dùng cho Until")
        this.mode.OnEvent("Change", (*) => this.DescribeMode())
        WolvesvilleLine(panel, 30, 398, 779)
        panel.AddButton("x30 y414 w122", "+ Transmit").OnEvent("Click", (*) => this.Select(0))
        panel.AddButton("x162 y414 w112", "Lưu").OnEvent("Click", ObjBindMethod(this, "Commit"))
        panel.AddButton("x284 y414 w112", "Xóa").OnEvent("Click", ObjBindMethod(this, "Delete"))
        panel.AddButton("x406 y414 w112", "Về nhóm").OnEvent("Click", (*) => this.actions.ShowTransmit(false))
        this.status := panel.AddText("x30 y465 w779 r4", "")
        panel.Show(false)
    }

    Refresh() {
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
            } else {
                if !value
                    throw Error("Nhập biểu thức OCR.")
                RegExMatch("", value)
            }
            mode := this.mode.Value
            stop := mode = 2 ? Trim(this.stop.Text) : ""
            if stop && (stop = name || !this.actions.rules.IsSignal(stop))
                throw Error("Chọn một tín hiệu dừng khác đã tồn tại.")
            owner := this.owner.Value > 1 ? this.owner.Text : ""
            if owner && this.actions.GroupReceives(owner, name)
                throw Error("Nhóm phát cần một tín hiệu Receive khác để kích hoạt.")
            updated := this.items.Clone()
            item := {name: name, owner: owner, source: source, region: region, value: value, mode: mode, stop: stop}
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

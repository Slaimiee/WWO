class WolvesvilleWorkerState {
    AddTab3(options, values) => WorkerField("choice", values, 1)
    AddListView(options, columns) => WorkerField("table", [])
    AddListBox(options, items) => WorkerField("choice", items)
    AddDropDownList(options, items) => WorkerField("choice", items, InStr(options, "Choose1") ? 1 : 0)
    AddComboBox(options, items) => WorkerField("combo", items)
    AddEdit(options, value := "") => WorkerField("value", [], value)
    AddText(options, text := "") => WorkerField("value", [], text)
    AddCheckbox(options, text := "") => WorkerField("value", [])
    AddButton(options, text := "") => WorkerField("value", [], text)
    SetFont(*) => 0
    OnEvent(*) => 0
    Show(*) => 0
    Hide(*) => 0
}

class WorkerField {
    __New(kind, items, value := 0) {
        this.kind := kind
        this.items := items.Clone()
        this.Value := value
        this.textValue := ""
        this.Enabled := true
        this.Visible := true
        this.checked := Map()
    }

    Text {
        get {
            if this.kind = "combo"
                return this.textValue
            if this.kind = "choice"
                return this.items.Has(this.Value) ? this.items[this.Value] : ""
            return this.Value
        }
        set {
            if this.kind = "combo"
                this.textValue := value
            else
                this.Value := value
        }
    }

    Add(options, cells*) {
        if this.kind = "table" {
            this.items.Push(cells)
            if InStr(options, "Check")
                this.checked[this.items.Length] := true
        } else
            for item in options
                this.items.Push(item)
        return this.items.Length
    }

    Delete() {
        this.items := []
        this.checked.Clear()
        this.Value := 0
    }

    Choose(index) {
        this.Value := this.items.Has(index) ? index : 0
        if this.kind = "combo"
            this.textValue := this.Value ? this.items[index] : ""
    }

    Modify(index, options) {
        if InStr(options, "-Check") {
            if index
                this.checked.Delete(index)
            else
                this.checked.Clear()
        } else if InStr(options, "Check") && this.items.Has(index)
            this.checked[index] := true
        if InStr(options, "-Select")
            this.Value := 0
        else if InStr(options, "Select") && this.items.Has(index)
            this.Value := index
    }

    GetNext(after := 0, options := "") {
        if options = "Checked" {
            Loop this.items.Length - after {
                index := after + A_Index
                if this.checked.Has(index)
                    return index
            }
            return 0
        }
        return this.Value > after ? this.Value : 0
    }

    GetText(row, column) => this.items[row][column]
    GetCount() => this.items.Length
    Opt(*) => 0
    ModifyCol(*) => 0
    UseTab(*) => 0
    OnEvent(*) => 0
}

class WolvesvillePane {
    __New(window) {
        this.window := window
        this.controls := []
    }

    __Call(name, params) {
        control := this.window.%name%(params*)
        this.controls.Push(control)
        return control
    }

    Show(visible := true) {
        for control in this.controls
            control.Visible := visible
    }
}

WolvesvilleEdit(panel, options, hint, value := "") {
    control := panel.AddEdit(options, value)
    return control
}

WolvesvilleCue(combo, hint) => 0

WolvesvilleLine(panel, x, y, width) {
    panel.AddText(Format("x{} y{} w{} h2 +0x10", x, y, width))
}

WolvesvilleFill(list, values) {
    list.Delete()
    if values.Length
        list.Add(values)
}

class WolvesvilleLibrary {
    __New(macro, panel) {
        this.macro := macro
        panel.AddText("x30 y55 w380", "Ảnh trong Resources")
        panel.AddText("x438 y55 w380", "Vùng đã vẽ")
        this.images := panel.AddListBox("x30 y83 w371 h246", [])
        this.regions := panel.AddListBox("x438 y83 w371 h246", [])
        this.images.OnEvent("Change", (*) => this.PickImage())
        this.regions.OnEvent("Change", (*) => this.PickRegion())
        WolvesvilleLine(panel, 30, 344, 779)
        panel.AddText("x30 y361 w370", "Tên ảnh dùng để chụp hoặc quét thử")
        this.file := WolvesvilleEdit(panel, "x30 y385 w371", "Ví dụ abc.png trong Resources")
        panel.AddText("x438 y361 w370", "Tên vùng dùng để vẽ hoặc giới hạn quét thử")
        this.name := WolvesvilleEdit(panel, "x438 y385 w371", "Ví dụ phase hoặc slot1 • có thể để trống")
        panel.AddButton("x30 y424 w109", "Chụp thêm mẫu").OnEvent("Click", ObjBindMethod(this, "Capture"))
        panel.AddButton("x148 y424 w86", "Quét thử").OnEvent("Click", ObjBindMethod(this, "Test"))
        panel.AddButton("x243 y424 w158", "Xóa mẫu mới nhất").OnEvent("Click", ObjBindMethod(this, "DeleteImage"))
        panel.AddButton("x438 y424 w132", "Vẽ vùng").OnEvent("Click", ObjBindMethod(this, "Draw"))
        panel.AddButton("x581 y424 w114", "Xóa vùng").OnEvent("Click", ObjBindMethod(this, "DeleteArea"))
        WolvesvilleLine(panel, 30, 468, 779)
        this.status := panel.AddText("x30 y484 w779 r3", "Chọn cùng tên ảnh để chụp thêm biến thể. Bỏ trống tên vùng để quét toàn cửa sổ.")
    }

    Refresh() {
        this.files := this.macro.ResourceFiles(true)
        this.sampleCounts := []
        labels := []
        selected := 0
        for index, file in this.files {
            count := this.macro.SamplePaths(file).Length
            this.sampleCounts.Push(count)
            labels.Push(file (count ? "   [" count " mẫu]" : "   [Chưa chụp]"))
            if file = this.file.Value
                selected := index
        }
        WolvesvilleFill(this.images, labels)
        if selected
            this.images.Choose(selected)
        this.areas := this.macro.rules.RegionNames()
        labels := []
        selected := 0
        for index, name in this.areas {
            area := this.macro.rules.regions[name]
            labels.Push(Format("{}   ({}, {}) • {} × {}", name, area.x, area.y, area.w, area.h))
            if name = this.name.Value
                selected := index
        }
        WolvesvilleFill(this.regions, labels)
        if selected
            this.regions.Choose(selected)
    }

    PickImage() {
        if this.images.Value
            this.file.Value := this.files[this.images.Value]
    }

    PickRegion() {
        if this.regions.Value
            this.name.Value := this.areas[this.regions.Value]
    }

    DeleteImage(*) {
        if !this.images.Value
            return this.Report("Chọn ảnh trong danh sách trước khi xóa.")
        file := this.files[this.images.Value]
        samples := this.macro.SamplePaths(file)
        if !samples.Length
            return this.Report("Tên này chưa có mẫu để xóa.")
        sample := samples[-1]
        try {
            FileRecycle(sample.path)
            this.file.Value := file
            this.Report(Format("Đã chuyển {} của {} vào Thùng rác. Còn {} mẫu.", sample.label, file, samples.Length - 1))
        } catch as err {
            this.Report(err.Message)
        }
    }

    DeleteArea(*) {
        if !this.regions.Value
            return this.Report("Chọn vùng trong danh sách trước khi xóa.")
        name := this.areas[this.regions.Value]
        regions := this.macro.rules.regions
        area := regions.Delete(name)
        try {
            this.macro.rules.Save()
            this.name.Value := ""
            this.Report("Đã xóa vùng " name ". Có thể dùng lại tên này khi vẽ vùng mới.")
        } catch as err {
            regions[name] := area
            this.Report(err.Message)
        }
    }

    Capture(*) {
        file := this.ImageName()
        if !file
            return
        this.macro.CaptureRegion(this.macro.manager.gui, ObjBindMethod(this, "Report"),
            ObjBindMethod(this.macro, "SaveSample", file))
    }

    Draw(*) {
        name := StrLower(Trim(this.name.Value))
        if !name {
            index := 1
            while this.macro.rules.regions.Has("vung" index)
                index += 1
            name := "vung" index
        }
        if !RegExMatch(name, "^[a-z][a-z0-9_-]{0,39}$") {
            this.status.Text := "Tên vùng bắt đầu bằng chữ và dùng chữ a–z, số, dấu - hoặc _."
            return
        }
        this.macro.CaptureRegion(this.macro.manager.gui, ObjBindMethod(this, "Report"),
            ObjBindMethod(this, "SaveArea", name))
    }

    SaveArea(name, capture, left, top, width, height) {
        note := this.macro.rules.SaveRegion(name, capture, left, top, width, height)
        this.name.Value := name
        return note
    }

    Test(*) {
        Critical()
        if this.macro.IsBusy()
            return
        file := this.ImageName()
        if !file
            return
        if !this.macro.manager.CheckBinding() || this.macro.manager.hidden {
            this.status.Text := "Khóa và hiện cửa sổ Wolvesville trước khi quét."
            return
        }
        hwnd := this.macro.manager.bound.hwnd
        window := this.macro.manager.gui
        window.Hide()
        try {
            templates := this.macro.LoadSamples(file)
            if !templates.Length
                throw Error("Chưa có " file ". Bấm Chụp thêm mẫu để tạo.")
            WinActivate(hwnd)
            if !WinWaitActive(hwnd, , 2)
                throw Error("Không thể đưa cửa sổ Wolvesville ra trước.")
            Sleep(100)
            DllCall("dwmapi\DwmFlush", "Int")
            region := StrLower(Trim(this.name.Value))
            area := region ? this.macro.rules.ScreenArea(region, this.macro.ClientArea(hwnd))
                : this.macro.VisibleClient(hwnd)
            if !area
                throw Error("Vùng quét chưa được vẽ hoặc cửa sổ đã đổi kích thước.")
            hit := this.macro.Find(hwnd, area, templates)
            this.status.Text := hit
                ? Format("Đã tìm thấy {} ({}) tại ({}, {}).", file, hit.label, hit.x, hit.y)
                : "Chưa tìm thấy " file " trong vùng quét."
        } catch as err {
            this.status.Text := err.Message
        } finally {
            if !this.macro.manager.studio
                window.Show()
        }
    }

    ImageName() {
        file := StrLower(Trim(this.file.Value))
        if !RegExMatch(file, "^[a-z0-9_-]+(?:\.png)?$") {
            this.status.Text := "Nhập tên ảnh PNG gồm chữ, số, dấu - hoặc _."
            return ""
        }
        if !RegExMatch(file, "\.png$")
            file .= ".png"
        this.file.Value := file
        return file
    }

    Report(note) {
        this.status.Text := note
        this.Refresh()
    }
}

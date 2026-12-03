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
    DllCall("SendMessageW", "Ptr", control.Hwnd, "UInt", 0x1501, "Ptr", 1, "WStr", hint, "Ptr")
    return control
}

WolvesvilleCue(combo, hint) {
    field := DllCall("FindWindowExW", "Ptr", combo.Hwnd, "Ptr", 0, "WStr", "Edit", "Ptr", 0, "Ptr")
    if field
        DllCall("SendMessageW", "Ptr", field, "UInt", 0x1501, "Ptr", 1, "WStr", hint, "Ptr")
}

WolvesvilleLine(panel, x, y, width) {
    panel.AddText(Format("x{} y{} w{} h2 +0x10", x, y, width))
}

WolvesvilleFill(list, values) {
    list.Delete()
    if values.Length
        list.Add(values)
}

class WolvesvilleLists {
    static lists := Map()

    static Register(control, onClear := 0, onQuickEdit := 0, checkboxes := false) {
        if !this.lists.Count {
            OnMessage(0x0201, ObjBindMethod(this, "Mouse"))
            OnMessage(0x0203, ObjBindMethod(this, "Mouse"))
        }
        this.lists[control.Hwnd] := {control: control, clear: onClear, edit: onQuickEdit,
            checks: checkboxes, lastRow: 0, lastClick: 0}
    }

    static Mouse(wParam, lParam, message, hwnd) {
        if !this.lists.Has(hwnd)
            return
        entry := this.lists[hwnd]
        control := entry.control
        x := (lParam << 48) >> 48
        y := (lParam << 32) >> 48
        if control is Gui.ListView {
            hit := Buffer(24, 0)
            NumPut("Int", x, "Int", y, hit)
            row := DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x1039, "Ptr", 0, "Ptr", hit, "Int") + 1
            if !row || (entry.checks && NumGet(hit, 8, "UInt") & 8)
                return
            selected := control.GetNext()
        } else {
            hit := DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x01A9, "Ptr", 0, "Ptr", lParam, "UInt")
            if hit >> 16
                return
            row := (hit & 0xFFFF) + 1
            rect := Buffer(16)
            if DllCall("SendMessageW", "Ptr", hwnd, "UInt", 0x0198, "Ptr", row - 1, "Ptr", rect, "Ptr") = -1
                || y < NumGet(rect, 4, "Int") || y >= NumGet(rect, 12, "Int")
                return
            selected := control.Value
        }
        if entry.edit {
            now := A_TickCount
            if entry.lastRow = row && now - entry.lastClick <= 250 {
                entry.lastRow := 0
                if control is Gui.ListView
                    control.Modify(row, "Select Focus")
                else
                    control.Choose(row)
                SetTimer(() => entry.edit.Call(row), -1)
                return 0
            }
            entry.lastRow := row
            entry.lastClick := now
        }
        if selected = row {
            if control is Gui.ListView
                control.Modify(row, "-Select -Focus")
            else
                control.Choose(0)
            if entry.clear
                entry.clear.Call()
            return 0
        }
        if entry.edit && message = 0x0203 {
            if control is Gui.ListView
                control.Modify(row, "Select Focus")
            else
                control.Choose(row)
            if entry.clear
                entry.clear.Call()
            return 0
        }
    }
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
        WolvesvilleLists.Register(this.images, (*) => this.file.Value := "")
        WolvesvilleLists.Register(this.regions, (*) => this.name.Value := "")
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

class WolvesvilleSetup {
    __New(macro) {
        this.macro := macro
        this.path := A_ScriptDir "\Wolvesville-setup.ini"
        this.editor := 0
        this.stages := ["Vào phòng", "Bắt đầu trận", "Sau trận", "Xác nhận về phòng", "Dấu hiệu màn chính"]
        this.steps := []
        for defaults in [
            ["Play", "play.png", 1], ["Custom Game", "custom-game.png", 1],
            ["Create Game", "create-game.png", 1], ["Start Game", "start-game.png", 2],
            ["Về phòng sau trận", "return-room.png", 3],
            ["Dấu hiệu đã về phòng (tùy chọn)", "room.png", 4],
            ["Dấu hiệu màn hình chính (tùy chọn)", "home.png", 5]
        ]
            this.steps.Push({label: defaults[1], file: defaults[2], stage: defaults[3],
                group: "", wait: defaults[3] > 3, source: 1, region: "", pattern: ""})
        this.Load()
    }

    Load() {
        if this.macro.manager.studio && EnvGet("WOLVESVILLE_STUDIO_JSON") = "1"
            return
        count := IniRead(this.path, "Steps", "Count", "")
        if count = ""
            return
        this.steps := []
        Loop Min(100, Max(0, Integer(count))) {
            section := "Step" A_Index
            this.steps.Push({label: IniRead(this.path, section, "Label", section),
                file: IniRead(this.path, section, "File", ""),
                stage: Max(1, Min(5, Integer(IniRead(this.path, section, "Stage", "1")))),
                source: Max(1, Min(3, Integer(IniRead(this.path, section, "Source", "1")))),
                group: IniRead(this.path, section, "Group",
                    IniRead(this.path, section, "Enabled", "1") = "0" ? "Bước tạm tắt" : ""),
                wait: Integer(IniRead(this.path, section, "Wait", "0")),
                region: IniRead(this.path, section, "Region", ""),
                pattern: IniRead(this.path, section, "Pattern", "")})
        }
    }

    Save(steps) {
        if this.macro.manager.studio {
            this.steps := this.macro.steps := steps
            return
        }
        temp := this.path ".tmp"
        try {
            FileOpen(temp, "w", "UTF-16").Close()
            IniWrite(steps.Length, temp, "Steps", "Count")
            for index, step in steps
                for key in ["Label", "File", "Stage", "Source", "Group", "Wait", "Region", "Pattern"]
                    IniWrite(step.%StrLower(key)%, temp, "Step" index, key)
            FileMove(temp, this.path, true)
        } finally {
            if FileExist(temp)
                FileDelete(temp)
        }
        this.steps := this.macro.steps := steps
    }

    AddControls(panel) {
        panel.AddButton("x30 y330 w105", "+ Bước").OnEvent("Click", (*) => this.Edit(0))
        this.editButton := panel.AddButton("x+8 yp w105", "Sửa bước")
        this.deleteButton := panel.AddButton("x+8 yp w105", "Xóa bước")
        this.upButton := panel.AddButton("x+8 yp w90", "Lên")
        this.downButton := panel.AddButton("x+8 yp w90", "Xuống")
        this.editButton.OnEvent("Click", ObjBindMethod(this, "EditSelected"))
        this.deleteButton.OnEvent("Click", ObjBindMethod(this, "Delete"))
        this.upButton.OnEvent("Click", (*) => this.Move(-1))
        this.downButton.OnEvent("Click", (*) => this.Move(1))
    }

    Refresh(index := 0) {
        sample := this.macro.sample
        sample.Delete()
        names := []
        for step in this.steps
            names.Push((this.macro.rules.actions.IsEnabled(step.group) ? "" : "[Tắt] ") step.label " — " this.stages[step.stage]
                (step.group ? " • " step.group : ""))
        if names.Length {
            sample.Add(names)
            if index
                sample.Choose(Min(index, names.Length))
        }
        this.macro.UpdateSampleStatus()
    }

    EditSelected(*) {
        if index := this.macro.sample.Value
            this.Edit(index)
    }

    Deselect(*) {
        this.macro.sample.Choose(0)
        this.macro.UpdateSampleStatus()
    }

    UpdateSelection(index) {
        this.editButton.Enabled := index > 0
        this.deleteButton.Enabled := index > 0
        this.upButton.Enabled := index > 1
        this.downButton.Enabled := index > 0 && index < this.steps.Length
    }

    Edit(index) {
        if this.editor || this.macro.IsBusy()
            return
        if !this.HasOwnProp("editPane")
            this.BuildEditor(this.macro.manager.gui)
        if !index
            this.Deselect()
        step := index ? this.steps[index] : {label: "", file: "", stage: 1,
            group: "", wait: 0, source: 1, region: "", pattern: ""}
        this.editor := true
        this.editIndex := index
        this.title.Text := index ? "Sửa bước" : "Thêm bước"
        this.label.Value := step.label
        this.stage.Choose(step.stage)
        this.source.Choose(step.source)
        names := ["Không gán nhóm"]
        for name in this.macro.rules.actions.Names()
            names.Push(name)
        WolvesvilleFill(this.groupPick, names)
        this.groupPick.Choose(this.macro.rules.actions.Find(step.group) + 1)
        this.wait.Value := step.wait
        this.file.Value := step.file
        this.region.Value := step.region
        this.pattern.Value := step.pattern
        this.status.Text := ""
        this.macro.settings.Show(false)
        this.editPane.Show()
        this.RefreshPickers()
        this.UpdateSource()
    }

    BuildEditor(window) {
        panel := this.editPane := WolvesvillePane(window)
        this.title := panel.AddText("x30 y55 w779", "Thêm bước")
        WolvesvilleLine(panel, 30, 80, 779)
        panel.AddText("x30 y96", "Tên bước")
        this.label := WolvesvilleEdit(panel, "x30 y120 w357", "Ví dụ Xác nhận tạo phòng")
        panel.AddText("x30 y158", "Giai đoạn")
        this.stage := panel.AddDropDownList("x30 y181 w170 Choose1", this.stages)
        panel.AddText("x211 y158", "Nhóm điều khiển")
        this.groupPick := panel.AddDropDownList("x211 y181 w176", [])
        panel.AddText("x30 y220", "Cách nhận diện")
        this.source := panel.AddDropDownList("x30 y243 w234 Choose1", ["Ảnh PNG", "OCR khớp biểu thức", "Điểm ảnh RGB"])
        this.source.OnEvent("Change", (*) => this.UpdateSource())
        this.wait := panel.AddCheckbox("x278 y246", "Chỉ chờ")
        panel.AddText("x30 y282", "Tên ảnh trong Resources")
        this.file := WolvesvilleEdit(panel, "x30 y305 w357", "Ví dụ abc.png • bỏ trống để tự đặt tên")
        panel.AddText("x30 y344", "Vùng nhận diện")
        this.region := WolvesvilleEdit(panel, "x30 y367 w357", "Tên vùng • bắt buộc cho OCR")
        panel.AddText("x30 y406", "Biểu thức OCR")
        this.pattern := WolvesvilleEdit(panel, "x30 y429 w357", "Ví dụ i)^Join room$")
        panel.AddText("x421 y96", "Chọn nhanh ảnh PNG")
        this.imagePicker := panel.AddListBox("x421 y120 w388 h150", [])
        this.imagePicker.OnEvent("Change", (control, *) => control.Value ? this.file.Value := control.Text : "")
        panel.AddText("x421 y286", "Chọn nhanh vùng")
        this.regionPicker := panel.AddListBox("x421 y309 w388 h150", [])
        this.regionPicker.OnEvent("Change", (control, *) => control.Value ? this.region.Value := control.Text : "")
        WolvesvilleLine(panel, 30, 476, 779)
        panel.AddButton("x30 y492 w115", "Lưu bước").OnEvent("Click", (*) => this.Commit(this.editIndex))
        panel.AddButton("x156 y492 w115", "Quay lại").OnEvent("Click", (*) => this.Close())
        this.status := panel.AddText("x30 y535 w779 r2", "")
        panel.Show(false)
    }

    RefreshPickers() {
        if !this.editor
            return
        WolvesvilleFill(this.imagePicker, this.macro.ResourceFiles(true))
        WolvesvilleFill(this.regionPicker, this.macro.rules.RegionNames())
    }

    UpdateSource() {
        usesImage := this.source.Value = 1
        this.file.Enabled := usesImage
        this.imagePicker.Enabled := usesImage
        this.pattern.Enabled := !usesImage
    }

    Close() {
        if this.editor {
            this.editPane.Show(false)
            this.macro.settings.Show()
            this.editor := 0
        }
    }

    Commit(index) {
        try {
            label := Trim(this.label.Value)
            stage := this.stage.Value
            source := this.source.Value
            file := StrLower(Trim(this.file.Value))
            region := StrLower(Trim(this.region.Value))
            pattern := Trim(this.pattern.Value)
            wait := stage > 3 || this.wait.Value
            if !label
                throw Error("Nhập tên bước.")
            if region && !this.macro.rules.regions.Has(region)
                throw Error("Hãy vẽ vùng " region " trong Vùng và ảnh.")
            if source = 1 {
                if !file
                    file := this.macro.NextResourceName("setup")
                if !RegExMatch(file, "^[a-z0-9_-]+(?:\.png)?$")
                    throw Error("Nhập tên PNG gồm chữ, số, dấu - hoặc _.")
                if !RegExMatch(file, "\.png$")
                    file .= ".png"
            } else {
                if !region || !pattern
                    throw Error("Bước OCR cần vùng và biểu thức.")
                if source = 3
                    this.macro.rules.actions.tx.ParsePixel(pattern, &x, &y, &color, &tolerance)
                else
                    RegExMatch("", pattern)
            }
            if stage = 2 && wait
                throw Error("Bước Bắt đầu trận cần một thao tác bấm.")
            group := this.groupPick.Value > 1 ? this.groupPick.Text : ""
            step := {label: label, stage: stage, source: source, group: group,
                wait: wait, file: file, region: region, pattern: pattern}
            if index && this.steps[index].HasOwnProp("clickRegion")
                step.clickRegion := this.steps[index].clickRegion
            updated := this.steps.Clone()
            if index
                updated[index] := step
            else
                updated.Push(step)
            this.Save(updated)
            this.Close()
            this.Refresh()
            this.macro.UpdateSampleStatus("Đã lưu bước " label ".")
        } catch as err {
            this.status.Text := err.Message
        }
    }

    Delete(*) {
        index := this.macro.sample.Value
        if !index
            return
        updated := this.steps.Clone()
        updated.RemoveAt(index)
        try {
            this.Save(updated)
            this.Refresh()
        } catch as err {
            this.macro.UpdateSampleStatus(err.Message)
        }
    }

    Move(direction) {
        index := this.macro.sample.Value
        this.MoveTo(index, index + direction)
    }

    MoveTo(index, other) {
        if index < 1 || index > this.steps.Length || other < 1 || other > this.steps.Length || index = other
            return
        updated := this.steps.Clone()
        updated.InsertAt(other, updated.RemoveAt(index))
        try {
            this.Save(updated)
            this.Refresh(other)
            return true
        } catch as err {
            this.macro.UpdateSampleStatus(err.Message)
        }
    }

    Prepare() {
        groups := [[], [], [], [], []]
        this.templates := Map()
        for index, step in this.steps {
            if !this.macro.rules.actions.IsEnabled(step.group)
                continue
            if step.region && !this.macro.rules.regions.Has(step.region) {
                if step.stage > 3
                    continue
                throw Error("Bước " step.label " thiếu vùng " step.region ". Dùng Cài đặt nhanh để khoanh vùng.")
            }
            if step.source = 1 {
                samples := this.macro.LoadSamples(step.file)
                if !samples.Length {
                    if step.stage > 3
                        continue
                    throw Error("Bước " step.label " thiếu " step.file ". Dùng Cài đặt nhanh để chụp mẫu.")
                }
                this.templates[index] := samples
            }
            groups[step.stage].Push(index)
        }
        if groups[2].Length != 1 || !groups[3].Length
            throw Error("Set up cần đúng một bước Bắt đầu trận và ít nhất một bước Sau trận đang bật.")
        if groups[4].Length > 1 || groups[5].Length > 1
            throw Error("Chỉ bật tối đa một xác nhận về phòng và một dấu hiệu màn chính.")
        this.start := groups[2][1]
        this.entry := groups[1].Length ? groups[1][1] : this.start
        this.after := groups[3][1]
        this.confirm := groups[4].Length ? groups[4][1] : this.start
        this.home := groups[5].Length ? groups[5][1] : 0
        this.next := Map()
        route := groups[1].Clone()
        route.Push(this.start)
        for index in groups[3]
            route.Push(index)
        for position, index in route
            if position < route.Length
                this.next[index] := route[position + 1]
    }

    Find(index, hwnd, area, client, cache) {
        step := this.steps[index]
        if step.region {
            area := this.macro.rules.ScreenArea(step.region, client)
            if !area
                return 0
        }
        if step.source = 1
            return this.macro.Find(hwnd, area, this.templates[index])
        if step.source = 3 {
            match := this.macro.rules.actions.tx.Matches({source:3, region:step.region, value:step.pattern}, hwnd, client, cache)
            return match ? {x:client.x + match.x, y:client.y + match.y, w:1, h:1} : 0
        }
        for line in this.macro.rules.ReadText(step.region, hwnd, client, cache).lines
            if RegExMatch(line, step.pattern)
                return area
        return 0
    }
}

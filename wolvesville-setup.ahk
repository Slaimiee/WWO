class WolvesvilleSetup {
    __New(macro) {
        this.macro := macro
        this.path := A_ScriptDir "\Wolvesville-setup.ini"
        this.editor := 0
        this.stages := ["Vào phòng", "Bắt đầu trận", "Sau trận", "Xác nhận về phòng", "Dấu hiệu màn chính", "Bước nhóm"]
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
                stage: Max(1, Min(6, Integer(IniRead(this.path, section, "Stage", "1")))),
                source: Max(1, Min(3, Integer(IniRead(this.path, section, "Source", "1")))),
                group: IniRead(this.path, section, "Group",
                    IniRead(this.path, section, "Enabled", "1") = "0" ? "Bước tạm tắt" : ""),
                wait: Integer(IniRead(this.path, section, "Wait", "0")),
                region: IniRead(this.path, section, "Region", ""),
                pattern: IniRead(this.path, section, "Pattern", ""), receive: IniRead(this.path, section, "Receive", "")})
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
            for index, step in steps {
                for key in ["Label", "File", "Stage", "Source", "Group", "Wait", "Region", "Pattern"]
                    IniWrite(step.%StrLower(key)%, temp, "Step" index, key)
                IniWrite(this.ReceiveName(step), temp, "Step" index, "Receive")
            }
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

    Edit(index, copy := 0) {
        if this.editor || this.macro.IsBusy()
            return
        if !this.HasOwnProp("editPane")
            this.BuildEditor(this.macro.manager.gui)
        if !index
            this.Deselect()
        step := copy ? copy : index ? this.steps[index] : {label: "", file: "", stage: 1,
            group: "", wait: 0, source: 1, region: "", pattern: ""}
        this.editor := true
        this.editIndex := index
        this.editCopy := copy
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
        this.receive.Text := this.ReceiveName(step)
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
        this.receive := panel.AddComboBox("x289 y492 w288", [])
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
            wait := stage = 4 || stage = 5 || this.wait.Value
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
            if stage = 6 && !group
                throw Error("Chọn nhóm cho bước này.")
            receive := Trim(this.receive.Text)
            if receive && !this.macro.rules.actions.tx.Has(receive)
                throw Error("Chọn một Transmit đã tạo cho bước này.")
            step := {label: label, stage: stage, source: source, group: group,
                wait: wait, file: file, region: region, pattern: pattern, receive: receive}
            original := index ? this.steps[index] : this.editCopy
            if original && original.HasOwnProp("clickRegion")
                step.clickRegion := original.clickRegion
            if this.editCopy && stage != 1 && stage != 3 && stage != 6 {
                for existing in this.steps
                    if existing.stage = stage
                        throw Error("Giai đoạn này chỉ có một bước. Chọn giai đoạn khác để lưu bản sao.")
            }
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

    CopyStep(index) {
        if index < 1 || index > this.steps.Length
            throw Error("Chọn một bước để sao chép.")
        this.copiedStep := this.steps[index].Clone()
        this.macro.sample.Choose(index)
        this.macro.UpdateSampleStatus("Đã sao chép bước. Nhấn Ctrl+V để tạo bản sao.")
    }

    PasteStep(index) {
        if !this.HasOwnProp("copiedStep")
            throw Error("Chọn một bước rồi nhấn Ctrl+C trước.")
        if this.steps.Length >= 100
            throw Error("Đã đạt giới hạn 100 bước Set up.")
        step := this.copiedStep.Clone()
        names := Map()
        names.CaseSense := "Off"
        for existing in this.steps
            names[existing.label] := true
        suffix := " - Bản sao"
        step.label := SubStr(step.label, 1, 120 - StrLen(suffix)) suffix
        number := 1
        while names.Has(step.label) {
            number += 1
            suffix := " - Bản sao " number
            step.label := SubStr(this.copiedStep.label, 1, 120 - StrLen(suffix)) suffix
        }
        if step.stage != 1 && step.stage != 3 && step.stage != 6 {
            this.Close()
            this.Edit(0, step)
            this.status.Text := "Chọn giai đoạn theo ý bạn rồi bấm Lưu bước. Bắt đầu trận, Xác nhận về phòng và Dấu hiệu màn chính chỉ có một bước mỗi loại."
            return "step"
        }
        insertAt := this.steps.Length + 1
        if index > 0 && index <= this.steps.Length && this.steps[index].stage = step.stage
            insertAt := index + 1
        else
            for position, existing in this.steps
                if existing.stage = step.stage
                    insertAt := position + 1
        updated := this.steps.Clone()
        updated.InsertAt(insertAt, step)
        this.Save(updated)
        this.Refresh(insertAt)
        this.macro.UpdateSampleStatus("Đã tạo bước “" step.label "”.")
        return "setup"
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
        this.groupSteps := []
        this.completedSteps := Map()
        this.templates := Map()
        for index, step in this.steps {
            if !this.macro.rules.actions.IsEnabled(step.group) || (step.stage = 6 && !step.group)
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
            if step.stage = 6
                this.groupSteps.Push(index)
            else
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
        this.beforeMatch := groups[1].Clone()
        this.beforeMatch.Push(this.start)
        this.afterMatch := groups[3]
        this.next := Map()
        route := groups[1].Clone()
        route.Push(this.start)
        for index in groups[3]
            route.Push(index)
        for position, index in route
            if position < route.Length
                this.next[index] := route[position + 1]
    }

    Find(index, hwnd, area, client, cache, samples := unset) {
        this.ScanStep(index, "scanning")
        try found := this.MatchStep(index, hwnd, area, client, cache, samples?)
        catch as err {
            if !this.macro.scanning
                throw err
            this.macro.ScanCheckpoint()
            this.ScanStep(index, "error", err.Message)
            return 0
        }
        this.ScanStep(index, found ? "matched" : "miss")
        return found
    }

    MatchStep(index, hwnd, area, client, cache, samples := unset) {
        step := this.steps[index]
        if step.region {
            area := this.macro.rules.ScreenArea(step.region, client)
            if !area
                return 0
        }
        if step.source = 1 {
            ; A recorded result button can be a few pixels larger than its saved scan box.
            if step.stage = 3 && step.region {
                marginX := Ceil(10 * area.sx), marginY := Ceil(10 * area.sy)
                bounds := this.macro.background ? client : this.macro.VisibleClient(hwnd)
                if !bounds
                    return 0
                left := Max(bounds.x, area.x - marginX), top := Max(bounds.y, area.y - marginY)
                right := Min(bounds.x + bounds.w, area.x + area.w + marginX)
                bottom := Min(bounds.y + bounds.h, area.y + area.h + marginY)
                area := {x: left, y: top, w: right - left, h: bottom - top, sx: area.sx, sy: area.sy}
                ; Result buttons scale with the client. Keep the priority scan bounded.
                area.calibrated := true
            }
            if area.w <= 0 || area.h <= 0
                return 0
            variants := IsSet(samples) ? samples : this.templates[index]
            if found := this.macro.Find(hwnd, area, variants, cache)
                return found
            return step.region ? this.macro.FindResizedButton(hwnd, area, variants, cache) : 0
        }
        if step.source = 3 {
            match := this.macro.rules.actions.tx.Matches({source:3, region:step.region, value:step.pattern}, hwnd, client, cache)
            return match ? {x:client.x + match.x, y:client.y + match.y, w:1, h:1} : 0
        }
        for line in this.macro.rules.ReadText(step.region, hwnd, client, cache).lines
            if RegExMatch(line, step.pattern)
                return area
        return 0
    }

    ReceiveName(step) => step.HasOwnProp("receive") ? step.receive : ""

    ScanStep(index, state, detail := "") {
        step := this.steps[index]
        this.macro.ScanProgress(step.stage = 6 ? "groupStep" : "flow", index, step.label, state,
            detail ? detail : this.StepRecognition(step), step.group)
    }

    StepRecognition(step) {
        source := ["Ảnh", "OCR", "Điểm ảnh"][step.source]
        region := step.region ? step.region : "toàn cửa sổ"
        return source " · " region " · " (step.source = 1 ? step.file : step.pattern)
    }

    IsReady(step) {
        actions := this.macro.rules.actions
        receive := this.ReceiveName(step)
        return actions.IsActive(step.group) && (!receive || actions.live.Has(receive))
    }

    CanScanStep(index) {
        step := this.steps[index]
        if this.IsReady(step)
            return true
        if !this.macro.rules.actions.IsActive(step.group)
            this.ScanStep(index, "waiting", "Nhóm " step.group " chưa bật")
        else
            this.ScanStep(index, "waiting", "Chờ tín hiệu " this.ReceiveName(step))
        return false
    }

    FindReadyStep(current, verify, hwnd, area, client, cache) {
        candidates := this.Candidates(current, verify)
        for postRound in [true, false] {
            for gated in [true, false] {
                for index in candidates {
                    step := this.steps[index]
                    if (step.stage = 3) != postRound || !!this.ReceiveName(step) != gated || !this.CanScanStep(index)
                        continue
                    if found := this.Find(index, hwnd, area, client, cache)
                        return {index: index, area: found}
                }
            }
        }
        return 0
    }

    Candidates(current, verify) {
        if verify
            return current = this.start ? [current] : [current, this.start]
        result := []
        ; A visible result screen takes precedence over menu labels when attaching mid-flow.
        for index in this.afterMatch
            if !this.completedSteps.Has(index)
                result.Push(index)
        if this.steps[current].stage != 3
            for index in this.beforeMatch
                if !this.completedSteps.Has(index)
                    result.Push(index)
        return result
    }

    FindGroupStep(hwnd, area, client, cache) {
        for index in this.groupSteps
            if !this.completedSteps.Has(index) && this.CanScanStep(index)
                && (found := this.Find(index, hwnd, area, client, cache))
                return {index: index, area: found}
        return 0
    }

    ScanSignals(current, verify) {
        actions := this.macro.rules.actions
        scope := Map()
        scope.CaseSense := "Off"
        candidates := this.Candidates(current, verify)
        recoveryRegions := Map()
        recoveryRegions.CaseSense := "Off"
        for index in this.RecoveryCandidates(current, verify) {
            candidates.Push(index)
            if this.steps[index].region
                recoveryRegions[this.steps[index].region] := true
        }
        for item in actions.tx.items
            if recoveryRegions.Has(item.region)
                scope[item.name] := true
        for index in candidates {
            step := this.steps[index]
            if !actions.CanActivate(step.group)
                continue
            if receive := this.ReceiveName(step)
                scope[receive] := true
            this.AddGroupReceives(scope, step.group)
        }
        Loop actions.tx.items.Length + 1 {
            count := scope.Count
            for item in actions.tx.items
                if scope.Has(item.name) && actions.CanActivate(item.owner) {
                    this.AddGroupReceives(scope, item.owner)
                    if item.mode = 2 && item.stop
                        scope[item.stop] := true
                }
            if count = scope.Count
                break
        }
        return scope
    }

    RecoveryCandidates(current, verify) {
        if verify || this.steps[current].stage = 3
            return this.beforeMatch
        result := []
        for index in this.beforeMatch
            if index < current && this.completedSteps.Has(index)
                result.Push(index)
        return result
    }

    FindRecoveryStep(current, verify, hwnd, area, client, cache) {
        candidates := this.RecoveryCandidates(current, verify)
        ; Start OCR for several independent regions before waiting for their results.
        lane := 1
        for index in candidates {
            step := this.steps[index]
            if step.source = 2 && this.IsReady(step) {
                try {
                    if this.macro.rules.PrimeText(step.region, hwnd, client, cache, lane)
                        lane += 1
                }
                if lane > 4
                    break
            }
        }
        ; A lobby start button is a stronger match than an earlier menu label.
        Loop candidates.Length {
            index := candidates[candidates.Length - A_Index + 1]
            if this.CanScanStep(index) && (found := this.Find(index, hwnd, area, client, cache))
                return {index: index, area: found}
        }
        return 0
    }

    IsReturning(current) {
        if this.steps[current].stage = 3
            for index in this.afterMatch
                if this.completedSteps.Has(index)
                    return true
        return false
    }

    MatchSignals() {
        actions := this.macro.rules.actions
        scope := Map()
        scope.CaseSense := "Off"
        roomRegions := Map()
        roomRegions.CaseSense := "Off"
        required := Map()
        required.CaseSense := "Off"
        for steps in [this.beforeMatch, this.afterMatch]
            for index in steps
                if this.steps[index].region
                    roomRegions[this.steps[index].region] := true
        for group in actions.groups
            if actions.CanActivate(group.name) && (!group.HasOwnProp("roomStage") || !group.roomStage)
                this.AddGroupReceives(required, group.name)
        for rule in actions.rules.rules
            if rule.enabled
                for condition in rule.conditions
                    if !condition.HasOwnProp("enabled") || condition.enabled {
                        if condition.gate
                            required[condition.gate] := true
                        if condition.kind = 7
                            required[condition.value] := true
                    }
        for steps in [this.groupSteps, this.afterMatch]
            for index in steps {
                step := this.steps[index]
                if receive := this.ReceiveName(step)
                    required[receive] := true
                this.AddGroupReceives(required, step.group)
            }
        for item in actions.tx.items
            if !roomRegions.Has(item.region) || required.Has(item.name)
                scope[item.name] := true
        Loop actions.tx.items.Length + 1 {
            count := scope.Count
            for item in actions.tx.items
                if scope.Has(item.name) {
                    this.AddGroupReceives(scope, item.owner)
                    if item.mode = 2 && item.stop
                        scope[item.stop] := true
                }
            if count = scope.Count
                break
        }
        return scope
    }

    AddGroupReceives(scope, name) {
        actions := this.macro.rules.actions
        Loop actions.groups.Length {
            if !(index := actions.Find(name))
                break
            group := actions.groups[index]
            if group.receiveMode <= 2
                for signal in group.receives
                    scope[signal] := true
            name := group.parent
        }
    }

    ClickMatch(step, hwnd, client, found) {
        if !this.macro.background && !this.macro.OwnsArea(hwnd, found.x, found.y, found.w, found.h)
            return false
        target := step.HasOwnProp("clickRegion") ? this.macro.rules.ScreenArea(step.clickRegion, client) : found
        return target && this.macro.ClickTarget(hwnd, target.x + target.w // 2, target.y + target.h // 2)
    }
}

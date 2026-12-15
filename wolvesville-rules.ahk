class WolvesvilleRules {
    __New(macro) {
        this.macro := macro
        this.path := A_ScriptDir "\Wolvesville.ini"
        this.regions := Map()
        this.regions.CaseSense := "Off"
        this.rules := []
        this.images := Map()
        this.panel := 0
        this.editor := 0
        this.conditionPanel := 0
        this.ocr := 0
        this.types := ["Ảnh", "Ảnh ban ngày", "OCR khớp biểu thức", "Chat M/số", "Đồng hồ > 5 giây",
            "Timer chung", "Tín hiệu đang đúng", "Phiếu cao nhất", "Danh sách ô có ảnh", "Điểm ảnh RGB", "Mẫu FindText v2"]
        this.modes := ["AND", "OR", "XOR", "OR · Ưu tiên phiếu cao nhất"]
        this.actionTypes := ["Bấm ô", "Phát tín hiệu", "Gửi số ô vào chat", "Chạy khối"]
        this.actions := WolvesvilleActions(this)
        this.programs := WolvesvillePrograms(this)
        this.Load()
        if !this.actions.hasConfig {
            names := Map()
            names.CaseSense := "Off"
            for rule in this.rules
                names[rule.name] := true
            for rule in this.DefaultRules()
                if !names.Has(rule.name)
                    this.rules.Push(rule)
        }
    }

    Open(*) {
        this.macro.ShowTab(5)
    }

    Build(window) {
        panel := this.panel := WolvesvillePane(window)
        panel.AddText("x30 y55 w779", "Luật theo thứ tự ưu tiên")
        this.ruleList := panel.AddListView("x30 y82 w779 h352 -Multi", ["Luật", "Nhóm", "Bật", "Hành động", "Logic"])
        for column, width in [255, 139, 60, 203, 96]
            this.ruleList.ModifyCol(column, width)
        panel.AddButton("x30 y448 w122", "+ Thêm luật").OnEvent("Click", (*) => this.EditRule(0))
        panel.AddButton("x+8 yp w108", "Sửa luật").OnEvent("Click", (*) => this.EditRule(this.ruleList.GetNext()))
        panel.AddButton("x+8 yp w108", "Xóa luật").OnEvent("Click", ObjBindMethod(this, "DeleteRule"))
        panel.AddButton("x+8 yp w83", "Lên").OnEvent("Click", (*) => this.MoveRule(-1))
        panel.AddButton("x+8 yp w83", "Xuống").OnEvent("Click", (*) => this.MoveRule(1))
        WolvesvilleLine(panel, 30, 494, 779)
        this.status := panel.AddText("x30 y523 w779 r3", "Chọn nhóm, đặt điều kiện rồi chọn hành động của luật. Một luật có thể nhận Transmit.")
        this.Refresh()
    }

    Close() {
        this.CloseEditor()
    }

    Refresh() {
        this.ruleList.Delete()
        for rule in this.rules
            this.ruleList.Add("", rule.name, rule.group, rule.enabled ? "Có" : "–", this.actionTypes[rule.action], this.modes[rule.mode])
    }

    RegionNames() {
        names := []
        for name in this.regions
            names.Push(name)
        return names
    }

    SaveRegion(name, capture, left, top, width, height) {
        previous := this.regions.Get(name, 0)
        this.regions[name] := {x: left + capture.area.x - capture.client.x,
            y: top + capture.area.y - capture.client.y, w: width, h: height,
            clientW: capture.client.w, clientH: capture.client.h}
        try this.Save()
        catch as err {
            if previous
                this.regions[name] := previous
            else
                this.regions.Delete(name)
            throw err
        }
        return "Đã lưu vùng " name " vào Wolvesville.ini."
    }

    EditRule(index) {
        if this.editor || this.macro.IsBusy()
            return
        if !this.actions.groups.Length {
            this.status.Text := "Tạo một nhóm trước khi thêm luật."
            return
        }
        if !this.HasOwnProp("rulePane")
            this.BuildRuleEditor(this.macro.manager.gui)
        rule := index ? this.rules[index] : {name: "", mode: 1, target: "auto", after: "",
            once: 0, skill: 0, opening: 0, exclude: 0, group: "In-match", action: 1, enabled: 1, conditions: []}
        this.draft := rule.conditions.Clone()
        this.editor := true
        this.ruleIndex := index
        this.ruleTitle.Text := index ? "Sửa luật" : "Thêm luật"
        this.ruleName.Value := rule.name
        this.mode.Choose(rule.mode)
        WolvesvilleFill(this.group, this.actions.Names())
        this.group.Choose(Max(1, this.actions.Find(rule.group)))
        this.action.Choose(rule.action)
        this.ruleEnabled.Value := rule.enabled
        this.target.Value := rule.target
        this.outputSignal.Value := rule.HasOwnProp("outputSignal") ? rule.outputSignal : ""
        this.after.Value := rule.after
        this.once.Value := rule.once
        this.skill.Value := rule.skill
        this.opening.Value := rule.opening
        this.exclude.Value := rule.exclude
        this.editorStatus.Text := ""
        this.RefreshConditions()
        this.ShowPane(this.rulePane)
    }

    BuildRuleEditor(window) {
        editor := this.rulePane := WolvesvillePane(window)
        this.ruleTitle := editor.AddText("x30 y55 w779", "Thêm luật")
        WolvesvilleLine(editor, 30, 80, 779)
        editor.AddText("x30 y97", "Tên luật")
        this.ruleName := WolvesvilleEdit(editor, "x30 y120 w346", "Ví dụ Ưu tiên vote theo chat")
        editor.AddText("x30 y158", "Nhóm")
        editor.AddText("x211 y158", "Hành động")
        this.group := editor.AddDropDownList("x30 y181 w165", [])
        this.action := editor.AddDropDownList("x211 y181 w165 Choose1", this.actionTypes)
        editor.AddText("x30 y219", "Ô bấm hoặc vùng chat")
        this.target := WolvesvilleEdit(editor, "x30 y242 w346", "Ví dụ auto, slot7 hoặc chatbox")
        this.outputSignal := WolvesvilleEdit(editor, "x407 y440 w300", "Để trống để phát theo tên luật")
        editor.AddText("x30 y281", "Chạy sau luật khác")
        this.after := WolvesvilleEdit(editor, "x30 y304 w346", "Tên luật trước đó • tùy chọn")
        this.ruleEnabled := editor.AddCheckbox("x30 y347", "Bật luật")
        this.once := editor.AddCheckbox("x148 y347", "Một lần mỗi trận")
        this.skill := editor.AddCheckbox("x30 y379", "Ưu tiên kỹ năng ban ngày (Voting > 5 giây)")
        this.opening := editor.AddCheckbox("x30 y411", "Chỉ trong 10 giây đầu")
        this.exclude := editor.AddCheckbox("x30 y442", "Bỏ qua ô mà luật trước đã bấm")
        editor.AddText("x407 y97", "Điều kiện")
        this.mode := editor.AddDropDownList("x711 y92 w98 Choose1", this.modes)
        this.conditionsList := editor.AddListView("x407 y120 w402 h254 -Multi", ["Điều kiện", "Vùng", "Giá trị"])
        for column, width in [128, 82, 161]
            this.conditionsList.ModifyCol(column, width)
        editor.AddButton("x407 y386 w126", "+ Điều kiện").OnEvent("Click", (*) => this.EditCondition(0))
        editor.AddButton("x541 y386 w123", "Sửa").OnEvent("Click", (*) => this.conditionsList.GetNext() ? this.EditCondition(this.conditionsList.GetNext()) : "")
        editor.AddButton("x672 y386 w137", "Xóa").OnEvent("Click", (*) => this.DeleteCondition())
        editor.AddText("x407 y428 w402 r2", "AND cần tất cả, OR cần ít nhất một, XOR cần đúng một.")
        WolvesvilleLine(editor, 30, 478, 779)
        editor.AddButton("x30 y493 w116", "Lưu luật").OnEvent("Click", (*) => this.CommitRule(this.ruleIndex))
        editor.AddButton("x157 y493 w116", "Quay lại").OnEvent("Click", (*) => this.CloseEditor())
        this.editorStatus := editor.AddText("x30 y535 w779 r2", "")
        editor.Show(false)
    }

    ShowPane(pane) {
        for name in ["panel", "rulePane", "conditionPane"]
            if this.HasOwnProp(name) {
                view := this.%name%
                view.Show(view = pane)
            }
    }

    CloseEditor() {
        if this.editor {
            this.conditionPanel := 0
            this.editor := 0
            this.ShowPane(this.panel)
        }
    }

    RefreshConditions() {
        this.conditionsList.Delete()
        for condition in this.draft
            this.conditionsList.Add("", (condition.enabled ? "" : "[Tắt] ") (this.IsNegated(condition) ? "NOT · " : "") this.types[condition.kind], condition.region,
                condition.value (condition.gate ? " | Khi: " condition.gate : ""))
    }

    EditCondition(index) {
        if this.conditionPanel
            return
        if !this.HasOwnProp("conditionPane")
            this.BuildConditionEditor(this.macro.manager.gui)
        condition := index ? this.draft[index] : {kind: 1, region: "", value: "", enabled: 1, gate: ""}
        this.conditionPanel := true
        this.conditionIndex := index
        this.kind.Choose(condition.kind)
        this.conditionRegion.Value := condition.region
        this.conditionValue.Value := condition.value
        this.conditionGate.Value := condition.gate
        this.conditionEnabled.Value := condition.enabled
        this.conditionNot.Value := this.IsNegated(condition) ? 1 : 0
        this.ShowPane(this.conditionPane)
        this.ConditionHint()
    }

    BuildConditionEditor(window) {
        panel := this.conditionPane := WolvesvillePane(window)
        panel.AddText("x30 y55 w779", "Điều kiện của luật")
        WolvesvilleLine(panel, 30, 80, 779)
        panel.AddText("x30 y98", "Kiểu điều kiện")
        this.kind := panel.AddDropDownList("x30 y120 w362 Choose1", this.types)
        panel.AddText("x30 y160", "Tên vùng")
        this.conditionRegion := WolvesvilleEdit(panel, "x30 y182 w362", "Ví dụ icon* hoặc chat")
        panel.AddText("x30 y222", "Giá trị cần khớp")
        this.conditionValue := WolvesvilleEdit(panel, "x30 y244 w362", "Ví dụ abc.png trong Resources")
        panel.AddText("x30 y284", "Chỉ xét khi tín hiệu đang đúng")
        this.conditionGate := WolvesvilleEdit(panel, "x30 y306 w362", "Tên tín hiệu • tùy chọn")
        this.conditionEnabled := panel.AddCheckbox("x30 y349 Checked", "Bật điều kiện")
        this.conditionNot := panel.AddCheckbox("x220 y349", "NOT · Không thấy ảnh")
        this.hint := panel.AddText("x30 y383 w362 r5", "")
        this.pickerTitle := panel.AddText("x421 y98 w388", "Chọn nhanh ảnh PNG")
        this.valuePicker := panel.AddListBox("x421 y120 w388 h140", [])
        this.valuePicker.OnEvent("Change", (control, *) => control.Value ? this.conditionValue.Value := control.Text : "")
        panel.AddText("x421 y272", "Chọn nhanh vùng hoặc nhóm vùng")
        this.regionPicker := panel.AddListBox("x421 y295 w388 h90", [])
        this.regionPicker.OnEvent("Change", (control, *) => control.Value ? this.conditionRegion.Value := control.Text : "")
        panel.AddText("x421 y395", "Chọn nhanh tín hiệu")
        this.gatePicker := panel.AddDropDownList("x421 y417 w388", [])
        this.gatePicker.OnEvent("Change", (control, *) => control.Value ? this.conditionGate.Value := control.Text : "")
        WolvesvilleLine(panel, 30, 478, 779)
        this.kind.OnEvent("Change", (*) => this.ConditionHint())
        panel.AddButton("x30 y493 w135", "Lưu điều kiện").OnEvent("Click", (*) => this.CommitCondition(this.conditionIndex))
        panel.AddButton("x177 y493 w116", "Quay lại").OnEvent("Click", (*) => this.CloseCondition())
        panel.Show(false)
    }

    RefreshPickers() {
        if !this.conditionPanel
            return
        kind := this.kind.Value
        names := this.RegionNames()
        patterns := Map()
        for name in names.Clone() {
            if RegExMatch(name, "^(.*?)(?:[1-9]|1[0-6])$", &match) && match[1]
                patterns[match[1] "*"] := true
        }
        if kind = 1 || kind = 3 || kind >= 8
            for name in patterns
                names.Push(name)
        WolvesvilleFill(this.regionPicker, names)
        signals := this.SignalNames()
        WolvesvilleFill(this.gatePicker, signals)
        choices := this.IsImageCondition(kind) ? this.macro.ResourceFiles(true)
            : (kind = 6 ? ["Night", "Discussion", "Voting", "Voting > 5"] : (kind = 7 ? signals : []))
        this.pickerTitle.Text := this.IsImageCondition(kind) ? "Chọn nhanh ảnh PNG"
            : (kind = 6 ? "Chọn nhanh pha" : (kind = 7 ? "Chọn nhanh tín hiệu" : "Giá trị nhập trực tiếp"))
        WolvesvilleFill(this.valuePicker, choices)
        this.valuePicker.Enabled := !!choices.Length
        this.regionPicker.Enabled := kind != 6 && kind != 7
    }

    ConditionHint() {
        hints := ["Ví dụ vùng icon* và wolf.png. Dấu * quét icon1…icon16 và trả về số ô.",
            "Chọn một vùng cố định và PNG chỉ xuất hiện khi bỏ phiếu ban ngày.",
            "Ví dụ tag* và i)\bTenCuaBan\b. Trong vùng chat cố định, dùng nhóm (?<slot>...) để lấy số ô từ câu khớp.",
            "Vẽ vùng chat. Nhập đúng nametag người gửi, ví dụ Slaimiee. M chọn số trước tên, số sau dấu : chọn chính số đó.",
            "Vẽ riêng vùng hiện giây đếm ngược. Bỏ trống ô giá trị.",
            "Dùng pha và thời gian OCR chung. Bỏ trống vùng. Nhập Discussion, Night hoặc Voting > 5.",
            "Bỏ trống vùng. Nhập tên luật Phát tín hiệu. Nếu tín hiệu mang số ô, đích auto nhận số đó.",
            "Vẽ vùng handvote theo số ô. Nhập hand-icon để tìm tay xám và dừng khi thấy tay hồng. hand vẫn đọc số phiếu.",
            "Ví dụ icon* và wolf.png. Trả về toàn bộ số ô có ảnh, có thể dùng để gửi vào chat.",
            "Nhập x,y,#RRGGBB,dung sai. Ví dụ 12,8,#FFAA00,10.",
            "Dán mẫu FindText v2 và chọn vùng nhận diện."]
        this.hint.Text := hints[this.kind.Value]
        hint := this.IsImageCondition(this.kind.Value) ? "Ví dụ abc.png • bỏ trống để tự đặt tên" : hints[this.kind.Value]
        this.RefreshPickers()
    }

    CommitCondition(index) {
        kind := this.kind.Value
        region := StrLower(Trim(this.conditionRegion.Value))
        value := Trim(this.conditionValue.Value)
        gate := Trim(this.conditionGate.Value)
        try {
            if gate && !this.IsSignal(gate)
                throw Error("Tín hiệu bật điều kiện phải là tên một luật Phát tín hiệu.")
            wildcard := SubStr(region, -1) = "*"
            if kind = 6 {
                this.actions.ParsePhaseTest(value)
            } else if kind = 7 {
                if !this.IsSignal(value)
                    throw Error("Nhập tên một luật Phát tín hiệu đã tạo.")
            } else if wildcard && (kind = 1 || kind = 3 || kind >= 8) {
                if !RegExMatch(region, "^[a-z][a-z0-9_-]{0,39}\*$")
                    throw Error("Nhập nhóm vùng như icon* hoặc tag*.")
            } else if !RegExMatch(region, "^[a-z][a-z0-9_-]{0,39}$") {
                throw Error("Nhập tên vùng sẽ dùng, ví dụ phase.")
            }
            if this.IsImageCondition(kind) {
                if !value
                    value := this.macro.NextResourceName("condition")
                if !RegExMatch(value, "i)^[a-z0-9_-]+(?:\.png)?$")
                    throw Error("Hãy nhập tên ảnh PNG trong Resources.")
                if !RegExMatch(value, "i)\.png$")
                    value .= ".png"
            } else if kind = 3 {
                if !value
                    throw Error("Hãy nhập biểu thức OCR cần khớp.")
                RegExMatch("", value)
            } else if kind = 4 && !value {
                throw Error("Hãy nhập tên người gửi được phép ra tín hiệu.")
            } else if kind = 10
                this.actions.tx.ParsePixel(value, &x, &y, &color, &tolerance)
            else if kind = 11 && !value
                throw Error("Dán mẫu nhận diện FindText v2.")
            if (kind = 8 || kind = 9) && !wildcard
                throw Error("Cần vùng có dấu *, ví dụ vote* hoặc icon*.")
            condition := {kind: kind, region: region, value: value, enabled: this.conditionEnabled.Value, gate: gate}
            if kind = 1 && this.conditionNot.Value
                condition.negated := 1
            if index
                this.draft[index] := condition
            else
                this.draft.Push(condition)
            this.CloseCondition()
            this.RefreshConditions()
        } catch as err {
            this.hint.Text := err.Message
        }
    }

    CloseCondition() {
        if this.conditionPanel {
            this.conditionPanel := 0
            this.ShowPane(this.rulePane)
        }
    }

    DeleteCondition() {
        if row := this.conditionsList.GetNext() {
            this.draft.RemoveAt(row)
            this.RefreshConditions()
        }
    }

    CommitRule(index) {
        name := Trim(this.ruleName.Value)
        target := StrLower(Trim(this.target.Value))
        after := Trim(this.after.Value)
        action := this.action.Value
        group := this.group.Text
        output := action = 2 ? Trim(this.outputSignal.Value) : ""
        signal := output ? output : name
        try {
            if !name || !this.draft.Length
                throw Error("Nhập tên luật và thêm ít nhất một điều kiện.")
            if this.actions.tx.Has(name)
                throw Error("Tên này đã dùng cho một Transmit.")
            if action = 2 && (StrLen(signal) > 120 || InStr(signal, "|"))
                throw Error("Tên tín hiệu tối đa 120 ký tự và không chứa dấu |.")
            if action = 2 && this.actions.GroupReceives(group, signal)
                throw Error("Tín hiệu kích hoạt nhóm phải được phát từ một nhóm khác.")
            if action = 1 && target != "auto" && !this.regions.Has(target) && !RegExMatch(target, "^slot(?:[1-9]|1[0-6])$")
                throw Error("Chọn vùng bấm đã vẽ hoặc đích auto.")
            if action = 3 && (!this.regions.Has(target) || RegExMatch(target, "^slot\d+$"))
                throw Error("Vẽ vùng ô nhập chat (ví dụ chatbox) rồi nhập tên vùng đó.")
            if this.skill.Value && action != 1
                throw Error("Kỹ năng ban ngày cần hành động Bấm ô.")
            if this.mode.Value = 4 && (action != 1 || target != "auto")
                throw Error("OR ưu tiên ô cần hành động Bấm ô với đích auto.")
            dependency := false
            for row, existing in this.rules {
                if row = index
                    continue
                if existing.name = name
                    throw Error("Tên luật đã tồn tại.")
                if existing.name = after && (!index || row < index)
                    dependency := true
            }
            if after && !dependency
                throw Error("Chọn tên một luật đứng trước luật này.")
            if this.exclude.Value && !after
                throw Error("Hãy chọn luật trước để biết ô nào cần bỏ qua.")
            if index && this.rules[index].name != name && this.HasDependent(this.rules[index].name)
                throw Error("Gỡ liên kết của luật phụ thuộc trước khi đổi tên.")
            if index && this.rules[index].action = 2 {
                previousSignal := this.RuleSignalName(this.rules[index])
                if (action != 2 || previousSignal != signal) && this.HasDependent(previousSignal)
                    && !this.actions.tx.Has(previousSignal)
                    throw Error("Gỡ liên kết đang dùng tín hiệu cũ trước khi đổi tín hiệu phát.")
            }
            if this.ruleEnabled.Value
                this.ValidateConditions(this.draft, this.skill.Value, target, action)
            this.ImageExclusions(this.draft, this.mode.Value)
            rule := {name: name, mode: this.mode.Value, target: target, after: after,
                once: this.once.Value, skill: this.skill.Value, opening: this.opening.Value,
                exclude: this.exclude.Value, group: group, action: action,
                enabled: this.ruleEnabled.Value, conditions: this.draft}
            if output
                rule.outputSignal := output
            if index && this.rules[index].HasOwnProp("id")
                rule.id := this.rules[index].id
            if index && this.programs.Has(this.rules[index])
                rule.program := this.rules[index].program
            updated := this.rules.Clone()
            if index
                updated[index] := rule
            else
                updated.Push(rule)
            this.Save(updated)
            this.rules := updated
            this.CloseEditor()
            this.Refresh()
        } catch as err {
            this.editorStatus.Text := err.Message
        }
    }

    ValidateConditions(conditions, skill, target, action := 1) {
        hasDay := hasTimer := hasTarget := hasImage := hasClock := false
        for condition in conditions {
            if condition.HasOwnProp("enabled") && !condition.enabled
                continue
            hasDay := hasDay || condition.kind = 2
            hasTimer := hasTimer || condition.kind = 5
            hasImage := hasImage || condition.kind = 1 || condition.kind = 7
            hasClock := hasClock || (condition.kind = 6 && RegExMatch(condition.value, "i)^Voting\s*>\s*5$"))
            hasTarget := hasTarget || condition.kind = 4 || condition.kind = 7 || SubStr(condition.region, -1) = "*"
                || (condition.kind = 3 && InStr(condition.value, "(?<slot>", true))
        }
        if skill && (!hasImage || !((hasDay && hasTimer) || hasClock))
            throw Error("Kỹ năng ban ngày cần ảnh hoặc tín hiệu mục tiêu, và Voting > 5 qua Timer chung hoặc ảnh ban ngày + đồng hồ riêng.")
        if action = 1 && target = "auto" && !hasTarget
            throw Error("Đích auto cần một điều kiện hoặc tín hiệu trả số ô.")
    }

    HasDependent(name) {
        for step in this.macro.steps
            if this.macro.setup.ReceiveName(step) = name
                return true
        for rule in this.rules {
            if rule.after = name
                return true
            for condition in rule.conditions
                if (condition.kind = 7 && condition.value = name) || condition.gate = name
                    return true
        }
        for group in this.actions.groups
            if this.actions.GroupReceives(group.name, name)
                return true
        for item in this.actions.tx.items
            if item.stop = name
                return true
        return false
    }

    IsSignal(name) {
        if this.actions.tx.Has(name) || this.IsRuleSignal(name)
            return true
        for signal in this.ProgramSignalNames()
            if signal = name
                return true
        return false
    }

    IsRuleSignal(name, group := "") {
        for rule in this.rules
            if rule.action = 2 && this.RuleSignalName(rule) = name && (!group || rule.group = group)
                return true
        return false
    }

    RuleSignalName(rule) => rule.HasOwnProp("outputSignal") && rule.outputSignal ? rule.outputSignal : rule.name

    SignalNames() {
        names := Map()
        names.CaseSense := "Off"
        for item in this.actions.tx.items
            names[item.name] := true
        for rule in this.rules
            if rule.action = 2
                names[this.RuleSignalName(rule)] := true
        for signal in this.ProgramSignalNames()
            names[signal] := true
        result := []
        for name in names
            result.Push(name)
        return result
    }

    ProgramSignalNames() {
        names := Map()
        names.CaseSense := "Off"
        for rule in this.rules
            if this.programs.Has(rule)
                for item in rule.program
                    if item.kind = "emit"
                        names[item.a] := true
        result := []
        for name in names
            result.Push(name)
        return result
    }

    IsImageCondition(kind) {
        return kind <= 2 || kind = 9
    }

    IsNegated(condition) => condition.kind = 1 && condition.HasOwnProp("negated") && condition.negated

    ImageExclusions(conditions, mode) {
        filters := Map()
        filters.CaseSense := "Off"
        positives := Map()
        positives.CaseSense := "Off"
        for condition in conditions {
            if !condition.enabled || condition.kind != 1 || SubStr(condition.region, -1) != "*"
                continue
            if !this.IsNegated(condition) {
                if !positives.Has(condition.region)
                    positives[condition.region] := []
                positives[condition.region].Push(condition)
                continue
            }
            if !filters.Has(condition.region)
                filters[condition.region] := []
            filters[condition.region].Push(condition)
        }
        for region in filters
            if mode != 1 || !positives.Has(region)
                throw Error("NOT với " region " cần luật AND và một điều kiện Ảnh thường dùng cùng vùng " region ".")
        if mode = 1 {
            for region, images in positives {
                if images.Length < 2
                    continue
                if !filters.Has(region)
                    filters[region] := []
                for image in images
                    if A_Index > 1
                        filters[region].Push(image)
            }
        }
        return filters
    }

    DeleteRule(*) {
        if !(row := this.ruleList.GetNext())
            return
        rule := this.rules[row]
        if this.HasDependent(rule.name) || (rule.action = 2 && !this.actions.tx.Has(this.RuleSignalName(rule)) && this.HasDependent(this.RuleSignalName(rule))) {
            this.status.Text := "Luật khác đang phụ thuộc vào luật này."
            return
        }
        updated := this.rules.Clone()
        updated.RemoveAt(row)
        try {
            this.Save(updated)
            this.rules := updated
            this.Refresh()
        } catch as err {
            this.status.Text := err.Message
        }
    }

    MoveRule(direction) {
        index := this.ruleList.GetNext()
        this.MoveRuleTo(index, index + direction)
    }

    MoveRuleTo(index, other) {
        if index < 1 || index > this.rules.Length || other < 1 || other > this.rules.Length || index = other
            return
        updated := this.rules.Clone()
        updated.InsertAt(other, updated.RemoveAt(index))
        seen := Map()
        seen.CaseSense := "Off"
        for rule in updated {
            if rule.after && !seen.Has(rule.after) {
                this.status.Text := "Luật Chỉ chạy sau phải nằm dưới luật mà nó chờ."
                return
            }
            seen[rule.name] := true
        }
        try {
            this.Save(updated)
            this.rules := updated
            this.Refresh()
            this.ruleList.Modify(other, "Select Focus Vis")
            return true
        } catch as err {
            this.status.Text := err.Message
        }
    }

    Load() {
        if this.macro.manager.studio && EnvGet("WOLVESVILLE_STUDIO_JSON") = "1"
            return
        if !FileExist(this.path)
            return
        Loop Parse IniRead(this.path, "Regions", , ""), Chr(10), Chr(13) {
            pair := StrSplit(A_LoopField, "=", , 2)
            if pair.Length != 2 || !RegExMatch(pair[2], "^(\d+,){5}\d+$")
                continue
            values := StrSplit(pair[2], ",")
            this.regions[pair[1]] := {x: Integer(values[1]), y: Integer(values[2]),
                w: Integer(values[3]), h: Integer(values[4]), clientW: Integer(values[5]), clientH: Integer(values[6])}
        }
        Loop Min(100, Integer(IniRead(this.path, "Rules", "Count", "0"))) {
            section := "Rule" A_Index
            conditions := []
            Loop Min(100, Integer(IniRead(this.path, section, "Count", "0"))) {
                kind := Integer(IniRead(this.path, section, "Kind" A_Index, "0"))
                if kind >= 1 && kind <= this.types.Length
                    conditions.Push({kind: kind, region: IniRead(this.path, section, "Region" A_Index, ""),
                        value: IniRead(this.path, section, "Value" A_Index, ""),
                        enabled: Integer(IniRead(this.path, section, "ConditionEnabled" A_Index, "1")),
                        negated: Integer(IniRead(this.path, section, "ConditionNot" A_Index, "0")),
                        gate: IniRead(this.path, section, "ConditionGate" A_Index, "")})
            }
            mode := Integer(IniRead(this.path, section, "Mode", "1"))
            program := []
            Loop Min(100, Max(0, Integer(IniRead(this.path, section, "ProgramCount", "0")))) {
                block := section "Block" A_Index
                program.Push({kind: IniRead(this.path, block, "Kind", ""),
                    depth: Integer(IniRead(this.path, block, "Depth", "0")),
                    branch: Integer(IniRead(this.path, block, "Branch", "0")),
                    a: IniRead(this.path, block, "A", ""), b: IniRead(this.path, block, "B", ""),
                    c: IniRead(this.path, block, "C", ""), x: IniRead(this.path, block, "X", ""),
                    y: IniRead(this.path, block, "Y", "")})
            }
            this.rules.Push({name: IniRead(this.path, section, "Name", section),
                mode: Max(1, Min(4, mode)), target: IniRead(this.path, section, "Target", ""),
                after: IniRead(this.path, section, "After", ""), once: Integer(IniRead(this.path, section, "Once", "0")),
                skill: Integer(IniRead(this.path, section, "Skill", "0")),
                opening: Integer(IniRead(this.path, section, "Opening", "0")),
                exclude: Integer(IniRead(this.path, section, "Exclude", "0")),
                group: IniRead(this.path, section, "Group", "In-match"),
                action: Max(1, Min(4, Integer(IniRead(this.path, section, "Action", "1")))),
                outputSignal: IniRead(this.path, section, "OutputSignal", ""),
                enabled: Integer(IniRead(this.path, section, "Enabled", "1")), conditions: conditions, program: program})
        }
    }

    Save(rules?) {
        if this.macro.manager.studio
            return
        if !IsSet(rules)
            rules := this.rules
        temp := this.path ".tmp"
        try {
            FileOpen(temp, "w", "UTF-16").Close()
            this.actions.Write(temp)
            for name, area in this.regions
                IniWrite(Format("{},{},{},{},{},{}", area.x, area.y, area.w, area.h, area.clientW, area.clientH),
                    temp, "Regions", name)
            IniWrite(rules.Length, temp, "Rules", "Count")
            for index, rule in rules {
                section := "Rule" index
                for key in ["Name", "Mode", "Target", "After", "Once", "Skill", "Opening", "Exclude", "Group", "Action", "Enabled"]
                    IniWrite(rule.%StrLower(key)%, temp, section, key)
                IniWrite(rule.HasOwnProp("outputSignal") ? rule.outputSignal : "", temp, section, "OutputSignal")
                IniWrite(rule.conditions.Length, temp, section, "Count")
                for number, condition in rule.conditions {
                    IniWrite(condition.kind, temp, section, "Kind" number)
                    IniWrite(condition.region, temp, section, "Region" number)
                    IniWrite(condition.value, temp, section, "Value" number)
                    IniWrite(condition.enabled, temp, section, "ConditionEnabled" number)
                    IniWrite(this.IsNegated(condition) ? 1 : 0, temp, section, "ConditionNot" number)
                    IniWrite(condition.gate, temp, section, "ConditionGate" number)
                }
                if this.programs.Has(rule) {
                    IniWrite(rule.program.Length, temp, section, "ProgramCount")
                    for number, item in rule.program {
                        for key in ["Kind", "Depth", "Branch", "A", "B", "C"]
                            IniWrite(item.%StrLower(key)%, temp, section "Block" number, key)
                        if item.HasOwnProp("x") && item.x != "" {
                            IniWrite(item.x, temp, section "Block" number, "X")
                            IniWrite(item.y, temp, section "Block" number, "Y")
                        }
                    }
                }
            }
            FileMove(temp, this.path, true)
        } finally {
            if FileExist(temp)
                FileDelete(temp)
        }
    }

    Prepare() {
        this.ResetRound()
        this.actions.tx.Prepare()
        hasVote := false
        for rule in this.rules {
            if !rule.enabled
                continue
            if this.programs.Has(rule)
                this.programs.Compile(rule.program)
            for condition in rule.conditions {
                hasVote := hasVote || (condition.enabled && condition.kind = 8)
                if condition.enabled && this.IsImageCondition(condition.kind) && !this.images.Has(condition.value) {
                    samples := this.macro.LoadSamples(condition.value)
                    if samples.Length
                        this.images[condition.value] := samples
                }
            }
        }
        if hasVote {
            Loop 17 {
                file := "vote-" (A_Index - 1) ".png"
                if !this.images.Has(file) {
                    samples := this.macro.LoadSamples(file)
                    if samples.Length
                        this.images[file] := samples
                }
            }
        }
    }

    DefaultRules() {
        rules := []
        for preset in [
            ["Icon sói", "In-match", 2, "", 0, [[9, "icon*", "wolf.png"]]],
            ["Nghi vấn theo phiếu", "In-match", 2, "", 0, [[8, "vote*", ""]]],
            ["Nghi vấn theo chat", "In-match", 2, "", 0, [[4, "chat", ""]]],
            ["Ưu tiên kỹ năng ban ngày", "In-match", 1, "auto", 1, [[6, "", "Voting > 5"], [7, "", "Nghi vấn theo chat"]]],
            ["Vote sói", "In-match", 1, "auto", 0, [[6, "", "Voting"], [7, "", "Icon sói"]]],
            ["Vote theo chat", "In-match", 1, "auto", 0, [[6, "", "Voting"], [7, "", "Nghi vấn theo chat"]]],
            ["Vote theo số phiếu", "In-match", 1, "auto", 0, [[6, "", "Voting"], [7, "", "Nghi vấn theo phiếu"]]],
            ["Có viên đạn", "Xạ thủ", 2, "", 0, [[1, "bullet", "bullet.png"]]],
            ["Có lọ nước", "Mục sư", 2, "", 0, [[1, "water", "water.png"]]],
            ["Báo số ô sói", "Sói", 3, "chatbox", 0, [[6, "", "Discussion"], [7, "", "Icon sói"]]]
        ] {
            conditions := []
            for condition in preset[6]
                conditions.Push({kind: condition[1], region: condition[2], value: condition[3], enabled: 1, gate: ""})
            rules.Push({name: preset[1], group: preset[2], action: preset[3], target: preset[4], skill: preset[5],
                mode: 1, after: "", once: 0, opening: 0, exclude: 0, enabled: 0, conditions: conditions})
        }
        return rules
    }

    Release() {
        this.images := Map()
        this.nameMasks := 0
        this.voteMasks := 0
        this.voteBadgeColors := 0
        this.actions.tx.templates := Map()
        this.ocr := 0
        this.ResetRound()
    }

    ResetRound(started := false) {
        this.selfHint := 0
        this.seatSearches := Map()
        this.last := Map()
        this.completed := Map()
        this.completed.CaseSense := "Off"
        this.roundSignals := Map()
        this.signals := Map()
        this.work := Map()
        this.ready := [[], [], []]
        this.ResetScan()
        this.nextAction := 0
        this.roundStarted := started ? A_TickCount : 0
        this.actions.Reset()
        this.programs.Reset()
        this.lastPhase := ""
        this.phaseSerial := 0
        this.confirmedHandVote := 0
    }

    ResetScan() {
        this.previous := Map()
        for index, job in this.work.Clone()
            if !job.started
                this.work.Delete(index)
    }

    CancelRoundWork() {
        this.programs.Cancel()
        this.work.Clear()
        this.ready := [[], [], []]
        this.previous.Clear()
    }

    Scan(hwnd) {
        client := this.macro.ClientArea(hwnd)
        cache := Map()
        this.RefreshSignals(hwnd, client, cache)
        this.RunFrame(hwnd, client, cache)
    }

    RefreshSignals(hwnd, client, cache, scope := 0, clockUpdated := false) {
        if !clockUpdated
            this.actions.Update(hwnd, client, cache)
        this.programs.ApplyPulses()
        if this.actions.clock.phase && this.actions.clock.phase != this.lastPhase {
            this.lastPhase := this.actions.clock.phase
            this.phaseSerial += 1
        }
        this.actions.tx.Sample(hwnd, client, cache, ObjBindMethod(this, "PublishSignals", hwnd, client, cache),
            ObjBindMethod(this, "PruneSignals", hwnd, client, cache), false, scope)
        this.PublishSignals(hwnd, client, cache)
        this.actions.Report()
    }

    RunFrame(hwnd, client, cache) {
        waitingForSkill := this.CollectActions(hwnd, client, cache)
        this.PromoteReadyWork()
        lengths := [this.ready[1].Length, this.ready[2].Length, this.ready[3].Length]
        for level, queue in this.ready {
            Loop lengths[level] {
                this.macro.ScanCheckpoint()
                job := queue.RemoveAt(1)
                if this.work.Get(job.index, 0) != job
                    continue
                allowInput := A_TickCount >= this.nextAction && (level = 1 || !waitingForSkill)
                try this.DispatchWork(job, level, allowInput, hwnd, client, cache)
                catch as err {
                    if this.work.Get(job.index, 0) == job
                        queue.InsertAt(1, job)
                    throw err
                }
                if this.macro.matchInputCheckAt = -1
                    return
            }
        }
    }

    PromoteReadyWork() {
        ; Give a repeatedly deferred program another turn with ordinary work.
        queue := this.ready[3]
        Loop queue.Length {
            job := queue.RemoveAt(1)
            if this.work.Get(job.index, 0) != job
                continue
            if A_TickCount - job.queuedAt >= 1000 {
                job.queuedAt := A_TickCount
                this.ready[2].Push(job)
            } else
                queue.Push(job)
        }
    }

    DispatchWork(job, level, allowInput, hwnd, client, cache) {
        rule := job.rule
        try {
            if job.program {
                if !job.started {
                    this.programs.Begin(job.index, rule, job.action, job.payload, job.signature)
                    job.started := true
                }
                outcome := this.programs.RunSlice(job.index, hwnd, client, cache, allowInput)
                if outcome && outcome != "failed" {
                    ; CPU-bound programs continue in the lower queue.
                    nextLevel := rule.skill ? 1 : outcome = "waiting" ? level : 3
                    if nextLevel != level
                        job.queuedAt := A_TickCount
                    this.ready[nextLevel].Push(job)
                    return
                }
                if outcome != "failed"
                    this.RememberAction(job)
            } else {
                if !allowInput {
                    this.ready[level].Push(job)
                    return
                }
                if this.PerformAction(rule, job.action, job.payload, hwnd, client) {
                    this.RememberAction(job)
                    this.completed[rule.name] := job.action.slot
                    this.ScanRule(rule, "done", "Đã thực hiện · " job.action.slot)
                } else if this.macro.matchInputCheckAt != -1
                    this.ScanRule(rule, "waiting", "Chưa gửi được thao tác tới " job.action.slot " · sẽ kiểm tra lại")
            }
        } catch as err {
            this.macro.ScanCheckpoint()
            this.macro.message.Text := "Luật " rule.name ": " err.Message
        }
        this.work.Delete(job.index)
    }

    RememberAction(job) {
        if !job.action.HasOwnProp("voteIcon") || !job.action.voteIcon
            this.last[job.index] := job.key
        if job.signature
            this.signals[job.index "|" job.signature] := true
    }

    PublishSignals(hwnd, client, cache) {
        Loop this.rules.Length {
            changed := false
            for index, rule in this.rules {
                signal := this.RuleSignalName(rule)
                if !rule.enabled || rule.action != 2 || this.programs.Has(rule)
                    || this.actions.live.Has(signal) || !this.actions.IsActive(rule.group)
                    continue
                if rule.after && !this.completed.Has(rule.after)
                    continue
                if rule.opening && (!this.roundStarted || A_TickCount >= this.roundStarted + 10000)
                    continue
                try {
                    excluded := rule.exclude ? this.completed.Get(rule.after, "") : ""
                    value := this.roundSignals.Get(index, 0)
                    if !value
                        value := this.Evaluate(rule, hwnd, client, cache, excluded)
                    if value {
                        if rule.once
                            this.roundSignals[index] := value
                        value.publisher := rule.name
                        this.actions.live[signal] := value
                        this.completed[rule.name] := value.slot
                        changed := true
                    }
                } catch as err {
                    this.macro.ScanCheckpoint()
                    this.macro.message.Text := "Tín hiệu " rule.name " — " err.Message
                }
            }
            if !changed
                break
        }
    }

    PruneSignals(hwnd, client, cache) {
        for rule in this.rules {
            if rule.action != 2 || this.programs.Has(rule)
                continue
            signal := this.RuleSignalName(rule)
            published := this.actions.live.Get(signal, 0)
            if !published || !published.HasOwnProp("publisher") || published.publisher != rule.name
                continue
            if this.actions.IsActive(rule.group) {
                try {
                    excluded := rule.exclude ? this.completed.Get(rule.after, "") : ""
                    if rule.once || this.Evaluate(rule, hwnd, client, cache, excluded)
                        continue
                }
            }
            this.actions.live.Delete(signal)
        }
    }

    CollectActions(hwnd, client, cache) {
        waitingForSkill := false
        for index, rule in this.rules {
            hasProgram := this.programs.Has(rule)
            if ((rule.action = 2 || rule.action = 4) && !hasProgram) || this.programs.active.Has(index)
                continue
            if !rule.enabled || !this.actions.IsActive(rule.group) {
                if rule.enabled && !this.actions.IsActive(rule.group)
                    this.ScanRule(rule, "waiting", this.actions.WaitReason(rule.group))
                this.DropReadyWork(index, false)
                continue
            }
            if (rule.once && this.completed.Has(rule.name)) || (rule.after && !this.completed.Has(rule.after))
                || (rule.opening && (!this.roundStarted || A_TickCount >= this.roundStarted + 10000)) {
                if rule.once && this.completed.Has(rule.name) && this.actions.clock.phase = "Voting"
                    this.ScanRule(rule, "done", "Đã gửi thao tác " this.completed[rule.name] " · một lần mỗi trận")
                else if rule.after && !this.completed.Has(rule.after)
                    this.ScanRule(rule, "waiting", "Chờ luật " rule.after)
                else if rule.opening && !this.completed.Has(rule.name)
                    this.ScanRule(rule, "waiting", "Chỉ được phép chạy trong 10 giây đầu trận")
                this.DropReadyWork(index, false)
                continue
            }
            try {
                excluded := rule.exclude ? this.completed.Get(rule.after, "") : ""
                action := this.Evaluate(rule, hwnd, client, cache, excluded)
                payload := action && rule.action = 3 ? this.ChatPayload(action) : ""
                if !action || (rule.action = 3 && !payload) || A_TickCount >= action.deadline {
                    this.DropReadyWork(index)
                    continue
                }
                signature := payload ? "chat|" this.phaseSerial "|" payload : action.signal
                key := action.slot "|" signature
                if this.last.Get(index, "") = key || (signature && this.signals.Has(index "|" signature)) {
                    this.DropReadyWork(index, false)
                    continue
                }
                if this.previous.Get(index, "") != key && !action.handVote {
                    this.DropReadyWork(index, false)
                    this.previous[index] := key
                    waitingForSkill := waitingForSkill || !!rule.skill
                    continue
                }
                job := this.work.Get(index, 0)
                if !job {
                    job := {index: index, rule: rule, key: key, program: hasProgram, started: false, queuedAt: A_TickCount}
                    this.work[index] := job
                    this.ready[rule.skill ? 1 : 2].Push(job)
                }
                job.action := action
                job.payload := payload
                job.signature := signature
                this.ScanRule(rule, "queued", action.voteIcon
                    ? cache.Get("voteDetail", "Đích " action.slot)
                    : action.slot ? "Đích " action.slot : "Đang chờ lượt thực hiện")
            } catch as err {
                this.macro.ScanCheckpoint()
                this.DropReadyWork(index, false)
                this.macro.message.Text := "Luật " rule.name ": " err.Message
            }
        }
        return waitingForSkill
    }

    DropReadyWork(index, forgetLast := true) {
        if this.work.Has(index)
            this.work.Delete(index)
        if this.previous.Has(index)
            this.previous.Delete(index)
        if forgetLast && this.last.Has(index)
            this.last.Delete(index)
    }

    PerformAction(rule, action, payload, hwnd, client) {
        area := this.ScreenArea(action.slot, client)
        if !area || A_TickCount >= action.deadline
            || (rule.opening && A_TickCount >= this.roundStarted + 10000)
            || (!this.macro.background && (GetKeyState("LButton", "P") || !WinActive(hwnd) || !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h)))
            return false
        if this.macro.background && payload
            throw Error("Chế độ ngầm hỗ trợ bấm ô. Gửi chat cần chạy ở cửa sổ phía trước.")
        if !this.macro.ClickTarget(hwnd, area.x + area.w // 2, area.y + area.h // 2)
            return false
        if payload {
            if !WinActive(hwnd)
                return false
            SendText(payload)
            if WinActive(hwnd)
                Send("{Enter}")
        }
        this.nextAction := A_TickCount + 650
        this.macro.message.Text := payload
            ? "Đã gửi số ô " payload " theo luật " rule.name "."
            : "Đã bấm " action.slot " theo luật " rule.name "."
        return true
    }

    PerformGesture(rule, action, mode, first, last, hwnd, client, preview := false) {
        if this.macro.background && mode = "swipe"
            throw Error("Swipe cần chế độ cửa sổ phía trước.")
        area := this.ScreenArea(action.slot, client)
        if !area || A_TickCount >= action.deadline
            || (rule.opening && (!this.roundStarted || A_TickCount >= this.roundStarted + 10000))
            || (!this.macro.background && (GetKeyState("LButton", "P") || !WinActive(hwnd) || !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h)))
            return false
        points := last ? [first, last] : [first]
        for point in points {
            if point.HasOwnProp("region") && point.region {
                origin := this.ScreenArea(point.region, client)
                if !origin || point.x < 0 || point.y < 0 || point.x >= origin.w || point.y >= origin.h
                    return false
                point.x += origin.x
                point.y += origin.y
            } else {
                point.x += client.x
                point.y += client.y
            }
            if point.x < area.x || point.y < area.y || point.x >= area.x + area.w || point.y >= area.y + area.h
                return false
        }
        if !preview {
            if mode = "swipe"
                MouseClickDrag("Left", first.x, first.y, last.x, last.y, 10)
            else
                if !this.macro.ClickTarget(hwnd, first.x, first.y)
                    return false
            this.nextAction := A_TickCount + 650
        }
        return true
    }

    ChatPayload(action) {
        if this.actions.clock.phase != "Discussion" || !action.seats.Count
            return ""
        payload := ""
        Loop 16
            if action.seats.Has(A_Index)
                payload .= (payload ? ", " : "") A_Index
        return payload
    }

    Evaluate(rule, hwnd, client, cache, excluded := "") {
        this.ScanRule(rule, "scanning", "Đang xét các điều kiện")
        if cache.Has("voteDetail")
            cache.Delete("voteDetail")
        if cache.Has("timerDetail")
            cache.Delete("timerDetail")
        if cache.Has("selfDetail")
            cache.Delete("selfDetail")
        if cache.Has("conditionDetail")
            cache.Delete("conditionDetail")
        result := this.EvaluateRule(rule, hwnd, client, cache, excluded)
        detail := result && result.slot && result.slot != "slot0" ? "Đích " result.slot : "Điều kiện của luật"
        this.ScanRule(rule, result ? "matched" : "miss", cache.Get("voteDetail",
            cache.Get("timerDetail", cache.Get("selfDetail", result ? detail : cache.Get("conditionDetail", detail)))))
        return result
    }

    ScanRule(rule, state, detail) {
        this.macro.ScanProgress("rule", rule.name, rule.name, state, detail, rule.group)
    }

    EvaluateRule(rule, hwnd, client, cache, excluded) {
        global studioBridge
        matches := 0
        slot := 0
        ambiguous := false
        signal := ""
        deadline := 0x7FFFFFFFFFFFFFFF
        imageMatched := false
        handVote := false
        voteIcon := false
        seats := Map()
        actionType := rule.HasOwnProp("action") ? rule.action : 1
        priority := rule.mode = 4 && actionType = 1 && rule.target = "auto"
        filters := this.ImageExclusions(rule.conditions, rule.mode)
        selfBound := false
        if rule.mode = 1 {
            for condition in rule.conditions {
                if condition.enabled && condition.kind = 1 && condition.value = "name.png"
                    && SubStr(condition.region, -1) = "*" && !this.IsNegated(condition) {
                    selfBound := true
                    break
                }
            }
        }
        order := []
        cheapFirst := Map()
        if priority {
            for number, condition in rule.conditions
                if condition.kind = 2 || condition.kind = 5 || condition.kind = 6
                    order.Push(number)
            for number, condition in rule.conditions
                if condition.kind = 8
                    order.Push(number)
        } else if rule.mode = 1 {
            for number, condition in rule.conditions
                if condition.kind = 5 || condition.kind = 6 || condition.kind = 7
                    || (condition.kind = 3 && SubStr(condition.region, -1) != "*") {
                    cheapFirst[number] := true
                    order.Push(number)
                }
        }
        for number, condition in rule.conditions
            if !cheapFirst.Has(number) && (!priority || (condition.kind != 2 && condition.kind != 5 && condition.kind != 6 && condition.kind != 8))
                order.Push(number)
        for number in order {
            condition := rule.conditions[number]
            if condition.HasOwnProp("enabled") && !condition.enabled
                continue
            if condition.kind = 1 && filters.Has(condition.region) && this.IsImageFilter(condition, filters[condition.region]) {
                if condition.gate && !this.actions.live.Has(condition.gate)
                    return 0
                continue
            }
            requiredTimer := (rule.skill || priority) && (condition.kind = 2 || condition.kind = 5 || condition.kind = 6)
            if priority && slot && !requiredTimer
                continue
            if condition.HasOwnProp("gate") && condition.gate && !this.actions.live.Has(condition.gate) {
                cache["conditionDetail"] := "Chờ tín hiệu " condition.gate
                if requiredTimer || (condition.kind = 1 && filters.Has(condition.region))
                    return 0
                continue
            }
            firstImage := priority && condition.kind = 1
            selfSeat := 0
            if selfBound && SubStr(condition.region, -1) = "*" && this.IsImageCondition(condition.kind) {
                selfSeat := this.SelfSeat(hwnd, client, cache)
                cache["selfDetail"] := selfSeat ? "Tên hồng ở slot" selfSeat " · " condition.value
                    : "Chưa thấy tên hồng trong các ô người chơi"
                if !selfSeat
                    return 0
            }
            key := condition.kind "|" condition.region "|" condition.value "|" excluded "|" firstImage
                . "|" this.IsNegated(condition) "|" selfSeat
            if condition.kind = 7 {
                result := this.LiveCondition(condition.value)
            } else {
                diagnostic := rule.HasOwnProp("id") ? "condition/" rule.id "/" number : ""
                try {
                    if condition.kind = 1 && filters.Has(condition.region)
                        result := this.EvaluateCondition(condition, hwnd, client, cache, excluded, firstImage,
                            filters[condition.region], selfSeat)
                    else {
                        if !cache.Has(key) {
                            detail := condition.region ? "Vùng " condition.region : "Điều kiện " number
                            if condition.value
                                detail .= " · " SubStr(condition.value, 1, 130)
                            this.ScanRule(rule, "scanning", detail)
                            cache[key] := this.EvaluateCondition(condition, hwnd, client, cache, excluded, firstImage, 0, selfSeat)
                        }
                        result := cache[key]
                    }
                    if diagnostic && IsSet(studioBridge)
                        studioBridge.Diagnostic(diagnostic)
                } catch as err {
                    this.macro.ScanCheckpoint()
                    this.ScanRule(rule, "error", err.Message)
                    if diagnostic && IsSet(studioBridge)
                        studioBridge.Diagnostic(diagnostic, this.RecognitionError(err, condition.region, cache))
                    throw err
                }
            }
            if !result && !cache.Has("conditionDetail")
                cache["conditionDetail"] := this.types[condition.kind]
                    . (condition.region ? " · vùng " condition.region : "")
                    . (condition.value ? " · " SubStr(condition.value, 1, 120) : "")
            if requiredTimer {
                if !result
                    return 0
                deadline := Min(deadline, result.deadline)
                continue
            }
            if priority && (!result || !result.slot || result.ambiguous)
                continue
            if !result {
                if rule.mode = 1
                    return 0
                continue
            }
            matches += 1
            imageMatched := imageMatched || (condition.kind = 1 && !this.IsNegated(condition)) || condition.kind = 7 || (priority && condition.kind = 8)
            if rule.mode = 3 && matches > 1
                return 0
            ambiguous := ambiguous || result.ambiguous || (slot && result.slot && slot != result.slot)
            if result.slot
                slot := result.slot
            handVote := handVote || (condition.kind = 8 && (condition.value = "hand" || condition.value = "hand-icon"))
            voteIcon := voteIcon || (result.HasOwnProp("voteIcon") && result.voteIcon)
            if result.slot
                seats[result.slot] := true
            if result.HasOwnProp("seats")
                for seat in result.seats
                    seats[seat] := true
            if result.signal
                signal .= result.signal
            deadline := Min(deadline, result.deadline)
        }
        if rule.skill {
            this.ValidateConditions(rule.conditions, true, rule.target)
            if this.actions.clock.phase && this.actions.clock.phase != "Voting"
                return 0
        }
        if !matches || (rule.skill && !imageMatched) || (actionType = 1 && rule.target = "auto" && (!slot || ambiguous))
            return 0
        target := actionType = 2 ? (slot && !ambiguous ? "slot" slot : "")
            : (rule.target = "auto" ? "slot" slot : rule.target)
        return excluded && target = excluded ? 0 : {slot: target, signal: signal, deadline: deadline,
            seat: slot && !ambiguous ? slot : 0, seats: seats, handVote: handVote,
            voteIcon: voteIcon}
    }

    RecognitionError(error, region, cache) {
        text := error.Message
        snapshot := cache.Get("OCR|" region, 0)
        if snapshot && snapshot.lines.Length {
            text .= " · OCR đọc:"
            for line in snapshot.lines {
                text .= " " line
                if StrLen(text) >= 600
                    break
            }
        }
        return text
    }

    IsImageFilter(condition, filters) {
        for filter in filters
            if filter == condition
                return true
        return false
    }

    LiveCondition(name) {
        value := this.actions.live.Get(name, 0)
        return value ? {slot: value.seat, seats: value.seats, signal: value.signal,
            ambiguous: !value.seat && value.seats.Count > 1, deadline: value.deadline} : 0
    }

    EvaluateCondition(condition, hwnd, client, cache, excluded, firstImage := false, filters := 0, selfSeat := 0) {
        if condition.kind = 6 {
            if !this.actions.TestPhase(condition.value) {
                clock := this.actions.clock
                cache["timerDetail"] := "Cần " condition.value " · OCR nhận "
                    . (clock.phase ? clock.phase (clock.time >= 0 ? " " clock.time "s" : " (chưa đọc được giây)") : "chưa thấy pha")
                return 0
            }
            deadline := 0x7FFFFFFFFFFFFFFF
            query := this.actions.ParsePhaseTest(condition.value)
            if query[2] = ">" || query[2] = ">="
                deadline := this.actions.clock.observed + (this.actions.clock.time - Integer(query[3])
                    + (query[2] = ">=" ? 1 : 0)) * 1000 - 250
            return {slot: 0, signal: "", ambiguous: false, deadline: deadline}
        }
        if condition.kind = 8 && condition.value = "hand-icon"
            return this.HandIconTarget(SubStr(condition.region, 1, -1), hwnd, client, cache, excluded)
        if condition.kind = 8
            return this.HighestVote(SubStr(condition.region, 1, -1), hwnd, client, cache, excluded, condition.value = "hand")
        if SubStr(condition.region, -1) != "*"
            return this.ReadCondition(condition, condition.region, 0, hwnd, client, cache)
        if this.IsNegated(condition)
            throw Error("Chạy thử cả luật AND để kiểm tra NOT trên cùng ô với ảnh cần tìm.")
        result := 0
        seats := Map()
        prefix := SubStr(condition.region, 1, -1)
        needsVote := firstImage && condition.value = "ingame-role.png" && this.actions.clock.phase = "Voting"
        ownSeat := needsVote ? this.SelfSeat(hwnd, client, cache) : 0
        Loop 16 {
            seat := A_Index
            name := prefix seat
            if (selfSeat && seat != selfSeat) || seat = ownSeat || "slot" seat = excluded || !this.regions.Has(name)
                continue
            hit := this.ReadCondition(condition, name, seat, hwnd, client, cache)
            if hit {
                if filters {
                    allowed := true
                    for filter in filters
                        if !this.ReadCondition(filter, name, seat, hwnd, client, cache) {
                            allowed := false
                            break
                        }
                    if !allowed
                        continue
                }
                if needsVote && !this.WolfSeatHasVote(seat, hwnd, client, cache) {
                    cache["voteDetail"] := "Bỏ qua slot" seat " · chưa thấy vote.png ở ô sói"
                    continue
                }
                if firstImage {
                    if needsVote
                        cache["voteDetail"] := "slot" seat " có ảnh sói và vote.png"
                    return hit
                }
                seats[seat] := true
                if result {
                    result.ambiguous := true
                    if condition.kind != 9
                        return result
                } else {
                    result := hit
                }
            }
        }
        if result
            result.seats := seats
        return result
    }

    SeatHasImage(file, seat, hwnd, client, cache, prefix := "slot") {
        if seat < 1 || seat > 16
            return false
        return this.RegionHasImage(file, prefix seat, hwnd, client, cache)
    }

    RegionHasImage(file, name, hwnd, client, cache, templates := 0) {
        key := "seat-image|" file "|" name
        if cache.Has(key)
            return cache[key]
        area := this.ScreenArea(name, client)
        if !area || (!this.macro.background && !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h))
            return false
        if !templates && !this.images.Has(file) {
            samples := this.macro.LoadSamples(file)
            if samples.Length
                this.images[file] := samples
        }
        if !templates
            templates := this.images.Get(file, 0)
        if file = "name.png" && RegExMatch(name, "i)^selfrole\d+$")
            area.h := Min(area.h, Max(1, Round(58 * area.sy)))
        roleIcon := RegExMatch(file, "i)^(?:ingame-role|priest|gunner|couple)\.png$")
            && RegExMatch(name, "i)^(slot|selfrole)\d+$")
        if roleIcon {
            width := Min(area.w, Max(1, Ceil(138 * area.sx)))
            height := Min(area.h, Max(1, Ceil(116 * area.sy)))
            if file != "couple.png"
                area.x += area.w - width
            area.y += area.h - height
            area.w := width
            area.h := height
        }
        if !templates
            return false
        if roleIcon && this.macro.scanning && this.macro.background {
            bounds := area.x "|" area.y "|" area.w "|" area.h "|" client.w "|" client.h
            search := this.seatSearches.Get(key, 0)
            if !search || search.bounds != bounds {
                if this.seatSearches.Count >= 100
                    this.seatSearches.Clear()
                this.seatSearches[key] := search := {bounds: bounds, row: -1, attempt: 1}
            }
            search.until := A_TickCount + 15
            hit := this.macro.Find(hwnd, area, templates, cache, search)
            if !IsObject(hit) && hit = -1 {
                cache["pending|" key] := true
                return cache[key] := false
            }
            return cache[key] := !!hit
        }
        return cache[key] := !!this.macro.Find(hwnd, area, templates, cache)
    }

    WolfSeatHasVote(seat, hwnd, client, cache) {
        ; Use the configured hand crop when available rather than scanning four overlapping crops for a miss.
        if !this.HasOwnProp("voteMasks") || !this.voteMasks
            this.voteMasks := this.PinkTemplates("vote.png", true)
        for prefix in ["handvote", "vote", "selfrole", "slot"]
            if this.regions.Has(prefix seat)
                return this.RegionHasImage("vote.png", prefix seat, hwnd, client, cache, this.voteMasks)
        return false
    }

    SelfSeat(hwnd, client, cache) {
        if cache.Has("own-seat")
            return cache["own-seat"]
        if !this.HasOwnProp("nameMasks") || !this.nameMasks
            this.nameMasks := this.PinkTemplates("name.png")
        hint := this.selfHint
        if hint && this.NameAtSeat(hint, hwnd, client, cache)
            return cache["own-seat"] := hint
        Loop 16 {
            if A_Index != hint && this.NameAtSeat(A_Index, hwnd, client, cache) {
                this.selfHint := A_Index
                return cache["own-seat"] := A_Index
            }
        }
        return cache["own-seat"] := 0
    }

    NameAtSeat(seat, hwnd, client, cache) {
        prefix := this.regions.Has("selfrole" seat) ? "selfrole" : "slot"
        return this.RegionHasImage("name.png", prefix seat, hwnd, client, cache, this.nameMasks)
    }

    PinkTemplates(file, cuff := false) {
        original := this.images.Get(file, 0)
        if !original
            original := this.macro.LoadSamples(file)
        result := []
        for sample in original {
            bitmap := sample.bitmap
            data := Buffer(bitmap.w * bitmap.h * 4, 0)
            matching := 0
            pixels := bitmap.Pixels()
            rows := cuff ? Round(bitmap.h * 0.48) : bitmap.h
            columns := cuff ? Round(bitmap.w * 0.48) : bitmap.w
            Loop rows {
                start := (A_Index - 1) * bitmap.w
                Loop columns {
                    offset := (start + A_Index - 1) * 4
                    color := NumGet(pixels, offset, "UInt")
                    pink := ScreenBitmap.ColorsMatch(color, 0xEB5181, 10)
                    if pink || (cuff && ScreenBitmap.ColorsMatch(color, 0xFFFFFF, 5))
                        NumPut("UInt", color | 0xFF000000, data, offset)
                    matching += pink
                }
            }
            ; Keep pink lettering or the vote cuff, omitting the avatar and the changing vote number.
            if matching >= 30 {
                mask := ScreenBitmap.Copy(bitmap.w, bitmap.h, 0, 0, bitmap.handle)
                mask.masked := true
                mask.pixelBuffer := data
                result.Push({bitmap: mask, label: sample.label " · phần hồng"})
            }
            result.Push(sample)
        }
        return result
    }

    HandIconTarget(prefix, hwnd, client, cache, excluded) {
        if this.confirmedHandVote && this.confirmedHandVote.phase = this.phaseSerial {
            cache["voteDetail"] := "Đã có vote.png ở slot" this.confirmedHandVote.seat " · dừng bấm"
            return 0
        }
        key := "vote-badges|" prefix
        if !cache.Has(key)
            cache[key] := this.ScanHandIconSlots(prefix, hwnd, client, cache)
        badges := cache[key]
        elapsed := " · " badges.checked " ô / " badges.elapsed " ms"
        if badges.confirmed {
            if this.actions.clock.phase = "Voting"
                this.confirmedHandVote := {phase: this.phaseSerial, seat: badges.confirmed}
            cache["voteDetail"] := "Đã có vote.png ở slot" badges.confirmed " · dừng bấm"
            return 0
        }
        if badges.targets.Length {
            own := this.SelfSeat(hwnd, client, cache)
            for seat in badges.targets
                if seat != own && "slot" seat != excluded {
                    cache["voteDetail"] := "Đã thấy other_vote.png ở slot" seat " · bỏ qua chữ số" elapsed
                    return {slot: seat, signal: "", ambiguous: false, deadline: 0x7FFFFFFFFFFFFFFF, voteIcon: true}
                }
        }
        cache["voteDetail"] := "Chưa thấy ngón tay xám ở " prefix "*" elapsed
        return 0
    }

    ScanHandIconSlots(prefix, hwnd, client, cache) {
        started := A_TickCount
        if !this.HasOwnProp("voteBadgeColors") || !this.voteBadgeColors {
            this.voteBadgeColors := {gray: this.VoteCuffColor("other_vote.png", 0x999FBA),
                pink: this.VoteCuffColor("vote.png", 0xEB5181)}
        }
        if this.macro.background {
            viewport := client
            frame := this.macro.BackgroundFrame(hwnd, client, cache)
        } else {
            viewport := this.macro.VisibleClient(hwnd)
            if !viewport || !WinActive(hwnd)
                return {targets: [], confirmed: 0, checked: 0, elapsed: 0}
            frame := ScreenBitmap.Copy(viewport.w, viewport.h, viewport.x, viewport.y)
        }
        targets := []
        checked := 0
        checkpoint := ObjBindMethod(this.macro, "ScanCheckpoint")
        Loop 16 {
            seat := A_Index
            area := this.ScreenArea(prefix seat, client)
            if !area || !this.regions.Has("slot" seat)
                continue
            if !this.macro.background && !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h)
                continue
            padX := Ceil(4 * area.sx), padY := Ceil(4 * area.sy)
            checked += 1
            hit := WolvesvilleOCR.VoteBadges(frame, area.x - viewport.x - padX, area.y - viewport.y - padY,
                area.w + padX * 2, area.h + padY * 2, area.sx, area.sy, checkpoint, this.voteBadgeColors)
            if hit.pink
                return {targets: [], confirmed: seat, checked: checked, elapsed: A_TickCount - started}
            if hit.gray
                targets.Push(seat)
        }
        return {targets: targets, confirmed: 0, checked: checked, elapsed: A_TickCount - started}
    }

    VoteCuffColor(file, reference) {
        for sample in this.macro.LoadSamples(file) {
            bitmap := sample.bitmap
            palette := Map()
            Loop Min(bitmap.h, 54) {
                y := A_Index - 1
                Loop Min(bitmap.w, 54) {
                    color := bitmap.ColorAt(A_Index - 1, y)
                    if ScreenBitmap.ColorsMatch(color, reference, 18)
                        palette[color] := palette.Get(color, 0) + 1
                }
            }
            best := 0, count := 0
            for color, occurrences in palette
                if occurrences > count
                    best := color, count := occurrences
            if count >= 20
                return best
        }
        throw Error("Không thấy màu tay áo trong Resources\" file ".")
    }

    HighestVote(prefix, hwnd, client, cache, excluded, hand := false) {
        maximum := seat := 0
        tie := false
        counts := unread := ""
        Loop 16 {
            name := prefix A_Index
            if "slot" A_Index = excluded || !this.regions.Has(name)
                continue
            count := hand ? this.ReadHandVote(name, hwnd, client, cache) : this.ReadVote(name, hwnd, client, cache)
            if count = -1
                continue
            if count < 0 {
                unread .= (unread ? ", " : "") A_Index
                continue
            }
            counts .= (counts ? ", " : "") "ô " A_Index "=" count
            if count > maximum {
                maximum := count
                seat := A_Index
                tie := false
            } else if count && count = maximum {
                tie := true
            }
        }
        cache["voteDetail"] := tie ? "Đồng phiếu cao nhất · " counts
            : seat ? "Phiếu đọc được cao nhất · " counts : "Chưa đọc được phiếu dương từ " prefix "*"
        if unread
            cache["voteDetail"] .= " · chưa đọc ô " unread
        return seat && !tie ? {slot: seat, signal: "", ambiguous: false, deadline: 0x7FFFFFFFFFFFFFFF} : 0
    }

    ReadHandVote(name, hwnd, client, cache) {
        capture := this.CaptureText(name, hwnd, client, cache)
        if capture.image.UniformArea(0, 0, capture.image.w, capture.image.h) >= 0
            return -1
        area := this.ScreenArea(name, client)
        if !this.ocr.HasOwnProp("handSamples") {
            this.ocr.handSamples := Map()
            Loop Files, this.macro.resources "\VoteDigits\*.png" {
                if !RegExMatch(A_LoopFileName, "i)^(\d|1[0-6])(?:-\d+)?\.png$", &sample)
                    continue
                bitmap := ScreenBitmap.FromHandle(LoadPicture(A_LoopFileFullPath))
                if bitmap.w != 16 || bitmap.h != 24
                    continue
                number := Integer(sample[1])
                if !this.ocr.handSamples.Has(number)
                    this.ocr.handSamples[number] := []
                this.ocr.handSamples[number].Push(bitmap)
            }
        }
        return this.ocr.ReadHandVote(capture.image, area.sx, area.sy, ObjBindMethod(this.macro, "ScanCheckpoint"),
            this.ocr.handSamples)
    }

    ReadVote(name, hwnd, client, cache) {
        text := this.ReadText(name, hwnd, client, cache, true)
        if text.lines.Length = 1 && RegExMatch(text.lines[1], "i)^\s*(\d{1,2})(?:\s*(?:votes?|phiếu))?\s*$", &votes) {
            count := Integer(votes[1])
            if count <= 16
                return count
        }
        area := this.ScreenArea(name, client)
        match := -1
        Loop 17 {
            count := A_Index - 1
            file := "vote-" count ".png"
            if this.images.Has(file) && this.macro.Find(hwnd, area, this.images[file], cache) {
                if match >= 0
                    return -2
                match := count
            }
        }
        if match = -1 && !text.lines.Length && text.HasOwnProp("voteImage")
            match := this.ocr.ReadVoteNumber(text.voteImage, ObjBindMethod(this.macro, "ScanCheckpoint"))
        return match = -1 && text.lines.Length ? -2 : match
    }

    ReadCondition(condition, name, slot, hwnd, client, cache) {
        if condition.kind = 10 || condition.kind = 11 {
            matcher := {source: condition.kind - 7, region: name, value: condition.value}
            return this.actions.tx.Matches(matcher, hwnd, client, cache)
                ? {slot: slot, signal: "", ambiguous: false, deadline: 0x7FFFFFFFFFFFFFFF} : 0
        }
        area := this.ScreenArea(name, client)
        ; Self-role slots include the title bar and the role icon. The player name is in the title bar.
        if area && condition.kind = 1 && condition.value = "name.png" && RegExMatch(name, "i)^selfrole\d+$")
            area.h := Min(area.h, Max(1, Round(58 * area.sy)))
        if !area || (!this.macro.background && !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h))
            throw Error("Vùng " name " bị che hoặc cửa sổ đã đổi kích thước. Kiểm tra vùng đã vẽ.")
        result := {slot: slot, signal: "", ambiguous: false, deadline: 0x7FFFFFFFFFFFFFFF}
        if condition.kind = 1 && slot && condition.value = "name.png" {
            ownSeat := this.SelfSeat(hwnd, client, cache)
            if !ownSeat && this.IsNegated(condition)
                return 0
            return (ownSeat = slot) != !!this.IsNegated(condition) ? result : 0
        }
        if this.IsImageCondition(condition.kind) {
            if !this.images.Has(condition.value)
                throw Error("Chưa có Resources\" condition.value ".")
            found := this.RegionHasImage(condition.value, name, hwnd, client, cache)
            if cache.Has("pending|seat-image|" condition.value "|" name)
                return 0
            return found != !!this.IsNegated(condition) ? result : 0
        }
        text := this.ReadText(name, hwnd, client, cache)
        switch condition.kind {
            case 3:
                extractsSlot := InStr(condition.value, "(?<slot>", true)
                Loop text.lines.Length {
                    line := text.lines[text.lines.Length - A_Index + 1]
                    if !RegExMatch(line, condition.value, &matched)
                        continue
                    if !extractsSlot
                        return result
                    if IsInteger(matched["slot"]) && matched["slot"] >= 1 && matched["slot"] <= 16 {
                        result.slot := Integer(matched["slot"])
                        result.signal := line
                        return result
                    }
                }
            case 4:
                chat := this.ChatTarget(text.lines, condition.value)
                if chat {
                    result.slot := chat.slot
                    result.signal := chat.signal
                    return result
                }
            case 5:
                if text.lines.Length = 1
                    && RegExMatch(text.lines[1], "i)^\s*(?:0:)?(\d{1,2})\s*(?:s|giây)?\s*$", &time)
                    && Integer(time[1]) > 5 {
                    result.deadline := text.observed + (Integer(time[1]) - 5) * 1000 - 250
                    return result
                }
        }
        return 0
    }

    ReadText(name, hwnd, client, cache, forVote := false) {
        this.macro.ScanCheckpoint()
        key := "OCR|" name
        if !cache.Has(key) {
            pending := cache.Get("OCR pending|" name, 0)
            if pending
                cache.Delete("OCR pending|" name)
            else
                pending := this.CaptureText(name, hwnd, client, cache)
            image := pending.image
            phase := name = this.actions.phaseRegion
            lines := this.ocr.Read(image, ObjBindMethod(this.macro, "ScanCheckpoint"), phase,
                pending.HasOwnProp("job") ? pending.job : 0)
            if phase
                for index, line in lines
                    lines[index] := RegExReplace(line, "i)(?<=\d)[ \t]+(?=\d[\d \t]*s\s*$)")
            if phase && lines.Length = 2
                && RegExMatch(lines[1], "i)^\s*(?:Night|Voting|Discussion)(?:\s+time)?\s*:?\s*$")
                && RegExMatch(lines[2], "i)^\s*\d{1,3}\s*s\s*$")
                lines := [Trim(lines[1], " :") " " Trim(lines[2])]
            this.macro.ScanCheckpoint()
            cache[key] := {lines: lines, observed: pending.observed}
            if forVote && !lines.Length && image.UniformArea(0, 0, image.w, image.h) < 0
                cache[key].voteImage := image
        }
        return cache[key]
    }

    CaptureText(name, hwnd, client, cache) {
        area := this.ScreenArea(name, client)
        if !area || (!this.macro.background && !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h))
            throw Error("Vùng " name " bị che hoặc đã đổi kích thước.")
        if !this.ocr
            this.ocr := WolvesvilleOCR()
        observed := A_TickCount
        if this.macro.background {
            frame := this.macro.BackgroundFrame(hwnd, client, cache)
            image := ScreenBitmap.Copy(area.w, area.h, area.x - client.x, area.y - client.y, frame.handle)
        } else
            image := ScreenBitmap.Copy(area.w, area.h, area.x, area.y)
        return {image: image, observed: observed}
    }

    PrimeText(name, hwnd, client, cache, lane) {
        key := "OCR pending|" name
        if cache.Has("OCR|" name) || cache.Has(key)
            return false
        pending := this.CaptureText(name, hwnd, client, cache)
        if pending.image.UniformArea(0, 0, pending.image.w, pending.image.h) >= 0 {
            cache["OCR|" name] := {lines: [], observed: pending.observed}
            return false
        }
        pending.job := this.ocr.StartLines(pending.image, lane)
        cache[key] := pending
        return true
    }

    ChatTarget(lines, sender) {
        Loop lines.Length {
            line := lines[lines.Length - A_Index + 1]
            if !RegExMatch(line, "i)^\s*(\d{1,2})[.)]?\s+(.+?)\s*:\s*(M|\d{1,2})\s*$", &msg)
                || StrLower(Trim(msg[2])) != StrLower(sender)
                continue
            seat := Integer(msg[3] = "M" ? msg[1] : msg[3])
            if seat >= 1 && seat <= 16
                return {slot: seat, signal: StrLower(sender) "|" msg[1] "|" StrUpper(msg[3])}
        }
        return 0
    }

    ScreenArea(name, client) {
        area := this.regions.Get(name, 0)
        if !area || area.clientW <= 0 || area.clientH <= 0 || client.w <= 0 || client.h <= 0
            || area.w <= 0 || area.h <= 0 || area.x < 0 || area.y < 0
            || area.x + area.w > area.clientW || area.y + area.h > area.clientH
            return 0
        sx := client.w / area.clientW
        sy := client.h / area.clientH
        left := Min(client.w - 1, Round(area.x * sx))
        top := Min(client.h - 1, Round(area.y * sy))
        right := Max(left + 1, Round((area.x + area.w) * sx))
        bottom := Max(top + 1, Round((area.y + area.h) * sy))
        return {x: client.x + left, y: client.y + top, w: right - left, h: bottom - top, sx: sx, sy: sy}
    }
}

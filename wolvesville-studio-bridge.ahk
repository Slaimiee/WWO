class WolvesvilleStudioBridge extends StudioBridgeTransport {
    AuthoringCommand(verb, page, action := "", row := 0, fields := unset, target := "") {
        if verb = "state"
            return [this.State()]
        if this.macro.IsBusy() && page != "control" {
            if page = "setup" && (action = "copy" || action = "paste")
                throw Error("Dừng macro hoặc đóng công cụ chụp trước khi nhân bản bước.")
            if page = "library" && (action = "renameImage" || action = "renameRegion" || action = "deleteImage")
                throw Error("Dừng macro hoặc đóng công cụ chụp trước khi sửa thư viện.")
            readOnly := (verb = "view" && page = "blocks")
                || (verb = "do" && ((page = "blocks" && action = "editProgram")
                    || (page = "program" && (action = "back" || action = "inspect"))))
            if !readOnly
                return this.View(page = "program" ? "program" : "blocks")
        }
        if page = "transmit" && !this.rules.actions.tx.HasOwnProp("pane")
            this.rules.actions.ShowTransmit(true)
        if verb = "view" {
            if page = "library"
                this.macro.library.Refresh()
            if page = "setup"
                this.macro.setup.Refresh()
            if page = "blocks"
                this.blockStatus := ""
            return this.View(page)
        }
        if verb != "do"
            throw Error("Lệnh Studio không hợp lệ.")
        if page = "library" && (action = "renameImage" || action = "renameRegion" || action = "deleteImage") {
            library := this.macro.library
            if action = "renameImage"
                library.RenameImage(fields["oldName"], fields["file"])
            else if action = "renameRegion"
                library.RenameRegion(fields["oldName"], fields["region"])
            else
                library.DeleteImage(fields["oldName"])
            return this.View("control")
        }
        if page = "blocks"
            return this.View(this.BlockAction(action, row, target))
        if page = "program"
            return this.View(action = "back" ? "blocks" : "program")
        if IsSet(fields)
            this.Apply(page, fields)
        result := this.Action(page, action, row)
        return this.View(result = "library" ? "control" : result)
    }

    State() {
        m := this.macro
        g := this.manager
        return this.Record("state", m.state, m.capture ? 1 : 0, m.message.Text, m.liveStatus.Text,
            g.boundText.Text, g.status.Text, m.startButton.Enabled, m.pauseButton.Enabled,
            m.stopButton.Enabled, g.bindButton.Enabled, g.unlockButton.Enabled, g.offscreenButton.Enabled,
            g.restoreButton.Enabled, m.library.status.Text, this.HasOwnProp("pickedPoint") ? this.pickedPoint : "",
            this.HasOwnProp("completedQuickCapture") && this.completedQuickCapture ? 1 : 0)
    }

    Apply(page, values) {
        fields := this.Controls(page)
        for field, value in values {
            if !fields.Has(field)
                continue
            entry := fields[field]
            control := entry[2]
            switch entry[1] {
                case "check": control.Value := value = "1"
                case "choice":
                    if IsInteger(value) && value >= 1 && value <= entry[4].Length
                        control.Choose(Integer(value))
                case "editable":
                    if control.kind = "combo"
                        control.Text := value
                    else
                        control.Value := value
                case "text": control.Value := value
                case "checks":
                    control.Modify(0, "-Check")
                    for index in StrSplit(value, ",")
                        if IsInteger(index) && index >= 1 && index <= control.GetCount()
                            control.Modify(Integer(index), "Check")
            }
        }
    }

    Controls(page) {
        m := this.macro
        l := m.library
        s := m.setup
        r := this.rules
        a := r.actions
        t := a.tx
        regions := r.RegionNames()
        switch page {
            case "library":
                return Map("file", ["text", l.file, "Tên ảnh PNG", "Ví dụ wolf.png"],
                    "region", ["text", l.name, "Tên vùng", "Ví dụ phase hoặc slot1"])
            case "step":
                groups := ["Không gán nhóm"]
                for name in a.Names()
                    groups.Push(name)
                signals := [""]
                for item in t.items
                    signals.Push(item.name)
                return Map("name", ["text", s.label, "Tên bước", "Ví dụ Xác nhận phòng"],
                    "stage", ["choice", s.stage, "Giai đoạn", s.stages],
                    "group", ["choice", s.groupPick, "Nhóm điều khiển", groups],
                    "stepReceive", ["editable", s.receive, "Nhận Transmit (tùy chọn)", signals],
                    "source", ["choice", s.source, "Cách nhận diện", ["Ảnh PNG", "OCR", "Điểm ảnh RGB"]],
                    "file", ["editable", s.file, "Ảnh trong Resources", m.ResourceFiles(true)],
                    "region", ["editable", s.region, "Vùng nhận diện", regions],
                    "pattern", ["text", s.pattern, "Biểu thức OCR", "Ví dụ i)^Join room$"],
                    "wait", ["check", s.wait, "Chỉ chờ nhận diện"])
            case "groups":
                parents := ["Không có nhóm cha"]
                for name in a.Names()
                    parents.Push(name)
                return Map("name", ["text", a.name, "Tên nhóm", "Ví dụ Vote"],
                    "parent", ["choice", a.parent, "Nhóm cha", parents],
                    "roomParent", ["choice", a.roomParent, "Luồng phòng cha", a.RoomParentChoices()],
                    "enabled", ["check", a.enabled, "Bật nhóm"],
                    "mode", ["choice", a.receiveMode, "Cách kết hợp Receive", a.receiveChoices],
                    "receive", ["checks", a.receive, "Tín hiệu cần nhận"],
                    "interval", ["text", a.interval, "Quét Transmit (ms)", "450"],
                    "tolerance", ["text", a.tolerance, "Sai lệch màu (0–80)", "8"],
                    "background", ["check", a.background, "Chế độ chạy ngầm (không chiếm chuột)"])
            case "transmit":
                owners := ["Độc lập"]
                for name in a.Names()
                    owners.Push(name)
                return Map("name", ["text", t.name, "Tên Transmit", "Ví dụ Đang bỏ phiếu"],
                    "owner", ["choice", t.owner, "Nhóm phát", owners],
                    "source", ["choice", t.source, "Cách nhận diện", t.sources],
                    "region", ["editable", t.region, "Vùng nhận diện", regions],
                    "value", ["editable", t.value, "PNG, OCR, mẫu FindText hoặc 12,8,#FFAA00,10", m.ResourceFiles(true)],
                    "mode", ["choice", t.mode, "Chế độ", t.modes],
                    "stop", ["editable", t.stop, "Tín hiệu dừng cho Until", r.SignalNames()],
                    "payload", ["text", t.payload, "Expression cho payload", '{"type":"MatchField","field":"capture"}'])
            case "rule":
                targets := ["auto", regions*]
                return Map("name", ["text", r.ruleName, "Tên luật", "Ví dụ Vote theo chat"],
                    "group", ["choice", r.group, "Nhóm", a.Names()],
                    "action", ["choice", r.action, "Hành động", r.actionTypes],
                    "outputSignal", ["editable", r.outputSignal, "Tín hiệu cần phát", r.SignalNames()],
                    "target", ["editable", r.target, "Ô bấm hoặc vùng chat", targets],
                    "after", ["text", r.after, "Chạy sau luật khác", "Tên luật • tùy chọn"],
                    "mode", ["choice", r.mode, "Cách kết hợp", r.modes],
                    "enabled", ["check", r.ruleEnabled, "Bật luật"], "once", ["check", r.once, "Một lần mỗi trận"],
                    "skill", ["check", r.skill, "Ưu tiên kỹ năng ban ngày"],
                    "opening", ["check", r.opening, "Chỉ trong 10 giây đầu"],
                    "exclude", ["check", r.exclude, "Bỏ qua ô mà luật trước đã bấm"])
            case "condition":
                values := m.ResourceFiles(true)
                for option in ["Night", "Discussion", "Voting", "Voting > 5"]
                    values.Push(option)
                for name in r.SignalNames()
                    values.Push(name)
                return Map("kind", ["choice", r.kind, "Kiểu điều kiện", r.types],
                    "region", ["editable", r.conditionRegion, "Vùng", regions],
                    "value", ["editable", r.conditionValue, "Giá trị cần khớp", values],
                    "negated", ["check", r.conditionNot, "NOT · Không thấy ảnh"],
                    "gate", ["editable", r.conditionGate, "Chỉ xét khi có tín hiệu", r.SignalNames()],
                    "enabled", ["check", r.conditionEnabled, "Bật điều kiện"])
            default: return Map()
        }
    }

    Action(page, action, row) {
        m := this.macro
        g := this.manager
        l := m.library
        s := m.setup
        r := this.rules
        a := r.actions
        t := a.tx
        switch page "/" action {
            case "control/refresh": g.ManualRefresh()
            case "control/bind":
                if row {
                    this.Select(g.list, row)
                    g.Bind()
                }
            case "control/unlock": g.Unlock()
            case "control/offscreen": g.Hide("offscreen")
            case "control/bottom": g.Hide("bottom")
            case "control/restore": g.ShowWindow()
            case "control/start": m.Start()
            case "control/pause": m.Pause()
            case "control/stop": m.Stop()
            case "library/capture": l.Capture()
            case "library/draw": l.Draw()
            case "library/test": l.Test()
            case "library/deleteRegion":
                l.regions.Choose(row)
                l.DeleteArea()
            case "setup/new", "setup/edit":
                if action = "new" || row {
                    s.Close()
                    s.Edit(action = "new" ? 0 : row)
                    return "step"
                }
            case "setup/delete", "setup/up", "setup/down":
                m.sample.Choose(row)
                if action = "delete"
                    s.Delete()
                else
                    s.Move(action = "up" ? -1 : 1)
            case "setup/copy": s.CopyStep(row)
            case "setup/paste": return s.PasteStep(row)
            case "step/save":
                s.Commit(s.editIndex)
                return s.editor ? "step" : "setup"
            case "step/back":
                s.Close()
                return "setup"
            case "groups/select", "groups/new":
                a.Select(action = "new" ? 0 : row)
            case "groups/save": a.Commit()
            case "groups/delete": a.Delete()
            case "groups/settings": a.SaveSettings()
            case "groups/transmit":
                a.ShowTransmit(true)
                return "transmit"
            case "transmit/select", "transmit/new":
                t.Select(action = "new" ? 0 : row)
            case "transmit/save": t.Commit()
            case "transmit/delete": t.Delete()
            case "transmit/back":
                a.ShowTransmit(false)
                return "groups"
            case "rules/new", "rules/edit":
                if action = "new" || row {
                    r.CloseEditor()
                    r.EditRule(action = "new" ? 0 : row)
                    return r.editor ? "rule" : "rules"
                }
            case "rules/delete", "rules/up", "rules/down":
                this.Select(r.ruleList, row)
                if action = "delete"
                    r.DeleteRule()
                else
                    r.MoveRule(action = "up" ? -1 : 1)
            case "rule/newCondition", "rule/editCondition":
                if action = "newCondition" || row {
                    r.EditCondition(action = "newCondition" ? 0 : row)
                    return "condition"
                }
            case "rule/deleteCondition":
                this.Select(r.conditionsList, row)
                r.DeleteCondition()
            case "rule/save":
                r.CommitRule(r.ruleIndex)
                return r.editor ? "rule" : "rules"
            case "rule/back":
                r.CloseEditor()
                return "rules"
            case "condition/save":
                r.CommitCondition(r.conditionIndex)
                return r.conditionPanel ? "condition" : "rule"
            case "condition/back":
                r.CloseCondition()
                return "rule"
        }
        return page
    }

    Select(control, row) {
        control.Modify(0, "-Select -Focus")
        if row && row <= control.GetCount()
            control.Modify(row, "Select Focus")
    }

    View(page) {
        m := this.macro
        g := this.manager
        l := m.library
        s := m.setup
        r := this.rules
        a := r.actions
        t := a.tx
        status := ""
        data := []
        switch page {
            case "control":
                l.Refresh()
                data := this.Table("windows", g.list, ["Loại", "Tiêu đề", "Tiến trình", "HWND"])
                data.Push(this.Listbox("images", l.images, l.files)*)
                data.Push(this.Listbox("regions", l.regions, l.areas)*)
                for item in this.SetupTasks()
                    data.Push(this.Record("setupMissing", item.label, item.missingRegion ? item.region : "", item.file))
                start := 0, after := 0
                for step in s.steps
                    if a.IsEnabled(step.group) {
                        start += step.stage = 2
                        after += step.stage = 3
                    }
                if start != 1 || !after
                    data.Push(this.Record("setupIncomplete", "Luồng phòng cần đúng một bước Bắt đầu trận và ít nhất một bước Sau trận."))
                data.Push(this.Record("monitorSnapshot", this.sequence, m.background ? 1 : 0))
                for index, step in s.steps {
                    key := (step.stage = 6 ? "groupStep/" : "flow/") index
                    enabled := a.IsEnabled(step.group) && (step.stage != 6 || step.group)
                    record := this.Record("monitorStep", key, step.stage, s.stages[step.stage], step.label,
                        enabled ? 1 : 0, s.StepRecognition(step))
                    record.id := this.StepId("monitorStep", step)
                    data.Push(record)
                }
                for group in a.groups {
                    receives := ""
                    for signal in group.receives
                        receives .= (receives ? ", " : "") signal
                    data.Push(this.Record("monitorGroup", group.name, m.state != "idle"
                        && (m.scanning ? this.groupStates.Get(group.name, false) : a.IsActive(group.name)) ? 1 : 0,
                        group.receiveMode <= 2 && receives
                            ? (group.receiveMode = 2 ? "Nhận đủ " : "Nhận một trong ") receives : "",
                        group.parent))
                }
                for rule in r.rules {
                    r.programs.EnsureIds(rule)
                    record := this.Record("monitorRule", rule.name, rule.group, rule.enabled ? 1 : 0)
                    record.id := "monitorRule/" rule.id
                    data.Push(record)
                }
                activeSignals := m.scanning ? this.signalStates : a.live
                signalNames := Map()
                signalNames.CaseSense := "Off"
                for name in r.SignalNames()
                    signalNames[name] := true
                if m.state != "idle"
                    for name in activeSignals
                        signalNames[name] := true
                for name in signalNames
                    data.Push(this.Record("monitorSignal", name, m.state != "idle" && activeSignals.Has(name) ? 1 : 0))
            case "library":
                status := l.status.Text
                data := this.Listbox("images", l.images, l.files)
                data.Push(this.Listbox("regions", l.regions, l.areas)*)
            case "setup":
                status := m.sampleStatus.Text
                data := this.Listbox("steps", m.sample)
            case "step": status := s.status.Text
            case "groups":
                status := a.status.Text
                data := this.Table("groups", a.list, ["Nhóm", "Nhóm cha", "Bật"], a.index)
            case "transmit":
                status := t.status.Text
                data := this.Table("transmits", t.list, ["Transmit", "Nhóm phát", "Chế độ"], t.index)
            case "rules":
                status := r.status.Text
                data := this.Table("rules", r.ruleList, ["Luật", "Nhóm", "Bật", "Hành động", "Logic"])
            case "rule":
                status := r.editorStatus.Text
                data := this.Table("conditions", r.conditionsList, ["Điều kiện", "Vùng", "Giá trị"])
            case "condition": status := r.hint.Text
            case "blocks":
                status := this.blockStatus
                data := this.BlockRecords()
            case "program":
                if !this.HasOwnProp("programIndex")
                    this.programIndex := 0
                if !this.HasOwnProp("programStatus")
                    this.programStatus := ""
                if this.programIndex {
                    rule := r.rules[this.programIndex]
                    r.programs.EnsureIds(rule)
                    data.Push(this.Record("program", rule.name, r.actionTypes[rule.action], rule.group, rule.id, this.programIndex))
                    if r.programs.Has(rule)
                        for item in rule.program
                            data.Push(this.Record("instruction", item.depth, item.branch, item.kind, item.a, item.b, item.c,
                                item.HasOwnProp("x") ? item.x : "", item.HasOwnProp("y") ? item.y : "", item.id))
                } else {
                    data.Push(this.Record("program", "", ""))
                    for index, rule in r.rules
                        if !r.programs.Has(rule) {
                            r.programs.EnsureIds(rule)
                            record := this.Record("programTarget", index, rule.name)
                            record.id := "programTarget/" rule.id
                            data.Push(record)
                        }
                }
                data.Push(this.Record("signals", r.SignalNames()*))
                data.Push(this.Record("programRegions", r.RegionNames()*))
                status := this.programStatus
            default: throw Error("Trang Studio không tồn tại.")
        }
        reply := [this.Record("page", page, status), this.State()]
        reply.Push(data*)
        switch page {
            case "step": reply.Push(this.Record("inspector", "step", s.editIndex, 0))
            case "transmit": reply.Push(this.Record("inspector", "transmit", t.index, 0))
            case "rule": reply.Push(this.Record("inspector", "action", r.ruleIndex, 0))
            case "condition": reply.Push(this.Record("inspector", "condition", r.ruleIndex, r.conditionIndex))
        }
        if page = "setup" || page = "step" || page = "groups" || page = "transmit" || page = "rules" || page = "rule" || page = "condition"
            reply.Push(this.BlockRecords()*)
        entries := this.Controls(page)
        if page = "control"
            for id, entry in this.Controls("library")
                entries[id] := entry
        for id, entry in entries {
            kind := entry[1]
            control := entry[2]
            if kind = "checks" {
                reply.Push(this.Record("field", id, kind, entry[3], "", ""))
                Loop control.GetCount() {
                    row := A_Index
                    checked := control.GetNext(row - 1, "Checked") = row
                    reply.Push(this.Record("check", id, checked, control.GetText(row, 1)))
                }
            } else {
                value := kind = "editable" && control.kind = "combo" ? control.Text : control.Value
                hint := entry.Length > 3 && entry[4] is String ? entry[4] : ""
                reply.Push(this.Record("field", id, kind, entry[3], value, hint))
                if entry.Length > 3 && entry[4] is Array
                    reply.Push(this.Record("options", id, entry[4]*))
            }
        }
        return reply
    }

    BlockAction(action, row, target) {
        m := this.macro
        r := this.rules
        a := r.actions
        s := m.setup
        this.blockStatus := ""
        switch action {
            case "captureMissing":
                this.completedQuickCapture := false
                tasks := this.SetupTasks()
                if row < 1 || row > tasks.Length
                    throw Error("Danh sách thiếu sót đã thay đổi. Hãy kiểm tra lại.")
                task := tasks[row]
                m.CaptureRegion(m.manager.gui, ObjBindMethod(m.library, "Report"),
                    ObjBindMethod(this, "SaveMissingArea", task), false, true, "Khoanh " task.label)
            case "annotatedDemo":
                this.AddAnnotatedDemo()
            case "loadStandard":
                this.LoadStandardSetup()
            case "setupWizard":
                this.wizard := this.SetupTasks()
                this.wizardIndex := 1
                this.WizardNext()
            case "quickImage", "quickOcr":
                m.CaptureRegion(m.manager.gui, ObjBindMethod(m.library, "Report"),
                    ObjBindMethod(this, "SaveQuickSignal", action = "quickImage" ? 1 : 2), false, true, "Khoanh vùng tín hiệu mới")
            case "attachTransmit":
                rule := r.rules[row]
                item := a.tx.items[Integer(target)]
                for condition in rule.conditions
                    if condition.kind = 7 && condition.value = item.name {
                        this.blockStatus := "Luật đã có điều kiện tín hiệu " item.name "."
                        return "blocks"
                    }
                if rule.conditions.Length >= 100
                    throw Error("Luật đã có 100 điều kiện.")
                rule.conditions.Push({kind: 7, region: "", value: item.name, enabled: 1, gate: ""})
                this.blockStatus := "Đã thêm điều kiện tín hiệu " item.name "."
            case "attachReceive":
                group := a.groups[row]
                item := a.tx.items[Integer(target)]
                owner := item.owner
                Loop a.groups.Length {
                    if !owner
                        break
                    if owner = group.name
                        throw Error("Nhóm không thể chờ tín hiệu do chính nhóm hoặc nhóm con phát.")
                    index := a.Find(owner)
                    owner := index ? a.groups[index].parent : ""
                }
                for signal in group.receives
                    if signal = item.name {
                        this.blockStatus := "Nhóm đã nhận tín hiệu này."
                        return "blocks"
                    }
                group.receives.Push(item.name)
                if group.receiveMode >= 3
                    group.receiveMode := 2
                r.Save()
                this.blockStatus := "Nhóm " group.name " sẽ chờ tín hiệu " item.name "."
            case "pickPoint":
                this.pickedPoint := ""
                m.CaptureRegion(m.manager.gui, ObjBindMethod(m.library, "Report"), ObjBindMethod(this, "SavePickedPoint"), true, true)
            case "pickStep", "pickCondition", "pickTransmit", "pickRule":
                item := action = "pickStep" ? s.steps[row] : action = "pickTransmit" ? a.tx.items[row]
                    : action = "pickRule" ? r.rules[row] : r.rules[row].conditions[Integer(target)]
                m.CaptureRegion(m.manager.gui, ObjBindMethod(m.library, "Report"),
                    ObjBindMethod(this, "SaveInlineRegion", action, item), action = "pickRule", true)
            case "newStep": return this.Action("setup", "new", 0)
            case "editStep":
                if row && row <= s.steps.Length
                    return this.Action("setup", "edit", row)
            case "newRule": return this.Action("rules", "new", 0)
            case "newProgram":
                this.programIndex := 0
                this.programStatus := ""
                return "program"
            case "editProgram":
                if row && row <= r.rules.Length {
                    this.programIndex := row
                    this.programStatus := ""
                    return "program"
                }
            case "editRule", "editCondition":
                if row && row <= r.rules.Length {
                    page := this.Action("rules", "edit", row)
                    if page = "rule" && action = "editCondition" && IsInteger(target) && target >= 1 && target <= r.draft.Length
                        return this.Action("rule", "editCondition", Integer(target))
                    return page
                }
            case "newGroup", "editGroup":
                if action = "newGroup" || (row && row <= a.groups.Length) {
                    a.ShowTransmit(false)
                    return this.Action("groups", "select", action = "newGroup" ? 0 : row)
                }
            case "newTransmit", "editTransmit":
                if action = "newTransmit" || (row && row <= a.tx.items.Length) {
                    a.ShowTransmit(true)
                    return this.Action("transmit", "select", action = "newTransmit" ? 0 : row)
                }
            case "image", "region":
                library := m.library
                library.Refresh()
                if action = "image" && row && row <= library.files.Length {
                    library.images.Choose(row)
                    library.PickImage()
                } else if action = "region" && row && row <= library.areas.Length {
                    library.regions.Choose(row)
                    library.PickRegion()
                }
                return "library"
            case "moveStep", "moveRule":
                list := action = "moveStep" ? s.steps : r.rules
                if !row || row > list.Length || !IsInteger(target) || target < 1 || target > list.Length || row = target
                    return "blocks"
                index := Integer(target)
                if action = "moveStep" && list[row].stage != list[index].stage {
                    this.blockStatus := "Hãy thả vào một bước cùng giai đoạn. Dùng Sửa để đổi giai đoạn."
                } else if action = "moveStep" {
                    this.blockStatus := s.MoveTo(row, index) ? "Đã lưu thứ tự bước." : m.sampleStatus.Text
                } else {
                    this.blockStatus := r.MoveRuleTo(row, index) ? "Đã lưu thứ tự ưu tiên." : r.status.Text
                }
        }
        return "blocks"
    }


    StandardSteps() {
        return [["Play", "play.png", "playbutton", 1], ["Custom Game", "custom-game.png", "custom-game", 1],
            ["Create Game", "create-game.png", "creategame", 1], ["Start Game", "start-game.png", "start-game", 2],
            ["Về phòng sau trận", "confirmation.png", "confirmation", 3]]
    }

    AddAnnotatedDemo() {
        r := this.rules
        a := r.actions
        groupName := "Mẫu · Nhận tín hiệu bỏ phiếu"
        ruleName := "Mẫu · Ghi trạng thái khi nhận tín hiệu"
        txName := "Mẫu · Đọc chữ Voting"
        for rule in r.rules
            if rule.name = ruleName {
                this.blockStatus := "Kịch bản mẫu đã có trong nhóm " groupName "."
                return
            }
        if a.Find(groupName) || r.IsSignal(txName)
            throw Error("Tên của nhóm hoặc Transmit mẫu đã được dùng.")
        region := a.phaseRegion
        if !region || !r.regions.Has(region) {
            index := 1
            while r.regions.Has("demo-phase-" index)
                index += 1
            region := "demo-phase-" index
            r.regions[region] := {x: 30, y: 33, w: 518, h: 39, clientW: 1920, clientH: 1111}
        }
        a.groups.Push({name: groupName, enabled: 1, parent: "", receives: [txName], receiveMode: 2})
        a.tx.items.Push({name: txName, owner: "", source: 2, region: region, value: "i)\bVoting\b",
            mode: 1, stop: "", payloadExpression: ""})
        rule := {name: ruleName, group: groupName, action: 4, enabled: 1, mode: 1, target: "", after: "",
            once: 1, skill: 0, opening: 0, exclude: 0, conditions: [{kind: 7, region: "", value: txName, enabled: 1, gate: ""}],
            program: [{kind: "ifSignal", depth: 0, branch: 0, a: txName, b: "", c: "", x: 24, y: 22},
                {kind: "log", depth: 1, branch: 0,
                    a: "Mẫu: OCR đọc Voting → Transmit phát → Receive mở nhóm → luật ghi trạng thái.", b: "", c: ""}]}
        r.programs.EnsureIds(rule)
        r.rules.Push(rule)
        r.Save()
        r.Refresh()
        a.Refresh()
        a.tx.Refresh()
        this.blockStatus := "Đã tạo nhóm mẫu. Chọn Ghép khối ở luật mẫu để xem khối Nếu và Log."
    }

    LoadStandardSetup() {
        steps := []
        for item in this.StandardSteps()
            steps.Push({label: item[1], file: item[2], region: item[3], stage: item[4], source: 1, group: "", wait: 0, pattern: ""})
        for index, rect in [[180,376,301,78], [99,177,453,681], [66,1051,1311,54], [635,945,644,67], [641,428,625,251]] {
            name := steps[index].region
            if !this.rules.regions.Has(name)
                this.rules.regions[name] := {x: rect[1], y: rect[2], w: rect[3], h: rect[4], clientW: 1920, clientH: 1111}
        }
        this.macro.setup.Save(steps)
        this.blockStatus := "Đã nạp 5 bước phòng. Kiểm tra các vùng và ảnh bên dưới."
    }

    SetupTasks() {
        m := this.macro
        r := this.rules
        tasks := []
        seen := Map()
        for step in m.steps
            if step.stage != 6 && r.actions.IsEnabled(step.group) {
                this.NeedCapture(tasks, seen, step.label, step.region, step.source = 1 ? step.file : "")
                if step.HasOwnProp("clickRegion")
                    this.NeedCapture(tasks, seen, step.label " — điểm bấm", step.clickRegion, "")
            }
        for item in r.actions.tx.items
            if r.actions.IsEnabled(item.owner)
                this.NeedCapture(tasks, seen, item.name, item.region, item.source = 1 ? item.value : "")
        for rule in r.rules {
            if !rule.enabled || !r.actions.IsEnabled(rule.group)
                continue
            if rule.target && rule.target != "auto"
                this.NeedCapture(tasks, seen, rule.name " — vùng đích", rule.target, "")
            for condition in rule.conditions {
                if !condition.enabled
                    continue
                if condition.kind = 6
                    this.NeedCapture(tasks, seen, "tiêu đề pha", r.actions.phaseRegion, "")
                else if condition.region {
                    region := condition.region
                    if SubStr(region, -1) = "*" {
                        prefix := SubStr(region, 1, -1)
                        region := prefix "1"
                        Loop 16
                            if r.regions.Has(prefix A_Index) {
                                region := prefix A_Index
                                break
                            }
                    }
                    this.NeedCapture(tasks, seen, rule.name, region, r.IsImageCondition(condition.kind) ? condition.value : "")
                }
            }
        }
        return tasks
    }

    NeedCapture(tasks, seen, label, region, file) {
        missingRegion := region && !this.rules.regions.Has(region)
        missingFile := file && !this.macro.SamplePaths(file).Length
        if !missingRegion && !missingFile
            return
        key := region "|" (missingFile ? file : "")
        if seen.Has(key)
            return
        seen[key] := true
        tasks.Push({label: label, region: region, file: missingFile ? file : "", missingRegion: missingRegion})
    }

    WizardNext() {
        if this.wizardIndex > this.wizard.Length {
            this.macro.library.Report("Không còn vùng hoặc ảnh cần chụp trong danh sách.")
            return
        }
        task := this.wizard[this.wizardIndex]
        this.wizardSaved := false
        m := this.macro
        m.CaptureRegion(m.manager.gui, ObjBindMethod(this, "WizardReport"), ObjBindMethod(this, "SaveWizardArea", task),
            false, true, Format("Bước {}/{} · Khoanh {}", this.wizardIndex, this.wizard.Length, task.label))
    }

    WizardReport(text) {
        this.macro.library.Report(text)
        if this.wizardSaved && this.wizardIndex < this.wizard.Length {
            this.wizardIndex += 1
            this.WizardNext()
        }
    }

    SaveWizardArea(task, capture, left, top, width, height) {
        if task.file
            this.macro.SaveSample(task.file, capture, left, top, width, height)
        if task.missingRegion && !this.rules.regions.Has(task.region)
            this.rules.SaveRegion(task.region, capture, left, top, width, height)
        this.wizardSaved := true
        return this.wizardIndex = this.wizard.Length ? "Đã hoàn thành cài đặt nhanh." : "Đã lưu " task.label "."
    }

    SaveMissingArea(task, capture, left, top, width, height) {
        if task.file
            this.macro.SaveSample(task.file, capture, left, top, width, height)
        if task.missingRegion && !this.rules.regions.Has(task.region)
            this.rules.SaveRegion(task.region, capture, left, top, width, height)
        this.completedQuickCapture := true
        return "Đã lưu " task.label "."
    }

    SaveQuickSignal(source, capture, left, top, width, height) {
        m := this.macro
        r := this.rules
        index := 1
        while r.regions.Has("signal-" index) || r.IsSignal("Tín hiệu màn hình " index)
            index += 1
        region := "signal-" index
        if source = 1 {
            value := m.NextResourceName("signal")
            m.SaveSample(value, capture, left, top, width, height)
        } else {
            image := ScreenBitmap.Copy(width, height, left, top, capture.frozen.handle)
            if !r.ocr
                r.ocr := WolvesvilleOCR()
            lines := r.ocr.Read(image)
            if !lines.Length || !Trim(lines[1])
                throw Error("OCR không đọc được chữ trong vùng chọn.")
            value := "i)^\s*" RegExReplace(Trim(lines[1]), "([\\.^$|?*+(){}\[\]])", "\$1") "\s*$"
        }
        r.SaveRegion(region, capture, left, top, width, height)
        items := r.actions.tx.items.Clone()
        name := "Tín hiệu màn hình " index
        items.Push({name: name, owner: "", source: source, region: region, value: value, mode: 1,
            stop: "", payloadExpression: ""})
        r.actions.tx.Save(items)
        r.actions.tx.Refresh()
        return "Đã tạo " name "."
    }

    SavePickedPoint(capture, left, top, width, height) {
        x := capture.area.x + left - capture.client.x
        y := capture.area.y + top - capture.client.y
        this.pickedPoint := x "," y
        return Format("Đã lấy tọa độ client ({}, {}).", x, y)
    }

    SaveInlineRegion(action, item, capture, left, top, width, height) {
        r := this.rules
        index := 1
        while r.regions.Has("vung" index)
            index += 1
        name := "vung" index
        if action = "pickRule" && item.action != 1
            throw Error("Chỉ có thể đặt điểm bấm cho luật Bấm ô.")
        png := action = "pickStep" && item.source = 1 ? item.file
            : action = "pickTransmit" && item.source = 1 ? item.value
            : action = "pickCondition" && r.IsImageCondition(item.kind) ? item.value : ""
        if png
            this.macro.SaveSample(png, capture, left, top, width, height)
        r.SaveRegion(name, capture, left, top, width, height)
        if action = "pickRule"
            item.target := name
        else
            item.region := name
        return "Đã gắn " name (png ? " và lưu thêm mẫu " png : "") "."
    }

    ParseProgram(rows) {
        instructions := []
        seen := Map()
        for fields in rows {
            if (fields.Length != 7 && fields.Length != 9 && fields.Length != 10) || fields[1] != "node" || !IsInteger(fields[2])
                || (fields[3] != "0" && fields[3] != "1")
                throw Error("Dữ liệu khối không hợp lệ.")
            item := {depth: Integer(fields[2]), branch: Integer(fields[3]), kind: fields[4],
                a: Trim(fields[5]), b: Trim(fields[6]), c: Trim(fields[7])}
            if fields.Length >= 9 && fields[8] != "" {
                if item.depth || !IsInteger(fields[8]) || !IsInteger(fields[9])
                    || fields[8] < 0 || fields[9] < 0 || fields[8] > 12000 || fields[9] > 12000
                    throw Error("Vị trí khối không hợp lệ.")
                item.x := Integer(fields[8])
                item.y := Integer(fields[9])
            }
            item.id := fields.Length = 10 ? fields[10] : WolvesvillePrograms.NewId("block")
            if !RegExMatch(item.id, "^block-[0-9a-f]{32}$") || seen.Has(item.id)
                throw Error("ID khối không hợp lệ hoặc đã lặp.")
            seen[item.id] := true
            instructions.Push(item)
        }
        this.rules.programs.Compile(instructions)
        return instructions
    }

    StoreProgram(instructions, target) {
        r := this.rules
        index := this.programIndex
        if !index {
            if target < 1 || target > r.rules.Length
                throw Error("Chọn luật muốn gắn chuỗi khối.")
            if r.programs.Has(r.rules[target])
                throw Error("Luật đã có chuỗi khối. Hãy chọn luật khác hoặc mở chuỗi hiện có để sửa.")
            if !instructions.Length
                throw Error("Kéo ít nhất một khối vào workspace trước khi lưu.")
            index := target
        }
        updated := r.rules.Clone()
        rule := updated[index].Clone()
        rule.program := instructions
        updated[index] := rule
        r.Save(updated)
        r.rules := updated
        this.programIndex := index
        this.programStatus := "Đã lưu " instructions.Length " khối."
    }

    BlockRecords() {
        m := this.macro
        s := m.setup
        r := this.rules
        a := r.actions
        reply := []
        for task in this.SetupTasks()
            reply.Push(this.Record("setupMissing", task.label, task.missingRegion ? task.region : "", task.file))
        for index, stage in s.stages
            reply.Push(this.Record("stage", index, stage))
        for index, step in s.steps {
            record := this.Record("blockStep", index, step.stage, step.label, step.group, step.source,
                step.source = 1 ? step.file : step.pattern, step.region, step.wait, a.IsEnabled(step.group), s.ReceiveName(step))
            record.id := this.StepId("blockStep", step)
            reply.Push(record)
        }
        for index, group in a.groups {
            reply.Push(this.Record("blockGroup", index, group.name, group.parent, group.enabled, group.receiveMode, group.receives*))
            if stage := a.RoomStage(group) {
                record := this.Record("blockGroupRoom", index, stage)
                record.id := "blockGroupRoom/" group.name
                reply.Push(record)
            }
        }
        for index, item in a.tx.items
            reply.Push(this.Record("blockTransmit", index, item.name, item.owner, a.tx.modes[item.mode],
                item.source, item.region, item.value, item.stop))
        for index, rule in r.rules {
            r.programs.EnsureIds(rule)
            reply.Push(this.Record("blockRule", index, rule.name, rule.group, r.modes[rule.mode],
                r.actionTypes[rule.action], rule.target, rule.after, rule.enabled,
                r.programs.Has(rule) ? rule.program.Length : 0, rule.id, rule.action = 2 ? r.RuleSignalName(rule) : ""))
            for number, condition in rule.conditions {
                record := this.Record("blockCondition", index, number, (r.IsNegated(condition) ? "NOT · " : "") r.types[condition.kind],
                    condition.region, condition.value, condition.gate, condition.enabled, condition.kind)
                record.id := "blockCondition/" WolvesvilleJson.Dump([rule.id, condition.kind, condition.region,
                    condition.value, condition.gate, r.IsNegated(condition)])
                reply.Push(record)
            }
        }
        m.library.Refresh()
        for index, file in m.library.files
            reply.Push(this.Record("blockImage", index, file, m.library.sampleCounts[index]))
        for index, name in m.library.areas {
            area := r.regions[name]
            reply.Push(this.Record("blockRegion", index, name, area.x, area.y, area.w, area.h))
        }
        return reply
    }

    Table(id, control, columns, selected?) {
        if !IsSet(selected)
            selected := control.GetNext()
        reply := [this.Record("table", id, selected, columns*)]
        Loop control.GetCount() {
            row := A_Index
            cells := []
            Loop columns.Length
                cells.Push(control.GetText(row, A_Index))
            record := this.Record("row", id, "", cells*)
            if id = "rules" && row <= this.rules.rules.Length {
                rule := this.rules.rules[row]
                this.rules.programs.EnsureIds(rule)
                record.id := "row/rules/" rule.id
            }
            reply.Push(record)
        }
        return reply
    }

    Listbox(id, control, keys := []) {
        reply := [this.Record("table", id, control.Value, "")]
        items := control.items
        for index, name in items {
            record := this.Record("row", id, index <= keys.Length ? keys[index] : name, name)
            if id = "steps" && index <= this.macro.steps.Length
                record.id := this.StepId("row/steps", this.macro.steps[index])
            reply.Push(record)
        }
        return reply
    }

    StepId(kind, step) {
        return kind "/" WolvesvilleJson.Dump([step.stage, step.label, step.group, step.source, step.file,
            step.region, step.pattern, this.macro.setup.ReceiveName(step)])
    }

    Record(kind, values*) {
        static shape := Map(
            "page",            "page status",
            "state",           "status capturing message liveStatus boundTarget windowStatus canStart canPause canStop canBind canUnbind canOffscreen canRestore libraryStatus pickedPoint completedQuickCapture",
            "setupMissing",    "label region file",
            "setupIncomplete", "message",
            "monitorSnapshot", "sequence background",
            "monitorStep",     "scanKey stage stageName label enabled recognition",
            "monitorGroup",    "name active receive parent",
            "monitorRule",     "name group enabled",
            "monitorSignal",   "name active",
            "program",         "name action group ruleId index",
            "instruction",     "depth branch kind a b c x y blockId",
            "programTarget",   "index name",
            "signals",         "*values",
            "programRegions",  "*values",
            "inspector",       "kind index target",
            "field",           "fieldId kind label value hint",
            "check",           "fieldId checked label",
            "options",         "fieldId *values",
            "stage",           "index name",
            "blockStep",       "index stage label group source value region wait enabled receive",
            "blockGroup",      "index name parent enabled receiveMode *receives",
            "blockGroupRoom",  "index stage",
            "blockTransmit",   "index name owner mode source region value stop",
            "blockRule",       "index name group mode action target after enabled programLength ruleId outputSignal",
            "blockCondition",  "index number title region value gate enabled kind",
            "blockImage",      "index file sampleCount",
            "blockRegion",     "index name x y width height",
            "table",           "tableId selected *columns",
            "row",             "tableId key *cells")
        if shape[kind] is String
            shape[kind] := StrSplit(shape[kind], " ")
        names := shape[kind]
        fields := Map()
        for index, name in names {
            if SubStr(name, 1, 1) = "*" {
                items := []
                Loop Max(0, values.Length - index + 1)
                    items.Push(String(values[index + A_Index - 1]))
                fields[SubStr(name, 2)] := items
            } else if index <= values.Length
                fields[name] := String(values[index])
        }
        return {kind: kind, id: this.RecordId(kind, fields), fields: fields}
    }

    RecordId(kind, fields) {
        switch kind {
            case "blockRule", "program": return kind "/" fields.Get("ruleId", "empty")
            case "instruction": return kind "/" fields["blockId"]
            case "blockImage": return kind "/" fields["file"]
            case "field", "options": return kind "/" fields["fieldId"]
            case "check": return kind "/" WolvesvilleJson.Dump([fields["fieldId"], fields["label"]])
            case "table": return kind "/" fields["tableId"]
            case "row":
                table := fields["tableId"], cells := fields["cells"]
                key := fields["key"] || !cells.Length ? fields["key"]
                    : table = "windows" ? cells[4]
                    : table = "conditions" ? WolvesvilleJson.Dump(cells) : cells[1]
                return kind "/" WolvesvilleJson.Dump([table, key])
            case "monitorGroup", "monitorRule", "monitorSignal", "stage", "blockGroup", "blockTransmit", "blockRegion":
                return kind "/" fields["name"]
            case "setupMissing": return kind "/" WolvesvilleJson.Dump([fields["label"], fields["region"], fields["file"]])
            default: return kind
        }
    }
}

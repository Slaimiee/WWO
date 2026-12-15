class WolvesvilleActions {
    __New(rules) {
        this.rules := rules
        this.macro := rules.macro
        this.groups := []
        this.tx := WolvesvilleTransmit(this)
        this.phaseRegion := "phase"
        this.timeRegion := "timer"
        this.Load()
        this.ClearLive()
    }

    Load() {
        if this.macro.manager.studio && EnvGet("WOLVESVILLE_STUDIO_JSON") = "1" {
            this.hasConfig := true
            return
        }
        path := this.rules.path
        count := IniRead(path, "Groups", "Count", "")
        this.hasConfig := count != ""
        this.phaseRegion := IniRead(path, "Groups", "PhaseRegion", "phase")
        this.timeRegion := IniRead(path, "Groups", "TimeRegion", "timer")
        this.macro.interval := Integer(IniRead(path, "Groups", "Interval", "450"))
        this.macro.tolerance := Integer(IniRead(path, "Groups", "Tolerance", "8"))
        this.macro.background := IniRead(path, "Groups", "Background", "0") = "1"
        this.tx.Load(path)
        this.groups := []
        legacy := IniRead(path, "Transmit", "Count", "") = ""
        if !this.hasConfig {
            for pair in [["In-match", ""], ["Xạ thủ", "Gunner | Xạ thủ"],
                ["Mục sư", "Priest | Mục sư | Linh mục"], ["Sói", "Werewolf | Sói | Ma sói"]]
                this.LoadGroup(pair[1], 1, "", "", 1, pair[2], "role")
            return
        }
        roleRegion := IniRead(path, "Groups", "RoleRegion", "role")
        Loop Min(100, Max(0, Integer(count))) {
            section := "Group" A_Index
            roles := legacy ? IniRead(path, section, "Roles", "") : ""
            this.LoadGroup(IniRead(path, section, "Name", section),
                Integer(IniRead(path, section, "Enabled", "1")), IniRead(path, section, "Parent", ""),
                IniRead(path, section, "Receives", IniRead(path, section, "Gate", "")),
                Integer(IniRead(path, section, "ReceiveMode", "1")), roles, roleRegion,
                Integer(IniRead(path, section, "RoomStage", "0")))
        }
    }

    LoadGroup(name, enabled, parent, selected, mode, legacyRoles, roleRegion, roomStage := 0) {
        receives := selected ? StrSplit(selected, "|") : []
        if legacyRoles {
            signal := "Vai " name
            pattern := ""
            for alias in StrSplit(legacyRoles, "|") {
                alias := RegExReplace(Trim(alias), "([\\.^$|?*+(){}\[\]])", "\$1")
                pattern .= (pattern ? "|" : "") alias
            }
            this.tx.items.Push({name: signal, owner: "", source: 2, region: roleRegion,
                value: "i)^\s*(?:" pattern ")\s*$", mode: 2, stop: ""})
            receives.Push(signal)
            mode := 2
        }
        this.groups.Push({name: name, enabled: enabled, parent: parent, receives: receives, receiveMode: mode, roomStage: roomStage})
    }

    AddLegacySetupGroup() {
        for step in this.macro.steps {
            if step.group = "Bước tạm tắt" && !this.Find(step.group)
                this.LoadGroup(step.group, 0, "", "", 1, "", "")
        }
    }

    Write(path) {
        IniWrite(this.groups.Length, path, "Groups", "Count")
        IniWrite(this.phaseRegion, path, "Groups", "PhaseRegion")
        IniWrite(this.timeRegion, path, "Groups", "TimeRegion")
        IniWrite(this.macro.interval, path, "Groups", "Interval")
        IniWrite(this.macro.tolerance, path, "Groups", "Tolerance")
        IniWrite(this.macro.background ? 1 : 0, path, "Groups", "Background")
        for index, group in this.groups {
            section := "Group" index
            for key in ["Name", "Enabled", "Parent", "ReceiveMode"]
                IniWrite(group.%StrLower(key)%, path, section, key)
            IniWrite(this.RoomStage(group), path, section, "RoomStage")
            names := ""
            for signal in group.receives
                names .= (names ? "|" : "") signal
            IniWrite(names, path, section, "Receives")
        }
        this.tx.Write(path)
    }

    Names() {
        names := []
        for group in this.groups
            names.Push(group.name)
        return names
    }

    Find(name) {
        for index, group in this.groups
            if group.name = name
                return index
        return 0
    }

    GroupReceives(name, signal) {
        index := this.Find(name)
        if index
            for value in this.groups[index].receives
                if value = signal
                    return true
        return false
    }

    Build(window) {
        panel := this.pane := WolvesvillePane(window)
        panel.AddText("x30 y55 w375", "Nhóm và nhóm con")
        this.list := panel.AddListView("x30 y83 w375 h217 -Multi", ["Nhóm", "Nhóm cha", "Bật"])
        for column, width in [160, 135, 52]
            this.list.ModifyCol(column, width)
        this.list.OnEvent("ItemSelect", (control, row, selected) => selected && this.Select(row))
        panel.AddText("x430 y55 w379", "Receive • tick tín hiệu nhóm cần nhận")
        this.receive := panel.AddListView("x430 y83 w379 h217 Checked -Multi", ["Transmit"])
        this.receive.ModifyCol(1, 350)
        this.receiveChoices := ["OR · Bất kỳ tín hiệu", "AND · Tất cả tín hiệu", "Always Active", "None"]
        this.receiveMode := panel.AddDropDownList("x430 y311 w240 Choose1", this.receiveChoices)
        this.name := WolvesvilleEdit(panel, "x30 y313 w240", "Tên nhóm")
        this.enabled := panel.AddCheckbox("x283 y316 Checked", "Bật nhóm")
        this.parent := panel.AddDropDownList("x30 y354 w375", [])
        this.roomParent := panel.AddDropDownList("x430 y395 w379", this.RoomParentChoices())
        panel.AddButton("x430 y352 w156", "Quản lý Transmit").OnEvent("Click", (*) => this.ShowTransmit(true))
        panel.AddButton("x30 y395 w108", "+ Nhóm").OnEvent("Click", (*) => this.Select(0))
        panel.AddButton("x147 y395 w108", "Lưu nhóm").OnEvent("Click", ObjBindMethod(this, "Commit"))
        panel.AddButton("x264 y395 w108", "Xóa nhóm").OnEvent("Click", ObjBindMethod(this, "Delete"))
        WolvesvilleLine(panel, 30, 445, 779)
        panel.AddText("x30 y465", "Quét Transmit (ms)")
        this.interval := WolvesvilleEdit(panel, "x175 y461 w80 Number Limit4", "450", this.macro.interval)
        panel.AddText("x280 y465", "Sai lệch màu (0–80)")
        this.tolerance := WolvesvilleEdit(panel, "x424 y461 w80 Number Limit2", "8", this.macro.tolerance)
        this.background := panel.AddCheckbox("x30 y497 w398", "Chạy ngầm · không chiếm chuột")
        this.background.Value := this.macro.background
        panel.AddButton("x522 y460 w122", "Lưu thiết lập").OnEvent("Click", ObjBindMethod(this, "SaveSettings"))
        this.status := panel.AddText("x30 y516 w779 r3", "")
        this.Refresh()
        this.Select(0)
    }

    ShowTransmit(show) {
        if show {
            if !this.tx.HasOwnProp("pane")
                this.tx.Build(this.macro.manager.gui)
            this.pane.Show(false)
            this.tx.pane.Show()
            this.tx.Refresh()
            this.tx.Select(0)
        } else {
            received := this.CheckedSignals()
            if this.tx.HasOwnProp("pane")
                this.tx.pane.Show(false)
            this.pane.Show()
            this.FillReceive(received)
        }
    }

    Refresh() {
        this.list.Delete()
        for group in this.groups
            this.list.Add("", group.name, group.parent, group.enabled ? "Có" : "–")
    }

    Select(index) {
        this.index := index
        group := index ? this.groups[index] : {name: "", enabled: 1, parent: "", receives: [], receiveMode: 1}
        this.name.Value := group.name
        this.enabled.Value := group.enabled
        this.receiveMode.Choose(group.receives.Length || group.receiveMode >= 3 ? group.receiveMode : 3)
        names := ["Không có nhóm cha"]
        for name in this.Names()
            names.Push(name)
        WolvesvilleFill(this.parent, names)
        this.parent.Choose(this.Find(group.parent) + 1)
        this.roomParent.Choose(this.RoomStage(group) + 1)
        this.FillReceive(group.receives)
        if !index
            this.list.Modify(0, "-Select")
    }

    RoomParentChoices() {
        choices := ["Không gán luồng phòng"]
        Loop 5
            choices.Push(this.macro.setup.stages[A_Index])
        return choices
    }

    RoomStage(group) {
        stage := group.HasOwnProp("roomStage") ? group.roomStage : 0
        return !group.parent && IsInteger(stage) && stage >= 1 && stage <= 5 ? stage : 0
    }

    FillReceive(selected) {
        chosen := Map()
        chosen.CaseSense := "Off"
        for name in selected
            chosen[name] := true
        this.receive.Delete()
        for name in this.rules.SignalNames()
            this.receive.Add(chosen.Has(name) ? "Check" : "", name)
    }

    CheckedSignals() {
        names := []
        row := 0
        while row := this.receive.GetNext(row, "Checked")
            names.Push(this.receive.GetText(row, 1))
        return names
    }

    Commit(*) {
        name := Trim(this.name.Value)
        parent := this.parent.Value > 1 ? this.parent.Text : ""
        roomStage := Max(0, this.roomParent.Value - 1)
        receives := this.CheckedSignals()
        mode := this.receiveMode.Value
        if mode >= 3
            receives := []
        else if !receives.Length {
            this.status.Text := "Chọn ít nhất một tín hiệu hoặc dùng Always Active / None."
            return
        }
        oldName := this.index ? this.groups[this.index].name : ""
        updated := this.rules.rules.Clone()
        originalGroups := this.groups
        originalItems := this.tx.items
        try {
            found := this.Find(name)
            if !name || InStr(name, "|") || (found && found != this.index)
                throw Error("Nhập tên nhóm chưa dùng và không chứa dấu |.")
            if parent && roomStage
                throw Error("Chọn một cấp cha: Nhóm cha hoặc Luồng phòng cha.")
            if oldName && oldName != name && this.UsedBySetup(oldName)
                throw Error("Bỏ gán tên nhóm trong Set up trước khi đổi tên.")
            ancestor := parent
            Loop this.groups.Length + 1 {
                if !ancestor
                    break
                if ancestor = name || ancestor = oldName
                    throw Error("Nhóm cha không thể là chính nhóm này hay một nhóm con của nó.")
                index := this.Find(ancestor)
                ancestor := index ? this.groups[index].parent : ""
            }
            for signal in receives {
                if this.rules.IsRuleSignal(signal, oldName ? oldName : name)
                    throw Error("Receive cần tín hiệu từ một nhóm khác hoặc một Transmit độc lập.")
                for item in this.tx.items
                    if item.name = signal && item.owner && (item.owner = oldName || item.owner = name)
                        throw Error("Receive cần tín hiệu từ một nhóm khác hoặc một Transmit độc lập.")
            }
            group := {name: name, enabled: this.enabled.Value, parent: parent, receives: receives,
                receiveMode: this.receiveMode.Value, roomStage: roomStage}
            groups := this.groups.Clone()
            items := this.tx.items.Clone()
            if this.index {
                groups[this.index] := group
                for index, child in groups
                    if child.parent = oldName {
                        groups[index] := child.Clone()
                        groups[index].parent := name
                    }
                for index, rule in updated
                    if rule.group = oldName {
                        updated[index] := rule.Clone()
                        updated[index].group := name
                    }
                for index, item in items
                    if item.owner = oldName {
                        items[index] := item.Clone()
                        items[index].owner := name
                    }
            } else {
                groups.Push(group)
            }
            this.groups := groups
            this.tx.items := items
            this.rules.Save(updated)
            this.rules.rules := updated
            this.Refresh()
            this.Select(0)
            this.rules.Refresh()
            this.status.Text := "Đã lưu " name "."
        } catch as err {
            this.groups := originalGroups
            this.tx.items := originalItems
            this.status.Text := err.Message
        }
    }

    UsedBySetup(name) {
        for step in this.macro.steps
            if step.group = name
                return true
        return false
    }

    Delete(*) {
        if !this.index {
            this.status.Text := "Chọn nhóm cần xóa."
            return
        }
        selected := this.groups[this.index]
        name := selected.name
        parent := selected.parent
        oldGroups := this.groups
        oldItems := this.tx.items
        oldSteps := this.macro.steps
        try {
            groups := this.ReassignMembers(oldGroups, "parent", name, parent)
            if !parent && (roomStage := this.RoomStage(selected))
                for index, child in oldGroups
                    if child.parent = name
                        groups[index].roomStage := roomStage
            groups.RemoveAt(this.index)
            rules := this.ReassignMembers(this.rules.rules, "group", name, parent)
            steps := this.ReassignMembers(oldSteps, "group", name, parent)
            ; A parent can receive these signals. Keep them independent of that receiver.
            this.tx.items := this.ReassignMembers(oldItems, "owner", name, "")
            this.groups := groups
            this.macro.setup.Save(steps)
            this.rules.Save(rules)
        } catch as err {
            this.groups := oldGroups
            this.tx.items := oldItems
            this.macro.setup.steps := this.macro.steps := oldSteps
            this.status.Text := err.Message
            return
        }
        this.rules.rules := rules
        this.Select(0)
        this.Refresh()
        this.rules.Refresh()
        this.macro.setup.Refresh()
        this.status.Text := "Đã xóa nhóm “" name "”. Nhóm con, luật và bước Set up được chuyển lên "
            (parent ? "nhóm “" parent "”" : "cấp gốc") ". Tín hiệu do nhóm phát được giữ độc lập."
    }

    ReassignMembers(items, property, from, to) {
        updated := items.Clone()
        for index, item in items
            if item.%property% = from {
                updated[index] := item.Clone()
                updated[index].%property% := to
            }
        return updated
    }

    SaveSettings(*) {
        interval := this.interval.Value
        tolerance := this.tolerance.Value
        if !IsInteger(interval) || interval < 150 || interval > 5000 {
            this.status.Text := "Khoảng quét phải từ 150 đến 5000 ms."
            return
        }
        if !IsInteger(tolerance) || tolerance < 0 || tolerance > 80 {
            this.status.Text := "Sai lệch màu phải từ 0 đến 80."
            return
        }
        originalInterval := this.macro.interval
        originalTolerance := this.macro.tolerance
        originalBackground := this.macro.background
        this.macro.interval := Integer(interval)
        this.macro.tolerance := Integer(tolerance)
        this.macro.background := !!this.background.Value
        try {
            this.rules.Save()
            this.macro.UpdateControls()
            this.status.Text := "Đã lưu thiết lập quét Transmit."
        } catch as err {
            this.macro.interval := originalInterval
            this.macro.tolerance := originalTolerance
            this.macro.background := originalBackground
            this.status.Text := err.Message
        }
    }

    Reset() {
        this.tx.Reset()
        this.ClearLive()
    }

    ClearLive() {
        this.clock := {phase: "", time: -1, observed: 0}
        this.live := Map()
        this.live.CaseSense := "Off"
        this.signalError := ""
    }

    Update(hwnd, client, cache) {
        this.ClearLive()
        phase := this.TryText(this.phaseRegion, hwnd, client, cache)
        if phase {
            this.clock := this.ParseClock(phase.lines, phase.observed)
            if this.clock.phase && this.clock.time < 0 {
                timer := this.TryText(this.timeRegion, hwnd, client, cache)
                if timer && timer.lines.Length = 1 {
                    this.clock.time := this.ParseSeconds(timer.lines[1])
                    this.clock.observed := timer.observed
                }
            }
        }
    }

    TryText(name, hwnd, client, cache) {
        if !name || !this.rules.regions.Has(name)
            return 0
        try return this.rules.ReadText(name, hwnd, client, cache)
        catch as err {
            this.signalError := name " — " err.Message
            return 0
        }
    }

    IsEnabled(name) {
        return this.CheckActivation(name, false)
    }

    IsActive(name) {
        return this.CheckActivation(name, true)
    }

    CanActivate(name) => this.CheckActivation(name, true, true)

    WaitReason(name) {
        Loop this.groups.Length + 1 {
            if !name
                return ""
            index := this.Find(name)
            if !index
                return "Không tìm thấy nhóm " name
            group := this.groups[index]
            if !group.enabled || group.receiveMode = 4
                return "Nhóm " group.name " đã tắt"
            if group.receiveMode <= 2 && group.receives.Length {
                missing := ""
                count := 0
                for signal in group.receives {
                    if this.live.Has(signal)
                        count += 1
                    else
                        missing .= (missing ? ", " : "") signal
                }
                if !count || (group.receiveMode = 2 && count < group.receives.Length)
                    return "Nhóm " group.name (group.receiveMode = 2 ? " cần đủ tín hiệu " : " cần một trong các tín hiệu ") missing
            }
            name := group.parent
        }
        return "Quan hệ nhóm cha bị vòng lặp"
    }

    CheckActivation(name, checkReceive, allowWaiting := false) {
        Loop this.groups.Length {
            if !name
                return true
            index := this.Find(name)
            if !index
                return false
            group := this.groups[index]
            if !group.enabled
                return false
            if checkReceive && group.receiveMode = 4
                return false
            if checkReceive && !allowWaiting && group.receiveMode <= 2 && group.receives.Length {
                matches := 0
                for signal in group.receives
                    if this.live.Has(signal)
                        matches += 1
                if !matches || (group.receiveMode = 2 && matches != group.receives.Length)
                    return false
            }
            name := group.parent
        }
        return !name
    }


    ParseClock(lines, observed) {
        clock := {phase: "", time: -1, observed: observed}
        ; Wolvesville displays the countdown alone at night.
        if lines.Length = 1 && RegExMatch(lines[1], "i)^\s*\d{1,3}\s*s\s*$")
            return {phase: "Night", time: this.ParseSeconds(lines[1]), observed: observed}
        for line in lines {
            if !RegExMatch(line, "i)^\s*(Night|Discussion|Voting)\b(?:\s+time\b)?\s*(.*)$", &heading)
                continue
            remainder := Trim(heading[2], " :–—-[]()`t")
            seconds := this.ParseSeconds(remainder)
            if clock.phase && clock.phase != heading[1]
                return {phase: "", time: -1, observed: observed}
            clock.phase := StrTitle(heading[1])
            if seconds >= 0
                clock.time := seconds
        }
        if clock.phase && clock.time < 0 {
            for line in lines {
                if !RegExMatch(line, "i)^\s*\d{1,3}\s*s\s*$")
                    continue
                seconds := this.ParseSeconds(line)
                if clock.time >= 0 && clock.time != seconds {
                    clock.time := -1
                    break
                }
                clock.time := seconds
            }
        }
        return clock
    }

    ParseSeconds(text) {
        if RegExMatch(text, "i)^\s*(?:(\d{1,2})\s*:\s*)?(\d{1,3})\s*(?:secs?|s|giây)?\s*$", &time)
            return (time[1] ? Integer(time[1]) * 60 : 0) + Integer(time[2])
        return -1
    }

    ParsePhaseTest(text) {
        if !RegExMatch(text, "i)^\s*(Night|Discussion|Voting)(?:\s*(>=|<=|=|>|<)\s*(\d{1,3}))?\s*$", &query)
            throw Error("Nhập Night, Discussion hoặc Voting, ví dụ Voting > 5.")
        return query
    }

    TestPhase(text) {
        query := this.ParsePhaseTest(text)
        if this.clock.phase != query[1]
            return false
        if !query[2]
            return true
        seconds := this.clock.time
        if seconds < 0
            return false
        limit := Integer(query[3])
        switch query[2] {
            case ">": return seconds > limit
            case "<": return seconds < limit
            case ">=": return seconds >= limit
            case "<=": return seconds <= limit
            case "=": return seconds = limit
        }
    }

    Report(includeClock := true) {
        active := ""
        for group in this.groups
            if this.IsActive(group.name)
                active .= (active ? ", " : "") group.name
        timer := this.clock.phase ? this.clock.phase (this.clock.time >= 0 ? " " this.clock.time "s" : "") : "chưa đọc được"
        live := ""
        for name, value in this.live
            live .= (live ? ", " : "") name
        this.macro.liveStatus.Text := (includeClock ? "Timer " timer " | " : "")
            . "Nhóm " (active ? active : "–") (live ? " | Tín hiệu " live : "") (this.signalError ? " | " this.signalError : "")
    }
}


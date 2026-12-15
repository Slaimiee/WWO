class WolvesvillePrograms {
    __New(rules) {
        this.rules := rules
        this.expressions := WolvesvilleExpressions()
        this.Reset()
    }

    Reset() {
        if this.HasOwnProp("active")
            this.Cancel()
        this.active := Map()
        this.pulses := Map()
        this.pulses.CaseSense := "Off"
        this.variables := Map()
        this.variables.CaseSense := "Off"
    }

    Cancel() {
        for index, program in this.active
            for id, session in program.threads
                this.Finish(index, session)
        this.active.Clear()
        this.pulses.Clear()
    }

    Has(rule) {
        return rule.HasOwnProp("program") && rule.program.Length
    }

    static NewId(prefix) {
        data := Buffer(16)
        if DllCall("ole32\CoCreateGuid", "Ptr", data, "Int") != 0
            throw Error("Không thể tạo ID cho workspace.")
        result := prefix "-"
        Loop 16
            result .= Format("{:02x}", NumGet(data, A_Index - 1, "UChar"))
        return result
    }

    EnsureIds(rule) {
        if !rule.HasOwnProp("id")
            rule.id := WolvesvillePrograms.NewId("rule")
        if this.Has(rule)
            for item in rule.program
                if !item.HasOwnProp("id")
                    item.id := WolvesvillePrograms.NewId("block")
    }

    Compile(instructions) {
        if instructions.Length > 100
            throw Error("Mỗi chương trình chứa tối đa 100 khối.")
        roots := []
        parents := []
        for item in instructions {
            if item.depth < 0 || item.depth > 8 || item.depth > parents.Length
                throw Error("Cấu trúc khối lồng nhau không hợp lệ.")
            this.Validate(item)
            block := {kind: item.kind, a: item.a, b: item.b, c: item.c, children: [], other: [],
                anchor: item.HasOwnProp("x") && item.x != "", id: item.HasOwnProp("id") ? item.id : "block-" A_Index}
            if !item.depth {
                if item.branch
                    throw Error("Nhánh Nếu không phải nằm trong một khối Nếu.")
                roots.Push(block)
            } else {
                parent := parents[item.depth]
                if !RegExMatch(parent.kind, "^(repeat|ifSignal|ifCompare|ifExpr|ifElse|ifNumber|ifText|forever|every|while|count|each|when|onSignal)$")
                    throw Error("Chỉ khối Nếu và Lặp lại có thể chứa khối con.")
                if item.branch && !RegExMatch(parent.kind, "^(ifSignal|ifCompare|ifElse)$")
                    throw Error("Nhánh Nếu không phải nằm trong một khối Nếu.")
                (item.branch ? parent.other : parent.children).Push(block)
            }
            parents.Length := item.depth
            parents.Push(block)
        }
        return roots
    }

    Validate(item) {
        for value in [item.a, item.b, item.c] {
            if RegExMatch(value, "[\r\n]") || StrLen(value) > 4000
                throw Error("Mỗi giá trị khối nằm trên một dòng, tối đa 4000 ký tự.")
            if SubStr(value, 1, 1) = "@"
                this.expressions.Parse(value)
        }
        switch item.kind {
            case "repeat", "wait":
                this.ValidateNumber(item.a)
                if IsInteger(item.a) {
                    low := item.kind = "repeat" ? 1 : 0
                    high := item.kind = "repeat" ? 100 : 60000
                    if item.a < low || item.a > high
                        throw Error(item.kind = "repeat" ? "Số lần lặp phải từ 1 đến 100." : "Thời gian chờ phải từ 0 đến 60000 ms.")
                }
            case "ifSignal", "waitSignal", "emit", "onSignal":
                if Trim(item.a) = ""
                    throw Error("Nhập tên tín hiệu cho khối.")
            case "set", "add", "count", "each":
                if !RegExMatch(item.a, "^[A-Za-z_][A-Za-z0-9_]{0,31}$") || item.a = "elapsed"
                    throw Error("Tên biến dùng chữ, số, dấu _ và không trùng elapsed.")
                if item.kind = "add" || item.kind = "count"
                    this.ValidateNumber(item.b)
                if item.kind = "count" && this.expressions.Parse(item.c).kind != "r"
                    throw Error("Khối đếm cần giới hạn và bước tăng.")
            case "ifCompare":
                this.ValidateNumber(item.a)
                this.ValidateNumber(item.c)
                if !RegExMatch(item.b, "^(?:=|!=|>|>=|<|<=)$")
                    throw Error("Chọn toán tử so sánh số.")
            case "waitSeconds", "every":
                this.ValidateNumber(item.a)
            case "while", "untilExpr", "when", "ifExpr", "ifElse", "ifNumber", "ifText":
                condition := this.expressions.Parse(item.a)
                if !RegExMatch(condition.kind, "^[bjc!sv]$")
                    throw Error("Khe điều kiện cần biểu thức đúng/sai.")
            case "action":
                if !RegExMatch(item.a, "^(?:|click|swipe)$")
                    throw Error("Kiểu thao tác khối không hợp lệ.")
                if item.a
                    this.ValidatePoint(item.b)
                if item.a = "swipe"
                    this.ValidatePoint(item.c)
            case "typeText":
                content := this.expressions.Parse(item.a)
                if content.kind != "t" || Trim(content.value) = "" || StrLen(content.value) > 1000 || RegExMatch(content.value, "[\x00-\x1f\x7f]")
                    throw Error("Nhập nội dung một dòng, tối đa 1000 ký tự.")
            case "key":
                if !RegExMatch(item.a, "i)^[a-z0-9]$")
                    throw Error("Nhập một phím chữ A–Z hoặc số 0–9.")
                if item.b && !RegExMatch(item.b, "i)^[a-z][a-z0-9_-]{0,39}$")
                    throw Error("Chọn tên vùng nhập chữ.")
                if item.c && (!item.b || item.c != "enter")
                    throw Error("Chỉ gửi Enter sau khi đã chọn vùng nhập chữ.")
            case "wolfChat":
                if !RegExMatch(item.a, "i)^[a-z][a-z0-9_-]{0,39}$")
                    throw Error("Chọn vùng ô nhập chat.")
                for file in [item.b, item.c]
                    if !RegExMatch(file, "i)^[a-z0-9_-]+\.png$")
                        throw Error("Chọn ảnh PNG cho cặp đôi và vai Sói.")
            case "log", "stop", "forever", "break":
            default: throw Error("Kiểu khối không hợp lệ.")
        }
    }

    ValidatePoint(value) {
        point := this.expressions.Parse(value)
        if point.kind != "p"
            throw Error("Click và Swipe cần tọa độ X, Y.")
        for operand in point.operands
            if !RegExMatch(operand.kind, "^[nev]$")
                throw Error("X và Y phải là biểu thức số.")
    }

    ValidateNumber(value) {
        if SubStr(value, 1, 1) = "@" {
            this.expressions.Parse(value)
            return
        }
        if !RegExMatch(value, "^(?:-?\d{1,9}|\$[A-Za-z_][A-Za-z0-9_]{0,31})$")
            throw Error("Nhập số nguyên hoặc tham chiếu biến như $dem.")
    }

    Begin(index, rule, action, payload, signature) {
        threads := Map()
        lane := []
        for block in this.Compile(rule.program) {
            if block.anchor && lane.Length {
                threads[threads.Count + 1] := this.Thread(lane, rule, action, payload)
                lane := []
            }
            lane.Push(block)
        }
        if lane.Length
            threads[threads.Count + 1] := this.Thread(lane, rule, action, payload)
        order := []
        for number, thread in threads {
            thread.stackId := "stack-" thread.stack[1].blocks[1].id
            order.Push(number)
        }
        this.active[index] := {rule: rule, action: action, threads: threads, order: order, failed: false}
    }

    Thread(blocks, rule, action, payload) {
        return {rule: rule, action: action, payload: payload, stack: [{blocks: blocks, pc: 1, remaining: 1}],
            start: A_TickCount, wake: 0, events: Map(), finished: false}
    }

    ApplyPulses() {
        for name, pulse in this.pulses.Clone()
            if A_TickCount >= pulse.until
                this.pulses.Delete(name)
            else
                this.rules.actions.live[name] := pulse.value
    }

    Emit(name, action?) {
        if !IsSet(action)
            action := {seat: 0, seats: Map(), slot: "", signal: "", deadline: 0x7FFFFFFFFFFFFFFF}
        this.pulses[name] := {until: A_TickCount + Max(900, this.rules.macro.interval * 3), value: action}
        this.rules.actions.live[name] := action
    }

    RunSlice(index, hwnd, client, cache, allowInput) {
        program := this.active[index]
        if !this.rules.actions.IsActive(program.rule.group) {
            for id, session in program.threads
                this.Finish(index, session)
            this.active.Delete(index)
            return "failed"
        }
        if !this.rules.macro.background && !WinActive(hwnd)
            return "waiting"
        outcome := "waiting"
        Loop program.order.Length {
            id := program.order[1]
            session := program.threads[id]
            program.order.RemoveAt(1)
            program.order.Push(id)
            if A_TickCount < session.wake
                continue
            try outcome := this.Advance(index, session, hwnd, client, cache, allowInput)
            catch as err {
                this.rules.macro.ScanCheckpoint()
                this.Finish(index, session)
                program.failed := true
                this.rules.macro.message.Text := "Khối " session.rule.name " — " err.Message
                this.rules.ScanRule(session.rule, "error", err.Message)
            }
            if session.finished {
                program.order.Pop()
                program.threads.Delete(id)
            }
            break
        }
        if program.threads.Count
            return outcome
        this.active.Delete(index)
        if !program.failed
            this.rules.completed[program.rule.name] := program.action.slot
        return program.failed ? "failed" : ""
    }

    Advance(index, session, hwnd, client, cache, allowInput) {
        global studioBridge
        Loop 12 {
            this.rules.macro.ScanCheckpoint()
            if !session.stack.Length {
                this.Finish(index, session)
                return ""
            }
            frame := session.stack[session.stack.Length]
            if frame.pc > frame.blocks.Length {
                if frame.HasOwnProp("loop") && frame.loop {
                    session.stack.Pop()
                    continue
                }
                frame.remaining -= 1
                if frame.remaining > 0
                    frame.pc := 1
                else
                    session.stack.Pop()
                continue
            }
            node := frame.blocks[frame.pc]
            if !allowInput && (node.kind = "key" || node.kind = "typeText" || node.kind = "wolfChat"
                || (node.kind = "action" && session.rule.action != 2))
                return "waiting"
            frame.pc += 1
            if IsSet(studioBridge) {
                if session.HasOwnProp("activeBlock") && session.activeBlock != node.id
                    this.ReportBlock(index, session, session.activeBlock, "left")
                if !session.HasOwnProp("activeBlock") || session.activeBlock != node.id
                    this.ReportBlock(index, session, node.id, "entered")
                session.activeBlock := node.id
            }
            switch node.kind {
                case "wait", "waitSeconds":
                    session.wake := A_TickCount + Max(0, Min(60000, this.Number(node.a, session) * (node.kind = "wait" ? 1 : 1000)))
                    return "waiting"
                case "waitSignal", "untilExpr":
                    ready := node.kind = "waitSignal" ? this.rules.actions.live.Has(node.a) : this.Value(node.a, session)
                    if !ready {
                        frame.pc -= 1
                        return "waiting"
                    }
                case "emit": this.Emit(node.a)
                case "set": this.variables[node.a] := this.Value(node.b, session)
                case "add":
                    this.variables[node.a] := Max(-999999999, Min(999999999,
                        this.Numeric(this.variables.Get(node.a, 0)) + this.Number(node.b, session)))
                case "repeat":
                    count := Min(100, this.Number(node.a, session))
                    if count > 0 && node.children.Length
                        session.stack.Push({blocks: node.children, pc: 1, remaining: count, breakable: true})
                case "forever", "every", "while", "count", "each", "when", "onSignal":
                    if this.LoopBlock(node, frame, session)
                        return session.wake > A_TickCount ? "waiting" : "yielded"
                case "break":
                    Loop session.stack.Length {
                        loopIndex := session.stack.Length - A_Index + 1
                        inner := session.stack[loopIndex]
                        if (inner.HasOwnProp("loop") && inner.loop) || inner.HasOwnProp("breakable") {
                            session.stack.Length := loopIndex - 1
                            if inner.HasOwnProp("loop") {
                                parent := session.stack[loopIndex - 1]
                                parent.pc += 1
                                session.events.Delete(inner.key)
                            }
                            break
                        }
                    }
                case "ifSignal", "ifCompare", "ifExpr", "ifElse", "ifNumber", "ifText":
                    match := node.kind = "ifSignal" ? this.rules.actions.live.Has(node.a)
                        : node.kind = "ifCompare" ? this.Compare(this.Value(node.a, session), node.b, this.Value(node.c, session))
                        : this.Value(node.a, session)
                    branch := match ? node.children : node.other
                    if branch.Length
                        session.stack.Push({blocks: branch, pc: 1, remaining: 1})
                case "action":
                    rule := session.rule
                    if rule.action = 4
                        throw Error("Chọn một hành động trong luật trước khi dùng khối Hành động của luật.")
                    excluded := rule.exclude ? this.rules.completed.Get(rule.after, "") : ""
                    now := this.rules.Evaluate(rule, hwnd, client, cache, excluded)
                    if !now || now.slot != session.action.slot || now.signal != session.action.signal
                        throw Error("Điều kiện hoặc mục tiêu của luật đã thay đổi.")
                    if node.a {
                        if rule.action != 1 || !this.rules.PerformGesture(rule, now, node.a, this.Value(node.b, session),
                            node.a = "swipe" ? this.Value(node.c, session) : 0, hwnd, client)
                            throw Error("Tọa độ phải nằm trong vùng bấm mà luật đã xác nhận.")
                        return "yielded"
                    }
                    if rule.action = 2 {
                        this.Emit(this.rules.RuleSignalName(rule), now)
                    } else {
                        payload := rule.action = 3 ? this.rules.ChatPayload(now) : ""
                        if payload != session.payload || !this.rules.PerformAction(rule, now, payload, hwnd, client)
                            throw Error("Hành động của luật hiện chưa thực hiện được.")
                        return "yielded"
                    }
                case "wolfChat":
                    if !this.SendWolfSeats(node, session, hwnd, client, cache) {
                        frame.pc -= 1
                        return "waiting"
                    }
                    this.rules.nextAction := A_TickCount + 650
                    return "yielded"
                case "typeText", "key":
                    macro := this.rules.macro
                    acceptsBackground := node.kind = "key"
                    if !macro.manager.CheckBinding() || macro.manager.bound.hwnd != hwnd
                        || (!macro.background && !WinActive(hwnd)) || (macro.background && !acceptsBackground)
                        throw Error(acceptsBackground ? "Không thể gửi phím đến cửa sổ đã khóa."
                            : "Khối Nhập dữ liệu cần cửa sổ đã khóa ở phía trước.")
                    rule := session.rule
                    excluded := rule.exclude ? this.rules.completed.Get(rule.after, "") : ""
                    now := this.rules.Evaluate(rule, hwnd, client, cache, excluded)
                    if !now || now.slot != session.action.slot || now.signal != session.action.signal || A_TickCount >= now.deadline
                        || (!macro.background && !WinActive(hwnd))
                        throw Error("Điều kiện nhập dữ liệu hoặc cửa sổ đích đã thay đổi.")
                    macro.ScanCheckpoint()
                    if !macro.CanSendMatchInput(hwnd) {
                        frame.pc -= 1
                        return "waiting"
                    }
                    if node.kind = "key" {
                        if !macro.manager.CheckBinding() || macro.manager.bound.hwnd != hwnd || WinGetMinMax(hwnd) = -1
                            throw Error("Cửa sổ đã khóa không còn nhận được phím.")
                        if node.b {
                            if !this.EnterCharacter(node, session, hwnd, client) {
                                frame.pc -= 1
                                return "waiting"
                            }
                            this.rules.nextAction := A_TickCount + 650
                            return "yielded"
                        }
                        key := "{" StrLower(node.a) "}"
                        if WinActive(hwnd)
                            SendEvent(key)
                        else if macro.background
                            ControlSend(key, , macro.KeyTarget(hwnd))
                        else
                            throw Error("Cửa sổ đã khóa không còn ở phía trước.")
                        macro.message.Text := "Đã gửi phím " StrUpper(node.a) " theo luật " rule.name "."
                        this.rules.ScanRule(rule, "done", "Đã gửi phím " StrUpper(node.a))
                    } else if WinActive(hwnd)
                        SendText(this.expressions.Parse(node.a).value)
                    else
                        throw Error("Cửa sổ đã khóa không còn ở phía trước.")
                    this.rules.nextAction := A_TickCount + 650
                    return "yielded"
                case "log":
                    text := node.a
                    position := 1
                    while position := RegExMatch(text, "\$[A-Za-z_][A-Za-z0-9_]*", &part, position) {
                        value := String(this.Value(part[0], session))
                        text := SubStr(text, 1, position - 1) value SubStr(text, position + StrLen(part[0]))
                        position += StrLen(value)
                    }
                    this.rules.macro.message.Text := text
                case "stop":
                    this.Finish(index, session)
                    return ""
            }
        }
        return "yielded"
    }

    EnterCharacter(node, session, hwnd, client) {
        macro := this.rules.macro
        area := this.rules.ScreenArea(node.b, client)
        if !area
            throw Error("Thiếu vùng nhập chữ " node.b ".")
        if !session.HasOwnProp("focusedInput") || session.focusedInput != node.id {
            if !macro.ClickTarget(hwnd, area.x + area.w // 2, area.y + area.h // 2, true)
                return false
            session.focusedInput := node.id
            session.wake := A_TickCount + 150
            this.rules.nextAction := session.wake
            return false
        }
        if WinActive(hwnd) {
            SendText(node.a)
            if node.c = "enter"
                SendEvent("{Enter}")
        } else if macro.background {
            target := macro.KeyTarget(hwnd)
            ControlSendText(node.a, , target)
            if node.c = "enter"
                ControlSend("{Enter}", , target)
        } else
            throw Error("Cửa sổ đã khóa không còn ở phía trước.")
        session.DeleteProp("focusedInput")
        macro.message.Text := "Đã nhập " node.a " vào " node.b "."
        this.rules.ScanRule(session.rule, "done", macro.message.Text)
        return true
    }

    WolfChatSeats(node, hwnd, client, cache) {
        own := this.rules.SelfSeat(hwnd, client, cache)
        if !own
            return []
        ownWolf := this.rules.SeatHasImage(node.c, own, hwnd, client, cache)
        otherWolves := []
        Loop 16 {
            seat := A_Index
            if seat = own
                continue
            if !ownWolf && !this.rules.SeatHasImage(node.b, seat, hwnd, client, cache)
                continue
            if !this.rules.SeatHasImage(node.c, seat, hwnd, client, cache)
                continue
            if !ownWolf || this.rules.SeatHasImage(node.b, seat, hwnd, client, cache)
                return [seat]
            otherWolves.Push(seat)
        }
        for key in cache
            if InStr(key, "pending|seat-image|" node.c "|") = 1 || InStr(key, "pending|seat-image|" node.b "|") = 1
                return []
        if !otherWolves.Length
            return []
        otherWolves.InsertAt(1, own)
        return otherWolves
    }

    SendWolfSeats(node, session, hwnd, client, cache) {
        macro := this.rules.macro
        if this.rules.actions.clock.phase != "Discussion"
            throw Error("Đã hết pha thảo luận.")
        if !macro.manager.CheckBinding() || macro.manager.bound.hwnd != hwnd
            || (!macro.background && !WinActive(hwnd))
            throw Error("Không thể gửi số ô đến cửa sổ đã khóa.")
        area := this.rules.ScreenArea(node.a, client)
        if !area
            throw Error("Thiếu vùng ô nhập chat " node.a ".")
        if !session.HasOwnProp("wolfChat") {
            seats := this.WolfChatSeats(node, hwnd, client, cache)
            if !seats.Length {
                session.wake := A_TickCount + Max(250, macro.interval)
                return false
            }
            session.wolfChat := {seats: seats, index: 1, focused: false}
        }
        if !macro.CanSendMatchInput(hwnd)
            return false
        chat := session.wolfChat
        if !chat.focused {
            if !macro.ClickTarget(hwnd, area.x + area.w // 2, area.y + area.h // 2, true)
                return false
            chat.focused := true
            session.wake := A_TickCount + 150
            return false
        }
        seat := chat.seats[chat.index]
        if WinActive(hwnd) {
            SendText(String(seat))
            SendEvent("{Enter}")
        } else if macro.background {
            target := macro.KeyTarget(hwnd)
            ControlSendText(String(seat), , target)
            ControlSend("{Enter}", , target)
        } else
            return false
        this.rules.ScanRule(session.rule, "done", "Đã gửi ô " seat " vào chat")
        chat.index += 1
        if chat.index <= chat.seats.Length {
            chat.focused := false
            session.wake := A_TickCount + 300
            this.rules.nextAction := session.wake
            return false
        }
        session.DeleteProp("wolfChat")
        return true
    }

    Finish(index, session) {
        global studioBridge
        if IsSet(studioBridge) && session.HasOwnProp("activeBlock")
            this.ReportBlock(index, session, session.activeBlock, "left")
        session.finished := true
    }

    ReportBlock(index, session, id, state) {
        global studioBridge
        this.EnsureIds(session.rule)
        studioBridge.Publish("EVENT_BLOCK_ACTIVE", {programId: session.rule.id, stackId: session.stackId,
            blockId: id, state: state})
    }

    LoopBlock(node, frame, session) {
        key := ObjPtr(node)
        if !session.events.Has(key)
            session.events[key] := {index: 0, due: 0, wasTrue: false}
        state := session.events[key]
        switch node.kind {
            case "while":
                condition := !!this.Value(node.a, session)
                if condition = (node.b = "until") {
                    session.events.Delete(key)
                    return false
                }
            case "every":
                if !state.due {
                    state.due := A_TickCount + Max(1, Min(86400000, this.Number(node.a, session) * 1000))
                }
                if A_TickCount < state.due {
                    frame.pc -= 1
                    session.wake := state.due
                    return true
                }
                state.due := 0
            case "count":
                range := this.Value(node.c, session)
                step := this.Numeric(range[2])
                current := this.Number(node.b, session) + state.index * step
                end := this.Numeric(range[1])
                if !step || state.index >= 10000 || (step > 0 ? current > end : current < end) {
                    session.events.Delete(key)
                    return false
                }
                this.variables[node.a] := current
                state.index += 1
            case "each":
                list := this.Value(node.b, session)
                if !(list is Array)
                    throw Error("Khối với mỗi thành phần cần danh sách.")
                if state.index >= list.Length {
                    session.events.Delete(key)
                    return false
                }
                state.index += 1
                this.variables[node.a] := list[state.index]
            case "when", "onSignal":
                present := node.kind = "when" ? !!this.Value(node.a, session)
                    : this.rules.actions.live.Has(node.a)
                edge := present && !state.wasTrue
                state.wasTrue := present
                if !edge {
                    frame.pc -= 1
                    return true
                }
        }
        frame.pc -= 1
        session.stack.Push({blocks: node.children, pc: 1, loop: true, key: key})
        return !node.children.Length
    }

    Numeric(value) {
        if IsObject(value) || !IsNumber(value)
            throw Error("Giá trị phải là số.")
        return Integer(value)
    }

    Number(value, session) {
        return this.Numeric(this.Value(value, session))
    }

    Value(value, session) {
        if SubStr(value, 1, 1) = "@"
            return this.expressions.Eval(this.expressions.Parse(value), this, session)
        if value = "$elapsed"
            return Min(999999999, A_TickCount - session.start)
        if SubStr(value, 1, 1) = "$"
            return this.variables.Get(SubStr(value, 2), 0)
        return IsInteger(value) ? Integer(value) : value
    }

    Compare(left, operator, right) {
        switch operator {
            case "=": return left = right
            case "!=": return left != right
            case ">": return left > right
            case ">=": return left >= right
            case "<": return left < right
            case "<=": return left <= right
        }
    }
}

class StudioBridgeTransport {
    __New(manager, pipeName, pid) {
        if !RegExMatch(pipeName, "^WolvesvilleStudio-([0-9a-f]{32})$", &name) || pid < 1
            throw Error("Phiên kết nối Studio không hợp lệ.")
        this.manager := manager
        this.macro := manager.macro
        this.rules := this.macro.rules
        this.pid := pid
        this.session := name[1]
        this.pipe := -1
        this.buffer := Buffer(4194305)
        this.used := 0
        this.outbox := []
        this.queued := 0
        this.ready := false
        this.revision := 0
        this.sequence := 0
        this.runId := ""
        this.signalStates := Map()
        this.groupStates := Map()
        this.diagnostics := Map()
        this.lastScanReport := ""
        this.recorder := WolvesvilleRecorder(this)
        this.lastPing := A_TickCount
        this.pingId := ""
        this.lastBeat := A_TickCount
        this.poll := ObjBindMethod(this, "ReadPipe")
        SetTimer(this.poll, 25)
    }

    ReadPipe() {
        Critical()
        if !ProcessExist(this.pid) || A_TickCount - this.lastBeat >= (this.ready ? 5000 : 8000)
            ExitApp()
        if this.pipe = -1 {
            handle := DllCall("CreateFileW", "WStr", "\\.\pipe\WolvesvilleStudio-" this.session,
                "UInt", 0xC0000000, "UInt", 0, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
            if handle = -1
                return
            actual := 0
            if !DllCall("GetNamedPipeServerProcessId", "Ptr", handle, "UInt*", &actual) || actual != this.pid
                ExitApp()
            if !DllCall("SetNamedPipeHandleState", "Ptr", handle, "UInt*", 1, "Ptr", 0, "Ptr", 0)
                ExitApp()
            this.pipe := handle
            this.Queue("HELLO", {pid: DllCall("GetCurrentProcessId", "UInt")})
        }
        try {
            this.Flush()
            available := 0
            if !DllCall("PeekNamedPipe", "Ptr", this.pipe, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt*", &available, "Ptr", 0)
                ExitApp()
            if available {
                bytes := 0
                if !DllCall("ReadFile", "Ptr", this.pipe, "Ptr", this.buffer.Ptr + this.used,
                    "UInt", Min(available, this.buffer.Size - this.used), "UInt*", &bytes, "Ptr", 0)
                    ExitApp()
                this.used += bytes
                start := 0
                while this.used > start {
                    newline := DllCall("msvcrt\memchr", "Ptr", this.buffer.Ptr + start, "Int", 10,
                        "UPtr", this.used - start, "CDecl Ptr")
                    if !newline
                        break
                    length := newline - this.buffer.Ptr - start
                    if !length || !DllCall("MultiByteToWideChar", "UInt", 65001, "UInt", 8, "Ptr", this.buffer.Ptr + start,
                        "Int", length, "Ptr", 0, "Int", 0)
                        ExitApp()
                    this.Dispatch(WolvesvilleJson.Parse(StrGet(this.buffer.Ptr + start, length, "UTF-8")))
                    start += length + 1
                }
                if start {
                    this.used -= start
                    DllCall("msvcrt\memmove", "Ptr", this.buffer, "Ptr", this.buffer.Ptr + start, "UPtr", this.used, "CDecl Ptr")
                }
                if this.used = this.buffer.Size
                    ExitApp()
            }
            this.Flush()
            this.PublishState()
            if this.ready && !this.pingId && A_TickCount - this.lastPing >= 1000 {
                this.lastPing := A_TickCount
                this.pingId := Format("{:016x}{:016x}", this.lastPing, this.pid)
                this.Queue("HEARTBEAT", {}, , , this.pingId)
            }
            this.Flush()
        } catch {
            ExitApp()
        }
    }

    Queue(type, body, replyTo?, sequence?, id?) {
        message := {v: 1, type: type, sessionId: this.session, body: body}
        if IsSet(replyTo)
            message.replyTo := replyTo
        if IsSet(sequence)
            message.seq := sequence
        if IsSet(id)
            message.id := id
        text := WolvesvilleJson.Dump(message) Chr(10)
        bytes := StrPut(text, "UTF-8") - 1
        if bytes > 4194305 || this.queued + bytes > 8388610
            ExitApp()
        data := Buffer(bytes + 1)
        StrPut(text, data, "UTF-8")
        this.outbox.Push({data: data, size: bytes, offset: 0})
        this.queued += bytes
    }

    Flush() {
        while this.outbox.Length {
            item := this.outbox[1]
            written := 0
            if !DllCall("WriteFile", "Ptr", this.pipe, "Ptr", item.data.Ptr + item.offset,
                "UInt", item.size - item.offset, "UInt*", &written, "Ptr", 0)
                ExitApp()
            item.offset += written
            this.queued -= written
            if item.offset != item.size
                return
            this.outbox.RemoveAt(1)
        }
    }

    Dispatch(message) {
        if !(message is Map) || message["v"] != 1 || message["sessionId"] != this.session
            ExitApp()
        kind := message["type"]
        if kind = "HEARTBEAT_ACK" {
            if this.pingId && message["replyTo"] = this.pingId {
                this.pingId := ""
                this.lastBeat := A_TickCount
            }
            return
        }
        id := message["id"]
        body := message["body"]
        if kind = "HEARTBEAT" {
            this.lastBeat := A_TickCount
            this.Queue("HEARTBEAT_ACK", {}, id)
            return
        }
        try {
            if kind = "READY" && !this.ready {
                this.ready := true
                this.lastBeat := A_TickCount
                reply := {type: "READY"}
            } else if !this.ready
                throw Error("Phiên Studio chưa sẵn sàng.")
            else
                reply := this.HandleMessage(kind, body)
            this.Queue("ACK", reply, id)
        } catch as err {
            this.Queue("ERROR", {code: "BAD_MESSAGE", message: err.Message}, id)
        }
    }

    HandleMessage(kind, body) {
        if this.recorder.active && kind != "CMD_STOP_RECORD" && kind != "CONFIGURE_MATCH_REPORTS"
            throw Error("Dừng ghi bằng F10 trước khi thao tác trong Studio.")
        switch kind {
            case "CONFIGURE_MATCH_REPORTS":
                enabled := body.Get("enabled", 0)
                if enabled != WolvesvilleJson.True && enabled != WolvesvilleJson.False
                    throw Error("Thiết lập báo cáo trận cần giá trị enabled kiểu boolean.")
                this.macro.reports.Configure(enabled = WolvesvilleJson.True)
                return {type: "MATCH_REPORTS_CONFIGURED", enabled: enabled}
            case "CMD_START_RECORD": return this.recorder.Start(body.Get("captureText", WolvesvilleJson.False) == WolvesvilleJson.True)
            case "CMD_STOP_RECORD":
                this.recorder.Stop()
                return {type: "RECORD_STOPPED"}
            case "CMD_DISCARD_RECORD":
                this.recorder.Discard()
                return {type: "RECORD_DISCARDED"}
            case "TEST_OCR_IMAGE": return this.recorder.TestOcr(body)
            case "DELETE_IMAGE_SAMPLE":
                if this.macro.IsBusy()
                    throw Error("Dừng macro trước khi xóa ảnh mẫu.")
                for sample in this.macro.SamplePaths(body["file"])
                    if sample.number = body["number"] {
                        FileRecycle(sample.path)
                        library := this.macro.library
                        library.file.Value := body["file"]
                        library.status.Text := "Đã chuyển " sample.label " của " body["file"] " vào Thùng rác."
                        return {type: "IMAGE_SAMPLE_DELETED"}
                    }
                throw Error("Mẫu ảnh đã thay đổi. Hãy mở lại danh sách ảnh.")
            case "IMPORT_RECORD_FRAME": return this.recorder.Import(body)
            case "TEST_BLOCK":
                return this.ProbeBlock(body)
            case "READ_CONFIG":
                r := this.rules
                a := r.actions
                for rule in r.rules
                    r.programs.EnsureIds(rule)
                return {type: "CONFIG", config: {format: "studio-compat-1", rules: r.rules,
                    groups: a.groups, transmits: a.tx.items, regions: r.regions, setup: this.macro.steps,
                    scan: {interval: this.macro.interval, tolerance: this.macro.tolerance,
                        phaseRegion: a.phaseRegion, timeRegion: a.timeRegion, background: this.macro.background ? 1 : 0}}}
            case "VALIDATE_PROGRAM":
                return {type: "PROGRAM_VALID", program: this.CompileProgramTree(body["program"])}
            case "SAVE_PROGRAM":
                if this.macro.IsBusy()
                    throw Error("Dùng Lưu bản nháp khi macro đang chạy.")
                this.StoreProgram(this.CompileProgramTree(body["program"]), body["target"])
                return this.AuthoringView(this.View("program"))
            case "SYNC_CONFIG":
                if this.macro.IsBusy()
                    throw Error("Cần dừng macro trước khi nạp cấu hình.")
                config := this.NativeConfig(body["scenario"])
                revision := body["revision"]
                if Type(revision) != "Integer" || revision < 1 || revision < this.revision
                    throw Error("Revision cũ hơn cấu hình đã nạp.")
                r := this.rules
                a := r.actions
                r.rules := config.rules
                r.regions := config.regions
                a.groups := config.groups
                a.tx.items := config.transmits
                a.phaseRegion := config.scan.phaseRegion
                a.timeRegion := config.scan.timeRegion
                this.macro.interval := config.scan.interval
                this.macro.tolerance := config.scan.tolerance
                this.macro.background := config.scan.HasOwnProp("background") && config.scan.background = 1
                a.background.Value := this.macro.background
                this.macro.UpdateControls()
                this.macro.steps := this.macro.setup.steps := config.setup
                this.revision := revision
                r.Refresh()
                a.Refresh()
                a.Select(0)
                a.tx.Refresh()
                this.macro.setup.Refresh()
                this.macro.library.Refresh()
                return {type: "SYNCED", revision: revision, apply: "immediate"}
            case "GET_AUTHORING_VIEW":
                page := body["page"]
                return this.AuthoringView(this.AuthoringCommand(page = "state" ? "state" : "view", page))
            case "EDIT_AUTHORING_ITEM":
                return this.AuthoringView(this.AuthoringCommand("do", body["page"], body["action"],
                    body["index"], body["fields"], body["target"]))
            case "CMD_START":
                if !this.revision || body["revision"] != this.revision
                    throw Error("Cấu hình chưa được đồng bộ.")
                this.macro.Start()
                if this.macro.state != "running"
                    throw Error(this.macro.message.Text)
                this.runId := Format("{:016x}{:016x}", A_TickCount, DllCall("GetCurrentProcessId", "UInt"))
                this.lastState := ""
            case "CMD_STOP": this.macro.RequestStop()
            case "CMD_PAUSE":
                if !body.Has("paused") || (this.macro.state = "paused") != (body["paused"] == WolvesvilleJson.True)
                    this.macro.Pause()
            default: throw Error("Loại gói Studio chưa được hỗ trợ: " kind)
        }
        return {type: "STATE", state: this.macro.state, runId: this.macro.state = "idle" ? WolvesvilleJson.Null : this.runId}
    }

    RecordEvent(type, body) {
        this.sequence += 1
        this.Queue(type, body, , this.sequence)
    }

    ProbeBlock(body) {
        if this.macro.IsBusy() || !this.manager.CheckBinding() || this.manager.hidden
            throw Error("Dừng macro và khóa cửa sổ để thử khối.")
        hwnd := this.manager.bound.hwnd
        if this.macro.background
            return this.ProbeActiveBlock(body, hwnd)
        if body.Get("activate", WolvesvilleJson.True) == WolvesvilleJson.True
            WinActivate(hwnd)
        else if !WinActive(hwnd)
            throw Error("Cửa sổ đã khóa không còn ở phía trước.")
        if !WinWaitActive(hwnd, , 2)
            throw Error("Không thể đưa cửa sổ đã khóa ra trước.")
        return this.ProbeActiveBlock(body, hwnd)
    }

    ProbeActiveBlock(body, hwnd) {
        client := this.macro.ClientArea(hwnd)
        cache := Map()
        r := this.rules
        tx := r.actions.tx
        kind := body["kind"]
        if kind = "region"
            return this.PreviewRegion(body["region"], hwnd, client, cache)
        if kind = "step" {
            index := body["row"]
            step := this.macro.steps[index]
            samples := step.source = 1 ? this.macro.LoadSamples(step.file) : []
            if step.source = 1 && !samples.Length
                throw Error("Chưa có ảnh " step.file ".")
            area := this.macro.background ? client : this.macro.VisibleClient(hwnd)
            found := area ? this.macro.setup.Find(index, hwnd, area, client, cache, samples) : 0
            if found && body.Get("execute", WolvesvilleJson.False) == WolvesvilleJson.True {
                if step.wait
                    return {type: "TEST_RESULT", matched: WolvesvilleJson.True, message: "Đã khớp. Bước đang bật Chỉ chờ nên không bấm."}
                if !this.macro.setup.ClickMatch(step, hwnd, client, found)
                    throw Error("Đã khớp nhưng không bấm được. Kiểm tra cửa sổ và vùng bấm.")
                return {type: "TEST_RESULT", matched: WolvesvilleJson.True, message: "Đã khớp và bấm một lần cho bước “" step.label "”."}
            }
            match := found ? tx.Position(step.region, client, found.x, found.y, found.w, found.h) : false
        } else if kind = "transmit" {
            item := tx.items[body["row"]]
            tx.Prepare()
            match := tx.Matches(item, hwnd, client, cache)
        } else {
            rule := r.rules[body["row"]]
            if kind = "condition" {
                condition := rule.conditions[body["target"]]
                if r.IsImageCondition(condition.kind) {
                    samples := this.macro.LoadSamples(condition.value)
                    if samples.Length
                        r.images[condition.value] := samples
                } else if condition.kind = 8 {
                    Loop 17 {
                        file := "vote-" (A_Index - 1) ".png"
                        samples := this.macro.LoadSamples(file)
                        if samples.Length
                            r.images[file] := samples
                    }
                } else if condition.kind = 6 {
                    r.actions.Update(hwnd, client, cache)
                } else if condition.kind = 7 {
                    r.Prepare()
                    r.RefreshSignals(hwnd, client, cache)
                }
                match := r.EvaluateCondition(condition, hwnd, client, cache, "")
            } else if kind = "action" {
                r.Prepare()
                r.RefreshSignals(hwnd, client, cache)
                if body.Has("program") {
                    blocks := this.CompileProgramTree(body["program"])
                    if blocks.Length != 1 || blocks[1].kind != "action"
                        throw Error("Chỉ chấp nhận một khối Action.")
                    action := blocks[1]
                } else
                    action := {a: "", b: "", c: ""}
                match := r.Evaluate(rule, hwnd, client, cache)
                if !match
                    return {type: "TEST_RESULT", message: "Điều kiện của luật chưa khớp."}
                if rule.action != 1
                    return {type: "TEST_RESULT", message: "Điều kiện khớp. Tín hiệu hoặc nội dung chat đã được kiểm tra ở chế độ xem trước."}
                execute := body.Get("execute", WolvesvilleJson.False) == WolvesvilleJson.True
                if action.a {
                    session := {start: A_TickCount}
                    ok := r.PerformGesture(rule, match, action.a, r.programs.Value(action.b, session),
                        action.a = "swipe" ? r.programs.Value(action.c, session) : 0, hwnd, client, !execute)
                    return {type: "TEST_RESULT", message: ok ? (execute ? "Đã thực hiện thao tác trong vùng " : "Tọa độ hợp lệ trong vùng ") match.slot "."
                        : "Tọa độ hoặc vùng bấm chưa hợp lệ."}
                }
                if execute
                    return {type: "TEST_RESULT", message: r.PerformAction(rule, match, "", hwnd, client)
                        ? "Đã bấm vùng " match.slot "." : "Cửa sổ hoặc vùng bấm chưa hợp lệ."}
                area := r.ScreenArea(match.slot, client)
                return {type: "TEST_RESULT", message: area ? Format("Vùng {} khớp · tâm client ({}, {}).",
                    match.slot, area.x - client.x + area.w // 2, area.y - client.y + area.h // 2) : "Chưa có vùng bấm."}
            } else
                throw Error("Khối này chưa hỗ trợ chạy thử.")
        }
        text := ""
        for key, reading in cache
            if SubStr(key, 1, 4) = "OCR|"
                for line in reading.lines
                    text .= (text = "" ? "" : " / ") line
        detail := match && match.HasOwnProp("type") ? WolvesvilleJson.Dump(match) : ""
        return {type: "TEST_RESULT", matched: match ? WolvesvilleJson.True : WolvesvilleJson.False, message: (match ? "Đã khớp." : "Chưa khớp.")
            (detail ? " " detail : "") (text ? " OCR đọc: " SubStr(text, 1, 600) : "")}
    }

    PreviewRegion(name, hwnd, client, cache) {
        area := this.rules.ScreenArea(name, client)
        if !area
            throw Error("Chọn một vùng đã lưu để xem trước.")
        if !this.macro.background && !this.macro.OwnsArea(hwnd, area.x, area.y, area.w, area.h)
            throw Error("Vùng đã chọn đang bị che.")
        ratio := Min(1, 440 / area.w, 250 / area.h)
        width := Max(1, Round(area.w * ratio)), height := Max(1, Round(area.h * ratio))
        if this.macro.background {
            frame := this.macro.BackgroundFrame(hwnd, client, cache)
            image := ScreenBitmap.Copy(width, height, area.x - client.x, area.y - client.y, frame.handle, area.w, area.h)
        } else
            image := ScreenBitmap.Copy(width, height, area.x, area.y, 0, area.w, area.h)
        pixels := image.Pixels()
        chars := 0
        ; CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF
        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", pixels.Ptr, "UInt", pixels.Size, "UInt", 0x40000001,
            "Ptr", 0, "UInt*", &chars, "Int")
            throw OSError()
        encoded := Buffer(chars * 2)
        if !DllCall("crypt32\CryptBinaryToStringW", "Ptr", pixels.Ptr, "UInt", pixels.Size, "UInt", 0x40000001,
            "Ptr", encoded.Ptr, "UInt*", &chars, "Int")
            throw OSError()
        return {type: "REGION_PREVIEW", region: name, width: width, height: height, pixels: StrGet(encoded.Ptr, "UTF-16"),
            x: area.x - client.x, y: area.y - client.y, regionWidth: area.w, regionHeight: area.h}
    }

    AuthoringView(records) {
        used := Map()
        for record in records {
            key := record.id
            if used.Has(key) {
                number := used[key] + 1
                used[key] := number
                while used.Has(key "/" number)
                    number += 1
                record.id := key "/" number
            }
            used[record.id] := 1
        }
        return {type: "AUTHORING_VIEW", version: 1, revision: this.revision,
            runId: this.macro.state = "idle" ? "" : this.runId, records: records}
    }

    NativeConfig(document) {
        if !(document is Map) || !RegExMatch(document["format"], "^studio-compat-[12]$")
            throw Error("Định dạng snapshot Studio chưa hỗ trợ.")
        if document["format"] = "studio-compat-2"
            this.ConvertStoredPrograms(document)
        config := this.ToNative(document)
        if !(config.rules is Array) || !(config.groups is Array) || !(config.transmits is Array)
            || !(config.setup is Array) || config.scan.interval < 50 || config.scan.interval > 60000
            || config.scan.tolerance < 0 || config.scan.tolerance > 255
            throw Error("Snapshot Studio không hợp lệ.")
        config.regions := Map()
        config.regions.CaseSense := "Off"
        for name, region in document["regions"]
            config.regions[name] := this.ToNative(region)
        for rule in config.rules {
            this.rules.programs.EnsureIds(rule)
            if rule.enabled
                this.rules.ValidateConditions(rule.conditions, rule.skill, rule.target, rule.action)
            if rule.HasOwnProp("program") && rule.program.Length
                this.rules.programs.Compile(rule.program)
        }
        return config
    }

    ConvertStoredPrograms(document) {
        for rule in document["rules"] {
            if !rule.Has("program")
                continue
            rule["program"] := this.CompileProgramTree(rule["program"])
        }
        for transmit in document["transmits"]
            if transmit.Has("payload") {
                tree := transmit.Delete("payload")
                this.rules.programs.expressions.ValidatePayload(tree)
                transmit["payloadExpression"] := WolvesvilleJson.Dump(tree)
            }
    }

    CompileProgramTree(program) {
        rows := []
        for stack in program["stacks"]
            this.FlattenBlocks(stack["blocks"], rows, 0, 0, stack["position"])
        return this.ParseProgram(rows)
    }

    FlattenBlocks(blocks, rows, depth, branch, position := 0) {
        if !blocks.Length
            return
        if depth > 8 || blocks.Length > 100
            throw Error("Workspace lồng quá sâu hoặc chứa quá nhiều khối.")
        for block in blocks {
            args := block["inputs"]
            if args.Length != 3 || rows.Length >= 100
                throw Error("Cấu trúc khối không hợp lệ.")
            rows.Push(["node", String(depth), String(branch), block["type"], this.RestoreInput(args[1]),
                this.RestoreInput(args[2]), this.RestoreInput(args[3]),
                position ? String(position["x"]) : "", position ? String(position["y"]) : "", block["id"]])
            position := 0
            if block.Has("body")
                this.FlattenBlocks(block["body"], rows, depth + 1, 0)
            if block.Has("then")
                this.FlattenBlocks(block["then"], rows, depth + 1, 0)
            if block.Has("else")
                this.FlattenBlocks(block["else"], rows, depth + 1, 1)
        }
    }

    RestoreInput(input) {
        return input is Map ? "@" this.EncodeExpression(input, 0) : String(input)
    }

    EncodeExpression(input, depth) {
        if depth > 12 || StrLen(input["kind"]) != 1 || input["operands"].Length > 2
            throw Error("Expression không hợp lệ.")
        value := input["value"]
        code := input["kind"] StrLen(value) ":" value
        for child in input["operands"]
            code .= this.EncodeExpression(child, depth + 1)
        return code
    }

    ToNative(value) {
        if value is Array {
            items := []
            for item in value
                items.Push(this.ToNative(item))
            return items
        }
        if value is Map {
            props := {}
            for name, item in value
                props.%name% := this.ToNative(item)
            return props
        }
        return value
    }

    PublishState() {
        if !this.ready
            return
        if this.macro.scanning && this.macro.state = "running"
            return
        if this.macro.state = "idle" {
            if this.runId
                this.Publish("EVENT_RUN_STATE", {state: "idle", reason: "stopped"})
            this.runId := ""
            this.signalStates.Clear()
            this.groupStates.Clear()
            this.diagnostics.Clear()
            this.lastScanReport := ""
            return
        }
        if !this.runId {
            this.runId := Format("{:016x}{:016x}", A_TickCount, DllCall("GetCurrentProcessId", "UInt"))
            this.lastState := ""
        }
        if this.lastState != this.macro.state {
            this.lastScanReport := ""
            reason := this.macro.state = "paused" ? "paused" : this.lastState = "paused" ? "resumed" : "started"
            this.Publish("EVENT_RUN_STATE", {state: this.macro.state, reason: reason})
            this.lastState := this.macro.state
        }
        for group in this.rules.actions.groups {
            active := this.rules.actions.IsActive(group.name)
            if !this.groupStates.Has(group.name) || this.groupStates[group.name] != active {
                this.groupStates[group.name] := active
                this.Publish("EVENT_GROUP_UPDATE", {name: group.name, active: WolvesvilleJson.Bool(active)})
            }
        }
        for name, signal in this.rules.actions.live {
            payload := signal.HasOwnProp("payload") ? signal.payload
                : signal.signal ? {type: "Text", text: signal.signal} : WolvesvilleJson.Null
            key := WolvesvilleJson.Dump(payload)
            if !this.signalStates.Has(name) || this.signalStates[name] != key {
                this.signalStates[name] := key
                this.Publish("EVENT_TX_UPDATE", {signalId: name, active: WolvesvilleJson.True, payload: payload})
            }
        }
        for name in this.signalStates.Clone()
            if !this.rules.actions.live.Has(name) {
                this.signalStates.Delete(name)
                this.Publish("EVENT_TX_UPDATE", {signalId: name, active: WolvesvilleJson.False, payload: WolvesvilleJson.Null})
            }
    }

    Publish(type, body) {
        if !this.ready || !this.runId
            return
        body.revision := this.revision
        body.runId := this.runId
        this.sequence += 1
        this.Queue(type, body, , this.sequence)
    }

    PublishScan(report) {
        if !this.ready || !this.runId || this.macro.state != "running" || this.macro.stopRequested
            return
        key := WolvesvilleJson.Dump(report)
        if key = this.lastScanReport
            return
        this.lastScanReport := key
        this.Publish("EVENT_SCAN_PROGRESS", report)
    }

    Diagnostic(key, detail := "") {
        if !this.runId || this.diagnostics.Get(key, "") = detail
            return
        if detail
            this.diagnostics[key] := detail
        else
            this.diagnostics.Delete(key)
        this.Publish("EVENT_RECOGNITION_DIAGNOSTIC", {key: key, detail: SubStr(detail, 1, 600)})
    }
}

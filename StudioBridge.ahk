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
        this.lastPing := A_TickCount
        this.pingId := ""
        this.lastBeat := A_TickCount
        this.poll := ObjBindMethod(this, "ReadPipe")
        SetTimer(this.poll, 25)
    }

    ReadPipe() {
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
        switch kind {
            case "READ_CONFIG":
                r := this.rules
                a := r.actions
                for rule in r.rules
                    r.programs.EnsureIds(rule)
                return {type: "CONFIG", config: {format: "studio-compat-1", rules: r.rules,
                    groups: a.groups, transmits: a.tx.items, regions: r.regions, setup: this.macro.steps,
                    scan: {interval: this.macro.interval, tolerance: this.macro.tolerance,
                        phaseRegion: a.phaseRegion, timeRegion: a.timeRegion}}}
            case "VALIDATE_PROGRAM":
                return {type: "PROGRAM_VALID", program: this.ParseProgram(body["rows"])}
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
                this.macro.steps := this.macro.setup.steps := config.setup
                this.revision := revision
                r.Refresh()
                a.Refresh()
                a.Select(0)
                a.tx.Refresh()
                this.macro.setup.Refresh()
                this.macro.library.Refresh()
                return {type: "SYNCED", revision: revision, apply: "immediate"}
            case "STUDIO_REQUEST":
                request := ""
                for row in body["rows"]
                    request .= this.Record(row*)
                records := []
                for line in StrSplit(RTrim(this.Request(RTrim(request, Chr(10))), Chr(10)), Chr(10))
                    records.Push(this.Split(line))
                return {type: "STUDIO_ROWS", rows: records}
            case "CMD_START":
                if !this.revision || body["revision"] != this.revision
                    throw Error("Cấu hình chưa được đồng bộ.")
                this.macro.Start()
                if this.macro.state != "running"
                    throw Error(this.macro.message.Text)
                this.runId := Format("{:016x}{:016x}", A_TickCount, DllCall("GetCurrentProcessId", "UInt"))
                this.lastState := ""
            case "CMD_STOP": this.macro.Stop()
            case "CMD_PAUSE":
                if !body.Has("paused") || (this.macro.state = "paused") != (body["paused"] == WolvesvilleJson.True)
                    this.macro.Pause()
            default: throw Error("Loại gói Studio chưa được hỗ trợ: " kind)
        }
        return {type: "STATE", state: this.macro.state, runId: this.macro.state = "idle" ? WolvesvilleJson.Null : this.runId}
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
            rows := []
            for stack in rule["program"]["stacks"]
                this.FlattenBlocks(stack["blocks"], rows, 0, 0, stack["position"])
            rule["program"] := this.ParseProgram(rows)
        }
        for transmit in document["transmits"]
            if transmit.Has("payload") {
                tree := transmit.Delete("payload")
                this.rules.programs.expressions.ValidatePayload(tree)
                transmit["payloadExpression"] := WolvesvilleJson.Dump(tree)
            }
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
        if this.macro.state = "idle" {
            if this.runId
                this.Publish("EVENT_RUN_STATE", {state: "idle", reason: "stopped"})
            this.runId := ""
            this.signalStates.Clear()
            return
        }
        if !this.runId {
            this.runId := Format("{:016x}{:016x}", A_TickCount, DllCall("GetCurrentProcessId", "UInt"))
            this.lastState := ""
        }
        if this.lastState != this.macro.state {
            reason := this.macro.state = "paused" ? "paused" : this.lastState = "paused" ? "resumed" : "started"
            this.Publish("EVENT_RUN_STATE", {state: this.macro.state, reason: reason})
            this.lastState := this.macro.state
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
}

class WolvesvilleRecorder {
    __New(bridge) {
        this.bridge := bridge
        this.macro := bridge.macro
        this.active := false
        this.frames := []
        this.ring := []
        this.pending := []
        this.captureTimer := ObjBindMethod(this, "Snapshot")
        this.writeTimer := ObjBindMethod(this, "WriteNext")
        this.textTimer := ObjBindMethod(this, "FlushText")
        this.textRun := 0
        this.input := 0
    }

    Start(captureText := false) {
        if this.active || this.macro.IsBusy() || !this.macro.manager.CheckBinding() || this.macro.manager.hidden
            throw Error("Dừng macro, khóa và hiện cửa sổ đích trước khi ghi.")
        this.Discard()
        this.hwnd := this.macro.manager.bound.hwnd
        WinActivate(this.hwnd)
        if !WinWaitActive(this.hwnd, , 2)
            throw Error("Không thể đưa cửa sổ đích ra trước.")
        this.id := SubStr(WolvesvillePrograms.NewId("record"), 8)
        this.folder := ProfileDirectory() "\Recordings\" this.id
        DirCreate(this.folder)
        this.started := A_TickCount
        this.down := 0
        this.active := true
        this.Snapshot()
        SetTimer(this.captureTimer, 150)
        if captureText {
            this.input := InputHook("V L0")
            this.input.OnChar := ObjBindMethod(this, "Character")
            this.input.Start()
        }
        return {type: "RECORD_STARTED", sessionId: this.id}
    }

    Snapshot() {
        if !this.active
            return
        if !this.macro.manager.CheckBinding() || this.macro.manager.bound.hwnd != this.hwnd {
            this.Stop("targetLost")
            return
        }
        if A_TickCount - this.started >= 300000 {
            this.Stop("limit")
            return
        }
        if !WinActive(this.hwnd) {
            this.ring := []
            this.down := 0
            return
        }
        if GetKeyState("LButton", "P")
            return
        client := this.macro.ClientArea(this.hwnd)
        if !this.CanCapture(client) {
            this.ring := []
            return
        }
        try image := ScreenBitmap.Copy(client.w, client.h, client.x, client.y)
        catch {
            this.ring := []
            return
        }
        this.ring.Push({image: image, client: client, time: A_TickCount})
        if this.ring.Length > 3
            this.ring.RemoveAt(1)
    }

    CanCapture(client) {
        visible := this.macro.VisibleClient(this.hwnd)
        return visible && client.w = visible.w && client.h = visible.h && client.w * client.h <= 8294400
            && this.macro.OwnsArea(this.hwnd, client.x, client.y, client.w, client.h)
    }

    Point() {
        if !this.active || !WinActive(this.hwnd)
            return 0
        MouseGetPos(&x, &y)
        client := this.macro.ClientArea(this.hwnd)
        if x < client.x || y < client.y || x >= client.x + client.w || y >= client.y + client.h
            || !this.macro.OwnsArea(this.hwnd, x, y, 1, 1)
            return 0
        return {x: x - client.x, y: y - client.y, client: client}
    }

    Before(point) {
        if !this.ring.Length
            return 0
        frame := this.ring[-1]
        client := point.client
        if A_TickCount - frame.time > 450 || frame.client.x != client.x || frame.client.y != client.y
            || frame.client.w != client.w || frame.client.h != client.h
            return 0
        return frame
    }

    MouseDown() {
        Critical()
        this.FlushText()
        this.down := 0
        if (point := this.Point()) && (frame := this.Before(point))
            this.down := {point: point, frame: frame, time: A_TickCount}
    }

    MouseUp() {
        Critical()
        down := this.down
        this.down := 0
        if !down || !(point := this.Point())
            return
        c := point.client
        previous := down.point.client
        if c.x != previous.x || c.y != previous.y || c.w != previous.w || c.h != previous.h
            return
        kind := Max(Abs(point.x - down.point.x), Abs(point.y - down.point.y)) >= 6 ? "drag" : "click"
        this.Add(down.frame, kind, down.point, point, down.time)
    }

    Key(name) {
        Critical()
        this.FlushText()
        if !this.active || !WinActive(this.hwnd) || !this.ring.Length
            return
        client := this.macro.ClientArea(this.hwnd)
        point := {x: -1, y: -1, client: client}
        if frame := this.Before(point)
            this.Add(frame, "key", point, point, A_TickCount, name)
    }

    Character(hook, characters) {
        Critical()
        if !this.active || hook != this.input || !WinActive(this.hwnd)
            return
        thread := DllCall("GetWindowThreadProcessId", "Ptr", this.hwnd, "Ptr", 0, "UInt")
        info := Buffer(8 + 6 * A_PtrSize + 16, 0) ; GUITHREADINFO
        NumPut("UInt", info.Size, info)
        if !DllCall("GetGUIThreadInfo", "UInt", thread, "Ptr", info, "Int")
            return
        focus := NumGet(info, 8 + A_PtrSize, "Ptr")
        if !focus || DllCall("GetAncestor", "Ptr", focus, "UInt", 2, "Ptr") != this.hwnd
            return
        if InStr(WinGetClass(focus), "Edit") && (WinGetStyle(focus) & 0x20) ; ES_PASSWORD
            return
        characters := RegExReplace(characters, "[\x00-\x1F\x7F]")
        if characters = ""
            return
        if this.textRun && (focus != this.textRun.focus || StrLen(this.textRun.text) + StrLen(characters) > 256)
            this.FlushText()
        if !this.textRun {
            point := {x:-1, y:-1, client:this.macro.ClientArea(this.hwnd)}
            if !(frame := this.Before(point))
                return
            this.textRun := {frame:frame, point:point, focus:focus, time:A_TickCount, text:""}
        }
        this.textRun.text .= characters
        SetTimer(this.textTimer, -450)
    }

    FlushText(*) {
        Critical()
        SetTimer(this.textTimer, 0)
        run := this.textRun
        this.textRun := 0
        if run
            this.Add(run.frame, "key", run.point, run.point, run.time, "", run.text)
    }

    Add(frame, kind, first, last, time, key := "", typedText := "") {
        if this.frames.Length + this.pending.Length >= 120
            return
        if this.pending.Length >= 3 {
            this.Stop("limit")
            return
        }
        this.pending.Push({frame: frame, kind: kind, first: first, last: last, time: time, key: key, text: typedText})
        SetTimer(this.writeTimer, -10)
    }

    WriteNext(*) {
        Critical()
        if !this.pending.Length
            return
        item := this.pending.RemoveAt(1)
        index := this.frames.Length + 1
        relative := Format("Recordings/{}/frame_{:03}.png", this.id, index)
        path := ProfileDirectory() "\" StrReplace(relative, "/", "\")
        try {
            item.frame.image.SavePng(path)
            client := item.frame.client
            data := {sessionId: this.id, frameIndex: index, imagePath: relative, actionType: item.kind, key: item.key,
                clientX: item.first.x, clientY: item.first.y, endX: item.last.x, endY: item.last.y,
                timestampMs: item.time - this.started, clientW: client.w, clientH: client.h}
            if item.text != ""
                data.text := item.text
            this.frames.Push(data)
            this.bridge.RecordEvent("EVENT_RECORD_FRAME", data)
        } catch {
            this.pending := []
            this.Stop("writeError")
            return
        }
        if this.frames.Length >= 120
            this.Stop("limit")
        else if this.pending.Length
            SetTimer(this.writeTimer, -10)
    }

    Stop(reason := "stopped") {
        if !this.active
            return
        this.active := false
        if this.input {
            this.input.Stop()
            this.input := 0
        }
        this.FlushText()
        SetTimer(this.captureTimer, 0)
        SetTimer(this.writeTimer, 0)
        this.ring := []
        this.down := 0
        while this.pending.Length
            this.WriteNext()
        this.bridge.RecordEvent("EVENT_RECORD_STOPPED", {sessionId: this.id, reason: reason, count: this.frames.Length})
    }

    Discard() {
        if this.active
            throw Error("Dừng ghi trước khi dọn bản ghi.")
        for frame in this.frames
            try FileDelete(ProfileDirectory() "\" StrReplace(frame.imagePath, "/", "\"))
        this.frames := []
        if this.HasOwnProp("folder")
            try DirDelete(this.folder)
    }

    Frame(body) {
        index := body["frameIndex"]
        if this.active || !this.HasOwnProp("id") || body["sessionId"] != this.id
            || Type(index) != "Integer" || index < 1 || index > this.frames.Length
            throw Error("Khung hình không còn trong phiên trích xuất.")
        return this.frames[index]
    }

    Crop(body, &frame, &rect) {
        frame := this.Frame(body)
        bounds := body["region"]
        x := bounds["x"], y := bounds["y"], w := bounds["width"], h := bounds["height"]
        for value in [x, y, w, h]
            if Type(value) != "Integer"
                throw Error("Tọa độ vùng phải là số nguyên.")
        if x < 0 || y < 0 || w < 1 || h < 1 || x + w > frame.clientW || y + h > frame.clientH
            throw Error("Vùng chọn nằm ngoài khung hình.")
        source := ScreenBitmap.FromHandle(LoadPicture(ProfileDirectory() "\" StrReplace(frame.imagePath, "/", "\")))
        if source.w != frame.clientW || source.h != frame.clientH
            throw Error("Kích thước ảnh ghi không còn khớp.")
        rect := {x:x, y:y, w:w, h:h, clientW:frame.clientW, clientH:frame.clientH}
        return ScreenBitmap.Copy(w, h, x, y, source.handle)
    }

    TestOcr(body) {
        image := this.Crop(body, &frame, &rect)
        if !this.macro.rules.ocr
            this.macro.rules.ocr := WolvesvilleOCR()
        return {type:"RECORD_OCR", lines:this.macro.rules.ocr.Read(image)}
    }

    Import(body) {
        if this.macro.IsBusy()
            throw Error("Dừng macro trước khi xuất kịch bản.")
        component := body["component"]
        trigger := component = "rule" ? body.Get("ruleTrigger", "new") : "direct"
        if !RegExMatch(trigger, "^(direct|new|existing)$")
            throw Error("Cách kích hoạt luật không hợp lệ.")
        usesCrop := trigger != "existing"
        if usesCrop
            image := this.Crop(body, &frame, &rect)
        else
            frame := this.Frame(body)
        recognition := body["recognition"]
        region := StrLower(RegExReplace(Trim(body["regionName"]), "\h+", "-"))
        name := Trim(body["name"])
        r := this.macro.rules
        if usesCrop && !RegExMatch(region, "^[a-z][a-z0-9_-]{0,39}\z")
            throw Error("Tên vùng cần bắt đầu bằng chữ cái, dùng tối đa 40 ký tự gồm chữ không dấu, số, dấu - hoặc _.")
        if usesCrop && r.regions.Has(region)
            throw Error("Đã có vùng “" region "”. Chọn tên vùng khác.")
        if !name || StrLen(name) > 80 || InStr(name, "|")
            throw Error("Tên thành phần không hợp lệ.")
        if !RegExMatch(component, "^(setup|groupStep|rule|transmit)$") || !RegExMatch(recognition, "^(image|ocr|pixel)$")
            throw Error("Loại xuất hoặc nhận diện không hợp lệ.")
        if component = "transmit" && (r.IsSignal(name) || r.actions.tx.items.Length >= 200)
            throw Error("Tên tín hiệu đã dùng hoặc đã đạt giới hạn số tín hiệu.")
        signal := Trim(body.Get("signalName", ""))
        ruleText := component = "rule" ? body.Get("ruleText", "") : ""
        if Type(ruleText) != "String" || (ruleText != "" && (Trim(ruleText) = "" || StrLen(ruleText) > 1000 || RegExMatch(ruleText, "[\x00-\x1f\x7f]")))
            throw Error("Nội dung cần nhập phải nằm trên một dòng, tối đa 1000 ký tự.")
        if component = "rule" {
            if r.IsSignal(name) || r.rules.Length >= 100
                throw Error("Tên đã dùng hoặc đã đạt giới hạn cấu hình.")
            for rule in r.rules
                if rule.name = name
                    throw Error("Tên luật đã dùng.")
            if trigger = "new" {
                if !signal
                    signal := name " · nhận diện"
                if StrLen(signal) > 120 || InStr(signal, "|") || signal = name || r.IsSignal(signal) || r.actions.tx.items.Length >= 200
                    throw Error("Tên tín hiệu mới không hợp lệ, đã được dùng hoặc đã đạt giới hạn tín hiệu.")
            } else if trigger = "existing" && !r.actions.tx.Has(signal)
                throw Error("Chọn một Transmit còn tồn tại.")
        }
        source := recognition = "image" ? 1 : recognition = "ocr" ? 2 : 3
        value := body["value"]
        if !usesCrop {
            value := ""
        } else if source = 1 {
            value := StrLower(RegExReplace(Trim(value), "\h+", "-"))
            if value && !InStr(value, ".")
                value .= ".png"
            if !RegExMatch(value, "^[a-z0-9_-]+\.png\z")
                throw Error("Tên ảnh PNG chỉ dùng chữ không dấu, số, dấu - hoặc _. Có thể bỏ đuôi .png.")
        } else if source = 2 {
            if !value || StrLen(value) > 4000
                throw Error("Nhập biểu thức OCR.")
            RegExMatch("", value)
        } else {
            r.actions.tx.ParsePixel(value, &dx, &dy, &color, &tolerance)
            if dx >= rect.w || dy >= rect.h
                throw Error("Điểm ảnh nằm ngoài vùng nhận diện.")
        }
        stage := body.Get("stage", 1)
        if component = "groupStep"
            stage := 6
        isStep := component = "setup" || component = "groupStep"
        group := ""
        if component = "rule" && body.Get("group", "") {
            groupIndex := r.actions.Find(body["group"])
            if !groupIndex
                throw Error("Nhóm đã chọn không còn tồn tại.")
            group := r.actions.groups[groupIndex].name
        }
        replaceIndex := 0
        if isStep {
            if Type(stage) != "Integer" || stage < 1 || (component = "setup" && stage > 5)
                throw Error("Giai đoạn Set up không hợp lệ.")
            if component = "groupStep" {
                groupIndex := r.actions.Find(body.Get("group", ""))
                if !groupIndex
                    throw Error("Chọn một nhóm còn tồn tại để tạo bước nhóm.")
                group := r.actions.groups[groupIndex].name
            }
            if stage = 2 || stage = 4 || stage = 5
                for index, step in this.macro.steps
                    if step.stage = stage {
                        replaceIndex := index
                        break
                    }
            if !replaceIndex && this.macro.steps.Length >= 100
                throw Error("Đã đạt giới hạn 100 bước Set up.")
        }
        needsClick := (component = "rule" && body.Get("ruleClick", WolvesvilleJson.True) == WolvesvilleJson.True)
            || (isStep && (stage <= 3 || stage = 6))
        if ruleText != "" && needsClick
            throw Error("Chọn một hành động để tạo luật.")
        if needsClick {
            if frame.actionType = "key"
                throw Error("Chọn khung có thao tác chuột để tạo điểm bấm.")
            stem := usesCrop ? region : "rec-" SubStr(this.id, 1, 6) "-" frame.frameIndex
            suffix := "-click"
            clickRegion := SubStr(stem, 1, 40 - StrLen(suffix)) suffix
            number := 1
            while r.regions.Has(clickRegion) || clickRegion = region {
                number += 1
                suffix := "-click-" number
                clickRegion := SubStr(stem, 1, 40 - StrLen(suffix)) suffix
            }
        }
        if usesCrop && source = 1
            this.macro.StoreSample(value, image)
        if usesCrop
            r.regions[region] := rect
        if needsClick
            r.regions[clickRegion] := {x:frame.clientX, y:frame.clientY, w:1, h:1, clientW:frame.clientW, clientH:frame.clientH}
        if isStep {
            steps := this.macro.steps.Clone()
            setup := {label:name, file:source = 1 ? value : "", stage:stage, source:source, group:group, wait:needsClick ? 0 : 1,
                region:region, pattern: source != 1 ? value : ""}
            if needsClick
                setup.clickRegion := clickRegion
            if replaceIndex
                steps[replaceIndex] := setup
            else
                steps.Push(setup)
            this.macro.setup.Save(steps)
            this.macro.setup.Refresh()
        } else if component = "transmit" {
            r.actions.tx.items.Push({name:name, owner:"", source:source, region:region, value:value,
                mode:1, stop:"", payloadExpression:""})
            r.actions.tx.Refresh()
        } else {
            if !r.actions.groups.Length
                r.actions.groups.Push({name:"Trích xuất", parent:"", enabled:1, receives:[], receiveMode:3})
            if !group
                group := r.actions.Find("Trích xuất") ? "Trích xuất" : r.actions.groups[1].name
            if trigger = "new"
                r.actions.tx.items.Push({name:signal, owner:"", source:source, region:region, value:value, mode:1,
                    stop:"", payloadExpression:""})
            condition := trigger = "direct" ? {kind:source = 3 ? 10 : source = 2 ? 3 : 1, region:region,value:value,enabled:1,gate:""}
                : {kind:7,region:"",value:signal,enabled:1,gate:""}
            rule := {name:name, group:group, action:needsClick ? 1 : 4, enabled:0, mode:1, target:needsClick ? clickRegion : "", after:"",
                once:0, skill:0, opening:0, exclude:0, conditions:[condition]}
            if needsClick
                rule.program := [{kind:"action",depth:0,branch:0,a:"",b:"",c:"",x:24,y:22}]
            else if ruleText != ""
                rule.program := [{kind:"typeText",depth:0,branch:0,a:"@t" StrLen(ruleText) ":" ruleText,b:"",c:"",x:24,y:22}]
            r.programs.EnsureIds(rule)
            r.rules.Push(rule)
            r.Refresh()
            r.actions.Refresh()
            r.actions.tx.Refresh()
        }
        return {type:"RECORD_IMPORTED", name:name, component:component}
    }
}

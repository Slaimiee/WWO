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
    }

    Start() {
        if this.active || this.macro.IsBusy() || !this.macro.manager.CheckBinding() || this.macro.manager.hidden
            throw Error("Dừng macro, khóa và hiện cửa sổ đích trước khi ghi.")
        this.Discard()
        this.hwnd := this.macro.manager.bound.hwnd
        WinActivate(this.hwnd)
        if !WinWaitActive(this.hwnd, , 2)
            throw Error("Không thể đưa cửa sổ đích ra trước.")
        this.id := SubStr(WolvesvillePrograms.NewId("record"), 8)
        this.folder := A_ScriptDir "\Recordings\" this.id
        DirCreate(this.folder)
        this.started := A_TickCount
        this.down := 0
        this.active := true
        this.Snapshot()
        SetTimer(this.captureTimer, 150)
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
        if !this.active || !WinActive(this.hwnd) || !this.ring.Length
            return
        client := this.macro.ClientArea(this.hwnd)
        point := {x: -1, y: -1, client: client}
        if frame := this.Before(point)
            this.Add(frame, "key", point, point, A_TickCount, name)
    }

    Add(frame, kind, first, last, time, key := "") {
        if this.frames.Length + this.pending.Length >= 120
            return
        if this.pending.Length >= 3 {
            this.Stop("limit")
            return
        }
        this.pending.Push({frame: frame, kind: kind, first: first, last: last, time: time, key: key})
        SetTimer(this.writeTimer, -10)
    }

    WriteNext(*) {
        Critical()
        if !this.pending.Length
            return
        item := this.pending.RemoveAt(1)
        index := this.frames.Length + 1
        relative := Format("Recordings/{}/frame_{:03}.png", this.id, index)
        path := A_ScriptDir "\" StrReplace(relative, "/", "\")
        try {
            item.frame.image.SavePng(path)
            client := item.frame.client
            data := {sessionId: this.id, frameIndex: index, imagePath: relative, actionType: item.kind, key: item.key,
                clientX: item.first.x, clientY: item.first.y, endX: item.last.x, endY: item.last.y,
                timestampMs: item.time - this.started, clientW: client.w, clientH: client.h}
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
            try FileDelete(A_ScriptDir "\" StrReplace(frame.imagePath, "/", "\"))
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
        source := ScreenBitmap.FromHandle(LoadPicture(A_ScriptDir "\" StrReplace(frame.imagePath, "/", "\")))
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
        image := this.Crop(body, &frame, &rect)
        component := body["component"]
        recognition := body["recognition"]
        region := body["regionName"]
        name := Trim(body["name"])
        r := this.macro.rules
        if !RegExMatch(region, "^[a-z][a-z0-9_-]{0,39}$") || r.regions.Has(region)
            throw Error("Tên vùng đã dùng hoặc không hợp lệ. Chọn tên mới.")
        if !name || StrLen(name) > 80 || InStr(name, "|")
            throw Error("Tên thành phần không hợp lệ.")
        if !RegExMatch(component, "^(setup|rule|transmit)$") || !RegExMatch(recognition, "^(image|ocr|pixel)$")
            throw Error("Loại xuất hoặc nhận diện không hợp lệ.")
        if component = "transmit" && (r.IsSignal(name) || r.actions.tx.items.Length >= 200)
            throw Error("Tên tín hiệu đã dùng hoặc đã đạt giới hạn số tín hiệu.")
        if component = "rule" {
            if r.IsSignal(name) || r.IsSignal(name " · nhận diện") || r.rules.Length >= 100 || r.actions.tx.items.Length >= 200
                throw Error("Tên đã dùng hoặc đã đạt giới hạn cấu hình.")
            for rule in r.rules
                if rule.name = name
                    throw Error("Tên luật đã dùng.")
        }
        source := recognition = "image" ? 1 : recognition = "ocr" ? 2 : 3
        value := body["value"]
        if source = 1 {
            if !RegExMatch(value, "i)^[a-z0-9_-]+\.png$")
                throw Error("Nhập tên ảnh .png hợp lệ.")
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
        if component = "setup" && (Type(stage) != "Integer" || stage < 1 || stage > 3 || this.macro.steps.Length >= 100)
            throw Error("Giai đoạn hoặc số lượng bước setup không hợp lệ.")
        clickRegion := region "-click"
        if component != "transmit" && (frame.actionType = "key" || r.regions.Has(clickRegion))
            throw Error("Chọn khung có thao tác chuột và dùng tên vùng mới.")
        if source = 1
            this.macro.StoreSample(value, image)
        r.regions[region] := rect
        if component != "transmit"
            r.regions[clickRegion] := {x:frame.clientX, y:frame.clientY, w:1, h:1, clientW:frame.clientW, clientH:frame.clientH}
        if component = "setup" {
            steps := this.macro.steps.Clone()
            setup := {label:name, file:source = 1 ? value : "", stage:stage, source:source, group:"", wait:0,
                region:region, pattern: source != 1 ? value : "", clickRegion:clickRegion}
            if stage = 2 {
                replaced := false
                for index, step in steps
                    if step.stage = 2 {
                        steps[index] := setup
                        replaced := true
                        break
                    }
                if !replaced
                    steps.Push(setup)
            } else
                steps.Push(setup)
            this.macro.setup.Save(steps)
            this.macro.setup.Refresh()
        } else if component = "transmit" {
            r.actions.tx.items.Push({name:name, owner:"", source:source, region:region, value:value,
                mode:1, stop:"", payloadExpression:""})
            r.actions.tx.Refresh()
        } else {
            group := ""
            if !r.actions.groups.Length
                r.actions.groups.Push({name:"Trích xuất", parent:"", enabled:1, receives:[], receiveMode:3})
            group := r.actions.groups[1].name
            signal := name " · nhận diện"
            r.actions.tx.items.Push({name:signal, owner:"", source:source, region:region, value:value, mode:1,
                stop:"", payloadExpression:""})
            rule := {name:name, group:group, action:1, enabled:0, mode:1, target:clickRegion, after:"",
                once:0, skill:0, opening:0, exclude:0, conditions:[{kind:7,region:"",value:signal,enabled:1,gate:""}],
                program:[{kind:"action",depth:0,branch:0,a:"",b:"",c:"",x:24,y:22}]}
            r.programs.EnsureIds(rule)
            r.rules.Push(rule)
            r.Refresh()
            r.actions.Refresh()
            r.actions.tx.Refresh()
        }
        r.Save()
        return {type:"RECORD_IMPORTED", name:name, component:component}
    }
}

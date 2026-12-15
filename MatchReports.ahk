class WolvesvilleMatchReports {
    __New(macro, root) {
        this.macro := macro
        this.root := root
        this.enabled := false
        this.pending := []
        this.write := ObjBindMethod(this, "FlushOne")
        this.Reset()
    }

    Configure(enabled) {
        if enabled && !this.root
            throw Error("Studio chưa cung cấp thư mục lưu báo cáo trận.")
        if this.enabled = enabled
            return
        this.enabled := enabled
        if this.stage != "reported"
            this.Reset()
        if !enabled {
            this.pending := []
            SetTimer(this.write, 0)
        }
    }

    Reset() {
        this.stage := ""
        this.lobbyAt := this.matchAt := this.firstPhaseAt := this.nextRole := 0
        this.initialRole := this.finalRole := ""
    }

    Lobby() {
        if !this.enabled || this.stage = "lobby"
            return
        this.Reset()
        this.stage := "lobby"
        this.lobbyAt := this.Tick()
    }

    Match(confirmedStart) {
        if !this.enabled || this.stage = "match" || this.stage = "reported"
            return
        this.stage := "match"
        this.firstPhaseAt := this.Tick()
        this.matchAt := confirmedStart ? this.firstPhaseAt : 0
    }

    ObserveRole(hwnd, client, cache) {
        if !this.enabled || this.stage != "match" || this.Tick() < this.nextRole
            return
        now := this.Tick()
        this.nextRole := now + 1500
        try role := this.ReadRole(hwnd, client, cache)
        catch {
            this.macro.ScanCheckpoint()
            return
        }
        if role {
            if !this.initialRole && this.matchAt && now - this.firstPhaseAt <= 12000
                this.initialRole := role
            this.finalRole := role
        }
    }

    ReadRole(hwnd, client, cache) {
        rules := this.macro.rules
        for name in ["own-role", "self-role"] {
            if !rules.regions.Has(name)
                continue
            text := rules.ReadText(name, hwnd, client, cache)
            if text.lines.Length = 1 {
                role := Trim(RegExReplace(text.lines[1], "i)^(?:Your role|Vai trò(?: của bạn)?)\s*:\s*"))
                if RegExMatch(role, "^[\p{L}][\p{L}\h-]{1,47}$") && !RegExMatch(role, "i)^(?:your role|vai trò)$")
                    return role
            }
        }
        if seat := rules.SelfSeat(hwnd, client, cache) {
            region := rules.regions.Has("selfrole" seat) ? "selfrole" seat : "slot" seat
            for file, role in Map("ingame-role.png", "Sói", "priest.png", "Mục sư", "gunner.png", "Xạ thủ")
                if rules.RegionHasImage(file, region, hwnd, client, cache)
                    return role
        }
        if !this.finalRole {
            live := rules.actions.live
            for name, role in Map("Sói", "Sói", "Thẻ vai Sói", "Sói", "Mục sư", "Mục sư", "Xạ thủ", "Xạ thủ")
                if live.Has(name)
                    return role
        }
        return ""
    }

    BeforeContinue(step, hwnd, client) {
        if !this.enabled || this.stage = "reported" || step.stage != 3 || step.wait
            return false
        if !RegExMatch(step.file, "i)^continues?\.png$") && !RegExMatch(step.label, "i)\bContinue\b")
            return false
        this.stage := "reported"
        now := this.Tick()
        try {
            bitmap := this.Capture(hwnd, client)
            id := this.NewId()
            this.pending.Push({bitmap: bitmap, manifest: {id: id, capturedAtUnixMs: this.UnixMs(),
                lobbyMs: this.lobbyAt && this.matchAt ? Max(0, this.matchAt - this.lobbyAt) : WolvesvilleJson.Null,
                matchMs: this.matchAt ? Max(0, now - this.matchAt) : WolvesvilleJson.Null,
                initialRole: this.initialRole ? this.initialRole : WolvesvilleJson.Null,
                finalRole: this.finalRole ? this.finalRole : WolvesvilleJson.Null}})
            return true
        } catch as err {
            this.ReportError(err)
            return false
        }
    }

    Capture(hwnd, client) {
        if !this.macro.manager.CheckBinding() || this.macro.manager.bound.hwnd != hwnd
            throw Error("Cửa sổ Wolvesville đã mất khóa.")
        try {
            frame := this.macro.BackgroundFrame(hwnd, client, Map())
            if frame.IsFlat(frame.ColorAt(0, 0))
                throw Error("Cửa sổ trả về ảnh kết quả trống.")
            return frame
        } catch as err {
            if !this.ClientUncovered(hwnd, client)
                throw err
            return ScreenBitmap.Copy(client.w, client.h, client.x, client.y)
        }
    }

    ClientUncovered(hwnd, client) {
        if !WinActive(hwnd) || !this.macro.OwnsArea(hwnd, client.x, client.y, client.w, client.h)
            return false
        rect := Buffer(16)
        above := hwnd
        while above := DllCall("GetWindow", "Ptr", above, "UInt", 3, "Ptr") {
            if !DllCall("IsWindowVisible", "Ptr", above) || this.macro.manager.IsCloaked(above)
                continue
            if DllCall("GetWindowRect", "Ptr", above, "Ptr", rect)
                && NumGet(rect, 0, "Int") < client.x + client.w && NumGet(rect, 8, "Int") > client.x
                && NumGet(rect, 4, "Int") < client.y + client.h && NumGet(rect, 12, "Int") > client.y
                return false
        }
        return true
    }

    Schedule() {
        if this.enabled && this.pending.Length
            SetTimer(this.write, -1, -5)
    }

    FlushOne() {
        global studioBridge
        if !this.enabled || !this.pending.Length
            return
        report := this.pending.RemoveAt(1)
        folder := this.root "\" report.manifest.id
        try {
            DirCreate(folder)
            report.bitmap.SavePng(folder "\image.png")
            FileAppend(WolvesvilleJson.Dump(report.manifest), folder "\report.tmp", "UTF-8-RAW")
            FileMove(folder "\report.tmp", folder "\report.json")
            if IsSet(studioBridge)
                studioBridge.Publish("EVENT_MATCH_REPORT_READY", {reportId: report.manifest.id})
        } catch as err {
            if !FileExist(folder "\report.json") {
                try FileDelete(folder "\report.tmp")
                try FileDelete(folder "\image.png")
                try DirDelete(folder)
            }
            this.ReportError(err)
        }
        this.Schedule()
    }

    ReportError(err) {
        global studioBridge
        if IsSet(studioBridge)
            studioBridge.Diagnostic("match-report", err.Message)
    }

    Tick() => DllCall("GetTickCount64", "UInt64")

    UnixMs() {
        DllCall("GetSystemTimeAsFileTime", "Int64*", &value := 0)
        return (value - 116444736000000000) // 10000
    }

    NewId() {
        guid := Buffer(16)
        text := Buffer(78)
        if DllCall("ole32\CoCreateGuid", "Ptr", guid, "Int") != 0
            || !DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", text, "Int", 39, "Int")
            throw Error("Không tạo được mã báo cáo trận.")
        return StrLower(RegExReplace(StrGet(text, "UTF-16"), "[{}-]"))
    }
}

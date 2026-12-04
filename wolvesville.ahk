#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include %A_LineFile%\..\wolvesville-rules.ahk
#Include %A_LineFile%\..\wolvesville-ocr.ahk
#Include %A_LineFile%\..\wolvesville-actions.ahk
#Include %A_LineFile%\..\wolvesville-setup.ahk
#Include %A_LineFile%\..\wolvesville-authoring-state.ahk
#Include %A_LineFile%\..\wolvesville-transmit.ahk
#Include %A_LineFile%\..\wolvesville-program.ahk
#Include %A_LineFile%\..\wolvesville-expressions.ahk
#Include %A_LineFile%\..\wolvesville-json.ahk
#Include %A_LineFile%\..\StudioBridge.ahk
#Include %A_LineFile%\..\Recorder.ahk
#Include *i %A_LineFile%\..\Lib\FindText.ahk
#Include %A_LineFile%\..\wolvesville-studio-bridge.ahk

if A_ScriptName != "wolvesville-studio-engine.ahk" || A_Args.Length != 2
    || !RegExMatch(A_Args[1], "^WolvesvilleStudio-[0-9a-f]{32}$") || !IsInteger(A_Args[2]) || !ProcessExist(Integer(A_Args[2]))
    ExitApp()

CoordMode("Pixel", "Screen")
CoordMode("Mouse", "Screen")
InstallMouseHook()
manager := WolvesvilleWindows()
studioBridge := WolvesvilleStudioBridge(manager, A_Args[1], manager.studioPid)

#HotIf IsSet(manager) && manager.macro.state != "idle"
F8::manager.macro.Pause()
F9::manager.macro.Stop()
#HotIf

#HotIf IsSet(studioBridge) && studioBridge.recorder.active
F10::studioBridge.recorder.Stop()
#HotIf IsSet(studioBridge) && studioBridge.recorder.active && WinActive(studioBridge.recorder.hwnd)
~LButton::studioBridge.recorder.MouseDown()
~LButton Up::studioBridge.recorder.MouseUp()
~Enter::studioBridge.recorder.Key("Enter")
~Escape::studioBridge.recorder.Key("Escape")
~Tab::studioBridge.recorder.Key("Tab")
~Up::studioBridge.recorder.Key("Up")
~Down::studioBridge.recorder.Key("Down")
~Left::studioBridge.recorder.Key("Left")
~Right::studioBridge.recorder.Key("Right")
#HotIf

class WolvesvilleWindows {
    __New() {
        this.windows := Map()
        this.studio := A_ScriptName = "wolvesville-studio-engine.ahk" && A_Args.Length = 2
        this.studioPid := this.studio ? Integer(A_Args[2]) : 0
        this.bound := 0
        this.hidden := 0

        this.gui := WolvesvilleWorkerState()
        this.gui.SetFont("s10", "Segoe UI")
        this.tabs := this.gui.AddTab3("x14 y14 w812 h582", ["Điều khiển", "Vùng và ảnh", "Set up", "Quản lý nhóm", "Điều kiện"])
        this.tabs.UseTab(1)
        this.gui.AddText("x30 y55 w779", "Chọn cửa sổ Wolvesville rồi khóa HWND.")
        this.list := this.gui.AddListView("x30 y82 w779 h202 -Multi", ["Loại", "Tiêu đề cửa sổ", "Tiến trình", "HWND"])
        for column, width in [92, 374, 175, 114]
            this.list.ModifyCol(column, width)

        this.gui.AddButton("x30 y297 w112", "Quét lại").OnEvent("Click", ObjBindMethod(this, "ManualRefresh"))
        this.bindButton := this.gui.AddButton("x+8 yp w112", "Khóa HWND")
        this.unlockButton := this.gui.AddButton("x+8 yp w112", "Bỏ khóa")
        this.boundText := this.gui.AddText("x30 y336 w779", "")
        this.status := this.gui.AddText("x30 y359 w779 r2", "Danh sách tự cập nhật mỗi 2 giây.")
        WolvesvilleLine(this.gui, 30, 399, 779)
        this.offscreenButton := this.gui.AddButton("x30 y413 w132", "Đẩy khỏi màn hình")
        this.bottomButton := this.gui.AddButton("x+8 yp w118", "Đưa xuống đáy")
        this.restoreButton := this.gui.AddButton("x+8 yp w112", "Khôi phục")
        this.macro := WolvesvilleMacro(this)
        this.tabs.UseTab()
        this.bindButton.OnEvent("Click", ObjBindMethod(this, "Bind"))
        this.unlockButton.OnEvent("Click", ObjBindMethod(this, "Unlock"))
        this.offscreenButton.OnEvent("Click", ObjBindMethod(this, "Hide", "offscreen"))
        this.bottomButton.OnEvent("Click", ObjBindMethod(this, "Hide", "bottom"))
        this.restoreButton.OnEvent("Click", ObjBindMethod(this, "ShowWindow"))
        this.gui.OnEvent("Close", (*) => ExitApp())
        OnExit(ObjBindMethod(this, "RestoreOnExit"))

        this.Refresh()
        Critical("Off")
        this.UpdateControls()
        SetTimer(ObjBindMethod(this, "Refresh"), 2000)
    }

    Refresh(*) {
        Critical()
        this.CheckBinding()
        windows := Map()
        games := []
        other := []
        for hwnd in WinGetList() {
            if this.macro.IsOwnWindow(hwnd) || this.IsCloaked(hwnd)
                continue
            try {
                title := WinGetTitle(hwnd)
                if title = ""
                    continue
                if this.studio && WinGetPID(hwnd) = this.studioPid
                    continue
                process := ""
                try process := WinGetProcessName(hwnd)
                if title = "Macro Wolvesville" && RegExMatch(process, "i)^AutoHotkey.*\.exe$")
                    continue
                isGame := RegExMatch(process, "i)^wolvesville(?:[-_ ].*)?\.exe$")
                    || RegExMatch(title, "i)\bWolvesville\b")
                windows[hwnd] := {title: title, process: process, isGame: isGame}
                (isGame ? games : other).Push(hwnd)
            }
        }

        if this.SameList(windows)
            return
        selected := this.list.GetNext()
        selectedHwnd := selected ? Integer(this.list.GetText(selected, 4)) : 0
        this.windows := windows
        this.list.Opt("-Redraw")
        try {
            this.list.Delete()
            for group in [games, other] {
                for hwnd in group {
                    window := windows[hwnd]
                    row := this.list.Add("", window.isGame ? "Wolvesville" : "Windows",
                        window.title, window.process, Format("0x{:X}", hwnd))
                    if hwnd = selectedHwnd
                        this.list.Modify(row, "Select Focus Vis")
                }
            }
        } finally {
            this.list.Opt("+Redraw")
        }
    }

    SameList(windows) {
        if windows.Count != this.windows.Count
            return false
        for hwnd, window in windows {
            if !this.windows.Has(hwnd)
                return false
            previous := this.windows[hwnd]
            if previous.title !== window.title || previous.process !== window.process
                return false
        }
        return true
    }

    IsCloaked(hwnd) {
        cloaked := 0
        return DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14,
            "UInt*", &cloaked, "UInt", 4, "Int") = 0 && cloaked != 0
    }

    ManualRefresh(*) {
        this.Refresh()
        this.status.Text := "Đã quét " this.windows.Count " cửa sổ."
    }

    Bind(*) {
        Critical()
        if this.bound
            return
        row := this.list.GetNext()
        if !row {
            this.status.Text := "Hãy chọn một cửa sổ trong danh sách."
            return
        }
        hwnd := Integer(this.list.GetText(row, 4))
        pid := 0
        thread := DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid, "UInt")
        try {
            if !thread
                throw Error("Cửa sổ đã đóng.")
            this.bound := {hwnd: hwnd, pid: pid, thread: thread,
                className: WinGetClass(hwnd), title: WinGetTitle(hwnd)}
            this.UpdateControls()
            this.status.Text := "Đã khóa cửa sổ. Mở Vùng và ảnh để chụp mẫu."
        } catch as err {
            this.status.Text := err.Message
            this.Refresh()
        }
    }

    CheckBinding() {
        if !this.bound
            return false
        hwnd := this.bound.hwnd
        pid := 0
        thread := DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid, "UInt")
        if thread = this.bound.thread && pid = this.bound.pid {
            try {
                if WinGetClass(hwnd) = this.bound.className
                    return true
            }
        }

        this.bound := 0
        this.hidden := 0
        if this.macro.state != "idle"
            this.macro.Stop("Macro đã dừng vì mất cửa sổ Wolvesville.")
        this.UpdateControls()
        this.status.Text := "Cửa sổ đã đóng hoặc đổi HWND. Hãy chọn và khóa lại."
        return false
    }

    Unlock(*) {
        Critical()
        if this.macro.IsBusy() || !this.CheckBinding() || !this.TryRestore()
            return
        this.bound := 0
        this.UpdateControls()
        this.status.Text := "Đã bỏ khóa."
    }

    Hide(mode, *) {
        Critical()
        if this.macro.IsBusy() || !this.CheckBinding() || this.hidden
            return
        hwnd := this.bound.hwnd

        try {
            if WinGetMinMax(hwnd) = -1
                throw Error("Cửa sổ đang thu nhỏ. Hãy mở lại cửa sổ rồi thử ẩn.")

            if mode = "offscreen" {
                placement := Buffer(44, 0) ; WINDOWPLACEMENT, dùng cùng API khi khôi phục.
                NumPut("UInt", placement.Size, placement)
                if !DllCall("GetWindowPlacement", "Ptr", hwnd, "Ptr", placement, "Int")
                    throw OSError()
                this.hidden := {mode: mode, placement: placement}
                if WinGetMinMax(hwnd) = 1
                    WinRestore(hwnd)
                WinGetPos(, &y, &width, , hwnd)
                virtualLeft := SysGet(76) ; SM_XVIRTUALSCREEN, gồm cả màn hình nằm bên trái.
                this.SetPosition(hwnd, 0, virtualLeft - width - 64, y, 0x0004) ; SWP_NOZORDER
                WinGetPos(&hiddenX, , &hiddenWidth, , hwnd)
                if WinGetMinMax(hwnd) != 0 || hiddenX + hiddenWidth > virtualLeft
                    throw Error("Không thể đẩy cửa sổ ra ngoài màn hình.")
                this.status.Text := "Đã đẩy cửa sổ ra ngoài mép trái."
            } else {
                topmost := (WinGetExStyle(hwnd) & 0x0008) != 0 ; WS_EX_TOPMOST
                this.SetPosition(hwnd, 1, 0, 0, 0x0002) ; HWND_BOTTOM và SWP_NOMOVE
                this.hidden := {mode: mode, topmost: topmost}
                this.status.Text := "Đã đưa cửa sổ xuống dưới các cửa sổ khác."
            }
        } catch as err {
            if this.TryRestore()
                this.status.Text := "Ẩn cửa sổ thất bại. " err.Message
        }
        this.UpdateControls()
    }

    SetPosition(hwnd, after, x, y, flags) {
        ; SWP_NOSIZE | SWP_NOACTIVATE
        if !DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", after, "Int", x, "Int", y,
            "Int", 0, "Int", 0, "UInt", flags | 0x0011, "Int")
            throw OSError()
    }

    TryRestore() {
        if !this.hidden
            return true
        if !this.CheckBinding()
            return false
        hwnd := this.bound.hwnd
        try {
            if this.hidden.mode = "offscreen" {
                if !DllCall("SetWindowPlacement", "Ptr", hwnd, "Ptr", this.hidden.placement, "Int")
                    throw OSError()
            } else {
                after := this.hidden.topmost ? -1 : 0 ; HWND_TOPMOST hoặc HWND_TOP
                this.SetPosition(hwnd, after, 0, 0, 0x0002)
            }
            this.hidden := 0
            this.UpdateControls()
            return true
        } catch as err {
            this.status.Text := "Khôi phục thất bại. " err.Message
            return false
        }
    }

    ShowWindow(*) {
        Critical()
        if !this.CheckBinding() || !this.TryRestore()
            return
        this.status.Text := "Đã khôi phục cửa sổ."
        try WinActivate(this.bound.hwnd)
    }

    RestoreOnExit(*) {
        if this.hidden && this.CheckBinding() && !this.TryRestore()
            return 1
        this.macro.Dispose()
        return 0
    }

    UpdateControls() {
        this.bindButton.Enabled := !this.bound
        this.unlockButton.Enabled := this.bound && !this.macro.IsBusy()
        this.offscreenButton.Enabled := this.bound && !this.hidden && !this.macro.IsBusy()
        this.bottomButton.Enabled := this.bound && !this.hidden && !this.macro.IsBusy()
        this.restoreButton.Enabled := !!this.hidden
        this.boundText.Text := this.bound
            ? Format("Đang khóa HWND 0x{:X} — {}", this.bound.hwnd, this.bound.title)
            : "Chưa khóa cửa sổ."
        this.macro.UpdateControls()
    }
}

class WolvesvilleMacro {
    __New(manager) {
        this.manager := manager
        resources := this.manager.studio ? EnvGet("WOLVESVILLE_RESOURCES") : ""
        this.resources := resources != "" ? resources : A_ScriptDir "\Resources"
        this.setup := WolvesvilleSetup(this)
        this.steps := this.setup.steps
        this.state := "idle"
        this.setup.templates := Map()
        this.capture := 0
        this.interval := 450
        this.tolerance := 8
        this.background := false
        this.poll := ObjBindMethod(this, "Scan")
        this.startCheck := ObjBindMethod(this, "Scan")
        this.selectionWatchTimer := ObjBindMethod(this, "WatchSelection")
        this.selectionMouseHandler := ObjBindMethod(this, "SelectionMouse")
        for message in [0x0200, 0x0201, 0x0202]
            OnMessage(message, this.selectionMouseHandler)
        this.rules := WolvesvilleRules(this)
        this.rules.actions.AddLegacySetupGroup()

        gui := manager.gui
        WolvesvilleLine(gui, 30, 453, 779)
        this.startButton := gui.AddButton("x30 y467 w112", "Bắt đầu")
        this.pauseButton := gui.AddButton("x+8 yp w132", "Tạm ngưng (F8)")
        this.stopButton := gui.AddButton("x+8 yp w132", "Kết thúc (F9)")
        this.message := gui.AddText("x30 y508 w779 r2", "Sau khi khóa cửa sổ, đi lần lượt từ Vùng và ảnh đến Điều kiện.")
        this.liveStatus := gui.AddText("x30 y547 w779 r2", "")
        this.startButton.OnEvent("Click", ObjBindMethod(this, "Start"))
        this.pauseButton.OnEvent("Click", ObjBindMethod(this, "Pause"))
        this.stopButton.OnEvent("Click", (*) => this.Stop())
        manager.tabs.UseTab(2)
        this.library := WolvesvilleLibrary(this, gui)
        manager.tabs.UseTab(3)
        this.BuildSettings(gui)
        manager.tabs.UseTab(4)
        this.rules.actions.Build(gui)
        manager.tabs.UseTab(5)
        this.rules.Build(gui)
        manager.tabs.OnEvent("Change", (*) => this.TabChanged())
    }

    IsOwnWindow(hwnd) {
        return this.capture && hwnd = this.capture.overlay.Hwnd
    }

    IsBusy() {
        return this.state != "idle" || !!this.capture
    }

    UpdateControls() {
        this.startButton.Enabled := !this.IsBusy() && (!this.manager.hidden || this.background)
        this.pauseButton.Enabled := this.state != "idle"
        this.pauseButton.Text := this.state = "paused" ? "Tiếp tục (F8)" : "Tạm ngưng (F8)"
        this.stopButton.Enabled := this.state != "idle"
    }

    ShowTab(index) {
        this.manager.tabs.Choose(index)
        this.TabChanged()
    }

    TabChanged() {
        index := this.manager.tabs.Value
        if index != 1 && this.IsBusy() {
            this.manager.tabs.Choose(1)
            return
        }
        if index = 2
            this.library.Refresh()
        if index = 3 {
            this.setup.RefreshPickers()
            if !this.setup.editor
                this.setup.Refresh(this.sample.Value)
        }
        if index = 5
            this.rules.RefreshPickers()
    }

    OpenSettings(*) {
        this.ShowTab(3)
    }

    BuildSettings(window) {
        panel := this.settings := WolvesvillePane(window)
        panel.AddText("x30 y55 w779", "Bước ngoài trận")
        this.sample := panel.AddListBox("x30 y82 w779 h236", [])
        this.sample.OnEvent("Change", (*) => this.UpdateSampleStatus())
        this.setup.AddControls(panel)
        this.sampleStatus := panel.AddText("x30 y369 w779 r2", "")
        WolvesvilleLine(panel, 30, 412, 779)
        this.setup.Refresh()
    }

    UpdateSampleStatus(note := "") {
        index := this.sample.Value
        this.setup.UpdateSelection(index)
        step := index ? this.steps[index] : 0
        if note {
            this.sampleStatus.Text := note
        } else if !step {
            this.sampleStatus.Text := "Bấm + Bước để tạo mới hoặc chọn một bước để chỉnh sửa."
        } else if step.source != 1 {
            this.sampleStatus.Text := "Đọc vùng " step.region " — " step.pattern
        } else {
            count := this.SamplePaths(step.file).Length
            fileStatus := count ? count " mẫu" : "Chưa chụp • mở Vùng và ảnh"
            this.sampleStatus.Text := fileStatus " — Resources\" step.file
        }
    }

    Start(*) {
        Critical()
        if this.IsBusy()
            return
        if !this.manager.CheckBinding() {
            this.message.Text := "Chọn cửa sổ Wolvesville và bấm Khóa HWND trước."
            return
        }
        if this.manager.hidden && !this.background
            return
        try {
            if this.background {
                hwnd := this.manager.bound.hwnd
                this.BackgroundFrame(hwnd, this.ClientArea(hwnd), Map())
            }
            this.setup.Prepare()
            this.ShowTab(1)
            this.setup.Close()
            this.rules.Close()
            this.rules.Prepare()
            this.step := this.setup.entry
            this.verifying := false
            this.match := 0
            this.homeMatch := 0
            this.matchReady := 0
            this.nextScan := A_TickCount + 600
            this.state := "running"
            this.manager.UpdateControls()
            this.message.Text := "Đang tìm " this.steps[this.step].label ". F8 tạm ngưng, F9 kết thúc."
            if !this.background
                WinActivate(this.manager.bound.hwnd)
            SetTimer(this.poll, this.interval)
        } catch as err {
            this.Stop(err.Message)
        }
    }

    Pause(*) {
        Critical()
        if this.state = "running" {
            SetTimer(this.poll, 0)
            SetTimer(this.startCheck, 0)
            this.state := "paused"
            this.match := 0
            this.homeMatch := 0
            this.rules.ResetScan()
            this.rules.actions.tx.Invalidate()
            this.message.Text := "Đã tạm ngưng ở bước " this.steps[this.step].label ". Bấm F8 để tiếp tục."
        } else if this.state = "paused" {
            if !this.manager.CheckBinding()
                return
            this.state := "running"
            this.nextScan := A_TickCount + 600
            if !this.background
                try WinActivate(this.manager.bound.hwnd)
            SetTimer(this.poll, this.interval)
        }
        this.manager.UpdateControls()
    }

    Stop(message := "Đã kết thúc macro.") {
        Critical()
        SetTimer(this.poll, 0)
        SetTimer(this.startCheck, 0)
        this.state := "idle"
        this.setup.templates := Map()
        this.rules.Release()
        this.liveStatus.Text := ""
        this.message.Text := message
        this.manager.UpdateControls()
    }

    Scan() {
        Critical()
        if this.state != "running" || A_TickCount < this.nextScan || !this.manager.CheckBinding()
            return
        hwnd := this.manager.bound.hwnd
        if !this.background && !WinActive(hwnd) {
            this.match := 0
            this.homeMatch := 0
            this.rules.ResetScan()
            this.rules.actions.ClearLive()
            this.rules.actions.tx.Sample(hwnd, this.ClientArea(hwnd), Map(), 0, 0, true)
            this.rules.actions.Report()
            this.message.Text := "Đang chờ cửa sổ Wolvesville đã khóa được đưa ra trước."
            return
        }
        try {
            client := this.ClientArea(hwnd)
            area := this.background ? client : this.VisibleClient(hwnd)
            if !area
                return
            cache := Map()
            if this.step != this.setup.entry && this.RecoverHome(hwnd, area, client, cache)
                return
            verifyRoom := this.verifying
            inMatch := !verifyRoom && this.step = this.setup.after && A_TickCount >= this.matchReady
                && !this.setup.Find(this.setup.start, hwnd, area, client, cache)
            if inMatch {
                this.rules.RefreshSignals(hwnd, client, cache)
            } else {
                this.rules.actions.ClearLive()
                this.rules.actions.tx.Sample(hwnd, client, cache)
                this.rules.actions.Report()
            }
            if verifyRoom
                this.message.Text := "Đã bấm nút về phòng. Đang chờ nhận diện giao diện phòng."
            else if this.step = this.setup.after
                this.message.Text := "Đang theo dõi trận. Chờ bước " this.steps[this.step].label "."
            else
                this.message.Text := "Đang tìm nút " this.steps[this.step].label "…"
            current := this.steps[this.step]
            result := this.setup.FindReadyStep(this.step, verifyRoom, hwnd, area, client, cache)
            if !result {
                receive := this.setup.ReceiveName(current)
                if !this.rules.actions.IsActive(current.group)
                    this.message.Text := "Đang chờ Receive của nhóm " current.group "."
                else if receive && !this.rules.actions.live.Has(receive)
                    this.message.Text := "Bước " current.label " đang chờ Transmit " receive "."
                this.match := 0
                if inMatch
                    this.rules.RunFrame(hwnd, client, cache)
                return
            }
            index := result.index
            found := result.area
            step := this.steps[index]
            if index != this.step
                this.message.Text := "Transmit " this.setup.ReceiveName(step) " đang khớp. Chuyển tới " step.label "."
            x := found.x
            y := found.y
            if !this.match || this.match.index != index || Abs(x - this.match.x) > 3 || Abs(y - this.match.y) > 3 {
                this.match := {index: index, x: x, y: y, since: A_TickCount}
                if !verifyRoom && index = this.setup.start
                    SetTimer(this.startCheck, -1500)
                return
            }
            if verifyRoom {
                this.step := this.setup.start
                this.verifying := false
                this.match := 0
                this.rules.ResetRound()
                this.message.Text := "Đã trở lại phòng. Đang chờ Start Game."
                return
            }
            if index = this.setup.start && A_TickCount - this.match.since < 1500
                return
            if !step.wait && !this.setup.ClickMatch(step, hwnd, client, found)
                return
            if index = this.setup.start {
                SetTimer(this.startCheck, 0)
                this.rules.ResetRound(true)
                this.matchReady := A_TickCount + 2000
            }
            if this.setup.next.Has(index) {
                this.step := this.setup.next[index]
            } else {
                this.step := this.setup.confirm
                this.verifying := true
            }
            this.match := 0
            this.nextScan := A_TickCount + 700
        } catch as err {
            this.Stop("Macro đã dừng do lỗi quét ảnh. " err.Message)
        }
    }

    Find(hwnd, area, templates, cache := unset) {
        if !area
            return 0
        if this.background {
            client := this.ClientArea(hwnd)
            frame := this.BackgroundFrame(hwnd, client, IsSet(cache) ? cache : Map())
        }
        sx := area.HasOwnProp("sx") ? area.sx : 1
        sy := area.HasOwnProp("sy") ? area.sy : 1
        seen := Map()
        ; Try the calibrated size for all variants before trying object size changes.
        for ratio in [1, 0.95, 1.05, 0.9, 1.1, 0.8, 1.2] {
            for sample in templates {
                if !this.background && !WinActive(hwnd)
                    return 0
                original := sample.bitmap
                w := Max(1, Round(original.w * sx * ratio))
                h := Max(1, Round(original.h * sy * ratio))
                key := w "x" h
                if !seen.Has(original.handle)
                    seen[original.handle] := Map()
                sizes := seen[original.handle]
                if w > area.w || h > area.h || sizes.Has(key)
                    continue
                sizes[key] := true
                bitmap := this.ScaledSample(sample, w, h)
                if this.background {
                    hit := frame.FindPixels(bitmap, area.x - client.x, area.y - client.y, area.w, area.h, this.tolerance)
                    if hit
                        return {x: client.x + hit.x, y: client.y + hit.y, w: w, h: h, label: sample.label}
                    continue
                }
                if ImageSearch(&x, &y, area.x, area.y, area.x + area.w - 1, area.y + area.h - 1,
                    "*" this.tolerance " HBITMAP:*" bitmap.handle)
                    && WinActive(hwnd) && this.OwnsArea(hwnd, x, y, w, h)
                    return {x: x, y: y, w: w, h: h, label: sample.label}
            }
        }
        return 0
    }

    ScaledSample(sample, w, h) {
        original := sample.bitmap
        if w = original.w && h = original.h
            return original
        if !sample.HasOwnProp("scaled")
            sample.scaled := Map()
        key := w "x" h
        if !sample.scaled.Has(key) {
            if sample.scaled.Count >= 14
                sample.scaled.Clear()
            sample.scaled[key] := ScreenBitmap.Copy(w, h, 0, 0, original.handle, original.w, original.h)
        }
        return sample.scaled[key]
    }

    BackgroundFrame(hwnd, client, cache) {
        if WinGetMinMax(hwnd) = -1
            throw Error("Hãy khôi phục cửa sổ đã thu nhỏ trước khi chạy ngầm.")
        if !cache.Has("backgroundFrame") {
            frame := ScreenBitmap.Copy(client.w, client.h, 0, 0, 0, 0, 0, hwnd)
            first := frame.ColorAt(0, 0)
            if first = 0 && frame.IsFlat(first)
                throw Error("Cửa sổ trả về ảnh trống khi quét ngầm. Hãy thử khôi phục cửa sổ hoặc dùng chế độ quét thường.")
            cache["backgroundFrame"] := frame
        }
        return cache["backgroundFrame"]
    }

    ClickTarget(hwnd, x, y) {
        if !this.manager.CheckBinding() || this.manager.bound.hwnd != hwnd
            return false
        if this.background {
            client := this.ClientArea(hwnd)
            x -= client.x, y -= client.y
            if x < 0 || y < 0 || x >= client.w || y >= client.h || WinGetMinMax(hwnd) = -1
                return false
            point := Buffer(8)
            target := hwnd
            Loop 32 {
                NumPut("Int", client.x + x, "Int", client.y + y, point)
                if !DllCall("ScreenToClient", "Ptr", target, "Ptr", point, "Int")
                    return false
                child := DllCall("ChildWindowFromPointEx", "Ptr", target, "Int64", NumGet(point, "Int64"), "UInt", 7, "Ptr")
                if !child || child = target {
                    coordinates := (NumGet(point, 0, "Int") & 0xFFFF) | ((NumGet(point, 4, "Int") & 0xFFFF) << 16)
                    if !DllCall("PostMessageW", "Ptr", target, "UInt", 0x0201, "UPtr", 1, "Ptr", coordinates, "Int")
                        return false
                    return !!DllCall("PostMessageW", "Ptr", target, "UInt", 0x0202, "UPtr", 0, "Ptr", coordinates, "Int")
                }
                target := child
            }
            return false
        } else {
            if GetKeyState("LButton", "P") || !WinActive(hwnd) || !this.OwnsArea(hwnd, x, y, 1, 1)
                return false
            Click(x, y)
        }
        return true
    }

    RecoverHome(hwnd, area, client, cache) {
        if this.setup.entry = this.setup.start
            return false
        play := this.setup.Find(this.setup.entry, hwnd, area, client, cache)
        home := this.setup.home
        if !play || (home && !this.setup.Find(home, hwnd, area, client, cache)) {
            this.homeMatch := 0
            return false
        }
        if !this.homeMatch {
            this.homeMatch := A_TickCount
            this.rules.ResetScan()
            return true
        }
        if A_TickCount - this.homeMatch >= 1000 {
            this.step := this.setup.entry
            this.verifying := false
            this.match := 0
            this.homeMatch := 0
            SetTimer(this.startCheck, 0)
            this.rules.ResetRound()
            this.liveStatus.Text := ""
            this.message.Text := "Đã nhận ra màn hình chính. Đang tạo lại phòng."
        }
        return true
    }

    VisibleClient(hwnd) {
        client := this.ClientArea(hwnd)
        x := client.x
        y := client.y
        desktopX := SysGet(76)
        desktopY := SysGet(77)
        left := Max(x, desktopX)
        top := Max(y, desktopY)
        right := Min(x + client.w, desktopX + SysGet(78))
        bottom := Min(y + client.h, desktopY + SysGet(79))
        return right > left && bottom > top ? {x: left, y: top, w: right - left, h: bottom - top} : 0
    }

    ClientArea(hwnd) {
        rect := Buffer(16)
        point := Buffer(8, 0)
        if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rect, "Int")
            || !DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", point, "Int")
            throw OSError()
        x := NumGet(point, 0, "Int")
        y := NumGet(point, 4, "Int")
        return {x: x, y: y, w: NumGet(rect, 8, "Int"), h: NumGet(rect, 12, "Int")}
    }

    OwnsArea(hwnd, x, y, w, h) {
        for point in [[x, y], [x+w-1, y], [x, y+h-1], [x+w-1, y+h-1], [x+w//2, y+h//2]] {
            packed := (point[1] & 0xFFFFFFFF) | (point[2] << 32)
            window := DllCall("WindowFromPoint", "Int64", packed, "Ptr")
            if DllCall("GetAncestor", "Ptr", window, "UInt", 2, "Ptr") != hwnd ; GA_ROOT
                return false
        }
        return true
    }

    ResourceFiles(includePending := false) {
        sources := Map()
        sources.CaseSense := "Off"
        Loop Files, this.resources "\*.png"
            sources[A_LoopFileName] := true
        Loop Files, this.resources "\Variants\*", "D" {
            file := A_LoopFileName ".png"
            if !sources.Has(file) && this.SamplePaths(file).Length
                sources[file] := true
        }
        if includePending {
            for step in this.steps
                if step.source = 1 && step.file
                    sources[step.file] := true
            for rule in this.rules.rules
                for condition in rule.conditions
                    if this.rules.IsImageCondition(condition.kind) && condition.value
                        sources[condition.value] := true
            for item in this.rules.actions.tx.items
                if item.source = 1 && item.value
                    sources[item.value] := true
            if this.rules.editor
                for condition in this.rules.draft
                    if this.rules.IsImageCondition(condition.kind) && condition.value
                        sources[condition.value] := true
        }
        files := []
        for name in sources
            files.Push(name)
        return files
    }

    SamplePaths(file) {
        samples := []
        if !RegExMatch(file, 'i)^[^\\/:*?"<>|]+\.png$')
            return samples
        primary := this.resources "\" file
        if FileExist(primary) && !DirExist(primary)
            samples.Push({path: primary, label: "mẫu gốc", number: 0})
        if !RegExMatch(file, "i)^[a-z0-9_-]+\.png$")
            return samples
        folder := this.resources "\Variants\" SubStr(file, 1, -4)
        numbers := ""
        Loop Files, folder "\*.png", "F"
            if RegExMatch(A_LoopFileName, "^[1-9][0-9]{0,8}\.png$")
                numbers .= SubStr(A_LoopFileName, 1, -4) "`n"
        if numbers {
            for number in StrSplit(Sort(RTrim(numbers, "`n"), "N"), "`n")
                samples.Push({path: folder "\" number ".png", label: "biến thể " number, number: Integer(number)})
        }
        return samples
    }

    LoadSamples(file) {
        samples := []
        for sample in this.SamplePaths(file) {
            try bitmap := ScreenBitmap.FromHandle(LoadPicture(sample.path))
            catch {
                throw Error("Không đọc được " file " (" sample.label ").")
            }
            samples.Push({bitmap: bitmap, label: sample.label, path: sample.path})
        }
        return samples
    }

    NextResourceName(prefix) {
        used := Map()
        used.CaseSense := "Off"
        for file in this.ResourceFiles(true)
            used[file] := true
        index := 1
        while used.Has(prefix "-" index ".png")
            index += 1
        return prefix "-" index ".png"
    }

    SaveSample(file, capture, left, top, width, height) {
        capture.overlay.Hide()
        WinActivate(capture.hwnd)
        if !WinWaitActive(capture.hwnd, , 2)
            throw Error("Không thể kiểm tra vùng ảnh trên cửa sổ Wolvesville.")
        client := this.ClientArea(capture.hwnd)
        if client.x != capture.client.x || client.y != capture.client.y
            || client.w != capture.client.w || client.h != capture.client.h
            throw Error("Cửa sổ đã đổi vị trí hoặc kích thước. Hãy chụp lại.")
        if !this.OwnsArea(capture.hwnd, capture.area.x + left, capture.area.y + top, width, height)
            throw Error("Vùng ảnh đã chọn bị che. Hãy bỏ phần bị che rồi chụp lại.")
        cropped := ScreenBitmap.Copy(width, height, left, top, capture.frozen.handle)
        return this.StoreSample(file, cropped)
    }

    StoreSample(file, bitmap) {
        if !RegExMatch(file, "i)^[a-z0-9_-]+\.png$")
            throw Error("Tên ảnh PNG không hợp lệ.")
        samples := this.SamplePaths(file)
        if !samples.Length {
            DirCreate(this.resources)
            bitmap.SavePng(this.resources "\" file)
            return "Đã chụp mẫu gốc cho " file "."
        }
        folder := this.resources "\Variants\" SubStr(file, 1, -4)
        DirCreate(folder)
        number := samples[-1].number + 1
        bitmap.SavePng(folder "\" number ".png")
        return Format("Đã thêm biến thể {} cho {}. Tổng cộng {} mẫu.", number, file, samples.Length + 1)
    }

    CaptureRegion(panel, report, save, point := false, magnify := false, guidance := "") {
        Critical()
        if this.IsBusy()
            return
        if !this.manager.CheckBinding()
            return report.Call("Chưa khóa cửa sổ. Vào Điều khiển, chọn Wolvesville rồi bấm Khóa HWND.")
        if this.manager.hidden && !this.manager.TryRestore()
            return report.Call("Không thể hiện cửa sổ đã ẩn. Bấm Khôi phục trong Điều khiển rồi thử lại.")

        hwnd := this.manager.bound.hwnd
        panel.Hide()
        overlay := 0
        try {
            WinActivate(hwnd)
            if !WinWaitActive(hwnd, , 2)
                throw Error("Không thể đưa cửa sổ Wolvesville ra trước.")
            Sleep(100)
            DllCall("dwmapi\DwmFlush", "Int")
            area := this.VisibleClient(hwnd)
            client := this.ClientArea(hwnd)
            if !area || !WinActive(hwnd)
                throw Error("Chưa thấy vùng game trên màn hình. Hãy mở cửa sổ Wolvesville rồi thử lại.")
            frozen := ScreenBitmap.Copy(area.w, area.h, area.x, area.y)
            overlay := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Kéo chọn ảnh mẫu")
            overlay.AddPicture("x0 y0 w" area.w " h" area.h, "HBITMAP:*" frozen.handle)
            overlay.SetFont("s10 cWhite", "Segoe UI")
            hintText := point ? "  Bấm một điểm • Esc để hủy  " : "  Giữ chuột trái và kéo • Esc để hủy  "
            if guidance {
                overlay.SetFont("s15 Bold cWhite", "Segoe UI")
                hintText := "  " guidance " • Esc để hủy  "
            }
            hint := overlay.AddText("x8 y8 Background262626", hintText)
            lines := []
            Loop 4
                lines.Push(overlay.AddText("x0 y0 w1 h1 Hidden Background00E5FF"))
            zoom := magnify && area.w >= 24 && area.h >= 24
                ? overlay.AddPicture("x0 y0 w120 h120 Hidden +Border") : 0
            if zoom
                zoom.Enabled := false
            this.capture := {overlay: overlay, frozen: frozen, area: area, lines: lines, hint: hint,
                client: client, hwnd: hwnd, panel: panel, report: report, save: save, start: 0, focusLostAt: 0,
                point: point, zoom: zoom, zoomAt: 0, zoomBitmap: 0}
            overlay.OnEvent("Escape", (*) => this.EndCapture("Đã hủy chọn vùng."))
            overlay.OnEvent("Close", (*) => this.EndCapture("Đã hủy chọn vùng."))
            overlay.Show(Format("x{} y{} w{} h{}", area.x, area.y, area.w, area.h))
            if !WinActive(overlay.Hwnd)
                WinActivate(overlay.Hwnd)
            if !WinWaitActive(overlay.Hwnd, , 1)
                throw Error("Không thể mở lớp kéo chọn vùng.")
            this.manager.UpdateControls()
            SetTimer(this.selectionWatchTimer, 100)
        } catch as err {
            if this.capture
                this.EndCapture(err.Message)
            else {
                if overlay
                    overlay.Destroy()
                if !this.manager.studio
                    panel.Show()
                report.Call(err.Message)
            }
        }
    }

    WatchSelection() {
        capture := this.capture
        if !capture
            return
        if WinActive(capture.overlay.Hwnd) {
            capture.focusLostAt := 0
        } else if !capture.focusLostAt {
            capture.focusLostAt := A_TickCount
        } else if A_TickCount - capture.focusLostAt >= 650 {
            this.EndCapture("Đã hủy vì lớp chọn vùng mất tiêu điểm.")
        }
    }

    SelectionMouse(wParam, lParam, message, hwnd) {
        capture := this.capture
        if !capture
            return
        overlay := capture.overlay.Hwnd
        if hwnd != overlay && !DllCall("IsChild", "Ptr", overlay, "Ptr", hwnd, "Int")
            return
        if message != 0x0201 && !capture.start && !(message = 0x0200 && capture.zoom)
            return
        Critical()
        mouse := Buffer(4)
        NumPut("UInt", lParam & 0xFFFFFFFF, mouse)
        point := Buffer(8)
        NumPut("Int", NumGet(mouse, 0, "Short"), "Int", NumGet(mouse, 2, "Short"), point)
        if hwnd != overlay {
            DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", point)
            DllCall("ScreenToClient", "Ptr", overlay, "Ptr", point)
        }
        x := Max(0, Min(capture.area.w - 1, NumGet(point, 0, "Int")))
        y := Max(0, Min(capture.area.h - 1, NumGet(point, 4, "Int")))
        if message = 0x0200 && capture.zoom && A_TickCount - capture.zoomAt >= 40 {
            capture.zoomAt := A_TickCount
            try {
                cropped := ScreenBitmap.Copy(24, 24, Max(0, Min(x - 12, capture.area.w - 24)),
                    Max(0, Min(y - 12, capture.area.h - 24)), capture.frozen.handle)
                capture.zoom.Value := "*w120 *h120 HBITMAP:*" cropped.handle
                capture.zoomBitmap := cropped
                capture.zoom.Move(x + 140 < capture.area.w ? x + 16 : Max(0, x - 136),
                    y + 140 < capture.area.h ? y + 16 : Max(0, y - 136))
                capture.zoom.Visible := true
            }
        }
        if message = 0x0200 && !capture.start
            return
        if message = 0x0201 {
            capture.start := {x: x, y: y}
            DllCall("SetCapture", "Ptr", overlay, "Ptr")
            return 0
        }
        left := Min(x, capture.start.x)
        top := Min(y, capture.start.y)
        width := Abs(x - capture.start.x) + 1
        height := Abs(y - capture.start.y) + 1
        if message = 0x0200 {
            capture.lines[1].Move(left, top, width, 2)
            capture.lines[2].Move(left, top+height-1, width, 2)
            capture.lines[3].Move(left, top, 2, height)
            capture.lines[4].Move(left+width-1, top, 2, height)
            for line in capture.lines
                line.Visible := true
            return 0
        }
        capture.start := 0
        DllCall("ReleaseCapture")
        if capture.point
            left := x, top := y, width := height := 1
        if !capture.point && (width < 8 || height < 8) {
            for line in capture.lines
                line.Visible := false
            capture.hint.Text := "  Vùng quá nhỏ. Kéo lại ít nhất 8 × 8 điểm ảnh • Esc để hủy  "
            return 0
        }
        try {
            this.EndCapture(capture.save.Call(capture, left, top, width, height))
        } catch as err {
            this.EndCapture("Không lưu được vùng chọn. " err.Message)
        }
        return 0
    }

    EndCapture(note := "") {
        SetTimer(this.selectionWatchTimer, 0)
        if !this.capture
            return
        capture := this.capture
        this.capture := 0
        if DllCall("GetCapture", "Ptr") = capture.overlay.Hwnd
            DllCall("ReleaseCapture")
        capture.overlay.Destroy()
        if note {
            if !this.manager.studio
                capture.panel.Show()
            capture.report.Call(note)
            this.manager.UpdateControls()
        }
    }

    Dispose() {
        SetTimer(this.poll, 0)
        SetTimer(this.startCheck, 0)
        this.setup.templates := Map()
        this.rules.Release()
        this.EndCapture()
    }
}

class ScreenBitmap {
    __New(handle, width, height) {
        this.handle := handle
        this.w := width
        this.h := height
    }

    __Delete() {
        DllCall("gdi32\DeleteObject", "Ptr", this.handle)
    }

    static FromHandle(handle) {
        if !handle
            throw Error("Không mở được ảnh mẫu.")
        info := Buffer(A_PtrSize = 8 ? 32 : 24, 0) ; BITMAP
        if !DllCall("gdi32\GetObjectW", "Ptr", handle, "Int", info.Size, "Ptr", info, "Int") {
            failure := OSError()
            DllCall("gdi32\DeleteObject", "Ptr", handle)
            throw failure
        }
        return ScreenBitmap(handle, NumGet(info, 4, "Int"), NumGet(info, 8, "Int"))
    }

    static Copy(width, height, x, y, sourceBitmap := 0, sourceWidth := 0, sourceHeight := 0, hwnd := 0) {
        desktop := DllCall("GetDC", "Ptr", 0, "Ptr")
        if !desktop
            throw OSError()
        source := desktop
        destination := previousSource := previousDestination := bitmap := 0
        try {
            if sourceBitmap {
                source := DllCall("gdi32\CreateCompatibleDC", "Ptr", desktop, "Ptr")
                if !source
                    throw OSError()
                previousSource := DllCall("gdi32\SelectObject", "Ptr", source, "Ptr", sourceBitmap, "Ptr")
                if !previousSource
                    throw OSError()
            }
            destination := DllCall("gdi32\CreateCompatibleDC", "Ptr", desktop, "Ptr")
            bitmap := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", desktop, "Int", width, "Int", height, "Ptr")
            if !destination || !bitmap
                throw OSError()
            previousDestination := DllCall("gdi32\SelectObject", "Ptr", destination, "Ptr", bitmap, "Ptr")
            if !previousDestination
                throw OSError()
            if hwnd {
                ; Initialize capture so an app that does not paint is detectable.
                DllCall("gdi32\PatBlt", "Ptr", destination, "Int", 0, "Int", 0, "Int", width, "Int", height, "UInt", 0x00000042)
                ok := DllCall("user32\PrintWindow", "Ptr", hwnd, "Ptr", destination, "UInt", 3, "Int")
            } else if sourceWidth && sourceHeight {
                DllCall("gdi32\SetStretchBltMode", "Ptr", destination, "Int", 4)
                ok := DllCall("gdi32\StretchBlt", "Ptr", destination, "Int", 0, "Int", 0, "Int", width, "Int", height,
                    "Ptr", source, "Int", x, "Int", y, "Int", sourceWidth, "Int", sourceHeight, "UInt", 0x00CC0020, "Int")
            } else
                ok := DllCall("gdi32\BitBlt", "Ptr", destination, "Int", 0, "Int", 0,
                    "Int", width, "Int", height, "Ptr", source, "Int", x, "Int", y, "UInt", 0x00CC0020, "Int")
            if !ok
                throw OSError()
            result := ScreenBitmap(bitmap, width, height)
            bitmap := 0
            return result
        } finally {
            if previousDestination
                DllCall("gdi32\SelectObject", "Ptr", destination, "Ptr", previousDestination, "Ptr")
            if destination
                DllCall("gdi32\DeleteDC", "Ptr", destination)
            if bitmap
                DllCall("gdi32\DeleteObject", "Ptr", bitmap)
            if previousSource
                DllCall("gdi32\SelectObject", "Ptr", source, "Ptr", previousSource, "Ptr")
            if sourceBitmap && source
                DllCall("gdi32\DeleteDC", "Ptr", source)
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", desktop)
        }
    }

    Pixels() {
        if this.HasOwnProp("pixelBuffer")
            return this.pixelBuffer
        info := Buffer(40, 0)
        NumPut("UInt", 40, "Int", this.w, "Int", -this.h, "UShort", 1, "UShort", 32, info)
        pixels := Buffer(this.w * this.h * 4)
        dc := DllCall("GetDC", "Ptr", 0, "Ptr")
        if !dc
            throw OSError()
        try {
            if DllCall("gdi32\GetDIBits", "Ptr", dc, "Ptr", this.handle, "UInt", 0, "UInt", this.h,
                "Ptr", pixels, "Ptr", info, "UInt", 0, "Int") != this.h
                throw Error("Không đọc được điểm ảnh của khung hình.")
        } finally DllCall("ReleaseDC", "Ptr", 0, "Ptr", dc)
        return this.pixelBuffer := pixels
    }

    ColorAt(x, y) => NumGet(this.Pixels(), 4 * (y * this.w + x), "UInt") & 0xFFFFFF

    IsFlat(color) {
        Loop 9 {
            y := (A_Index - 1) * (this.h - 1) // 8
            Loop 9
                if this.ColorAt((A_Index - 1) * (this.w - 1) // 8, y) != color
                    return false
        }
        return true
    }

    FindPixels(sample, x, y, w, h, tolerance) {
        left := Max(0, x), top := Max(0, y)
        right := Min(this.w, x + w) - sample.w
        bottom := Min(this.h, y + h) - sample.h
        pixels := this.Pixels(), reference := sample.Pixels()
        centerX := sample.w // 2, centerY := sample.h // 2
        anchors := [[centerX, centerY], [sample.w - 1, sample.h - 1], [0, 0]]
        for anchor in anchors
            anchor.Push(sample.ColorAt(anchor[1], anchor[2]))
        Loop Max(0, bottom - top + 1) {
            row := top + A_Index - 1
            Loop Max(0, right - left + 1) {
                col := left + A_Index - 1
                for anchor in anchors
                    if !ScreenBitmap.ColorsMatch(NumGet(pixels, 4 * ((row + anchor[2]) * this.w + col + anchor[1]), "UInt"),
                        anchor[3], tolerance)
                        continue 2
                if this.PixelsMatch(pixels, reference, col, row, sample.w, sample.h, tolerance)
                    return {x: col, y: row}
            }
        }
        return 0
    }

    PixelsMatch(pixels, reference, col, row, w, h, tolerance) {
        Loop h {
            current := ((row + A_Index - 1) * this.w + col) * 4
            expected := (A_Index - 1) * w * 4
            Loop w {
                if !ScreenBitmap.ColorsMatch(NumGet(pixels, current, "UInt"), NumGet(reference, expected, "UInt"), tolerance)
                    return false
                current += 4, expected += 4
            }
        }
        return true
    }

    static ColorsMatch(actual, expected, tolerance) {
        return Abs((actual & 255) - (expected & 255)) <= tolerance
            && Abs(((actual >> 8) & 255) - ((expected >> 8) & 255)) <= tolerance
            && Abs(((actual >> 16) & 255) - ((expected >> 16) & 255)) <= tolerance
    }

    SavePng(path) {
        input := Buffer(A_PtrSize = 8 ? 24 : 16, 0) ; GdiplusStartupInput
        NumPut("UInt", 1, input)
        token := image := 0
        library := DllCall("LoadLibraryW", "WStr", "gdiplus.dll", "Ptr")
        if !library
            throw OSError()
        temp := path "." DllCall("GetCurrentProcessId", "UInt") ".tmp"
        try {
            result := DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", input, "Ptr", 0, "Int")
            if result != 0
                throw Error("GDI+ không khởi tạo được (" result ").")
            result := DllCall("gdiplus\GdipCreateBitmapFromHBITMAP", "Ptr", this.handle, "Ptr", 0, "Ptr*", &image, "Int")
            if result != 0
                throw Error("GDI+ không đọc được bitmap (" result ").")
            png := Buffer(16)
            DllCall("ole32\CLSIDFromString", "WStr", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", png)
            result := DllCall("gdiplus\GdipSaveImageToFile", "Ptr", image, "WStr", temp, "Ptr", png, "Ptr", 0, "Int")
            if result != 0
                throw Error("GDI+ không ghi được PNG (" result ").")
            FileMove(temp, path)
        } finally {
            if image
                DllCall("gdiplus\GdipDisposeImage", "Ptr", image)
            if token
                DllCall("gdiplus\GdiplusShutdown", "Ptr", token)
            DllCall("FreeLibrary", "Ptr", library)
            if FileExist(temp)
                FileDelete(temp)
        }
    }
}

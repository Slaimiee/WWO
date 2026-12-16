#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Include %A_LineFile%\..\wolvesville-rules.ahk
#Include %A_LineFile%\..\wolvesville-ocr.ahk
#Include %A_LineFile%\..\wolvesville-actions.ahk
#Include %A_LineFile%\..\wolvesville-setup.ahk
#Include %A_LineFile%\..\WorkerState.ahk
#Include %A_LineFile%\..\Legacy\IniMigration.ahk
#Include %A_LineFile%\..\wolvesville-transmit.ahk
#Include %A_LineFile%\..\wolvesville-program.ahk
#Include %A_LineFile%\..\wolvesville-expressions.ahk
#Include %A_LineFile%\..\wolvesville-json.ahk
#Include %A_LineFile%\..\StudioBridge.ahk
#Include %A_LineFile%\..\Recorder.ahk
#Include %A_LineFile%\..\MatchReports.ahk
#Include *i %A_LineFile%\..\..\Lib\FindText.ahk
#Include %A_LineFile%\..\wolvesville-studio-bridge.ahk

if A_ScriptName != "wolvesville-studio-engine.ahk" || A_Args.Length != 2
    || !RegExMatch(A_Args[1], "^WolvesvilleStudio-[0-9a-f]{32}$") || !IsInteger(A_Args[2]) || !ProcessExist(Integer(A_Args[2]))
    ExitApp()

CoordMode("Pixel", "Screen")
CoordMode("Mouse", "Screen")
InstallMouseHook()
manager := WolvesvilleWindows()
studioBridge := WolvesvilleStudioBridge(manager, A_Args[1], manager.studioPid)

ProfileDirectory() {
    root := EnvGet("WOLVESVILLE_PROFILE")
    return root != "" ? root : A_ScriptDir "\.."
}

LegacyConfigPath(name) {
    original := ProfileDirectory() "\" name
    if !FileExist(original) && EnvGet("WOLVESVILLE_LEGACY_DEFAULTS") = "1"
        return A_ScriptDir "\Legacy\" name
    return original
}

#HotIf IsSet(manager) && manager.macro.state != "idle"
F8::manager.macro.Pause()
F9::manager.macro.RequestStop()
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
        this.resources := resources != "" ? resources : ProfileDirectory() "\Resources"
        this.setup := WolvesvilleSetup(this)
        this.steps := this.setup.steps
        this.state := "idle"
        this.scanning := false
        this.stopRequested := false
        this.matchInputCheckAt := 0
        this.pendingScanSince := Map()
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
        this.reports := WolvesvilleMatchReports(this, this.manager.studio ? EnvGet("WOLVESVILLE_REPORTS") : "")

        gui := manager.gui
        WolvesvilleLine(gui, 30, 453, 779)
        this.startButton := gui.AddButton("x30 y467 w112", "Bắt đầu")
        this.pauseButton := gui.AddButton("x+8 yp w132", "Tạm ngưng (F8)")
        this.stopButton := gui.AddButton("x+8 yp w132", "Kết thúc (F9)")
        this.message := gui.AddText("x30 y508 w779 r2", "Khóa cửa sổ trong Kết nối & Thư viện, rồi kiểm tra Kịch bản.")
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
            this.reports.Reset()
            this.step := this.setup.entry
            this.verifying := false
            this.match := 0
            this.homeMatch := 0
            this.matchReady := 0
            this.startPending := 0
            this.scanLastStep := ""
            this.previousImageScan := 0
            this.nextScan := A_TickCount + 600
            this.state := "running"
            this.manager.UpdateControls()
            this.message.Text := "Bắt đầu luồng phòng. F8 tạm ngưng, F9 kết thúc."
            if !this.background {
                WinActivate(this.manager.bound.hwnd)
                if !WinWaitActive(this.manager.bound.hwnd, , 2)
                    throw Error("Không thể đưa cửa sổ đã khóa ra trước. Hãy mở cửa sổ đó và thử lại.")
            }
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
            this.pendingScanSince.Clear()
            this.match := 0
            this.homeMatch := 0
            if this.startPending {
                this.startPending.retryAt := A_TickCount + 4000
            }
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
        this.pendingScanSince.Clear()
        this.previousImageScan := 0
        this.setup.templates := Map()
        this.reports.Reset()
        this.rules.Release()
        this.liveStatus.Text := ""
        this.message.Text := message
        this.manager.UpdateControls()
    }

    RequestStop() {
        Critical()
        if this.scanning
            this.stopRequested := true
        else
            this.Stop()
    }

    ScanCheckpoint() {
        if !this.scanning
            return
        if A_TickCount - this.lastScanYield >= 25 {
            this.lastScanYield := A_TickCount
            Critical("Off")
            Sleep(-1)
            Critical()
        }
        if this.stopRequested || this.state != "running"
            throw Error("Đã yêu cầu dừng quét.")
    }

    Scan() {
        global studioBridge
        Critical()
        if this.scanning || this.state != "running" || A_TickCount < this.nextScan || !this.manager.CheckBinding()
            return
        this.scanning := true
        this.stopRequested := false
        this.lastScanYield := A_TickCount
        this.currentImageScan := 0
        this.scanItems := Map()
        this.scanStartedAt := A_TickCount
        this.scanTimings := Map()
        this.scanFocus := ""
        this.scanStage := "Luồng phòng"
        this.lastScanReportAt := 0
        try this.ScanFrame()
        catch as err {
            if !this.stopRequested && this.state = "running"
                this.Stop("Macro đã dừng do lỗi quét ảnh. " err.Message)
        } finally {
            if IsSet(studioBridge)
                this.PublishScanProgress(true)
            this.previousImageScan := this.state = "running" && !this.stopRequested ? this.currentImageScan : 0
            this.currentImageScan := 0
            this.scanning := false
            if this.stopRequested {
                this.stopRequested := false
                this.Stop()
            }
            if IsSet(studioBridge)
                studioBridge.PublishState()
        }
    }

    ScanProgress(kind, id, name, state, detail := "", group := "") {
        if !this.scanning
            return
        key := kind "/" id
        now := A_TickCount
        if state = "pending" && !this.pendingScanSince.Has(key)
            this.pendingScanSince[key] := now
        else if state != "pending" && state != "scanning" && this.pendingScanSince.Has(key)
            this.pendingScanSince.Delete(key)
        pendingMs := now - this.pendingScanSince.Get(key, now)
        this.scanItems[key] := {kind: kind, name: name, state: state, detail: detail, group: group, pendingMs: pendingMs}
        if state = "scanning" {
            this.scanFocus := key
            this.PublishScanProgress()
        } else if this.scanFocus = key
            this.scanFocus := ""
    }

    PublishScanProgress(finished := false) {
        global studioBridge
        if !IsSet(studioBridge) || (!finished && this.lastScanReportAt && A_TickCount - this.lastScanReportAt < 180)
            return
        this.lastScanReportAt := A_TickCount
        if finished {
            for key in this.pendingScanSince.Clone() {
                item := this.scanItems.Get(key, 0)
                if !item || item.state != "pending"
                    this.pendingScanSince.Delete(key)
            }
        }
        elapsed := A_TickCount - this.scanStartedAt
        phase := InStr(this.scanStage, "Trong trận") = 1 ? this.rules.actions.clock.phase : ""
        studioBridge.PublishScan({stage: this.scanStage, focus: finished ? "" : this.scanFocus,
            finished: WolvesvilleJson.Bool(finished), lastStep: this.scanLastStep, items: this.scanItems,
            elapsedMs: elapsed, timings: this.scanTimings, phase: phase})
    }

    RecordScanTime(stage, start) {
        if this.scanning
            this.scanTimings[stage] := this.scanTimings.Get(stage, 0) + A_TickCount - start
    }

    ScanFrame() {
        hwnd := this.manager.bound.hwnd
        if !this.background && !WinActive(hwnd) {
            this.scanStage := "Chờ cửa sổ đã khóa được đưa ra trước"
            this.match := 0
            this.homeMatch := 0
            this.rules.ResetScan()
            this.rules.actions.ClearLive()
            scope := !this.verifying && this.step = this.setup.after ? 0 : this.setup.ScanSignals(this.step, this.verifying)
            this.rules.actions.tx.Sample(hwnd, this.ClientArea(hwnd), Map(), 0, 0, true, scope)
            this.rules.actions.Report(!scope)
            this.message.Text := "Đang chờ cửa sổ Wolvesville đã khóa được đưa ra trước."
            return
        }
        client := this.ClientArea(hwnd)
        area := this.background ? client : this.VisibleClient(hwnd)
        if !area {
            this.scanStage := "Chờ thấy vùng client của cửa sổ"
            return
        }
        cache := Map()
        if this.setup.home && this.step != this.setup.entry && this.RecoverHome(hwnd, area, client, cache)
            return
        if this.startPending {
            this.scanStage := "Xác nhận đã bắt đầu trận"
            this.ConfirmStarted(hwnd, area, client, cache)
            return
        }
        verifyRoom := this.verifying
        returning := this.setup.IsReturning(this.step)
        inMatch := !verifyRoom && !returning && this.step = this.setup.after && A_TickCount >= this.matchReady
        this.scanStage := verifyRoom || returning ? "Sau trận · tìm đường về phòng"
            : inMatch ? "Trong trận"
            : this.steps[this.step].stage = 3 ? "Sau trận" : "Vào phòng và bắt đầu trận"
        result := 0
        priorityExit := false
        if inMatch {
            checkedAt := A_TickCount
            result := this.FindMatchExit(hwnd, area, client, cache)
            this.RecordScanTime("exitCheck", checkedAt)
            priorityExit := !!result
            if !result {
                phaseStarted := A_TickCount
                this.rules.actions.Update(hwnd, client, cache)
                this.RecordScanTime("phaseOcr", phaseStarted)
                clock := this.rules.actions.clock
                if clock.phase && clock.time != 0 {
                    signalStarted := A_TickCount
                    this.rules.RefreshSignals(hwnd, client, cache, this.setup.MatchSignals(), true)
                    this.RecordScanTime("signals", signalStarted)
                    exitStarted := A_TickCount
                    result := this.FindMatchExit(hwnd, area, client, cache, true)
                    this.RecordScanTime("exitCheck", exitStarted)
                    priorityExit := !!result
                    ; ClickTarget rechecks the live result screen before sending input.
                    if !result
                        result := this.setup.FindGroupStep(hwnd, area, client, cache)
                    if !result {
                        this.match := 0
                        this.message.Text := "Đang theo dõi trận · " clock.phase "."
                        this.RunMatchActions(hwnd, client, cache, checkedAt)
                        return
                    }
                } else {
                    ; Retain match receivers during a blank timer frame and add only needed recovery receivers.
                    recoveryScope := this.setup.MatchSignals()
                    for name in this.setup.ScanSignals(this.step, false)
                        recoveryScope[name] := true
                    this.rules.RefreshSignals(hwnd, client, cache, recoveryScope, true)
                    if this.TryRecoverLobby(hwnd, area, client, cache)
                        return
                    result := this.setup.FindReadyStep(this.step, false, hwnd, area, client, cache)
                    if !result && (this.TryRecoverFlow(hwnd, area, client, cache))
                        return
                    if !result {
                        this.scanStage := "Trong trận · chờ đọc lại đồng hồ"
                        this.message.Text := "Đang chờ OCR đọc lại pha. Các thao tác trong trận tạm chờ."
                        this.match := 0
                        return
                    }
                }
            }
            if result && this.steps[result.index].stage = 3
                this.PublishMatchExit(result.index, hwnd, client, cache)
        } else {
            this.rules.actions.ClearLive()
            scope := this.setup.ScanSignals(this.step, verifyRoom)
            this.rules.actions.tx.Sample(hwnd, client, cache, 0, 0, false, scope)
            this.rules.actions.Report(false)
            if returning && !verifyRoom && this.TryRecoverLobby(hwnd, area, client, cache)
                return
        }
        this.ScanCheckpoint()
        if verifyRoom
            this.message.Text := "Đã bấm nút về phòng. Đang chờ nhận diện giao diện phòng."
        else if this.step = this.setup.after
            this.message.Text := "Đang theo dõi trận. Chờ bước " this.steps[this.step].label "."
        if !result
            result := this.setup.FindReadyStep(this.step, verifyRoom, hwnd, area, client, cache)
        if !result && !inMatch && !verifyRoom && !returning && this.steps[this.step].stage < 3 {
            this.rules.actions.Update(hwnd, client, cache)
            if this.HasMatchEvidence(hwnd, client, cache) {
                this.EnterConfirmedMatch()
                return
            }
        }
        if result && !inMatch && this.steps[this.step].stage < 3 && this.steps[result.index].stage = 3 {
            this.PublishMatchExit(result.index, hwnd, client, cache)
            priorityExit := true
        }
        if !result && !inMatch && this.TryRecoverFlow(hwnd, area, client, cache)
            return
        if !result && inMatch
            result := this.setup.FindGroupStep(hwnd, area, client, cache)
        if !result {
            if !verifyRoom
                this.message.Text := inMatch ? "Đang theo dõi trận và các bước đủ điều kiện."
                    : "Đang quét các bước đủ điều kiện trong Luồng phòng."
            this.match := 0
            if inMatch
                this.RunMatchActions(hwnd, client, cache, checkedAt)
            return
        }
        index := result.index
        found := result.area
        step := this.steps[index]
        if index != this.step
            this.message.Text := "Đã nhận diện bước đủ điều kiện: " step.label "."
        x := found.x
        y := found.y
        fixedStart := index = this.setup.start && step.HasOwnProp("clickRegion")
        if !verifyRoom && index = this.setup.start
            this.reports.Lobby()
        if !priorityExit && (!this.match || this.match.index != index
            || (!fixedStart && (Abs(x - this.match.x) > 3 || Abs(y - this.match.y) > 3))) {
            this.match := {index: index, x: x, y: y, since: A_TickCount}
            if !verifyRoom && index = this.setup.start {
                this.setup.ScanStep(index, "waiting", "Đã thấy nút · chờ 1,5 giây")
                this.message.Text := "Đã thấy Start Game. Đang chờ 1,5 giây trước khi bấm."
                SetTimer(this.startCheck, -1500)
            }
            return
        }
        if verifyRoom {
            this.reports.Lobby()
            this.setup.ScanStep(index, "done", "Đã nhận diện giao diện phòng")
            this.step := this.setup.start
            this.verifying := false
            this.match := 0
            this.setup.completedSteps.Clear()
            this.rules.ResetRound()
            this.message.Text := "Đã trở lại phòng. Đang chờ Start Game."
            return
        }
        if index = this.setup.start && A_TickCount - this.match.since < 1500 {
            this.setup.ScanStep(index, "waiting", "Đã thấy nút · chờ 1,5 giây")
            this.message.Text := "Đã thấy Start Game. Đang chờ 1,5 giây trước khi bấm."
            return
        }
        reportCaptured := this.reports.BeforeContinue(step, hwnd, client, cache)
        try clicked := step.wait || this.setup.ClickMatch(step, hwnd, client, found)
        finally {
            if reportCaptured
                this.reports.Schedule()
        }
        if !clicked {
            this.setup.ScanStep(index, "error", "Đã nhận diện · chưa bấm được")
            this.message.Text := "Đã nhận diện " step.label " nhưng chưa bấm được. Kiểm tra vùng bấm và cửa sổ đã khóa."
            return
        }
        if inMatch && step.stage = 3 && this.scanStage != "Sau trận"
            this.rules.CancelRoundWork()
        if index = this.setup.start {
            this.scanLastStep := step.label
            this.setup.ScanStep(index, "done", "Đã bấm · chờ xác nhận chuyển màn hình")
            SetTimer(this.startCheck, 0)
            this.rules.ResetRound()
            this.startPending := {retryAt: A_TickCount + 4000, attempts: 1}
            this.message.Text := "Đã gửi thao tác bấm Start Game. Đang xác nhận chuyển màn hình."
            this.match := 0
            return
        }
        this.setup.completedSteps[index] := true
        this.scanLastStep := step.label
        this.setup.ScanStep(index, "done", step.wait ? "Đã xác nhận" : "Đã bấm")
        this.message.Text := "Đã thực hiện bước " step.label "."
        if step.stage = 6 {
            this.match := 0
            this.nextScan := A_TickCount + 700
            return
        }
        if this.setup.next.Has(index) {
            this.step := this.setup.next[index]
        } else {
            this.step := this.setup.confirm
            this.verifying := true
        }
        this.match := 0
        this.nextScan := A_TickCount + (priorityExit ? 0 : 700)
    }

    FindMatchExit(hwnd, area, client, cache, includeGated := false) {
        for index in this.setup.afterMatch {
            step := this.steps[index]
            if !this.setup.completedSteps.Has(index) && (includeGated || (!step.group && !this.setup.ReceiveName(step)))
                && this.setup.CanScanStep(index)
                && (found := this.setup.Find(index, hwnd, area, client, cache))
                return {index: index, area: found}
        }
        return 0
    }

    TryRecoverFlow(hwnd, area, client, cache, allRoom := false) {
        result := this.setup.FindRecoveryStep(this.step, allRoom || this.verifying, hwnd, area, client, cache)
        if !result
            return false
        return this.ApplyFlowRecovery(result.index)
    }

    TryRecoverLobby(hwnd, area, client, cache) {
        index := this.setup.start
        if this.setup.CanScanStep(index) && this.setup.Find(index, hwnd, area, client, cache)
            return this.ApplyFlowRecovery(index)
        return false
    }

    ApplyFlowRecovery(index) {
        this.step := index
        if index = this.setup.start
            this.reports.Lobby()
        else
            this.reports.Reset()
        this.verifying := false
        this.startPending := 0
        this.matchReady := 0
        this.homeMatch := 0
        this.match := 0
        this.setup.completedSteps.Clear()
        SetTimer(this.startCheck, 0)
        this.rules.ResetRound()
        this.rules.actions.Report(false)
        this.nextScan := A_TickCount
        this.scanStage := "Phát hiện màn hình trước"
        this.message.Text := "Đã trở về luồng phòng · " this.steps[this.step].label "."
        return true
    }

    PublishMatchExit(index, hwnd, client, cache) {
        this.scanStage := "Sau trận"
        this.rules.CancelRoundWork()
        actions := this.rules.actions
        actions.ClearLive()
        scope := Map()
        scope.CaseSense := "Off"
        for item in actions.tx.items {
            if item.region = this.steps[index].region || item.name = "End Game"
                scope[item.name] := true
            ; The end signal may read a result heading outside the button region.
            if item.mode = 2 && item.stop && actions.tx.state.Has(item.name)
                scope[item.stop] := true
        }
        ; A recognized, eligible post-round button is also evidence for the built-in end signal.
        confirmedEnd := ObjBindMethod(this, "PublishConfirmedEnd")
        actions.tx.Sample(hwnd, client, cache, confirmedEnd, 0, false, scope, false)
        confirmedEnd.Call()
        actions.Report(false)
    }

    PublishConfirmedEnd() {
        actions := this.rules.actions
        for item in actions.tx.items {
            if item.name != "End Game" || item.owner || actions.live.Has(item.name)
                continue
            actions.live[item.name] := {seat: 0, seats: Map(), signal: "",
                deadline: 0x7FFFFFFFFFFFFFFF, payload: {type: "Value", value: WolvesvilleJson.True}}
            this.ScanProgress("signal", item.name, item.name, "matched", "Đã nhận diện giao diện sau trận")
            break
        }
    }

    RunMatchActions(hwnd, client, cache, checkedAt) {
        this.matchInputCheckAt := checkedAt
        started := A_TickCount
        try this.rules.RunFrame(hwnd, client, cache)
        finally {
            this.matchInputCheckAt := 0
            this.RecordScanTime("rules", started)
        }
        if this.rules.actions.clock.phase {
            this.reports.Match(false)
            this.reports.ObserveRole(hwnd, client, cache)
        }
    }

    ConfirmStarted(hwnd, area, client, cache) {
        pending := this.startPending
        index := this.setup.start
        if this.FindMatchExit(hwnd, area, client, cache) {
            this.startPending := 0
            this.step := this.setup.after
            this.matchReady := this.nextScan := A_TickCount
            return
        }
        this.rules.actions.Update(hwnd, client, cache)
        if this.HasMatchEvidence(hwnd, client, cache) {
            this.EnterConfirmedMatch()
            return
        }
        this.SampleIntroRole(hwnd, client, cache)
        found := this.setup.Find(index, hwnd, area, client, cache)
        if !found {
            this.setup.ScanStep(index, "waiting", "Nút Start đã biến mất · chờ nhận diện pha trong trận")
            if A_TickCount >= pending.retryAt {
                pending.retryAt := A_TickCount + 1000
                this.rules.actions.tx.Sample(hwnd, client, cache, 0, 0, false, this.setup.ScanSignals(index, true))
                this.TryRecoverFlow(hwnd, area, client, cache, true)
            }
            return
        }
        this.setup.ScanStep(index, "waiting", "Nút Start vẫn còn · đang chờ game chuyển màn hình")
        if A_TickCount < pending.retryAt
            return
        if pending.attempts >= 3 {
            this.message.Text := "Start Game vẫn còn sau 3 lần bấm. Đang chờ game chuyển màn hình. Kiểm tra vùng bấm hoặc thử chạy thường."
            return
        }
        this.rules.actions.ClearLive()
        this.rules.actions.tx.Sample(hwnd, client, cache, 0, 0, false, this.setup.ScanSignals(index, false))
        if !this.setup.IsReady(this.steps[index]) {
            this.message.Text := "Đang xác nhận chuyển màn hình. Tín hiệu của bước Start Game đang tắt."
            return
        }
        pending.retryAt := A_TickCount + 4000
        if this.setup.ClickMatch(this.steps[index], hwnd, client, found) {
            pending.attempts += 1
            this.message.Text := "Start Game vẫn còn. Đã thử bấm lại lần " pending.attempts "."
        } else {
            this.message.Text := "Start Game vẫn còn nhưng chưa bấm lại được. Kiểm tra vùng bấm và cửa sổ đã khóa."
        }
    }

    HasMatchEvidence(hwnd, client, cache) {
        actions := this.rules.actions
        if actions.clock.phase
            return true
        for item in actions.tx.items
            if item.name = "In Game" && !item.owner {
                try return !!actions.tx.Matches(item, hwnd, client, cache)
                catch {
                    this.ScanCheckpoint()
                    return false
                }
            }
        return false
    }

    IntroRoleScope() {
        scope := Map()
        scope.CaseSense := "Off"
        for item in this.rules.actions.tx.items
            if item.region = "role" && item.mode = 2 && item.stop = "End Game"
                scope[item.name] := true
        return scope
    }

    SampleIntroRole(hwnd, client, cache) {
        actions := this.rules.actions
        scope := this.IntroRoleScope()
        if scope.Count {
            actions.tx.Sample(hwnd, client, cache, 0, 0, false, scope, false)
            actions.Report(false)
        }
    }

    EnterConfirmedMatch() {
        ; Retain role cards actually seen during the intro, without running match rules on the loading screen.
        this.reports.Match(!!this.startPending)
        tx := this.rules.actions.tx
        intro := Map()
        if this.startPending {
            for name in this.IntroRoleScope()
                if tx.state.Has(name) && tx.state[name].latched && tx.published.Has(name)
                    intro[name] := {state: tx.state[name], value: tx.published[name]}
        }
        this.startPending := 0
        this.rules.ResetRound(true)
        for name, detection in intro {
            tx.state[name] := detection.state
            tx.published[name] := detection.value
        }
        this.setup.completedSteps.Clear()
        this.step := this.setup.after
        this.matchReady := this.nextScan := A_TickCount
        this.message.Text := "Đã nhận diện pha trong trận."
    }

    Find(hwnd, area, templates, cache := unset, search := 0) {
        if !area
            return 0
        if this.background {
            client := this.ClientArea(hwnd)
            frame := this.BackgroundFrame(hwnd, client, IsSet(cache) ? cache : Map())
            if search {
                fresh := frame
                x := area.x - client.x, y := area.y - client.y
                if search.HasOwnProp("hit") {
                    hit := search.hit
                    if fresh.PixelsMatch(fresh.Pixels(), hit.bitmap.Pixels(), hit.x, hit.y,
                        hit.bitmap.w, hit.bitmap.h, this.tolerance, hit.bitmap.HasOwnProp("masked"))
                        return this.ImagePosition(hit, client)
                    search.DeleteProp("hit")
                }
                if search.HasOwnProp("miss") {
                    if fresh == search.frame || fresh.SamePixels(search.frame, x, y, area.w, area.h) {
                        search.frame := fresh
                        return 0
                    }
                    search.DeleteProp("miss")
                    search.DeleteProp("frame")
                }
                if !search.HasOwnProp("frame")
                    search.frame := fresh
                frame := search.frame
            } else if this.scanning && (!this.currentImageScan || this.currentImageScan.frame == frame) {
                if !this.currentImageScan
                    this.currentImageScan := {frame: frame, matches: Map(), unchanged: Map()}
                scan := this.currentImageScan
                region := Format("{}|{}|{}|{}|{}|{}", area.x - client.x, area.y - client.y,
                    area.w, area.h, area.HasOwnProp("sx") ? area.sx : 1, area.HasOwnProp("sy") ? area.sy : 1)
                previous := this.previousImageScan
                results := scan.matches
                if !results.Has(templates)
                    results[templates] := Map()
                matches := results[templates]
                if matches.Has(region)
                    return this.ImagePosition(matches[region], client)
                if previous && previous.matches.Has(templates) && previous.matches[templates].Has(region) {
                    if !scan.unchanged.Has(region)
                        scan.unchanged[region] := frame.SamePixels(previous.frame, area.x - client.x, area.y - client.y, area.w, area.h)
                    if scan.unchanged[region] {
                        matches[region] := previous.matches[templates][region]
                        return this.ImagePosition(matches[region], client)
                    }
                }
            }
        }
        sx := area.HasOwnProp("sx") ? area.sx : 1
        sy := area.HasOwnProp("sy") ? area.sy : 1
        seen := Map()
        attempt := 0
        ; Try the calibrated size for all variants before trying object size changes.
        ratios := area.HasOwnProp("exactScale") ? [1] : area.HasOwnProp("calibrated") && area.calibrated
            ? [1, 0.95, 1.05] : [1, 0.95, 1.05, 0.9, 1.1, 0.8, 1.2]
        for ratio in ratios {
            for sample in templates {
                this.ScanCheckpoint()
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
                attempt += 1
                if search {
                    if attempt < search.attempt
                        continue
                    search.attempt := attempt
                    if A_TickCount >= search.until
                        return -1
                }
                bitmap := this.ScaledSample(sample, w, h)
                if this.background {
                    hit := frame.FindPixels(bitmap, area.x - client.x, area.y - client.y, area.w, area.h,
                        this.tolerance, ObjBindMethod(this, "ScanCheckpoint"), search)
                    if !IsObject(hit) && hit = -1
                        return -1
                    if search
                        search.row := -1
                    if hit {
                        match := {x: hit.x, y: hit.y, w: w, h: h, label: sample.label}
                        if search {
                            search.attempt := 1
                            search.DeleteProp("frame")
                            if fresh != frame && !fresh.PixelsMatch(fresh.Pixels(), bitmap.Pixels(), hit.x, hit.y, w, h,
                                this.tolerance, bitmap.HasOwnProp("masked"))
                                return -1
                            match.bitmap := bitmap
                            search.hit := match
                        }
                        if IsSet(matches)
                            matches[region] := match
                        return this.ImagePosition(match, client)
                    }
                    continue
                }
                if bitmap.HasOwnProp("masked") {
                    if !IsSet(visible)
                        visible := ScreenBitmap.Copy(area.w, area.h, area.x, area.y)
                    hit := visible.FindPixels(bitmap, 0, 0, area.w, area.h, this.tolerance, ObjBindMethod(this, "ScanCheckpoint"))
                    if hit && WinActive(hwnd) && this.OwnsArea(hwnd, area.x + hit.x, area.y + hit.y, w, h)
                        return {x: area.x + hit.x, y: area.y + hit.y, w: w, h: h, label: sample.label}
                    continue
                }
                if ImageSearch(&x, &y, area.x, area.y, area.x + area.w - 1, area.y + area.h - 1,
                    "*" this.tolerance " HBITMAP:*" bitmap.handle)
                    && WinActive(hwnd) && this.OwnsArea(hwnd, x, y, w, h)
                    return {x: x, y: y, w: w, h: h, label: sample.label}
            }
        }
        if IsSet(matches)
            matches[region] := 0
        if search {
            search.attempt := 1
            search.miss := true
        }
        return 0
    }

    ImagePosition(match, client) => match
        ? {x: client.x + match.x, y: client.y + match.y, w: match.w, h: match.h, label: match.label} : 0

    FindResizedButton(hwnd, area, variants, cache) {
        if Abs(area.sx - 1) < 0.03 && Abs(area.sy - 1) < 0.03
            return 0
        if !variants.HasOwnProp("resizeButtons")
            variants.resizeButtons := Map()
        key := area.sx "|" area.sy
        if !variants.resizeButtons.Has(key) {
            if variants.resizeButtons.Count >= 4
                variants.resizeButtons.Clear()
            stable := []
            for sample in variants {
                if sample.bitmap.HasOwnProp("masked")
                    continue
                width := Max(1, Round(sample.bitmap.w * area.sx))
                height := Max(1, Round(sample.bitmap.h * area.sy))
                if width > area.w || height > area.h
                    continue
                bitmap := this.ScaledSample(sample, width, height)
                if candidate := bitmap.StableButton(ObjBindMethod(this, "ScanCheckpoint"))
                    stable.Push({bitmap: candidate, label: sample.label})
            }
            variants.resizeButtons[key] := stable
        }
        stable := variants.resizeButtons[key]
        if !stable.Length
            return 0
        ; These templates were already resized to client pixels.
        bounds := {x: area.x, y: area.y, w: area.w, h: area.h, exactScale: true, sx: 1, sy: 1}
        return this.Find(hwnd, bounds, stable, cache)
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
            scaled := ScreenBitmap.Copy(w, h, 0, 0, original.handle, original.w, original.h)
            if original.HasOwnProp("masked")
                scaled.ScaleMask(original)
            sample.scaled[key] := scaled
        }
        return sample.scaled[key]
    }

    BackgroundFrame(hwnd, client, cache) {
        if WinGetMinMax(hwnd) = -1
            throw Error("Hãy khôi phục cửa sổ đã thu nhỏ trước khi chạy ngầm.")
        if !cache.Has("backgroundFrame") {
            started := A_TickCount
            frame := ScreenBitmap.Copy(client.w, client.h, 0, 0, 0, 0, 0, hwnd)
            this.RecordScanTime("capture", started)
            first := frame.ColorAt(0, 0)
            if first = 0 && frame.IsFlat(first)
                throw Error("Cửa sổ trả về ảnh trống khi quét ngầm. Hãy thử khôi phục cửa sổ hoặc dùng chế độ quét thường.")
            cache["backgroundFrame"] := frame
        }
        return cache["backgroundFrame"]
    }

    ClickTarget(hwnd, x, y, focusEdit := false) {
        this.ScanCheckpoint()
        if !this.manager.CheckBinding() || this.manager.bound.hwnd != hwnd
            return false
        if !this.CanSendMatchInput(hwnd)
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
                    if focusEdit && WinActive(hwnd) && WinGetClass(target) = "Edit"
                        ControlFocus(target)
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

    CanSendMatchInput(hwnd) {
        if this.matchInputCheckAt = -1
            return false
        if this.matchInputCheckAt && A_TickCount - this.matchInputCheckAt >= this.interval {
            this.matchInputCheckAt := A_TickCount
            client := this.ClientArea(hwnd)
            area := this.background ? client : this.VisibleClient(hwnd)
            if area && this.FindMatchExit(hwnd, area, client, Map()) {
                this.matchInputCheckAt := -1
                this.nextScan := A_TickCount
                return false
            }
        }
        return true
    }

    KeyTarget(hwnd) {
        thread := DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "Ptr", 0, "UInt")
        info := Buffer(8 + 6 * A_PtrSize + 16, 0)
        NumPut("UInt", info.Size, info)
        if thread && DllCall("GetGUIThreadInfo", "UInt", thread, "Ptr", info, "Int") {
            focus := NumGet(info, 8 + A_PtrSize, "Ptr")
            if focus && DllCall("GetAncestor", "Ptr", focus, "UInt", 2, "Ptr") = hwnd
                return focus
        }
        return hwnd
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
            this.startPending := 0
            this.setup.completedSteps.Clear()
            this.match := 0
            this.homeMatch := 0
            SetTimer(this.startCheck, 0)
            this.rules.ResetRound()
            this.reports.Reset()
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
            try {
                bitmap := ScreenBitmap.FromHandle(LoadPicture(sample.path))
                bitmap.LoadMask(sample.path)
            }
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

    static Copy(width, height, x, y, sourceBitmap := 0, sourceWidth := 0, sourceHeight := 0, hwnd := 0, padding := 0, fill := 0, copies := 1) {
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
            totalWidth := width * copies + (copies - 1) * 8 + padding * 2
            totalHeight := height + padding * 2
            bitmap := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", desktop, "Int", totalWidth, "Int", totalHeight, "Ptr")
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
                if padding {
                    bounds := Buffer(16, 0)
                    NumPut("Int", totalWidth, "Int", totalHeight, bounds, 8)
                    color := ((fill & 255) << 16) | (fill & 0xFF00) | (fill >> 16)
                    brush := DllCall("gdi32\CreateSolidBrush", "UInt", color, "Ptr")
                    if !brush
                        throw OSError()
                    try DllCall("user32\FillRect", "Ptr", destination, "Ptr", bounds, "Ptr", brush, "Int")
                    finally DllCall("gdi32\DeleteObject", "Ptr", brush)
                }
                DllCall("gdi32\SetStretchBltMode", "Ptr", destination, "Int", 4)
                Loop copies {
                    offset := padding + (A_Index - 1) * (width + 8)
                    ok := DllCall("gdi32\StretchBlt", "Ptr", destination, "Int", offset, "Int", padding, "Int", width, "Int", height,
                        "Ptr", source, "Int", x, "Int", y, "Int", sourceWidth, "Int", sourceHeight, "UInt", 0x00CC0020, "Int")
                    if !ok
                        break
                }
            } else
                ok := DllCall("gdi32\BitBlt", "Ptr", destination, "Int", 0, "Int", 0,
                    "Int", width, "Int", height, "Ptr", source, "Int", x, "Int", y, "UInt", 0x00CC0020, "Int")
            if !ok
                throw OSError()
            result := ScreenBitmap(bitmap, totalWidth, totalHeight)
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

    LoadMask(path) {
        input := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
        NumPut("UInt", 1, input)
        token := image := 0
        library := DllCall("LoadLibraryW", "WStr", "gdiplus.dll", "Ptr")
        if !library
            throw OSError()
        try {
            if DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", input, "Ptr", 0, "Int")
                || DllCall("gdiplus\GdipCreateBitmapFromFile", "WStr", path, "Ptr*", &image, "Int")
                throw Error("Không đọc được vùng trong suốt của ảnh PNG.")
            flags := 0
            DllCall("gdiplus\GdipGetImageFlags", "Ptr", image, "UInt*", &flags, "Int")
            if !(flags & 6)
                return
            rect := Buffer(16, 0)
            NumPut("Int", this.w, "Int", this.h, rect, 8)
            data := Buffer(16 + A_PtrSize * 2, 0)
            if DllCall("gdiplus\GdipBitmapLockBits", "Ptr", image, "Ptr", rect, "UInt", 1, "Int", 0x26200A, "Ptr", data, "Int")
                throw Error("Không đọc được điểm ảnh PNG.")
            try {
                stride := NumGet(data, 8, "Int"), start := NumGet(data, 16, "Ptr")
                pixels := Buffer(this.w * this.h * 4)
                Loop this.h
                    DllCall("ntdll\RtlMoveMemory", "Ptr", pixels.Ptr + (A_Index - 1) * this.w * 4,
                        "Ptr", start + (A_Index - 1) * stride, "UPtr", this.w * 4)
                Loop this.w * this.h {
                    if NumGet(pixels, (A_Index - 1) * 4 + 3, "UChar") < 128 {
                        this.masked := true
                        this.pixelBuffer := pixels
                        break
                    }
                }
            } finally DllCall("gdiplus\GdipBitmapUnlockBits", "Ptr", image, "Ptr", data, "Int")
        } finally {
            if image
                DllCall("gdiplus\GdipDisposeImage", "Ptr", image)
            if token
                DllCall("gdiplus\GdiplusShutdown", "Ptr", token)
            DllCall("FreeLibrary", "Ptr", library)
        }
    }

    ScaleMask(original) {
        pixels := Buffer(this.w * this.h * 4)
        reference := original.Pixels()
        Loop this.h {
            row := A_Index - 1
            offset := (row * original.h // this.h) * original.w
            Loop this.w {
                col := A_Index - 1
                color := NumGet(reference, (offset + col * original.w // this.w) * 4, "UInt")
                NumPut("UInt", color, pixels, (row * this.w + col) * 4)
            }
        }
        this.masked := true
        this.pixelBuffer := pixels
    }

    IsFlat(color) {
        Loop 9 {
            y := (A_Index - 1) * (this.h - 1) // 8
            Loop 9
                if this.ColorAt((A_Index - 1) * (this.w - 1) // 8, y) != color
                    return false
        }
        return true
    }

    FindPixels(sample, x, y, w, h, tolerance, checkpoint := 0, search := 0) {
        left := Max(0, x), top := Max(0, y)
        right := Min(this.w, x + w) - sample.w
        bottom := Min(this.h, y + h) - sample.h
        if right < left || bottom < top
            return 0
        pixels := this.Pixels(), reference := sample.Pixels()
        if sample.HasOwnProp("resizeForeground")
            return this.FindStableButton(sample, pixels, left, top, right, bottom, tolerance, checkpoint)
        masked := sample.HasOwnProp("masked")
        anchors := sample.MatchAnchors()
        if !anchors.Length
            return 0
        width := Min(this.w, x + w) - left
        height := Min(this.h, y + h) - top
        flat := this.UniformArea(left, top, width, height)
        ; All candidate offsets in a solid area have the same result.
        if flat >= 0
            return this.PixelsMatch(pixels, reference, left, top, sample.w, sample.h, tolerance, masked)
                ? {x: left, y: top} : 0
        palette := search ? 0 : this.SmallPalette(left, top, width, height, checkpoint)
        if palette {
            for anchor in anchors {
                present := false
                for color in palette
                    if ScreenBitmap.ColorsMatch(color, anchor[3], tolerance) {
                        present := true
                        break
                    }
                if !present
                    return 0
            }
        }
        first := anchors[1]
        minBlue := Max(0, (first[3] & 255) - tolerance)
        maxBlue := Min(255, (first[3] & 255) + tolerance)
        columns := right - left + 1
        firstRow := search ? Max(top, search.row) : top
        Loop bottom - firstRow + 1 {
            if checkpoint
                checkpoint.Call()
            row := firstRow + A_Index - 1
            if search && A_TickCount >= search.until {
                search.row := row
                return -1
            }
            offset := 4 * ((row + first[2]) * this.w + left + first[1])
            Loop columns {
                color := NumGet(pixels, offset, "UInt")
                offset += 4
                blue := color & 255
                if blue < minBlue || blue > maxBlue || !ScreenBitmap.ColorsMatch(color, first[3], tolerance)
                    continue
                col := left + A_Index - 1
                for index, anchor in anchors {
                    if index = 1
                        continue
                    if !ScreenBitmap.ColorsMatch(NumGet(pixels, 4 * ((row + anchor[2]) * this.w + col + anchor[1]), "UInt"),
                        anchor[3], tolerance)
                        continue 2
                }
                if this.PixelsMatch(pixels, reference, col, row, sample.w, sample.h, tolerance, masked)
                    return {x: col, y: row}
            }
        }
        return 0
    }

    MatchAnchors() {
        if this.HasOwnProp("anchors")
            return this.anchors
        sample := this
        centerX := sample.w // 2, centerY := sample.h // 2
        anchors := [[centerX, centerY], [sample.w - 1, sample.h - 1], [0, 0]]
        if sample.HasOwnProp("masked") {
            reference := sample.Pixels()
            anchors := []
            Loop sample.w * sample.h {
                index := A_Index - 1
                color := NumGet(reference, index * 4, "UInt")
                if color >> 24 >= 128 {
                    anchors.Push([Mod(index, sample.w), index // sample.w, color])
                    if anchors.Length = 3
                        break
                }
            }
        } else {
            for anchor in anchors
                anchor.Push(sample.ColorAt(anchor[1], anchor[2]))
            color := anchors[3][3]
            best := 0
            Loop 9 {
                y := (A_Index - 1) * (sample.h - 1) // 8
                Loop 9 {
                    x := (A_Index - 1) * (sample.w - 1) // 8
                    candidate := sample.ColorAt(x, y)
                    distance := Abs((candidate & 255) - (color & 255))
                        + Abs(((candidate >> 8) & 255) - ((color >> 8) & 255))
                        + Abs((candidate >> 16) - (color >> 16))
                    if distance > best {
                        best := distance
                        strongest := [x, y, candidate]
                    }
                }
            }
            if best
                anchors.InsertAt(1, strongest)
        }
        return this.anchors := anchors
    }

    SamePixels(other, x, y, w, h) {
        if this.w != other.w || this.h != other.h || x < 0 || y < 0 || x + w > this.w || y + h > this.h
            return false
        a := this.Pixels(), b := other.Pixels()
        stride := this.w * 4
        offset := y * stride + x * 4
        Loop h {
            if DllCall("msvcrt\memcmp", "Ptr", a.Ptr + offset, "Ptr", b.Ptr + offset, "UPtr", w * 4, "CDecl Int")
                return false
            offset += stride
        }
        return true
    }

    UniformArea(x, y, w, h) {
        if w < 1 || h < 1
            return -1
        if !this.HasOwnProp("uniformAreas")
            this.uniformAreas := Map()
        key := Format("{}|{}|{}|{}", x, y, w, h)
        if this.uniformAreas.Has(key)
            return this.uniformAreas[key]
        pixels := this.Pixels()
        stride := this.w * 4
        start := pixels.Ptr + y * stride + x * 4
        if w > 1 && DllCall("msvcrt\memcmp", "Ptr", start, "Ptr", start + 4, "UPtr", (w - 1) * 4, "CDecl Int")
            return this.uniformAreas[key] := -1
        row := start
        Loop h - 1 {
            row += stride
            if DllCall("msvcrt\memcmp", "Ptr", start, "Ptr", row, "UPtr", w * 4, "CDecl Int")
                return this.uniformAreas[key] := -1
        }
        return this.uniformAreas[key] := this.ColorAt(x, y)
    }

    StableButton(checkpoint) {
        if this.w < 12 || this.h < 8
            return 0
        pixels := this.Pixels()
        background := NumGet(pixels, 0, "UInt")
        stride := this.w * 4
        foreground := []
        backdrop := []
        Loop this.h - 2 {
            checkpoint.Call()
            y := A_Index
            Loop this.w - 2 {
                x := A_Index
                offset := y * stride + x * 4
                color := NumGet(pixels, offset, "UInt")
                if !ScreenBitmap.ColorsMatch(color, background, 58) {
                    foreground.Push([x, y, color])
                    continue
                }
                if !ScreenBitmap.ColorsMatch(color, NumGet(pixels, offset - 4, "UInt"), 14)
                    || !ScreenBitmap.ColorsMatch(color, NumGet(pixels, offset + 4, "UInt"), 14)
                    || !ScreenBitmap.ColorsMatch(color, NumGet(pixels, offset - stride, "UInt"), 14)
                    || !ScreenBitmap.ColorsMatch(color, NumGet(pixels, offset + stride, "UInt"), 14)
                    continue
                if Mod(x, 7) = 1 && Mod(y, 5) = 1
                    backdrop.Push([x, y, color])
            }
        }
        ; A resized solid area cannot safely stand in for the button label.
        if foreground.Length < 16 || backdrop.Length < 16
            return 0
        copy := ScreenBitmap.Copy(this.w, this.h, 0, 0, this.handle)
        copy.masked := true
        copy.resizeForeground := []
        stride := Max(1, foreground.Length // 80)
        Loop Ceil(foreground.Length / stride)
            copy.resizeForeground.Push(foreground[1 + (A_Index - 1) * stride])
        copy.resizeBackdrop := backdrop
        copy.resizeColor := background
        return copy
    }

    FindStableButton(sample, pixels, left, top, right, bottom, tolerance, checkpoint) {
        if this.UniformArea(left, top, right - left + sample.w, bottom - top + sample.h) >= 0
            return 0
        stride := this.w * 4
        backdrop := sample.resizeBackdrop
        foreground := sample.resizeForeground
        colorTolerance := Max(tolerance, 24)
        inkTolerance := Max(tolerance, 62)
        Loop bottom - top + 1 {
            if checkpoint
                checkpoint.Call()
            row := top + A_Index - 1
            Loop right - left + 1 {
                col := left + A_Index - 1
                offset := row * stride + col * 4
                misses := 0
                for pixel in foreground {
                    pos := offset + pixel[2] * stride + pixel[1] * 4
                    if this.ButtonInk(pixels, pos, pixel[3], sample.resizeColor, inkTolerance)
                        || this.ButtonInk(pixels, pos - 4, pixel[3], sample.resizeColor, inkTolerance)
                        || this.ButtonInk(pixels, pos + 4, pixel[3], sample.resizeColor, inkTolerance)
                        || this.ButtonInk(pixels, pos - stride, pixel[3], sample.resizeColor, inkTolerance)
                        || this.ButtonInk(pixels, pos + stride, pixel[3], sample.resizeColor, inkTolerance)
                        continue
                    misses += 1
                    if misses * 5 > foreground.Length
                        continue 2
                }
                misses := 0
                for pixel in backdrop {
                    pos := offset + pixel[2] * stride + pixel[1] * 4
                    if !ScreenBitmap.ColorsMatch(NumGet(pixels, pos, "UInt"), pixel[3], colorTolerance) {
                        misses += 1
                        if misses * 40 > backdrop.Length
                            continue 2
                    }
                }
                return {x: col, y: row}
            }
        }
        return 0
    }

    ButtonInk(pixels, offset, ink, background, tolerance) {
        color := NumGet(pixels, offset, "UInt")
        return !ScreenBitmap.ColorsMatch(color, background, 48) && ScreenBitmap.ColorsMatch(color, ink, tolerance)
    }

    SmallPalette(x, y, w, h, checkpoint) {
        if !this.HasOwnProp("areaPalettes")
            this.areaPalettes := Map()
        key := Format("{}|{}|{}|{}", x, y, w, h)
        if this.areaPalettes.Has(key)
            return this.areaPalettes[key]
        colors := Map()
        pixels := this.Pixels()
        Loop h {
            if checkpoint
                checkpoint.Call()
            offset := 4 * ((y + A_Index - 1) * this.w + x)
            Loop w {
                color := NumGet(pixels, offset, "UInt") & 0xFFFFFF
                if !colors.Has(color) {
                    colors[color] := true
                    if colors.Count > 128
                        return this.areaPalettes[key] := 0
                }
                offset += 4
            }
        }
        return this.areaPalettes[key] := colors
    }

    PixelsMatch(pixels, reference, col, row, w, h, tolerance, masked) {
        Loop h {
            current := ((row + A_Index - 1) * this.w + col) * 4
            expected := (A_Index - 1) * w * 4
            Loop w {
                color := NumGet(reference, expected, "UInt")
                if (!masked || color >> 24 >= 128) && !ScreenBitmap.ColorsMatch(NumGet(pixels, current, "UInt"), color, tolerance)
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

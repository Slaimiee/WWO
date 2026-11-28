#Requires AutoHotkey v2.0
#SingleInstance Force

CoordMode("Pixel", "Screen")
CoordMode("Mouse", "Screen")
InstallMouseHook()
manager := WolvesvilleWindows()

#HotIf IsSet(manager) && manager.macro.state != "idle"
F8::manager.macro.Pause()
F9::manager.macro.Stop()
#HotIf

class WolvesvilleWindows {
    __New() {
        this.windows := Map()
        this.bound := 0
        this.hidden := 0

        this.gui := Gui(, "Macro Wolvesville")
        this.gui.SetFont("s10", "Segoe UI")
        this.gui.AddText(, "Mở app Wolvesville, chọn cửa sổ trong danh sách rồi khóa HWND.")
        this.list := this.gui.AddListView("xm w746 r9 -Multi", ["Loại", "Tiêu đề cửa sổ", "Tiến trình", "HWND"])
        for column, width in [92, 362, 164, 104]
            this.list.ModifyCol(column, width)

        this.gui.AddButton("xm w112", "Quét lại").OnEvent("Click", ObjBindMethod(this, "ManualRefresh"))
        this.bindButton := this.gui.AddButton("x+8 yp w112", "Khóa HWND")
        this.unlockButton := this.gui.AddButton("x+8 yp w112", "Bỏ khóa")
        this.offscreenButton := this.gui.AddButton("x+8 yp w132", "Đẩy khỏi màn hình")
        this.bottomButton := this.gui.AddButton("x+8 yp w118", "Đưa xuống đáy")
        this.restoreButton := this.gui.AddButton("x+8 yp w112", "Khôi phục")

        this.boundText := this.gui.AddText("xm w746", "")
        this.status := this.gui.AddText("xm w746 r2", "Danh sách tự cập nhật mỗi 2 giây.")
        this.macro := WolvesvilleMacro(this)
        this.bindButton.OnEvent("Click", ObjBindMethod(this, "Bind"))
        this.list.OnEvent("DoubleClick", ObjBindMethod(this, "BindFromRow"))
        this.unlockButton.OnEvent("Click", ObjBindMethod(this, "Unlock"))
        this.offscreenButton.OnEvent("Click", ObjBindMethod(this, "Hide", "offscreen"))
        this.bottomButton.OnEvent("Click", ObjBindMethod(this, "Hide", "bottom"))
        this.restoreButton.OnEvent("Click", ObjBindMethod(this, "ShowWindow"))
        this.gui.OnEvent("Close", (*) => ExitApp())
        OnExit(ObjBindMethod(this, "RestoreOnExit"))

        this.Refresh()
        Critical("Off")
        this.UpdateControls()
        this.gui.Show()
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
                process := ""
                try process := WinGetProcessName(hwnd)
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

    BindFromRow(control, row) {
        if row
            this.Bind()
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
            this.status.Text := "Đã khóa cửa sổ. Mở Tùy chỉnh để lưu ảnh mẫu cho các nút."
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
        this.resources := A_ScriptDir "\Resources"
        this.steps := [
            {label: "Play", file: "play.png"},
            {label: "Custom Game", file: "custom-game.png"},
            {label: "Create Game", file: "create-game.png"},
            {label: "Start Game", file: "start-game.png"},
            {label: "Về phòng sau trận", file: "return-room.png"},
            {label: "Dấu hiệu đã về phòng (tùy chọn)", file: "room.png"}
        ]
        this.state := "idle"
        this.templates := []
        this.settings := 0
        this.capture := 0
        this.interval := 450
        this.tolerance := 8
        this.poll := ObjBindMethod(this, "Scan")
        this.drag := ObjBindMethod(this, "TrackDrag")

        gui := manager.gui
        this.startButton := gui.AddButton("xm w112", "Bắt đầu")
        this.pauseButton := gui.AddButton("x+8 yp w132", "Tạm ngưng (F8)")
        this.stopButton := gui.AddButton("x+8 yp w132", "Kết thúc (F9)")
        this.settingsButton := gui.AddButton("x+8 yp w112", "Tùy chỉnh")
        this.message := gui.AddText("xm w746 r2", "Mở Tùy chỉnh để lưu ảnh của 5 nút trước lần chạy đầu tiên.")
        this.startButton.OnEvent("Click", ObjBindMethod(this, "Start"))
        this.pauseButton.OnEvent("Click", ObjBindMethod(this, "Pause"))
        this.stopButton.OnEvent("Click", (*) => this.Stop())
        this.settingsButton.OnEvent("Click", ObjBindMethod(this, "OpenSettings"))
    }

    IsOwnWindow(hwnd) {
        return hwnd = this.manager.gui.Hwnd
            || (this.settings && hwnd = this.settings.Hwnd)
            || (this.capture && hwnd = this.capture.overlay.Hwnd)
    }

    IsBusy() {
        return this.state != "idle" || !!this.capture
    }

    UpdateControls() {
        this.startButton.Enabled := !this.IsBusy() && !this.manager.hidden
        this.pauseButton.Enabled := this.state != "idle"
        this.pauseButton.Text := this.state = "paused" ? "Tiếp tục (F8)" : "Tạm ngưng (F8)"
        this.stopButton.Enabled := this.state != "idle"
        this.settingsButton.Enabled := !this.IsBusy()
    }

    OpenSettings(*) {
        if this.IsBusy()
            return
        if !this.settings {
            panel := Gui("+Owner" this.manager.gui.Hwnd, "Tùy chỉnh macro Wolvesville")
            panel.SetFont("s10", "Segoe UI")
            panel.AddText("w570 r2", "Mở màn hình có nút trong game. Chọn mẫu bên dưới, bấm Chụp mẫu rồi kéo quanh phần cố định bên trong nút.")
            names := []
            for step in this.steps
                names.Push(step.label)
            this.sample := panel.AddDropDownList("xm w318 Choose1", names)
            panel.AddButton("x+8 yp w125", "Chụp mẫu").OnEvent("Click", ObjBindMethod(this, "BeginCapture"))
            this.sample.OnEvent("Change", (*) => this.UpdateSampleStatus())
            this.sampleStatus := panel.AddText("xm w570 r2", "")
            panel.AddText("xm", "Khoảng quét (ms)")
            this.intervalEdit := panel.AddEdit("x+8 yp-3 w62 Number Limit4", this.interval)
            panel.AddText("x+18 yp+3", "Sai lệch màu (0–80)")
            this.toleranceEdit := panel.AddEdit("x+8 yp-3 w48 Number Limit2", this.tolerance)
            panel.AddButton("xm w125", "Áp dụng").OnEvent("Click", ObjBindMethod(this, "SaveSettings"))
            this.settings := panel
            panel.OnEvent("Close", (*) => panel.Hide())
            panel.OnEvent("Escape", (*) => panel.Hide())
        }
        this.UpdateSampleStatus()
        this.settings.Show()
    }

    UpdateSampleStatus(note := "") {
        step := this.steps[this.sample.Value]
        fileStatus := FileExist(this.resources "\" step.file) ? "Đã có mẫu" : "Chưa có mẫu"
        this.sampleStatus.Text := note ? note : fileStatus " — Resources\" step.file
    }

    SaveSettings(*) {
        interval := this.intervalEdit.Value
        tolerance := this.toleranceEdit.Value
        if !IsInteger(interval) || interval < 150 || interval > 5000
            return this.UpdateSampleStatus("Khoảng quét phải từ 150 đến 5000 ms.")
        if !IsInteger(tolerance) || tolerance < 0 || tolerance > 80
            return this.UpdateSampleStatus("Sai lệch màu phải từ 0 đến 80.")
        this.interval := Integer(interval)
        this.tolerance := Integer(tolerance)
        this.UpdateSampleStatus("Đã áp dụng thông số cho phiên chạy này.")
    }

    Start(*) {
        Critical()
        if this.IsBusy()
            return
        if !this.manager.CheckBinding() {
            this.message.Text := "Chọn cửa sổ Wolvesville và bấm Khóa HWND trước."
            return
        }
        if this.manager.hidden
            return
        try {
            for index, step in this.steps {
                path := this.resources "\" step.file
                if index = 6 && !FileExist(path)
                    break
                if !FileExist(path)
                    throw Error("Chưa có ảnh mẫu cho " step.label ". Mở Tùy chỉnh để chụp mẫu.")
                bitmap := LoadPicture(path)
                if !bitmap
                    throw Error("Không mở được ảnh mẫu " step.file ".")
                this.templates.Push(ScreenBitmap.FromHandle(bitmap))
            }
            if this.settings
                this.settings.Hide()
            this.step := 1
            this.match := 0
            this.nextScan := A_TickCount + 600
            this.state := "running"
            this.manager.UpdateControls()
            this.message.Text := "Đang tìm Play. F8 tạm ngưng, F9 kết thúc."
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
            this.state := "paused"
            this.match := 0
            this.message.Text := "Đã tạm ngưng ở bước " this.steps[this.step].label ". Bấm F8 để tiếp tục."
        } else if this.state = "paused" {
            if !this.manager.CheckBinding()
                return
            this.state := "running"
            this.nextScan := A_TickCount + 600
            try WinActivate(this.manager.bound.hwnd)
            SetTimer(this.poll, this.interval)
        }
        this.manager.UpdateControls()
    }

    Stop(message := "Đã kết thúc macro.") {
        Critical()
        SetTimer(this.poll, 0)
        this.state := "idle"
        this.templates := []
        this.message.Text := message
        this.manager.UpdateControls()
    }

    Scan() {
        Critical()
        if this.state != "running" || A_TickCount < this.nextScan || !this.manager.CheckBinding()
            return
        hwnd := this.manager.bound.hwnd
        if !WinActive(hwnd) {
            this.match := 0
            this.message.Text := "Đang chờ cửa sổ Wolvesville đã khóa được đưa ra trước."
            return
        }
        try {
            area := this.VisibleClient(hwnd)
            verifyRoom := this.step = 6
            template := this.templates[verifyRoom && this.templates.Length = 5 ? 4 : this.step]
            if verifyRoom
                this.message.Text := "Đã bấm nút về phòng. Đang chờ nhận diện giao diện phòng."
            else if this.step = 5
                this.message.Text := "Đang chờ bạn chơi xong và nút về phòng xuất hiện."
            else
                this.message.Text := "Đang tìm nút " this.steps[this.step].label "…"
            if !area || area.w < template.w || area.h < template.h {
                this.match := 0
                return
            }
            if !ImageSearch(&x, &y, area.x, area.y, area.x + area.w - 1, area.y + area.h - 1,
                "*" this.tolerance " HBITMAP:*" template.handle) {
                this.match := 0
                return
            }
            if !WinActive(hwnd) || !this.OwnsArea(hwnd, x, y, template.w, template.h) {
                this.match := 0
                return
            }
            if !this.match || Abs(x - this.match.x) > 3 || Abs(y - this.match.y) > 3 {
                this.match := {x: x, y: y}
                return
            }
            if verifyRoom {
                this.Stop("Đã xác nhận trở lại phòng. Macro đã kết thúc.")
                return
            }
            if GetKeyState("LButton", "P")
                return
            Click(x + template.w // 2, y + template.h // 2)
            this.step += 1
            this.match := 0
            this.nextScan := A_TickCount + 700
        } catch as err {
            this.Stop("Macro đã dừng do lỗi quét ảnh. " err.Message)
        }
    }

    VisibleClient(hwnd) {
        rect := Buffer(16)
        point := Buffer(8, 0)
        if !DllCall("GetClientRect", "Ptr", hwnd, "Ptr", rect, "Int")
            || !DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", point, "Int")
            throw OSError()
        x := NumGet(point, 0, "Int")
        y := NumGet(point, 4, "Int")
        desktopX := SysGet(76)
        desktopY := SysGet(77)
        left := Max(x, desktopX)
        top := Max(y, desktopY)
        right := Min(x + NumGet(rect, 8, "Int"), desktopX + SysGet(78))
        bottom := Min(y + NumGet(rect, 12, "Int"), desktopY + SysGet(79))
        return right > left && bottom > top ? {x: left, y: top, w: right - left, h: bottom - top} : 0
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

    BeginCapture(*) {
        Critical()
        if this.IsBusy()
            return
        if !this.manager.CheckBinding() || this.manager.hidden
            return this.UpdateSampleStatus("Hãy khóa và hiện cửa sổ Wolvesville trước khi chụp.")

        hwnd := this.manager.bound.hwnd
        this.settings.Hide()
        overlay := 0
        try {
            WinActivate(hwnd)
            if !WinWaitActive(hwnd, , 2)
                throw Error("Không thể đưa cửa sổ Wolvesville ra trước.")
            DllCall("dwmapi\DwmFlush", "Int")
            area := this.VisibleClient(hwnd)
            if !area || !WinActive(hwnd) || !this.OwnsArea(hwnd, area.x, area.y, area.w, area.h)
                throw Error("Hãy để trọn vùng game hiển thị và bỏ các cửa sổ đang che nó.")
            frozen := ScreenBitmap.Copy(area.w, area.h, area.x, area.y)
            overlay := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Kéo chọn ảnh mẫu")
            overlay.AddPicture("x0 y0 w" area.w " h" area.h, "HBITMAP:*" frozen.handle)
            overlay.SetFont("s10 cWhite", "Segoe UI")
            overlay.AddText("x8 y8 Background262626", "  Kéo quanh nút • Esc hủy  ")
            lines := []
            Loop 4
                lines.Push(overlay.AddText("x0 y0 w1 h1 Hidden Background00E5FF"))
            this.capture := {overlay: overlay, frozen: frozen, area: area, lines: lines,
                sample: this.sample.Value, start: 0}
            overlay.OnEvent("Escape", (*) => this.EndCapture("Đã hủy chụp mẫu."))
            overlay.OnEvent("Close", (*) => this.EndCapture("Đã hủy chụp mẫu."))
            overlay.Show(Format("x{} y{} w{} h{}", area.x, area.y, area.w, area.h))
            this.manager.UpdateControls()
            SetTimer(this.drag, 16)
        } catch as err {
            if this.capture
                this.EndCapture(err.Message)
            else {
                if overlay
                    overlay.Destroy()
                this.settings.Show()
                this.UpdateSampleStatus(err.Message)
            }
        }
    }

    TrackDrag() {
        Critical()
        capture := this.capture
        if !capture
            return
        if !WinActive(capture.overlay.Hwnd) {
            this.EndCapture("Đã hủy chụp vì cửa sổ chọn vùng mất tiêu điểm.")
            return
        }
        pressed := GetKeyState("LButton", "P")
        MouseGetPos(&screenX, &screenY)
        x := Max(0, Min(capture.area.w - 1, screenX - capture.area.x))
        y := Max(0, Min(capture.area.h - 1, screenY - capture.area.y))
        if !capture.start {
            if pressed && x = screenX-capture.area.x && y = screenY-capture.area.y
                capture.start := {x: x, y: y}
            return
        }
        left := Min(x, capture.start.x)
        top := Min(y, capture.start.y)
        width := Abs(x - capture.start.x) + 1
        height := Abs(y - capture.start.y) + 1
        if pressed {
            capture.lines[1].Move(left, top, width, 2)
            capture.lines[2].Move(left, top+height-1, width, 2)
            capture.lines[3].Move(left, top, 2, height)
            capture.lines[4].Move(left+width-1, top, 2, height)
            for line in capture.lines
                line.Visible := true
            return
        }
        if width < 8 || height < 8 {
            this.EndCapture("Vùng quá nhỏ. Hãy chọn vùng ít nhất 8 × 8 điểm ảnh.")
            return
        }
        try {
            step := this.steps[capture.sample]
            DirCreate(this.resources)
            cropped := ScreenBitmap.Copy(width, height, left, top, capture.frozen.handle)
            cropped.SavePng(this.resources "\" step.file)
            this.EndCapture("Đã lưu Resources\" step.file)
        } catch as err {
            this.EndCapture("Không lưu được ảnh mẫu. " err.Message)
        }
    }

    EndCapture(note := "") {
        SetTimer(this.drag, 0)
        if !this.capture
            return
        this.capture.overlay.Destroy()
        this.capture := 0
        if note {
            this.settings.Show()
            this.UpdateSampleStatus(note)
            this.manager.UpdateControls()
        }
    }

    Dispose() {
        SetTimer(this.poll, 0)
        this.templates := []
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
        info := Buffer(A_PtrSize = 8 ? 32 : 24, 0) ; BITMAP
        if !DllCall("gdi32\GetObjectW", "Ptr", handle, "Int", info.Size, "Ptr", info, "Int") {
            failure := OSError()
            DllCall("gdi32\DeleteObject", "Ptr", handle)
            throw failure
        }
        return ScreenBitmap(handle, NumGet(info, 4, "Int"), NumGet(info, 8, "Int"))
    }

    static Copy(width, height, x, y, sourceBitmap := 0) {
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
            if !previousDestination || !DllCall("gdi32\BitBlt", "Ptr", destination, "Int", 0, "Int", 0,
                "Int", width, "Int", height, "Ptr", source, "Int", x, "Int", y, "UInt", 0x00CC0020, "Int")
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

    SavePng(path) {
        input := Buffer(A_PtrSize = 8 ? 24 : 16, 0) ; GdiplusStartupInput
        NumPut("UInt", 1, input)
        token := image := 0
        library := DllCall("LoadLibraryW", "WStr", "gdiplus.dll", "Ptr")
        if !library
            throw OSError()
        temp := path ".tmp"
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
            FileMove(temp, path, true)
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

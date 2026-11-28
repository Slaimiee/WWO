#NoEnv
SendMode Input
SetWorkingDir %A_ScriptDir%

global toggle := 0
global lastUseTime := 0
global startTime := 0
global horseshoeCount := 0
global loopCount := 0
global isAlwaysOnTop := false

; === GUI ===
Gui, Add, Text,, 🐸 Dank Memer Bot Controller
Gui, Add, Button, gStartBot w120, Start Bot
Gui, Add, Button, gStopBot w120, Stop Bot
Gui, Add, Button, gExitBot w120, Exit
Gui, Add, Button, gToggleAlwaysOnTop vButtonGhim w120, 🔝 Always on Top

Gui, Add, Text,, Run these commands:
Gui, Add, Checkbox, vdoHorse Checked, /use horseshoe
Gui, Add, Checkbox, vdoBeg Checked, pls beg
Gui, Add, Checkbox, vdoHunt Checked, pls hunt
Gui, Add, Checkbox, vdoDig Checked, pls dig
Gui, Add, Checkbox, vdoTidy Checked, pls tidy
Gui, Add, Checkbox, vdoSearch Checked, pls search
Gui, Add, Checkbox, vdoHL Checked, pls hl

Gui, Add, Text, vTimerLabel w240, Horseshoe in: --:-- remaining
Gui, Add, Text, vRuntimeLabel w240, Đã chạy: 00:00
Gui, Add, Text, vHorseCountLabel w240, Horseshoes used: 0
Gui, Add, Text, vLoopCountLabel w240, Loops run: 0

Gui, Show,, Dank Memer Bot GUI
SetTimer, UpdateTimerDisplay, 1000
return

; === Slow typing ===
SendSlow(text) {
    Loop, Parse, text
    {
        Send, %A_LoopField%
        Random, delay, 500, 1200
        Sleep, delay
    }
}

; === START ===
StartBot:
if (toggle = 0) {
    toggle := 1
    Sleep, 2000  ; Chờ 2 giây sau khi nhấn Start
    Gui, Submit, NoHide
    startTime := A_TickCount
    lastUseTime := A_TickCount
    horseshoeCount := 0
    loopCount := 0

    if (doHorse) {
        Send, /
        Sleep, 500
        Send, use horseshoe
        Sleep, 500
        Send, {Enter}
        horseshoeCount++
    }

    SetTimer, MainLoop, 100
}
return

; === STOP ===
StopBot:
toggle := 0
SetTimer, MainLoop, Off
ToolTip, Bot stopped
SetTimer, RemoveToolTip, -2000
return

; === EXIT ===
ExitBot:
ExitApp
return

; === ALWAYS ON TOP ===
ToggleAlwaysOnTop:
isAlwaysOnTop := !isAlwaysOnTop
if (isAlwaysOnTop) {
    WinSet, AlwaysOnTop, On, A
    GuiControl,, ButtonGhim, ✅ On Top
    ToolTip, 🔝 GUI is now pinned (Always on Top)
} else {
    WinSet, AlwaysOnTop, Off, A
    GuiControl,, ButtonGhim, 🔝 Always on Top
    ToolTip, 📌 GUI unpinned (Not always on top)
}
SetTimer, RemoveToolTip, -2000
return

RemoveToolTip:
ToolTip
return

; === MAIN LOOP ===
MainLoop:
if (!toggle)
    return

if (doHorse && (A_TickCount - lastUseTime >= 15 * 60 * 1000)) {
    Send, /
    Sleep, 500
    Send, use horseshoe
    Sleep, 500
    Send, {Enter}
    lastUseTime := A_TickCount
    horseshoeCount++
}

if (doBeg) {
    SendSlow("pls beg")
    Send, {Enter}
    Random, waitBeg, 13000, 16000
    Sleep, waitBeg
    if (!toggle) return
}

if (doHunt) {
    SendSlow("pls hunt")
    Send, {Enter}
    Random, waitHunt, 13000, 16000
    Sleep, waitHunt
    if (!toggle) return
}

if (doDig) {
    SendSlow("pls dig")
    Send, {Enter}
    Random, waitDig, 13000, 16000
    Sleep, waitDig
    if (!toggle) return
}

if (doTidy) {
    SendSlow("pls tidy")
    Send, {Enter}
    Sleep, 2000
    Click, 694, 606
    Random, waitTidy, 13000, 16000
    Sleep, waitTidy
    if (!toggle) return
}

if (doSearch) {
    SendSlow("pls search")
    Send, {Enter}
    Sleep, 2000
    Click, 480, 624
    Random, waitSearch, 13000, 16000
    Sleep, waitSearch
    if (!toggle) return
}

if (doHL) {
    SendSlow("pls hl")
    Send, {Enter}
    Sleep, 2000
    Click, 478, 621
    Random, waitHl, 13000, 16000
    Sleep, waitHl
    if (!toggle) return
}

loopCount++
return

; === CẬP NHẬT THỜI GIAN & SỐ LẦN ===
UpdateTimerDisplay:
if (lastUseTime && doHorse) {
    elapsed := A_TickCount - lastUseTime
    remaining := 15 * 60 * 1000 - elapsed
    if (remaining < 0)
        remaining := 0

    mins := Floor(remaining / 60000)
    secs := Floor(Mod(remaining, 60000) / 1000)
    if (secs < 10)
        secsText := "0" . secs
    else
        secsText := secs

    timeText := "Horseshoe in: " . mins . ":" . secsText . " remaining"
    GuiControl,, TimerLabel, %timeText%
}

if (toggle && startTime) {
    runTime := A_TickCount - startTime
    rmin := Floor(runTime / 60000)
    rsec := Floor(Mod(runTime, 60000) / 1000)
    if (rsec < 10)
        rsecText := "0" . rsec
    else
        rsecText := rsec
    GuiControl,, RuntimeLabel, Đã chạy: %rmin%:%rsecText%
} else {
    GuiControl,, RuntimeLabel, Đã chạy: 00:00
}

GuiControl,, HorseCountLabel, Horseshoes used: %horseshoeCount%
GuiControl,, LoopCountLabel, Loops run: %loopCount%
return

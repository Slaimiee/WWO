#NoEnv
#SingleInstance Force
SendMode Input
SetWorkingDir %A_ScriptDir%

global isAlwaysOnTop := false
global isRunning := false
global isPaused := false
global isStartLocked := false

global wordList := []
global totalWords := 0
global nextWordIndex := 1
global sentCount := 0
global maxCount := 0
global addRandomPrefix := false
global doCtrlA := false
global lastSentWord := ""

; ========================== GIAO DIỆN GLASSMORPHIC ==========================
Gui, +Resize +MinimizeBox +MaximizeBox
Gui, Color, 1B1B2A
Gui, Font, s10 cEAEAF2, Segoe UI

Gui, Add, Text, vLblInput BackgroundTrans, Nhập văn bản (không dấu, cách nhau bởi khoảng trắng):
Gui, Add, Edit, vUserInput w600 r4 BackgroundF5F5F5 c000000

Gui, Add, Text, vLblCount BackgroundTrans, Số lượt thêm khi Continue:
Gui, Add, Edit, vMaxCount w70 BackgroundF5F5F5 c000000, 27

Gui, Add, Checkbox, vAddRandomPrefix BackgroundTrans, Thêm ký tự ngẫu nhiên (a–z, 1–9)
Gui, Add, Checkbox, vDoCtrlA BackgroundTrans, Nhấn Ctrl + A trước khi gõ

Gui, Add, Button, vBtnStart gStartSend w110, ▶ Start
Gui, Add, Button, vBtnStop gPauseSend w110 x+10, ⏸ Stop
Gui, Add, Button, vBtnContinue gContinueSend w110 x+10, ⏩ Continue
Gui, Add, Button, vBtnTop gToggleTop w150 x+10, 🔝 Always on Top
Gui, Add, Button, vBtnExit gExitScript w90 x+10, ❌ Exit

Gui, Add, Text, vStatus w600 BackgroundTrans c9FE8C8, Sẵn sàng.

Gui, Show, w640 h330, Gõ chậm & giới hạn lượt
return


; ========================== GUI SIZE (auto resize) ==========================
GuiSize:
if (A_EventInfo = 1) ; minimized
    return

w := A_GuiWidth
h := A_GuiHeight

; Text input label + edit
GuiControl, MoveDraw, LblInput, % "x10 y10 w" (w-20)
GuiControl, MoveDraw, UserInput, % "x10 y30 w" (w-20) " h80"

; Count label + edit
GuiControl, MoveDraw, LblCount, x10 y120 w220
GuiControl, MoveDraw, MaxCount, x240 y118 w70

; Checkboxes
GuiControl, MoveDraw, AddRandomPrefix, x10 y150 w300
GuiControl, MoveDraw, DoCtrlA, x10 y175 w300

; Buttons: neo phải
btnW := 110
gap := 10
rightMargin := 10
x := w - rightMargin

; Guard chống âm
if (x < 10)
    x := 10

; Exit
x -= 90
if (x < 10)
    x := 10
GuiControl, MoveDraw, BtnExit, % "x" x " y210 w90"

; Top
x -= (150 + gap)
if (x < 10)
    x := 10
GuiControl, MoveDraw, BtnTop, % "x" x " y210 w150"

; Continue
x -= (110 + gap)
if (x < 10)
    x := 10
GuiControl, MoveDraw, BtnContinue, % "x" x " y210 w110"

; Stop
x -= (110 + gap)
if (x < 10)
    x := 10
GuiControl, MoveDraw, BtnStop, % "x" x " y210 w110"

; Start
x -= (110 + gap)
if (x < 10)
    x := 10
GuiControl, MoveDraw, BtnStart, % "x" x " y210 w110"

; Status: neo đáy
statusY := h - 40
if (statusY < 250)
    statusY := 250
GuiControl, MoveDraw, Status, % "x10 y" statusY " w" (w-20)
return


; ========================== HÀM PHỤ ==========================

RandomChar() {
    chars := "abcdefghijklmnopqrstuvwxyz123456789"
    Random, pos, 1, % StrLen(chars)
    return SubStr(chars, pos, 1)
}

CleanWord(word) {
    StringLower, word, word
    word := RegExReplace(word, "[^a-zA-Z0-9 ]", "")
    word := Trim(word)
    return word
}

SendSlow(text, addRandom, doCtrlA) {
    global isRunning

    Loop, Parse, text
    {
        if (!isRunning)
            return false

        Send, {Text}%A_LoopField%
        Random, delay, 2000, 2500
        Sleep, %delay%
    }
    return true
}

; Gửi 1 từ; dùng ký tự ngẫu nhiên để refocus, rồi Ctrl+A để thay thế
SendOneWord(word) {
    global isRunning, addRandomPrefix, doCtrlA
    global lastSentWord

    GuiControl,, Status, Đang gửi: %word% (%sentCount% / %maxCount%)

    ; Bước 1: gõ 1 ký tự ngẫu nhiên để khung chat focus lại
    Random, delay, 2500, 3000
    Sleep, %delay%
    rand := RandomChar()
    Send, {Text}%rand%

    ; Bước 2: chờ ngẫu nhiên cho focus ổn định
    Random, delay, 800, 2000
    Sleep, %delay%

    ; Bước 3: Ctrl+A để chọn ký tự ngẫu nhiên vừa gõ
    Send, ^a
    Random, delay, 500, 1500
    Sleep, %delay%

    ; Bước 4: gõ từ mới, thay thế ký tự ngẫu nhiên
    ok := SendSlow(word, false, false)
    if (!ok)
        return false

    ; Bước 5: Enter để gửi
    Send, {Enter}

    ; Chờ 2–3 giây sau Enter để tránh treo máy
    Random, delay, 2000, 3000
    Sleep, %delay%

    sentCount++
    lastSentWord := word
    return true
}


; ========================== START ==========================

StartSend:
if (isRunning) {
    MsgBox, 48, Đang chạy, Script đang gửi. Bấm Stop trước khi Start lại.
    return
}

; Chặn Start nếu đang ở trạng thái Waiting/Ended (chưa reset)
if (isStartLocked) {
    MsgBox, 48, Chặn Start, Start đã bị khoá sau Stop/hoàn tất.`nBấm Stop lần nữa để reset, hoặc Continue để tiếp tục.
    return
}

Gui, Submit, NoHide

MaxCount := Trim(MaxCount)
if (MaxCount = "" or !RegExMatch(MaxCount, "^\d+$") or MaxCount < 1) {
    MsgBox, 48, Lỗi, "Số lượt" phải là số nguyên dương.
    return
}

if (Trim(UserInput) = "") {
    MsgBox, 48, Lỗi, Hãy nhập văn bản trước.
    return
}

; Khởi tạo phiên gửi mới
wordList := []
totalWords := 0
nextWordIndex := 1
sentCount := 0
maxCount := MaxCount
addRandomPrefix := AddRandomPrefix
doCtrlA := DoCtrlA
lastSentWord := ""

text := UserInput
text := RegExReplace(text, "\r?\n", " ")
text := RegExReplace(text, "\s+", " ")

sentKeys := "|"

Loop, Parse, text, %A_Space%%A_Tab%
{
    rawWord := Trim(A_LoopField)
    if (rawWord = "")
        continue

    cleanWord := CleanWord(rawWord)
    if (cleanWord = "")
        continue

    if (InStr(sentKeys, "|" cleanWord "|"))
        continue

    wordList.Push(cleanWord)
    totalWords++
    sentKeys .= cleanWord . "|"
}

if (totalWords = 0) {
    MsgBox, 48, Lỗi, Không có từ hợp lệ để gửi.
    return
}

; Kiểm tra thiếu từ so với MaxCount -> chặn Start
remaining := maxCount - totalWords
if (remaining > 0) {
    MsgBox, 48, Thiếu từ, Đoạn text chỉ có %totalWords% từ sau lọc.`nCần thêm %remaining% từ nữa để đủ %maxCount% lượt.`n`nHãy thêm từ rồi bấm Start lại.
    TrayTip, Thiếu từ, Cần thêm %remaining% từ nữa để đủ %maxCount% lượt., 5
    return
}

; Khoá MaxCount trong phiên
GuiControl, Disable, MaxCount

; Khoá nút Start
GuiControl, Disable, BtnStart
isStartLocked := true

isRunning := true
isPaused := false

GuiControl,, Status, Bấm vào khung chat trong 5 giây...
Sleep, 5000

if (!isRunning) {
    isRunning := false
    GuiControl,, Status, Đã dừng trước khi bắt đầu.
    return
}

Gosub, SendLoop
return


; ========================== VÒNG LẶP GỬI ==========================

SendLoop:
while (isRunning && nextWordIndex <= totalWords) {
    ; Đạt giới hạn MaxCount -> mở khoá MaxCount để nhập số lượt thêm
    if (sentCount >= maxCount) {
        isRunning := false
        isPaused := true

        nextWord := wordList[nextWordIndex]
        GuiControl,, Status, ⏸ Đã chạm mốc %maxCount% lượt. Từ tiếp theo: %nextWord%. Nhập số lượt thêm rồi bấm Continue.
        TrayTip, Đã chạm mốc, Đã chạm mốc %maxCount% lượt. Từ tiếp theo: %nextWord%., 5
        MsgBox, 48, Đã chạm mốc, Đã chạm mốc %maxCount% lượt.`nTừ tiếp theo sẽ là: %nextWord%.`n`nNhập số lượt thêm rồi bấm Continue để gửi tiếp.
        GuiControl, Enable, MaxCount
        ; Start vẫn khoá
        return
    }

    word := wordList[nextWordIndex]

    ok := SendOneWord(word)

    if (!ok) {
        isPaused := true
        GuiControl,, Status, ⏸ Đã dừng ở từ: %word%. Bấm Continue để gửi tiếp.
        TrayTip, Đã dừng, Script đã dừng ở từ: %word%. Bấm Continue để tiếp tục., 5
        ; Start vẫn khoá
        return
    }

    nextWordIndex++
}

; Hết từ tự nhiên -> mở lại MaxCount, Start vẫn khoá
isRunning := false
GuiControl,, Status, ✅ Đã ghi hết đoạn text: %sentCount% từ duy nhất.
TrayTip, Hoàn tất, Đã ghi hết đoạn text: %sentCount% từ duy nhất., 5
MsgBox, 64, Hoàn tất, Đã ghi hết đoạn text!`nĐã gửi %sentCount% từ duy nhất.
GuiControl, Enable, MaxCount
; Start vẫn khoá
return


; ========================== STOP ==========================

PauseSend:
if (isRunning) {
    ; Lần 1: dừng phiên, giữ vị trí
    isRunning := false
    isPaused := true
    GuiControl,, Status, ⏸ Đã dừng. Bấm Continue để gửi tiếp, hoặc bấm Stop lần nữa để reset.
    TrayTip, Đã dừng, Đã dừng. Bấm Continue để tiếp tục., 5
    ; Start vẫn khoá
    return
}

if (isPaused) {
    ; Lần 2: reset toàn bộ phiên
    wordList := []
    totalWords := 0
    nextWordIndex := 1
    sentCount := 0
    maxCount := 0
    lastSentWord := ""
    isPaused := false

    GuiControl, Enable, MaxCount
    GuiControl, Enable, BtnStart
    isStartLocked := false

    GuiControl,, Status, ♻️ Đã reset phiên. Nhập văn bản và số lượt, rồi bấm Start (hoặc Continue để Start mới).
    TrayTip, Đã reset, Đã xoá phiên cũ. Bấm Start hoặc Continue để bắt đầu mới., 5
    return
}

GuiControl,, Status, Không có tiến trình đang chạy.
return


; ========================== CONTINUE ==========================

ContinueSend:
if (isRunning) {
    MsgBox, 48, Đang chạy, Script đang gửi rồi.
    return
}

; Nếu đã reset (không còn dữ liệu) -> Continue hoạt động như Start
if (totalWords = 0) {
    Gosub, StartSend
    return
}

if (nextWordIndex > totalWords) {
    MsgBox, 48, Hết từ, Đã gửi hết toàn bộ đoạn text.`nHãy thêm từ vào ô văn bản rồi Start phiên mới để gửi tiếp.
    return
}

; Continue luôn cộng thêm m lượt
Gui, Submit, NoHide
MaxCount := Trim(MaxCount)
if (MaxCount = "" or !RegExMatch(MaxCount, "^\d+$") or MaxCount < 1) {
    MsgBox, 48, Lỗi, "Số lượt thêm" phải là số nguyên dương.
    return
}
maxCount := sentCount + MaxCount

; Khoá lại MaxCount trong lúc chạy
GuiControl, Disable, MaxCount

; Start vẫn khoá
GuiControl, Disable, BtnStart
isStartLocked := true

isRunning := true
isPaused := false

GuiControl,, Status, Tiếp tục sau 3 giây... Hãy click vào khung chat.
Sleep, 3000

if (!isRunning) {
    isRunning := false
    GuiControl,, Status, Đã dừng trước khi tiếp tục.
    return
}

Gosub, SendLoop
return


; ========================== CÁC NÚT KHÁC ==========================

ToggleTop:
isAlwaysOnTop := !isAlwaysOnTop
if (isAlwaysOnTop) {
    WinSet, AlwaysOnTop, On, A
    GuiControl,, TopBtn, ✅ On Top
    ToolTip, 🔝 Đã ghim cửa sổ
} else {
    WinSet, AlwaysOnTop, Off, A
    GuiControl,, TopBtn, 🔝 Always on Top
    ToolTip, 📌 Đã bỏ ghim
}
SetTimer, RemoveToolTip, -2000
return

RemoveToolTip:
ToolTip
return

ExitScript:
ExitApp
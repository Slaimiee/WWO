class WolvesvilleOCR {
    __New() {
        this.engine := this.imaging := this.buffers := 0
        this.initialized := false
        result := DllCall("combase\RoInitialize", "UInt", 0, "Int")
        if result < 0 && result != -2147417850 ; RPC_E_CHANGED_MODE
            throw Error("Không khởi tạo được Windows OCR.")
        this.initialized := result >= 0
        ocr := this.Factory("Windows.Media.Ocr.OcrEngine", "{5BFFA85A-3384-3540-9940-699120D428A8}")
        pointer := 0
        ComCall(10, ocr, "Ptr*", &pointer) ; TryCreateFromUserProfileLanguages
        if !pointer
            throw Error("Windows chưa có ngôn ngữ nhận dạng OCR.")
        this.engine := ComValue(13, pointer) ; VT_UNKNOWN preserves the WinRT interface.
        this.imaging := this.Factory("Windows.Graphics.Imaging.SoftwareBitmap", "{DF0385DB-672F-4A9D-806E-C2442F343E86}")
        this.buffers := this.Factory("Windows.Storage.Streams.Buffer", "{71AF914D-C10F-484B-BC50-14BC623B3A27}")
    }

    __Delete() {
        this.engine := this.imaging := this.buffers := 0
        if this.initialized
            DllCall("combase\RoUninitialize")
    }

    Factory(name, iid) {
        string := pointer := 0
        guid := Buffer(16)
        if DllCall("ole32\CLSIDFromString", "WStr", iid, "Ptr", guid, "Int") < 0
            throw Error("Không đọc được mã giao diện Windows OCR.")
        if DllCall("combase\WindowsCreateString", "WStr", name, "UInt", StrLen(name), "Ptr*", &string, "Int") < 0
            throw Error("Không khởi tạo được tên lớp Windows OCR.")
        try {
            if DllCall("combase\RoGetActivationFactory", "Ptr", string, "Ptr", guid, "Ptr*", &pointer, "Int") < 0
                throw Error("Không mở được thành phần Windows OCR.")
            return ComValue(13, pointer)
        } finally {
            DllCall("combase\WindowsDeleteString", "Ptr", string)
        }
    }

    Read(image, checkpoint := 0, phase := false) {
        if image.h > 90 || image.w > 1000
            return this.ReadLines(image, checkpoint)
        if image.UniformArea(0, 0, image.w, image.h) >= 0
            return []
        lines := this.ReadLines(image, checkpoint)
        if lines.Length
            return lines
        if checkpoint
            checkpoint.Call()
        bounds := this.TextBounds(image, checkpoint)
        if !bounds
            bounds := {x: 0, y: 0, w: image.w, h: image.h}
        fill := image.ColorAt(0, 0)
        enlarged := ScreenBitmap.Copy(bounds.w * 2, bounds.h * 2, bounds.x, bounds.y,
            image.handle, bounds.w, bounds.h, 0, 20, fill)
        lines := this.ReadLines(enlarged, checkpoint)
        if lines.Length || bounds.h < 12 || bounds.w > 80
            return lines
        if checkpoint
            checkpoint.Call()
        if phase && bounds.w <= 4 * bounds.h {
            lines := this.ReadRepeated(image, bounds, checkpoint)
            if lines.Length = 1 && RegExMatch(lines[1], "i)^\s*(\d{1,3})\s*s(?:\s*\1\s*s){2}\s*$", &timer)
                return [timer[1] "s"]
        }
        return []
    }

    ReadVoteNumber(image, checkpoint) {
        bounds := this.TextBounds(image, checkpoint)
        if !bounds || bounds.w > 100 || bounds.h < 7 || bounds.w > 2 * bounds.h
            return -1
        ; Windows OCR can drop a lone digit. Accept the fallback only when all copies agree.
        lines := this.ReadRepeated(image, bounds, checkpoint)
        if lines.Length = 1 && RegExMatch(lines[1], "^\s*(\d{1,2})(?:\s*\1){2}\s*$", &digits) && Integer(digits[1]) <= 16
            return Integer(digits[1])
        return -1
    }

    ReadRepeated(image, bounds, checkpoint) {
        repeated := ScreenBitmap.Copy(bounds.w * 2, bounds.h * 2, bounds.x, bounds.y,
            image.handle, bounds.w, bounds.h, 0, 20, image.ColorAt(0, 0), 3)
        return this.ReadLines(repeated, checkpoint)
    }

    TextBounds(image, checkpoint) {
        fill := image.ColorAt(0, 0)
        if !ScreenBitmap.ColorsMatch(fill, image.ColorAt(image.w - 1, 0), 12)
            || !ScreenBitmap.ColorsMatch(fill, image.ColorAt(0, image.h - 1), 12)
            || !ScreenBitmap.ColorsMatch(fill, image.ColorAt(image.w - 1, image.h - 1), 12)
            return 0
        pixels := image.Pixels()
        left := image.w, top := image.h, right := bottom := -1
        Loop image.h {
            if checkpoint
                checkpoint.Call()
            y := A_Index - 1
            offset := y * image.w * 4
            Loop image.w {
                color := NumGet(pixels, offset, "UInt")
                offset += 4
                if ScreenBitmap.ColorsMatch(color, fill, 24)
                    continue
                x := A_Index - 1
                left := Min(left, x), right := Max(right, x)
                top := Min(top, y), bottom := y
            }
        }
        if left < 1 || top < 1 || right >= image.w - 1 || bottom >= image.h - 1 || right < left
            return 0
        return {x: left, y: top, w: right - left + 1, h: bottom - top + 1}
    }

    ReadLines(image, checkpoint) {
        byteCount := image.w * image.h * 4
        pointer := pixels := 0
        ComCall(6, this.buffers, "UInt", byteCount, "Ptr*", &pointer)
        buffer := ComValue(13, pointer)
        bytes := ComObjQuery(buffer, "{905A0FEF-BC53-11DF-8C49-001E4FC686DA}")
        ComCall(3, bytes, "Ptr*", &pixels)
        this.CopyPixels(image, pixels)
        ComCall(8, buffer, "UInt", byteCount) ; IBuffer.Length
        ComCall(10, this.imaging, "Ptr", buffer, "Int", 87, ; BGRA8
            "Int", image.w, "Int", image.h, "Int", 2, "Ptr*", &pointer) ; Ignore alpha
        bitmap := ComValue(13, pointer)
        ComCall(6, this.engine, "Ptr", ComObjValue(bitmap), "Ptr*", &pointer)
        operation := ComValue(13, pointer)
        info := ComObjQuery(operation, "{00000036-0000-0000-C000-000000000046}")
        timeout := A_TickCount + 350
        loop {
            status := 0
            ComCall(7, info, "Int*", &status)
            if status = 1
                break
            if status != 0
                throw Error("Windows OCR không đọc được vùng này.")
            if A_TickCount >= timeout {
                ComCall(9, info)
                throw Error("Windows OCR đọc quá chậm. Hãy vẽ vùng chữ nhỏ hơn.")
            }
            if checkpoint
                checkpoint.Call()
            Sleep(5)
        }
        ComCall(8, operation, "Ptr*", &pointer) ; GetResults
        result := ComValue(13, pointer)
        ComCall(6, result, "Ptr*", &pointer) ; IOcrResult.Lines
        lines := ComValue(13, pointer)
        count := 0
        ComCall(7, lines, "UInt*", &count)
        text := []
        Loop count {
            ComCall(6, lines, "UInt", A_Index - 1, "Ptr*", &pointer)
            line := ComValue(13, pointer)
            string := 0
            ComCall(7, line, "Ptr*", &string)
            try {
                chars := DllCall("combase\WindowsGetStringRawBuffer", "Ptr", string, "Ptr", 0, "Ptr")
                text.Push(chars ? StrGet(chars, "UTF-16") : "")
            } finally {
                DllCall("combase\WindowsDeleteString", "Ptr", string)
            }
        }
        return text
    }

    CopyPixels(image, destination) {
        info := Buffer(40, 0) ; BITMAPINFOHEADER, top-down BGRA
        NumPut("UInt", 40, "Int", image.w, "Int", -image.h, "UShort", 1, "UShort", 32, info)
        dc := DllCall("GetDC", "Ptr", 0, "Ptr")
        if !dc
            throw OSError()
        try {
            rows := DllCall("gdi32\GetDIBits", "Ptr", dc, "Ptr", image.handle, "UInt", 0, "UInt", image.h,
                "Ptr", destination, "Ptr", info, "UInt", 0, "Int")
            if rows != image.h
                throw Error("Không đọc được vùng ảnh để nhận dạng chữ.")
        } finally {
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", dc)
        }
    }
}

class WolvesvilleOCR {
    __New() {
        this.engine := this.imaging := this.buffers := 0
        this.initialized := false
        result := DllCall("combase\RoInitialize", "UInt", 0, "Int")
        if result < 0 && result != -2147417850 ; RPC_E_CHANGED_MODE
            throw Error("Không khởi tạo được Windows OCR.")
        this.initialized := result >= 0
        this.engine := this.CreateEngine()
        this.batchEngines := []
        this.imaging := this.Factory("Windows.Graphics.Imaging.SoftwareBitmap", "{DF0385DB-672F-4A9D-806E-C2442F343E86}")
        this.buffers := this.Factory("Windows.Storage.Streams.Buffer", "{71AF914D-C10F-484B-BC50-14BC623B3A27}")
    }

    CreateEngine() {
        ocr := this.Factory("Windows.Media.Ocr.OcrEngine", "{5BFFA85A-3384-3540-9940-699120D428A8}")
        pointer := 0
        ComCall(10, ocr, "Ptr*", &pointer) ; TryCreateFromUserProfileLanguages
        if !pointer
            throw Error("Windows chưa có ngôn ngữ nhận dạng OCR.")
        return ComValue(13, pointer) ; VT_UNKNOWN preserves the WinRT interface.
    }

    __Delete() {
        this.engine := this.imaging := this.buffers := 0
        this.batchEngines := []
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

    Read(image, checkpoint := 0, phase := false, started := 0) {
        if image.h > 90 || image.w > 1000
            return started ? this.FinishLines(started, checkpoint) : this.ReadLines(image, checkpoint)
        if !started && image.UniformArea(0, 0, image.w, image.h) >= 0
            return []
        lines := started ? this.FinishLines(started, checkpoint) : this.ReadLines(image, checkpoint)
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

    ReadHandVote(image, sx, sy, checkpoint, samples := 0) {
        pixels := image.Pixels()
        colors := Map()
        ; The sleeve anchors the vote counter independently of the player artwork.
        Loop image.h {
            checkpoint.Call()
            y := A_Index - 1
            offset := 4 * y * image.w
            Loop image.w {
                color := NumGet(pixels, offset, "UInt")
                if Abs((color & 255) - 186) <= 6 && ScreenBitmap.ColorsMatch(color, 0x999FBA, 6)
                    colors[offset // 4] := true
                offset += 4
            }
        }
        while colors.Count {
            checkpoint.Call()
            cell := -1
            for key in colors {
                cell := key
                break
            }
            stack := [cell]
            colors.Delete(cell)
            count := 0
            left := image.w, top := image.h, right := bottom := -1
            while stack.Length {
                cell := stack.Pop()
                x := Mod(cell, image.w), y := cell // image.w
                count += 1
                left := Min(left, x), right := Max(right, x)
                top := Min(top, y), bottom := Max(bottom, y)
                for next in [x ? cell - 1 : -1, x + 1 < image.w ? cell + 1 : -1, cell - image.w, cell + image.w]
                    if colors.Has(next) {
                        colors.Delete(next)
                        stack.Push(next)
                    }
            }
            w := right - left + 1, h := bottom - top + 1
            if w < 12 * sx || h < 12 * sy || w > 48 * sx || h > 48 * sy || count < w * h * 0.35
                continue
            cx := (left + right) / 2, cy := (top + bottom) / 2
            if !this.HandColor(image, cx - w * 0.58, cy, 0xFFFFFF, 18)
                || !this.HandColor(image, cx + w * 0.77, cy + h * 0.4, 0xF7CFAA, 30)
                continue
            value := this.ReadHandDigits(image, cx, cy, w, h, checkpoint, samples)
            if value != -1
                return value
        }
        return -1
    }

    static VoteBadges(image, left, top, width, height, sx, sy, checkpoint, colors) {
        pixels := image.Pixels()
        gray := Map(), pink := Map()
        grayBlue := colors.gray & 255, pinkBlue := colors.pink & 255
        right := Min(image.w, left + width), bottom := Min(image.h, top + height)
        left := Max(0, left), top := Max(0, top)
        Loop bottom - top {
            if Mod(A_Index, 4) = 1
                checkpoint.Call()
            y := top + A_Index - 1
            offset := (y * image.w + left) * 4
            Loop right - left {
                color := NumGet(pixels, offset, "UInt")
                blue := color & 255
                if Abs(blue - grayBlue) <= 8 && ScreenBitmap.ColorsMatch(color, colors.gray, 8)
                    gray[offset // 4] := true
                else if Abs(blue - pinkBlue) <= 8 && ScreenBitmap.ColorsMatch(color, colors.pink, 8)
                    pink[offset // 4] := true
                offset += 4
            }
        }
        return {gray: this.HasBadgeComponent(image, gray, sx, sy, checkpoint),
            pink: this.HasBadgeComponent(image, pink, sx, sy, checkpoint)}
    }

    static HasBadgeComponent(image, points, sx, sy, checkpoint) {
        while points.Count {
            checkpoint.Call()
            first := -1
            for key in points {
                first := key
                break
            }
            pending := [first]
            points.Delete(first)
            count := 0
            left := image.w, top := image.h, right := bottom := -1
            while pending.Length {
                cell := pending.Pop()
                x := Mod(cell, image.w), y := cell // image.w
                count += 1
                left := Min(left, x), top := Min(top, y), right := Max(right, x), bottom := Max(bottom, y)
                for next in [x ? cell - 1 : -1, x + 1 < image.w ? cell + 1 : -1, cell - image.w, cell + image.w]
                    if points.Has(next) {
                        points.Delete(next)
                        pending.Push(next)
                    }
            }
            w := right - left + 1, h := bottom - top + 1
            if w < 18 * sx || h < 18 * sy || w > 50 * sx || h > 50 * sy || count < w * h * 0.32
                continue
            cx := (left + right) / 2, cy := (top + bottom) / 2
            if this.BadgeColor(image, cx - w * 0.58, cy, 0xFFFFFF, 22)
                && this.BadgeColor(image, cx + w * 0.77, cy + h * 0.4, 0xF7CFAA, 32)
                return true
        }
        return false
    }

    static BadgeColor(image, x, y, color, tolerance) {
        x := Round(x), y := Round(y)
        for delta in [[0, 0], [-2, 0], [2, 0], [0, -2], [0, 2]] {
            px := x + delta[1], py := y + delta[2]
            if px >= 0 && py >= 0 && px < image.w && py < image.h
                && ScreenBitmap.ColorsMatch(image.ColorAt(px, py), color, tolerance)
                return true
        }
        return false
    }

    HandColor(image, x, y, color, tolerance) {
        x := Round(x), y := Round(y)
        return x >= 0 && y >= 0 && x < image.w && y < image.h
            && ScreenBitmap.ColorsMatch(image.ColorAt(x, y), color, tolerance)
    }

    ReadHandDigits(image, cx, cy, w, h, checkpoint, samples) {
        size := 80
        glyph := Buffer(size * size, 0)
        ink := 0
        left := top := size, right := bottom := -1
        ; Sample the tilted palm in upright coordinates and keep the dark digit.
        Loop size {
            y := A_Index - 1
            v := (y - size / 2) / 51
            Loop size {
                x := A_Index - 1
                u := (x - size / 2) / 51
                px := cx + w * (0.91 + u - v)
                py := cy + h * (0.86 + u + v)
                if Abs(u) > 0.45 || Abs(v) > 0.44 || !this.HandColor(image, px, py, 0x171310, 47)
                    continue
                ; Dark pixels outside the palm are commonly trees or avatar details.
                if !this.HandColor(image, px - w * 0.16, py - h * 0.16, 0xF7CFAA, 39)
                    && !this.HandColor(image, px + w * 0.16, py + h * 0.16, 0xF7CFAA, 39)
                    && !this.HandColor(image, px + w * 0.16, py - h * 0.16, 0xF7CFAA, 39)
                    continue
                ink += 1
                left := Min(left, x), right := Max(right, x)
                top := Min(top, y), bottom := Max(bottom, y)
                NumPut("UChar", 1, glyph, y * size + x)
            }
        }
        if ink < 22
            return -2
        if samples {
            best := 384, second := 384, match := -1
            for number, variants in samples {
                differences := 384
                for reference in variants {
                    distance := 0
                    Loop 24 {
                        y := Round(top + (A_Index - 1) * (bottom - top) / 23)
                        ry := A_Index - 1
                        Loop 16 {
                            x := Round(left + (A_Index - 1) * (right - left) / 15)
                            distance += NumGet(glyph, y * size + x, "UChar") != (reference.ColorAt(A_Index - 1, ry) = 0)
                        }
                    }
                    differences := Min(differences, distance)
                }
                if differences < best {
                    second := best, best := differences, match := number
                } else
                    second := Min(second, differences)
            }
            if best <= 40 && second - best >= 14
                return match
        }
        stride := right - left + 8
        width := 3 * stride + 32
        pixels := Buffer(width * size * 4, 255)
        Loop bottom - top + 1 {
            y := top + A_Index - 1
            Loop right - left + 1 {
                x := left + A_Index - 1
                if !NumGet(glyph, y * size + x, "UChar")
                    continue
                offset := (y - top + 20) * width + x - left + 20
                Loop 3
                    NumPut("UInt", 0xFF000000, pixels, 4 * (offset + (A_Index - 1) * stride))
            }
        }
        lines := this.FinishLines(this.StartLines({w: width, h: size}, 0, pixels), checkpoint)
        if lines.Length = 1 && RegExMatch(lines[1], "^\s*(\d{1,2})(?:\s*\1){2}\s*$", &votes)
            && Integer(votes[1]) <= 16
            return Integer(votes[1])
        return -2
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

    ReadLines(image, checkpoint) => this.FinishLines(this.StartLines(image), checkpoint)

    StartLines(image, lane := 0, pixelsOverride := 0, engineOverride := 0) {
        if lane && lane > this.batchEngines.Length
            this.batchEngines.Push(this.CreateEngine())
        engine := engineOverride ? engineOverride : lane ? this.batchEngines[lane] : this.engine
        byteCount := image.w * image.h * 4
        pointer := pixels := 0
        ComCall(6, this.buffers, "UInt", byteCount, "Ptr*", &pointer)
        buffer := ComValue(13, pointer)
        bytes := ComObjQuery(buffer, "{905A0FEF-BC53-11DF-8C49-001E4FC686DA}")
        ComCall(3, bytes, "Ptr*", &pixels)
        if pixelsOverride
            DllCall("msvcrt\memcpy", "Ptr", pixels, "Ptr", pixelsOverride, "UPtr", byteCount, "CDecl Ptr")
        else
            this.CopyPixels(image, pixels)
        ComCall(8, buffer, "UInt", byteCount) ; IBuffer.Length
        ComCall(10, this.imaging, "Ptr", buffer, "Int", 87, ; BGRA8
            "Int", image.w, "Int", image.h, "Int", 2, "Ptr*", &pointer) ; Ignore alpha
        bitmap := ComValue(13, pointer)
        ComCall(6, engine, "Ptr", ComObjValue(bitmap), "Ptr*", &pointer)
        operation := ComValue(13, pointer)
        info := ComObjQuery(operation, "{00000036-0000-0000-C000-000000000046}")
        return {operation: operation, info: info, bitmap: bitmap, timeout: A_TickCount + 350}
    }

    FinishLines(job, checkpoint) {
        operation := job.operation
        info := job.info
        loop {
            status := 0
            ComCall(7, info, "Int*", &status)
            if status = 1
                break
            if status != 0
                throw Error("Windows OCR không đọc được vùng này.")
            if A_TickCount >= job.timeout {
                ComCall(9, info)
                throw Error("Windows OCR đọc quá chậm. Hãy vẽ vùng chữ nhỏ hơn.")
            }
            if checkpoint {
                try checkpoint.Call()
                catch as err {
                    try ComCall(9, info)
                    throw err
                }
            }
            Sleep(5)
        }
        pointer := 0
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

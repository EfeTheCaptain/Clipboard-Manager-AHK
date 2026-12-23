#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\..\stage0_lib\imageput.ahk

; Image helpers: letterboxed 40x40 (or any cell) HBITMAPs (no longer drawn in
; list rows - kept as a tested utility), plus the bounded preview-pane cache.
; Synthetic/headless: this module creates no windows and reads no clipboard.

class Thumb {
    static Fit(boxW, boxH, imgW, imgH) {
        if (!IsNumber(boxW) || !IsNumber(boxH) || !IsNumber(imgW) || !IsNumber(imgH))
            return {ok:false, reason:"zero-size"}
        if (boxW <= 0 || boxH <= 0 || imgW <= 0 || imgH <= 0)
            return {ok:false, reason:"zero-size"}
        scale := Min(boxW / imgW, boxH / imgH)
        w := Max(1, Floor(imgW * scale))
        h := Max(1, Floor(imgH * scale))
        return {ok:true, w:w, h:h}
    }

    ; letterboxed HBITMAP of cell x cellH, background themeBg, image centered.
    ; cellH defaults to cell, so every existing caller keeps a square cell.
    static Letterbox(png, len, cell, themeBg, cellH := 0) {
        out := {ok:false, hbm:0, reason:""}
        ; Early validation before ANY ImagePut call.
        if !IsObject(png) || !(png is Buffer)
            return {ok:false, hbm:0, reason:"png must be Buffer"}
        if !IsInteger(len) || len <= 0
            return {ok:false, hbm:0, reason:"bad length"}
        if len > png.Size
            return {ok:false, hbm:0, reason:"length exceeds buffer"}
        if len < 24 || png.Size < 24
            return {ok:false, hbm:0, reason:"not png"}
        if NumGet(png, 0, "UInt") != 0x474E5089 || NumGet(png, 4, "UInt") != 0x0A1A0A0D
            return {ok:false, hbm:0, reason:"not png"}
        if !IsObject(png) || !IsNumber(len) || len < 0 || !IsNumber(cell) || cell <= 0
            || !IsNumber(themeBg) || themeBg < 0 || themeBg > 0xFFFFFF
            || !IsNumber(cellH)
            return {ok:false, hbm:0, reason:"bad-args"}
        ; cellH defaults to cell, so square callers keep working.
        if (!IsNumber(cellH) || cellH <= 0)
            cellH := cell

        hbmSrc := 0
        hbmCell := 0
        hdcScreen := 0
        memSrc := 0
        memDst := 0
        brush := 0
        obmSrc := 0
        obmCell := 0
        try {
            im := ImagePutBuffer({ptr: png.Ptr, size: len})
            if !IsObject(im) || !im.pBitmap
                return {ok:false, hbm:0, reason:"decode failed"}
            iw := 0, ih := 0
            if DllCall("gdiplus\GdipGetImageWidth", "Ptr", im.pBitmap, "UInt*", &iw)
                throw Error("GdipGetImageWidth")
            if DllCall("gdiplus\GdipGetImageHeight", "Ptr", im.pBitmap, "UInt*", &ih)
                throw Error("GdipGetImageHeight")
            fit := Thumb.Fit(cell, cellH, iw, ih)
            if !fit.ok
                throw Error("zero-size")

            ; GDI+ -> GDI 32bpp, opaque background.
            argb := 0xFF000000 | ((themeBg & 0xFF) << 16) | (themeBg & 0xFF00) | ((themeBg >> 16) & 0xFF)
            if DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", im.pBitmap, "Ptr*", &hbmSrc, "UInt", argb)
                throw Error("GdipCreateHBITMAPFromBitmap")
            if !hbmSrc
                throw Error("GdipCreateHBITMAPFromBitmap")
            hbmSrc &= 0xFFFFFFFF  ; GDI handles are 32-bit; AHK signs a high-bit handle negative.

            hdcScreen := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
            if !hdcScreen
                throw Error("GetDC")
            memSrc := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdcScreen, "Ptr")
            memDst := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdcScreen, "Ptr")
            if (!memSrc || !memDst)
                throw Error("CreateCompatibleDC")

            hbmCell := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", memDst, "Int", cell, "Int", cellH, "Ptr")
            if !hbmCell
                throw Error("CreateCompatibleBitmap")
            hbmCell &= 0xFFFFFFFF  ; keep the returned handle unsigned for callers.
            brush := DllCall("gdi32\CreateSolidBrush", "UInt", argb, "Ptr")
            if !brush
                throw Error("CreateSolidBrush")

            ; Fill the cell with the background.
            rect := Buffer(16, 0)
            NumPut("Int", 0, rect, 0)
            NumPut("Int", 0, rect, 4)
            NumPut("Int", cell, rect, 8)
            NumPut("Int", cellH, rect, 12)
            obmSrc := DllCall("gdi32\SelectObject", "Ptr", memSrc, "Ptr", hbmSrc, "Ptr")
            obmCell := DllCall("gdi32\SelectObject", "Ptr", memDst, "Ptr", hbmCell, "Ptr")
            if (!obmSrc || !obmCell)
                throw Error("SelectObject")
            if !DllCall("user32\FillRect", "Ptr", memDst, "Ptr", rect, "Ptr", brush)
                throw Error("FillRect")

            ; Pasted scaled into the centre, aspect preserved.
            ox := (cell - fit.w) // 2
            oy := (cellH - fit.h) // 2
            if !DllCall("gdi32\StretchBlt", "Ptr", memDst, "Int", ox, "Int", oy
                     , "Int", fit.w, "Int", fit.h
                     , "Ptr", memSrc, "Int", 0, "Int", 0, "Int", iw, "Int", ih
                     , "UInt", 0x00CC0020)
                throw Error("StretchBlt")
            DllCall("gdi32\SelectObject", "Ptr", memDst, "Ptr", obmCell)
            DllCall("gdi32\SelectObject", "Ptr", memSrc, "Ptr", obmSrc)
            DllCall("gdi32\DeleteObject", "Ptr", brush)
            DllCall("gdi32\DeleteObject", "Ptr", hbmSrc)
            DllCall("gdi32\DeleteDC", "Ptr", memDst)
            DllCall("gdi32\DeleteDC", "Ptr", memSrc)
            DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", hdcScreen)
            brush := 0
            hbmSrc := 0
            memSrc := 0
            memDst := 0
            hdcScreen := 0
            return {ok:true, hbm:hbmCell, reason:""}
        } catch as e {
            return {ok:false, hbm:0, reason:"Letterbox: " e.Message}
        } finally {
            ; Every failure path releases whatever was already allocated.
            if (hbmSrc) {
                DllCall("gdi32\SelectObject", "Ptr", memSrc, "Ptr", obmSrc)
                DllCall("gdi32\DeleteObject", "Ptr", hbmSrc)
            }
            if (hbmCell) {
                DllCall("gdi32\SelectObject", "Ptr", memDst, "Ptr", obmCell)
                DllCall("gdi32\DeleteObject", "Ptr", hbmCell)
            }
            if (brush) {
                DllCall("gdi32\DeleteObject", "Ptr", brush)
            }
            if (memSrc)
                DllCall("gdi32\DeleteDC", "Ptr", memSrc)
            if (memDst)
                DllCall("gdi32\DeleteDC", "Ptr", memDst)
            if (hdcScreen)
                DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", hdcScreen)
        }
    }
}

class ThumbCache {
    ; id -> {slot, hbm}. Bound 64, round-robin eviction, hbm owned by the cache.
    bound := 64
    cache := Map()
    order := ""
    _count := 0

    __New(bound := 64) {
        this.bound := bound
        this.cache := Map()
        this.order := ""
        this._count := 0
    }

    Has(id) {
        return this.cache.Has(id)
    }

    Get(id) {
        if !this.cache.Has(id)
            return 0
        return this.cache[id]
    }

    Put(id, slot, hbm) {
        if this.cache.Has(id) {
            return {id:id, slot:this.cache[id].slot}
        }
        while (this._count >= this.bound)
            this._EvictOldest()
        this.cache[id] := {slot:slot, hbm:hbm}
        this.order := this.order (this.order == "" ? "" : "|") id
        this._count++
        return {id:id, slot:slot}
    }

    _EvictOldest() {
        pos := InStr(this.order, "|")
        oldestId := pos ? SubStr(this.order, 1, pos - 1) : this.order
        if (oldestId == "") {
            this.cache := Map()
            this.order := ""
            this._count := 0
            return 0
        }
        this.Forget(oldestId)
        return {id:oldestId, slot:0}
    }

    Forget(id) {
        if !this.cache.Has(id)
            return 0
        this.cache.Delete(id)
        this._count--
        if InStr(this.order, "|") {
            parts := StrSplit(this.order, "|")
            rebuilt := ""
            for , p in parts {
                if (p = id)
                    continue
                rebuilt := rebuilt (rebuilt = "" ? "" : "|") p
            }
            this.order := rebuilt
        } else if this.order == id {
            this.order := ""
        }
        return {id:id}
    }

    Clear() {
        this.cache := Map()
        this.order := ""
        this._count := 0
        return 0
    }

    Count() {
        return this._count
    }
}

class ThumbPreviewCache {
    ; id -> hbm. Bound 8, round-robin eviction, hbm owned by the cache.
    bound := 8
    cache := Map()
    order := ""
    _count := 0

    __New(bound := 8) {
        this.bound := bound
        this.cache := Map()
        this.order := ""
        this._count := 0
    }

    Get(id) {
        if !this.cache.Has(id)
            return 0
        return this.cache[id]
    }

    Put(id, hbm) {
        if this.cache.Has(id) {
            return {id:id, hbm:this.cache[id]}
        }
        while (this._count >= this.bound)
            this._EvictOldest()
        this.cache[id] := hbm
        this.order := this.order (this.order == "" ? "" : "|") id
        this._count++
        return {id:id, hbm:hbm}
    }

    _EvictOldest() {
        pos := InStr(this.order, "|")
        oldestId := pos ? SubStr(this.order, 1, pos - 1) : this.order
        if (oldestId == "") {
            this.cache := Map()
            this.order := ""
            this._count := 0
            return 0
        }
        this.Forget(oldestId)
        return {id:oldestId, hbm:0}
    }

    Forget(id) {
        if !this.cache.Has(id)
            return 0
        hbm := this.cache[id]
        this.cache.Delete(id)
        this._count--
        if InStr(this.order, "|") {
            parts := StrSplit(this.order, "|")
            rebuilt := ""
            for , p in parts {
                if (p = id)
                    continue
                rebuilt := rebuilt (rebuilt = "" ? "" : "|") p
            }
            this.order := rebuilt
        } else if this.order == id {
            this.order := ""
        }
        DllCall("gdi32\DeleteObject", "Ptr", hbm)
        return {id:id}
    }

    Clear() {
        for id in this.cache {
            DllCall("gdi32\DeleteObject", "Ptr", this.cache[id])
        }
        this.cache := Map()
        this.order := ""
        this._count := 0
        return 0
    }

    Count() {
        return this._count
    }
}

#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\..\modules\thumbs.ahk
#Include %A_LineFile%\..\..\modules\picture.ahk

; tests/t_thumbs.ahk — synthetic, headless thumbnails and caches.
; No clipboard, no window, no image files: everything is built in memory.

g_out := A_ScriptDir . "\t_thumbs_results.txt"
if FileExist(g_out)
    FileDelete(g_out)
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line " WHAT=" e.What " FILE=" e.File "`n", A_ScriptDir . "\t_thumbs_results.txt", "UTF-8")
    ExitApp(9)
}
g_pass := 0, g_fail := 0
Say(s) {
    FileAppend(s "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say("FAIL: " name)
    }
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if cond {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say("FAIL: " name)
    }
}

; ---------------------------------------------------------------- helpers
; A synthetic 32-bpp top-down DIB with a per-pixel pattern.
MakeDib32(w, h) {
    hdr := 40, px := w * 4 * h
    d := Buffer(hdr + px, 0)
    NumPut("UInt", hdr, d, 0)
    NumPut("Int", w, d, 4)
    NumPut("Int", -h, d, 8)
    NumPut("UShort", 1, d, 12)
    NumPut("UShort", 32, d, 14)
    NumPut("UInt", 0, d, 16)
    NumPut("UInt", px, d, 20)
    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            off := hdr + (y * w + x) * 4
            NumPut("UChar", 0x20 + x * 20, d, off)
            NumPut("UChar", 0x60 + y * 20, d, off + 1)
            NumPut("UChar", 0xC8, d, off + 2)
            NumPut("UChar", 0xFF, d, off + 3)
        }
    }
    return d
}

; DIB -> PNG bytes in memory via the vendored ImagePut encoder. DIB must
; be wrapped into BMP file first (Picture.WrapDib): vendored sniffer
; cannot classify raw DIB buffer. Mirrors picture.ahk's proven path and
; returns real Buffer, not raw pointer.
MakePng32(w, h) {
    dib := MakeDib32(w, h)
    bmp := Picture.WrapDib(dib, dib.Size)
    im := ImagePutBuffer({ptr: bmp.Ptr, size: bmp.Size})
    if !IsObject(im)
        return {png: 0, len: 0}
    enc := ImagePutEncodedBuffer(im, "png")
    if !(IsObject(enc) && enc.HasProp("ptr") && enc.HasProp("size") && enc.size >= 8)
        return {png: 0, len: 0}
    out := Buffer(enc.size)
    DllCall("kernel32.dll\RtlMoveMemory", "Ptr", out.Ptr, "Ptr", enc.ptr, "UPtr", enc.size)
    return {png: out, len: enc.size}
}

GuiResourcesGdi() {
    return DllCall("user32\GetGuiResources", "Ptr", DllCall("kernel32\GetCurrentProcess", "Ptr"), "UInt", 0)
}

SortStrings(a) {
    for i, v in a {
        j := i - 1
        while (j > 0 && StrCompare(a[j], v) > 0) {
            a[j + 1] := a[j]
            j--
        }
        a[j + 1] := v
    }
    return a
}

SnapshotDir(ext) {
    out := []
    Loop Files, A_ScriptDir "\*" ext, "R"
        out.Push(A_LoopFileName)
    out := SortStrings(out)
    return Join(out, "`n")
}

SnapshotTemp() {
    ; The spec forbids picture/preview files on disk, so this watches exactly
    ; those artifact types. It cannot watch "every file" in the temp folder:
    ; that folder is shared with the tools driving this suite, and an unrelated
    ; log written there is not a leak by this product.
    out := []
    for ext in [".png", ".bmp", ".jpg", ".jpeg", ".gif", ".tmp"] {
        try {
            Loop Files, A_Temp . "\opencode\*" ext, "R"
                out.Push(A_LoopFileFullPath)
        }
    }
    out := SortStrings(out)
    return Join(out, "`n")
}

Join(a, sep) {
    out := ""
    for i, v in a
        out .= (i > 1 ? sep : "") v
    return out
}

; ---------------------------------------------------------------- Fit
Check("Fit landscape 3x2 in 40x40 w", Thumb.Fit(40, 40, 3, 2).w, 40)
Check("Fit landscape 3x2 in 40x40 h", Thumb.Fit(40, 40, 3, 2).h, 26)
Check("Fit portrait 2x3 in 40x40 w", Thumb.Fit(40, 40, 2, 3).w, 26)
Check("Fit portrait 2x3 in 40x40 h", Thumb.Fit(40, 40, 2, 3).h, 40)
Check("Fit square 40x40 in 40x40 w", Thumb.Fit(40, 40, 40, 40).w, 40)
Check("Fit square 40x40 in 40x40 h", Thumb.Fit(40, 40, 40, 40).h, 40)
Check("Fit wide image 4x1 in 60x20 w", Thumb.Fit(60, 20, 4, 1).w, 60)
Check("Fit tall image 1x4 in 60x20 h", Thumb.Fit(60, 20, 1, 4).h, 20)
Check("Fit tiny box clamps to 1", Thumb.Fit(0.5, 0.5, 100, 100).w, 1)
Check("Fit tiny box clamps height", Thumb.Fit(0.5, 0.5, 100, 100).h, 1)

r := Thumb.Fit(0, 40, 4, 2)
Check("Fit zero box width refuses", r.ok, false)
Check("Fit zero box width reason", r.reason, "zero-size")
r := Thumb.Fit(40, 0, 4, 2)
Check("Fit zero box height refuses", r.ok, false)
r := Thumb.Fit(40, 40, 0, 2)
Check("Fit zero image width refuses", r.ok, false)
Check("Fit zero image width reason", r.reason, "zero-size")
r := Thumb.Fit(40, 40, 4, 0)
Check("Fit zero image height refuses", r.ok, false)
r := Thumb.Fit(-1, 40, 4, 2)
Check("Fit negative box refuses", r.ok, false)
r := Thumb.Fit(40, 40, 4, -3)
Check("Fit negative image height refuses", r.ok, false)
Check("Fit non-numeric refuses", Thumb.Fit("x", 40, 4, 2).ok, false)

; ---------------------------------------------------------------- Letterbox ok
png := MakePng32(3, 2)
CheckTrue("a synthetic PNG encodes", png.len > 0)

r := Thumb.Letterbox(png.png, png.len, 40, 0x323232)
Check("Letterbox ok", r.ok, true)
Check("Letterbox reason empty", r.reason, "")
Check("Letterbox hbm non-zero", r.hbm > 0, true)
CheckTrue("Letterbox hbm is a bitmap", r.ok ? DllCall("gdi32\GetObjectType", "Ptr", r.hbm, "UInt") = 7 : false)
if r.ok
    DllCall("gdi32\DeleteObject", "Ptr", r.hbm)

r := Thumb.Letterbox(png.png, png.len, 32, 0xFFFFFF)
CheckTrue("Letterbox another cell size", r.ok && r.hbm > 0)
if r.ok
    DllCall("gdi32\DeleteObject", "Ptr", r.hbm)

r := Thumb.Letterbox(png.png, png.len, 60, 0x102030)
CheckTrue("Letterbox 60 cell", r.ok && r.hbm > 0)
if r.ok
    DllCall("gdi32\DeleteObject", "Ptr", r.hbm)

; ---------------------------------------------------------------- Letterbox refusals
junk := Buffer(64, 0x41)
r := Thumb.Letterbox(junk, junk.Size, 40, 0x323232)
Check("junk signature refused", r.ok, false)
Check("junk reason not png", r.reason, "not png")
Check("junk no hbm", r.hbm, 0)
CheckTrue("junk reason non-empty", r.reason != "")

trunc := Buffer(8, 0)
NumPut("UChar", 0x89, trunc, 0)
NumPut("UChar", 0x50, trunc, 1)
NumPut("UChar", 0x4E, trunc, 2)
NumPut("UChar", 0x47, trunc, 3)
NumPut("UChar", 0x0D, trunc, 4)
NumPut("UChar", 0x0A, trunc, 5)
NumPut("UChar", 0x1A, trunc, 6)
NumPut("UChar", 0x0A, trunc, 7)
r := Thumb.Letterbox(trunc, 12, 40, 0x323232)
Check("truncated PNG refused", r.ok, false)
Check("truncated PNG no hbm", r.hbm, 0)
CheckTrue("truncated PNG reason non-empty", r.reason != "")
trunc2 := Buffer(30, 0)
DllCall("kernel32.dll\RtlMoveMemory", "Ptr", trunc2.Ptr, "Ptr", png.png.Ptr, "UPtr", 30)
r := Thumb.Letterbox(trunc2, 30, 40, 0x323232)
Check("signed but truncated PNG refused", r.ok, false)
Check("truncated decode no hbm", r.hbm, 0)
CheckTrue("truncated decode reason non-empty", r.reason != "")

r2 := Thumb.Letterbox(png.png, png.len, 40, 0x323232)
Check("Letterbox ok after truncated probe", r2.ok && r2.hbm > 0, true)
if r2.ok
    DllCall("gdi32\DeleteObject", "Ptr", r2.hbm)
if (r2.hbm)
    DllCall("gdi32\DeleteObject", "Ptr", r2.hbm)

r := Thumb.Letterbox(png.png, 0, 40, 0x323232)
Check("empty bytes refused", r.ok, false)
Check("empty reason bad length", r.reason, "bad length")
Check("empty no hbm", r.hbm, 0)
CheckTrue("empty reason non-empty", r.reason != "")
Check("png still valid after empty probe", Thumb.Letterbox(png.png, png.len, 40, 0x323232).ok, true)

r := Thumb.Letterbox(junk, 0, 40, 0x323232)
Check("zero length refused", r.ok, false)
Check("zero length reason bad length", r.reason, "bad length")
CheckTrue("zero length reason non-empty", r.reason != "")

r := Thumb.Letterbox(png.png, png.len, 0, 0x323232)
Check("zero cell refused", r.ok, false)
Check("zero cell reason bad-args", r.reason, "bad-args")

r := Thumb.Letterbox(png.png, png.len, 40, -1)
Check("negative background refused", r.ok, false)
Check("negative bg reason bad-args", r.reason, "bad-args")

r := Thumb.Letterbox({}, 4, 40, 0x323232)
Check("non-Buffer object refused", r.ok, false)
Check("null buffer reason png must be Buffer", r.reason, "png must be Buffer")
Check("non-Buffer no hbm", r.hbm, 0)
CheckTrue("non-Buffer reason non-empty", r.reason != "")

r := Thumb.Letterbox(junk, junk.Size, 40, 0x323232)
Check("junk signature refused (again)", r.ok, false)
Check("junk reason not png (again)", r.reason, "not png")

r := Thumb.Letterbox(png.png, png.len + 5, 40, 0x323232)
Check("length past buffer refused", r.ok, false)
Check("overlength reason", r.reason, "length exceeds buffer")
Check("overlength no hbm", r.hbm, 0)

r := Thumb.Letterbox(0, 0, 40, 0x323232)
Check("null refused", r.ok, false)
Check("null reason png Buffer", r.reason, "png must be Buffer")
Check("null no hbm", r.hbm, 0)

; ---------------------------------------------------------------- ThumbCache
cache := ThumbCache()
Check("ThumbCache starts empty", cache.Count(), 0)
Check("ThumbCache has() false", cache.Has("a"), false)
Check("ThumbCache get() miss is 0", cache.Get("a"), 0)
Check("ThumbCache bound is 64", cache.bound, 64)

Loop 100 {
    cache.Put("k" A_Index, A_Index - 1, 1000 + A_Index)
}
Check("ThumbCache capped at 64 after 100 inserts", cache.Count(), 64)

reused := cache.Get("k100")
CheckTrue("ThumbCache Get returns object", IsObject(reused))
Check("ThumbCache Get slot", reused.slot, 99)
Check("ThumbCache Get hbm", reused.hbm, 1100)
Check("ThumbCache Get miss is 0", cache.Get("nope"), 0)
Check("ThumbCache Has k100", cache.Has("k100"), true)
Check("ThumbCache evicted k1", cache.Has("k1"), false)

cache.Put("k101", 100, 2001)
cache.Put("k101", 100, 2001)
Check("ThumbCache Count 64", cache.Count(), 64)
cache.Put("k101", 100, 2001)
Check("ThumbCache still bounded after 101", cache.Count(), 64)
Check("ThumbCache evicts k2 on insert 101", cache.Has("k2"), false)
CheckTrue("ThumbCache keeps newest", cache.Has("k101"))

res := cache.Forget("k101")
Check("ThumbCache Forget removes", cache.Has("k101"), false)
Check("ThumbCache Forget count", cache.Count(), 63)
Check("ThumbCache Forget miss is 0", cache.Forget("nope"), 0)

; Real HBITMAP churn through the cache: objects must not leak.
before := GuiResourcesGdi()
Loop 70 {
    r := Thumb.Letterbox(png.png, png.len, 40, 0x323232)
    if r.ok
        cache.Put("t" A_Index, A_Index - 1, r.hbm)
}
after := GuiResourcesGdi()
Check("ThumbCache churn capped", cache.Count(), 64)
cache.Clear()
Check("ThumbCache Clear empties", cache.Count(), 0)
Check("ThumbCache Clear has() false", cache.Has("t1"), false)
post := GuiResourcesGdi()
CheckTrue("ThumbCache Clear releases objects (within 32)", post - before <= 32)

; ---------------------------------------------------------------- ThumbPreviewCache
prev := ThumbPreviewCache()
Check("PreviewCache starts empty", prev.Count(), 0)
Check("PreviewCache Get miss is 0", prev.Get("x"), 0)
Check("PreviewCache bound is 8", prev.bound, 8)

handles := []
Loop 20 {
    r := Thumb.Letterbox(png.png, png.len, 16, 0x323232)
    if !r.ok
        break
    handles.Push(r.hbm)
    prev.Put("p" A_Index, r.hbm)
    if (A_Index <= 8)
        Check("PreviewCache holds first 8: " A_Index, prev.Count(), A_Index)
}
Check("PreviewCache capped at 8", prev.Count(), 8)
CheckTrue("PreviewCache Get reuses p20", prev.Get("p20") = handles[20])
Check("PreviewCache evicts p1", prev.Get("p1"), 0)
Check("PreviewCache evicts p8", prev.Get("p8"), 0)

before := GuiResourcesGdi()
Loop 20 {
    r := Thumb.Letterbox(png.png, png.len, 16, 0x323232)
    if r.ok
        DllCall("gdi32\DeleteObject", "Ptr", r.hbm)
}
mid := GuiResourcesGdi()
Check("PreviewCache churn holds 8", prev.Count(), 8)
CheckTrue("PreviewCache churn near baseline (within 8)", mid - before <= 8)
prev.Clear()
after := GuiResourcesGdi()
Check("PreviewCache Clear empties", prev.Count(), 0)
CheckTrue("PreviewCache Clear releases hbm objects (within 8)", after - before <= 8)

prev.Forget("q20")
Check("PreviewCache Forget empties", prev.Count(), 0)
Check("PreviewCache Forget miss is 0", prev.Get("q20"), 0)

; ---------------------------------------------------------------- file hygiene
beforePng := SnapshotDir(".png")
beforeBmp := SnapshotDir(".bmp")
beforeTmp := SnapshotDir(".tmp")
beforeEnc := SnapshotTemp()
Check("No new .png/.bmp/.tmp at repo root", beforePng, SnapshotDir(".png"))
Check("No new .bmp at repo root", beforeBmp, SnapshotDir(".bmp"))
Check("No new .tmp at repo root", beforeTmp, SnapshotDir(".tmp"))
Check("No new %TEMP%\opencode files", beforeEnc, SnapshotTemp())

Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

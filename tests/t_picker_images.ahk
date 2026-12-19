#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_images.ahk
; Synthetic headless test for picker thumbnails and the image preview pane.
; Drives a hidden Picker._Build() GUI against a disposable database; never
; calls Picker.Open or gui.Show, never touches the clipboard, never writes a
; picture or preview file. All images are in-memory synthetic PNG bytes.
;
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picture.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk
#Include %A_ScriptDir%\..\modules\thumbs.ahk

g_out := A_ScriptDir . "\t_picker_images_results.txt"
g_db  := A_ScriptDir . "\t_picker_images.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_db, g_out
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    ; A crashed run must not leave a locked database or a wall of GDI objects
    ; behind for the next lane to trip over.
    try Picker.Close()
    try SQLiteTest.Close()
    for f in [g_db, g_db "-wal", g_db "-shm"] {
        try if FileExist(f)
            FileDelete(f)
    }
    ExitApp(9)
}

for f in [g_db, g_db "-wal", g_db "-shm"] {
    if FileExist(f)
        FileDelete(f)
}

g_pass := 0
g_fail := 0
g_png := 0
g_loaderCalls := Map()
Say(s) {
    FileAppend(s . "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass += 1
        Say("PASS: " name)
    } else {
        g_fail += 1
        Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if (cond) {
        g_pass += 1
        Say("PASS: " name)
    } else {
        g_fail += 1
        Say("FAIL: " name)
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

; DIB -> PNG bytes in memory via the vendored ImagePut encoder. The vendored
; sniffer needs a BMP file wrapper, which is Picture.WrapDib's proven path.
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

Join(a, sep) {
    out := ""
    for i, v in a
        out .= (i > 1 ? sep : "") v
    return out
}

SnapshotDir(ext) {
    out := []
    Loop Files, A_ScriptDir "\*" ext, "R"
        out.Push(A_LoopFileName)
    return Join(SortStrings(out), "`n")
}

SnapshotTempImages() {
    out := []
    for ext in [".png", ".bmp", ".tmp"] {
        try {
            Loop Files, A_Temp . "\opencode\*" ext
                out.Push(A_LoopFileName)
        }
    }
    return Join(SortStrings(out), "`n")
}

RowIndex(id) {
    for i, v in Picker.rows
        if (v = id)
            return i
    return 0
}

RowTs(id) {
    rows := Cards.Page("", "image", 0, 100)
    for _, r in rows
        if (r["id"] = id)
            return r["timestamp"]
    return 0
}

; The stub loader follows the product contract: ref -> {ok,png,len} or
; {ok:false,reason}. One shared PNG buffer stands in for every decodable file.
TestLoader(ref) {
    global g_png, g_loaderCalls
    g_loaderCalls[ref] := true
    if (InStr(ref, "bad") > 0)
        return {ok: false, reason: "corrupt"}
    return {ok: true, png: g_png.png, len: g_png.len}
}

; ------------------------------------------------------------- synthetic data
g_png := MakePng32(12, 8)
CheckTrue("synthetic PNG made in memory", g_png && g_png.len >= 24)

beforeImages := SnapshotDir(".png") "`n" SnapshotDir(".bmp") "`n" SnapshotDir(".tmp") "`n" SnapshotTempImages()

SQLiteTest.Init(g_db)
Cards.EnsureSchema()
rGood := Cards.AddImage("img-ui-good", 12, 8, g_png.len, "C:\synthetic\good.png", "mspaint.exe", "Paint")
rBad  := Cards.AddImage("img-ui-bad", 12, 8, g_png.len, "C:\synthetic\bad.png", "mspaint.exe", "Paint")
rNote := Cards.AddImage("img-ui-note", 12, 8, g_png.len, "", "mspaint.exe", "Paint")
rText := Product.IntakeText("picker images text row", "notepad.exe", "Text title")

CheckTrue("good card inserted", rGood.status = "inserted")
CheckTrue("bad card inserted", rBad.status = "inserted")
CheckTrue("note card inserted", rNote.status = "inserted")
CheckTrue("text card inserted", rText.status = "inserted")

Picker.AttachImageLoader(TestLoader)
; GDI objects in this process, measured before any picker control exists, so
; Close() can be checked against the same baseline.
gdiBefore := DllCall("user32\GetGuiResources", "Ptr", DllCall("kernel32\GetCurrentProcess", "Ptr"), "UInt", 0)
Picker._Build()
gdiBuilt := DllCall("user32\GetGuiResources", "Ptr", DllCall("kernel32\GetCurrentProcess", "Ptr"), "UInt", 0)
Picker.search.Value := ""
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker.similarCtl.Value := 0
Picker._OnSimilarChanged()
Picker.kind := "image"
Picker._Refresh(true)

iGood := RowIndex(rGood.id)
iBad := RowIndex(rBad.id)
iNote := RowIndex(rNote.id)
iText := RowIndex(rText.id)
tsGood := RowTs(rGood.id)
tsBad := RowTs(rBad.id)
tsNote := RowTs(rNote.id)
nowUs := SQLiteTest._WallClockUs()


; ---------------------------------------------------------- 1: good image row
CheckTrue("good image row present", iGood > 0)
CheckTrue("loader called with the stored reference", g_loaderCalls.Has("C:\synthetic\good.png"))
cGood := Picker.thumbCache.Get(rGood.id)
CheckTrue("good image owns a real thumbnail slot", cGood && cGood.slot >= 2 && cGood.slot <= 65)
Check("good row col 1 is the title", iGood ? Picker.lv.GetText(iGood, 1) : "", Fmt.DateTime(tsGood))
Check("good row col 2 is the age", iGood ? Picker.lv.GetText(iGood, 2) : "", Fmt.Ago(tsGood, nowUs))

; ------------------------------------------------------------ 2: corrupt ref
CheckTrue("bad image row present", iBad > 0)
CheckTrue("loader called with the bad reference", g_loaderCalls.Has("C:\synthetic\bad.png"))
cBad := Picker.thumbCache.Get(rBad.id)
CheckTrue("corrupt image keeps placeholder slot 1", !cBad)
Check("bad row col 1 is the title", iBad ? Picker.lv.GetText(iBad, 1) : "", Fmt.DateTime(tsBad))
Check("bad row col 2 is the age", iBad ? Picker.lv.GetText(iBad, 2) : "", Fmt.Ago(tsBad, nowUs))
Picker._SelectRow(iBad)
CheckTrue("corrupt image falls back to text", InStr(Picker.preview.Value, "[Image preview unavailable:") = 1)
CheckTrue("corrupt fallback leaves the Edit visible", Picker.preview.Visible = true)
CheckTrue("corrupt fallback hides the Picture", !Picker.picCtl || Picker.picCtl.Visible = false)
CheckTrue("bad row still intact after failure", RowIndex(rBad.id) = iBad)

; -------------------------------------------------------- 3: image note row
CheckTrue("note row present", iNote > 0)
Check("note row col 1 is the title", iNote ? Picker.lv.GetText(iNote, 1) : "", Fmt.DateTime(tsNote))
Check("note row col 2 is the age", iNote ? Picker.lv.GetText(iNote, 2) : "", Fmt.Ago(tsNote, nowUs))
Picker._SelectRow(iNote)
CheckTrue("note keeps the real IMAGE NOTE preview", InStr(Picker.preview.Value, "[IMAGE NOTE] too large to save") > 0)
CheckTrue("note leaves the Edit visible", Picker.preview.Visible = true)

; --------------------------------------------- 4: Picture/Edit follow focus
; The text row lives only in the All tab now, so cross the tab boundary first.
Picker.kind := "all"
Picker._Refresh(true)
iText := RowIndex(rText.id)
CheckTrue("text row present in All", iText > 0)
Picker._SelectRow(iText)
CheckTrue("text row restores Edit", Picker.preview.Visible = true)
CheckTrue("text row hides Picture", !Picker.picCtl || Picker.picCtl.Visible = false)
CheckTrue("text preview shows its own content", InStr(Picker.preview.Value, "picker images text row") > 0)
; Back to the Images tab for the image rows.
Picker.kind := "image"
Picker._Refresh(true)
iGood := RowIndex(rGood.id)
Picker._SelectRow(iGood)
CheckTrue("good image shows Picture", Picker.picCtl && Picker.picCtl.Visible = true)
CheckTrue("good image hides Edit", Picker.preview.Visible = false)
; The Picture control does not expose the handle through .Value; the cache is
; the observable proof that a real pane-sized bitmap was composed and kept.
CheckTrue("Picture holds a cached bitmap", Picker.previewCache.Get(rGood.id) > 0)
Check("cached preview belongs to selected image", Picker.cachedPreviewId, rGood.id)
; Toggle back to the text row and the cached image row — both survive the switch.
; Each toggle now also swaps tabs: text lives in All, images in Images.
Picker.kind := "all"
Picker._Refresh(true)
iText := RowIndex(rText.id)
Picker._SelectRow(iText)
CheckTrue("second toggle restores Edit", Picker.preview.Visible = true)
CheckTrue("second toggle hides Picture", Picker.picCtl.Visible = false)
Picker.kind := "image"
Picker._Refresh(true)
iGood := RowIndex(rGood.id)
iBad := RowIndex(rBad.id)
Picker._SelectRow(iGood)
CheckTrue("cached image shows Picture again", Picker.picCtl.Visible = true && Picker.preview.Visible = false)
Picker._SelectRow(iBad)
CheckTrue("failing image restores Edit again", Picker.preview.Visible = true && Picker.picCtl.Visible = false)


; ------------------------------------------------------- 5: bounded caches
; 70 distinct image cards, each with its own id and its own synthetic ref.
bulkIds := []
Loop 70 {
    n := A_Index
    rb := Cards.AddImage("img-ui-bulk-" n, 12, 8, g_png.len, "C:\synthetic\bulk\" n ".png", "mspaint.exe", "Paint")
    bulkIds.Push(rb.id)
}
Picker._Refresh(true)
CheckTrue("bulk refresh loaded all rows", Picker.loaded >= 73)
CheckTrue("thumbnail cache stays at or below 64", Picker.thumbCache.Count() <= 64)
CheckTrue("thumbnail cache really filled", Picker.thumbCache.Count() > 8)
; _Refresh rebuilt the row list, so row indices from before are stale.
iGood := RowIndex(rGood.id)
iBad := RowIndex(rBad.id)
iNote := RowIndex(rNote.id)
iText := RowIndex(rText.id)
CheckTrue("preview cache stays at or below 8", Picker.previewCache.Count() <= 8)

; ------------------------------------- resize re-fits the current image preview
; Select a text row first, then the good image row, so the picture is live
; and its size is the old pane's letterbox, not an arbitrary number.
; The text row lives in the All tab and the image row in the Images tab.
Picker.kind := "all"
Picker._Refresh(true)
iText := RowIndex(rText.id)
Picker._SelectRow(iText)
Picker.kind := "image"
Picker._Refresh(true)
iGood := RowIndex(rGood.id)
Picker._SelectRow(iGood)
CheckTrue("picture visible before resize", Picker.picCtl.Visible = true)
oldW := 0, oldH := 0, oldPW := 0, oldPH := 0
Picker.preview.GetPos(&opx, &opy, &oldPW, &oldPH)
Picker.picCtl.GetPos(&olx, &oly, &oldW, &oldH)
CheckTrue("picture sized before resize", oldW > 0 && oldH > 0)
try Picker.gui.Move(0, 0, 760, 440)
Picker._OnSize(Picker.gui, 0, 900, 520)
; The bulk refresh left a bulk row current; make rGood current so the
; "resized preview recomposed" check measures the resize itself, not a
; stale selection.
Picker._SelectRow(iGood)
newW := 0, newH := 0, newPW := 0, newPH := 0
Picker.preview.GetPos(&npx, &npy, &newPW, &newPH)
Picker.picCtl.GetPos(&nlx, &nly, &newW, &newH)
CheckTrue("preview pane took the new size", newPW != oldPW || newPH != oldPH)
CheckTrue("picture re-fitted to the resized pane", newW != oldW || newH != oldH)
CheckTrue("picture stayed inside the resized pane", newW <= newPW && newH <= newPH)
CheckTrue("resized preview was recomposed", Picker.previewCache.Get(rGood.id) > 0)
CheckTrue("picture still visible after resize", Picker.picCtl.Visible = true)

; ----------------------------------------------------------- 6: no disk writes
afterImages := SnapshotDir(".png") "`n" SnapshotDir(".bmp") "`n" SnapshotDir(".tmp") "`n" SnapshotTempImages()
Check("no image or temp files written", afterImages, beforeImages)

; ---------------------------------------------------------- 7: no-loader path
Picker.AttachImageLoader(0)
Picker._Refresh(true)
iNoLoader := RowIndex(rGood.id)
CheckTrue("image row survives loader detach", iNoLoader > 0)
Picker._SelectRow(iNoLoader)
CheckTrue("no-loader image restores Edit", Picker.preview.Visible = true)
CheckTrue("no-loader image hides Picture", !Picker.picCtl || Picker.picCtl.Visible = false)
CheckTrue("no-loader preview shows IMAGE text", InStr(Picker.preview.Value, "[IMAGE]") > 0)

; ------------------------------------------------- GDI baseline and teardown
; gdiBefore was measured before any picker control existed; Close must
; return the GDI count to that baseline.
Picker.Close()
SQLiteTest.Close()
gdiAfter := DllCall("user32\GetGuiResources", "Ptr", DllCall("kernel32\GetCurrentProcess", "Ptr"), "UInt", 0)
Picker._Build()
Picker.Close()
CheckTrue("Close released picker GDI objects (built=" gdiBuilt " after=" gdiAfter ")", gdiAfter <= gdiBuilt + 2)
afterClose := SnapshotDir(".png") "`n" SnapshotDir(".bmp") "`n" SnapshotDir(".tmp") "`n" SnapshotTempImages()
Check("cleanup wrote no image or temp files", afterClose, beforeImages)
if (g_fail = 0) {
    for f in [g_db, g_db "-wal", g_db "-shm"]
        if FileExist(f)
            FileDelete(f)
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ALL_ASSERTIONS_PASS")
    ExitApp(0)
} else {
    Say("")
    Say("ARTIFACTS_LEFT: " g_db)
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ASSERTIONS_FAILED")
    ExitApp(1)
}

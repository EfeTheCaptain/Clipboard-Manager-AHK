#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_bars.ahk
; Hidden scrollbars + per-kind preview + mono auto-fit (SPEC Â§12.3/Â§12.4).
; Drives a hidden Picker._Build() GUI against a disposable database.
; Wheel behaviour is exercised by direct Picker._OnWheel calls after a
; NoActivate show (same pattern as t_picker_ui section 8); the window is
; hidden again immediately after. No real clipboard access.
;
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_bars_results.txt"
g_db  := A_ScriptDir . "\t_picker_bars.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_db, g_out
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    try Picker.Close()
    try SQLiteTest.Close()
    for f in [g_db, g_db "-wal", g_db "-shm"] {
        try if FileExist(f)
            FileDelete(f)
    }
    ExitApp(9)
}

for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

g_pass := 0
g_fail := 0
Say(s) {
    FileAppend(s . "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got == want) {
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
StyleOf(hwnd) {
    return DllCall("user32\GetWindowLongPtrW", "Ptr", hwnd, "Int", -16, "Ptr")
}

SendMsg(msg, w, l, hwnd) {
    return DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", msg, "Ptr", w, "Ptr", l, "Ptr")
}

; --------------------------------------------- preview font helpers
FontFaceOf(hwnd) {
    hf := DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x31, "Ptr", 0, "Ptr", 0, "Ptr")
    if !hf
        return ""
    buf := Buffer(92, 0)
    DllCall("gdi32\GetObjectW", "Ptr", hf, "Int", 92, "Ptr", buf.Ptr)
    return StrGet(buf.Ptr + 28, 32, "UTF-16")
}
FontHeightOf(hwnd) {
    hf := DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x31, "Ptr", 0, "Ptr", 0, "Ptr")
    if !hf
        return 0
    buf := Buffer(92, 0)
    DllCall("gdi32\GetObjectW", "Ptr", hf, "Int", 92, "Ptr", buf.Ptr)
    return NumGet(buf, 0, "Int")
}

    
RowIndexOf(id) {
    Loop Picker.rows.Length {
        if (Picker.rows[A_Index] = id)
            return A_Index
    }
    return 0
}

; ------------------------------------------------------------- synthetic data
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

; Many text rows so the list has a second page.
Loop 45 {
    Product.IntakeText("bars scroll row number " A_Index, "notepad.exe", "Scroll " A_Index)
}
; A code row whose longest line is 77 UTF-16 code units of U+2500 (SPEC Â§12.4).
boxLine := ""
Loop 77
    boxLine .= Chr(0x2500)
longText := "alpha`r`n" boxLine "`r`nbeta"
added := Cards.Add(longText, "code", "notepad.exe", "Diagram")
codeId := added.id
CheckTrue("code row inserted", codeId > 0)

; ------------------------------------------------------------------ build it
Picker._Build()
Picker._Refresh(true)
Picker.gui.Move(, , 1632, 832)
Picker._OnSize(Picker.gui, 0, 1632, 832)

; ------------------------------------------------- 1. all scrollbars hidden
CheckTrue("ListView keeps WS_VSCROLL rows overflow", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0)
CheckTrue("ListView has no WS_HSCROLL (column budget reserves bar)", (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)
CheckTrue("previewProse keeps WS_VSCROLL", (StyleOf(Picker.previewProse.Hwnd) & 0x00200000) != 0)
CheckTrue("previewMono keeps WS_VSCROLL", (StyleOf(Picker.previewMono.Hwnd) & 0x00200000) != 0)

; ------------------------------------------- 1b. column fit reserves vertical bar size
src := FileRead(A_ScriptDir . "\..\modules\picker.ahk")
CheckTrue("no _StripScrollbars in source", InStr(src, "_StripScrollbars") = 0)
CheckTrue("no _EnsureBarsStripped in source", InStr(src, "_EnsureBarsStripped") = 0)
CheckTrue("dark theme on ListView", InStr(src, "_ApplyDarkTheme(Picker.lv.Hwnd)") > 0)
CheckTrue("dark theme on previewProse", InStr(src, "_ApplyDarkTheme(Picker.previewProse.Hwnd)") > 0)
CheckTrue("dark theme on previewMono", InStr(src, "_ApplyDarkTheme(Picker.previewMono.Hwnd)") > 0)
SetWindowPosCount := 0
i := 1
while (i := InStr(src, "SetWindowPos", false, i)) {
    SetWindowPosCount += 1
    i += 1
}
Check("single SetWindowPos call in source", SetWindowPosCount, 1)

; per-size column fit: col1+col2 == client width, no H bar, col2 == 90
for pair in [[1632, 832], [1280, 720], [1024, 640]] {
    w := pair[1]
    h := pair[2]
    Picker.gui.Move(, , w, h)
    Picker._OnSize(Picker.gui, 0, w, h)
    buf := Buffer(16, 0)
    DllCall("user32\GetClientRect", "Ptr", Picker.lv.Hwnd, "Ptr", buf.Ptr)
    cw := NumGet(buf, 8, "Int")
    w1 := SendMsg(0x101D, 0, 0, Picker.lv.Hwnd)   ; LVM_GETCOLUMNWIDTH
    w2 := SendMsg(0x101D, 1, 0, Picker.lv.Hwnd)
    CheckTrue(Format("col fit {}: no H bar", w) " -> " Format("w1+w2={} cw={} w2={}", w1 + w2, cw, w2),
        (w1 + w2 <= cw) && ((StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0) && (w2 = 90))
}

; too-small size: window clamps width; still no H bar and columns fit
Picker.gui.Move(, , 420, 320)
Picker._OnSize(Picker.gui, 0, 420, 320)
buf := Buffer(16, 0)
DllCall("user32\GetClientRect", "Ptr", Picker.lv.Hwnd, "Ptr", buf.Ptr)
cw := NumGet(buf, 8, "Int")
w1 := SendMsg(0x101D, 0, 0, Picker.lv.Hwnd)
w2 := SendMsg(0x101D, 1, 0, Picker.lv.Hwnd)
CheckTrue("col fit minimum size: no H bar (clamped width)",
    cw > 0 && (w1 + w2 <= cw) && ((StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0))

; restore original geometry for later sections
Picker.gui.Move(, , 1632, 832)
Picker._OnSize(Picker.gui, 0, 1632, 832)

; ------------------------------------------- 2. list scrolling still works
top0 := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)   ; LVM_GETTOPINDEX
SendMsg(0x1013, 39, 0, Picker.lv.Hwnd)          ; LVM_ENSUREVISIBLE row 40
top1 := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)
CheckTrue("LVM_ENSUREVISIBLE past page one moves first visible row", top1 > top0)
Say(Format("DIAG top0={} top1={}", top0, top1))

; ------------------------------------------- 3. preview scrolling still works
manyLines := ""
Loop 80 {
    if (A_Index > 1)
        manyLines .= "`r`n"
    manyLines .= "line " A_Index
}
Picker.previewMono.Visible := true
Picker.previewProse.Visible := false
Picker.previewMono.Value := manyLines
first0 := SendMsg(0x00CE, 0, 0, Picker.previewMono.Hwnd)   ; EM_GETFIRSTVISIBLELINE
SendMsg(0x00B6, 0, 5, Picker.previewMono.Hwnd)             ; EM_LINESCROLL +5
first1 := SendMsg(0x00CE, 0, 0, Picker.previewMono.Hwnd)
CheckTrue("EM_LINESCROLL moves first visible line down", first1 > first0)
Say(Format("DIAG emph first0={} first1={}", first0, first1))

; _OnWheel preview branch: needs the window visible (product guard), show
; NoActivate exactly like t_picker_ui Â§8, then hide again.
Picker.gui.Show("NoActivate")
Picker.previewMono.Value := manyLines
first2 := SendMsg(0x00CE, 0, 0, Picker.previewMono.Hwnd)
Picker._OnWheel(0xFF880000, 0, 0x020A, Picker.previewMono.Hwnd)  ; one notch down
first3 := SendMsg(0x00CE, 0, 0, Picker.previewMono.Hwnd)
CheckTrue("_OnWheel preview branch scrolls down", first3 > first2)
Picker._OnWheel(0x00780000, 0, 0x020A, Picker.previewMono.Hwnd)  ; one notch up
first4 := SendMsg(0x00CE, 0, 0, Picker.previewMono.Hwnd)
CheckTrue("_OnWheel preview branch scrolls up", first4 < first3)
Say(Format("DIAG wheel first2={} first3={} first4={}", first2, first3, first4))
Picker.gui.Hide()

; ------------------------------------------- 4. wrap policy per kind (Â§12.3.2)
wide := ""
Loop 200
    wide .= "x"
Picker.previewProse.Value := wide
Picker.previewProse.Move(10, 80, 140, 420)
nWrap := SendMsg(0x00BA, 0, 0, Picker.previewProse.Hwnd)   ; EM_GETLINECOUNT
CheckTrue("prose edit wraps a long line", nWrap > 1)
Picker.previewMono.Value := wide
Picker.previewMono.Move(10, 80, 140, 420)
nNoWrap := SendMsg(0x00BA, 0, 0, Picker.previewMono.Hwnd)
Check("mono edit does not wrap a long line", nNoWrap, 1)
; The wrap section physically narrowed the mono pane to 140 px; restore the
; real 1632x832 layout before measuring the auto-fit against pane width.
; Gui.Hide() restored the pre-Show size, so Move again before _OnSize.
Picker.gui.Move(, , 1632, 832)
Picker._OnSize(Picker.gui, 0, 1632, 832)

; ------------------------------------------- 5. preview fonts (universal monospace)
codeRow := RowIndexOf(codeId)
CheckTrue("code row is listed", codeRow > 0)
Picker._SelectRow(codeRow)
CheckTrue("code row shows the mono edit", Picker.previewMono.Visible && !Picker.previewProse.Visible)
txtRow := RowIndexOf(Picker.rows[2])
Picker._SelectRow(2)
CheckTrue("text row shows the prose edit", Picker.previewProse.Visible && !Picker.previewMono.Visible)

Check("prose edit face is Consolas", FontFaceOf(Picker.previewProse.Hwnd), "Consolas")
Check("mono edit face is Consolas", FontFaceOf(Picker.previewMono.Hwnd), "Consolas")
Check("both edits same height at build", FontHeightOf(Picker.previewProse.Hwnd), FontHeightOf(Picker.previewMono.Hwnd))
baseHp := Abs(FontHeightOf(Picker.previewProse.Hwnd))
baseHm := Abs(FontHeightOf(Picker.previewMono.Hwnd))

Picker.ConfigurePreviewFont(20)
Check("ConfigurePreviewFont(20) stores 20", Picker.previewFontSize, 20)
Picker._SelectRow(codeRow)
Check("prose face still Consolas after resize", FontFaceOf(Picker.previewProse.Hwnd), "Consolas")
Check("mono face still Consolas after resize", FontFaceOf(Picker.previewMono.Hwnd), "Consolas")
Check("both edits same height after resize", FontHeightOf(Picker.previewProse.Hwnd), FontHeightOf(Picker.previewMono.Hwnd))
CheckTrue("prose height grew", Abs(FontHeightOf(Picker.previewProse.Hwnd)) > baseHp)
CheckTrue("mono height grew", Abs(FontHeightOf(Picker.previewMono.Hwnd)) > baseHm)

Picker.ConfigurePreviewFont(Picker.previewFontSize)
Check("restore restores stored size", Picker.previewFontSize, 20)

; ------------------------------------------- 6. row-height image list
iw := 0
ih := 0
DllCall("comctl32\ImageList_GetIconSize", "Ptr", Picker.rowIL, "Int*", &iw, "Int*", &ih)
Check("ImageList cell width is 1 (row height only)", iw, 1)
Check("ImageList cell height is 52", ih, 52)
src := FileRead(A_ScriptDir . "\..\modules\picker.ahk")
CheckTrue("row list draws nothing (no thumbnail bitmap)", !InStr(src, "ImageList_Add") && !InStr(src, "ImageList_Replace"))
CheckTrue("row list built by _CreateRowList", InStr(src, "_CreateRowList()") > 0)
CheckTrue("picker draws no letterbox thumbnail", !InStr(src, "Thumb.Letterbox"))

Picker.Close()
SQLiteTest.Close()
if (g_fail == 0) {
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

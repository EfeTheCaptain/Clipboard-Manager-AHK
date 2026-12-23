#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_wheel.ahk
; Picker wheel scrolling + bar guarantee + preview font (SPEC 13.2/13.3).
;
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_wheel_results.txt"
g_db  := A_ScriptDir . "\t_picker_wheel.db"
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
ExStyleOf(hwnd) {
    return DllCall("user32\GetWindowLongPtrW", "Ptr", hwnd, "Int", -20, "Ptr")
}
HScrollAbsent(hwnd) {
    return (StyleOf(hwnd) & 0x00100000) = 0 && (StyleOf(hwnd) & 0x00200000) = 0
}
SendMsg(msg, w, l, hwnd) {
    return DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", msg, "Ptr", w, "Ptr", l, "Ptr")
}
RowIndexOf(id) {
    Loop Picker.rows.Length {
        if (Picker.rows[A_Index] = id)
            return A_Index
    }
    return 0
}
ExtentWithFont(hwnd, text) {
    hf := DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x31, "Ptr", 0, "Ptr", 0, "Ptr")
    hdc := DllCall("user32\GetDC", "Ptr", hwnd, "Ptr")
    old := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", hf, "Ptr")
    buf := Buffer(8, 0)
    DllCall("gdi32\GetTextExtentPoint32W", "Ptr", hdc, "Ptr", StrPtr(text), "Int", StrLen(text), "Ptr", buf.Ptr)
    w := NumGet(buf, 0, "Int")
    DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", old, "Ptr")
    DllCall("user32\ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
    return w
}

; ------------------------------------------------------------- synthetic data
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

Loop 120 {
    Product.IntakeText("wheel scroll row number " A_Index, "notepad.exe", "Scroll " A_Index)
}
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

; ------------------------------------------------- 1. bars hidden
CheckTrue("ListView keeps WS_VSCROLL rows overflow", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0)
CheckTrue("ListView has no WS_HSCROLL", (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)

; ------------------------------------------- 2. wheel scrolls both directions
; NEGATIVE notches scroll DOWN (list's own WM_VSCROLL SB_LINEDOWN), POSITIVE
; scroll UP (SB_LINEUP); exactly 3 rows per notch, never fractional.
top0 := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)
Picker._WheelList(-1)
top1 := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)
Check("wheel down one notch moves +3", top1, top0 + 3)
Picker._WheelList(-2)
top2 := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)
Check("wheel down two notches moves +6", top2, top1 + 6)
Picker._WheelList(1)
top3 := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)
Check("wheel up one notch moves -3", top3, top2 - 3)
CheckTrue("style 0 after wheel", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0 && (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)

; ------------------------------------------- 3. pagination seam
Picker._SelectRow(Picker.loaded)
before := Picker.refreshCount
Picker._WheelList(-1)
after := Picker.refreshCount
Check("wheel down at last loaded triggers refresh once", after - before, 1)

; ------------------------------------------- 4. wheel up at top no-op
Picker._WheelList(100)
topT := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)
Picker._WheelList(1)
topT2 := SendMsg(0x1027, 0, 0, Picker.lv.Hwnd)
Check("wheel up at top no-op", topT2, topT)

; ------------------------------------------- 5. bar guarantee sequence
Picker._SelectRow(1)
Picker._MoveSelection(Picker.loaded - 1)
CheckTrue("style 0 after arrow-down", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0 && (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)
Picker._WheelList(-1)
CheckTrue("style 0 after wheel-down pagination", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0 && (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)
Loop 40
    Picker._WheelList(-1)
CheckTrue("style 0 after wheel to end", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0 && (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)
Picker._WheelList(100)
CheckTrue("style 0 after wheel up to top", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0 && (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)
Picker._Refresh(true)
CheckTrue("style 0 after Refresh(true)", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0 && (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)
Picker.gui.Move(, , 1632, 832)
Picker._OnSize(Picker.gui, 0, 1632, 832)
CheckTrue("style 0 after OnSize", (StyleOf(Picker.lv.Hwnd) & 0x00200000) != 0 && (StyleOf(Picker.lv.Hwnd) & 0x00100000) = 0)

; ------------------------------------------- 6. preview font
Check("default previewFontSize", Picker.previewFontSize, 14)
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
codeRow := RowIndexOf(codeId)
Picker._SelectRow(codeRow)
Check("prose edit face is Consolas", FontFaceOf(Picker.previewProse.Hwnd), "Consolas")
Check("mono edit face is Consolas", FontFaceOf(Picker.previewMono.Hwnd), "Consolas")
Check("both edits same height at build", FontHeightOf(Picker.previewProse.Hwnd), FontHeightOf(Picker.previewMono.Hwnd))
baseH := Abs(FontHeightOf(Picker.previewProse.Hwnd))

Picker._SelectRow(codeRow)
Picker.ConfigurePreviewFont(18)
H18p := Abs(FontHeightOf(Picker.previewProse.Hwnd))
H18m := Abs(FontHeightOf(Picker.previewMono.Hwnd))
CheckTrue("height grew to 18", H18p > baseH)
CheckTrue("mono height grew", H18m > baseH)

Picker._SelectRow(2)
Picker.ConfigurePreviewFont(14)
Check("restore restores stored size", Picker.previewFontSize, 14)
CheckTrue("restore shrank back", Abs(FontHeightOf(Picker.previewProse.Hwnd)) < H18p)
CheckTrue("mono shrank back", Abs(FontHeightOf(Picker.previewMono.Hwnd)) < H18m)
Check("faces still Consolas after restore", FontFaceOf(Picker.previewProse.Hwnd), "Consolas")
Check("mono face still Consolas after restore", FontFaceOf(Picker.previewMono.Hwnd), "Consolas")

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

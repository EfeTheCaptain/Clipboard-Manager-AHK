#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests\t_wire_picker.ahk
; Wire picker configuration tests: pageSize, previewLines, rowGap, hideFromCapture.
;

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_wire_picker_results.txt"
g_db  := A_ScriptDir . "\t_wire_picker.db"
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

; ----------------------------------------------------------- helper functions
ImageListCellSize(il) {
    iw := 0
    ih := 0
    DllCall("comctl32\ImageList_GetIconSize", "Ptr", il, "Int*", &iw, "Int*", &ih)
    return [iw, ih]
}
ItemHeight(lvHwnd) {
    rc := Buffer(16, 0)
    NumPut("Int", 0, rc, 0) ; LVIR_BOUNDS
    DllCall("user32\SendMessageW", "Ptr", lvHwnd, "UInt", 0x100E, "Ptr", 0, "Ptr", rc.Ptr)
    return NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int")
}
; LVSIL_SMALL (1): report-view ListView row icons and row height.
ImageListOf(lvHwnd) {
    return DllCall("user32\SendMessageW", "Ptr", lvHwnd, "UInt", 0x1002, "Ptr", 1, "Ptr", 0, "Ptr")
}

; ------------------------------------------------------------- synthetic data
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

; Many text rows so the list has a second page.
Loop 60 {
    Product.IntakeText("wire picker row number " A_Index, "notepad.exe", "Row " A_Index)
}

Picker._Build()
Picker._Refresh(true)
Picker.gui.Move(, , 1632, 832)
Picker._OnSize(Picker.gui, 0, 1632, 832)

; ------------------------------------------- A) Page size tests
Check("ConfigurePageSize(100) -> pageSize 100", Picker.pageSize, 100)

Picker.ConfigurePageSize(50)
Check("ConfigurePageSize(50) -> pageSize 50", Picker.pageSize, 50)

Picker.ConfigurePageSize(0)
Check("ConfigurePageSize(0) -> pageSize 1", Picker.pageSize, 1)

Picker.ConfigurePageSize(-3)
Check("ConfigurePageSize(-3) -> pageSize 1", Picker.pageSize, 1)

Picker.ConfigurePageSize(9999)
Check("ConfigurePageSize(9999) -> pageSize 2000", Picker.pageSize, 2000)

; Reset to 100 for row count checks
Picker.pageSize := 100
Picker._Refresh(true)

Picker.ConfigurePageSize(10)
Picker._Refresh(true)
Check("ConfigurePageSize(10) + refresh -> rows.Length 10", Picker.rows.Length, 10)

Picker.ConfigurePageSize(25)
Picker._Refresh(true)
Check("ConfigurePageSize(25) + refresh -> rows.Length 25", Picker.rows.Length, 25)

Picker.ConfigurePageSize(1000)
Picker._Refresh(true)
Check("ConfigurePageSize(1000) + refresh -> rows.Length 60", Picker.rows.Length, 60)

; Restore to 100, rows should still be 60 (only 60 items exist)
Picker.ConfigurePageSize(100)
Picker._Refresh(true)
Check("ConfigurePageSize(100) + refresh -> rows.Length 60", Picker.rows.Length, 60)

; ------------------------------------------- B) Preview lines tests
Picker.pageSize := 100
Picker._Refresh(true)

Picker.ConfigurePreviewLines(30)
Check("ConfigurePreviewLines(30) -> previewLines 30", Picker.previewLines, 30)

Picker.ConfigurePreviewLines(5)
Check("ConfigurePreviewLines(5) -> previewLines 5", Picker.previewLines, 5)

Picker.ConfigurePreviewLines(0)
Check("ConfigurePreviewLines(0) -> previewLines 5 (clamp)", Picker.previewLines, 5)

Picker.ConfigurePreviewLines(9999)
Check("ConfigurePreviewLines(9999) -> previewLines 500", Picker.previewLines, 500)

Picker.ConfigurePreviewLines(12)
Check("ConfigurePreviewLines(12) -> previewLines 12", Picker.previewLines, 12)

; Fmt.Preview tests
lines := ""
Loop 40 {
    lines .= (A_Index = 1 ? "" : "`n") . "line " . A_Index
}
row := Map("kind", "text", "size", 500)

p5 := Fmt.Preview(row, lines, 5)
CheckTrue("p5 contains '... +35 more lines'", InStr(p5, "... +35 more lines") > 0)
CheckTrue("p5 contains 'line 5'", InStr(p5, "line 5") > 0)
CheckTrue("p5 no 'line 6'", InStr(p5, "line 6") = 0)

p12 := Fmt.Preview(row, lines, 12)
CheckTrue("p12 contains '... +28 more lines'", InStr(p12, "... +28 more lines") > 0)

Picker.ConfigurePreviewLines(30)
p30 := Fmt.Preview(row, lines, Picker.previewLines)
CheckTrue("p30 contains '... +10 more lines'", InStr(p30, "... +10 more lines") > 0)

; Source check: Fmt.Preview called with Picker.previewLines, not literal 30
src := FileRead(A_ScriptDir . "\..\modules\picker.ahk")
CheckTrue("Fmt.Preview uses Picker.previewLines param (not literal 30)", InStr(src, "Fmt.Preview(full, Cards.ItemText(full), Picker.previewLines)") > 0)

; ------------------------------------------- C) Row gap tests
; Row Gap is extra space on 52 px base row height and may go
; negative. row-height image list exists at every value; holds no
; pictures (rows text only).
Picker.ConfigureRowGap(0)
Check("ConfigureRowGap(0) -> rowGap 0", Picker.rowGap, 0)
Check("image list exists at gap 0", Picker.rowIL != 0, true)
cs0 := ImageListCellSize(Picker.rowIL)
Check("ImageList cell width is 1 at gap 0", cs0[1], 1)
Check("ImageList cell height is 52 at gap 0", cs0[2], 52)
Check("ImageListOf(lv.Hwnd) equals rowIL at gap 0", ImageListOf(Picker.lv.Hwnd), Picker.rowIL)
h0 := ItemHeight(Picker.lv.Hwnd)
CheckTrue("row height at least 52px cell (gap 0)", h0 >= 52 && h0 <= 60)
Picker.ConfigureRowGap(10)
Check("ConfigureRowGap(10) -> rowGap 10", Picker.rowGap, 10)
cs10 := ImageListCellSize(Picker.rowIL)
Check("ImageList cell width is 1 at gap 10", cs10[1], 1)
Check("ImageList cell height is 62 at gap 10", cs10[2], 62)
Check("ImageListOf(lv.Hwnd) equals NEW rowIL (rebuilt)", ImageListOf(Picker.lv.Hwnd), Picker.rowIL)
h10 := ItemHeight(Picker.lv.Hwnd)
CheckTrue("row height increased by 10 at gap 10", (h10 - h0) = 10)
Picker.ConfigureRowGap(-20)
Check("ConfigureRowGap(-20) -> rowGap -20", Picker.rowGap, -20)
csNeg := ImageListCellSize(Picker.rowIL)
Check("cell height is 32 at gap -20 (52 - 20)", csNeg[2], 32)
hNeg := ItemHeight(Picker.lv.Hwnd)
CheckTrue("a negative gap tightens the row below the gap-10 row", hNeg < h10)
Picker.ConfigureRowGap(-99)
Check("ConfigureRowGap(-99) -> rowGap -30 (clamp)", Picker.rowGap, -30)
csFloor := ImageListCellSize(Picker.rowIL)
Check("cell height floors at 22 at the bottom clamp", csFloor[2], 22)
Picker.ConfigureRowGap(99)
Check("ConfigureRowGap(99) -> rowGap 40 (clamp)", Picker.rowGap, 40)
cs99 := ImageListCellSize(Picker.rowIL)
Check("cell height is 92 at gap 40 (52 + 40)", cs99[2], 92)
Picker.ConfigureRowGap(0)
Check("ConfigureRowGap(0) -> rowGap 0", Picker.rowGap, 0)
cs0b := ImageListCellSize(Picker.rowIL)
Check("cell width stays 1 at gap 0 again", cs0b[1], 1)
Check("cell height back to 52", cs0b[2], 52)
h0b := ItemHeight(Picker.lv.Hwnd)
Check("ItemHeight back to h0", h0b, h0)

; ------------------------------------------- D) Hide capture tests
Picker.ConfigureHideFromCapture(true)
Check("ConfigureHideFromCapture(true) -> hideFromCapture true", Picker.hideFromCapture, true)

Picker.ConfigureHideFromCapture(0)
Check("ConfigureHideFromCapture(0) -> hideFromCapture false", Picker.hideFromCapture, false)

Picker.ConfigureHideFromCapture(true)
Checker1 := Picker._ApplyCaptureAffinity(Picker.gui.Hwnd)
CheckTrue("_ApplyCaptureAffinity truthy on hide true", Checker1 != 0)
aff := 0
DllCall("user32\GetWindowDisplayAffinity", "Ptr", Picker.gui.Hwnd, "UInt*", &aff)
Check("GetWindowDisplayAffinity returns 0x11", aff, 0x11)
Picker.ConfigureHideFromCapture(false)
Checker2 := Picker._ApplyCaptureAffinity(Picker.gui.Hwnd)
CheckTrue("_ApplyCaptureAffinity truthy on hide false", Checker2 != 0)
aff := 0
DllCall("user32\GetWindowDisplayAffinity", "Ptr", Picker.gui.Hwnd, "UInt*", &aff)
Check("GetWindowDisplayAffinity returns 0 after disable", aff, 0)

; ------------------------------------------- E) Cleanup
Picker.ConfigurePageSize(100)
Picker.ConfigurePreviewLines(30)
Picker.ConfigureRowGap(0)
Picker.ConfigureHideFromCapture(false)
Picker.Close()
SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

if (g_fail == 0) {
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

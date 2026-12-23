#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_size.ahk
; Percentage window sizing (SPEC §12.2): Picker._SizeForWork pure cases,
; ConfigureSize storage, and the built-but-hidden Gui carries no resize
; style bits. Drives a hidden Picker._Build() against a disposable
; database; never calls Picker.Open and never shows the window.
;
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_size_results.txt"
g_db  := A_ScriptDir . "\t_picker_size.db"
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

; ------------------------------------------------------------- synthetic data
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

; ------------------------------------------------------------------ build it
Picker._Build()
CheckTrue("hidden gui exists", Picker.gui != 0 && Picker.gui.Hwnd != 0)
CheckTrue("gui is not visible", !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))

; ------------------------------------------- no resize style on the hidden Gui
; WS_THICKFRAME (0x00040000) is the resize-frame bit; +Resize adds it.
style := DllCall("user32\GetWindowLongPtrW", "Ptr", Picker.gui.Hwnd, "Int", -16, "Ptr")
Check("no WS_THICKFRAME on built gui (fixed size)", style & 0x00040000, 0)

; ------------------------------------------------------------- _SizeForWork
sz := Picker._SizeForWork(1920, 1040, 85, 80)
Check("1920x1040@85/80 width", sz.w, 1632)
Check("1920x1040@85/80 height", sz.h, 832)
Check("1920x1040@85/80 centred x", sz.x, 144)
Check("1920x1040@85/80 centred y", sz.y, 104)

; Small work area: percentage size clamps up to the minimum, then fits.
sz := Picker._SizeForWork(800, 600, 85, 80)
Check("800x600@85/80 width clamps to minimum", sz.w, 760)
Check("800x600@85/80 height", sz.h, 480)
Check("800x600 centred x", sz.x, 20)
Check("800x600 centred y", sz.y, 60)

; Work area smaller than the minimum: the window takes the whole work area.
sz := Picker._SizeForWork(700, 400, 85, 80)
Check("700x400 (below minimum) width is work area", sz.w, 700)
Check("700x400 (below minimum) height is work area", sz.h, 400)
Check("700x400 x", sz.x, 0)
Check("700x400 y", sz.y, 0)

; Percentage bounds: 30 wide clamps up to the 760 minimum, 100 tall is full.
sz := Picker._SizeForWork(1920, 1040, 30, 100)
Check("pct 30 width clamps to minimum", sz.w, 760)
Check("pct 100 height is full work height", sz.h, 1040)
Check("pct 30/100 x", sz.x, 580)
Check("pct 30/100 y", sz.y, 0)

; Out-of-range percentages clamp to the 30-100 bounds.
sz := Picker._SizeForWork(1920, 1040, 4, 250)
Check("pct below 30 clamps to 30", sz.w, 760)
Check("pct above 100 clamps to 100", sz.h, 1040)

; 100/100 takes the whole work area.
sz := Picker._SizeForWork(1920, 1040, 100, 100)
Check("100/100 width", sz.w, 1920)
Check("100/100 height", sz.h, 1040)
Check("100/100 x", sz.x, 0)
Check("100/100 y", sz.y, 0)

; ------------------------------------------------------------- ConfigureSize
Picker.ConfigureSize(90, 70)
Check("ConfigureSize stores width pct", Picker.widthPct, 90)
Check("ConfigureSize stores height pct", Picker.heightPct, 70)
sz := Picker._SizeForWork(1920, 1040, Picker.widthPct, Picker.heightPct)
Check("stored pct drives _SizeForWork width", sz.w, 1728)
Check("stored pct drives _SizeForWork height", sz.h, 728)
Picker.ConfigureSize(20, 500)
Check("ConfigureSize clamps width to 30", Picker.widthPct, 30)
Check("ConfigureSize clamps height to 100", Picker.heightPct, 100)
Picker.ConfigureSize(85, 80)
Check("ConfigureSize restores default width", Picker.widthPct, 85)
Check("ConfigureSize restores default height", Picker.heightPct, 80)

; Source keeps no fixed size or resize options (§12.2 rule 2).
src := FileRead(A_ScriptDir . "\..\modules\picker.ahk")
CheckTrue("source has no +Resize option", !InStr(src, "+Resize"))
CheckTrue("source has no +MinSize option", !InStr(src, "+MinSize"))
CheckTrue("source has no fixed w1060 h620 size", !InStr(src, "w1060 h620"))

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

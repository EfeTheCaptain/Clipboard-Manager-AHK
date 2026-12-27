#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_vague.ahk
; Headless wiring test for the "Any-word search" toggle in modules/picker.ahk (whole-word default).
; Drives a hidden Picker._Build() GUI against a disposable database; never
; calls Picker.Open or gui.Show. Creates tests\t_picker_vague.db.
;
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_vague_results.txt"
g_db  := A_ScriptDir . "\t_picker_vague.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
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

; ------------------------------------------------------------- synthetic data
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

; A contains both query words (adjacent); B/C each contain one; D none; one image row.
rA := Product.IntakeText("purple garage in a shed", "notepad.exe", "A title")
rB := Product.IntakeText("purple ribbon on the desk", "notepad.exe", "B title")
rC := Product.IntakeText("garage door opener here", "notepad.exe", "C title")
rD := Product.IntakeText("unrelated row of text", "notepad.exe", "D title")
rI := Cards.AddImage("img-fp-pv-1", 10, 10, 100, "C:\synthetic\pv.png", "mspaint.exe", "Paint")

; ------------------------------------------------------------------ build it
Picker._Build()
Check("checkbox label", Picker.vagueCtl.Text, "Any-word search")
Check("default vague state", Picker.vague, false)
Check("default checkbox value", Picker.vagueCtl.Value, 0)
Check("picker kind starts all", Picker.kind, "all")

; --------------------------------------------------------------- whole-word default
Picker.search.Value := "purple garage"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker._Refresh(true)
Check("default total matches direct count", Picker.total, Cards.SearchCount("purple garage", Picker.kind, Picker.sinceUs))
CheckTrue("default keeps both-words row first", Picker.rows.Length ? Picker.rows[1] = rA.id : false)
Check("default total 1 (requires words)", Picker.total, 1)

; ---------------------------------------------------------------- vague on
Picker.vagueCtl.Value := 1
Picker._OnVagueChanged()
Picker._Refresh(true)
CheckTrue("vague total >= 3", Picker.total >= 3)
Check("vague total matches direct count", Picker.total, Cards.SearchCountVague("purple garage", Picker.kind, Picker.sinceUs))
Check("vague first row is A", Picker.rows.Length ? Picker.rows[1] : 0, rA.id)
; rows contain A, B, C
CheckTrue("vague rows contain A", _Contains(Picker.rows, rA.id))
CheckTrue("vague rows contain B", _Contains(Picker.rows, rB.id))
CheckTrue("vague rows contain C", _Contains(Picker.rows, rC.id))

; -------------------------------------------------------------- vague empty search
Picker.search.Value := ""
Picker._Refresh(true)
Check("vague empty total image", Picker.total, 5)
CheckTrue("image id in rows", _Contains(Picker.rows, rI.id))

; --------------------------------------------------------------- back default
Picker.search.Value := "purple garage"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker._Refresh(true)
Check("unchecking vague restores whole-word default", Picker.vague, false)
Check("default off returns direct count", Picker.total, Cards.SearchCount("purple garage", Picker.kind, Picker.sinceUs))
Check("whole-word default total 1 uncheck", Picker.total, 1)

; -------------------------------------------------------------- direct api check
Picker.vagueCtl.Value := 1
Picker.search.Value := "purple garage"
Picker._OnVagueChanged()
Picker._Refresh(true)
Picker.kind := "all"
vp := Cards.PageVague("purple garage", "all", 0, 100)
want := []
for _, row in vp
    want.Push(row["id"])
Check("direct api row count", Picker.rows.Length, want.Length)
okOrder := true
Loop Picker.rows.Length
    if (Picker.rows[A_Index] != want[A_Index])
        okOrder := false
CheckTrue("picker rows match PageVague order", okOrder)

; ------------------------------------------------------------ preview wrapping
; The preview must NOT wrap: it scrolls sideways so that diagram and code lines
; keep their columns. ES_AUTOHSCROLL (0x80) is Windows' "scroll sideways rather
; than wrap" bit, so a non-wrapping control must have it set.
GWL_STYLE := -16
ES_AUTOHSCROLL := 0x0080
EM_GETLINECOUNT := 0x00BA
pvCtl := Picker.previewMono
pvStyle := DllCall("user32.dll\GetWindowLongPtrW", "Ptr", pvCtl.HWnd, "Int", GWL_STYLE, "Ptr")
CheckTrue("preview scrolls sideways instead of wrapping", (pvStyle & ES_AUTOHSCROLL) != 0)
; A 2,000-character line with no newlines must NOT wrap into many display lines
; (a non-wrapping Edit still reports 2 here, a wrapping one reports dozens), and
; the count must not grow when the control is narrowed.
longLine := ""
Loop 200
    longLine .= "abcdefghij"
pvCtl.Value := longLine
nWide := DllCall("user32.dll\SendMessageW", "Ptr", pvCtl.HWnd, "UInt", EM_GETLINECOUNT, "Ptr", 0, "Ptr", 0, "Ptr")
px := 0
py := 0
pw := 0
ph := 0
pvCtl.GetPos(&px, &py, &pw, &ph)
pvCtl.Move(10, 80, 140, ph)
nNarrow := DllCall("user32.dll\SendMessageW", "Ptr", pvCtl.HWnd, "UInt", EM_GETLINECOUNT, "Ptr", 0, "Ptr", 0, "Ptr")
pvCtl.Move(px, py, pw, ph)
CheckTrue("a long line stays on a few display lines without wrapping", nWide <= 2)
Check("narrowing the preview does not wrap it", nNarrow, nWide)
; Wrapping is layout only: the control must still hold byte-for-byte what it was
; handed, and hard line breaks must survive it. Nothing here touches the stored
; row, and the paste path reads the store, not this control.
CheckTrue("no-wrap display does not alter the text it shows", pvCtl.Value = longLine)
hardLines := "alpha`r`nbeta`r`ngamma"
pvCtl.Value := hardLines
; Windows normalises how a line break is spelled inside an edit control: handed CRLF
; it may answer with LF. The line structure is what must survive, not the spelling.
pvBreaks := StrLen(pvCtl.Value) - StrLen(StrReplace(pvCtl.Value, "`n"))
CheckTrue("hard line breaks survive display", pvBreaks = 2)
CheckTrue("every hard-broken line is still shown", InStr(pvCtl.Value, "alpha") > 0 && InStr(pvCtl.Value, "beta") > 0 && InStr(pvCtl.Value, "gamma") > 0)

; ------------------------------------------------------------------- cleanup
Picker.Close()
SQLiteTest.Close()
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

_Contains(arr, val) {
    for _, v in arr
        if (v = val)
            return true
    return false
}
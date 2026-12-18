#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_vague.ahk
; Headless wiring test for the "Any-word search" toggle in modules/picker.ahk.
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

; --------------------------------------------------------------- exact default
Picker.search.Value := "purple garage"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker._Refresh(true)
Check("exact total is 1", Picker.total, 1)
Check("exact lv count is 1", Picker.lv.GetCount(), 1)
Check("exact first row is A", Picker.rows.Length ? Picker.rows[1] : 0, rA.id)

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
Check("vague empty total excludes image", Picker.total, 4)
CheckTrue("image id not in rows", !_Contains(Picker.rows, rI.id))

; --------------------------------------------------------------- vague back off
Picker.search.Value := "purple garage"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker._Refresh(true)
Check("vague off returns exact 1", Picker.total, 1)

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
; The preview must break a long line at its visible width instead of running it
; off past the edge. ES_AUTOHSCROLL (0x80) is Windows' "scroll sideways rather
; than wrap" bit, so a wrapping control must have it clear.
GWL_STYLE := -16
ES_AUTOHSCROLL := 0x0080
EM_GETLINECOUNT := 0x00BA
pvStyle := DllCall("user32.dll\GetWindowLongPtrW", "Ptr", Picker.preview.HWnd, "Int", GWL_STYLE, "Ptr")
CheckTrue("preview does not scroll sideways instead of wrapping", (pvStyle & ES_AUTOHSCROLL) = 0)
; A 2,000-character line with no newlines must occupy many display lines, and more
; of them once the control is narrower: that reflow is what the resize handler
; leans on, so it is asserted here rather than assumed.
longLine := ""
Loop 200
    longLine .= "abcdefghij"
Picker.preview.Value := longLine
nWide := DllCall("user32.dll\SendMessageW", "Ptr", Picker.preview.HWnd, "UInt", EM_GETLINECOUNT, "Ptr", 0, "Ptr", 0, "Ptr")
px := 0
py := 0
pw := 0
ph := 0
Picker.preview.GetPos(&px, &py, &pw, &ph)
Picker.preview.Move(10, 80, 140, ph)
nNarrow := DllCall("user32.dll\SendMessageW", "Ptr", Picker.preview.HWnd, "UInt", EM_GETLINECOUNT, "Ptr", 0, "Ptr", 0, "Ptr")
Picker.preview.Move(px, py, pw, ph)
CheckTrue("a long line occupies many display lines", nWide > 10)
CheckTrue("narrowing the preview re-wraps it", nNarrow > nWide)
; Wrapping is layout only: the control must still hold byte-for-byte what it was
; handed, and hard line breaks must survive it. Nothing here touches the stored
; row, and the paste path reads the store, not this control.
CheckTrue("wrapping does not alter the text it shows", Picker.preview.Value = longLine)
hardLines := "alpha`r`nbeta`r`ngamma"
Picker.preview.Value := hardLines
; Windows normalises how a line break is spelled inside an edit control: handed CRLF
; it may answer with LF. The line structure is what must survive, not the spelling.
pvBreaks := StrLen(Picker.preview.Value) - StrLen(StrReplace(Picker.preview.Value, "`n"))
CheckTrue("hard line breaks survive display", pvBreaks = 2)
CheckTrue("every hard-broken line is still shown", InStr(Picker.preview.Value, "alpha") > 0 && InStr(Picker.preview.Value, "beta") > 0 && InStr(Picker.preview.Value, "gamma") > 0)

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
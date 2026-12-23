#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_similar.ahk
; Headless wiring test for the "Typo/suffix-tolerant search" toggle in modules/picker.ahk.
; Drives a hidden Picker._Build() GUI against a disposable database; never
; calls Picker.Open or gui.Show. Creates tests\t_picker_similar.db.
;
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_similar_results.txt"
g_db  := A_ScriptDir . "\t_picker_similar.db"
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

; A contains both query words; B/C each contain one; D none; one image row; one list row; one Turkish row.
rA := Product.IntakeText("purple garage in a shed", "notepad.exe", "A title")
rB := Product.IntakeText("purple bicycle outside", "notepad.exe", "B title")
rC := Product.IntakeText("green garage door", "notepad.exe", "C title")
rD := Product.IntakeText("unrelated row of text", "notepad.exe", "D title")
rI := Cards.AddImage("img-fp-ps-1", 10, 10, 100, "C:\synthetic\ps.png", "mspaint.exe", "Paint")
L := Product.IntakeText("alpha notebook`napple orchard`navocado toast", "notepad.exe", "L title")
trText := "kitap" Chr(0x131) "lar masada duruyor"
rT := Product.IntakeText(trText, "notepad.exe", "T title")

; ------------------------------------------------------------------ build it
Picker._Build()
Check("checkbox label", Picker.vagueCtl.Text, "Any-word search")
Check("default vague state", Picker.vague, false)
Check("default checkbox value", Picker.vagueCtl.Value, 0)
Check("typo/suffix-tolerant search is default", Picker.similar, true)
Check("picker kind starts all", Picker.kind, "all")
Picker.search.Value := "purple garag"
Picker._Refresh(true)
similarPage := Cards.PageSimilar("purple garag", Picker.kind, 0, 1000, Picker.sinceUs)
similarIds := []
for _, row in similarPage
    similarIds.Push(row["id"])
Check("similar row count matches direct page", Picker.rows.Length, similarIds.Length)
okOrder := true
Loop Picker.rows.Length
    if (Picker.rows[A_Index] != similarIds[A_Index])
        okOrder := false
CheckTrue("picker rows match PageSimilar order", okOrder)

; -------------------------------------------------------------- similar Turkish
Picker.search.Value := "kitap masa"
Picker.kind := "all"
Picker._Refresh(true)
CheckTrue("similar Turkish row contains T", _Contains(Picker.rows, rT.id))

; -------------------------------------------------------------- list searchable
Picker.search.Value := "aple orchad"
Picker.kind := "all"
Picker._Refresh(true)
CheckTrue("similar list row contains L", _Contains(Picker.rows, L.id))
CheckTrue("similar list first row is L", Picker.rows.Length ? Picker.rows[1] = L.id : false)

; -------------------------------------------------------------- image metadata
Picker.kind := "image"
Picker.search.Value := "mspaint"
Picker._Refresh(true)
Check("similar image total is 1", Picker.total, 1)
CheckTrue("similar image first row is IMG", Picker.rows.Length ? Picker.rows[1] = rI.id : false)

; -------------------------------------------------------------- exact All metadata
Picker.kind := "all"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker.search.Value := "mspaint"
Picker._Refresh(true)
CheckTrue("exact All rows include IMG", _Contains(Picker.rows, rI.id))

; -------------------------------------------------------------- empty similar
Picker.search.Value := ""
Picker._Refresh(true)
CheckTrue("empty similar includes IMG", _Contains(Picker.rows, rI.id))
CheckTrue("empty similar contains L", _Contains(Picker.rows, L.id))

; ------------------------------------------------- still exact when similar off
Picker.search.Value := "purple garage"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker.similar := false
Picker._Refresh(true)
Check("explicit exact mode returns 1", Picker.total, 1)
Picker.similar := true
Picker._Refresh(true)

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

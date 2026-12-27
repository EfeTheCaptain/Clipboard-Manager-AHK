#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_similar.ahk
; Headless wiring test picker search contract slice 18: one
; search only, typed word matched whole or prefix; old
; Any-word checkbox and trigram mode gone.
; Drives hidden Picker._Build() GUI disposable database; never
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

rA := Product.IntakeText("-burn in log", "notepad.exe", "A title")
rB := Product.IntakeText("run burn* now", "notepad.exe", "B title")
rC := Product.IntakeText("burn.. report", "notepad.exe", "C title")
rD := Product.IntakeText("b u r n", "notepad.exe", "D title")
rE := Product.IntakeText("only -urn here", "notepad.exe", "E title")
rF := Product.IntakeText("burning wood", "notepad.exe", "F title")
rG := Product.IntakeText("no match at all", "turnip.exe", "Turnip")
rH := Product.IntakeText("report only", "notepad.exe", "H title")
rI := Cards.AddImage("img-fp-ps-1", 10, 10, 100, "C:\synthetic\ps.png", "mspaint.exe", "Paint")
H1 := Product.IntakeText("heretic", "notepad.exe", "H1 title")
H2 := Product.IntakeText("heretics", "notepad.exe", "H2 title")

; ------------------------------------------------------------------ build it
Picker._Build()
Check("no vagueCtl property", Picker.HasProp("vagueCtl"), false)
Check("no vague property", Picker.HasProp("vague"), false)
Check("no similar property", Picker.HasProp("similar"), false)
Check("Cards.SearchCountVague is gone", Cards.HasProp("SearchCountVague"), false)
Check("Cards.PageVague is gone", Cards.HasProp("PageVague"), false)
Check("picker kind starts all", Picker.kind, "all")

; --------------------------------------------------------------- default burn search
Picker.search.Value := "burn"
Picker._Refresh(true)
Check("burn total", Picker.total, 4)
CheckTrue("burn rows contain A", _Contains(Picker.rows, rA.id))
CheckTrue("burn rows contain B", _Contains(Picker.rows, rB.id))
CheckTrue("burn rows contain C", _Contains(Picker.rows, rC.id))
CheckTrue("burn rows contain F (burning prefix)", _Contains(Picker.rows, rF.id))
CheckTrue("burn rows exclude D (b u r n)", !_Contains(Picker.rows, rD.id))
CheckTrue("burn rows exclude E (-urn)", !_Contains(Picker.rows, rE.id))
CheckTrue("burn rows exclude G (Turnip)", !_Contains(Picker.rows, rG.id))
Check("burn total matches direct count", Picker.total, Cards.SearchCount("burn", Picker.kind, Picker.sinceUs))

; --------------------------------------------------------------- exact-first ordering
Picker.search.Value := "heretic"
Picker._Refresh(true)
Check("heretic total", Picker.total, 2)
Check("heretic exact row first", Picker.rows.Length ? Picker.rows[1] : 0, H1.id)
Picker.search.Value := "heretics"
Picker._Refresh(true)
Check("heretics total", Picker.total, 2)
Check("heretics exact plural first", Picker.rows.Length ? Picker.rows[1] : 0, H2.id)
Picker.search.Value := "heret"
Picker._Refresh(true)
Check("heret prefix total", Picker.total, 2)
Check("heret newest partial first", Picker.rows.Length ? Picker.rows[1] : 0, H2.id)
Check("heret count equals picker total", Picker.total, Cards.SearchCount("heret", Picker.kind, Picker.sinceUs))

; --------------------------------------------------------------- scattered letters never match
Picker.search.Value := "itr"
Picker._Refresh(true)
Check("scattered itr finds nothing", Picker.total, 0)

; --------------------------------------------------------------- multi-word default requires every word
Picker.search.Value := "burn report"
Picker._Refresh(true)
Check("burn report total", Picker.total, 1)
CheckTrue("burn report has C (both words)", _Contains(Picker.rows, rC.id))
CheckTrue("burn report excludes H (report only)", !_Contains(Picker.rows, rH.id))
CheckTrue("burn report excludes A (burn only)", !_Contains(Picker.rows, rA.id))

; --------------------------------------------------------------- punctuation around token ignored
Picker.search.Value := "burn*"
Picker._Refresh(true)
Check("punctuation around token ignored", Picker.total, 4)

; --------------------------------------------------------------- image metadata
Picker.kind := "image"
Picker.search.Value := "mspaint"
Picker._Refresh(true)
Check("image metadata total 1", Picker.total, 1)
Check("image metadata first row IMG", Picker.rows.Length ? Picker.rows[1] : 0, rI.id)
Picker.kind := "all"
Picker.search.Value := "paint"
Picker._Refresh(true)
Check("All tab metadata search finds image title word", Picker.total, 1)

; --------------------------------------------------------------- metadata whole-word/prefix
Picker.search.Value := "urn"
Picker._Refresh(true)
Check("urn matches only urn row", Picker.total, 1)
CheckTrue("urn row is E", _Contains(Picker.rows, rE.id))
CheckTrue("urn excludes G (Turnip is not prefix hit)", !_Contains(Picker.rows, rG.id))
Picker.search.Value := "turnip"
Picker._Refresh(true)
Check("turnip finds G", Picker.total, 1)

; --------------------------------------------------------------- empty query
Picker.search.Value := ""
Picker._Refresh(true)
Check("empty total every row", Picker.total, Cards.Counts().total)
CheckTrue("empty rows include IMG", _Contains(Picker.rows, rI.id))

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

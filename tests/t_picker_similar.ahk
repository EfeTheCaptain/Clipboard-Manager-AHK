#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_similar.ahk
; Headless wiring test picker search contract slice 17: default
; search whole-word AND, Any-word search checkbox gives OR semantics,
; and old trigram/typo mode (Picker.similar) gone.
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
rT := Product.IntakeText("kitap" Chr(0x131) "lar masada duruyor", "notepad.exe", "T title")

; ------------------------------------------------------------------ build it
Picker._Build()
Check("checkbox label", Picker.vagueCtl.Text, "Any-word search")
Check("default vague state", Picker.vague, false)
Check("default checkbox value", Picker.vagueCtl.Value, 0)
Check("picker kind starts all", Picker.kind, "all")
Check("Picker.similar gone", Picker.HasProp("similar"), false)
Check("Cards.SearchCountSimilar is gone", Cards.HasProp("SearchCountSimilar"), false)
Check("Cards.PageSimilar is gone", Cards.HasProp("PageSimilar"), false)

; --------------------------------------------------------------- default burn search
Picker.search.Value := "burn"
Picker._Refresh(true)
Check("burn total", Picker.total, 3)
CheckTrue("burn rows contain A", _Contains(Picker.rows, rA.id))
CheckTrue("burn rows contain B", _Contains(Picker.rows, rB.id))
CheckTrue("burn rows contain C", _Contains(Picker.rows, rC.id))
CheckTrue("burn rows exclude D (b u r n)", !_Contains(Picker.rows, rD.id))
CheckTrue("burn rows exclude E (-urn)", !_Contains(Picker.rows, rE.id))
CheckTrue("burn rows exclude F (burning)", !_Contains(Picker.rows, rF.id))
CheckTrue("burn rows exclude G (Turnip)", !_Contains(Picker.rows, rG.id))
Check("burn total matches direct count", Picker.total, Cards.SearchCount("burn", Picker.kind, Picker.sinceUs))

; --------------------------------------------------------------- whole-word multi-word
Picker.search.Value := "burn report"
Picker._Refresh(true)
Check("burn report default total", Picker.total, 1)
CheckTrue("burn report default has C (both words)", _Contains(Picker.rows, rC.id))
CheckTrue("burn report default excludes H (report only)", !_Contains(Picker.rows, rH.id))
CheckTrue("burn report default excludes A (burn only)", !_Contains(Picker.rows, rA.id))
CheckTrue("burn report default excludes B (burn only)", !_Contains(Picker.rows, rB.id))

; --------------------------------------------------------------- any-word on
Picker.vagueCtl.Value := 1
Picker._OnVagueChanged()
Picker._Refresh(true)
CheckTrue("any-word burn report includes all burn rows", _Contains(Picker.rows, rA.id) && _Contains(Picker.rows, rB.id) && _Contains(Picker.rows, rC.id))
CheckTrue("any-word burn report includes H (report only)", _Contains(Picker.rows, rH.id))
CheckTrue("any-word burn report still excludes D/E/F/G", !_Contains(Picker.rows, rD.id) && !_Contains(Picker.rows, rE.id) && !_Contains(Picker.rows, rF.id) && !_Contains(Picker.rows, rG.id))
Check("any-word total matches direct count", Picker.total, Cards.SearchCountVague("burn report", Picker.kind, Picker.sinceUs))
CheckTrue("any-word ranking puts two-word row first", Picker.rows.Length ? Picker.rows[1] = rC.id : false)

; --------------------------------------------------------------- back default
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Picker._Refresh(true)
Check("unchecking vague restores whole-word default", Picker.vague, false)
Check("whole-word default total burn report", Picker.total, Cards.SearchCount("burn report", Picker.kind, Picker.sinceUs))

; --------------------------------------------------------------- punctuation token
Picker.search.Value := "burn*"
Picker._Refresh(true)
Check("punctuation around token ignored", Picker.total, 3)
CheckTrue("trailing-star token matches whole-word burn rows", _Contains(Picker.rows, rA.id) && _Contains(Picker.rows, rB.id) && _Contains(Picker.rows, rC.id))

; --------------------------------------------------------------- image metadata
Picker.kind := "image"
Picker.search.Value := "mspaint"
Picker._Refresh(true)
Check("image metadata total 1", Picker.total, 1)
CheckTrue("image metadata first row IMG", Picker.rows.Length ? Picker.rows[1] = rI.id : false)
Picker.kind := "all"
Picker.search.Value := "paint"
Picker._Refresh(true)
Check("All tab metadata search finds image title word", Picker.total, 1)

; --------------------------------------------------------------- whole-word metadata
Picker.search.Value := "urn"
Picker._Refresh(true)
Check("urn matches only whole-word urn row", Picker.total, 1)
CheckTrue("urn row is E", _Contains(Picker.rows, rE.id))
CheckTrue("urn excludes G (Turnip is not substring hit)", !_Contains(Picker.rows, rG.id))
Picker.search.Value := "turnip"
Picker._Refresh(true)
Check("turnip finds G", Picker.total, 1)

; --------------------------------------------------------------- Turkish whole-word
Picker.search.Value := "kitap" Chr(0x131) "lar"
Picker._Refresh(true)
CheckTrue("Turkish whole-word row contains T", _Contains(Picker.rows, rT.id))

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

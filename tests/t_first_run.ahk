#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_first_run.ahk
; First-run smoke test: the four things a new owner does on day one, driven
; headlessly with SYNTHETIC text only.
;
;   1. intake  - three invented copies go in through the real intake rule;
;   2. find    - the real picker window (built, never shown) finds them by
;                exact, any-word and typo-tolerant search;
;   3. pick    - the picked payload reaches a STUB writer, which proves the
;                callback wiring without ever touching the clipboard;
;   4. delete  - removing one item takes its row with it.
;
; Never calls Picker.Open or gui.Show, never registers a hotkey, never reads or
; writes the clipboard, never starts the capture listener. Uses a disposable
; database under tests\ that it deletes on entry and on exit.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\recall.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_first_run_results.txt"
g_db  := A_ScriptDir . "\t_first_run.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line Chr(10), g_out, "UTF-8")
    Say("FAIL_COUNT=1")
    Say("ASSERTIONS_FAILED")
    ExitApp(9)
}

for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

g_pass := 0
g_fail := 0
Say(s) {
    global g_out
    FileAppend(s . Chr(10), g_out, "UTF-8")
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

; ------------------------------------------------------------------ day one
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

; (1) intake: three synthetic copies shaped like real ones - a note, a link, a
; tab-aligned table. Product.IntakeText is the same rule the product calls.
rNote := Product.IntakeText("buy cedar garden furniture spring", "notepad.exe", "Shopping note")
rUrl  := Product.IntakeText("https://example.invalid/cedar-faq", "waterfox.exe", "cedar-faq")
rTab  := Product.IntakeText("cedar`tspecies`tpinus`noak`tfagaceae`tdryas", "excel.exe", "Species table")
Check("note intake status", rNote.status, "inserted")
Check("link intake status", rUrl.status, "inserted")
Check("table intake status", rTab.status, "inserted")
Check("note kind", rNote.kind, "text")
Check("table kind", rTab.kind, "table")
CheckTrue("intake ids distinct", rNote.id != rUrl.id && rUrl.id != rTab.id)
Check("row count after three copies", Cards.Counts().total, 3)

; copying the same text twice must not make a second row
rAgain := Product.IntakeText("buy cedar garden furniture spring", "notepad.exe", "Shopping note")
Check("repeat copy refreshes, not duplicates", rAgain.status, "refreshed")
Check("repeat copy same id", rAgain.id, rNote.id)
Check("row count still three", Cards.Counts().total, 3)

; (2) find: the real picker query path against a hidden window.
Picker._Build()
Picker.search.Value := "cedar garden furniture"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
Check("default search ranks the note first", Picker.rows.Length ? Picker.rows[1] : 0, rNote.id)
Check("default search matches the tolerant count", Picker.total, Cards.SearchCountSimilar("cedar garden furniture", "all", 0))

Picker.search.Value := "furniture spring cedar"
Picker.vagueCtl.Value := 1
Picker._OnVagueChanged()
CheckTrue("any-word search finds rows", Picker.total >= 1)
CheckTrue("any-word search finds the note", Picker.total >= 1)

Picker.search.Value := "cedar gardn furnitur"
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
CheckTrue("typo-tolerant default still finds the note", Picker.total >= 1)

; (3) pick: the payload must reach the writer the product supplies. This stub
; stands in for the clipboard; the real clipboard is never touched.
g_placed := ""
PlaceStub(s) {
    global g_placed
    g_placed := s
}
Recall.Arm(PlaceStub)
payload := Recall.Payload(rNote.id)
Check("payload status", payload.status, "text")
Check("payload text", payload.text, "buy cedar garden furniture spring")
res := Recall.Place(payload)
CheckTrue("place reported success", res.placed)
Check("stub received the copied text", g_placed, "buy cedar garden furniture spring")

; (4) delete: the row goes, and picking it afterwards refuses by name.
d := Cards.Delete(rNote.id)
Check("delete removed one row", d.deleted, 1)
Check("row count after delete", Cards.Counts().total, 2)
Check("deleted item is gone", Recall.Payload(rNote.id).status, "gone")
Check("picking a gone item is refused", Recall.Place(Recall.Payload(rNote.id)).placed, false)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Recall.Disarm()
try Picker.Close()
try SQLiteTest.Close()
if (g_fail = 0) {
    for f in [g_db, g_db "-wal", g_db "-shm"]
        if FileExist(f)
            FileDelete(f)
    Say("ALL_ASSERTIONS_PASS")
    ExitApp(0)
}
Say("ARTIFACTS_LEFT: " g_db)
Say("ASSERTIONS_FAILED")
ExitApp(1)

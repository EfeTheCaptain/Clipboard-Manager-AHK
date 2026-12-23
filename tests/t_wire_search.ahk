#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_wire_search.ahk
; SPEC 15.5 / 15.6: the searchable depth (search_prefix_kb -> searchPrefixChars)
; and the big-text file routing, checked against DISPOSABLE databases created in
; this folder on every run. No clipboard, no vault, no real history file.
;
; Proves:
;   A) the 1 KB floor, a word inside the depth is indexed, a word past it is not
;   B) raising the depth extends the stored prefix (sync), lowering truncates it
;   C) an asFile row keeps no text, records its file, and ItemText reads it
;   D) Product.IntakeText routes big text to the save function, deletes the file
;      of a duplicate, falls back to the database when the save fails, and keeps
;      a below-threshold copy inline
;   E) Export inlines the file bytes, Import into a deeper database rebuilds the
;      search prefixes so the far words are found again
;
; Requires sqlite3.dll next to this script (same build as the repo root copy;
; it is a local, git-ignored file).
;
; Run:  AutoHotkey64.exe tests\t_wire_search.ahk
; Writes tests\t_wire_search_results.txt; exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\transfer.ahk

g_out     := A_ScriptDir . "\t_wire_search_results.txt"
g_db      := A_ScriptDir . "\t_wire_search.db"
g_db2     := A_ScriptDir . "\t_wire_search_db2.db"
g_exp     := A_ScriptDir . "\t_wire_search_exp.db"
g_bigFile := A_ScriptDir . "\t_wire_search_big.txt"
g_stub    := A_ScriptDir . "\t_wire_search_stub.txt"
g_stub2   := A_ScriptDir . "\t_wire_search_stub2.txt"
; Everything this script may delete. g_out is deliberately NOT in here: it is the
; log the final Say lines are written to.
g_artifacts := [g_db, g_db "-wal", g_db "-shm",
    g_db2, g_db2 "-wal", g_db2 "-shm",
    g_exp, g_exp "-wal", g_exp "-shm", g_exp ".part",
    g_bigFile, g_stub, g_stub2]

if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_out, g_artifacts
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    try SQLiteTest.Close()
    for f in g_artifacts
        try if FileExist(f)
            FileDelete(f)
    ExitApp(9)
}

for f in g_artifacts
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

; A long run of one character, so a token can be pushed past the search depth
; without the test carrying a 3 KB literal.
RepCh(ch, n) {
    s := ""
    Loop n
        s .= ch
    return s
}
; UTF-8 without a BOM, which is what modules/ read back with FileRead(..., "UTF-8").
WriteU8(path, text) {
    if FileExist(path)
        FileDelete(path)
    FileAppend(text, path, "UTF-8-RAW")
}
; The seam Product.IntakeText takes: the product passes the real text writer,
; the tests pass these stubs.
StubSave(t) {
    global g_stub
    WriteU8(g_stub, t)
    return {ok: true, ref: g_stub}
}
StubFail(t) {
    return {ok: false, ref: ""}
}
StubSave2(t) {
    global g_stub2
    WriteU8(g_stub2, t)
    return {ok: true, ref: g_stub2}
}
; Cards.Full does not select `prefix` (it is search plumbing, not card data), so
; the depth checks read the column directly.
Row(id) {
    rows := SQLiteTest.Query("SELECT prefix, text_content, path FROM items WHERE id = ?", id)
    return rows.Length ? rows[1] : 0
}

; ------------------------------------------------------------ A) the depth floor
SQLiteTest.ConfigureSearchPrefix(1)
Check("A1 1 KB is 1024 chars", SQLiteTest.searchPrefixChars, 1024)
SQLiteTest.ConfigureSearchPrefix(0)
Check("A2 0 clamps to the 1 KB floor, never 0", SQLiteTest.searchPrefixChars, 1024)

SQLiteTest.Init(g_db)
Cards.EnsureSchema()

big := "AlphaHeadToken " . RepCh("x", 3000) . " ZebraTailToken"
r := Cards.Add(big)
Check("A3 big card inserted", r.status, "inserted")
full := Cards.Full(r.id)
Check("A4 stored prefix is cut at 1 KB", StrLen(Row(r.id)["prefix"]), 1024)
Check("A5 stored text is the whole copy", full["text_content"], big)
Check("A6 a word inside the depth is found", Cards.SearchCount("AlphaHeadToken"), 1)
Check("A7 a word past the depth is not found", Cards.SearchCount("ZebraTailToken"), 0)

; ---------------------------------------- B) raising and lowering the depth
SQLiteTest.ConfigureSearchPrefix(100)
Check("B1 raising the depth extends the short prefix", SQLiteTest.SyncSearchPrefixes(), 1)
Check("B2 the far word is found at 100 KB", Cards.SearchCount("ZebraTailToken"), 1)
Check("B3 the whole copy fits the prefix now", StrLen(Row(r.id)["prefix"]), StrLen(big))
Check("B4 a second sync finds nothing to repair", SQLiteTest.SyncSearchPrefixes(), 0)
SQLiteTest.ConfigureSearchPrefix(1)
Check("B5 lowering the depth truncates the prefix", SQLiteTest.SyncSearchPrefixes(), 1)
Check("B6 the far word is lost again at 1 KB", Cards.SearchCount("ZebraTailToken"), 0)
Check("B7 the prefix is cut back to 1 KB", StrLen(Row(r.id)["prefix"]), 1024)

; ------------------------------------------------ C) file-backed big text
ftxt := "FileBigToken " . RepCh("y", 3000) . " FileTailToken"
WriteU8(g_bigFile, ftxt)
ra := Cards.Add(ftxt, "text", "", "", Map("asFile", true, "path", g_bigFile))
Check("C1 file-backed card inserted", ra.status, "inserted")
fa := Cards.Full(ra.id)
Check("C2 a file-backed row stores no text", fa["text_content"], "")
Check("C3 a file-backed row records its file", fa["path"], g_bigFile)
Check("C4 ItemText reads the file instead", Cards.ItemText(fa), ftxt)
Check("C5 a word inside the depth is found", Cards.SearchCount("FileBigToken"), 1)
Check("C6 a word past the depth is not found", Cards.SearchCount("FileTailToken"), 0)

; ---------------------------------- D) Product.IntakeText big-text routing
ptxt := "IntakeBigToken " . RepCh("w", 3000) . " IntakeTailToken"
pr := Product.IntakeText(ptxt, "", "", false, false, 1, StubSave)
Check("D1 big intake inserted", pr.status, "inserted")
prow := Cards.Full(pr.id)
Check("D2 big intake stores no text", prow["text_content"], "")
Check("D3 big intake points at the saved file", prow["path"], g_stub)
CheckTrue("D4 the saved file exists", FileExist(g_stub) != "")

pr2 := Product.IntakeText(ptxt, "", "", false, false, 1, StubSave)
Check("D5 an identical intake is the same card", pr2.id, pr.id)
CheckTrue("D6 the duplicate's freshly written file is removed", !FileExist(g_stub))
prow2 := Cards.Full(pr2.id)
Check("D5b duplicate file-backed intake counts once", prow2["copy_count"], 2)

; The export inlines a file-backed row, so its bytes have to be on disk again.
WriteU8(g_stub, ptxt)

ptxt2 := "IntakeFailToken " . RepCh("v", 3000) . " end"
pr3 := Product.IntakeText(ptxt2, "", "", false, false, 1, StubFail)
Check("D7 a failed save falls back to the database", pr3.status, "inserted")
prow3 := Cards.Full(pr3.id)
Check("D8 the fallback row keeps the whole text", prow3["text_content"], ptxt2)
Check("D9 the fallback row has no file", prow3["path"], "")

; An insert failure on the file-backed row must also drop the file and fall back.
SQLiteTest.Exec("CREATE TRIGGER t_wire_block_file BEFORE INSERT ON items WHEN NEW.path != '' BEGIN SELECT RAISE(ABORT, 't_wire block'); END")
ptxt3 := "IntakeBlockToken " . RepCh("u", 3000) . " end"
pr4 := Product.IntakeText(ptxt3, "", "", false, false, 1, StubSave2)
SQLiteTest.Exec("DROP TRIGGER IF EXISTS t_wire_block_file")
Check("D13 a failed file-backed insert falls back to the database", pr4.status, "inserted")
prow4 := Cards.Full(pr4.id)
Check("D14 the fallback row keeps the whole text", prow4["text_content"], ptxt3)
Check("D15 the fallback row has no file", prow4["path"], "")
CheckTrue("D16 the orphaned file is removed", !FileExist(g_stub2))

small := Product.IntakeText("small intake text", "", "", false, false, 1, StubSave)
Check("D10 small intake inserted", small.status, "inserted")
srow := Cards.Full(small.id)
Check("D11 below the threshold the text stays inline", srow["text_content"], "small intake text")
Check("D12 below the threshold no file is kept", srow["path"], "")

; ------------------ E) export inlines the file, import rebuilds the search
res := Transfer.Export(SQLiteTest.db, g_exp)
Check("E1 export ok", res.ok, true)
Check("E2 export wrote every row", res.count, 6)
CheckTrue("E3 export left no .part", !FileExist(g_exp ".part"))

SQLiteTest.Close()
SQLiteTest.Init(g_db2)
Cards.EnsureSchema()
SQLiteTest.ConfigureSearchPrefix(100)
imp := Transfer.Import(SQLiteTest.db, g_exp)
Check("E4 import ok", imp.ok, true)
Check("E5 import brought every row", imp.imported, 6)
Check("E6 the far intake word is found at 100 KB", Cards.SearchCount("IntakeTailToken"), 1)

page := Cards.Page("IntakeBigToken", "", 0, 5)
CheckTrue("E7 the inlined intake row is findable", page.Length >= 1)
if (page.Length >= 1) {
    frow := Cards.Full(page[1]["id"])
    Check("E8 the imported row carries the whole text", frow["text_content"], ptxt)
    Check("E9 the imported row keeps no file path", frow["path"], "")
} else {
    Check("E8 the imported row carries the whole text", "no row found", ptxt)
    Check("E9 the imported row keeps no file path", "no row found", "")
}
Check("E10 the far file word is found at 100 KB", Cards.SearchCount("FileTailToken"), 1)

; -------------------------------------------------------------------- cleanup
SQLiteTest.Close()
for f in g_artifacts
    try if FileExist(f)
        FileDelete(f)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

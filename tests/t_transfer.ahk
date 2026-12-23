#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_transfer.ahk
; SPEC 14.4 history export/import smoke suite against disposable databases.
; Drives modules/transfer.ahk with Product/Cards writes into a temp history file.
; No real clipboard, no vault, no GUI.
;
; Run:  AutoHotkey64.exe tests\t_transfer.ahk
; Writes tests\t_transfer_results.txt; exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\transfer.ahk

g_out := A_ScriptDir . "\t_transfer_results.txt"
g_dir := A_ScriptDir
g_dbA  := g_dir . "\t_transfer_dbA.db"
g_dbB  := g_dir . "\t_transfer_dbB.db"
g_dbM  := g_dir . "\t_transfer_dbM.db"
g_dbE  := g_dir . "\t_transfer_dbE.db"
g_exp  := g_dir . "\t_transfer_exp.db"
g_expMem := g_dir . "\t_transfer_expMem.db"
g_bad  := g_dir . "\t_transfer_bad.db"
g_mismatch := g_dir . "\t_transfer_mismatch.db"
g_files := [g_dbA, g_dbB, g_dbM, g_dbE, g_exp, g_expMem, g_bad, g_mismatch,
    g_exp ".part", g_expMem ".part", g_bad ".part", g_mismatch ".part",
    g_dbA "-wal", g_dbA "-shm", g_dbB "-wal", g_dbB "-shm",
    g_dbM "-wal", g_dbM "-shm", g_dbE "-wal", g_dbE "-shm",
    g_exp "-wal", g_exp "-shm", g_expMem "-wal", g_expMem "-shm"]

if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_dir, g_out, g_files
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    try SQLiteTest.Close()
    for f in g_files
        try if FileExist(f)
            FileDelete(f)
    ExitApp(9)
}

for f in g_files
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
Q(s) {
    return "'" . StrReplace(s, "'", "''") . "'"
}
; Deterministic one-line-per-row dump: fixed column order, values as text.
Snapshot(sql) {
    rows := SQLiteTest.Query(sql)
    cols := ["id", "fingerprint", "text_content", "prefix", "format", "size",
        "timestamp", "path", "kind", "source_app", "source_title",
        "first_copied", "copy_count", "pinned", "html_blob", "image_path",
        "image_w", "image_h"]
    out := ""
    for _, r in rows {
        parts := []
        for _, c in cols
            parts.Push((r.Has(c) && !IsObject(r[c])) ? String(r[c]) : "BLOB")
        out .= (out = "" ? "" : "`n") . StrReplace(ArrayJoin(parts, "|"), "`n", " ")
    }
    return out
}
ArrayJoin(arr, sep) {
    s := ""
    for i, v in arr {
        if (i > 1)
            s .= sep
        s .= v
    }
    return s
}
RowCount() {
    rows := SQLiteTest.Query("SELECT COUNT(*) AS n FROM items")
    return rows.Length ? rows[1]["n"] : 0
}
Fingerprints() {
    rows := SQLiteTest.Query("SELECT fingerprint FROM items ORDER BY fingerprint")
    out := []
    for _, r in rows
        out.Push(String(r["fingerprint"]))
    return out
}
SameList(a, b) {
    if (a.Length != b.Length)
        return false
    for i in a
        if (i != b[A_Index])
            return false
    return true
}
Ids() {
    rows := SQLiteTest.Query("SELECT id FROM items ORDER BY id")
    out := []
    for _, r in rows
        out.Push(r["id"])
    return out
}
ExpOnly(was) {
    SQLiteTest.Exec("ATTACH DATABASE " . Q(g_exp) . " AS exp_src")
    rows := SQLiteTest.Query("SELECT fingerprint FROM exp_src.items ORDER BY fingerprint")
    out := []
    for _, r in rows {
        fp := String(r["fingerprint"])
        seen := false
        for _, old in was
            if (old = fp)
                seen := true
        if !seen
            out.Push(fp)
    }
    SQLiteTest.Exec("DETACH DATABASE exp_src")
    return out
}
NewFps(was) {
    rows := SQLiteTest.Query("SELECT fingerprint FROM items ORDER BY fingerprint")
    out := []
    for _, r in rows {
        fp := String(r["fingerprint"])
        seen := false
        for _, old in was
            if (old = fp)
                seen := true
        if !seen
            out.Push(fp)
    }
    return out
}

; ---------------------------------------------------------------- dbA
SQLiteTest.Init(g_dbA)
Cards.EnsureSchema()
Loop 5
    Product.IntakeText("transfer row " A_Index, "notepad.exe", "T " A_Index)

; ---------------------------------------------------------------- export
res := Transfer.Export(SQLiteTest.db, g_exp)
Check("export ok", res.ok, true)
Check("export count 5", res.count, 5)
CheckTrue("export file exists", FileExist(g_exp) != "")
CheckTrue("export left no .part", !FileExist(g_exp ".part"))

SQLiteTest.Exec("ATTACH DATABASE " . Q(g_exp) . " AS verify_src")
vfps := []
rows := SQLiteTest.Query("SELECT fingerprint FROM verify_src.items ORDER BY fingerprint")
for _, r in rows
    vfps.Push(String(r["fingerprint"]))
Check("export content row count 5", vfps.Length, 5)
Check("export content fingerprints match source", SameList(vfps, Fingerprints()), true)
SQLiteTest.Exec("DETACH DATABASE verify_src")

; overwrite
res := Transfer.Export(SQLiteTest.db, g_exp)
Check("export overwrite ok", res.ok, true)
Check("export overwrite count 5", res.count, 5)
CheckTrue("export overwrite replaced file", FileGetSize(g_exp) > 0)

; refusals
res := Transfer.Export(SQLiteTest.db, g_dir . "\t_transfer_missing_dir_xyz\out.db")
CheckTrue("export missing dir refuses", res.ok = false)
CheckTrue("export missing dir has reason", res.reason != "")
res := Transfer.Export(0, g_exp)
Check("export no handle ok false", res.ok, false)
Check("export no handle reason", res.reason, "No open history.")
res := Transfer.Export(SQLiteTest.db, g_dbA)
Check("export over live ok false", res.ok, false)
CheckTrue("export over live has reason", res.reason != "")
Check("export over live leaves history intact", RowCount(), 5)

; ---------------------------------------------------------------- dbB
SQLiteTest.Close()
SQLiteTest.Init(g_dbB)
Cards.EnsureSchema()
Product.IntakeText("transfer row 1", "notepad.exe", "T 1")
Product.IntakeText("target only row", "chrome.exe", "Target")
beforeFps := Fingerprints()
before := Snapshot("SELECT id, fingerprint, text_content, prefix, format, size,"
    . " timestamp, path, kind, source_app, source_title, first_copied, copy_count,"
    . " pinned, html_blob, image_path, image_w, image_h FROM items ORDER BY id")
Check("import target starts with 2 rows", RowCount(), 2)

res := Transfer.Import(SQLiteTest.db, g_exp)
Check("import ok", res.ok, true)
Check("import imported 4", res.imported, 4)
Check("import skipped 1", res.skipped, 1)
Check("import row count 6", RowCount(), 6)

after := Snapshot("SELECT id, fingerprint, text_content, prefix, format, size,"
    . " timestamp, path, kind, source_app, source_title, first_copied, copy_count,"
    . " pinned, html_blob, image_path, image_w, image_h FROM items ORDER BY id")
Check("import merge-only: no BEFORE row changed or removed", SameList(
    StrSplit(before, "`n"), StrSplit(SubStr(after, 1, StrLen(before)), "`n")), true)

; new rows are exactly the dbA-only rows (diff against the attached export)
newRows := NewFps(beforeFps)
Check("import new fingerprints count 4", newRows.Length, 4)
Check("import new rows are the dbA-only rows", SameList(newRows, ExpOnly(beforeFps)), true)

checkIds := Ids()
Check("import kept every old id", checkIds.Length, 6)
Check("import kept id 1 first", checkIds[1], 1)
Check("import kept id 2 second", checkIds[2], 2)

; ---------------------------------------------------------------- fts after merge
ftsCount := 0
try
    ftsCount := SQLiteTest.Query("SELECT COUNT(*) AS n FROM items_fts WHERE items_fts MATCH 'transfer'")[1]["n"]
CheckTrue("FTS matches transfer after import", ftsCount > 0)

; second import is a no-op
res := Transfer.Import(SQLiteTest.db, g_exp)
Check("reimport ok", res.ok, true)
Check("reimport imported 0", res.imported, 0)
Check("reimport skipped 5", res.skipped, 5)
Check("reimport row count still 6", RowCount(), 6)

; ---------------------------------------------------------------- empty export
SQLiteTest.Close()
SQLiteTest.Init(g_dbE)
Cards.EnsureSchema()
res := Transfer.Export(SQLiteTest.db, g_dir . "\t_transfer_expE.db")
Check("export empty ok", res.ok, true)
Check("export empty count 0", res.count, 0)
SQLiteTest.Close()
SQLiteTest.Init(g_dbB)
Check("dbB persists 6 rows", RowCount(), 6)
res := Transfer.Import(SQLiteTest.db, g_dir . "\t_transfer_expE.db")
Check("import empty ok", res.ok, true)
Check("import empty imported 0", res.imported, 0)
Check("import empty skipped 0", res.skipped, 0)
Check("import empty row count 6", RowCount(), 6)
Check("import empty left no dbE export artifacts", !FileExist(g_dbE ".part"), true)

; ---------------------------------------------------------------- bad inputs
missing := g_dir . "\t_transfer_does_not_exist.db"
res := Transfer.Import(SQLiteTest.db, missing)
Check("import missing file ok false", res.ok, false)
Check("import missing file reason", res.reason, "File not a compatible clipboard history export.")
FileAppend("not database at all", g_bad, "UTF-8")
res := Transfer.Import(SQLiteTest.db, g_bad)
Check("import text file ok false", res.ok, false)
Check("import text file reason", res.reason, "File not a compatible clipboard history export.")

SQLiteTest.Close()
SQLiteTest.Init(g_mismatch)
SQLiteTest.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, fingerprint TEXT)")
SQLiteTest.Exec("INSERT INTO items (fingerprint) VALUES ('x')")
SQLiteTest.Close()
SQLiteTest.Init(g_dbB)
snapshotsBeforeBad := Snapshot("SELECT id, fingerprint, text_content, copy_count FROM items ORDER BY id")
CheckTrue("import schema mismatch refuses existing file", Transfer.Import(SQLiteTest.db, g_mismatch).ok = false)
res := Transfer.Import(SQLiteTest.db, g_mismatch)
Check("import schema mismatch ok false", res.ok, false)
Check("import schema mismatch reason", res.reason, "File not a compatible clipboard history export.")
Check("import schema mismatch leaves rows intact", RowCount(), 6)
Check("import schema mismatch snapshot unchanged", Snapshot("SELECT id, fingerprint, text_content, copy_count FROM items ORDER BY id"), snapshotsBeforeBad)
SQLiteTest.Close()

; ---------------------------------------------------------------- vault shape
SQLiteTest.InitMemory()
Cards.EnsureSchema()
Product.IntakeText("mem row", "notepad.exe", "M")
res := Transfer.Export(SQLiteTest.db, g_expMem)
Check("export memory ok", res.ok, true)
Check("export memory count 1", res.count, 1)
CheckTrue("export memory file exists", FileExist(g_expMem) != "")
res := Transfer.Import(SQLiteTest.db, g_exp)
Check("import into memory ok", res.ok, true)
Check("import into memory imported 5", res.imported, 5)
Check("import into memory skipped 0", res.skipped, 0)
Check("import into memory row count 6", RowCount(), 6)
res := Transfer.Import(SQLiteTest.db, g_exp)
Check("import into memory reimport ok", res.ok, true)
Check("import into memory reimport imported 0", res.imported, 0)
Check("import into memory reimport skipped 5", res.skipped, 5)

; ---------------------------------------------------------------- result shapes
res := Transfer.Import(SQLiteTest.db, g_exp)
CheckTrue("import result has ok/imported/skipped/reason", IsObject(res) && res.HasProp("ok") && res.HasProp("imported") && res.HasProp("skipped") && res.HasProp("reason"))
res := Transfer.Export(SQLiteTest.db, g_expMem)
CheckTrue("export result has ok/count/reason", IsObject(res) && res.HasProp("ok") && res.HasProp("count") && res.HasProp("reason"))
CheckTrue("export memory overwrite ok", res.ok = true)

; ---------------------------------------------------------------- finish
SQLiteTest.Close()
for f in g_files
    if FileExist(f)
        FileDelete(f)
if FileExist(g_dir . "\t_transfer_expE.db")
    FileDelete(g_dir . "\t_transfer_expE.db")
if (g_fail = 0) {
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ALL_ASSERTIONS_PASS")
    ExitApp(0)
} else {
    Say("")
    Say("ARTIFACTS_LEFT: " g_dir)
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ASSERTIONS_FAILED")
    ExitApp(1)
}

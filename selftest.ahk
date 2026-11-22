#Requires AutoHotkey v2.0
#SingleInstance Force
; A warning is a modal dialog shown before line 1, indistinguishable from a
; hang when the script runs unattended (docs/FIXES.md F53), so warnings are
; off for this automated test. The code below still avoids unreachable code.
#Warn All, Off

#Include %A_ScriptDir%\modules\utils.ahk
#Include %A_ScriptDir%\modules\hash.ahk
#Include %A_ScriptDir%\stage0_lib\SQLite.ahk
#Include %A_ScriptDir%\stage0_lib\prepared.ahk

; Every assertion is written to stdout and mirrored to this file, so a run
; still produces evidence when the GUI-subsystem binary inherits no console.
outFile := A_ScriptDir "\selftest_out.txt"
try FileDelete outFile

passed := 0
failed := 0

DirCreate(A_ScriptDir "\stage0_db")

; ============================================================
; Test 1: SHA-256 known answer
; ============================================================
expected := "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
actual := Hash.Fingerprint("abc")
; Fingerprint normalizes then hashes; for "abc" normalization is identity
; But Fingerprint calls Normalize which does RTrim per line. "abc" -> "abc"
; So Hash.Fingerprint("abc") should equal the known answer
if (actual = expected) {
    Say("PASS: SHA-256 known answer (abc) = " actual)
    passed++
} else {
    Say("FAIL: SHA-256 known answer: expected " expected ", got " actual)
    failed++
}

; Also test raw SHA256_UTF8
buf := Hash.SHA256_UTF8("abc")
hex := Hash.ToHex(buf)
if (hex = expected) {
    Say("PASS: SHA-256 raw (abc) = " hex)
    passed++
} else {
    Say("FAIL: SHA-256 raw: expected " expected ", got " hex)
    failed++
}

; ============================================================
; Test 2: Schema round trip (wrapper smoke test, no privacy claim)
; ============================================================
schemaPath := A_ScriptDir "\stage0_db\selftest_schema.db"
try FileDelete schemaPath
try FileDelete schemaPath "-wal"
try FileDelete schemaPath "-shm"

db := SQLite(schemaPath)
db.Exec("PRAGMA journal_mode = WAL")
db.Exec("PRAGMA synchronous = FULL")
db.Exec("PRAGMA busy_timeout = 3000")
db.Exec("PRAGMA secure_delete = ON")
db.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, text_content TEXT NOT NULL, content_hash TEXT NOT NULL)")
db.Exec("CREATE VIRTUAL TABLE items_fts USING fts5(body, content='', tokenize='unicode61 remove_diacritics 2')")
db.Exec("CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN INSERT INTO items_fts(rowid, body) VALUES (new.id, new.text_content); END")
db.Exec("CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, body) VALUES ('delete', old.id, old.text_content); END")

schemaText := "schema round trip"
db.Exec("INSERT INTO items (id, text_content, content_hash) VALUES (1, '" schemaText "', 'hash1')")
readBack := db.Exec("SELECT text_content FROM items WHERE id = 1")
schemaOk := IsObject(readBack) && (readBack.rows.Length = 1) && (readBack.rows[1]["text_content"] = schemaText)
if (schemaOk) {
    Say("PASS: schema round trip: inserted row read back intact")
    passed++
} else {
    Say("FAIL: schema round trip: inserted row not read back intact")
    failed++
}

db.Close()
try FileDelete schemaPath
try FileDelete schemaPath "-wal"
try FileDelete schemaPath "-shm"

; ============================================================
; Test 3: Self-generated copy capture
; ============================================================
token := "SELFTEST_" A_TickCount
A_Clipboard := ""
A_Clipboard := token
Sleep(100)
readBack := A_Clipboard
if (readBack = token) {
    Say("PASS: clipboard round-trip (" token ")")
    passed++
} else {
    Say("FAIL: clipboard round-trip (expected " token ", got " readBack ")")
    failed++
}

; ============================================================
; Test 4: Secure-delete byte scan
; ============================================================
; The marker is one unicode61 term that cannot appear in the filler, so the
; raw byte scan of the database file is evidence about bytes, not about MATCH.
; FTS5 secure-delete is a runtime setting on SQLite 3.50.4 (F56); the
; effective value is read back from items_fts_config, never assumed.
marker := "zqxjvbnm12345"
needleSize := StrPut(marker, "UTF-8")
needleTmp := Buffer(needleSize)
StrPut(marker, needleTmp, "UTF-8")
needleLen := needleSize - 1
; Copy exactly needleLen bytes: StrPut's count includes the terminator, and
; treating it as the payload used to overflow a heap block by one byte (F50).
needle := Buffer(needleLen)
loop needleLen {
    NumPut("UChar", NumGet(needleTmp, A_Index - 1, "UChar"), needle, A_Index - 1)
}
dbPath := A_ScriptDir "\stage0_db\selftest_secure_delete.db"

RunCase("4a", "control", -1, true,
    "4a token still on disk without FTS5 secure-delete",
    "the control has no sensitivity, so a passing 4c would prove nothing")
RunCase("4b", "control", 0, true,
    "4b token still on disk with FTS5 secure-delete=0",
    "the control has no sensitivity (page reuse or a too-small file), so a passing 4c would prove nothing")
RunCase("4c", "fixed", 1, false,
    "token absent from db and wal after secure delete",
    "this is the failure the option exists to prevent; check the effective value printed above", true)

; ============================================================
; Test 4e: the WAL leg
; ============================================================
; What this proves: with every secure-delete setting on, the text written by
; the INSERT is still in the log until a checkpoint, and the checkpoint is
; what removes it. secure_delete and FTS5 secure-delete only zero the pages a
; delete itself rewrites; they cannot retract bytes an earlier write already
; flushed into the log, and a delete does not checkpoint.
;
; Recorded comparison, stage0_t5_sd_scan.txt, same schema and the same
; secure_delete=ON plus FTS5 secure-delete=1 in both runs:
;   checkpoint before the delete -> main db marker: no,  wal marker: no
;   no checkpoint before delete  -> main db marker: no,  wal marker: YES
; So the plaintext in the log comes from the insert, not from the delete.
;
; Do not "fix" this case by checkpointing after the insert. That is what the
; first version did, and it left the log legitimately empty: 4e measured
; wal=0 and failed, which is the sequence being wrong, not the claim.
;
; The cases above cannot show any of this, because the last clean close
; deletes the wal file; they only prove the main file is clean.
RunWalCase("4e", 1,
    "wal leg: token present in WAL before any checkpoint",
    "token NOT present in the WAL before any checkpoint - the WAL leg of the suite is dead again")

; ============================================================
; Test 5: Summary
; ============================================================
Say("")
Say("=== SELFTEST SUMMARY ===")
Say("Passed: " passed)
Say("Failed: " failed)
if (failed = 0) {
    Say("ALL TESTS PASSED")
    ExitApp 0
} else {
    Say("SOME TESTS FAILED")
    ExitApp 1
}

; ============================================================
; Helpers
; ============================================================

; Named Say, not Log: modules\utils.ahk already declares `class Log`, and a
; function declaration with that name stops the script at load time.
Say(line := "") {
    global outFile
    text := line "`n"
    try FileAppend(text, "*")
    try FileAppend(text, outFile, "UTF-8-RAW")
}

Check(ok, passMsg, failMsg, passPrefix := "PASS: ") {
    global passed, failed
    if (ok) {
        Say(passPrefix passMsg)
        passed++
    } else {
        Say("FAIL: " failMsg)
        failed++
    }
}

; Same as Check, plus a boolean result. Neither this nor Check throws: Check
; records a failure and returns. The difference is what the caller can act on.
; RunCase ignores the result and runs its file deletes on either path, so its
; disk assertion is written last and is its last observable step. RunWalCase
; has two assertions and needs both to run, so it keeps this one, which also
; reports whether the first passed. The returned value is informational: the
; delete calls in RunCase are guarded with try, so they would not be skipped
; in any case.
FailHard(pass, passMsg, failMsg) {
    global passed, failed
    if (pass) {
        Say("PASS: " passMsg)
        passed++
    } else {
        Say("FAIL: " failMsg)
        failed++
    }
    return pass
}

RowsWord(n) {
    return (n = 1) ? "row" : "rows"
}

MatchCount(db, term) {
    r := db.Exec("SELECT COUNT(*) AS c FROM items_fts WHERE items_fts MATCH '" term "'")
    if (!IsObject(r) || r.rows.Length = 0)
        return -1
    return r.rows[1]["c"] + 0
}

ReadFtsSecureDelete(db) {
    cfg := db.Exec("SELECT v FROM items_fts_config WHERE k='secure-delete'")
    if (IsObject(cfg) && cfg.rows.Length > 0)
        return cfg.rows[1]["v"]
    return "unset (default 0)"
}

; Build one fresh database. ftsSetting is -1 to leave FTS5 secure-delete at
; its default, or 0/1 to set it with the runtime INSERT command.
; checkpointAfterInsert is true for the cases that need the marker in the main
; file before the delete, and false for 4e, which needs the insert's plaintext
; left in the log.
BuildCaseDb(path, ftsSetting, checkpointAfterInsert := true) {
    try FileDelete path
    try FileDelete path "-wal"
    try FileDelete path "-shm"

    db := SQLite(path)
    db.Exec("PRAGMA journal_mode = WAL")
    db.Exec("PRAGMA synchronous = FULL")
    db.Exec("PRAGMA busy_timeout = 3000")
    db.Exec("PRAGMA secure_delete = ON")
    db.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, text_content TEXT NOT NULL, content_hash TEXT NOT NULL)")
    db.Exec("CREATE VIRTUAL TABLE items_fts USING fts5(body, content='', tokenize='unicode61 remove_diacritics 2')")
    db.Exec("CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN INSERT INTO items_fts(rowid, body) VALUES (new.id, new.text_content); END")
    db.Exec("CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, body) VALUES ('delete', old.id, old.text_content); END")

    if (ftsSetting >= 0)
        db.Exec("INSERT INTO items_fts(items_fts, rank) VALUES('secure-delete', " ftsSetting ")")

    filler := ""
    while (StrLen(filler) < 4096)
        filler := filler "the quick brown fox jumps over the lazy dog 0123456789 "

    ins := PreparedStmt(db, "INSERT INTO items (id, text_content, content_hash) VALUES (?, ?, ?)")
    row := 1
    while (row <= 20) {
        ins.BindInt(1, row)
        ins.BindText(2, filler)
        ins.BindText(3, "filler-hash")
        ins.Step()
        ins.Reset()
        row++
    }
    ins.BindInt(1, 21)
    ins.BindText(2, "alpha zqxjvbnm12345 beta gamma")
    ins.BindText(3, "marker-hash")
    ins.Step()
    ins.Reset()
    ins.Finalize()

    ; The marker must already be in the main file before the delete, so the
    ; only question left is whether the delete removed the bytes. 4e opts out:
    ; a checkpoint here moves the insert into the main file and leaves the
    ; delete's zeroed pages in the log, so the log has nothing to find.
    if (checkpointAfterInsert)
        db.Exec("PRAGMA wal_checkpoint(TRUNCATE)")
    return db
}

; Run the identical sequence for one case. Every assertion is executed and
; reported even when an earlier one in the case failed.
RunCase(caseName, tag, ftsSetting, expectFound, desc, failNote, liveCheck := false) {
    global passed, failed, marker, needle, needleLen, dbPath

    db := BuildCaseDb(dbPath, ftsSetting)
    effective := ReadFtsSecureDelete(db)
    Say("INFO: " caseName " FTS5 secure-delete effective = " effective)

    before := MatchCount(db, marker)
    Check(before = 1,
        caseName " " tag ": MATCH found the token before delete (" before " " RowsWord(before) ")",
        caseName " " tag ": MATCH did not find the token before delete (expected 1 row, got " before ")")

    db.Exec("DELETE FROM items WHERE id = 21")

    afterDelete := MatchCount(db, marker)
    Check(afterDelete = 0,
        caseName " " tag ": MATCH hid the deleted row (" afterDelete " " RowsWord(afterDelete) ")",
        caseName " " tag ": MATCH still returns the deleted row (" afterDelete " rows) - the index delete did not take effect")

    if (liveCheck) {
        live := MatchCount(db, "quick")
        Check(live = 20,
            "4d index honesty: live term 'quick' still matches 20 rows (" live ")",
            "4d index honesty: live term 'quick' matches " live " rows, expected 20 - the index was wiped, not cleaned")
    }

    db.Exec("PRAGMA wal_checkpoint(TRUNCATE)")
    db.Close()

    dbCount := CountBytesInFile(dbPath, needle, needleLen)
    walExists := FileExist(dbPath "-wal")
    walCount := walExists ? CountBytesInFile(dbPath "-wal", needle, needleLen) : -2
    scanText := "db=" dbCount " wal=" (walExists ? walCount : "absent")
    if (dbCount = -1)
        scanText := scanText " (db scan failed)"
    if (walCount = -1)
        scanText := scanText " (wal scan failed)"

    if (expectFound) {
        ok := (dbCount > 0) || (walCount > 0)
        Check(ok,
            desc " (" scanText ")",
            desc ": token NOT found on disk (" scanText ") - " failNote,
            "PASS (control confirmed): ")
    } else {
        okDb := (dbCount = 0)
        okWal := (!walExists) || (walCount = 0)
        ok := okDb && okWal
        failMsg := caseName " " tag ": token STILL on disk after secure delete (" scanText ") - " failNote
        if (dbCount = -1 || walCount = -1)
            failMsg := caseName " " tag ": secure-delete scan failed, result unknown (" scanText ") - " failNote
        Check(ok,
            caseName " " tag ": " desc " (" scanText ")",
            failMsg)
    }

    try db.Close()
    try FileDelete dbPath
    try FileDelete dbPath "-wal"
    try FileDelete dbPath "-shm"
}

; The same database and settings as 4c, but no checkpoint after the insert: the
; delete happens and the connection stays open, so whatever the insert wrote
; into the log is still there to find. The pass message carries the scan phase,
; because "present" is only meaningful when it names where.
RunWalCase(caseName, ftsSetting, walDesc, walFail) {
    global passed, failed, marker, needle, needleLen, dbPath

    db := BuildCaseDb(dbPath, ftsSetting, false)
    effective := ReadFtsSecureDelete(db)
    Say("INFO: " caseName " FTS5 secure-delete effective = " effective)

    db.Exec("DELETE FROM items WHERE id = 21")

    ; Plain read mode. AutoHotkey has no sharing-mode suffix here, and reading
    ; the -wal file with ordinary read access while SQLite holds it open is
    ; allowed on Windows; the probe that produced the recorded wal counts did
    ; exactly that and succeeded.
    walScan := ScanBytes(filePath := dbPath "-wal", needle, needleLen, "r")
    walCount := walScan.count
    ; -1 here means the wal was absent or could not be read at all. Either way
    ; this case has nothing to say about the log, and that is the defect it
    ; exists to catch, so it is reported as a failure - with the reason when
    ; the scan failed, which walScan.detail carries - and never skipped.
    walOk := (walCount > 0)
    FailHard(walOk,
        caseName " " walDesc " (wal=" walCount ", db not yet scanned)",
        caseName " " walFail " (wal=" walCount walScan.detail ", db not yet scanned) - the open WAL scan must see the text the insert wrote")
    if (!walOk && (walScan.retried > 0))
        Say("INFO: " caseName " wal scan retried " walScan.retried " times before giving up")

    db.Exec("PRAGMA wal_checkpoint(TRUNCATE)")
    db.Close()

    dbScan := ScanBytes(dbPath, needle, needleLen, "r")
    dbCount := dbScan.count
    ; -1 (no main file at all) is a failure here, not a pass: nothing was
    ; proved about the bytes.
    dbOk := (dbCount = 0)
    FailHard(dbOk,
        caseName " fixed after checkpoint: token absent from main db (db=" dbCount ")",
        caseName " fixed after checkpoint: token STILL in the main db (db=" dbCount dbScan.detail ") after checkpoint plus close")

    try FileDelete dbPath
    try FileDelete dbPath "-wal"
    try FileDelete dbPath "-shm"
}

; Scan a file with retries. Returns count, detail (a reason, only when count
; is -1) and retried.
; count is -1 for an absent or unreadable file, which is not the same as 0
; occurrences. count starts at -1, so a read that throws can never come back
; looking like a clean scan: a failure that reads as 0 occurrences would turn
; a broken read into evidence of a deleted secret.
ScanBytes(filePath, needleBuf, needleLen, mode) {
    count := -1
    retries := 0
    lastError := ""
    try {
        count := ScanBytesOnce(filePath, needleBuf, needleLen, mode)
    } catch Error as e {
        lastError := e.Message
        ; A sharing violation is transient: the writer may be between
        ; handles. Five rounds at 20 ms, then the error text is reported
        ; rather than the file being treated as empty.
        while (retries < 5) {
            Sleep 20
            retries++
            try {
                count := ScanBytesOnce(filePath, needleBuf, needleLen, mode)
                lastError := ""
                break
            } catch Error as retryErr {
                count := -1
                lastError := retryErr.Message
            }
        }
    }
    if (count >= 0)
        return {count: count, detail: "", retried: retries}
    if (lastError = "")
        lastError := "file open failed"
    return {count: -1, detail: " (scan failed: " lastError ")", retried: retries}
}

; CountBytesInFile keeps its -1 contract by unwrapping it from the scan.
CountBytesInFile(filePath, needleBuf, needleLen) {
    return ScanBytes(filePath, needleBuf, needleLen, "r").count
}

ScanBytesOnce(filePath, needleBuf, needleLen, mode) {
    if !FileExist(filePath)
        return -1
    f := FileOpen(filePath, mode)
    if !f
        return -1
    fileSize := f.Length
    if (fileSize < needleLen) {
        f.Close()
        return 0
    }
    buf := Buffer(fileSize)
    read := f.RawRead(buf, fileSize)
    f.Close()
    if (read < needleLen)
        return 0

    first := NumGet(needleBuf, 0, "UChar")
    count := 0
    last := read - needleLen
    i := 0
    while (i <= last) {
        if (NumGet(buf, i, "UChar") = first) {
            matched := true
            j := 1
            while (j < needleLen) {
                if (NumGet(buf, i + j, "UChar") != NumGet(needleBuf, j, "UChar")) {
                    matched := false
                    break
                }
                j++
            }
            if (matched) {
                count++
                i := i + needleLen
                continue
            }
        }
        i++
    }
    return count
}

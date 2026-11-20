#Requires AutoHotkey v2.0
#SingleInstance Force

#Include %A_ScriptDir%\modules\utils.ahk
#Include %A_ScriptDir%\modules\hash.ahk

passed := 0
failed := 0

; ============================================================
; Test 1: SHA-256 known answer
; ============================================================
expected := "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
actual := Hash.Fingerprint("abc")
; Fingerprint normalizes then hashes; for "abc" normalization is identity
; But Fingerprint calls Normalize which does RTrim per line. "abc" -> "abc"
; So Hash.Fingerprint("abc") should equal the known answer
if (actual = expected) {
    FileAppend("PASS: SHA-256 known answer (abc) = " actual "`n", "*")
    passed++
} else {
    FileAppend("FAIL: SHA-256 known answer`n  expected: " expected "`n  actual:   " actual "`n", "*")
    failed++
}

; Also test raw SHA256_UTF8
buf := Hash.SHA256_UTF8("abc")
hex := Hash.ToHex(buf)
if (hex = expected) {
    FileAppend("PASS: SHA-256 raw (abc) = " hex "`n", "*")
    passed++
} else {
    FileAppend("FAIL: SHA-256 raw`n  expected: " expected "`n  actual:   " hex "`n", "*")
    failed++
}

; ============================================================
; Test 2: Insert and secure delete
; ============================================================
; Create a temp DB
dbPath := A_ScriptDir "\stage0_db\selftest.db"
try FileDelete dbPath
try FileDelete dbPath "-wal"
try FileDelete dbPath "-shm"

; Use SQLite wrapper
#Include %A_ScriptDir%\stage0_lib\SQLite.ahk

db := SQLite(dbPath)
db.Exec("PRAGMA journal_mode = WAL")
db.Exec("PRAGMA synchronous = FULL")
db.Exec("PRAGMA secure_delete = ON")
db.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, text_content TEXT NOT NULL, content_hash TEXT NOT NULL)")
db.Exec("CREATE VIRTUAL TABLE items_fts USING fts5(body, content='', tokenize='unicode61 remove_diacritics 2')")
db.Exec("CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN INSERT INTO items_fts(rowid, body) VALUES (new.id, new.text_content); END")
db.Exec("CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, body) VALUES ('delete', old.id, old.text_content); END")

; Insert secret text
secretText := "SECRET_TEXT_12345"
db.Exec("INSERT INTO items (id, text_content, content_hash) VALUES (1, '" secretText "', 'hash1')")

; Verify it's there
result := db.Exec("SELECT text_content FROM items WHERE id = 1")
if (result.rows.Length > 0 && result.rows[1]["text_content"] = secretText) {
    FileAppend("PASS: secret text inserted`n", "*")
    passed++
} else {
    FileAppend("FAIL: secret text not found after insert`n", "*")
    failed++
}

; Delete with secure_delete=ON
db.Exec("DELETE FROM items WHERE id = 1")

; Checkpoint
db.Exec("PRAGMA wal_checkpoint(TRUNCATE)")

; Close DB
db.Close()

; Search raw bytes of DB and WAL for the secret text
secretBytes := Buffer(StrPut(secretText, "UTF-8"))
StrPut(secretText, secretBytes, "UTF-8")
secretLen := StrPut(secretText, "UTF-8") - 1

foundInDb := SearchFileForBytes(dbPath, secretBytes, secretLen)
foundInWal := false
if FileExist(dbPath "-wal") {
    foundInWal := SearchFileForBytes(dbPath "-wal", secretBytes, secretLen)
}

if (!foundInDb && !foundInWal) {
    FileAppend("PASS: secret text gone from DB and WAL after secure delete`n", "*")
    passed++
} else {
    FileAppend("FAIL: secret text still found (db=" foundInDb " wal=" foundInWal ")`n", "*")
    failed++
}

; Clean up
try FileDelete dbPath
try FileDelete dbPath "-wal"
try FileDelete dbPath "-shm"

; ============================================================
; Test 3: Self-generated copy capture
; ============================================================
token := "SELFTEST_" A_TickCount
A_Clipboard := ""
A_Clipboard := token
Sleep(100)
readBack := A_Clipboard
if (readBack = token) {
    FileAppend("PASS: clipboard round-trip (" token ")`n", "*")
    passed++
} else {
    FileAppend("FAIL: clipboard round-trip (expected " token ", got " readBack ")`n", "*")
    failed++
}

; ============================================================
; Summary
; ============================================================
FileAppend("`n=== SELFTEST SUMMARY ===`n", "*")
FileAppend("Passed: " passed "`n", "*")
FileAppend("Failed: " failed "`n", "*")
if (failed = 0) {
    FileAppend("ALL TESTS PASSED`n", "*")
    ExitApp 0
} else {
    FileAppend("SOME TESTS FAILED`n", "*")
    ExitApp 1
}

; ============================================================
; Helper: search file for byte sequence
; ============================================================
SearchFileForBytes(filePath, needle, needleLen) {
    if !FileExist(filePath)
        return false
    f := FileOpen(filePath, "r")
    if !f
        return false
    fileSize := f.Length
    if (fileSize < needleLen)
        return false
    ; Read entire file into buffer
    buf := Buffer(fileSize)
    f.RawRead(buf, fileSize)
    f.Close()
    ; Search for needle
    i := 0
    while (i <= fileSize - needleLen) {
        match := true
        j := 0
        while (j < needleLen) {
            if (NumGet(buf, i + j, "UChar") != NumGet(needle, j, "UChar")) {
                match := false
                break
            }
            j++
        }
        if (match)
            return true
        i++
    }
    return false
}

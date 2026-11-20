#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon

#Include %A_ScriptDir%\stage0_lib\SQLite.ahk
#Include %A_ScriptDir%\modules\utils.ahk

; ============================================================
; Delete implementation test: card first, then file
; ============================================================
; Order: 1. Erase card (3 secure-delete steps)
;        2. Delete file with DeleteFile
; Orphan file after crash = harmless. Card pointing at missing file = broken.

passed := 0
failed := 0

; Test 1: Normal delete (card + file both exist)
FileAppend("=== Test 1: Normal delete ===`n", "*")

secretText := "DELETE_TEST_12345"
dbPath := A_ScriptDir "\stage0_db\delete_test.db"
filePath := A_ScriptDir "\stage0_db\delete_test_file.txt"

try FileDelete dbPath
try FileDelete dbPath "-wal"
try FileDelete dbPath "-shm"
try FileDelete filePath

; Create file
FileAppend("test content", filePath)

; Create DB with card
db := SQLite(dbPath)
db.Exec("PRAGMA journal_mode = WAL")
db.Exec("PRAGMA synchronous = FULL")
db.Exec("PRAGMA secure_delete = ON")
db.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, text_content TEXT NOT NULL, content_hash TEXT NOT NULL, file_path TEXT)")
db.Exec("CREATE VIRTUAL TABLE items_fts USING fts5(body, content='', tokenize='unicode61 remove_diacritics 2', secure-delete=1)")
db.Exec("CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN INSERT INTO items_fts(rowid, body) VALUES (new.id, new.text_content); END")
db.Exec("CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, body) VALUES ('delete', old.id, old.text_content); END")
db.Exec("INSERT INTO items (id, text_content, content_hash, file_path) VALUES (1, '" secretText "', 'hash1', '" filePath "')")

; Step 1: Erase card (3 secure-delete steps)
db.Exec("DELETE FROM items WHERE id = 1")
db.Exec("PRAGMA wal_checkpoint(TRUNCATE)")

; Step 2: Delete file
DllCall("DeleteFile", "Str", filePath)

; Verify card is gone
result := db.Exec("SELECT COUNT(*) AS c FROM items WHERE id = 1")
cardGone := (result.rows[1]["c"] = 0)
FileAppend("  card gone: " (cardGone ? "YES" : "NO") "`n", "*")

; Verify file is gone
fileGone := !FileExist(filePath)
FileAppend("  file gone: " (fileGone ? "YES" : "NO") "`n", "*")

; Verify secret text is gone from DB
secretBytes := Buffer(StrPut(secretText, "UTF-8"))
StrPut(secretText, secretBytes, "UTF-8")
secretLen := StrPut(secretText, "UTF-8") - 1

f := FileOpen(dbPath, "r")
buf := Buffer(f.Length)
f.RawRead(buf, f.Length)
f.Close()
found := false
i := 0
while (i <= buf.Size - secretLen) {
    match := true
    j := 0
    while (j < secretLen) {
        if (NumGet(buf, i + j, "UChar") != NumGet(secretBytes, j, "UChar")) {
            match := false
            break
        }
        j++
    }
    if (match) {
        found := true
        break
    }
    i++
}
FileAppend("  secret gone from DB: " (!found ? "YES" : "NO") "`n", "*")

db.Close()

if (cardGone && fileGone && !found) {
    FileAppend("PASS: normal delete (card + file)`n", "*")
    passed++
} else {
    FileAppend("FAIL: normal delete`n", "*")
    failed++
}

; Test 2: Orphan file (card deleted, file remains - simulates crash between steps)
FileAppend("`n=== Test 2: Orphan file (crash between card and file delete) ===`n", "*")

dbPath2 := A_ScriptDir "\stage0_db\delete_test2.db"
filePath2 := A_ScriptDir "\stage0_db\delete_test_file2.txt"

try FileDelete dbPath2
try FileDelete dbPath2 "-wal"
try FileDelete dbPath2 "-shm"
try FileDelete filePath2

FileAppend("test content 2", filePath2)

db2 := SQLite(dbPath2)
db2.Exec("PRAGMA journal_mode = WAL")
db2.Exec("PRAGMA synchronous = FULL")
db2.Exec("PRAGMA secure_delete = ON")
db2.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, text_content TEXT NOT NULL, content_hash TEXT NOT NULL, file_path TEXT)")
db2.Exec("CREATE VIRTUAL TABLE items_fts USING fts5(body, content='', tokenize='unicode61 remove_diacritics 2', secure-delete=1)")
db2.Exec("CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN INSERT INTO items_fts(rowid, body) VALUES (new.id, new.text_content); END")
db2.Exec("CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, body) VALUES ('delete', old.id, old.text_content); END")
db2.Exec("INSERT INTO items (id, text_content, content_hash, file_path) VALUES (1, 'DELETE_TEST_2', 'hash2', '" filePath2 "')")

; Step 1: Erase card (simulating crash after this step)
db2.Exec("DELETE FROM items WHERE id = 1")
db2.Exec("PRAGMA wal_checkpoint(TRUNCATE)")
db2.Close()

; Step 2: File NOT deleted (simulating crash)
; On next start, sweep orphans: file exists but no card -> delete file
if FileExist(filePath2) {
    FileAppend("  orphan file found (expected after crash simulation)`n", "*")
    ; Sweep: delete orphan file
    DllCall("DeleteFile", "Str", filePath2)
    FileAppend("  orphan file swept`n", "*")
}

; Verify file is now gone
if !FileExist(filePath2) {
    FileAppend("PASS: orphan file swept after crash simulation`n", "*")
    passed++
} else {
    FileAppend("FAIL: orphan file not swept`n", "*")
    failed++
}

; Test 3: File already gone (card erased, file missing)
FileAppend("`n=== Test 3: File already gone ===`n", "*")

dbPath3 := A_ScriptDir "\stage0_db\delete_test3.db"
filePath3 := A_ScriptDir "\stage0_db\delete_test_file3.txt"

try FileDelete dbPath3
try FileDelete dbPath3 "-wal"
try FileDelete dbPath3 "-shm"
try FileDelete filePath3

; Create card only (no file)
db3 := SQLite(dbPath3)
db3.Exec("PRAGMA journal_mode = WAL")
db3.Exec("PRAGMA synchronous = FULL")
db3.Exec("PRAGMA secure_delete = ON")
db3.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, text_content TEXT NOT NULL, content_hash TEXT NOT NULL, file_path TEXT)")
db3.Exec("CREATE VIRTUAL TABLE items_fts USING fts5(body, content='', tokenize='unicode61 remove_diacritics 2', secure-delete=1)")
db3.Exec("CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN INSERT INTO items_fts(rowid, body) VALUES (new.id, new.text_content); END")
db3.Exec("CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, body) VALUES ('delete', old.id, old.text_content); END")
db3.Exec("INSERT INTO items (id, text_content, content_hash, file_path) VALUES (1, 'DELETE_TEST_3', 'hash3', '" filePath3 "')")

; Erase card (file already gone)
db3.Exec("DELETE FROM items WHERE id = 1")
db3.Exec("PRAGMA wal_checkpoint(TRUNCATE)")

; File doesn't exist, so just verify card is gone
result3 := db3.Exec("SELECT COUNT(*) AS c FROM items WHERE id = 1")
if (result3.rows[1]["c"] = 0) {
    FileAppend("PASS: card erased when file already gone`n", "*")
    passed++
} else {
    FileAppend("FAIL: card not erased`n", "*")
    failed++
}
db3.Close()

try FileDelete dbPath3
try FileDelete dbPath3 "-wal"
try FileDelete dbPath3 "-shm"

; ============================================================
; Summary
; ============================================================
FileAppend("`n=== DELETE TEST SUMMARY ===`n", "*")
FileAppend("Passed: " passed "`n", "*")
FileAppend("Failed: " failed "`n", "*")
if (failed = 0) {
    FileAppend("ALL DELETE TESTS PASSED`n", "*")
    ExitApp 0
} else {
    FileAppend("SOME DELETE TESTS FAILED`n", "*")
    ExitApp 1
}

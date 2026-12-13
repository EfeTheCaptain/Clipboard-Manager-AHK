#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_store.ahk
; Synthetic PIN-protected live storage. No clipboard listener, no real history,
; no real PIN. Every file is under tests/ with a _store_ prefix and is removed.
;
; This tests the property that matters rather than the presence of crypto names:
; synthetic content must not appear in the sealed file or its sidecar payload,
; and the full-text index and payload bytes must survive a real close/reopen.

#Include %A_ScriptDir%\..\modules\store.ahk

Vault.iterations := 2000  ; keeps this suite quick; production default is 200000
SecureStore.debounceMs := 60000

g_out := A_ScriptDir . "\t_store_results.txt"
if FileExist(g_out)
    FileDelete(g_out)
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_store_results.txt", "UTF-8")
    ExitApp(9)
}
g_pass := 0, g_fail := 0
Say(s) {
    FileAppend(s "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if cond {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say("FAIL: " name)
    }
}
Throws(name, fn) {
    global g_pass, g_fail
    try fn()
    catch as e {
        g_pass++, Say("PASS: " name " (threw: " e.Message ")")
        return
    }
    g_fail++, Say("FAIL: " name " did not throw")
}

storePath := A_ScriptDir . "\_store_test.cvault"
otherPath := A_ScriptDir . "\_store_other.cvault"
CleanupStore(path) {
    if FileExist(path)
        FileDelete(path)
    for suffix in [".tmp", "-wal", "-shm", ".files"] {
        p := path suffix
        if (suffix = ".files") {
            if DirExist(p)
                DirDelete(p, true)
        } else if FileExist(p) {
            FileDelete(p)
        }
    }
}
CleanupStore(storePath)
CleanupStore(otherPath)

ReadBytes(path) {
    f := FileOpen(path, "r", "UTF-8-RAW")
    if !f
        throw Error("read failed " path)
    b := Buffer(f.Length, 0)
    try f.RawRead(b, b.Size)
    finally f.Close()
    return b
}

; Search bytes without converting the buffer to a string: InStr on a binary
; Buffer is invalid, and a string conversion stops at the first NUL.
ContainsAscii(buf, text) {
    n := StrPut(text, "UTF-8") - 1
    if (n = 0 || buf.Size < n)
        return false
    tmp := Buffer(n + 1, 0)
    StrPut(text, tmp, "UTF-8")
    first := NumGet(tmp, 0, "UChar")
    Loop buf.Size - n + 1 {
        i := A_Index - 1
        if (NumGet(buf, i, "UChar") != first)
            continue
        match := true
        Loop n - 1 {
            if (NumGet(buf, i + A_Index, "UChar") != NumGet(tmp, A_Index, "UChar")) {
                match := false
                break
            }
        }
        if match
            return true
    }
    return false
}

BytesEqual(a, b) {
    if (a.Size != b.Size)
        return false
    Loop a.Size
        if (NumGet(a, A_Index - 1, "UChar") != NumGet(b, A_Index - 1, "UChar"))
            return false
    return true
}

pin := "synthetic store pin 8421"
marker := "SYNTHETIC-HISTORY-MARKER-71c99d"
r := SecureStore.Open(storePath, pin, true)
CheckTrue("a new encrypted store opens", r.ok)
Check("creation is named", r.reason, "created")
CheckTrue("the store file exists", FileExist(storePath))
Check("the live database is in memory", SQLiteTest.dbPath, ":memory:")
Check("SQLite is not in WAL mode", SQLiteTest.Query("PRAGMA journal_mode")[1]["journal_mode"], "memory")
Check("temporary b-trees are kept in memory", SQLiteTest.Query("PRAGMA temp_store")[1]["temp_store"], 2)
CheckTrue("no plaintext database was created", !FileExist(storePath ".db"))
CheckTrue("no WAL was created", !FileExist(storePath "-wal"))
CheckTrue("no shared-memory file was created", !FileExist(storePath "-shm"))

added := Cards.Add(marker " alpha body", "text", "SyntheticEditor.exe", "Disposable test")
Check("a synthetic card is inserted", added.status, "inserted")
Check("FTS finds the synthetic card before saving", Cards.SearchCount("alpha", "all"), 1)
SecureStore.MarkDirty()
CheckTrue("saving a dirty store succeeds", SecureStore.Flush().ok)
raw := ReadBytes(storePath)
Check("the sealed file has a CVLT header", SubStr(StrGet(raw.Ptr, 4, "UTF-8"), 1, 4), "CVLT")
CheckTrue("the sealed file is not a SQLite file", !ContainsAscii(raw, "SQLite format 3"))
CheckTrue("the plaintext marker is absent from disk", !ContainsAscii(raw, marker))
CheckTrue("the plaintext body is absent from disk", !ContainsAscii(raw, "alpha body"))
CheckTrue("no save temporary file remains", !FileExist(storePath ".tmp"))

; Separately stored content: a small synthetic PNG-shaped byte sequence, not a
; real clipboard image. It includes NULs and a marker to exercise both needs.
payload := Buffer(320, 0)
sig := Buffer(8, 0)
for i, v in [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    NumPut("UChar", v, sig, i - 1)
DllCall("kernel32.dll\RtlMoveMemory", "Ptr", payload.Ptr, "Ptr", sig.Ptr, "UPtr", 8)
Loop payload.Size - 8
    NumPut("UChar", Mod(A_Index * 53, 256), payload, A_Index + 7)
blob := SecureStore.PutBlob(payload, payload.Size)
Check("a payload id is a SHA-256 hex fingerprint", StrLen(blob.id), 64)
blobPath := storePath ".files\" blob.id ".cbin"
CheckTrue("the sidecar payload exists", FileExist(blobPath))
CheckTrue("the sidecar is not a plaintext PNG", NumGet(ReadBytes(blobPath), 0, "UInt64") != 0x0A1A0A0D474E5089)
back := SecureStore.GetBlob(blob.id)
Check("the sidecar payload length survives", back.len, payload.Size)
same := true
Loop payload.Size
    if (NumGet(payload, A_Index - 1, "UChar") != NumGet(back.buf, A_Index - 1, "UChar")) {
        same := false
        break
    }
CheckTrue("every sidecar byte survives", same)
Throws("a traversal payload id is refused", (*) => SecureStore.GetBlob("..\history"))
Throws("a missing payload id is malformed, not a file read", (*) => SecureStore.GetBlob("not-a-fingerprint"))

; Grow the database after a save, then close. Close must flush the second card,
; otherwise the debounce would silently lose the most recent copy.
Cards.Add("second synthetic zebra row", "text", "SyntheticEditor.exe", "Disposable test")
SecureStore.MarkDirty()
SecureStore.Close(true)
CheckTrue("closing drops the session", !SecureStore.session)
Check("closing closes the in-memory database", SQLiteTest.db, 0)
CheckTrue("closing creates no WAL", !FileExist(storePath "-wal"))

r := SecureStore.Open(storePath, pin, false)
CheckTrue("the right PIN reopens the store", r.ok)
Check("all saved cards survive", Cards.Counts().total, 2)
Check("the original text survives", Cards.Full(added.id)["text_content"], marker " alpha body")
Check("FTS still finds the original after reload", Cards.SearchCount("alpha", "all"), 1)
Check("FTS still finds the card saved at close", Cards.SearchCount("zebra", "all"), 1)
Check("the search index was serialized with the database",
    SQLiteTest.Query("SELECT COUNT(*) AS c FROM items_fts WHERE items_fts MATCH 'alpha'")[1]["c"], 1)
back2 := SecureStore.GetBlob(blob.id)
Check("the sidecar still opens with the same PIN", back2.len, payload.Size)

; The UI lock keeps the derived key so capture can continue, but showing the
; history again must still require the PIN. VerifyPin derives a second key and
; authenticates the canary without replacing the live session.
Check("the right PIN passes re-verification", SecureStore.VerifyPin(pin), true)
Check("a wrong PIN fails re-verification", SecureStore.VerifyPin("wrong pin 000"), false)
Check("an empty PIN fails re-verification", SecureStore.VerifyPin(""), false)
CheckTrue("a failed re-verification leaves the store open", SecureStore.session != 0)
Check("a failed re-verification leaves history readable by capture",
    Cards.Counts().total, 2)
SecureStore.Close(false)

; Wrong PIN: GCM cannot distinguish this from an authenticated-record change,
; so the result says unlock_failed, not a confident forensic diagnosis.
r := SecureStore.Open(storePath, "definitely wrong", false)
CheckTrue("a wrong PIN is refused", !r.ok)
Check("a wrong PIN is an unlock failure", r.reason, "unlock_failed")
Check("a refused unlock leaves no session", SecureStore.session, 0)
Check("a refused unlock leaves no open database", SQLiteTest.db, 0)

; A different PIN on a newly created store produces different salt/ciphertext.
r := SecureStore.Open(otherPath, pin, true)
CheckTrue("a second synthetic store can be created", r.ok)
Cards.Add(marker, "text")
SecureStore.MarkDirty()
SecureStore.Close(true)
CheckTrue("equal content does not produce equal store files",
    !BytesEqual(ReadBytes(storePath), ReadBytes(otherPath)))

; Tamper with the last byte of the database record. Authentication must reject
; it; no partial or damaged database may be handed to the picker.
tamperPath := A_ScriptDir . "\_store_tamper.cvault"
CleanupStore(tamperPath)
FileCopy(storePath, tamperPath, true)
t := ReadBytes(tamperPath)
; Flip a ciphertext byte, not the unauthenticated record name at the end. The
; database record name occupies the final 4 + 9 bytes, so -20 is ciphertext.
NumPut("UChar", NumGet(t, t.Size - 20, "UChar") ^ 1, t, t.Size - 20)
f := FileOpen(tamperPath, "w", "UTF-8-RAW")
f.RawWrite(t, t.Size), f.Close()
r := SecureStore.Open(tamperPath, pin, false)
CheckTrue("a changed encrypted byte is refused", !r.ok)
Check("an authenticated-record change is an unlock failure", r.reason, "unlock_failed")
CleanupStore(tamperPath)

; Structural damage is distinguishable from wrong PIN/authentication failure.
badPath := A_ScriptDir . "\_store_bad.cvault"
CleanupStore(badPath)
FileAppend("not a clipboard store", badPath, "UTF-8")
r := SecureStore.Open(badPath, pin, false)
CheckTrue("bad magic is refused", !r.ok)
Check("bad magic is structural damage", r.reason, "damaged_store")
CleanupStore(badPath)

; A damaged sidecar must never be returned as if it were a picture.
r := SecureStore.Open(storePath, pin, false)
CheckTrue("the good store still opens after negative tests", r.ok)
b := ReadBytes(blobPath)
; The blob name is "blob:" + 64 hex characters with a four-byte length, so -100
; is safely inside ciphertext rather than in the trailing name.
NumPut("UChar", NumGet(b, b.Size - 100, "UChar") ^ 1, b, b.Size - 100)
f := FileOpen(blobPath, "w", "UTF-8-RAW")
f.RawWrite(b, b.Size), f.Close()
Throws("a changed sidecar byte is rejected", (*) => SecureStore.GetBlob(blob.id))
SecureStore.DeleteBlob(blob.id)
CheckTrue("deleting a payload removes only its own file", !FileExist(blobPath))
Check("a missing payload is reported as absent", SecureStore.GetBlob(blob.id), 0)
SecureStore.Close(false)

CleanupStore(storePath)
CleanupStore(otherPath)
Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_meaning_store.ahk
; Synthetic meaning-vector store tests. No clipboard listener, no real history,
; no real PIN. Every file is under tests/ with a _meaning_ prefix and is removed.
;
; Covers schema, model registration, snapshot queue, reconcile-free trigger
; queueing, TakePending/MarkAttempt, partial unique active-generation index,
; vector ownership triggers, content-change vs non-content invalidation,
; history safety, and durability/plaintext sealing.

#Include %A_ScriptDir%\..\modules\store.ahk
#Include %A_ScriptDir%\..\modules\meaning_store.ahk

Vault.iterations := 2000  ; keeps this suite quick; production default is 200000

g_out := A_ScriptDir . "\t_meaning_store_results.txt"
if FileExist(g_out) {
    FileDelete(g_out)
}
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.File . ":" e.Line "`n", g_out, "UTF-8")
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

storePath := A_ScriptDir . "\_meaning_test.cvault"
CleanupStore(path) {
    if FileExist(path) {
        FileDelete(path)
    }
    for suffix in [".tmp", "-wal", "-shm", ".files"] {
        p := path suffix
        if (suffix = ".files") {
            if DirExist(p) {
                DirDelete(p, true)
            }
        } else if FileExist(p) {
            FileDelete(p)
        }
    }
}
CleanupStore(storePath)

ReadBytes(path) {
    f := FileOpen(path, "r", "UTF-8-RAW")
    if !f {
        throw Error("read failed " path)
    }
    b := Buffer(f.Length, 0)
    try f.RawRead(b, b.Size)
    finally f.Close()
    return b
}

; Search bytes without converting the buffer to a string: InStr on a binary
; Buffer is invalid, and a string conversion stops at the first NUL.
ContainsAscii(buf, text) {
    n := StrPut(text, "UTF-8") - 1
    if (n = 0 || buf.Size < n) {
        return false
    }
    tmp := Buffer(n + 1, 0)
    StrPut(text, tmp, "UTF-8")
    first := NumGet(tmp, 0, "UChar")
    Loop buf.Size - n + 1 {
        i := A_Index - 1
        if (NumGet(buf, i, "UChar") != first) {
            continue
        }
        match := true
        Loop n - 1 {
            if (NumGet(buf, i + A_Index, "UChar") != NumGet(tmp, A_Index, "UChar")) {
                match := false
                break
            }
        }
        if match {
            return true
        }
    }
    return false
}

pin := "1234"
r := SecureStore.Open(storePath, pin, true)
CheckTrue("new sealed store opens", r.ok)
Check("creation is named", r.reason, "created")

; Synthetic identity only, never a real model path.
sha := ""
Loop 64
    sha .= "a"
tok := ""
Loop 64
    tok .= "b"
identity := Map("modelId", "bekko-static-embedding-v1"
    , "revision", "c18167b8f244c1bc6de21ce9b710bac8a29c4615"
    , "dims", 256
    , "quantFormat", "float32_le"
    , "modelSha256", sha
    , "tokenizerSha256", tok
    , "inputVersion", 1)

; 1. EnsureSchema fresh: true, >= 5 meaning objects (3 tables + 2 indexes).
r := MeaningStore.EnsureSchema()
CheckTrue("EnsureSchema returns true on fresh store", r)
; Count this module's own schema objects by their actual names. The first attempt
; used LIKE 'meaning%', which silently missed the index and trigger names because
; those start with ux_, idx_ and items_. Counting names keeps the assertion honest.
want := Map("meaning_models", 0, "meaning_items", 0, "meaning_vectors", 0,
    "ux_meaning_models_active", 0, "idx_meaning_items_status", 0,
    "items_ai_meaning", 0, "items_au_meaning", 0, "items_ad_meaning", 0)
rows := SQLiteTest.Query("SELECT name, type FROM sqlite_master")
found := 0
for _, row in rows {
    if want.Has(row["name"]) {
        want[row["name"]] := 1
        found++
    }
}
missing := ""
for nm, v in want {
    if !v {
        missing .= nm " "
    }
}
Say("INFO meaning_objects=" . found)
CheckTrue("all 8 meaning schema objects exist", missing = "")
if (missing != "") {
    Say("FAIL_DETAIL missing: " . missing)
}
CheckTrue("tables and indexes have expected types", SQLiteTest.Query("SELECT count(*) AS c FROM sqlite_master WHERE name = 'meaning_vectors' AND type = 'table'")[1]["c"] = 1)
CheckTrue("active-generation index is unique", SQLiteTest.Query("SELECT count(*) AS c FROM pragma_index_list('meaning_models') WHERE name = 'ux_meaning_models_active' AND `"unique`" = 1")[1]["c"] = 1)

; 2. Idempotent: second EnsureSchema true and meaning_models row count unchanged.
modelsBefore := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models")[1]["c"]
r := MeaningStore.EnsureSchema()
CheckTrue("EnsureSchema second call returns true", r)
modelsAfter := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models")[1]["c"]
Check("meaning_models count unchanged by second EnsureSchema", modelsAfter, modelsBefore)

; 3. 3 synthetic eligible items first, then register: snapshot queues them.
ids := []
Loop 3
    ids.Push(Cards.Add("synthetic text item " . A_Index, "text", "notepad.exe", "Untitled").id)
r := MeaningStore.RegisterModel(identity, A_TickCount + 600000)
CheckTrue("RegisterModel returns true", r)
rows := SQLiteTest.Query("SELECT status, snapshot_max_item_id FROM meaning_models WHERE model_id = ? AND revision = ?", identity["modelId"], identity["revision"])
Check("exactly one model row", rows.Length, 1)
Check("status is building", rows[1]["status"], "building")
mx := SQLiteTest.Query("SELECT MAX(id) AS m FROM items")[1]["m"]
Check("snapshot_max_item_id equals MAX(items.id)", rows[1]["snapshot_max_item_id"], mx)
cnt := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_items")[1]["c"]
Check("snapshot queues eligible items at registration", cnt, ids.Length)

; 4. Re-register same identity: true, still exactly 1 model row.
r := MeaningStore.RegisterModel(identity, A_TickCount + 600000)
CheckTrue("re-register same identity returns true", r)
cnt := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models")[1]["c"]
Check("still exactly one model row after re-register", cnt, 1)

; 5. Bad modelSha256 rejected with bad_identity.
bad := identity.Clone()
bad["modelSha256"] := "zz"
r := MeaningStore.RegisterModel(bad, A_TickCount + 600000)
Check("bad modelSha256 returns false", r, false)
Check("lastError is bad_identity", MeaningStore.lastError, "bad_identity")

; 6. dims mismatch rejected with dims_mismatch.
bad := identity.Clone()
bad["dims"] := 128
r := MeaningStore.RegisterModel(bad, A_TickCount + 600000)
Check("dims mismatch returns false", r, false)
Check("lastError is dims_mismatch", MeaningStore.lastError, "dims_mismatch")

; 7. One more item: items_ai_meaning trigger queues it (is_snapshot = 0), no Reconcile.
beforeCnt := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_items")[1]["c"]
id4 := Cards.Add("extra synthetic item", "text", "notepad.exe", "Untitled").id
rows := SQLiteTest.Query("SELECT is_snapshot FROM meaning_items WHERE item_id = ?", id4)
Check("trigger queues newly inserted item", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_items")[1]["c"], beforeCnt + 1)
CheckTrue("new item is not a snapshot row", rows.Length > 0 && rows[1]["is_snapshot"] = 0)

; 8. TakePending(2): length <= 2, strictly ascending ids, all pending.
taken := MeaningStore.TakePending(2)
Check("TakePending(2) returns exactly 2", taken.Length, 2)
asc := true
Loop taken.Length - 1 {
    if (taken[A_Index] >= taken[A_Index + 1]) {
        asc := false
    }
}
CheckTrue("taken ids strictly ascending", asc)
allPending := true
for _, id in taken {
    st := SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", id)[1]["status"]
    if (st != "pending") {
        allPending := false
    }
}
CheckTrue("all taken ids are pending", allPending)

; 9. MarkAttempt increments attempts by 1; after maxAttempts, id not returned.
idAttempt := taken[1]
attemptsBefore := SQLiteTest.Query("SELECT attempts AS a FROM meaning_items WHERE item_id = ?", idAttempt)[1]["a"]
r := MeaningStore.MarkAttempt(idAttempt)
CheckTrue("MarkAttempt returns true", r)
attemptsAfter := SQLiteTest.Query("SELECT attempts AS a FROM meaning_items WHERE item_id = ?", idAttempt)[1]["a"]
Check("attempts incremented by exactly 1", attemptsAfter, attemptsBefore + 1)
Loop MeaningStore.maxAttempts - 1
    MeaningStore.MarkAttempt(idAttempt)
attemptsNow := SQLiteTest.Query("SELECT attempts AS a FROM meaning_items WHERE item_id = ?", idAttempt)[1]["a"]
Check("attempts reaches maxAttempts", attemptsNow, MeaningStore.maxAttempts)
remaining := MeaningStore.TakePending(1000)
found := false
for _, id in remaining
    if (id = idAttempt) {
        found := true
    }
CheckTrue("id not returned by TakePending after maxAttempts", !found)

; 10. Partial unique active-generation index: at most one active generation.
Say("INFO sqlite=" . SQLiteTest.sqliteVersion)
enforced := false
SQLiteTest.Query("INSERT INTO meaning_models (model_id, revision, dims, quant_format, model_sha256, tokenizer_sha256, input_version, status) VALUES ('probe-gen','r',256,'float32_le',?, ?,1,'active')", sha, tok)
try {
    SQLiteTest.Query("INSERT INTO meaning_models (model_id, revision, dims, quant_format, model_sha256, tokenizer_sha256, input_version, status) VALUES ('probe-gen','r',256,'float32_le',?, ?,1,'active')", sha, tok)
} catch as e {
    enforced := true
}
Say("INFO partial_unique_index=" . (enforced ? "enforced" : "not_enforced"))
CheckTrue("at most one active generation", enforced)
; probe generation not part scenario; leaving it behind would
; change model-row count durability checks below assert on.
SQLiteTest.Query("DELETE FROM meaning_models WHERE model_id = 'probe-gen'")

; 11. Vector ownership: delete item removes meaning_items and meaning_vectors rows.
vecItem := ids[1]
MeaningStore._Run("INSERT INTO meaning_vectors (item_id, model_id, revision, input_version, chunk_index, input_hash, dims, quant_format, vector) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", vecItem, identity["modelId"], identity["revision"], 1, 0, "h", 256, "float32_le", Buffer(1024, 1))
; The vector has to be read back BEFORE the delete cascades it away, otherwise
; there is nothing left to measure and the byte round-trip proves nothing.
gotVec := MeaningStore._ReadBlob("SELECT vector FROM meaning_vectors WHERE item_id = ?", vecItem)
CheckTrue("vector came back as a Buffer", gotVec is Buffer)
Check("vector stored as Buffer of exact byte length", gotVec.Size, 1024)
Check("vector first byte survived the bind", NumGet(gotVec, 0, "UChar"), 1)
Check("vector last byte survived the bind", NumGet(gotVec, 1023, "UChar"), 1)
itemsBefore := SQLiteTest.Query("SELECT count(*) AS c FROM items")[1]["c"]
SQLiteTest.Query("DELETE FROM items WHERE id = ?", vecItem)
Check("meaning_items row gone after item delete", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_items WHERE item_id = ?", vecItem)[1]["c"], 0)
Check("meaning_vectors row gone after item delete", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ?", vecItem)[1]["c"], 0)
itemsAfter := SQLiteTest.Query("SELECT count(*) AS c FROM items")[1]["c"]
Check("items count dropped exactly 1", itemsAfter, itemsBefore - 1)

; 12. Content change invalidates vector and resets meaning_items to pending.
vic := ids[2]
SQLiteTest.Query("UPDATE meaning_items SET status = 'ready' WHERE item_id = ?", vic)
MeaningStore._Run("INSERT INTO meaning_vectors (item_id, model_id, revision, input_version, chunk_index, input_hash, dims, quant_format, vector) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", vic, identity["modelId"], identity["revision"], 1, 0, "h", 256, "float32_le", Buffer(1024, 1))
SQLiteTest.Query("UPDATE items SET text_content = ? WHERE id = ?", "changed body", vic)
Check("vector gone after content change", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ?", vic)[1]["c"], 0)
Check("status back to pending after content change", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", vic)[1]["status"], "pending")

; 13. Non-content update must not invalidate.
vnc := ids[3]
SQLiteTest.Query("UPDATE meaning_items SET status = 'ready' WHERE item_id = ?", vnc)
MeaningStore._Run("INSERT INTO meaning_vectors (item_id, model_id, revision, input_version, chunk_index, input_hash, dims, quant_format, vector) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)", vnc, identity["modelId"], identity["revision"], 1, 0, "h", 256, "float32_le", Buffer(1024, 1))
SQLiteTest.Query("UPDATE items SET copy_count = 5 WHERE id = ?", vnc)
Check("vector still exists after non-content update", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ?", vnc)[1]["c"], 1)
Check("status still ready after non-content update", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", vnc)[1]["status"], "ready")

; 13b. Staged commit core: a bounded chunk response, then EMBED_FINISH.
; A half-indexed item must never be promotable, and a promoted item must carry
; the independently streamed hash in canonical lower case.
sid := ids[2]
r := MeaningStore.CommitStaged(sid, 0, 128, "float32_le", Buffer(1024, 7), 1024)
Check("CommitStaged refuses wrong dims", r, false)
Check("CommitStaged wrong dims lastError", MeaningStore.lastError, "dims_mismatch")
r := MeaningStore.CommitStaged(sid, 0, 256, "int8_le", Buffer(1024, 7), 1024)
Check("CommitStaged refuses wrong quant format", r, false)
Check("CommitStaged wrong quant lastError", MeaningStore.lastError, "quant_mismatch")
r := MeaningStore.CommitStaged(sid, 0, 256, "float32_le", Buffer(1020, 7), 1020)
Check("CommitStaged refuses short vector", r, false)
Check("CommitStaged short vector lastError", MeaningStore.lastError, "vector_length_mismatch")
r := MeaningStore.CommitStaged(sid, 0, 256, "float32_le", Buffer(1024, 7), 1020)
Check("CommitStaged refuses length that disagrees with buffer", r, false)
r := MeaningStore.CommitStaged(sid, 0, 256, "float32_le", "not-a-buffer", 1024)
Check("CommitStaged refuses a non-Buffer vector", r, false)
Check("CommitStaged non-buffer lastError", MeaningStore.lastError, "bad_vector_buffer")
Check("rejected staging left no vector", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ?", sid)[1]["c"], 0)
CheckTrue("CommitStaged accepts a valid chunk", MeaningStore.CommitStaged(sid, 0, 256, "float32_le", Buffer(1024, 7), 1024))
Check("staged vector is stored", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ?", sid)[1]["c"], 1)
Check("staged item status is indexing", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", sid)[1]["status"], "indexing")
staged := MeaningStore._ReadBlob("SELECT vector FROM meaning_vectors WHERE item_id = ? AND chunk_index = 0", sid)
CheckTrue("staged vector survived as a Buffer", staged is Buffer)
Check("staged vector byte length is dims*4", staged.Size, 1024)
Check("staged vector byte content survived", NumGet(staged, 512, "UChar"), 7)
r := MeaningStore.CommitItem(sid, "zz", 1)
Check("CommitItem refuses a malformed hash", r, false)
Check("CommitItem bad hash lastError", MeaningStore.lastError, "bad_input_hash")
r := MeaningStore.CommitItem(sid, sha, 2)
Check("CommitItem refuses a chunk count that disagrees with stored rows", r, false)
Check("CommitItem count mismatch lastError", MeaningStore.lastError, "chunk_count_mismatch")
Check("refused CommitItem did not promote the item", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", sid)[1]["status"], "indexing")
CheckTrue("CommitItem accepts the real chunk count", MeaningStore.CommitItem(sid, StrUpper(sha), 1))
row := SQLiteTest.Query("SELECT status, input_hash, chunk_count, embedded_at FROM meaning_items WHERE item_id = ?", sid)[1]
Check("committed item is ready", row["status"], "ready")
Check("committed hash stored in lower case", row["input_hash"], sha)
Check("committed chunk count stored", row["chunk_count"], 1)
CheckTrue("committed timestamp is set", Integer(row["embedded_at"]) > 0)

; 13c. Failure and resume: an error row keeps no vectors, and discarding a
; partial stage returns the item to the pending queue.
rid := ids[3]
CheckTrue("staged second item for failure test", MeaningStore.CommitStaged(rid, 0, 256, "float32_le", Buffer(1024, 9), 1024))
CheckTrue("MarkItemError returns true", MeaningStore.MarkItemError(rid, "sidecar_timeout"))
Check("failed item status is error", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", rid)[1]["status"], "error")
Check("failed item records its reason", SQLiteTest.Query("SELECT error_code FROM meaning_items WHERE item_id = ?", rid)[1]["error_code"], "sidecar_timeout")
Check("failed item keeps no vectors", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ?", rid)[1]["c"], 0)
CheckTrue("MarkIndexing returns true", MeaningStore.MarkIndexing(rid))
Check("indexing status recorded", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", rid)[1]["status"], "indexing")
CheckTrue("staged third item for discard test", MeaningStore.CommitStaged(rid, 0, 256, "float32_le", Buffer(1024, 3), 1024))
CheckTrue("DiscardStaged returns true", MeaningStore.DiscardStaged(rid))
Check("discarded item keeps no vectors", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ?", rid)[1]["c"], 0)
Check("discarded item is pending again", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", rid)[1]["status"], "pending")
Check("discarded item chunk count cleared", SQLiteTest.Query("SELECT chunk_count FROM meaning_items WHERE item_id = ?", rid)[1]["chunk_count"], 0)
resumes := MeaningStore.TakePending(1000)
seesResumed := false
for _, id in resumes
    if (id = rid) {
        seesResumed := true
    }
CheckTrue("discarded item is offered for indexing again", seesResumed)
CheckTrue("discarded item is not ready", SQLiteTest.Query("SELECT status FROM meaning_items WHERE item_id = ?", rid)[1]["status"] != "ready")

; 13d. Bounded canonical streaming. The reader must deliver the exact SPEC A4
; document in small frames, split UTF-8 characters only at safe boundaries,
; and stream an item larger than 4 MiB without a whole-item buffer.
Utf8Exact(str) {
    n := StrPut(str, "UTF-8") - 1
    roomy := Buffer(n + 1, 0)
    if (n > 0)
        StrPut(str, roomy.Ptr, "UTF-8")
    exact := Buffer(n, 0)
    if (n > 0)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", exact.Ptr, "Ptr", roomy.Ptr, "UPtr", n)
    return exact
}
SameBytes(a, b) {
    if (a.Size != b.Size)
        return false
    Loop a.Size
        if (NumGet(a, A_Index - 1, "UChar") != NumGet(b, A_Index - 1, "UChar"))
            return false
    return true
}
FrameRoundTrips(f) {
    s := StrGet(f["bytes"].Ptr, f["bytes"].Size, "UTF-8")
    return SameBytes(Utf8Exact(s), f["bytes"])
}
StreamFrames(handle, maxBytes, &frames) {
    frames := []
    Loop {
        f := MeaningStore.ReadCanonical(handle, maxBytes)
        if (f = 0)
            return false
        frames.Push(f)
        if (f["eof"])
            return true
        if (frames.Length > 20000)
            return false
    }
}
ConcatFrames(frames, total) {
    out := Buffer(total, 0)
    off := 0
    for _, f in frames {
        n := f["bytes"].Size
        if (n > 0)
            DllCall("kernel32.dll\RtlMoveMemory", "Ptr", out.Ptr + off, "Ptr", f["bytes"].Ptr, "UPtr", n)
        off += n
    }
    return out
}

Check("OpenCanonical missing item returns 0", MeaningStore.OpenCanonical(999999999), 0)
cid := Cards.Add("café ☕ 漢字 😀 tail", "text", "notepad.exe", "Untitled — café").id
row := SQLiteTest.Query("SELECT text_content, IFNULL(source_app, '') AS sa, IFNULL(source_title, '') AS st FROM items WHERE id = ?", cid)[1]
h := MeaningStore.OpenCanonical(cid)
CheckTrue("OpenCanonical returns handle", IsObject(h) && h is Map)
frames := []
CheckTrue("small canonical frames stream to eof", StreamFrames(h, 13, &frames))
total := 0
bounded := true
roundTrips := true
eofOk := true
for i, f in frames {
    n := f["bytes"].Size
    total += n
    if (n > 13 || n = 0)
        bounded := false
    if (!FrameRoundTrips(f))
        roundTrips := false
    if (f["eof"] != (i = frames.Length))
        eofOk := false
}
CheckTrue("split UTF-8 needs several frames", frames.Length > 2)
CheckTrue("canonical frames stay within bound and are non-empty", bounded)
CheckTrue("every canonical frame ends on a UTF-8 boundary", roundTrips)
CheckTrue("eof appears only on the last frame", eofOk)
expected := Utf8Exact(row["text_content"] . "`nSource app: " . row["sa"] . "`nSource title: " . row["st"])
CheckTrue("split UTF-8 canonical bytes match SPEC A4 exactly", SameBytes(ConcatFrames(frames, total), expected))
MeaningStore.CloseCanonical(h)
badH := Map("closed", 1)
Check("ReadCanonical rejects a closed handle", MeaningStore.ReadCanonical(badH, 64), 0)
h2 := MeaningStore.OpenCanonical(cid)
Check("ReadCanonical rejects tiny frames", MeaningStore.ReadCanonical(h2, 4), 0)
MeaningStore.CloseCanonical(h2)

unit := ""
Loop 65536
    unit .= "x"
big := unit
Loop 6
    big .= big
big .= unit
bid := Cards.Add(big, "text", "big.exe", "Big").id
brow := SQLiteTest.Query("SELECT length(CAST(text_content AS BLOB)) AS tl, IFNULL(source_app, '') AS sa, IFNULL(source_title, '') AS st FROM items WHERE id = ?", bid)[1]
bmeta := "`nSource app: " . brow["sa"] . "`nSource title: " . brow["st"]
wantTotal := Integer(brow["tl"]) + StrPut(bmeta, "UTF-8") - 1
CheckTrue("synthetic item exceeds 4 MiB", Integer(brow["tl"]) > 4 * 1024 * 1024)
bh := MeaningStore.OpenCanonical(bid)
bframes := []
CheckTrue(">4 MiB item streams to eof", StreamFrames(bh, 65536, &bframes))
bsum := 0
bover := 0
for _, f in bframes {
    bsum += f["bytes"].Size
    if (f["bytes"].Size > 65536)
        bover++
}
CheckTrue(">4 MiB item needs many bounded frames", bframes.Length > 60)
CheckTrue(">4 MiB item delivers every canonical byte", bsum = wantTotal)
Check("no frame exceeds 64 KiB bound", bover, 0)
MeaningStore.CloseCanonical(bh)

; 14. History safety: deleting derived tables never touches items.
itemsBefore := SQLiteTest.Query("SELECT count(*) AS c FROM items")[1]["c"]
SQLiteTest.Query("DELETE FROM meaning_vectors")
SQLiteTest.Query("DELETE FROM meaning_items")
itemsAfter := SQLiteTest.Query("SELECT count(*) AS c FROM items")[1]["c"]
Check("deleting derived tables does not delete items", itemsAfter, itemsBefore)
; 15. Durability: Save, close, reopen; rows and counts survive; wrong PIN fails.
CheckTrue("save succeeds", SecureStore.Save().ok)
SecureStore.Close(false)
r := SecureStore.Open(storePath, pin, true)
CheckTrue("reopen with correct PIN returns ok", r.ok)
modelsBefore := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models")[1]["c"]
Check("meaning_models rows survived reopen", modelsBefore, 1)
MeaningStore.EnsureSchema()
modelsAfter := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models")[1]["c"]
Check("schema re-creation does not wipe rows", modelsAfter, modelsBefore)
SecureStore.Close(false)
rBad := SecureStore.Open(storePath, "9999", true)
Check("wrong PIN does not return ok", rBad.ok, false)

; 16. No plaintext leak in sealed file.
r := SecureStore.Open(storePath, pin, true)
CheckTrue("final reopen ok", r.ok)
CheckTrue("save succeeds", SecureStore.Save().ok)
raw := ReadBytes(storePath)
CheckTrue("synthetic modelId absent from sealed file", !ContainsAscii(raw, "bekko-static-embedding-v1"))
CheckTrue("meaning_vectors absent from sealed file", !ContainsAscii(raw, "meaning_vectors"))

SecureStore.Close(false)
CleanupStore(storePath)

Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
if (g_fail = 0) {
    Say("ALL_ASSERTIONS_PASS")
}

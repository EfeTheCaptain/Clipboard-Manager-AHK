#Requires AutoHotkey v2.0
; modules/meaning_store.ahk - sealed-store persistence meaning-search vectors.
;
; Every table lives in SQLite image SecureStore serialises and
; seals as one record, vectors inherit same AES-256-GCM history seal as
; clipboard rows and no plaintext index ever reaches disk.
;
; Ownership rule file exists enforce: derived vectors never outlive
; source row, and removing vectors can never remove history. tables are
; declared WITHOUT foreign keys because store does per-row encryption inside
; statement builder, so two delete paths explicit triggers below.
; item-delete trigger drops only derived rows. content-change trigger
; touches only base items.text_content column on purpose: kind, source_app
; and source_title added by another module's migration, and trigger body
; named column does not exist yet would make user's ordinary
; save fail. Changes columns caught by comparing stored input
; hashes at indexing time instead. Generation retirement never touches items.
;
; Vectors exact float32 little-endian blobs dims*4 bytes. int8 in
; pinned model file name weight quantisation, not output type.
;
; Pass 1 3: schema, model registration, snapshot fixing, reconcile, queue.
class MeaningStore {
static dims := 256
static inputVersion := 1
static quantFormat := "float32_le"
static kindsSql := "('text', 'link', 'code', 'table', 'web', 'list')"
static maxAttempts := 3
static lastError := ""
static Ok() {
MeaningStore.lastError := ""
return true
}
static Err(code) {
MeaningStore.lastError := code
return false
}
static Guard() {
if (!SecureStore.session || !SQLiteTest.db)
return false
return true
}
static NowMs() {
return SQLiteTest._WallClockUs() // 1000
}
static hexChars := "0123456789abcdef"
static _IsHex64(s) {
if (StrLen(s) != 64)
return false
Loop 64 {
c := StrLower(SubStr(s, A_Index, 1))
if (InStr(MeaningStore.hexChars, c) = 0)
return false
}
return true
}
static EnsureSchema() {
if (!MeaningStore.Guard())
return MeaningStore.Err("store_not_open")
SQLiteTest.Exec("CREATE TABLE IF NOT EXISTS meaning_models (model_id TEXT NOT NULL, revision TEXT NOT NULL, dims INTEGER NOT NULL, quant_format TEXT NOT NULL, model_sha256 TEXT NOT NULL, tokenizer_sha256 TEXT NOT NULL, input_version INTEGER NOT NULL, status TEXT NOT NULL, snapshot_max_item_id INTEGER NOT NULL DEFAULT 0, snapshot_started_at INTEGER NOT NULL DEFAULT 0, activation_deadline_at INTEGER NOT NULL DEFAULT 0, activated_at INTEGER, activation_error TEXT NOT NULL DEFAULT '', PRIMARY KEY (model_id, revision, input_version))")
SQLiteTest.Exec("CREATE UNIQUE INDEX IF NOT EXISTS ux_meaning_models_active ON meaning_models(model_id, input_version) WHERE status = 'active'")
SQLiteTest.Exec("CREATE TABLE IF NOT EXISTS meaning_items (item_id INTEGER NOT NULL, model_id TEXT NOT NULL, revision TEXT NOT NULL, input_version INTEGER NOT NULL, input_hash TEXT NOT NULL DEFAULT '', chunk_count INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', attempts INTEGER NOT NULL DEFAULT 0, error_code TEXT NOT NULL DEFAULT '', embedded_at INTEGER NOT NULL DEFAULT 0, is_snapshot INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (item_id, model_id, revision, input_version))")
SQLiteTest.Exec("CREATE TABLE IF NOT EXISTS meaning_vectors (item_id INTEGER NOT NULL, model_id TEXT NOT NULL, revision TEXT NOT NULL, input_version INTEGER NOT NULL, chunk_index INTEGER NOT NULL, input_hash TEXT NOT NULL DEFAULT '', dims INTEGER NOT NULL, quant_format TEXT NOT NULL, vector BLOB NOT NULL, PRIMARY KEY (item_id, model_id, revision, input_version, chunk_index))")
SQLiteTest.Exec("CREATE INDEX IF NOT EXISTS idx_meaning_items_status ON meaning_items(model_id, revision, input_version, status)")
SQLiteTest.Exec("CREATE TRIGGER IF NOT EXISTS items_ad_meaning AFTER DELETE ON items BEGIN DELETE FROM meaning_items WHERE item_id = old.id; DELETE FROM meaning_vectors WHERE item_id = old.id; END")
SQLiteTest.Exec("CREATE TRIGGER IF NOT EXISTS items_au_meaning AFTER UPDATE ON items WHEN IFNULL(old.text_content, '') != IFNULL(new.text_content, '') BEGIN DELETE FROM meaning_vectors WHERE item_id = new.id; UPDATE meaning_items SET status = 'pending', input_hash = '', chunk_count = 0, error_code = '' WHERE item_id = new.id; END")
SQLiteTest.Exec("CREATE TRIGGER IF NOT EXISTS items_ai_meaning AFTER INSERT ON items BEGIN INSERT OR IGNORE INTO meaning_items (item_id, model_id, revision, input_version, status, is_snapshot) SELECT new.id, m.model_id, m.revision, m.input_version, 'pending', CASE WHEN new.id <= m.snapshot_max_item_id THEN 1 ELSE 0 END FROM meaning_models m WHERE m.status IN ('building', 'active'); END")
SecureStore.MarkDirty()
return MeaningStore.Ok()
}
static _ActiveModel() {
rows := SQLiteTest.Query("SELECT model_id, revision, dims, quant_format, input_version, snapshot_max_item_id, activation_deadline_at FROM meaning_models WHERE status = 'active' LIMIT 1")
return (rows.Length > 0) ? rows[1] : 0
}
static _CurrentModel() {
act := MeaningStore._ActiveModel()
if (act != 0)
return act
rows := SQLiteTest.Query("SELECT model_id, revision, dims, quant_format, input_version, snapshot_max_item_id, activation_deadline_at FROM meaning_models WHERE status = 'building' ORDER BY snapshot_started_at DESC LIMIT 1")
return (rows.Length > 0) ? rows[1] : 0
}
static RegisterModel(identity, deadlineMs) {
if (!MeaningStore.Guard())
return MeaningStore.Err("store_not_open")
iv := Integer(identity["inputVersion"])
if (Integer(identity["dims"]) != MeaningStore.dims)
return MeaningStore.Err("dims_mismatch")
if (StrLen(identity["modelId"]) = 0 || StrLen(identity["revision"]) = 0)
return MeaningStore.Err("bad_identity")
if (!MeaningStore._IsHex64(StrLower(identity["modelSha256"])) || !MeaningStore._IsHex64(StrLower(identity["tokenizerSha256"])))
return MeaningStore.Err("bad_identity")
rows := SQLiteTest.Query("SELECT IFNULL(MAX(id), 0) AS m FROM items")
if (rows.Length = 0)
return MeaningStore.Err("query_failed")
mx := Integer(rows[1]["m"])
now := MeaningStore.NowMs()
SQLiteTest.Exec("BEGIN IMMEDIATE")
try {
dup := SQLiteTest.Query("SELECT status FROM meaning_models WHERE model_id = ? AND revision = ? AND input_version = ?", identity["modelId"], identity["revision"], iv)
if (dup.Length > 0) {
SQLiteTest.Exec("COMMIT")
st := dup[1]["status"]
if (st = "active" || st = "building")
return MeaningStore.Ok()
return MeaningStore.Err("model_" . st)
}
SQLiteTest.Query("INSERT INTO meaning_models (model_id, revision, dims, quant_format, model_sha256, tokenizer_sha256, input_version, status, snapshot_max_item_id, snapshot_started_at, activation_deadline_at) VALUES (?, ?, ?, ?, ?, ?, ?, 'building', ?, ?, ?)", identity["modelId"], identity["revision"], Integer(identity["dims"]), identity["quantFormat"], StrLower(identity["modelSha256"]), StrLower(identity["tokenizerSha256"]), iv, mx, now, Integer(deadlineMs))
SQLiteTest.Exec("INSERT OR IGNORE INTO meaning_items (item_id, model_id, revision, input_version, status, is_snapshot) SELECT i.id, m.model_id, m.revision, m.input_version, 'pending', 1 FROM meaning_models m JOIN items i ON i.id <= m.snapshot_max_item_id WHERE m.status = 'building' AND (i.kind IS NULL OR i.kind IN ('text', 'link', 'code', 'table', 'web', 'list'))")
SQLiteTest.Exec("COMMIT")
} catch as e {
try {
SQLiteTest.Exec("ROLLBACK")
}
return MeaningStore.Err("register_failed")
}
SecureStore.MarkDirty()
return MeaningStore.Ok()
}
static Reconcile(limit) {
if (!MeaningStore.Guard())
return -1
cur := MeaningStore._CurrentModel()
if (cur = 0)
return 0
lim := Integer(limit)
if (lim < 1)
lim := 1
SQLiteTest.Query("INSERT OR IGNORE INTO meaning_items (item_id, model_id, revision, input_version, status, is_snapshot) SELECT i.id, ?, ?, ?, 'pending', 0 FROM items i WHERE i.id > ? AND (i.kind IS NULL OR i.kind IN ('text', 'link', 'code', 'table', 'web', 'list')) LIMIT ?", cur["model_id"], cur["revision"], Integer(cur["input_version"]), Integer(cur["snapshot_max_item_id"]), lim)
rows := SQLiteTest.Query("SELECT COUNT(*) AS c FROM meaning_items WHERE model_id = ? AND revision = ? AND input_version = ? AND status = 'pending'", cur["model_id"], cur["revision"], Integer(cur["input_version"]))
if (rows.Length = 0)
return -1
return Integer(rows[1]["c"])
}
static TakePending(limit) {
out := []
if (!MeaningStore.Guard())
return out
cur := MeaningStore._CurrentModel()
if (cur = 0)
return out
lim := Integer(limit)
if (lim < 1)
lim := 1
rows := SQLiteTest.Query("SELECT item_id FROM meaning_items WHERE model_id = ? AND revision = ? AND input_version = ? AND status IN ('pending', 'error') AND attempts < ? ORDER BY item_id LIMIT ?", cur["model_id"], cur["revision"], Integer(cur["input_version"]), MeaningStore.maxAttempts, lim)
for _, r in rows
out.Push(Integer(r["item_id"]))
return out
}
static _Bind2(stmt, idx, val) {
    ; Vectors are BLOBs and the shared binder cannot pass one, so this layer
    ; binds parameters itself. Buffers and {"blob": Buffer} maps bind as blobs.
    if (Type(val) = "Buffer") {
        rc := DllCall("sqlite3.dll\sqlite3_bind_blob", "Ptr", stmt, "Int", idx, "Ptr", val.Ptr, "Int", val.Size, "Ptr", 0)
    } else if (IsObject(val) && val is Map && val.Has("blob")) {
        b := val["blob"]
        rc := DllCall("sqlite3.dll\sqlite3_bind_blob", "Ptr", stmt, "Int", idx, "Ptr", b.Ptr, "Int", b.Size, "Ptr", 0)
    } else if (val = "") {
        rc := DllCall("sqlite3.dll\sqlite3_bind_null", "Ptr", stmt, "Int", idx)
    } else if (val is Integer) {
        rc := DllCall("sqlite3.dll\sqlite3_bind_int64", "Ptr", stmt, "Int", idx, "Int64", val)
    } else if (val is Float) {
        rc := DllCall("sqlite3.dll\sqlite3_bind_double", "Ptr", stmt, "Int", idx, "Double", val)
    } else {
        tb := SQLiteTest._U8(val)
        rc := DllCall("sqlite3.dll\sqlite3_bind_text", "Ptr", stmt, "Int", idx, "Ptr", tb.Ptr, "Int", -1, "Ptr", -1)
    }
    if (rc != 0) {
        throw Error("meaning bind failed (" rc ") at #" idx)
    }
}

static _ReadBlob(sql, params*) {
    ; shared query copies BLOB columns &buf, VarRef
    ; on AutoHotkey v2, throws. Copying buf.Ptr other
    ; file in repository does. Returns Buffer, or 0 no row matches.
    stmt := SQLiteTest._Prepare(sql)
    for i, param in params {
        MeaningStore._Bind2(stmt, i, param)
    }
    rc := DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt)
    if (rc != 100) {
        DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
        return 0
    }
    bytes := DllCall("sqlite3.dll\sqlite3_column_bytes", "Ptr", stmt, "Int", 0, "Int")
    ptr := DllCall("sqlite3.dll\sqlite3_column_blob", "Ptr", stmt, "Int", 0, "Ptr")
    buf := Buffer(bytes, 0)
    if (bytes > 0) {
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", buf.Ptr, "Ptr", ptr, "UPtr", bytes)
    }
    DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
    return buf
}

static _Run(sql, params*) {
    stmt := SQLiteTest._Prepare(sql)
    for i, param in params {
        MeaningStore._Bind2(stmt, i, param)
    }
    rc := DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt)
    DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
    if (rc != 100 && rc != 101) {
        msg := StrGet(DllCall("sqlite3.dll\sqlite3_errmsg", "Ptr", SQLiteTest.db, "Ptr"), "UTF-8")
        throw Error("meaning run failed (" rc "): " msg)
    }
    return true
}

static MarkAttempt(itemId) {
if (!MeaningStore.Guard())
return false
cur := MeaningStore._CurrentModel()
if (cur = 0)
return false
SQLiteTest.Query("UPDATE meaning_items SET attempts = attempts + 1 WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
SecureStore.MarkDirty()
return true
}

static _Cur() {
if (!MeaningStore.Guard()) {
return false
}
cur := MeaningStore._CurrentModel()
if (cur = 0) {
MeaningStore.lastError := "no_model"
return 0
}
return cur
}

static MarkIndexing(itemId) {
if (!MeaningStore.Guard()) {
return false
}
cur := MeaningStore._Cur()
if (cur = 0) {
return false
}
MeaningStore._Run("UPDATE meaning_items SET status = 'indexing' WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
SecureStore.MarkDirty()
return true
}

static DiscardStaged(itemId) {
; A crashed item leaves invisible partial vectors behind. Dropping them and
; returning the row to pending is the only resumable state, because a
; half-indexed item must never rank.
if (!MeaningStore.Guard()) {
return false
}
cur := MeaningStore._Cur()
if (cur = 0) {
return false
}
MeaningStore._Run("DELETE FROM meaning_vectors WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
MeaningStore._Run("UPDATE meaning_items SET status = 'pending', chunk_count = 0, error_code = '' WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
SecureStore.MarkDirty()
return true
}

static CommitStaged(itemId, chunkIndex, dimCount, quantFmt, buf, byteLen) {
; One bounded EMBED_CHUNK response lands here. A vector must be exactly
; dims*4 bytes of float32 little-endian or it is refused outright.
if (!MeaningStore.Guard()) {
return false
}
if (Integer(dimCount) != MeaningStore.dims) {
return MeaningStore.Err("dims_mismatch")
}
if (quantFmt != MeaningStore.quantFormat) {
return MeaningStore.Err("quant_mismatch")
}
if (Type(buf) != "Buffer") {
return MeaningStore.Err("bad_vector_buffer")
}
if (Integer(byteLen) != Integer(dimCount) * 4 || buf.Size != Integer(byteLen)) {
return MeaningStore.Err("vector_length_mismatch")
}
cur := MeaningStore._Cur()
if (cur = 0) {
return false
}
MeaningStore._Run("INSERT OR REPLACE INTO meaning_vectors (item_id, model_id, revision, input_version, chunk_index, dims, quant_format, vector) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]), Integer(chunkIndex), Integer(dimCount), quantFmt, buf)
MeaningStore._Run("UPDATE meaning_items SET status = 'indexing' WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
SecureStore.MarkDirty()
return true
}

static CommitItem(itemId, inputHash, chunkCount) {
; EMBED_FINISH lands here. The hash was streamed independently by the
; coordinator, so a mismatch means the bytes that produced these vectors are
; not the bytes we have; the staged rows are dropped and the item is retried.
if (!MeaningStore.Guard()) {
return false
}
hash := StrLower(inputHash)
if (!MeaningStore._IsHex64(hash)) {
return MeaningStore.Err("bad_input_hash")
}
if (Integer(chunkCount) < 1) {
return MeaningStore.Err("bad_chunk_count")
}
cur := MeaningStore._Cur()
if (cur = 0) {
return false
}
rows := SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
if (rows.Length = 0 || Integer(rows[1]["c"]) != Integer(chunkCount)) {
return MeaningStore.Err("chunk_count_mismatch")
}
MeaningStore._Run("UPDATE meaning_items SET status = 'ready', input_hash = ?, chunk_count = ?, error_code = '', embedded_at = ? WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", hash, Integer(chunkCount), MeaningStore.NowMs(), Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
SecureStore.MarkDirty()
return true
}

static MarkItemError(itemId, code) {
; A failed item is a visible error, never a silent gap, and it keeps no vectors:
; a half-indexed item must not be able to rank.
if (!MeaningStore.Guard()) {
return false
}
cur := MeaningStore._Cur()
if (cur = 0) {
return false
}
msg := (StrLen(code) > 0) ? StrLower(code) : "index_failed"
MeaningStore._Run("UPDATE meaning_items SET status = 'error', error_code = ? WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", msg, Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
MeaningStore._Run("DELETE FROM meaning_vectors WHERE item_id = ? AND model_id = ? AND revision = ? AND input_version = ?", Integer(itemId), cur["model_id"], cur["revision"], Integer(cur["input_version"]))
SecureStore.MarkDirty()
return true
}

static _Utf8FrameEnd(buf, len) {
    ; Returns how many leading bytes of buf end on a UTF-8 boundary. A frame must
    ; never cut a character, because the coordinator decodes and hashes each frame
    ; independently, so a split sequence would change the bytes it commits to.
    if (len = 0) {
        return 0
    }
    back := (len < 4) ? len : 4
    i := len
    Loop back {
        b := NumGet(buf, i - 1, "UChar")
        if ((b & 0xC0) != 0x80) {
            need := 1
            if ((b & 0xE0) = 0xC0) {
                need := 2
            } else if ((b & 0xF0) = 0xE0) {
                need := 3
            } else if ((b & 0xF8) = 0xF0) {
                need := 4
            }
            avail := len - i + 1
            return (avail >= need) ? len : (i - 1)
        }
        i--
    }
    return len
}

static OpenCanonical(itemId) {
    ; Opens one item's canonical document for bounded streaming. The document is
    ; text_content plus the pinned source lines, so it is addressed as bytes:
    ; substr over CAST(... AS BLOB) slices without materialising a multi-megabyte
    ; item, which SQLiteTest.Query always does. Returns a handle Map, or 0.
    if (!MeaningStore.Guard()) {
        return 0
    }
    rows := SQLiteTest.Query("SELECT length(CAST(text_content AS BLOB)) AS tl, IFNULL(source_app, '') AS sa, IFNULL(source_title, '') AS st FROM items WHERE id = ?", Integer(itemId))
    if (rows.Length = 0) {
        return MeaningStore.Err("item_not_found")
    }
    tl := (rows[1]["tl"] = "") ? 0 : Integer(rows[1]["tl"])
    ; SPEC A4 fixes this document byte for byte: text_content + "\nSource app: " +
    ; source_app + "\nSource title: " + source_title, with null metadata empty. The
    ; sidecar must see exactly these bytes or its vectors match no stored item.
    meta := "`nSource app: " . rows[1]["sa"] . "`nSource title: " . rows[1]["st"]
    metaSize := StrPut(meta, "UTF-8") - 1
    ; StrPut writes a trailing NUL, so the buffer needs one more byte than the
    ; logical length (same roomy-then-exact idiom proven in hash.ahk:124-128).
    mb := Buffer(metaSize + 1, 0)
    if (metaSize > 0) {
        StrPut(meta, mb, "UTF-8")
    }
    return Map("id", Integer(itemId), "tl", tl, "meta", mb, "total", tl + metaSize, "pos", 1, "closed", 0)
}

static ReadCanonical(handle, maxBytes) {
    ; One bounded frame of the document opened by OpenCanonical, at most maxBytes,
    ; always ending on a UTF-8 boundary. Returns Map("bytes", Buffer, "eof", bool)
    ; or 0. The caller hashes the bytes it receives and never asks for the item.
    if (!MeaningStore.Guard()) {
        return 0
    }
    if (!IsObject(handle) || !(handle is Map) || Integer(handle["closed"]) != 0) {
        return MeaningStore.Err("bad_handle")
    }
    want := Integer(maxBytes)
    if (want < 8) {
        return MeaningStore.Err("frame_too_small")
    }
    if (want > 65536) {
        want := 65536
    }
    pos := Integer(handle["pos"])
    total := Integer(handle["total"])
    if (pos > total) {
        return Map("bytes", Buffer(0, 0), "eof", true)
    }
    remain := total - pos + 1
    take := (remain < want) ? remain : want
    tl := Integer(handle["tl"])
    buf := Buffer(take, 0)
    filled := 0
    if (pos <= tl) {
        textTake := (pos + take - 1 <= tl) ? take : (tl - pos + 1)
        chunk := MeaningStore._ReadBlob("SELECT substr(CAST(text_content AS BLOB), ?, ?) AS v FROM items WHERE id = ?", Integer(pos), Integer(textTake), Integer(handle["id"]))
        if (chunk = 0) {
            return 0
        }
        if (chunk.Size != textTake) {
            return MeaningStore.Err("frame_length_mismatch")
        }
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", buf.Ptr, "Ptr", chunk.Ptr, "UPtr", textTake)
        filled := textTake
    }
    if (filled < take) {
        metaStart := (pos + filled) - tl
        metaBuf := handle["meta"]
        metaTake := take - filled
        if (metaStart + metaTake - 1 > metaBuf.Size) {
            metaTake := metaBuf.Size - metaStart + 1
        }
        if (metaTake > 0) {
            DllCall("kernel32.dll\RtlMoveMemory", "Ptr", buf.Ptr + filled, "Ptr", metaBuf.Ptr + (metaStart - 1), "UPtr", metaTake)
            filled += metaTake
        }
    }
    keep := MeaningStore._Utf8FrameEnd(buf, filled)
    if (keep > 0 && (pos + keep - 1) < total) {
        filled := keep
    }
    handle["pos"] := pos + filled
    out := Buffer(filled, 0)
    if (filled > 0) {
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", out.Ptr, "Ptr", buf.Ptr, "UPtr", filled)
    }
    return Map("bytes", out, "eof", (Integer(handle["pos"]) > total))
}

static CloseCanonical(handle) {
    ; Nothing is held open between frames: the statement is prepared once and
    ; reset, so closing only retires the handle.
    if (IsObject(handle) && handle is Map) {
        handle["closed"] := 1
    }
    return true
}
}

; stage0_lib/database.ahk
; SQLite test operations for T5
; Dependencies: utils.ahk, sqlite3.dll (loaded via #DllLoad)

; Benchmark at the bottom measures with QPC, which lives in utils.ahk. This file
; used to rely on whoever included it to include utils first; when a caller did
; not, AHK raised a #Warn dialog naming QPC and waited for a click. That looked
; like a hang. Depending on it here makes the file self-contained, and AHK
; de-duplicates an include by resolved path, so callers that already include
; utils.ahk are unaffected.
#Include %A_LineFile%\..\utils.ahk

#DllLoad %A_ScriptDir%\sqlite3.dll

class SQLiteTest {
    static db := 0
    static dbPath := ""
    static stmtCache := Map()
    static sqliteVersion := ""
    static compileOptions := ""
    static fts5Enabled := false
    static lastTs := 0
    static searchPrefixChars := 102400

    ; Searchable depth in bytes of the stored prefix column. Callers pass KB
    ; (search_prefix_kb, default 100); the floor is 1 KB so a mistake cannot make
    ; the index useless. Affects writes made after this call, not old rows.
    static ConfigureSearchPrefix(kb) {
        kb := Integer(kb)
        SQLiteTest.searchPrefixChars := Max(1024, kb * 1024)
    }

    static Init(dbPath, create := true) {
        ; GetDBSize/GetWALSize read this back, so it must be recorded here
        SQLiteTest.dbPath := dbPath
        SQLiteTest.lastTs := 0
        flags := 0x00000002 | 0x00000004  ; SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        if !create
            flags := 0x00000001  ; SQLITE_OPEN_READONLY
        
        ; The SQLite C API must be initialised before the first real call. Without
        ; this, sqlite3_open_v2 raises 0xc0000005 on this build even though the
        ; library itself is present and reports its version.
        dllAbs := A_ScriptDir . "\sqlite3.dll"
        DllCall("LoadLibraryW", "WStr", dllAbs, "Ptr")
        DllCall("sqlite3.dll\sqlite3_initialize", "Int")

        ; Out-params must be written as &local on AHK v2: a bare variable name is
        ; accepted silently and the handle comes back as 0, which then makes every
        ; later call return SQLITE_MISUSE(21). "&" also cannot take a class
        ; property, so the handle lands in a local and is copied across.
        pdb := SQLiteTest._U8(dbPath)
        hDb := 0
        rc := DllCall("sqlite3.dll\sqlite3_open_v2", "Ptr", pdb.Ptr, "Ptr*", &hDb, "Int", flags, "Ptr", 0, "Int")
        SQLiteTest.db := hDb
        if rc != 0 {
            throw "sqlite3_open_v2 failed: " rc
        }
        
        ; Verify x64
        ptrSize := A_PtrSize
        if ptrSize != 8 {
            throw "sqlite3.dll is not x64 (ptr size: " ptrSize ")"
        }
        
        ; Get version
        SQLiteTest.sqliteVersion := StrGet(DllCall("sqlite3.dll\sqlite3_libversion", "Ptr"), "UTF-8")
        
        ; Get compile options
        stmt := 0
        pcb := SQLiteTest._U8("PRAGMA compile_options")
        rc := DllCall("sqlite3.dll\sqlite3_prepare_v2", "Ptr", SQLiteTest.db, "Ptr", pcb.Ptr, "Int", -1, "Ptr*", &stmt, "Ptr", 0, "Int")
        if rc = 0 {
            opts := []
            while DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt) = 100 {  ; SQLITE_ROW
                opt := StrGet(DllCall("sqlite3.dll\sqlite3_column_text", "Ptr", stmt, "Int", 0, "Ptr"), "UTF-8")
                opts.Push(opt)
            }
            DllCall("sqlite3.dll\sqlite3_finalize", "Ptr", stmt)
            ; v1's Array.Join() does not exist in AHK v2; build the string here
            joined := ""
            for _, o in opts
                joined .= (joined = "" ? "" : " ") . o
            SQLiteTest.compileOptions := joined
            SQLiteTest.fts5Enabled := InStr(SQLiteTest.compileOptions, "FTS5") > 0
        }

        ; Apply standard pragmas
        SQLiteTest.Exec("PRAGMA journal_mode=WAL")
        SQLiteTest.Exec("PRAGMA synchronous=FULL")
        SQLiteTest.Exec("PRAGMA busy_timeout=3000")
        SQLiteTest.Exec("PRAGMA wal_autocheckpoint=1000")
        
        return SQLiteTest
    }

    static Exec(sql) {
        stmt := 0
        sb := SQLiteTest._U8(sql)
        rc := DllCall("sqlite3.dll\sqlite3_prepare_v2", "Ptr", SQLiteTest.db, "Ptr", sb.Ptr, "Int", -1, "Ptr*", &stmt, "Ptr", 0, "Int")
        if rc != 0 {
            throw "prepare failed (" rc "): " sql
        }
        rc := DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt)
        DllCall("sqlite3.dll\sqlite3_finalize", "Ptr", stmt)
        ; SQLITE_DONE(101) is the normal completion. SQLITE_ROW(100) is also a
        ; success here: PRAGMA journal_mode=WAL returns the new mode as a row.
        ; Finalizing discards any unstepped row, so accepting 100 is safe.
        if rc != 101 && rc != 100 {  ; SQLITE_DONE or SQLITE_ROW
            throw "exec failed (" rc "): " sql
        }
    }

    static Query(sql, params*) {
        stmt := SQLiteTest._Prepare(sql)
        for i, param in params
            SQLiteTest._Bind(stmt, i, param)
        rows := []
        rc := 0
        while (rc := DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt)) = 100 {
            row := Map()
            cols := DllCall("sqlite3.dll\sqlite3_column_count", "Ptr", stmt, "Int")
            Loop cols {
                name := StrGet(DllCall("sqlite3.dll\sqlite3_column_name", "Ptr", stmt, "Int", A_Index - 1, "Ptr"), "UTF-8")
                type := DllCall("sqlite3.dll\sqlite3_column_type", "Ptr", stmt, "Int", A_Index - 1, "Int")
                val := ""
                if type = 1 {  ; INTEGER
                    val := DllCall("sqlite3.dll\sqlite3_column_int64", "Ptr", stmt, "Int", A_Index - 1, "Int64")
                } else if type = 2 {  ; FLOAT
                    val := DllCall("sqlite3.dll\sqlite3_column_double", "Ptr", stmt, "Int", A_Index - 1, "Double")
                } else if type = 3 {  ; TEXT
                    val := StrGet(DllCall("sqlite3.dll\sqlite3_column_text", "Ptr", stmt, "Int", A_Index - 1, "Ptr"), "UTF-8")
                } else if type = 4 {  ; BLOB
                    bytes := DllCall("sqlite3.dll\sqlite3_column_bytes", "Ptr", stmt, "Int", A_Index - 1, "Int")
                    ptr := DllCall("sqlite3.dll\sqlite3_column_blob", "Ptr", stmt, "Int", A_Index - 1, "Ptr")
                    buf := Buffer(bytes)
                    DllCall("RtlMoveMemory", "Ptr", &buf, "Ptr", ptr, "UPtr", bytes)
                    val := buf
                } else if type = 5 {  ; NULL
                    val := ""
                }
                row[name] := val
            }
            rows.Push(row)
        }
        if (rc != 101) {
            msg := StrGet(DllCall("sqlite3.dll\sqlite3_errmsg", "Ptr", SQLiteTest.db, "Ptr"), "UTF-8")
            DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
            throw Error("query failed (" rc "): " msg)
        }
        DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
        return rows
    }

    static _Prepare(sql) {
        if SQLiteTest.stmtCache.Has(sql)
            return SQLiteTest.stmtCache[sql]
        stmt := 0
        sb := SQLiteTest._U8(sql)
        rc := DllCall("sqlite3.dll\sqlite3_prepare_v2", "Ptr", SQLiteTest.db, "Ptr", sb.Ptr, "Int", -1, "Ptr*", &stmt, "Ptr", 0, "Int")
        if rc != 0
            throw "prepare failed (" rc "): " sql
        SQLiteTest.stmtCache[sql] := stmt
        return stmt
    }

    ; AutoHotkey v2's "Str" is UTF-16; the SQLite C API takes 1-byte UTF-8. Handing
    ; "Str" to sqlite3_open_v2/prepare_v2/bind_text therefore arrives as text cut
    ; at its first 0x00 byte. Every string given to SQLite is converted here first.
    ; The caller must keep the returned Buffer alive across the DllCall.
    static _U8(s) {
        b := Buffer(StrPut(s, "UTF-8"), 0)
        StrPut(s, b, "UTF-8")
        return b
    }

    static _Bind(stmt, idx, val) {
        rc := 0
        if Type(val) = "Object" && val.Has("blob") {
            rc := DllCall("sqlite3.dll\sqlite3_bind_blob", "Ptr", stmt, "Int", idx, "Ptr", val.blob.Ptr, "Int", val.blob.Size, "Ptr", 0)
        } else if val = "" {
            rc := DllCall("sqlite3.dll\sqlite3_bind_null", "Ptr", stmt, "Int", idx)
        } else if InStr(Type(val), "Integer") {
            rc := DllCall("sqlite3.dll\sqlite3_bind_int64", "Ptr", stmt, "Int", idx, "Int64", val)
        } else if InStr(Type(val), "Float") || InStr(Type(val), "Double") {
            rc := DllCall("sqlite3.dll\sqlite3_bind_double", "Ptr", stmt, "Int", idx, "Double", val)
        } else {
            ; text goes to SQLite as a UTF-8 buffer, kept alive for the call
            tb := SQLiteTest._U8(val)
            rc := DllCall("sqlite3.dll\sqlite3_bind_text", "Ptr", stmt, "Int", idx, "Ptr", tb.Ptr, "Int", -1, "Ptr", -1)
        }
        if rc != 0
            throw "bind failed (" rc ")"
    }

    static CreateSchema(searchPrefixKb := 0) {
        ; 0 means "keep whatever ConfigureSearchPrefix already set" (the 100 KB
        ; default); a positive value is honoured for callers that still pass one.
        if (searchPrefixKb > 0)
            SQLiteTest.ConfigureSearchPrefix(searchPrefixKb)
        SQLiteTest.Exec(
            " CREATE TABLE IF NOT EXISTS items ( id INTEGER PRIMARY KEY, fingerprint TEXT NOT NULL UNIQUE, text_content TEXT, prefix TEXT, format TEXT, size INTEGER, timestamp INTEGER, path TEXT )")
        SQLiteTest.Exec(
            " CREATE VIRTUAL TABLE IF NOT EXISTS items_fts USING fts5( text_content, content='items', content_rowid='id', tokenize='unicode61 remove_diacritics 2' )")
        ; The FTS index mirrors prefix, not the full text: only the first
        ; searchPrefixChars characters are searchable by word. Triggers are
        ; dropped and recreated because CREATE TRIGGER IF NOT EXISTS would keep
        ; an older definition that indexes text_content.
        ; Detect that older definition before dropping it: only a database
        ; upgraded from a build whose trigger indexed text_content needs the
        ; one-time reindex below. The current triggers reference new.prefix, so
        ; a brand-new or already-upgraded database reports legacyIdx = false.
        legacyIdx := false
        oldTrig := SQLiteTest.Query("SELECT sql FROM sqlite_master WHERE type = 'trigger' AND name = 'items_ai'")
        if (oldTrig.Length && InStr(oldTrig[1]["sql"], "new.text_content") > 0)
            legacyIdx := true
        SQLiteTest.Exec("DROP TRIGGER IF EXISTS items_ai")
        SQLiteTest.Exec("DROP TRIGGER IF EXISTS items_ad")
        SQLiteTest.Exec("DROP TRIGGER IF EXISTS items_au")
        SQLiteTest.Exec(
            " CREATE TRIGGER IF NOT EXISTS items_ai AFTER INSERT ON items BEGIN INSERT INTO items_fts(rowid, text_content) VALUES (new.id, IFNULL(new.prefix, '')); END")
        SQLiteTest.Exec(
            " CREATE TRIGGER IF NOT EXISTS items_ad AFTER DELETE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, text_content) VALUES ('delete', old.id, IFNULL(old.prefix, '')); END")
        SQLiteTest.Exec(
            " CREATE TRIGGER IF NOT EXISTS items_au AFTER UPDATE ON items BEGIN INSERT INTO items_fts(items_fts, rowid, text_content) VALUES ('delete', old.id, IFNULL(old.prefix, '')); INSERT INTO items_fts(rowid, text_content) VALUES (new.id, IFNULL(new.prefix, '')); END")
        ; Reindex only when upgrading a database created by an older build whose
        ; trigger indexed text_content: that index still holds tokens the new
        ; delete trigger can never match, so erase and rebuild it once. A
        ; brand-new or already-upgraded database skips it.
        if legacyIdx {
            SQLiteTest.Exec("INSERT INTO items_fts(items_fts) VALUES('delete-all')")
            SQLiteTest.Exec("INSERT INTO items_fts(rowid, text_content) SELECT id, IFNULL(prefix, '') FROM items")
        }
    }

    static InsertText(fingerprint, text, format, size, path := "", asFile := false) {
        ; The prefix is always computed from the full text argument, even for
        ; asFile rows whose text_content is NOT stored (the bytes live in the
        ; file at <path>); the prefix is the searchable depth we keep.
        prefix := SubStr(text, 1, SQLiteTest.searchPrefixChars)
        storedText := asFile ? "" : text
        ts := SQLiteTest._NextTimestamp()
        stmt := 0
        isDup := false
        msg := ""
        SQLiteTest.Exec("BEGIN IMMEDIATE")
        try {
            ib := SQLiteTest._U8("INSERT INTO items (fingerprint, text_content, prefix, format, size, timestamp, path) VALUES (?, ?, ?, ?, ?, ?, ?)")
            rc := DllCall("sqlite3.dll\sqlite3_prepare_v2", "Ptr", SQLiteTest.db, "Ptr", ib.Ptr,
                "Int", -1, "Ptr*", &stmt, "Ptr", 0, "Int")
            if rc = 0 {
                SQLiteTest._Bind(stmt, 1, fingerprint)
                SQLiteTest._Bind(stmt, 2, storedText)
                SQLiteTest._Bind(stmt, 3, prefix)
                SQLiteTest._Bind(stmt, 4, format)
                SQLiteTest._Bind(stmt, 5, size)
                SQLiteTest._Bind(stmt, 6, ts)
                SQLiteTest._Bind(stmt, 7, path)
                rc := DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt)
                isDup := (rc != 101) && SQLiteTest._IsFingerprintUniqueViolation()
                if (rc != 101 && !isDup)
                    msg := StrGet(DllCall("sqlite3.dll\sqlite3_errmsg", "Ptr", SQLiteTest.db, "Ptr"), "UTF-8")
                DllCall("sqlite3.dll\sqlite3_finalize", "Ptr", stmt)
            } else {
                msg := StrGet(DllCall("sqlite3.dll\sqlite3_errmsg", "Ptr", SQLiteTest.db, "Ptr"), "UTF-8")
            }
            if rc = 101 {
                SQLiteTest.Exec("COMMIT")
                return true  ; new row stored
            }
            if isDup {
                SQLiteTest._RefreshDuplicate(fingerprint, ts)
                SQLiteTest.Exec("COMMIT")
                return false  ; D28 duplicate: same row, bytes kept, timestamp refreshed
            }
            throw Error("insert failed (" rc "): " msg)
        } catch as e {
            SQLiteTest.Exec("ROLLBACK")
            throw e
        }
    }

    static InsertTextWithStmt(stmt, fingerprint, text, format, size, path := "", asFile := false) {
        prefix := SubStr(text, 1, SQLiteTest.searchPrefixChars)
        storedText := asFile ? "" : text
        ts := SQLiteTest._NextTimestamp()
        SQLiteTest._Bind(stmt, 1, fingerprint)
        SQLiteTest._Bind(stmt, 2, storedText)
        SQLiteTest._Bind(stmt, 3, prefix)
        SQLiteTest._Bind(stmt, 4, format)
        SQLiteTest._Bind(stmt, 5, size)
        SQLiteTest._Bind(stmt, 6, ts)
        SQLiteTest._Bind(stmt, 7, path)
        rc := DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt)
        isDup := (rc != 101) && SQLiteTest._IsFingerprintUniqueViolation()
        msg := ""
        if (rc != 101 && !isDup)
            msg := StrGet(DllCall("sqlite3.dll\sqlite3_errmsg", "Ptr", SQLiteTest.db, "Ptr"), "UTF-8")
        DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
        if rc = 101
            return true  ; new row stored
        if isDup {
            SQLiteTest._RefreshDuplicate(fingerprint, ts)
            return false  ; D28 duplicate: same row, bytes kept, timestamp refreshed
        }
        throw Error("insert failed (" rc "): " msg)
    }

    ; Repairs the prefix column after a searchPrefixChars change (or after a
    ; restore that left prefix empty). Extends short prefixes from text_content,
    ; truncates over-long ones, then rebuilds FTS only if anything changed.
    ; Returns the number of rows changed by the two UPDATEs combined.
    ; External-content FTS5: 'delete-all' is the documented way to empty it.
    static SyncSearchPrefixes() {
        n := SQLiteTest.searchPrefixChars
        SQLiteTest.Exec("UPDATE items SET prefix = substr(text_content, 1, " . n . ") WHERE IFNULL(text_content, '') <> '' AND length(IFNULL(prefix, '')) < min(length(text_content), " . n . ")")
        c1 := DllCall("sqlite3.dll\sqlite3_changes", "Ptr", SQLiteTest.db, "Int")
        SQLiteTest.Exec("UPDATE items SET prefix = substr(prefix, 1, " . n . ") WHERE length(IFNULL(prefix, '')) > " . n)
        c2 := DllCall("sqlite3.dll\sqlite3_changes", "Ptr", SQLiteTest.db, "Int")
        changed := c1 + c2
        if (changed > 0) {
            SQLiteTest.Exec("INSERT INTO items_fts(items_fts) VALUES('delete-all')")
            SQLiteTest.Exec("INSERT INTO items_fts(rowid, text_content) SELECT id, IFNULL(prefix, '') FROM items")
        }
        return changed
    }

    ; A duplicate is recognised only by a UNIQUE violation on items.fingerprint.
    ; Any other failed step is a real database error and is reported, never
    ; treated as a duplicate. 19 is SQLITE_CONSTRAINT.
    static _IsFingerprintUniqueViolation() {
        if (DllCall("sqlite3.dll\sqlite3_errcode", "Ptr", SQLiteTest.db, "Int") != 19)
            return false
        msg := StrGet(DllCall("sqlite3.dll\sqlite3_errmsg", "Ptr", SQLiteTest.db, "Ptr"), "UTF-8")
        return InStr(msg, "UNIQUE constraint failed: items.fingerprint") > 0
    }

    ; D28 duplicate: keep the row and its stored bytes; update timestamp so the
    ; item sorts to the top. D28 also refreshes source-app, but the schema has
    ; no such column; adding one is a separate, schema-changing task.
    static _RefreshDuplicate(fingerprint, ts) {
        SQLiteTest.Query("UPDATE items SET timestamp = ? WHERE fingerprint = ?", ts, fingerprint)
        changed := DllCall("sqlite3.dll\sqlite3_changes", "Ptr", SQLiteTest.db, "Int")
        if (changed != 1)
            throw Error("duplicate refresh changed " changed " rows for fingerprint")
    }

    ; Stored timestamps are wall-clock microseconds since the Unix epoch, not
    ; QPC: QPC restarts near zero at every boot, so history ordered by it would
    ; break across a reboot. The per-process guard, seeded once from the stored
    ; maximum, also keeps timestamps strictly increasing when the clock steps
    ; backwards or two writes land in the same microsecond.
    static _NextTimestamp() {
        t := SQLiteTest._WallClockUs()
        if (SQLiteTest.lastTs = 0) {
            rows := SQLiteTest.Query("SELECT MAX(timestamp) AS m FROM items")
            if (rows.Length && rows[1]["m"] != "")
                SQLiteTest.lastTs := rows[1]["m"]
        }
        if (t <= SQLiteTest.lastTs)
            t := SQLiteTest.lastTs + 1
        SQLiteTest.lastTs := t
        return t
    }

    static _WallClockUs() {
        ft := Buffer(8, 0)
        DllCall("kernel32.dll\GetSystemTimePreciseAsFileTime", "Ptr", ft)
        return (NumGet(ft, 0, "Int64") // 10) - 11644473600000000
    }

    static PrepareInsert() {
        stmt := 0
        ib := SQLiteTest._U8("INSERT INTO items (fingerprint, text_content, prefix, format, size, timestamp, path) VALUES (?, ?, ?, ?, ?, ?, ?)")
        rc := DllCall("sqlite3.dll\sqlite3_prepare_v2", "Ptr", SQLiteTest.db, "Ptr", ib.Ptr,
            "Int", -1, "Ptr*", &stmt, "Ptr", 0, "Int")
        if rc != 0
            throw "prepare insert failed: " rc
        return stmt
    }

    static DuplicateLookup(fingerprint) {
        rows := SQLiteTest.Query("SELECT 1 FROM items WHERE fingerprint = ? LIMIT 1", fingerprint)
        return rows.Length > 0
    }

    static SanitizeFTS5(query) {
        q := Trim(RegExReplace(query, "\s+", " "))
        if (q = "")
            return ""
        dq := Chr(34)
        out := ""
        for tok in StrSplit(q, " ") {
            esc := StrReplace(tok, dq, dq . dq)
            out .= (out = "" ? "" : " ") . dq . esc . dq
        }
        return out
    }

    static FTSSearch(query) {
        if (Trim(query) = "")
            return []
        try {
            return SQLiteTest.Query("SELECT rowid FROM items_fts WHERE text_content MATCH ? LIMIT 100", query)
        } catch {
            return SQLiteTest.Query("SELECT rowid FROM items_fts WHERE text_content MATCH ? LIMIT 100", SQLiteTest.SanitizeFTS5(query))
        }
    }

    static LikeScan(query) {
        like := "%" query "%"
        return SQLiteTest.Query("SELECT id FROM items WHERE prefix LIKE ? LIMIT 100", like)
    }

    static GetRowCount() {
        rows := SQLiteTest.Query("SELECT COUNT(*) as c FROM items")
        return rows[1]["c"]
    }

    static GetDBSize() {
        file := SQLiteTest.dbPath
        return FileGetSize(file)
    }

    static GetWALSize() {
        file := SQLiteTest.dbPath "-wal"
        return FileExist(file) ? FileGetSize(file) : 0
    }

    static Checkpoint() {
        SQLiteTest.Exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    static IncrementalVacuum(pages := 1000) {
        rows := SQLiteTest.Query("PRAGMA incremental_vacuum(" pages ")")
        return rows.Length > 0 ? rows[1][1] : 0
    }

    static SearchForString(str) {
        ; Search both main DB and WAL for a string (for secure_delete test)
        mainHit := SQLiteTest.Query("SELECT 1 FROM items WHERE text_content LIKE ? LIMIT 1", "%" str "%").Length > 0
        ftsHit := SQLiteTest.Query("SELECT 1 FROM items_fts WHERE text_content MATCH ? LIMIT 1", str).Length > 0
        return {main: mainHit, fts: ftsHit}
    }

    static Close() {
        for _, stmt in SQLiteTest.stmtCache
            DllCall("sqlite3.dll\sqlite3_finalize", "Ptr", stmt)
        SQLiteTest.stmtCache.Clear()
        if SQLiteTest.db
            DllCall("sqlite3.dll\sqlite3_close", "Ptr", SQLiteTest.db)
        SQLiteTest.db := 0
        SQLiteTest.dbPath := ""
    }

    ; ------------------------------------------------------------ memory images
    ; The PIN-protected store never opens a plaintext database file. SQLite runs
    ; against :memory:, including the FTS5 index, and the sealed file contains a
    ; serialized image of that database. A memory database cannot have a WAL:
    ; journal_mode reports "memory", so there is no history.db-wal to leak the
    ; rows the main file was supposed to protect.
    static InitMemory() {
        SQLiteTest.Init(":memory:", true)
        SQLiteTest.Exec("PRAGMA journal_mode=MEMORY")
        ; Sorting and temporary b-trees must not spill plaintext to a disk file.
        ; This is a SQLite setting, not a claim that Windows never swaps memory.
        SQLiteTest.Exec("PRAGMA temp_store=MEMORY")
        SQLiteTest.Exec("PRAGMA synchronous=OFF")
        return SQLiteTest
    }

    ; Returns {buf, len}. sqlite3_serialize allocates with sqlite3_malloc, so the
    ; bytes are copied into an AHK Buffer and sqlite's allocation is freed here.
    ; The caller must keep buf alive while decrypting or deserializing it.
    static Serialize() {
        if !SQLiteTest.db
            throw Error("Serialize needs an open database")
        schema := SQLiteTest._U8("main")
        len := 0
        p := DllCall("sqlite3.dll\sqlite3_serialize", "Ptr", SQLiteTest.db,
            "Ptr", schema.Ptr, "Int64*", &len, "UInt", 0, "Ptr")
        if !p || len <= 0
            throw Error("sqlite3_serialize failed")
        buf := Buffer(len, 0)
        try {
            DllCall("kernel32.dll\RtlMoveMemory", "Ptr", buf.Ptr, "Ptr", p, "UPtr", len)
        } finally {
            DllCall("sqlite3.dll\sqlite3_free", "Ptr", p)
        }
        return {buf: buf, len: len}
    }

    ; Replaces the open database with a serialized image. The destination buffer
    ; comes from sqlite3_malloc64 and is owned by SQLite after success: with
    ; FREEONCLOSE sqlite frees it on Close, and RESIZEABLE lets new rows grow the
    ; image instead of making the restored history read-only.
    static LoadImage(buf, len) {
        if !IsObject(buf) || len <= 0 || buf.Size < len
            throw Error("LoadImage needs a complete database buffer")
        SQLiteTest.Close()
        SQLiteTest.InitMemory()
        mem := DllCall("sqlite3.dll\sqlite3_malloc64", "Int64", len, "Ptr")
        if !mem
            throw Error("sqlite3_malloc64 failed for " len " bytes")
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", mem, "Ptr", buf.Ptr, "UPtr", len)
        schema := SQLiteTest._U8("main")
        ; SQLITE_DESERIALIZE_FREEONCLOSE=1, RESIZEABLE=2.
        rc := DllCall("sqlite3.dll\sqlite3_deserialize", "Ptr", SQLiteTest.db,
            "Ptr", schema.Ptr, "Ptr", mem, "Int64", len, "Int64", len,
            "UInt", 0x3, "Int")
        if (rc != 0) {
            DllCall("sqlite3.dll\sqlite3_free", "Ptr", mem)
            SQLiteTest.Close()
            throw Error("sqlite3_deserialize failed (" rc ")")
        }
        ; Statements prepared against the previous empty image must not survive.
        for _, stmt in SQLiteTest.stmtCache
            DllCall("sqlite3.dll\sqlite3_finalize", "Ptr", stmt)
        SQLiteTest.stmtCache.Clear()
        return SQLiteTest
    }
}

; Benchmark helper
class Benchmark {
    static Run(name, fn, runs := 20) {
        times := []
        Loop runs {
            start := QPC.Now()
            fn()
            elapsed := QPC.Now() - start
            times.Push(elapsed)
        }
        times.Sort((a, b) => a - b)
        median := times[times.Length // 2]
        worst := times[times.Length - 1]
        best := times[0]
        return {name: name, runs: runs, best: best, median: median, worst: worst, all: times}
    }
}
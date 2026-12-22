; modules/transfer.ahk
; SPEC 14.4: export a full, self-contained snapshot of the open history to a
; file, and merge another export into the open history.
;
; Design notes:
;   - Uses the existing SQLiteTest Exec/Query seam and the same open connection
;     (SQLiteTest.db); it never opens a second connection. The export file is
;     written with VACUUM INTO into "<file>.part" and then moved over the
;     target, so a failed export leaves neither a partial file nor a truncated
;     history.
;   - Plain SQLite only: no new dependency, no GUI, no clipboard.
;   - Vault mode (in-memory DB, SQLiteTest.InitMemory) works identically: the
;     file is still a normal SQLite file, so Export/Import are path-based and
;     do not care where the rows live.
;   - No top-level executable statements: the file only defines the class, so
;     including it starts nothing.
;   - Import is merge-only. Existing rows are never changed or deleted; rows
;     that are already present are skipped by INSERT OR IGNORE on the UNIQUE
;     fingerprint, and items_fts stays in sync through the existing triggers.
;   - sqlite3_changes() is not affected by the triggers, so it equals the number
;     of rows actually inserted by the merge.

#Include %A_LineFile%\..\utils.ahk
#Include %A_LineFile%\..\database.ahk

class Transfer {
    ; The 17 items columns copied on import: every items column except id.
    static _Cols := "fingerprint, text_content, prefix, format, size, timestamp, path, kind, source_app, source_title, first_copied, copy_count, pinned, html_blob, image_path, image_w, image_h"

    static _Q(s) {
        return "'" . StrReplace(s, "'", "''") . "'"
    }

    ; SQLiteTest.Exec/Query throw plain strings, not Error objects; a bare
    ; catch or "catch as e" does not catch them.
    static _ErrStr(e) {
        return IsObject(e) ? e.Message : String(e)
    }

    static _LiveCols() {
        names := ""
        for r in SQLiteTest.Query("PRAGMA table_info(items)")
            names .= r["name"] . ","
        return names
    }

    ; Full, normalised path (handles "/" and 8.3 short forms); returns the
    ; input unchanged if the API refuses.
    static _FullPath(p) {
        buf := Buffer(1024, 0)
        n := DllCall("kernel32\GetFullPathNameW", "WStr", p, "UInt", 512, "Ptr", buf.Ptr, "Ptr", 0, "UInt")
        if (n <= 0 || n >= 512)
            return p
        return StrGet(buf, "UTF-16")
    }

    static _SrcCols() {
        names := ""
        for r in SQLiteTest.Query("PRAGMA xfer_src.table_info(items)")
            names .= r["name"] . ","
        return names
    }

    ; Writes a full, self-contained snapshot of the open history to a file.
    ; Returns {ok, count, reason}; never throws.
    static Export(handle, file) {
        if !handle || handle != SQLiteTest.db
            return {ok: false, count: 0, reason: "No open history."}
        if (Type(file) != "String" || Trim(file) = "")
            return {ok: false, count: 0, reason: "No file was chosen."}
        live := StrLower(Transfer._FullPath(SQLiteTest.dbPath))
        tgt := StrLower(Transfer._FullPath(file))
        if (live != "" && (tgt = live || tgt = live "-wal" || tgt = live "-shm"))
            return {ok: false, count: 0, reason: "Cannot export over an open history file."}
        count := 0
        try {
            rows := SQLiteTest.Query("SELECT COUNT(*) AS n FROM items")
            count := rows.Length ? rows[1]["n"] : 0
        } catch Any as e {
            return {ok: false, count: 0, reason: "Export failed: " . Transfer._ErrStr(e)}
        }
        part := file . ".part"
        xdAttached := false
        try {
            if FileExist(part)
                FileDelete(part)
            SQLiteTest.Exec("VACUUM INTO " . Transfer._Q(part))
            SQLiteTest.Exec("ATTACH DATABASE " . Transfer._Q(part) . " AS xfer_dst")
            xdAttached := true
            SQLiteTest.Exec("DROP TRIGGER IF EXISTS xfer_dst.items_ai")
            SQLiteTest.Exec("DROP TRIGGER IF EXISTS xfer_dst.items_ad")
            SQLiteTest.Exec("DROP TRIGGER IF EXISTS xfer_dst.items_au")
            rows := SQLiteTest.Query("SELECT id, path FROM xfer_dst.items WHERE IFNULL(path, '') <> '' AND IFNULL(kind, '') <> 'image'")
            for _, rr in rows {
                p := rr["path"]
                if (p != "" && FileExist(p)) {
                    txt := FileRead(p, "UTF-8")
                    SQLiteTest.Query("UPDATE xfer_dst.items SET text_content = ?, path = '' WHERE id = ?", txt, rr["id"])
                }
            }
            SQLiteTest.Exec("DETACH DATABASE xfer_dst")
            xdAttached := false
        } catch Any as e {
            if xdAttached {
                try SQLiteTest.Exec("DETACH DATABASE xfer_dst")
                catch Any as e2 {
                }
                xdAttached := false
            }
            try if FileExist(part)
                FileDelete(part)
            return {ok: false, count: 0, reason: "Export failed: the file could not be written."}
        }
        if !DllCall("kernel32\MoveFileExW", "Str", part, "Str", file, "UInt", 1) {
            try if FileExist(part)
                FileDelete(part)
            return {ok: false, count: 0, reason: "Export failed: the file could not be written."}
        }
        return {ok: true, count: count, reason: ""}
    }

    ; Merges items from another history export file into the open history.
    ; Merge-only: existing rows are never changed or deleted; duplicates by
    ; fingerprint are skipped by INSERT OR IGNORE. Returns
    ; {ok, imported, skipped, reason}; never throws.
    static Import(handle, file) {
        if !handle || handle != SQLiteTest.db
            return {ok: false, imported: 0, skipped: 0, reason: "No open history."}
        bad := {ok: false, imported: 0, skipped: 0, reason: "File not a compatible clipboard history export."}
        if (Type(file) != "String" || Trim(file) = "" || !FileExist(file))
            return bad
        live := ""
        try {
            live := Transfer._LiveCols()
        } catch Any as e {
            return {ok: false, imported: 0, skipped: 0, reason: "Import failed: " . Transfer._ErrStr(e)}
        }
        if (live = "")
            return bad
        result := 0
        attached := false
        try {
            SQLiteTest.Exec("ATTACH DATABASE " . Transfer._Q(file) . " AS xfer_src")
            attached := true
            src := Transfer._SrcCols()
            if (src = "" || src != live)
                result := bad
            else {
                rows := SQLiteTest.Query("SELECT COUNT(*) AS n FROM xfer_src.items")
                srcN := rows.Length ? rows[1]["n"] : 0
                if (srcN = 0)
                    result := {ok: true, imported: 0, skipped: 0, reason: ""}
                else {
                    SQLiteTest.Exec("BEGIN IMMEDIATE")
                    try {
                        SQLiteTest.Exec("INSERT OR IGNORE INTO items (" . Transfer._Cols . ") SELECT " . Transfer._Cols . " FROM xfer_src.items")
                        changed := DllCall("sqlite3.dll\sqlite3_changes", "Ptr", SQLiteTest.db, "Int")
                        if (changed > 0)
                            SQLiteTest.SyncSearchPrefixes()
                        SQLiteTest.Exec("COMMIT")
                        result := {ok: true, imported: changed, skipped: srcN - changed, reason: ""}
                    } catch Any as e {
                        try SQLiteTest.Exec("ROLLBACK")
                        result := {ok: false, imported: 0, skipped: 0, reason: "Import failed: " . Transfer._ErrStr(e)}
                    }
                }
            }
        } catch Any as e {
            if attached
                result := {ok: false, imported: 0, skipped: 0, reason: "Import failed: " . Transfer._ErrStr(e)}
            else
                result := bad
        }
        if attached {
            try SQLiteTest.Exec("DETACH DATABASE xfer_src")
            catch Any as e {
                ; a refused DETACH must not escape Import
            }
        }
        if !IsObject(result)
            result := bad
        return result
    }
}
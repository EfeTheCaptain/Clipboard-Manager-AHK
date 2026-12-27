; modules/cards.ahk
; Product card layer on top of modules/database.ahk.
;
; Why this file exists: modules/database.ahk is the measured, verified storage
; primitive. It creates the minimal items table the Stage 0 tests needed. The
; product card in docs/SPEC_v1.txt section 4 needs more: kind, source app and
; window title, first/last copied, how many times, pinned, formatting payload.
;
; This layer ADDS columns to an existing database and never rewrites or drops
; one. On a database without those columns it backfills them from the data
; already there. It refuses to touch a database whose `items` table it does not
; recognise, so an unrelated history file is never altered by accident.
;
; Honest limits:
;   - This is plaintext storage. PIN encryption is a separate, not-yet-built
;     layer; nothing here encrypts anything.
;   - Delete uses SQLite's secure_delete plus a WAL checkpoint, which is what
;     the project measured. It is not a guarantee against SSD wear levelling.
;   - No clipboard access happens here. Callers pass text in.

#Include %A_LineFile%\..\database.ahk
#Include %A_LineFile%\..\hash.ahk
#Include %A_LineFile%\..\kinds.ahk

class Cards {
    ; Extra columns beyond the Stage 0 primitive.
    static extra := [
        ["kind",          "TEXT NOT NULL DEFAULT 'text'"],
        ["source_app",    "TEXT"],
        ["source_title",  "TEXT"],
        ["first_copied",  "INTEGER"],
        ["copy_count",    "INTEGER NOT NULL DEFAULT 1"],
        ["pinned",        "INTEGER NOT NULL DEFAULT 0"],
        ["html_blob",     "BLOB"],
        ["image_path",    "TEXT"],
        ["image_w",       "INTEGER"],
        ["image_h",       "INTEGER"]
    ]

    ; Adds the product columns and indexes if they are missing. Safe to call on
    ; every start. Returns a small report of what it changed.
    ; Throws if the table exists but does not look like an items table, which is
    ; the guard against pointing the product at somebody else's database.
    static EnsureSchema() {
        ; The primitive owns the items table, the FTS5 table and its triggers.
        ; Its statements are all IF NOT EXISTS, so calling it on a database that
        ; already has them changes nothing.
        SQLiteTest.CreateSchema()
        have := Cards._Columns()
        if (have.Count = 0)
            throw Error("items table not found after create")
        ; Guard: a foreign table with a different shape must not be altered.
        for required in ["id", "fingerprint", "text_content", "timestamp"]
            if !have.Has(required)
                throw Error("items table has no column '" required "'; refusing to alter it")

        added := []
        for col in Cards.extra {
            name := col[1], ddl := col[2]
            if have.Has(name)
                continue
            SQLiteTest.Exec("ALTER TABLE items ADD COLUMN " . name . " " . ddl)
            added.Push(name)
        }
        ; Backfill only rows that predate the new columns.
        SQLiteTest.Exec("UPDATE items SET first_copied = timestamp WHERE first_copied IS NULL")
        SQLiteTest.Exec("UPDATE items SET copy_count = 1 WHERE copy_count IS NULL OR copy_count < 1")
        SQLiteTest.Exec("UPDATE items SET kind = 'text' WHERE kind IS NULL OR kind = ''")
        SQLiteTest.Exec("CREATE INDEX IF NOT EXISTS idx_items_kind ON items(kind, timestamp DESC)")
        SQLiteTest.Exec("CREATE INDEX IF NOT EXISTS idx_items_pinned ON items(pinned DESC, timestamp DESC)")
        ; Keep the search index in step with rows written before it existed, and
        ; repair prefixes left short by an earlier, smaller search depth.
        SQLiteTest.SyncSearchPrefixes()
        return {added: added, columns: Cards._Columns().Count}
    }

    static _Columns() {
        rows := SQLiteTest.Query("PRAGMA table_info(items)")
        m := Map()
        for _, r in rows
            m[r["name"]] := true
        return m
    }

    ; ------------------------------------------------------------- writing
    ; Stores one item. Duplicates follow D28: no new row, count +1, last-copied
    ; moved to now, latest source remembered. Returns {status, id, fp}.
    ;
    ; The fingerprint is computed from the TIDY form (docs/SPEC_v1.txt section 3,
    ; "Tidy rules") so that a copy with an added trailing newline is the same
    ; item. The stored bytes are always the original text, never the tidy form.
    ; The caller may pass opts.fp when it already hashed the tidy form.
    static Add(text, kind := "text", sourceApp := "", sourceTitle := "", opts := "") {
        ; An image has no text, so hashing its text would give every image the
        ; same fingerprint and collapse them into one card: two different
        ; screenshots became one row, and an "empty text" card became an image.
        ; The spec (§3 rule 5) says an image is compared by its picture data, so
        ; the caller must supply that fingerprint. Refusing is the only safe
        ; answer: this layer has never seen the bytes and cannot invent them.
        if (kind = "image" && !(IsObject(opts) && opts is Map && opts.Has("fp")))
            throw Error("Cards.Add needs opts.fp for an image: pass Hash.FingerprintBytes of the picture")
        fp := MapGet(opts, "fp", Kinds.FingerprintText(text, kind))
        isNew := SQLiteTest.InsertText(fp, text, MapGet(opts, "format", "text"), StrLen(text), MapGet(opts, "path", ""), MapGet(opts, "asFile", false))
        rows := SQLiteTest.Query("SELECT id FROM items WHERE fingerprint = ?", fp)
        if !rows.Length
            return {status: "error", id: 0, fp: fp}
        id := rows[1]["id"]
        if isNew {
            SQLiteTest.Query(
                "UPDATE items SET kind = ?, source_app = ?, source_title = ?,"
                . " first_copied = timestamp, copy_count = 1, pinned = 0,"
                . " html_blob = ?, image_path = ?, image_w = ?, image_h = ?"
                . " WHERE id = ?",
                kind, sourceApp, sourceTitle,
                MapGet(opts, "html", ""), MapGet(opts, "image_path", ""),
                MapGet(opts, "width", 0), MapGet(opts, "height", 0), id)
            return {status: "inserted", id: id, fp: fp}
        }
        SQLiteTest.Query(
            "UPDATE items SET copy_count = copy_count + 1,"
            . " source_app = ?, source_title = ? WHERE id = ?",
            sourceApp, sourceTitle, id)
        return {status: "refreshed", id: id, fp: fp}
    }

    ; ------------------------------------------------------------- pictures
    ; Stores one captured picture. The card carries the picture fingerprint, its
    ; size in bytes and its pixel dimensions. $imagePath is where the bytes live:
    ; a plaintext file on disk, or, for the sealed store, a sidecar reference the
    ; product resolves. This layer never reads or writes the picture itself.
    ;
    ; An image has no text, so hashing its (empty) text would give every picture
    ; the same fingerprint and collapse them into one card - the bug fixed earlier.
    ; The spec (§3 rule 5) compares images by their picture data, so the caller
    ; must supply that fingerprint; this layer has never seen the bytes.
    ;
    ; Returns the same {status, id, fp} shape as Add.
    static AddImage(fp, width, height, byteSize, imagePath := "",
        sourceApp := "", sourceTitle := "") {
        if (fp = "")
            throw Error("AddImage needs a picture fingerprint")
        opts := Map("fp", fp)
        opts["image_path"] := imagePath
        opts["width"] := width
        opts["height"] := height
        ; A one-line note is the row text for an image; it is never hashed and is
        ; never used for comparison. The fingerprint above is what identifies it.
        r := Cards.Add("[image] " width "x" height, "image", sourceApp, sourceTitle, opts)
        if (r.status = "inserted")
            SQLiteTest.Query("UPDATE items SET size = ? WHERE id = ?", byteSize, r.id)
        return r
    }

    ; ------------------------------------------------------------- reading
    ; Tab counts. One query for all kinds, no per-tab count.
    static Counts() {
        rows := SQLiteTest.Query("SELECT kind, COUNT(*) AS c FROM items GROUP BY kind")
        byKind := Map()
        total := 0
        for _, r in rows {
            k := (r["kind"] = "" ? "text" : r["kind"])
            byKind[k] := r["c"]
            total += r["c"]
        }
        return {total: total, byKind: byKind}
    }

    ; $sinceUs is an optional lower bound on timestamp (microseconds, wall clock).
    ; 0 or omitted means no time narrowing.
    static SearchCount(needle, kind := "", sinceUs := 0) {
        where := Cards._Where(needle, kind, sinceUs)
        rows := SQLiteTest.Query("SELECT COUNT(*) AS c FROM items " . where.sql, where.params*)
        return rows[1]["c"]
    }

    ; One page of rows, newest first, pinned first. $needle may be empty.
    ; Returns an array of maps with the fields the window draws.
    static Page(needle, kind, offset, limit, sinceUs := 0) {
        where := Cards._Where(needle, kind, sinceUs)
        sql := "SELECT id, kind, prefix, size, timestamp, source_app, source_title,"
            . " copy_count, pinned, image_path, image_w, image_h"
            . " FROM items " . where.sql
            . " ORDER BY pinned DESC, timestamp DESC, id DESC LIMIT ? OFFSET ?"
        params := where.params.Clone()
        params.Push(limit, offset)
        return SQLiteTest.Query(sql, params*)
    }

    ; Vague (OR) recall: any word suffices, ranked by how many words matched.
    ; Every kind is eligible when kind is "" or "all" (images included).
    static SearchCountVague(needle, kind := "", sinceUs := 0) {
        where := Cards._WhereVague(needle, kind, sinceUs)
        rows := SQLiteTest.Query("SELECT COUNT(*) AS c FROM items " . where.sql, where.params*)
        return rows[1]["c"]
    }

    static PageVague(needle, kind, offset, limit, sinceUs := 0) {
        where := Cards._WhereVague(needle, kind, sinceUs)
        scoreExpr := where.scoreSql
        sql := "SELECT id, kind, prefix, size, timestamp, source_app, source_title,"
            . " copy_count, pinned, image_path, image_w, image_h, " . scoreExpr . " AS match_score"
            . " FROM items " . where.sql
            . " ORDER BY match_score DESC, pinned DESC, timestamp DESC, id DESC LIMIT ? OFFSET ?"
        params := where.scoreParams.Clone()
        for _, p in where.params
            params.Push(p)
        params.Push(limit, offset)
        return SQLiteTest.Query(sql, params*)
    }

    static Full(id) {
        rows := SQLiteTest.Query(
            "SELECT id, text_content, fingerprint, kind, source_app, source_title,"
            . " size, timestamp, first_copied, copy_count, pinned, image_path,"
            . " image_w, image_h, path FROM items WHERE id = ?", id)
        return rows.Length ? rows[1] : 0
    }

    ; The text to show for a card. A big-text row keeps its bytes in a file and
    ; leaves text_content empty, so the file is the source when it is present.
    ; Anything unreadable falls back to the stored text: a missing payload must
    ; never blank a card that still has text.
    static ItemText(row) {
        if !IsObject(row)
            return ""
        p := (row.Has("path") && row["path"] != "") ? row["path"] : ""
        if (p != "" && FileExist(p)) {
            try {
                return FileRead(p, "UTF-8")
            } catch as e {
                ; fall through to stored text_content
            }
        }
        return row.Has("text_content") ? row["text_content"] : ""
    }

    ; ------------------------------------------------------------- mutating
    static TogglePin(id) {
        SQLiteTest.Query("UPDATE items SET pinned = 1 - pinned WHERE id = ?", id)
        rows := SQLiteTest.Query("SELECT pinned FROM items WHERE id = ?", id)
        return rows.Length ? rows[1]["pinned"] : 0
    }

    ; Delete one card. The card goes before its file (Addendum Decision C), so
    ; this only removes the row and returns the payload path for the caller to
    ; delete afterwards.
    static Delete(id) {
        rows := SQLiteTest.Query("SELECT image_path, path FROM items WHERE id = ?", id)
        payload := ""
        if rows.Length
            payload := rows[1]["image_path"] != "" ? rows[1]["image_path"] : rows[1]["path"]
        SQLiteTest.Exec("PRAGMA secure_delete = ON")
        SQLiteTest.Query("DELETE FROM items WHERE id = ?", id)
        changed := DllCall("sqlite3.dll\sqlite3_changes", "Ptr", SQLiteTest.db, "Int")
        SQLiteTest.Checkpoint()
        return {deleted: changed, payload: payload}
    }

    ; ------------------------------------------------------------- internals
    ; Builds the WHERE clause shared by Page and SearchCount so a count can never
    ; disagree with the rows it describes.
    ;
    ; Search rule (docs/SPEC_v1.txt section 5): every typed word must appear, in
    ; any order, capital letters ignored, and the source app / window title are
    ; part of the item so an image is findable by where it came from.
    ;   - Words are matched through the FTS index, which needs a sanitised
    ;     phrase list; punctuation that is not FTS syntax is neutralised there.
    ;   - The same words are also matched against source_app/source_title as
    ;     whole tokens (instr over space-padded lowercased text), so an item
    ;     with no text is still found by its origin.
    ; Whole-word metadata helpers (SPEC 17, 2026-12-27): source_app / source_title
    ; matched per whole token, never substring. One separator set shared
    ; by SQL normaliser and query-side normaliser below.
    static _MetaSepCodes() {
        return [9, 45, 95, 46, 44, 58, 59, 33, 63, 42, 40, 41, 91, 93, 123, 125, 34, 39, 47, 92, 64, 35, 38, 43, 61, 124, 60, 62, 126]
    }
    static _MetaExprSql() {
        e := "lower(IFNULL(source_app,'') || ' ' || IFNULL(source_title,''))"
        for code in Cards._MetaSepCodes()
            e := "replace(" . e . ", char(" . code . "), ' ')"
        return "(' ' || " . e . " || ' ')"
    }
    static _MetaWord(w) {
        s := w
        for code in Cards._MetaSepCodes()
            s := StrReplace(s, Chr(code), " ")
        s := RegExReplace(s, " {2,}", " ")
        return Trim(StrLower(s))
    }

    static _Where(needle, kind, sinceUs := 0) {
        params := []
        clauses := []
        n := Trim(RegExReplace(needle, "\s+", " "))
        if (n != "") {
            words := StrSplit(n, " ")
            parts := []
            metaExpr := Cards._MetaExprSql()
            for w in words {
                fts := SQLiteTest.SanitizeFTS5(w)
                nw := Cards._MetaWord(w)
                if (nw = "") {
                    parts.Push("(id IN (SELECT rowid FROM items_fts WHERE text_content MATCH ?))")
                    params.Push(fts)
                    continue
                }
                parts.Push("(id IN (SELECT rowid FROM items_fts WHERE text_content MATCH ?)"
                    . " OR instr(" . metaExpr . ", ?) > 0)")
                params.Push(fts, " " . nw . " ")
            }
            clauses.Push("(" . Cards._Join(parts, " AND ") . ")")
        }
        Cards._Filters(clauses, params, kind, sinceUs, false)
        sql := "WHERE (" . (clauses.Length ? Cards._Join(clauses, " AND ") : "1=1") . ")"
        return {sql: sql, params: params}
    }

    ; Shared kind + timestamp filters. A specific kind keeps to its own tab;
    ; kind "" or "all" adds no kind clause at all, so every kind - images
    ; included - appears in the All tab in exact and vague mode. $vague is
    ; still accepted for callers but no longer narrows the kind.
    static _Filters(clauses, params, kind, sinceUs, vague) {
        if (kind != "" && kind != "all") {
            clauses.Push("kind = ?")
            params.Push(kind)
        }
        if (sinceUs > 0) {
            clauses.Push("timestamp >= ?")
            params.Push(sinceUs)
        }
    }

    ; Vague (OR) recall WHERE builder.
    ;
    ; Stand-in embedding layer-3 recall: this is keyword OR-search, NOT semantic
    ; embedding. It is an approximation/ranking, not true semantic recall. Exact
    ; mode (_Where) is unchanged. OR semantics: any single typed word suffices
    ; instead of every word. Every kind is eligible when kind is "" or "all"
    ; (images included, matched through their note text and source app/title);
    ; a specific kind (a tab other than All) still restricts to that kind.
    static _WhereVague(needle, kind, sinceUs := 0) {
        params := []
        clauses := []
        scoreParams := []
        n := Trim(RegExReplace(needle, "\s+", " "))
        scoreSql := "0"
        if (n != "") {
            words := []
            seenW := Map()
            for w in StrSplit(n, " ") {
                if (Trim(w) = "")
                    continue
                key := StrLower(Trim(w))
                if (seenW.Has(key))
                    continue
                seenW[key] := true
                words.Push(Trim(w))
            }
            groups := []
            scoreTerms := []
            metaExpr := Cards._MetaExprSql()
            for w in words {
                fts := SQLiteTest.SanitizeFTS5(w)
                nw := Cards._MetaWord(w)
                if (nw = "") {
                    groups.Push("(id IN (SELECT rowid FROM items_fts WHERE text_content MATCH ?))")
                    scoreTerms.Push("CASE WHEN (id IN (SELECT rowid FROM items_fts WHERE text_content MATCH ?)) THEN 1 ELSE 0 END")
                    params.Push(fts)
                    scoreParams.Push(fts)
                    continue
                }
                meta := "instr(" . metaExpr . ", ?) > 0"
                groups.Push("(id IN (SELECT rowid FROM items_fts WHERE text_content MATCH ?) OR " . meta . ")")
                scoreTerms.Push("CASE WHEN (id IN (SELECT rowid FROM items_fts WHERE text_content MATCH ?) OR " . meta . ") THEN 1 ELSE 0 END")
                params.Push(fts, " " . nw . " ")
                scoreParams.Push(fts, " " . nw . " ")
            }
            clauses.Push("(" . Cards._Join(groups, " OR ") . ")")
            scoreSql := "(" . Cards._Join(scoreTerms, " + ") . ")"
        }
        Cards._Filters(clauses, params, kind, sinceUs, true)
        sql := "WHERE " . (clauses.Length ? Cards._Join(clauses, " AND ") : "1=1")
        return {sql: sql, params: params, scoreSql: scoreSql, scoreParams: scoreParams}
    }

    static _Join(arr, sep) {
        s := ""
        for _, v in arr
            s .= (s = "" ? "" : sep) . v
        return s
    }
}

MapGet(m, k, d) {
    if IsObject(m) && m is Map && m.Has(k)
        return m[k]
    return d
}

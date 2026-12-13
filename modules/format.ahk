; modules/format.ahk
; How one history row and the preview pane are turned into text.
;
; Source of truth: docs/SPEC_v1.txt section 5 ("The window").
;   "Each row: kind, source app, how long ago, x3 if copied more than once, a
;    star if pinned. Text rows show the first 2 lines, then '... +N lines, size'.
;    ... An image row has no text, so its first line is [IMAGE] and the date and
;    time. Its second line shows the source app, the size in pixels and the size
;    in MB. An image note (too large to save) looks the same with [IMAGE NOTE]."
;   The preview pane shows "the first 30 lines of the selected item, or the
;    picture."
;
; This file is pure: it takes a row map and returns strings. No clipboard, no
; database, no window. Everything here is testable with synthetic rows.

class Fmt {
    ; Width at which a single line is cut for display. The full text is still in
    ; the database; only the row label is shortened.
    static maxLine := 100

    static Ago(timestampUs, nowUs) {
        if (timestampUs = "" || timestampUs <= 0)
            return ""
        d := nowUs - timestampUs
        if (d < 0)
            d := 0
        s := d // 1000000
        if (s < 5)
            return "just now"
        if (s < 60)
            return s . "s ago"
        m := s // 60
        if (m < 60)
            return m . "m ago"
        h := m // 60
        if (h < 24)
            return h . "h ago"
        days := h // 24
        if (days < 7)
            return days . "d ago"
        return Fmt.DateTime(timestampUs)
    }

    ; Local wall-clock "YYYY-MM-DD HH:MM" from stored Unix microseconds.
    ; Stored timestamps are UTC epoch microseconds; the row must show the same
    ; clock the user saw, so the value is converted to local time via Win32
    ; rather than by a hand-rolled offset (which breaks across DST).
    static DateTime(timestampUs) {
        if (timestampUs = "" || timestampUs <= 0)
            return ""
        ; Unix microseconds -> FILETIME (100 ns units since 1601-01-01 UTC).
        ft := Buffer(8, 0)
        NumPut("Int64", timestampUs * 10 + 116444736000000000, ft, 0)
        lft := Buffer(8, 0)
        if !DllCall("kernel32.dll\FileTimeToLocalFileTime", "Ptr", ft, "Ptr", lft, "Int")
            return ""
        st := Buffer(16, 0)   ; SYSTEMTIME: 8 WORDs
        if !DllCall("kernel32.dll\FileTimeToSystemTime", "Ptr", lft, "Ptr", st, "Int")
            return ""
        return Format("{:04d}-{:02d}-{:02d} {:02d}:{:02d}",
            NumGet(st, 0, "UShort"), NumGet(st, 2, "UShort"), NumGet(st, 6, "UShort"),
            NumGet(st, 8, "UShort"), NumGet(st, 10, "UShort"))
    }

    static Size(bytes) {
        if (bytes = "" || bytes < 0)
            bytes := 0
        if (bytes < 1024)
            return bytes . " B"
        if (bytes < 1024 * 1024)
            return Format("{:.1f} KB", bytes / 1024)
        return Format("{:.1f} MB", bytes / 1024 / 1024)
    }

    ; The label in the first list column: the kind, or a marker for pictures.
    static KindLabel(row) {
        k := row.Has("kind") ? row["kind"] : ""
        if (k = "")
            k := "text"
        if (k = "image") {
            ; Spec: an image note (too large to save) uses the same shape.
            if (row.Has("image_path") && row["image_path"] = "")
                return "[IMAGE NOTE]"
            return "[IMAGE]"
        }
        return k
    }

    ; First list column text after the kind: the item itself, abbreviated.
    ; Text-ish rows show their first line. Images show the date and time,
    ; because they have no text.
    static Title(row, nowUs := 0) {
        k := row.Has("kind") ? row["kind"] : "text"
        if (k = "image")
            return Fmt.DateTime(row["timestamp"])
        line := Fmt._FirstMeaningfulLine(row["prefix"])
        if (line = "")
            line := "(empty)"
        return Fmt.Cut(line, Fmt.maxLine)
    }

    ; Second line of the row: what the item is, in the shape the spec describes.
    static Detail(row) {
        k := row.Has("kind") ? row["kind"] : "text"
        parts := []
        app := row.Has("source_app") ? row["source_app"] : ""
        if (app != "")
            parts.Push(app)
        if (k = "image") {
            w := row.Has("image_w") ? row["image_w"] : 0
            h := row.Has("image_h") ? row["image_h"] : 0
            if (w > 0 && h > 0)
                parts.Push(w . "x" . h)
            parts.Push(Fmt.Size(row["size"]))
        } else {
            total := Fmt._LineCount(row["prefix"])
            if (total > 2)
                parts.Push("... +" . (total - 1) . " lines")
            parts.Push(Fmt.Size(row["size"]))
        }
        n := row.Has("copy_count") ? row["copy_count"] : 1
        if (n > 1)
            parts.Push("x" . n)
        if (row.Has("pinned") && row["pinned"] = 1)
            parts.Push("*")
        return Fmt._Join(parts, "  ")
    }

    ; The preview pane: first 30 lines of the item, or a picture placeholder.
    static Preview(row, fullText, previewLines := 30) {
        k := row.Has("kind") ? row["kind"] : "text"
        if (k = "image") {
            w := row.Has("image_w") ? row["image_w"] : 0
            h := row.Has("image_h") ? row["image_h"] : 0
            p := row.Has("image_path") ? row["image_path"] : ""
            head := p = "" ? "[IMAGE NOTE] too large to save" : "[IMAGE] " . p
            return head . "`n" . (w . "x" . h) . "  " . Fmt.Size(row["size"])
        }
        if (fullText = "")
            return "(empty)"
        lines := StrSplit(Fmt._Norm(fullText), "`n", , -1)
        shown := ""
        Loop Min(lines.Length, previewLines) {
            shown .= (A_Index = 1 ? "" : "`n") . lines[A_Index]
        }
        rest := lines.Length - previewLines
        if (rest > 0)
            shown .= "`n... +" . rest . " more lines"
        return shown
    }

    ; ------------------------------------------------------------- internals
    static Cut(s, n) {
        if (StrLen(s) <= n)
            return s
        return SubStr(s, 1, n - 1) . "…"
    }

    static _Norm(t) {
        return StrReplace(StrReplace(t, "`r`n", "`n"), "`r", "`n")
    }

    ; The stored prefix is the first 100 KB of the text; a row label must never
    ; depend on text beyond it.
    static _FirstMeaningfulLine(prefix) {
        if (prefix = "")
            return ""
        for line in StrSplit(Fmt._Norm(prefix), "`n", , -1) {
            t := RTrim(line, " `t")
            if (Trim(t) != "")
                return t
        }
        return ""
    }

    static _LineCount(prefix) {
        if (prefix = "")
            return 1
        return StrSplit(Fmt._Norm(prefix), "`n", , -1).Length
    }

    static _Join(arr, sep) {
        s := ""
        for _, v in arr
            s .= (s = "" ? "" : sep) . v
        return s
    }
}

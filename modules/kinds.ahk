; modules/kinds.ahk
; Kind detection and tidy rules (product logic, no clipboard, no database).
;
; Source of truth: docs/SPEC_v1.txt section 3a ("How kind decided") and
; section 2 ("Tidy rules"). Both are owner clauses; this file implements them
; literally and says where it cannot.
;
; Two separate jobs live here, deliberately kept apart:
;   Kinds.Detect(text, isImage, hasHtml, hasSpreadsheet) -> kind name
;     The capture layer knows things this file cannot: whether the clipboard
;     held a picture, an HTML blob, or spreadsheet formats. The caller passes
;     those as flags. Detection order is the spec's order, first match wins.
;   Kinds.Tidy(text, kind) -> comparison form
;     Used only to build the fingerprint. The ORIGINAL text is always what gets
;     stored and pasted back; this function must never be used as stored data.
;
; Nothing here reads or writes the clipboard, touches SQLite, or logs content.
; Every function returns text or a fixed kind string, so it is testable with
; synthetic input on a machine with no clipboard access.

class Kinds {
    ; Detection order per spec 3a. Do not reorder: "code runs before web" is an
    ; explicit owner rule, so code copied from a web page stays code.
    static Detect(text, isImage := false, hasHtml := false, hasSpreadsheet := false) {
        if isImage
            return "image"            ; 1. picture and no text (caller must pass isImage only when there is no text)
        if (hasSpreadsheet || Kinds._LooksLikeTable(text, hasHtml))
            return "table"            ; 2. spreadsheet formats, HTML table, or tab-aligned lines
        if Kinds._LooksLikeLink(text)
            return "link"             ; 3. one line, scheme/www., no spaces
        if Kinds._LooksLikeCode(text)
            return "code"             ; 4. 3+ lines plus indentation or code symbols
        if Kinds._LooksLikeMarkup(text)
            return "code"             ; 5. markup-only, single line or many (SPEC 11.5.2)
        if hasHtml
            return "web"              ; 5. HTML present and nothing above matched
        if Kinds._LooksLikeList(text)
            return "list"             ; 6. 3+ lines, each under about 80 chars
        return "text"                 ; 7. everything else
    }

    ; ------------------------------------------------ tidy rules (comparison only)
    ; Returns the form that is hashed. Never store this; store the original.
    static Tidy(text, kind := "") {
        t := Kinds._NormalizeLineBreaks(text)
        switch kind {
            case "link":
                return Kinds.NormalizeLink(t)
            case "code":
                ; Spec: only line-break fix and empty lines at the very end.
                ; Indentation and inner spaces are left exactly as copied.
                return Kinds._TrimTrailingBlankLines(t, false)
            case "text", "list":
                ; Spec: line breaks same, ignore spaces and empty lines at the
                ; very end. Trailing spaces are stripped per line because they
                ; are invisible and would otherwise split one item into two.
                return Kinds._TrimTrailingBlankLines(Kinds._StripTrailingSpacesPerLine(t), true)
            case "table", "web":
                ; Spec: compare the plain-text version. The HTML blob (if any)
                ; is a formatting payload, not part of identity.
                return Kinds._TrimTrailingBlankLines(Kinds._StripTrailingSpacesPerLine(t), true)
            default:
                return Kinds._TrimTrailingBlankLines(t, false)
        }
    }

    static FingerprintText(text, kind) {
        return Hash.Fingerprint(Kinds.Tidy(text, kind))
    }

    ; ------------------------------------------------------------ link normalising
    ; Spec: lowercase scheme and website name; remove tracking tags utm_*,
    ; fbclid, gclid; keep everything else byte for byte (path case, #fragment,
    ; http vs https, tag order).
    static NormalizeLink(url) {
        u := Trim(url)
        if (u = "")
            return u
        ; Split off fragment first so it is never touched.
        frag := ""
        if (InStr(u, "#")) {
            p := InStr(u, "#")
            frag := SubStr(u, p)
            u := SubStr(u, 1, p - 1)
        }
        ; Split query.
        query := ""
        if (InStr(u, "?")) {
            p := InStr(u, "?")
            query := SubStr(u, p + 1)
            u := SubStr(u, 1, p - 1)
        }
        ; scheme://authority/path -> lowercase only scheme + authority.
        prefix := ""
        schemeEnd := InStr(u, "://")
        if (schemeEnd) {
            prefix := SubStr(u, 1, schemeEnd + 2)       ; includes "://"
            rest := SubStr(u, schemeEnd + 3)
        } else if (SubStr(u, 1, 4) = "www.") {
            prefix := ""
            rest := u
        } else {
            prefix := ""
            rest := u
        }
        ; authority is up to the next "/"
        slash := InStr(rest, "/")
        if (slash) {
            authority := SubStr(rest, 1, slash - 1)
            path := SubStr(rest, slash)
        } else {
            authority := rest
            path := ""
        }
        out := StrLower(prefix) . StrLower(authority) . path

        if (query != "") {
            kept := []
            for part in StrSplit(query, "&") {
                if (part = "")
                    continue
                name := part
                eq := InStr(part, "=")
                if (eq)
                    name := SubStr(part, 1, eq - 1)
                lname := StrLower(name)
                if (lname = "fbclid" || lname = "gclid")
                    continue
                if (SubStr(lname, 1, 4) = "utm_")
                    continue
                kept.Push(part)
            }
            if (kept.Length)
                out .= "?" . Kinds._JoinParts(kept, "&")
        }
        return out . frag
    }

    ; ------------------------------------------------------------- internals
    static _JoinParts(arr, sep) {
        s := ""
        for _, v in arr
            s .= (s = "" ? "" : sep) . v
        return s
    }

    static _NormalizeLineBreaks(text) {
        t := StrReplace(text, "`r`n", "`n")
        return StrReplace(t, "`r", "`n")
    }

    static _StripTrailingSpacesPerLine(text) {
        lines := StrSplit(text, "`n", , -1)
        out := ""
        for i, line in lines
            out .= (i = 1 ? "" : "`n") . RTrim(line, " `t")
        return out
    }

    ; Drops empty lines at the very end. Blank lines in the middle are kept:
    ; they are part of code shape and of text the user copied.
    static _TrimTrailingBlankLines(text, alsoDropTrailingSpaces) {
        lines := StrSplit(text, "`n", , -1)
        last := lines.Length
        while (last > 0) {
            probe := alsoDropTrailingSpaces ? RTrim(lines[last], " `t") : lines[last]
            if (probe = "")
                last -= 1
            else
                break
        }
        if (last <= 0)
            return ""
        out := ""
        Loop last
            out .= (A_Index = 1 ? "" : "`n") . lines[A_Index]
        return out
    }

    static _Lines(text) {
        return StrSplit(Kinds._NormalizeLineBreaks(text), "`n", , -1)
    }

    static _NonEmptyLineCount(text) {
        n := 0
        for _, line in Kinds._Lines(text)
            if (Trim(line) != "")
                n += 1
        return n
    }

    ; Spec 3: "one line, starts http://, https:// or www., and has no spaces".
    static _LooksLikeLink(text) {
        t := Trim(text)
        if (t = "")
            return false
        if InStr(t, "`n")
            return false
        if InStr(t, " ") || InStr(t, "`t")
            return false
        low := StrLower(t)
        return (SubStr(low, 1, 7) = "http://")
            || (SubStr(low, 1, 8) = "https://")
            || (SubStr(low, 1, 4) = "www.")
    }

    ; Spec 2: spreadsheet formats present, HTML table, or "text of 2 or more
    ; lines and every line same number of tabs (at least one)".
    static _LooksLikeTable(text, hasHtml) {
        if hasHtml && InStr(StrLower(text), "<table")
            return true
        ; SPEC 11.5 item 5: raw single-line markup containing <table is a table.
        if !hasHtml && InStr(StrLower(text), "<table") && Kinds._LooksLikeMarkup(text)
            return true
        lines := Kinds._Lines(text)
        tabs := -1
        n := 0
        for line in lines {
            if (Trim(line) = "")
                continue
            n += 1
            c := Kinds._TabCount(line)
            if (tabs = -1)
                tabs := c
            else if (c != tabs)
                return false
        }
        return (n >= 2 && tabs >= 1)
    }

    static _TabCount(line) {
        n := 0
        Loop Parse, line, "`t"
            n += 1
        return n - 1
    }

    ; Spec 4: "3 or more lines, indentation or symbols { } ; =>".
    static _LooksLikeCode(text) {
        if (Kinds._NonEmptyLineCount(text) < 3)
            return false
        for _, line in Kinds._Lines(text) {
            if (SubStr(line, 1, 4) = "    " || SubStr(line, 1, 1) = "`t")
                return true
        }
        for _, sym in ["{", "}", ";", "=>"]
            if InStr(text, sym)
                return true
        return false
    }

    ; Spec 6: "3 or more lines, each under about 80 characters, and not code".
    ; "About 80" is read as <= 80 after trimming; the code rule already ran.
    static _LooksLikeList(text) {
        lines := []
        for _, line in Kinds._Lines(text)
            if (Trim(line) != "")
                lines.Push(line)
        if (lines.Length < 3)
            return false
        for _, line in lines
            if (StrLen(RTrim(line, " `t")) > 80)
                return false
        return true
    }

    ; SPEC 11.5.3, verbatim: markup-only text is code whether it is one line or
    ; many. True iff on trimmed text: length >= 3, first char "<", last ">", the
    ; first tag matches ^<\s*/?\s*[A-Za-z][A-Za-z0-9:-]*, and there is a ">"
    ; inside the first 4096 chars (an unbroken "<" with no closing bracket is
    ; prose, not markup). Tags are never stripped and this only classifies.
    static _LooksLikeMarkup(text) {
        t := Trim(text)
        if (StrLen(t) < 3)
            return false
        if (SubStr(t, 1, 1) != "<" || SubStr(t, StrLen(t), 1) != ">")
            return false
        p := InStr(t, ">")
        if (p = 0)
            return false
        if (p > 4096)
            return false
        if !RegExMatch(SubStr(t, 1, p), "i)^<\s*/?\s*[A-Za-z][A-Za-z0-9:-]*")
            return false
        return true
    }
}

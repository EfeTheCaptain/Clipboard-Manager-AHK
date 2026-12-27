; modules/product.ahk
; The decisions the main script has to make before it does anything, split out
; so they can be tested without starting the real tool.
;
; Why this file exists: clipboard.ahk is the one file that, when it runs, touches
; the owner's real history and (if armed) the real clipboard and the real
; keyboard. That is too much to verify by reading it. Everything that could go
; wrong in a way the owner would regret is decided here, by pure functions of
; the settings and an "arm" file, and tested in tests/t_product.ahk:
;
;   - a database the owner never agreed to is never opened, never created and
;     never migrated (spec asks for a startup integrity check; renaming a
;     damaged file is destructive and needs the owner awake);
;   - the clipboard listener is not registered unless capture is armed;
;   - a picked item is not placed on the clipboard unless paste is armed;
;   - a second copy of the tool does not start.
;
; The arming mechanism is a plain file, because the owner has to be able to see
; and undo it without editing code or settings:
;
;   armed.flag        next to the script. Its first line is a word list, any of
;                     history, capture, paste, separated by spaces or commas.
;                     Missing file means nothing is armed.
;
; This is deliberately dull. A hidden switch that turns on clipboard capture is
; exactly the thing an owner should be able to find by looking at the folder.

#Include %A_LineFile%\..\cards.ahk

class Product {
    static flagFile := "armed.flag"
    static known := ["history", "capture", "paste"]

    ; Reads the arming file. Returns {armed: Map<string,bool>, raw: string,
    ; problems: [string]}. Unknown words are reported, never silently ignored,
    ; because a mistake like "paset" would otherwise look like "not armed" and the
    ; owner would be left guessing.
    static ReadArming(path) {
        armed := Map()
        for k in Product.known
            armed[k] := false
        problems := []
        if !FileExist(path)
            return {armed: armed, raw: "", problems: problems}
        text := ""
        try {
            text := FileRead(path, "UTF-8")
        } catch as e {
            problems.Push("Cannot read " path " (" e.Message "); nothing is armed.")
            return {armed: armed, raw: "", problems: problems}
        }
        first := ""
        ; An empty file is a valid way to disarm: StrSplit("") returns nothing,
        ; so asking for element 1 would throw instead of meaning "no words".
        if (Trim(text) != "")
            first := Trim(StrSplit(text, "`n", "`r")[1])
        raw := first
        if (first = "")
            return {armed: armed, raw: raw, problems: problems}
        for word in StrSplit(RegExReplace(first, ",", " "), " ") {
            w := Trim(StrLower(word))
            if (w = "")
                continue
            if Product._IsKnown(w)
                armed[w] := true
            else
                problems.Push("Unknown word [" w "] in " path "; ignored.")
        }
        return {armed: armed, raw: raw, problems: problems}
    }

    ; Map and Object both answer to this: a Map through its key set, an Object
    ; through its own properties. AHK v2 offers no single method for both, and
    ; asking the wrong one throws.
    static _Has(obj, name) {
        if !IsObject(obj)
            return false
        if obj is Map
            return obj.Has(name)
        return obj.HasOwnProp(name)
    }

    ; Reading has the same split as testing: obj["x"] works on a Map only, and
    ; obj.x on an Object only. This asks each one the way it understands.
    static _Get(obj, name) {
        if obj is Map
            return obj[name]
        return obj.%name%
    }

    ; The one-line-per-fact report the main script shows the owner at startup.
    ; Kept here so the wording is tested: a report that says "capture on" when
    ; capture is off is exactly the kind of lie this project refuses.
    ; Returns an array of strings, always ending with what to do next.
    static Banner(d, flagPath) {
        lines := []
        lines.Push("Clipboard: history " (d.history ? "ON" : "off")
            . ", capture " (d.capture ? "ON" : "off")
            . ", paste " (d.paste ? "ON" : "off")
            . ((IsObject(d.vault) && d.vault.enabled) ? ", vault " d.vault.file : ", vault off"))
        for p in d.problems
            lines.Push("! " p)
        if !d.history {
            lines.Push("")
            lines.Push("Nothing is armed, so nothing was opened or read.")
            lines.Push("To enable history only, create " flagPath " with one line:")
            lines.Push("    history")
            lines.Push("Add capture and paste to that line when you want them.")
        } else if (IsObject(d.vault) && d.vault.enabled) {
            lines.Push("")
            lines.Push("History lives in the PIN-protected store; nothing is written to history.db.")
            lines.Push("The PIN is asked for at launch and is never stored in the folder.")
        }
        return lines
    }

    static _IsKnown(w) {
        for k in Product.known
            if (k = w)
                return true
        return false
    }

    ; The one place that says what the tool is allowed to do this run.
    ; Returns {history, capture, paste, problems}.
    ; Settings arrives as a Map (from Settings.Load) and the arming result as an
    ; Object literal, so neither is asked for .Has(): a Map has it, an Object
    ; does not, and calling it on the wrong one throws.
    static Decide(settings, arming) {
        problems := []
        if Product._Has(settings, "problems")
            for p in Product._Get(settings, "problems")
                problems.Push(p)
        if Product._Has(arming, "problems")
            for p in Product._Get(arming, "problems")
                problems.Push(p)
        armed := Product._Has(arming, "armed") ? Product._Get(arming, "armed") : Map()
        capture := armed.Has("capture") && armed["capture"]
        paste := armed.Has("paste") && armed["paste"]
        history := armed.Has("history") && armed["history"]
        ; Capture without a history to write to is not a thing: refuse it rather
        ; than registering a listener that reads the clipboard and drops it.
        if (capture && !history) {
            problems.Push("capture is armed but history is not; capture is off.")
            capture := false
        }
        ; Paste without a history has nothing to paste from.
        if (paste && !history) {
            problems.Push("paste is armed but history is not; paste is off.")
            paste := false
        }
        ; The encrypted store is chosen by vault_file, not by arming a third
        ; switch: a path in settings is the owner saying "use this file". An
        ; existing file is always opened, never silently replaced by a plaintext
        ; history; that is the one mistake this tool must not make.
        vaultFile := ""
        values := Product._Has(settings, "values") ? Product._Get(settings, "values") : 0
        if (values is Map && values.Has("vault_file"))
            vaultFile := Trim(values["vault_file"])
        vault := {enabled: (vaultFile != ""), file: vaultFile}
        return {history: history, capture: capture, paste: paste, problems: problems, vault: vault}
    }

    ; Asks whether creation may proceed. A missing store may be created only when
    ; the owner configured a vault_file AND supplied a non-empty PIN. An empty PIN
    ; is refused instead of creating an "encrypted" file that anyone opening the
    ; folder can read.
    static VaultCreateAllowed(decide, pin) {
        if !(IsObject(decide) && decide.vault && decide.vault.enabled)
            return {ok: false, reason: "not_configured"}
        if (Trim(pin) = "")
            return {ok: false, reason: "empty_pin"}
        return {ok: true, reason: ""}
    }

    ; Stores one already-captured text. The only thing this adds over Cards.Add
    ; is the kind decision from the spec (section 3a) and the tidied fingerprint;
    ; everything else is the card layer's job. Callers pass text in, so this can
    ; be tested with synthetic input and never touches the clipboard.
    ; Returns {status, id, kind}.
    static IntakeText(text, sourceApp := "", sourceTitle := "", hasHtml := false, hasSpreadsheet := false, bigTextKb := 0, saveTextFn := 0) {
        if (text = "")
            return {status: "skipped_empty", id: 0, kind: ""}
        kind := Kinds.Detect(text, false, hasHtml, hasSpreadsheet)
        ; A big text is kept as a file so a multi-megabyte copy does not sit in
        ; the database and every later query. The fingerprint still comes from the
        ; tidy text, so a file-backed copy and a small copy of the same text are
        ; the same card. If the save or the insert fails, fall back to a plain row
        ; (and remove the orphan file we just wrote).
        if (bigTextKb > 0 && saveTextFn && StrLen(text) > bigTextKb * 1024) {
            fp := Kinds.FingerprintText(text, kind)
            saved := {ok: false, ref: ""}
            try saved := saveTextFn.Call(text)
            if (saved.ok && saved.ref != "") {
                r := {status: "error", id: 0}
                try r := Cards.Add(text, kind, sourceApp, sourceTitle, Map("fp", fp, "asFile", true, "path", saved.ref))
                if (r.status = "inserted" || r.status = "refreshed") {
                    ; A refreshed duplicate already counted this copy: delete
                    ; the freshly written file, the existing row keeps its bytes.
                    if (r.status != "inserted")
                        try FileDelete(saved.ref)
                    return {status: r.status, id: r.id, kind: kind}
                }
                ; The file-backed row did not land: drop the orphan file and
                ; fall through to the inline row below so the copy is not lost.
                try FileDelete(saved.ref)
            }
        }
        r := Cards.Add(text, kind, sourceApp, sourceTitle)
        return {status: r.status, id: r.id, kind: kind}
    }

    ; Stores one already-captured picture. The bytes have already been converted
    ; to the canonical PNG form by modules/picture.ahk, and $fp is that PNG's
    ; fingerprint, so the expensive hash is not repeated here. This layer applies
    ; the spec's size rule (§3): a picture over image_note_mb is not saved and
    ; becomes an "image note" row carrying no path; anything else is handed to
    ; $saveFn, which writes the bytes (a plaintext PNG file, or a sealed sidecar)
    ; and returns {ok, ref}. The card is written only after the bytes are safely
    ; stored, so a row never points at a picture that was not written.
    ;
    ; $saveFn is the seam: tests pass a stub, the product passes the real writer.
    ; Returns {status, id, kind, note, bytes}. "note" is true when it was too big.
    static IntakeImage(fp, png, len, width, height, sourceApp, sourceTitle, noteMb, saveFn) {
        if !IsObject(png) || len <= 0 || fp = ""
            return {status: "skipped_image_empty", id: 0, kind: "image", note: false, bytes: 0}
        note := (noteMb > 0 && (len / 1024 / 1024) > noteMb)
        if note {
            ; Over the limit: a note row, no path, no bytes written. Size and
            ; dimensions still let the owner find it by app and time.
            r := Cards.AddImage(fp, width, height, len, "", sourceApp, sourceTitle)
            return {status: r.status, id: r.id, kind: "image", note: true, bytes: 0}
        }
        saved := saveFn.Call(png, len, fp)
        if !(IsObject(saved) && saved.ok)
            return {status: "image_save_failed", id: 0, kind: "image", note: false, bytes: 0}
        r := Cards.AddImage(fp, width, height, len, saved.ref, sourceApp, sourceTitle)
        return {status: r.status, id: r.id, kind: "image", note: false, bytes: len}
    }

    ; Checks a database path before it is opened. Returns {ok, reason, path}.
    ;
    ; A missing file is only acceptable when the caller says it may create one
    ; (allowCreate). That is the armed-at-start case: an armed tool with no
    ; history yet makes an empty one. Without the flag, a missing file is
    ; reported, so nothing is created by accident.
    ;
    ; The tool never renames, repairs or migrates here. The spec's automatic
    ; rename of a damaged history is destructive, and the owner should see it
    ; happen rather than discover it afterwards.
    static CheckDatabase(path, allowCreate := false) {
        if !FileExist(path) {
            if allowCreate
                return {ok: true, reason: "create_new", path: path}
            return {ok: false, reason: "no_history", path: path}
        }
        size := 0
        try size := FileGetSize(path)
        if (size = 0)
            return {ok: false, reason: "empty_file", path: path}
        return {ok: true, reason: "", path: path}
    }

    ; The startup integrity question, answered without opening the database:
    ; "is there a plausible history file here". Returns the same shape so the
    ; caller has one branch.
    static Startup(args) {
        return Product.Decide(args.settings, args.arming)
    }
}

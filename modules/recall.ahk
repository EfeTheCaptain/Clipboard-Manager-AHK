; modules/recall.ahk
; Turning a picked card back into something that can be pasted.
;
; Why this file exists: modules/picker.ahk calls back with a card id and hides.
; Nothing in the project took that id any further, so the window could show a
; history and do nothing with it. This layer answers the three questions the
; callback actually raises:
;   1. what is on the card, in a form another program can receive?
;   2. is that form something this build can put on the clipboard yet?
;   3. what bookkeeping does the card need once it has been used?
;
; Source of truth: docs/SPEC_v1.txt line 99 — "Enter: close window, put item on
; clipboard, send Ctrl+V"; "Count and time update after paste."
;
; What this file deliberately does NOT do:
;   - It does not write the clipboard unless a caller has armed it with a writer
;     function. Loading this module arms nothing, so a test, a probe or a future
;     wiring mistake cannot silently overwrite what the owner copied. Placing
;     text is a decision this file makes; the write itself is the caller's.
;   - It does not send keys. Auto-paste is modules/paste.ahk's decision, and it
;     needs a target window that has already been chosen.
;   - It does not restore images by itself. An image card carries the reference
;     its PNG was saved under (a plaintext file, or, in vault mode, a sealed
;     sidecar id), and that reference is only turned back into bytes by a loader
;     the caller supplies through ArmImages. Without one, a picture is refused by
;     name rather than faked.
;
; Honest limits:
;   - Setting the clipboard to plain text gives up every other clipboard format
;     the original copy carried (HTML, a file list). That is the trade a "paste
;     as plain text" tool makes; it is not a faithful restore and is not called
;     one here.

#Include %A_LineFile%\..\cards.ahk

class Recall {
    ; 0 means "no writer armed"; nothing can reach the clipboard in that state.
    static writer := 0
    static richWriter := 0    ; optional rich (CF_HTML) writer armed via Arm(writer, richWriter)
    static imageLoader := 0   ; ref -> {ok, png, len}; reads stored picture bytes
    static imageWriter := 0   ; (png, len) -> puts picture bytes on the clipboard
    static placed := 0        ; diagnostic count of calls that wrote the clipboard

    ; Arms placing. $writer receives exactly one string and is responsible for
    ; the clipboard write; the product passes a function that assigns A_Clipboard.
    static Arm(writer, richWriter := 0) {
        if !IsObject(writer)
            throw Error("Recall.Arm needs a callable writer")
        if (richWriter != 0 && !IsObject(richWriter))
            throw Error("Recall.Arm needs a callable rich writer")
        Recall.writer := writer
        Recall.richWriter := richWriter
    }

    ; Arms picture placing separately, because a picture is bytes and a text
    ; writer takes a string. $loader turns the card's stored reference into PNG
    ; bytes (a sealed sidecar or a plaintext file); $writer puts those bytes on the
    ; clipboard. With either missing, an image is refused rather than faked.
    static ArmImages(loader, writer) {
        if !(IsObject(loader) && IsObject(writer))
            throw Error("Recall.ArmImages needs a loader and a writer")
        Recall.imageLoader := loader
        Recall.imageWriter := writer
    }

    static Disarm() {
        Recall.writer := 0
        Recall.richWriter := 0
        Recall.imageLoader := 0
        Recall.imageWriter := 0
    }

    ; ------------------------------------------------------------- reading
    ; What a card holds, decided from the row alone, so the rule can be tested
    ; without a database, a window or a clipboard.
    ;   "gone"  - the row is not there any more (deleted while the window was open)
    ;   "image" - picture bytes; this build cannot put them back yet
    ;   "empty" - a text card with no text, which can only be damage
    ;   "text"  - plain text, ready to place
    static Decide(full) {
        if !IsObject(full)
            return "gone"
        if (MapGet(full, "kind", "") = "image")
            return "image"
        ; An image note (too large to save) has kind "image" and no path; it is
        ; still an image, and _PlaceImage refuses it by name rather than placing
        ; an empty text card.
        if (Trim(MapGet(full, "text_content", "")) = "")
            return "empty"
        return "text"
    }

    ; Reads the card and returns the payload without touching anything.
    ; {ok, status, text, imagePath, id}
    static Payload(id) {
        full := Cards.Full(id)
        status := Recall.Decide(full)
        return {
            ok: status = "text",
            status: status,
            text: (status = "text") ? full["text_content"] : "",
            imagePath: (status = "image" && full.Has("image_path")) ? full["image_path"] : "",
            kind: (IsObject(full) && full is Map) ? MapGet(full, "kind", "") : "",
            id: id
        }
    }

    ; ------------------------------------------------------------- placing
    ; Puts a payload where the target application can receive it. Returns
    ; {placed, reason}. Every refusal names itself: a caller that reports
    ; "pasted" on a refusal is the failure this shape is meant to prevent.
    static Place(payload) {
        status := IsObject(payload) ? payload.status : "gone"
        if (status = "gone")
            return {placed: false, reason: "item_gone"}
        if (status = "empty")
            return {placed: false, reason: "empty_item"}
        if (status = "image")
            return Recall._PlaceImage(payload)
        if !Recall.writer
            return {placed: false, reason: "clipboard_not_armed"}
        kind := IsObject(payload) && payload.HasProp("kind") ? payload.kind : ""
        if (Recall.richWriter && (kind = "code" || kind = "table")) {
            res := 0
            try res := Recall.richWriter.Call(payload.text)
            catch
                return {placed: false, reason: "rich_write_failed"}
            ; PlaceBoth never throws: returns {placed, reason}. A rich write that
            ; failed to reach the clipboard must NOT be reported placed.
            if (IsObject(res) && res.HasProp("placed") && !res.placed)
                return {placed: false, reason: (res.HasProp("reason") && res.reason != "") ? res.reason : "rich_write_failed"}
            Recall.placed++
            return {placed: true, reason: ""}
        }
        Recall.writer.Call(payload.text)
        Recall.placed++
        return {placed: true, reason: ""}
    }

    ; A picture needs bytes, not a string. The card's stored reference is handed
    ; to the loader, and the resulting PNG bytes to the image writer. Refusals
    ; stay distinct and named: a note row with no reference (image_note), no
    ; loader/writer armed (image_not_armed), a reference the loader cannot read
    ; (image_unreadable), and a writer that fails to reach the clipboard
    ; (image_write_failed). Each is a refusal, never a crash in a paste.
    static _PlaceImage(payload) {
        ; payload is an Object literal (from Payload), not a Map: MapGet would
        ; silently return the default and every image would look like a note.
        ref := (IsObject(payload) && payload.HasProp("imagePath")) ? payload.imagePath : ""
        if (ref = "")
            return {placed: false, reason: "image_note"}
        if !(Recall.imageLoader && Recall.imageWriter)
            return {placed: false, reason: "image_not_armed"}
        ; A loader reads a file or decrypts a payload, so it can fail. A damaged
        ; record is a refusal with a name, not a crash in the middle of a paste.
        try loaded := Recall.imageLoader.Call(ref)
        catch
            return {placed: false, reason: "image_unreadable"}
        if !(IsObject(loaded) && loaded.ok)
            return {placed: false, reason: "image_unreadable"}
        ; The writer talks to GDI+ and the clipboard, so it can fail. A throw there
        ; is a refusal, not a crash: nothing typed into another application should
        ; end in a dialog.
        try Recall.imageWriter.Call(loaded.png, loaded.len)
        catch
            return {placed: false, reason: "image_write_failed"}
        Recall.placed++
        return {placed: true, reason: ""}
    }

    ; ------------------------------------------------------------- bookkeeping
    ; Spec line 99: after the item is used, its count and time move. The bytes,
    ; the kind, the pin and the first-copied time do not change, and no row is
    ; added: the item is the item. Returns {updated, count, timestamp}.
    static MarkUsed(id) {
        before := Cards.Full(id)
        if !IsObject(before)
            return {updated: false, count: 0, timestamp: 0}
        SQLiteTest.Query(
            "UPDATE items SET copy_count = copy_count + 1, timestamp = ? WHERE id = ?",
            SQLiteTest._WallClockUs(), id)
        rows := SQLiteTest.Query("SELECT copy_count, timestamp FROM items WHERE id = ?", id)
        if !rows.Length
            return {updated: false, count: 0, timestamp: 0}
        return {updated: true, count: rows[1]["copy_count"], timestamp: rows[1]["timestamp"]}
    }
}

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
;   - It does not restore images. An image card carries the PNG path it was saved
;     to, and the path is returned for inspection, but putting picture bytes back
;     on the clipboard needs a format writer this build does not have. Saying
;     "image_not_supported" is honest; pretending a path is a picture is not.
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
    static placed := 0        ; diagnostic count of calls that wrote the clipboard

    ; Arms placing. $writer receives exactly one string and is responsible for
    ; the clipboard write; the product passes a function that assigns A_Clipboard.
    static Arm(writer) {
        if !IsObject(writer)
            throw Error("Recall.Arm needs a callable writer")
        Recall.writer := writer
    }

    static Disarm() {
        Recall.writer := 0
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
        ; still an image and still unsupported, never an empty text card.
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
            return {placed: false, reason: "image_not_supported"}
        if !Recall.writer
            return {placed: false, reason: "clipboard_not_armed"}
        Recall.writer.Call(payload.text)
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

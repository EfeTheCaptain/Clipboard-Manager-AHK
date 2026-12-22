; Store wiring for the clipboard product.
;
; Import contract:
;   - The importing script must declare global usingVault and global load.
;   - load is an object whose .values Map supplies images_folder and image_note_mb.
;   - This module has NO top-level executable statements.
;   - Importing it cannot register a clipboard listener, hotkey, or window; ask
;     for a PIN; open the store; or read the clipboard.
;   - Only PutPicture touches the clipboard, and only WHEN CALLED.
;
; Performance caveat:
;   - The production Vault default is 200000 iterations (modules/vault.ahk:45).
;   - The 0-15 ms test used 2000 iterations and a derivation; that is NOT the
;     production cost.

; Turns a card's stored reference back into PNG bytes. In vault mode the card
; holds "vault:<id>" and the bytes come out of the sealed sidecar; otherwise the
; reference is a path to a PNG written by SavePicture. A missing file or payload
; is {ok: false}, never an exception into the picker.
Store_LoadPicture(ref) {
    global usingVault
    if (SubStr(ref, 1, 6) = "vault:") {
        if !usingVault
            return {ok: false}
        b := SecureStore.GetBlob(SubStr(ref, 7))
        if !IsObject(b)
            return {ok: false}
        return {ok: true, png: b.buf, len: b.len}
    }
    return Picture.ReadFile(ref)
}

; Puts canonical PNG bytes on the clipboard as a picture. ImagePut accepts a
; pointer+size pair and decodes through GDI+, which is the same library the
; capture side used to produce these bytes. The text on the clipboard is
; replaced, exactly as PlaceText does; that is the point of picking.
PutPicture(png, len) {
    ImagePutClipboard({ptr: png.Ptr, size: len})
}

; Removes a card's stored payload. A vault picture is a sealed record keyed by id,
; not a file the window could find, so without this its bytes would outlive the
; row that named them. A plaintext PNG is just a file.
DeletePayload(ref) {
    global usingVault
    if (SubStr(ref, 1, 6) = "vault:") {
        if usingVault
            SecureStore.DeleteBlob(SubStr(ref, 7))
        return
    }
    if FileExist(ref)
        FileDelete(ref)
}

; Replaces the stage 0 text path with the product one: kind detection and the
; card columns. Never shows a dialog from a clipboard callback (that would halt
; capture mid-copy). It does not swallow the failure either: the exception goes
; back to StoreCapturedText, which turns it into "capture_store_error" so the log
; says a copy was lost instead of claiming it was stored.
CaptureProductText(text, hasHtml := false, hasSpreadsheet := false) {
    global usingVault
    global load
    bigKb := load.values.Has("big_text_kb") ? load.values["big_text_kb"] : 0
    ; A vault run never writes big text to a plaintext file: the whole point of
    ; the vault is that no copy survives unsealed on disk. Passing 0 keeps the
    ; text inside the sealed database instead.
    saveFn := usingVault ? 0 : SaveTextFile
    r := Product.IntakeText(text, "", "", hasHtml, hasSpreadsheet, bigKb, saveFn)
    if (usingVault && r.id)
        SecureStore.MarkDirty()
    return r
}

; The picture path. A clipboard picture is converted to the one canonical PNG
; form (modules/picture.ahk), then its bytes are written and only then is the
; card added. The bytes go to a plaintext PNG file, or, in vault mode, to a
; sealed sidecar; either way $ref is what the card stores and what pick-out
; later reads. A picture that fails to convert or write is logged as a status,
; never shown as a card that points at nothing.
CaptureProductImage(buf, len, format) {
    global usingVault
    global load
    conv := Picture.FromClipboard(buf, len, "")
    if !conv.ok
        throw Error("picture conversion refused: " conv.reason)
    fp := Picture.Fingerprint(conv.png, conv.len)
    noteMb := load.values.Has("image_note_mb") ? load.values["image_note_mb"] : 10
    r := Product.IntakeImage(fp, conv.png, conv.len, conv.width, conv.height,
        "", "", noteMb, SavePicture)
    if (r.id && usingVault && !r.note)
        SecureStore.MarkDirty()
    return r
}

; Writes a picture's PNG bytes and returns {ok, ref}. In vault mode the bytes are
; sealed into the store's sidecar and ref is the fingerprint id; otherwise they
; are written as a PNG into the configured images folder and ref is its path.
; The images folder is created if missing; a failure is returned, not thrown, so
; IntakeImage can refuse the card instead of leaving a dangling row.
SavePicture(png, len, fp := "") {
    global usingVault
    global load
    if usingVault {
        try {
            b := SecureStore.PutBlob(png, len)
            return {ok: true, ref: "vault:" b.id}
        } catch as e {
            return {ok: false, ref: "", reason: e.Message}
        }
    }
    folder := load.values.Has("images_folder") ? load.values["images_folder"] : "ClipboardImages"
    if !RegExMatch(folder, "^(?:[A-Za-z]:\\|\\\\|/)")
        folder := A_ScriptDir . "\" folder
    try {
        if !DirExist(folder)
            DirCreate(folder)
        name := FormatTime(, "yyyy-MM-dd_HHmmss") "_" Format("{:08x}", DllCall("kernel32.dll\GetCurrentProcessId", "UInt")) ".png"
        path := folder . "\" . name
        f := FileOpen(path, "w", "UTF-8-RAW")
        if !f
            return {ok: false, ref: "", reason: "cannot create " path}
        try f.RawWrite(png, len)
        finally f.Close()
        return {ok: true, ref: path}
    } catch as e {
        return {ok: false, ref: "", reason: e.Message}
    }
}

; Writes a big text copy to a plaintext file and returns {ok, ref}. This is the
; plaintext counterpart of SavePicture and is never called in vault mode (the
; caller passes 0 instead), because a vault run must not leave an unsealed copy
; on disk. The text folder is created if missing; a failure is returned, not
; thrown, so IntakeText can fall back to an ordinary row. The name carries the
; process id and a collision counter so two saves in the same second cannot
; overwrite each other's file.
SaveTextFile(text) {
    global load
    folder := load.values.Has("text_folder") ? load.values["text_folder"] : "ClipboardText"
    if !RegExMatch(folder, "^(?:[A-Za-z]:\\|\\\\|/)")
        folder := A_ScriptDir . "\" folder
    try {
        if !DirExist(folder)
            DirCreate(folder)
        stamp := FormatTime(, "yyyyMMdd_HHmmss") "_" Format("{:08x}", DllCall("kernel32.dll\GetCurrentProcessId", "UInt"))
        path := folder . "\" . stamp . ".txt"
        n := 2
        while FileExist(path) {
            path := folder . "\" . stamp . "_" . n . ".txt"
            n++
        }
        f := FileOpen(path, "w", "UTF-8-RAW")
        if !f
            return {ok: false, ref: "", reason: "cannot create " path}
        try f.Write(text)
        finally f.Close()
        return {ok: true, ref: path}
    } catch as e {
        return {ok: false, ref: "", reason: e.Message}
    }
}

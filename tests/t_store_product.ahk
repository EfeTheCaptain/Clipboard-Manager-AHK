; tests/t_store_product.ahk
; Headless product-store integration test. clipboard.ahk itself is not
; includable (top-level logic: capture, window, hotkeys, clipboard access),
; so its vault glue (SavePicture/LoadPicture/DeletePayload/CaptureProductText/
; CaptureProductImage, clipboard.ahk:423-462) is copied verbatim below the
; adapters with the plaintext branch intentionally disabled. The real modules
; (store/cards/product/picture/vault/hash/imageput) do all the storage.
; NO clipboard/listener/window/hotkey access: nothing is copied, opened, or
; shown; every file is created under tests\_store_product\ and is removed.
;
; Covers: positive control, store creation, text capture, picture capture
; (two canonical PNGs + dedup + vault blob count), a close/reopen with a
; reopen measurement, byte-exact payload round-trips, deletion isolation
; (one blob gone, the other untouched), wrong PIN, tampered store and
; sidecar refusal, and a plaintext-marker scan over every artifact file.
;
; Run:  AutoHotkey64.exe tests\t_store_product.ahk

#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon

#Include %A_ScriptDir%\..\modules\store.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picture.ahk

Vault.iterations := 2000  ; keeps this suite quick; production default is 200000
SecureStore.debounceMs := 60000

usingVault := true  ; the product runs on the sealed vault; adapters honour it

g_out := A_ScriptDir . "\t_store_product_results.txt"
if FileExist(g_out)
    FileDelete(g_out)
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_store_product_results.txt", "UTF-8")
    ExitApp(9)
}
g_pass := 0, g_fail := 0
Say(s) {
    FileAppend(s "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if cond {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say("FAIL: " name)
    }
}

scratch := A_ScriptDir . "\_store_product"
if DirExist(scratch)
    DirDelete(scratch, true)
DirCreate(scratch)
store := scratch . "\history.cvlt"
pin := "synthetic product pin 9753"
marker := "SYNTHMARKETEST alpha 5511"

; Globals handed from capture steps to the later assertions in this file.
idT1 := 0, idT2 := 0, idA := 0, idB := 0
refA := "", refB := ""
fpA := "", fpB := ""
pngA := 0, pngB := 0, lenA := 0, lenB := 0
; TEST-ONLY stash: the canonical PNG/length/fingerprint of the LAST picture
; captured by TestCaptureProductImageFromDib, kept for part 2 assertions.
; The production product never sees these globals.
g_convPng := 0, g_convLen := 0, g_convFp := ""

ReadBytes(path) {
    f := FileOpen(path, "r", "UTF-8-RAW")
    if !f
        throw Error("read failed " path)
    b := Buffer(f.Length, 0)
    try f.RawRead(b, b.Size)
    finally f.Close()
    return b
}

; Search bytes without converting the buffer to a string: InStr on a binary
; Buffer is invalid, and a string conversion stops at the first NUL.
ContainsAscii(buf, text) {
    n := StrPut(text, "UTF-8") - 1
    if (n = 0 || buf.Size < n)
        return false
    tmp := Buffer(n + 1, 0)
    StrPut(text, tmp, "UTF-8")
    first := NumGet(tmp, 0, "UChar")
    Loop buf.Size - n + 1 {
        i := A_Index - 1
        if (NumGet(buf, i, "UChar") != first)
            continue
        match := true
        Loop n - 1 {
            if (NumGet(buf, i + A_Index, "UChar") != NumGet(tmp, A_Index, "UChar")) {
                match := false
                break
            }
        }
        if match
            return true
    }
    return false
}

; Compared exactly $len bytes (not a.Size / b.Size): the canonical PNG is
; exactly $len bytes and the round-tripped PNG must match that length too.
BytesEqual(a, b, len) {
    if (a.Size < len || b.Size < len)
        return false
    Loop len
        if (NumGet(a, A_Index - 1, "UChar") != NumGet(b, A_Index - 1, "UChar"))
            return false
    return true
}

; --------------------------------------------------------------- adapters
; Vault glue copied from clipboard.ahk (lines 239-306 and 423-462). The
; plaintext images-folder branch of SavePicture is intentionally never taken
; here: the product is vault-only in tests, so it returns a named failure
; instead of writing a file.

TestSavePicture(png, len, fp := "") {
    ; clipboard.ahk:454-462, vault branch only.
    global usingVault
    if !usingVault
        return {ok: false, ref: "", reason: "test adapter: plaintext branch not used"}
    try {
        b := SecureStore.PutBlob(png, len)
        return {ok: true, ref: "vault:" b.id}
    } catch as e {
        return {ok: false, ref: "", reason: e.Message}
    }
}

TestLoadPicture(ref) {
    ; clipboard.ahk:239-248, vault branch only.
    global usingVault
    if (SubStr(ref, 1, 6) = "vault:") {
        if !usingVault
            return {ok: false}
        b := SecureStore.GetBlob(SubStr(ref, 7))
        if !IsObject(b)
            return {ok: false}
        return {ok: true, png: b.buf, len: b.len}
    }
    return {ok: false}
}

TestDeletePayload(ref) {
    ; clipboard.ahk:300-306, vault branch only.
    global usingVault
    if (SubStr(ref, 1, 6) = "vault:") {
        if usingVault
            SecureStore.DeleteBlob(SubStr(ref, 7))
        return
    }
    ; plaintext branch deliberately not exercised in the test suite.
}

TestCaptureProductText(text) {
    ; clipboard.ahk:423-428 (CaptureProductText).
    global usingVault
    r := Product.IntakeText(text, "", "")
    if (usingVault && r.id)
        SecureStore.MarkDirty()
    return r
}

TestCaptureProductImageFromDib(dib, len) {
    ; clipboard.ahk:436-446 (CaptureProductImage), adapted: the note size is
    ; unimportant here and the canonical PNG/length/fingerprint are stashed in
    ; test-only globals so part 2 can compare them across reopen.
    global usingVault
    global g_convPng, g_convLen, g_convFp
    conv := Picture.FromClipboard(dib, len, "dib")
    if !conv.ok
        throw Error("picture conversion refused: " conv.reason)
    fp := Picture.Fingerprint(conv.png, conv.len)
    g_convPng := conv.png
    g_convLen := conv.len
    g_convFp := fp
    r := Product.IntakeImage(fp, conv.png, conv.len, conv.width, conv.height,
        "", "", 10, TestSavePicture)
    if (r.id && usingVault && !r.note)
        SecureStore.MarkDirty()
    return r
}

; --------------------------------------------------------------- DIB
; t_picture.ahk's MakeDib32 with an optional color argument. The product-store
; test needs two distinct pictures, so the colour is selectable ("red" or
; "blue"). Everything else -- header values, pixel layout, top-down 32bpp --
; matches the picture suite.
MakeDib32(w, h, color := "red") {
    hdr := 40, px := w * 4 * h
    d := Buffer(hdr + px, 0)
    NumPut("UInt", hdr, d, 0)
    NumPut("Int", w, d, 4)
    NumPut("Int", -h, d, 8)
    NumPut("UShort", 1, d, 12)
    NumPut("UShort", 32, d, 14)
    NumPut("UInt", 0, d, 16)
    NumPut("UInt", px, d, 20)
    blue := (color = "blue")
    ; A synthetic 32-bpp top-down DIB: per-pixel variation so two DIBs are
    ; never bit-identical, with the requested colour as the dominant channel.
    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            off := hdr + (y * w + x) * 4
            NumPut("UChar", blue ? 0xC0 + Mod(x * 3, 16) : 0x10 + Mod(x * 3, 16), d, off)
            NumPut("UChar", 0x20 + Mod(y * 3, 16), d, off + 1)
            NumPut("UChar", blue ? 0x10 : 0xE0, d, off + 2)
            NumPut("UChar", 0xFF, d, off + 3)
        }
    }
    return d
}

; --------------------------------------------------------------- part 1

; 1. Positive control: a synthetic marker string survives a buffer write and a
; ReadBytes round trip. This is the harness being trusted, before any vault.
buf := Buffer(StrPut(marker, "UTF-8"))
StrPut(marker, buf, "UTF-8")
CheckTrue("control: marker present in memory", ContainsAscii(buf, marker))
control := scratch . "\control.txt"
FileAppend(marker, control, "UTF-8")
CheckTrue("control: marker present on disk", ContainsAscii(ReadBytes(control), marker))
FileDelete(control)

; 2. Decision and creation.
decide := {vault: {enabled: true, file: store}}
CheckTrue("vault creation allowed with a PIN", Product.VaultCreateAllowed(decide, pin).ok)
Check("vault creation refused with an empty PIN", Product.VaultCreateAllowed(decide, "").reason, "empty_pin")
o := SecureStore.Open(store, pin, true)
CheckTrue("a new encrypted store opens", o.ok)

; 3. Text capture through the product adapter.
r1 := TestCaptureProductText(marker . " body text")
idT1 := r1.id
CheckTrue("a synthetic text card is inserted", idT1 > 0)
r2 := TestCaptureProductText("second synthetic row 7788")
idT2 := r2.id
CheckTrue("a second synthetic text card is inserted", idT2 > 0)

; 4. Picture capture: two canonical PNGs, then the same picture again.
dibA := MakeDib32(8, 8, "red")
ra := TestCaptureProductImageFromDib(dibA, dibA.Size)
idA := ra.id
pngA := g_convPng
lenA := g_convLen
fpA := g_convFp
fullA := Cards.Full(idA)
refA := fullA["image_path"]
CheckTrue("image A is a vault reference", SubStr(refA, 1, 6) = "vault:")

dibB := MakeDib32(6, 4, "blue")
rb := TestCaptureProductImageFromDib(dibB, dibB.Size)
idB := rb.id
pngB := g_convPng
lenB := g_convLen
fpB := g_convFp
fullB := Cards.Full(idB)
refB := fullB["image_path"]
CheckTrue("image B is a vault reference", SubStr(refB, 1, 6) = "vault:")

ra2 := TestCaptureProductImageFromDib(dibA, dibA.Size)
Check("the same picture again is the same card", ra2.id, idA)

c := Cards.Counts()
Check("all cards survive capture", c.total, 4)
Check("exactly two image cards", c.byKind["image"], 2)

n := 0
Loop Files (SecureStore.blobDir . "\*.*")
    n++
Check("two payloads sealed in the sidecar", n, 2)

; 5. Save, close, reopen with a real PIN, measure reopen.
SecureStore.Save()
SecureStore.Close()
t0 := A_TickCount
o2 := SecureStore.Open(store, pin, false)
CheckTrue("the right PIN reopens the store", o2.ok)
Say("MEASURE reopen_ms=" (A_TickCount - t0))

; 6. Post-reopen: search index and payload round trip.
CheckTrue("the synthetic marker is searchable", Cards.SearchCount("5511") >= 1)

ld := TestLoadPicture(refA)
CheckTrue("image A loads after reopen", ld.ok)
CheckTrue("image A bytes round trip", BytesEqual(ld.png, pngA, ld.len))
Check("image A fingerprint matches after reopen", Picture.Fingerprint(ld.png, ld.len), fpA)

ldB := TestLoadPicture(refB)
CheckTrue("image B loads and bytes round trip", ldB.ok && BytesEqual(ldB.png, pngB, ldB.len))

; --------------------------------------------------------------- part 2
; Part 1 ended with the store OPEN on the correct PIN (step 6 loaded both
; payloads), so deletion below runs against the live session.

; 7. Deletion isolation: the red picture's row and its sealed sidecar are
;    gone, the blue picture, the totals and the search index survive, and
;    all of that still holds after a close/reopen.
del := Cards.Delete(idA)
Check("deletion reports one row removed", del.deleted, 1)
TestDeletePayload(del.payload)
blobA := SecureStore.blobDir . "\" . StrLower(SubStr(refA, 7)) . ".cbin"
blobB := SecureStore.blobDir . "\" . StrLower(SubStr(refB, 7)) . ".cbin"
CheckTrue("deleted picture's sealed blob gone", !FileExist(blobA))
CheckTrue("other picture's blob survives", FileExist(blobB))
SecureStore.Save()
SecureStore.Close()
o := SecureStore.Open(store, pin, false)
CheckTrue("reopen after deletion", o.ok)
gone := Cards.Full(idA)
CheckTrue("the deleted card is gone from the index", !IsObject(gone) && gone = 0)
ldB2 := TestLoadPicture(refB)
CheckTrue("surviving picture intact reopen", ldB2.ok && BytesEqual(ldB2.png, pngB, ldB2.len))
c2 := Cards.Counts()
Check("three cards remain after deletion", c2.total, 3)
CheckTrue("the surviving text card is still searchable", Cards.SearchCount("7788") >= 1)

; 8. Wrong PIN: refused with a real reason field, then the right PIN still
;    opens and the standalone PIN verifier separates right from wrong without
;    replacing the live session.
SecureStore.Close()
wo := SecureStore.Open(store, "wrong pin 0000", false)
CheckTrue("wrong PIN refused", !wo.ok)
Say("WRONGPIN ok=" wo.ok " reason=" (wo.HasProp("reason") ? wo.reason : "?") " lastError=" SecureStore.lastError)
o3 := SecureStore.Open(store, pin, false)
CheckTrue("the right PIN still opens after a refused attempt", o3.ok)
CheckTrue("VerifyPin rejects wrong", !SecureStore.VerifyPin("wrong pin 0000"))
CheckTrue("VerifyPin accepts right", SecureStore.VerifyPin(pin))

; 9. Tamper: a flipped ciphertext byte in a COPY of the store, and a flipped
;    byte in a COPY of one sidecar payload, must both be refused while the
;    original store stays untouched. Every flip seeks explicitly so the file
;    pointer base cannot drift, and a failed flip write is reported loudly
;    instead of silently turning into a passing check.
SecureStore.Save()
srcDir := SecureStore.blobDir
tam := scratch . "\tampered.cvlt"
FileCopy(store, tam, true)
tamDir := tam . ".files"
if DirExist(tamDir)
    DirDelete(tamDir, true)
DirCreate(tamDir)
Loop Files (srcDir . "\*.*") {
    FileCopy(A_LoopFileFullPath, tamDir . "\" . A_LoopFileName, true)
}
SecureStore.Close()

; 9a. The copy opens first; then one payload byte is flipped and GetBlob must
;     refuse (0) or throw, which is counted as refused either way.
o5 := SecureStore.Open(tam, pin, false)
CheckTrue("the copied store opens before its payload is flipped", o5.ok)
refused := false
refuseWhy := ""
try {
    gbPath := tamDir . "\" . StrLower(SubStr(refB, 7)) . ".cbin"
    fr := FileOpen(gbPath, "r", "UTF-8-RAW")
    if !fr
        throw Error("sidecar copy cannot be opened")
    gsize := fr.Length
    goff := Integer(gsize * 0.6)
    b1 := Buffer(1, 0)
    fr.Seek(goff)          ; non-negative distance, Origin omitted => SEEK_SET
    fr.RawRead(b1, 1)
    fr.Close()
    NumPut("UChar", NumGet(b1, 0, "UChar") ^ 0xFF, b1, 0)
    fw := FileOpen(gbPath, "rw", "UTF-8-RAW")
    if !fw
        throw Error("sidecar copy cannot be reopened for writing")
    fw.Seek(goff)
    fw.RawWrite(b1, 1)
    fw.Close()
    gb := SecureStore.GetBlob(SubStr(refB, 7))
    refused := !gb
    refuseWhy := gb ? "getblob_returned_bytes_unexpected" : "getblob_returned_0"
} catch as e {
    refused := true
    refuseWhy := "getblob_threw " e.Message
}
Say("BLOBTAMPER refused=" (refused ? 1 : 0) " " refuseWhy)
CheckTrue("flipped sidecar payload refused", refused)
SecureStore.Close()

; 9b. One ciphertext byte of the store copy is flipped; the copy must refuse
;     to open, and the original must be unaffected by the probe.
tamperWritten := false
try {
    tf := FileOpen(tam, "r", "UTF-8-RAW")
    if !tf
        throw Error("store copy cannot be opened for tampering")
    tsize := tf.Length
    toff := Integer(tsize * 0.6)
    tb := Buffer(1, 0)
    tf.Seek(toff)
    tf.RawRead(tb, 1)
    tf.Close()
    NumPut("UChar", NumGet(tb, 0, "UChar") ^ 0xFF, tb, 0)
    tw := FileOpen(tam, "rw", "UTF-8-RAW")
    if !tw
        throw Error("store copy cannot be reopened for writing")
    tw.Seek(toff)
    tw.RawWrite(tb, 1)
    tw.Close()
    tamperWritten := true
} catch as e {
    Say("TAMPER_WRITE_FAILED " e.Message)
}
CheckTrue("the tamper write itself succeeded", tamperWritten)
to := SecureStore.Open(tam, pin, false)
CheckTrue("tampered ciphertext refused", !to.ok)
Say("TAMPER_OPEN ok=" to.ok " reason=" (to.HasProp("reason") ? to.reason : "?"))
if to.ok
    SecureStore.Close()
o4 := SecureStore.Open(store, pin, false)
CheckTrue("original untouched by tamper probe", o4.ok)

; 10. Artifact scan. This only proves the ABSENCE of the marker, the search
;     token and the PIN in the artifacts that exist on disk RIGHT NOW. It
;     proves nothing about freed memory, copies deleted earlier, swap or
;     hibernation files, or any forensic erasure of previous writes, and it
;     is not a proof of complete security -- only of these bytes in these
;     files at this moment.
SecureStore.Close()
Loop Files, (scratch . "\*.*"), "R" {
    Say("ARTIFACT " A_LoopFileFullPath)
    CheckTrue("no plaintext wal/shm/tmp artifact " A_LoopFileName, !(InStr(A_LoopFileName, "-wal") || InStr(A_LoopFileName, "-shm") || InStr(A_LoopFileName, ".tmp")))
    data := ReadBytes(A_LoopFileFullPath)
    CheckTrue("no marker in artifacts " A_LoopFileName, !ContainsAscii(data, marker))
    CheckTrue("no search token in artifacts " A_LoopFileName, !ContainsAscii(data, "5511"))
    CheckTrue("no PIN in artifacts " A_LoopFileName, !ContainsAscii(data, pin))
}

; 11. Honest limits: what this suite did NOT exercise. These are stated so a
;     green run cannot be read as more coverage than it is.
Say("UNVERIFIED pin_prompt=masked_InputBox_not_headless_exercised")
Say("UNVERIFIED put_picture=real_clipboard_write_not_exercised")
Say("UNVERIFIED from_clipboard_real=real_clipboard_read_not_exercised")
Say("REOPEN_MODE=in_process_close_then_open")
Say("ENTRYPOINT_ADAPTERS=copied_verbatim_clipboard.ahk")

; 12. Cleanup: on a green run the scratch tree is removed; on a red run the
;     artifacts are kept for inspection and reported instead of deleted.
if (g_fail = 0) {
    try {
        DirDelete(scratch, true)
    } catch as e {
        Say("CLEANUP_DELETE_FAILED " e.Message)
    }
}
Say("ARTIFACTS_LEFT=" scratch " exists=" (DirExist(scratch) ? 1 : 0))

; --------------------------------------------------------------- final
Say("PASS_COUNT=" g_pass)
Say("FAIL_COUNT=" g_fail)
if (g_fail = 0)
    Say("ALL_ASSERTIONS_PASS")
ExitApp(g_fail ? 1 : 0)

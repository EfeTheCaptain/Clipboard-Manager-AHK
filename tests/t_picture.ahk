#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picture.ahk
; Synthetic picture pipeline: raw DIB -> canonical PNG -> fingerprint -> pixels.
;
; Safety: no clipboard, no file, no window. Every picture here is generated in
; memory; nothing real is touched.

#Include %A_ScriptDir%\..\modules\picture.ahk

g_out := A_ScriptDir . "\t_picture_results.txt"
if FileExist(g_out)
    FileDelete(g_out)
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_picture_results.txt", "UTF-8")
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
        g_fail++, Say("FAIL: " name)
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

; A synthetic 32-bpp top-down DIB with a per-pixel pattern.
MakeDib32(w, h) {
    hdr := 40, px := w * 4 * h
    d := Buffer(hdr + px, 0)
    NumPut("UInt", hdr, d, 0)
    NumPut("Int", w, d, 4)
    NumPut("Int", -h, d, 8)
    NumPut("UShort", 1, d, 12)
    NumPut("UShort", 32, d, 14)
    NumPut("UInt", 0, d, 16)
    NumPut("UInt", px, d, 20)
    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            off := hdr + (y * w + x) * 4
            NumPut("UChar", 0x20 + x * 20, d, off)
            NumPut("UChar", 0x60 + y * 20, d, off + 1)
            NumPut("UChar", 0xC8, d, off + 2)
            NumPut("UChar", 0xFF, d, off + 3)
        }
    }
    return d
}

; --------------------------------------------------------------- DIB -> PNG
dib := MakeDib32(3, 2)
r := Picture.FromClipboard(dib, dib.Size, "dib")
CheckTrue("a 32-bpp DIB converts", r.ok)
Check("the converted picture is a PNG", Picture.IsPng(r.png, r.len), true)
Check("the width survives conversion", r.width, 3)
Check("the height survives conversion", r.height, 2)
fp := Picture.Fingerprint(r.png, r.len)
Check("the fingerprint is a SHA-256 hex string", StrLen(fp), 64)
CheckTrue("the fingerprint is lowercase hex", RegExMatch(fp, "^[0-9a-f]{64}$") = 1)

; Same DIB twice: same canonical bytes, same fingerprint. This is what makes a
; repeated copy refresh a card instead of adding one.
r2 := Picture.FromClipboard(dib, dib.Size, "dib")
Check("the same picture converts to the same length", r2.len, r.len)
Check("the same picture has the same fingerprint", Picture.Fingerprint(r2.png, r2.len), fp)

; Different pixels, same dimensions, must be a different fingerprint.
dib2 := MakeDib32(3, 2)
NumPut("UChar", 0x01, dib2, 40)
r3 := Picture.FromClipboard(dib2, dib2.Size, "dib")
Check("a changed pixel changes the fingerprint", Picture.Fingerprint(r3.png, r3.len) != fp, true)

; --------------------------------------------------------------- 24-bpp, bottom-up
MakeDib24(w, h) {
    stride := ((w * 24 + 31) // 32) * 4
    px := stride * h
    d := Buffer(40 + px, 0)
    NumPut("UInt", 40, d, 0)
    NumPut("Int", w, d, 4)
    NumPut("Int", h, d, 8)             ; bottom-up
    NumPut("UShort", 1, d, 12)
    NumPut("UShort", 24, d, 14)
    NumPut("UInt", 0, d, 16)
    NumPut("UInt", px, d, 20)
    Loop px
        NumPut("UChar", Mod(A_Index * 41, 256), d, 40 + A_Index - 1)
    return d
}
d24 := MakeDib24(5, 4)
r24 := Picture.FromClipboard(d24, d24.Size, "dib")
CheckTrue("a 24-bpp bottom-up DIB converts", r24.ok)
Check("the 24-bpp width survives", r24.width, 5)
Check("the 24-bpp height survives", r24.height, 4)

; --------------------------------------------------------------- PNG passthrough
; PNG in, PNG out: the bytes must be kept as they came, not re-encoded.
rP := Picture.FromClipboard(r.png, r.len, "png")
CheckTrue("a PNG passes through", rP.ok)
Check("a passed-through PNG keeps its length", rP.len, r.len)
Check("a passed-through PNG keeps its fingerprint", Picture.Fingerprint(rP.png, rP.len), fp)

; --------------------------------------------------------------- refusals
Check("empty bytes are refused", Picture.FromClipboard(Buffer(0), 0, "").reason, "empty")
Check("a buffer shorter than its length is refused",
    Picture.FromClipboard(Buffer(4), 100, "").reason, "empty")
junk := Buffer(64, 0x41)
Check("junk is not a picture", Picture.FromClipboard(junk, junk.Size, "").reason, "unknown_format")
CheckTrue("junk is not reported as a PNG", !Picture.IsPng(junk, junk.Size))

; A PNG signature with a truncated IHDR is rejected instead of read past.
bad := Buffer(12, 0)
sig := Picture._pngSig()
DllCall("kernel32.dll\RtlMoveMemory", "Ptr", bad.Ptr, "Ptr", sig.Ptr, "UPtr", 8)
Check("a truncated PNG is refused", Picture.FromClipboard(bad, bad.Size, "png").reason, "bad_png")

; A DIB with an impossible header size is not treated as a DIB.
fake := Buffer(64, 0)
NumPut("UInt", 7, fake, 0)
CheckTrue("an impossible DIB header is not a DIB", !Picture.LooksLikeDib(fake, fake.Size))

; A picture over the cap is refused before conversion is attempted.
big := Buffer(64, 0)
Check("an oversized picture is refused", Picture.FromClipboard(big, Picture.maxBytes + 1, "").reason, "too_large")

; --------------------------------------------------------------- colours survive
; Decode the canonical PNG and read one pixel back, so conversion is not silently
; producing a blank image. Pixel (0,0) is the DIB's top-left: B=0x20 G=0x60 R=0xC8.
im := ImagePutBuffer({ptr: r.png.Ptr, size: r.len})
Check("the stored PNG can be decoded again", im.width, 3)
Check("the decoded PNG keeps its height", im.height, 2)
argb := 0
DllCall("gdiplus\GdipBitmapGetPixel", "Ptr", im.pBitmap, "Int", 0, "Int", 0, "UInt*", &argb)
Check("decoded pixel red survives", (argb >> 16) & 0xFF, 0xC8)
Check("decoded pixel green survives", (argb >> 8) & 0xFF, 0x60)
Check("decoded pixel blue survives", argb & 0xFF, 0x20)

; -------------------------------------------------------- reading a stored file
; A plaintext-mode card keeps the path to the PNG this project wrote. Reading it
; back must give those exact bytes, and every failure must be {ok: false} rather
; than a throw into a paste.
tmpPath := A_ScriptDir . "\_t_picture_stored.png"
try FileDelete(tmpPath)
f := FileOpen(tmpPath, "w", "UTF-8-RAW")
f.RawWrite(r.png, r.len)
f.Close()
rd := Picture.ReadFile(tmpPath)
Check("a stored file reads back", rd.ok, true)
Check("the stored file keeps its length", rd.len, r.len)
Check("the stored bytes keep their fingerprint", Picture.Fingerprint(rd.png, rd.len), fp)

; A buffer may be larger than its content: UnsealBytes sizes by ciphertext length,
; so a shorter plaintext leaves trailing NULs. The fingerprint must describe the
; $len bytes, not the buffer's capacity, or the same picture gets two identities.
padded := Buffer(rd.len + 7, 0)
p := DllCall("RtlMoveMemory", "Ptr", padded.Ptr, "Ptr", rd.png.Ptr, "UPtr", rd.len)
Check("a padded buffer fingerprints by its length", Picture.Fingerprint(padded, rd.len), fp)
Check("a longer length is a different fingerprint", Picture.Fingerprint(padded, rd.len + 1) != fp, true)
Check("a length past the buffer is refused", Picture.Fingerprint(padded, padded.Size + 1), "")
Check("a missing file is a refusal, not a throw", Picture.ReadFile(A_ScriptDir . "\_nope.png").ok, false)
Check("an empty path is a refusal", Picture.ReadFile("").ok, false)
f := FileOpen(tmpPath, "w", "UTF-8-RAW")
f.Close()
Check("an empty file is a refusal", Picture.ReadFile(tmpPath).ok, false)
FileDelete(tmpPath)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

; modules/picture.ahk
; Turning clipboard picture data into one canonical, storable form.
;
; A clipboard picture arrives in one of three shapes and none of them is a file:
;   PNG             an encoded PNG (registered "PNG" format)
;   CF_DIBV5 / DIB  a BITMAPINFOHEADER with pixel rows, no file header
; To store a picture, compare it, and put it back, the project needs one form.
; This module produces that form: PNG bytes in memory.
;
; Why PNG and not the original: a DIB has no header, and different applications
; hand over different DIB variants (top-down/bottom-up, 24/32 bpp, with or
; without masks). Re-encoding through Microsoft's GDI+ via stage0_lib/imageput.ahk
; gives one deterministic byte stream, so the same picture copied twice gets the
; same fingerprint and the same card. The conversion is done by an existing MIT
; library, not by hand-rolled pixel code.
;
; What this module never does: it does not touch the clipboard, does not read a
; file, and does not show anything. It is a pure function of the bytes it is
; given, so it can be tested with synthetic pictures and no real capture.
;
; Honest limits:
;   - Re-encoding is lossy for some metadata (EXIF, colour profiles) and is not a
;     byte-identical restore of what was copied. It restores the picture, not the
;     original file. That is stated here rather than implied.
;   - A picture larger than memory can hold is refused, not truncated.
;   - The conversion relies on GDI+ accepting the DIB; a malformed DIB is
;     reported as a refusal instead of being stored as a broken card.

#Include %A_LineFile%\..\hash.ahk
#Include %A_LineFile%\..\..\stage0_lib\imageput.ahk

class Picture {
    ; Refuse anything that is not plausibly a picture. These are upper bounds,
    ; not a claim that a 200 MB picture will convert quickly.
    static maxBytes := 64 * 1024 * 1024

    ; True when the bytes start with the PNG signature.
    static IsPng(buf, len) {
        if !IsObject(buf) || len < 8 || buf.Size < len
            return false
        Loop 8 {
            if (NumGet(buf, A_Index - 1, "UChar") != NumGet(Picture._pngSig(), A_Index - 1, "UChar"))
                return false
        }
        return true
    }

    ; True when the bytes look like a DIB: a known header size and sane dims.
    static LooksLikeDib(buf, len) {
        if !IsObject(buf) || len < 40 || buf.Size < len
            return false
        hdr := NumGet(buf, 0, "UInt")
        if (hdr != 40 && hdr != 52 && hdr != 56 && hdr != 108 && hdr != 124)
            return false
        w := NumGet(buf, 4, "Int")
        h := NumGet(buf, 8, "Int")
        return (w != 0 && h != 0 && Abs(w) <= 20000 && Abs(h) <= 20000)
    }

    ; --------------------------------------------------------------- reading
    ; Converts clipboard picture data to {ok, png, len, width, height, reason}.
    ; $kind is "png" or "dib"; $kind is a hint, not a promise: the bytes are
    ; matched against their own signature first.
    static FromClipboard(buf, len, kind := "") {
        if !IsObject(buf) || len <= 0
            return Picture._Fail("empty")
        ; A claimed length past the cap is refused before the buffer is judged,
        ; so an impossible claim is named "too_large" rather than "empty".
        if (len > Picture.maxBytes)
            return Picture._Fail("too_large")
        if (buf.Size < len)
            return Picture._Fail("empty")
        try {
            if Picture.IsPng(buf, len) {
                dims := Picture.PngSize(buf, len)
                if !dims.ok
                    return Picture._Fail("bad_png")
                return {ok: true, png: Picture._Copy(buf, len), len: len,
                    width: dims.width, height: dims.height, reason: ""}
            }
            if Picture.LooksLikeDib(buf, len) {
                bmp := Picture.WrapDib(buf, len)
                im := ImagePutBuffer({ptr: bmp.Ptr, size: bmp.Size})
                if !im
                    return Picture._Fail("dib_refused")
                enc := ImagePutEncodedBuffer(im, "png")
                if !(IsObject(enc) && enc.HasProp("ptr") && enc.HasProp("size") && enc.size >= 8)
                    return Picture._Fail("encode_failed")
                out := Buffer(enc.size)
                DllCall("kernel32.dll\RtlMoveMemory", "Ptr", out.Ptr, "Ptr", enc.ptr, "UPtr", enc.size)
                if !Picture.IsPng(out, out.Size)
                    return Picture._Fail("not_png_after_encode")
                dims := Picture.PngSize(out, out.Size)
                return {ok: true, png: out, len: out.Size,
                    width: dims.width, height: dims.height, reason: ""}
            }
            return Picture._Fail("unknown_format")
        } catch as e {
            return Picture._Fail("convert_failed: " e.Message)
        }
    }

    ; PNG IHDR: width and height are big-endian at bytes 16..23.
    static PngSize(buf, len) {
        if !Picture.IsPng(buf, len) || len < 24
            return {ok: false, width: 0, height: 0}
        w := (NumGet(buf, 16, "UChar") << 24) | (NumGet(buf, 17, "UChar") << 16)
            | (NumGet(buf, 18, "UChar") << 8) | NumGet(buf, 19, "UChar")
        h := (NumGet(buf, 20, "UChar") << 24) | (NumGet(buf, 21, "UChar") << 16)
            | (NumGet(buf, 22, "UChar") << 8) | NumGet(buf, 23, "UChar")
        if (w <= 0 || h <= 0)
            return {ok: false, width: 0, height: 0}
        return {ok: true, width: w, height: h}
    }

    ; Prepend a 14-byte BITMAPFILEHEADER so the DIB reads as a .bmp image and
    ; GDI+ will decode it. offBits must skip the info header, any colour masks
    ; and any palette, or a 24/32 bpp DIB decodes with shifted pixels.
    static WrapDib(dib, len) {
        hdr := NumGet(dib, 0, "UInt")
        bpp := NumGet(dib, 14, "UShort")
        comp := NumGet(dib, 16, "UInt")
        clrUsed := NumGet(dib, 32, "UInt")
        extra := 0
        if (hdr = 40 && (comp = 3 || comp = 6))
            extra := 12          ; BI_BITFIELDS masks in a plain header
        if (bpp > 0 && bpp <= 8) {
            n := clrUsed > 0 ? clrUsed : (1 << bpp)
            extra += n * 4
        }
        off := 14 + hdr + extra
        f := Buffer(14 + len, 0)
        NumPut("UShort", 0x4D42, f, 0)              ; "BM"
        NumPut("UInt", 14 + len, f, 2)              ; biSizeImage (file size)
        NumPut("UInt", 0, f, 6)
        NumPut("UInt", off, f, 10)                  ; bfOffBits
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", f.Ptr + 14, "Ptr", dib.Ptr, "UPtr", len)
        return f
    }

    ; Fingerprint of the canonical PNG bytes: identity of the picture, not of the
    ; clipboard payload that delivered it. Hashing exactly $len bytes (not the
    ; buffer's capacity) keeps a picture's identity stable whether its bytes came
    ; straight from the encoder or back out of the sealed sidecar.
    static Fingerprint(pngBuf, len) {
        if !IsObject(pngBuf) || len <= 0 || pngBuf.Size < len
            return ""
        return Hash.ToHex(Hash.SHA256(pngBuf, len))
    }

    ; Reads stored PNG bytes back, for a picture card kept as a plaintext file.
    ; Returns {ok, png, len}; a missing, empty or unreadable file is {ok: false},
    ; never a throw into a paste. The bytes are not re-validated beyond the size
    ; cap: they are the ones this project wrote, and a bad record fails at decode.
    static ReadFile(path) {
        if (path = "" || !FileExist(path))
            return {ok: false}
        try {
            f := FileOpen(path, "r", "UTF-8-RAW")
            if !f
                return {ok: false}
            try {
                len := f.Length
                if (len <= 0 || len > Picture.maxBytes)
                    return {ok: false}
                buf := Buffer(len, 0)
                if (f.RawRead(buf, len) != len)
                    return {ok: false}
            } finally f.Close()
            return {ok: true, png: buf, len: len}
        } catch {
            return {ok: false}
        }
    }

    ; ------------------------------------------------------------- internals
    static _Copy(buf, len) {
        out := Buffer(len)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", out.Ptr, "Ptr", buf.Ptr, "UPtr", len)
        return out
    }

    static _Fail(reason) {
        return {ok: false, png: 0, len: 0, width: 0, height: 0, reason: reason}
    }

    static _pngSig() {
        sig := Buffer(8, 0)
        for i, v in [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
            NumPut("UChar", v, sig, i - 1)
        return sig
    }
}

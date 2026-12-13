; stage0_lib/hash.ahk
; SHA-256 via Windows BCrypt.
;
; This file had three defects, all found by stage0_probe_normalize2.ahk
; (recorded in docs/FIXES.md as F39):
;   1. Normalize() called String.Split and Array.Join, which do not exist in
;      AutoHotkey v2, so it threw on every input.
;   2. SHA256() called BCryptHashData with the algorithm handle where a hash
;      handle belongs and with no output buffer, so it could never work.
;   3. A helper at the bottom referenced QPC (from utils.ahk) without including
;      utils.ahk, so loading this file raised a #Warn dialog that appears before
;      line 1 and looks like a hang with no output.
;
; SHA-256 now uses the one-call BCryptHash path that T6 verified against a
; hand-written implementation on 3 known-answer vectors and 20 random lengths.

class Hash {
    static ALGORITHM := "SHA256"
    static provider := 0

    ; Opens the SHA-256 algorithm provider once and remembers it.
    static Init() {
        if Hash.provider
            return
        handleBuf := Buffer(8, 0)
        status := DllCall("bcrypt.dll\BCryptOpenAlgorithmProvider"
            , "Ptr", handleBuf.Ptr
            , "Str", Hash.ALGORITHM
            , "Ptr", 0
            , "UInt", 0
            , "Int")
        if status != 0
            throw Error("BCryptOpenAlgorithmProvider failed, status 0x" Format("{:08X}", status))
        Hash.provider := NumGet(handleBuf, 0, "Ptr")
    }

    ; Releases the provider. Optional: the process exit does this anyway.
    static Close() {
        if Hash.provider {
            DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "Ptr", Hash.provider, "UInt", 0)
            Hash.provider := 0
        }
    }

    ; Hashes a Buffer of raw bytes and returns a new 32-byte Buffer.
    ; One BCryptHash call does init, update and finish together.
    ; $len lets a caller hash only the meaningful prefix of a larger buffer. That
    ; matters because UnsealBytes returns a buffer sized for the ciphertext but
    ; only filled to pLen: hashing Size instead would mix in trailing NULs and
    ; make the same bytes fingerprint differently depending on how they arrived.
    static SHA256(data, len := -1) {
        Hash.Init()
        if (len < 0)
            len := data.Size
        if (len > data.Size)
            throw Error("SHA256 length exceeds the buffer")
        digest := Buffer(32, 0)
        status := DllCall("bcrypt.dll\BCryptHash"
            , "Ptr", Hash.provider
            , "Ptr", 0, "UInt", 0            ; no HMAC secret
            , "Ptr", data.Ptr, "UInt", len
            , "Ptr", digest.Ptr, "UInt", 32
            , "Int")
        if status != 0
            throw Error("BCryptHash failed, status 0x" Format("{:08X}", status))
        return digest
    }

    ; Hashes a string as UTF-8. Callers that need line-ending independence
    ; should run Normalize() first; Fingerprint() does that for them.
    static SHA256_UTF8(str) {
        return Hash.SHA256(Utf8Buffer(str))
    }

    ; Makes the same text fingerprint identically whether the source wrote
    ; CRLF, LF or a lone CR, and regardless of trailing spaces at line ends.
    ; Leading whitespace is deliberately preserved: indentation is content.
    static Normalize(text) {
        text := StrReplace(text, "`r`n", "`n")
        text := StrReplace(text, "`r", "`n")
        lines := StrSplit(text, "`n", , -1)
        result := ""
        for i, line in lines {
            if (i > 1)
                result .= "`n"
            result .= RTrim(line)
        }
        return result
    }

    ; Fingerprint of text: normalize, UTF-8, SHA-256, lowercase hex.
    static Fingerprint(text) {
        return Hash.ToHex(Hash.SHA256_UTF8(Hash.Normalize(text)))
    }

    ; Fingerprint of bytes that must not be normalized, such as an image.
    static FingerprintBytes(data) {
        return Hash.ToHex(Hash.SHA256(data))
    }

    static ToHex(buf) {
        ; Buffer does not support buf[i] indexing in AutoHotkey v2: it has no
        ; __Item property. NumGet is the way to read a byte. The earlier
        ; version used buf[A_Index - 1] and threw on every digest.
        hex := ""
        Loop buf.Size
            hex .= Format("{:02x}", NumGet(buf, A_Index - 1, "UChar"))
        return hex
    }
}

; UTF-8 bytes of a string, without the terminating null.
; AutoHotkey v2 has no StrEncode function; StrPut is the way to ask for bytes.
;
; StrPut with no Length always writes the terminating null as well - measured,
; not assumed. Allocating exactly the payload size and letting StrPut write
; meant one byte landed outside the block on every hash. That is heap
; corruption, and it killed the T3 logger (0xc0000374, ntdll) on the first
; large page. So the string goes into a block that has room for the null, and
; the exact-size copy is taken afterwards (F50).
Utf8Buffer(str) {
    if (str = "")
        return Buffer(0)
    size := StrPut(str, "UTF-8") - 1
    roomy := Buffer(size + 1, 0)
    StrPut(str, roomy.Ptr, "UTF-8")
    exact := Buffer(size, 0)
    DllCall("kernel32.dll\RtlMoveMemory", "Ptr", exact.Ptr, "Ptr", roomy.Ptr, "UPtr", size)
    return exact
}

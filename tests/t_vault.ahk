#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_vault.ahk
; Synthetic tests for modules/vault.ahk.
;
; Safety: every vault file this test touches is created inside tests/ with fake
; content and deleted at the end. It never reads the real history, never touches
; the clipboard, and never asks for a real PIN.
;
; The point of these checks is the claims the module makes in its header: the
; right PIN round-trips, the wrong PIN fails, any changed byte is rejected, the
; salt is fresh per vault, the PIN is not stored anywhere in the file, and the
; warning shown for short PINs is honest.

#Include %A_ScriptDir%\..\modules\vault.ahk

g_out := A_ScriptDir . "\t_vault_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_vault_results.txt", "UTF-8")
    ExitApp(9)
}

g_pass := 0
g_fail := 0
Say(s) {
    FileAppend(s . "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass += 1
        Say("PASS: " name)
    } else {
        g_fail += 1
        Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if (cond) {
        g_pass += 1
        Say("PASS: " name)
    } else {
        g_fail += 1
        Say("FAIL: " name)
    }
}
Throws(name, fn) {
    global g_pass, g_fail
    try {
        fn()
    } catch as e {
        g_pass += 1
        Say("PASS: " name " (threw: " e.Message ")")
        return
    }
    g_fail += 1
    Say("FAIL: " name " (did not throw)")
}

tmp(name) {
    return A_ScriptDir . "\_vault_" . name
}
cleanup(path) {
    for f in [path, path ".new"]
        if FileExist(f)
            FileDelete(f)
}

; Keep PBKDF2 honest but not slow enough to make this suite annoying. The
; default 200,000 is exercised once below; the rest use a smaller count by
; editing the static before creating the session.
Vault.iterations := 200000

; ------------------------------------------------------------- round trip
p1 := tmp("a.vlt")
cleanup(p1)
s := Vault.Create(p1, "correct horse battery staple")
CheckTrue("create leaves the session unlocked", Vault.IsUnlocked(s))
rec := Vault.Seal(s, "42", "first secret text")
one := Vault.Unseal(s, rec)
Check("unseal returns the stored name", one.name, "42")
Check("unseal returns the stored text", one.text, "first secret text")

; Unicode and newlines must survive exactly.
rec2 := Vault.Seal(s, "43", "line one`nline two â€” Ã¼nÃ¯code âœ“")
Check("unicode and newlines round trip", Vault.Unseal(s, rec2).text, "line one`nline two â€” Ã¼nÃ¯code âœ“")

; Empty text is legal and distinct from no record.
rec3 := Vault.Seal(s, "44", "")
Check("empty text round trips", Vault.Unseal(s, rec3).text, "")

; Two seals of the same text must differ: a fresh nonce every time.
rec4 := Vault.Seal(s, "45", "same text")
rec5 := Vault.Seal(s, "46", "same text")
CheckTrue("the same text seals to different bytes", !Vault._SameBytes(rec4, rec5))
Check("both still decrypt", Vault.Unseal(s, rec5).text, "same text")
Vault.Lock(s)

; ------------------------------------------------------------- the file itself
raw := ReadAll(p1)
Check("vault file starts with its magic", SubStr(BinToText(raw), 1, 4), "CVLT")
CheckTrue("the PIN is not stored in the file", !InStr(BinToText(raw), "correct horse"))
CheckTrue("a sealed value is not stored in the file", !InStr(BinToText(raw), "first secret"))

; Wrong PIN, same file.
Throws("a wrong PIN is rejected", (*) => Vault.Open(p1, "correct horse battery stapl3"))
; Correct PIN reopens.
s2 := Vault.Open(p1, "correct horse battery staple")
CheckTrue("the right PIN reopens the header", Vault.IsUnlocked(s2))
Vault.Lock(s2)
Throws("a locked session refuses to seal", (*) => Vault.Seal(s2, "1", "x"))
Throws("a locked session refuses to unseal", (*) => Vault.Unseal(s2, rec))
CheckTrue("a locked session reports locked", !Vault.IsUnlocked(s2))

; ------------------------------------------------------------- tampering
; Flip one ciphertext byte: the tag must reject it.
bad := CloneBuf(rec)
ctStart := 4 + Vault.nonceLen + 4 + Vault.tagLen + 4
NumPut("UChar", NumGet(bad, ctStart, "UChar") ^ 0x01, bad, ctStart)
s3 := Vault.Open(p1, "correct horse battery staple")
Throws("a changed ciphertext byte is rejected", (*) => Vault.Unseal(s3, bad))

; Flip one tag byte.
badTag := CloneBuf(rec)
tagStart := 4 + Vault.nonceLen + 4
NumPut("UChar", NumGet(badTag, tagStart, "UChar") ^ 0x01, badTag, tagStart)
Throws("a changed tag byte is rejected", (*) => Vault.Unseal(s3, badTag))

; Flip the stored name (which is not authenticated by GCM). Documented limit:
; the name is visible and changeable; it must not be trusted as proof of anything.
renamed := CloneBuf(rec)
nameLenOff := ctStart + (rec.Size - ctStart - 4)  ; not stable; test name len directly
TryRename(rec) {
    buf := CloneBuf(rec)
    ; Walk the record to find the name.
    off := 0
    nl := NumGet(buf, off, "UInt"), off += 4 + nl
    tl := NumGet(buf, off, "UInt"), off += 4 + tl
    cl := NumGet(buf, off, "UInt"), off += 4 + cl
    naml := NumGet(buf, off, "UInt"), off += 4
    if naml > 0
        NumPut("UChar", Ord("9"), buf, off)
    return buf
}
renamed2 := TryRename(rec)
Check("the name is not authenticated, so renaming is visible", Vault.Unseal(s3, renamed2).name, "92")
; The tweak below is unused; kept out to avoid dead code.

Vault.Lock(s3)

; ------------------------------------------------------------- fresh salt
p2 := tmp("b.vlt")
cleanup(p2)
sa := Vault.Create(p2, "same pin for both")
pb := Vault.Seal(sa, "1", "same value")
Vault.Lock(sa)
pa := tmp("c.vlt")
cleanup(pa)
sb := Vault.Create(pa, "same pin for both")
pc := Vault.Seal(sb, "1", "same value")
Vault.Lock(sb)
CheckTrue("two vaults with the same PIN use different salts",
    !Vault._SameBytes(ReadAll(p2, 12, 16), ReadAll(pa, 12, 16)))
CheckTrue("the same value under the same PIN differs across vaults", !Vault._SameBytes(pb, pc))

; ------------------------------------------------------------- export/import
p3 := tmp("d.vlt")
cleanup(p3)
items := [
    {name: "1", text: "alpha"},
    {name: "2", text: "beta with `nnewline"},
    {name: "3", text: ""},
]
Vault.Export(p3, "batch passphrase here", items)
CheckTrue("export wrote a magic header", SubStr(BinToText(ReadAll(p3)), 1, 4) = "CVLT")
got := Vault.Import(p3, "batch passphrase here")
Check("import returns every record", got.Length, 3)
Check("import keeps order and names", got[2].name, "2")
Check("import keeps text", got[2].text, "beta with `nnewline")
Check("import keeps the empty record", got[3].text, "")
Throws("import with a wrong PIN fails as a whole", (*) => Vault.Import(p3, "batch passphrase her3"))

; Export refuses to overwrite by accident.
Throws("export refuses to overwrite an existing file",
    (*) => Vault.Export(p3, "another", [{name: "x", text: "y"}]))

; ------------------------------------------------------------- short PIN honesty
CheckTrue("a 4 digit PIN is called out as guessable", InStr(Vault.PinWarning("1234"), "10") > 0)
CheckTrue("the 4 digit warning names the offline risk", InStr(Vault.PinWarning("1234"), "offline") > 0)
CheckTrue("a 6 digit PIN also warns", Vault.PinWarning("123456") != "")
Check("a long passphrase has no warning", Vault.PinWarning("correct horse battery staple"), "")
CheckTrue("an empty PIN is called unprotected", InStr(Vault.PinWarning(""), "unprotected") > 0)

; ------------------------------------------------------- binary sealing
; A SQLite image (and a PNG) is bytes, not text: null bytes appear throughout,
; and turning it into a string on the way in or out would silently truncate it
; at the first one. SealBytes/UnsealBytes is the path the encrypted store uses,
; so the round trip and the tamper check are proven here on bytes that contain
; NULs on purpose.
Vault.iterations := 20000   ; the KDF cost is not what this section tests
pbin := tmp("b.vlt")
cleanup(pbin)
sbin := Vault.Create(pbin, "binary pin 123")
try {
    ; 4 KB of every byte value including 0x00, which is what a database page
    ; looks like and what a string round trip would destroy.
    raw := Buffer(4096, 0)
    Loop 4096
        NumPut("UChar", Mod(A_Index * 37, 256), raw, A_Index - 1)
    rawLen := 4096
    rec := Vault.SealBytes(sbin, "db-image", raw, rawLen)
    back := Vault.UnsealBytes(sbin, rec)
    Check("binary length survives the round trip", back.len, rawLen)
    same := true
    Loop rawLen
        if (NumGet(raw, A_Index - 1, "UChar") != NumGet(back.buf, A_Index - 1, "UChar")) {
            same := false
            break
        }
    CheckTrue("every byte survives, including embedded nulls", same)
    Check("the record keeps its name", back.name, "db-image")

    ; Seal() is the TEXT path: it converts through UTF-8, which stops at the
    ; first NUL. That is correct for text and is exactly why a database image
    ; must not go through it. The test records the limit rather than hiding it.
    rec2 := Vault.Seal(sbin, "n1", "before" Chr(0) "after")
    Check("Seal is a text path and stops at an embedded null",
        Vault.Unseal(sbin, rec2).text, "before")

    ; Tampering with one ciphertext byte must be rejected, not returned as
    ; different bytes: GCM authentication is the reason the store can trust a
    ; file it did not just write.
    t := CloneBuf(rec)
    NumPut("UChar", (NumGet(t, 30, "UChar") ~= 0) ? 1 : 0, t, 30)
    Throws("a changed ciphertext byte fails authentication", (*) => Vault.UnsealBytes(sbin, t))
} finally {
    Vault.Lock(sbin)
}
for f in [pbin]
    cleanup(f)

; ------------------------------------------------------------- cleanup
Vault.iterations := 200000
for f in [p1, p2, pa, p3]
    cleanup(f)
; Remove the small-named temp files the loop above may have left.
for f in [p1 "-wal", p2 "-wal", pa "-wal", p3 "-wal"]
    if FileExist(f)
        FileDelete(f)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

; ---------------------------------------------------------------- helpers
; Reads bytes into a Buffer. RawRead fills a Buffer and returns a count; it does
; not return a string, so every reader here works on a Buffer.
ReadAll(path, off := 0, len := 0) {
    if !FileExist(path)
        return Buffer(0, 0)
    f := FileOpen(path, "r", "UTF-8-RAW")
    if !f
        return Buffer(0, 0)
    try {
        if (len = 0) {
            rb := Buffer(Max(f.Length - off, 0), 0)
            if (rb.Size > 0)
                f.RawRead(rb, rb.Size)
            return rb
        }
        f.Pos := off
        rb := Buffer(len, 0)
        f.RawRead(rb, len)
        return rb
    } finally {
        f.Close()
    }
}

BinToText(buf) {
    ; Bytes as characters, so a plain substring search can prove that no PIN and
    ; no plaintext appears anywhere in the file.
    s := ""
    Loop buf.Size
        s .= Chr(NumGet(buf, A_Index - 1, "UChar"))
    return s
}

CloneBuf(buf) {
    c := Buffer(buf.Size, 0)
    DllCall("kernel32.dll\RtlMoveMemory", "UPtr", c.Ptr, "UPtr", buf.Ptr, "UPtr", buf.Size)
    return c
}




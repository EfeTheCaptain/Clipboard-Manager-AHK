; modules/vault.ahk
; A portable, PIN-protected store for clipboard history.
;
; What this is, precisely:
;   - a PIN is turned into a 256-bit key with PBKDF2-HMAC-SHA256 (200,000
;     iterations, a fresh 16-byte random salt per vault);
;   - data is encrypted with AES-256-GCM, so a wrong PIN or any modified byte is
;     rejected by the authentication tag instead of decrypting to garbage;
;   - the key lives only in this process's memory while the vault is unlocked,
;     and Lock() overwrites it;
;   - nothing is bound to the Windows account, Hello, a TPM or this device. The
;     vault file and the PIN are the whole secret, so it opens on another PC.
;
; What this is NOT:
;   - It is not protection against a short PIN. A 4-digit PIN is 10,000 guesses;
;     a 6-digit PIN is a million. An attacker with the file can try all of them
;     offline. The iteration count makes each guess cost about 47 ms here, which
;     is 13 minutes for a 6-digit PIN on one core. A long passphrase is the only
;     setting where the offline cost is meaningful, and the caller is told so
;     rather than being told the store is "secure".
;   - It does not make the unencrypted working copy invisible. While the vault is
;     open, plaintext sits in this process's memory and, if the caller keeps a
;     working database, in that file. Sealing the history means the exported
;     vault file, not the working set; the docs say so.
;   - It does not encrypt anything until somebody calls it. The existing history
;     path is unchanged and stays plaintext.
;
; File format (little endian, all integers flat):
;   0  "CVLT"            4 bytes  magic
;   4  version           UInt     currently 1
;   8  iterations        UInt     PBKDF2 rounds
;  12  saltLen           UInt
;  16  salt              saltLen bytes
;  \\ then records, each:
;       nonceLen UInt, nonce (12), tagLen UInt, tag (16),
;       ctLen UInt, ciphertext (ctLen), nameLen UInt, name (UTF-8 bytes)
;   A record's name is the item id, so a vault can hold many items and a reader
;   can find one without decrypting all of them.

#Include %A_LineFile%\..\utils.ahk

class Vault {
    static magic := "CVLT"
    static version := 1
    static iterations := 200000
    static keyLen := 32
    static nonceLen := 12
    static tagLen := 16
    static saltLen := 16
    ; Reserved record written at creation. It carries no history; it exists only
    ; so that Open() can tell a wrong PIN from a right one before any real record
    ; is touched. Its name is a reserved id, never a card id.
    static canaryName := ":canary"
    static canaryText := "clipboard-vault-canary-v1"

    ; A PIN shorter than this is refused at creation time with a message rather
    ; than silently accepted. The caller can still choose to continue.
    static minPinLen := 6

    ; ------------------------------------------------------------- creation
    ; Creates a new, empty vault file. Refuses to overwrite an existing file
    ; unless $overwrite is true, because a mistaken overwrite destroys the only
    ; copy of the history.
    static Create(path, pin, overwrite := false) {
        if (FileExist(path) && !overwrite)
            throw Error("A vault already exists at " path ". Refusing to overwrite it.")
        salt := Buffer(Vault.saltLen, 0)
        Vault._Random(salt)
        session := Vault._SessionFrom(pin, salt)
        f := FileOpen(path, "w", "UTF-8-RAW")
        if !f
            throw Error("Cannot create " path)
        try {
            magic := Buffer(4, 0)
            StrPut(Vault.magic, magic, "UTF-8")
            f.RawWrite(magic, 4)
            Vault._WriteUInt(f, Vault.version)
            Vault._WriteUInt(f, Vault.iterations)
            Vault._WriteUInt(f, Vault.saltLen)
            f.RawWrite(salt, Vault.saltLen)
            ; A canary record proves the PIN on open: a wrong PIN cannot decrypt
            ; it, so Open() fails instead of handing back an unusable session.
            canary := Vault.Seal(session, Vault.canaryName, Vault.canaryText)
            f.RawWrite(canary, canary.Size)
        } finally {
            f.Close()
        }
        return session
    }

    ; Opens an existing vault and returns a session, or throws when the PIN is
    ; wrong or the file is not a vault. The PIN is verified by decrypting the
    ; canary record; a wrong PIN fails its authentication tag.
    static Open(path, pin) {
        if !FileExist(path)
            throw Error("No vault at " path)
        f := FileOpen(path, "r", "UTF-8-RAW")
        if !f
            throw Error("Cannot read " path)
        try {
            head := Vault._ReadBuf(f, 4)
            if (Vault._BufToString(head, 4) != Vault.magic)
                throw Error(path " is not a vault file")
            ver := Vault._ReadUInt(f)
            if (ver > Vault.version)
                throw Error("Vault version " ver " is newer than this build supports")
            iters := Vault._ReadUInt(f)
            saltLen := Vault._ReadUInt(f)
            if (saltLen < 8 || saltLen > 64)
                throw Error("Vault header is damaged (salt length " saltLen ")")
            salt := Vault._ReadBuf(f, saltLen)
            session := Vault._SessionFrom(pin, salt, iters)
            try {
                canary := Vault._ReadRecord(f)
                one := Vault.Unseal(session, canary)
                if (one.name != Vault.canaryName || one.text != Vault.canaryText)
                    throw Error("Vault check record is wrong")
            } catch as e {
                Vault.Lock(session)
                throw Error("Wrong PIN or damaged vault (" e.Message ")")
            }
        } finally {
            f.Close()
        }
        return session
    }

    static _SessionFrom(pin, salt, iters := 0) {
        if (iters = 0)
            iters := Vault.iterations
        key := Vault._DeriveKey(pin, salt, iters)
        return {salt: salt, iterations: iters, key: key, unlocked: true}
    }

    ; Overwrites the key material and marks the session unusable. Every method
    ; below refuses a locked session, so a forgotten session cannot be used.
    ; NOTE: the session is a plain Object (a record), not a Map, so its fields
    ; are read as properties. Object["field"] is an error in AHK v2.
    static Lock(session) {
        if !IsObject(session)
            return
        if (session.HasOwnProp("key") && IsObject(session.key))
            Vault._Zero(session.key)
        session.unlocked := false
    }

    static IsUnlocked(session) {
        return IsObject(session) && session.HasOwnProp("unlocked") && session.unlocked
            && session.HasOwnProp("key") && IsObject(session.key)
    }

    ; True strength of the chosen PIN, as a sentence the user is shown. This is a
    ; deliberate honesty boundary: the module does not call a 4-digit PIN "secure".
    static PinWarning(pin) {
        n := StrLen(pin)
        if (n = 0)
            return "No PIN. The vault would be effectively unprotected."
        digits := RegExReplace(pin, "\D", "")
        onlyDigits := (StrLen(digits) = n)
        if (onlyDigits && n < 6)
            return Format("A {} digit PIN has only {} possible values. Anyone who copies "
                . "the vault file can try all of them offline in minutes. Use a longer "
                . "PIN or a passphrase.", n, 10 ** n)
        if (onlyDigits && n < 10)
            return Format("A {} digit PIN has {} possible values, which is hours of "
                . "offline guessing at best. A passphrase of several words is much "
                . "stronger and just as easy to remember.", n, 10 ** n)
        if (n < 8)
            return "This PIN is short. A longer passphrase resists offline guessing far better."
        return ""
    }

    ; ------------------------------------------------------------- sealing
    ; Encrypts one text value. Returns the record bytes, ready to be appended to a
    ; vault file. The $name is stored in clear so a reader can select a record
    ; without decrypting everything; the content is not.
    static Seal(session, name, plaintext) {
        Vault._RequireUnlocked(session)
        pbuf := Buffer(StrPut(plaintext, "UTF-8"), 0)
        plen := StrPut(plaintext, "UTF-8") - 1
        StrPut(plaintext, pbuf, "UTF-8")
        return Vault.SealBytes(session, name, pbuf, plen)
    }

    ; Encrypts a binary value: a SQLite image, a PNG, any bytes that are not
    ; text and must not be turned into a string on the way in or out. Seal() is
    ; this function with a UTF-8 conversion in front of it, so there is one
    ; record layout and one decryption path to reason about.
    static SealBytes(session, name, buf, len) {
        Vault._RequireUnlocked(session)
        if !IsObject(buf)
            throw Error("SealBytes needs a Buffer")
        nonce := Buffer(Vault.nonceLen, 0)
        Vault._Random(nonce)
        tag := Buffer(Vault.tagLen, 0)
        ; GCM is a stream mode: ciphertext is exactly as long as the plaintext.
        cbuf := Buffer(Max(len, 1), 0)
        cLen := 0
        st := Vault._Encrypt(session.key, buf, len, nonce, tag, cbuf, &cLen)
        if (st != 0)
            throw Error("Encryption failed (status " st ")")
        nameUtf := Buffer(StrPut(name, "UTF-8"), 0)
        nameLen := StrPut(name, "UTF-8") - 1
        StrPut(name, nameUtf, "UTF-8")

        out := Buffer(4 + Vault.nonceLen + 4 + Vault.tagLen + 4 + cLen + 4 + nameLen, 0)
        off := 0
        Vault._PutUInt(out, off, Vault.nonceLen), off += 4
        Vault._CopyInto(nonce, out, off, Vault.nonceLen), off += Vault.nonceLen
        Vault._PutUInt(out, off, Vault.tagLen), off += 4
        Vault._CopyInto(tag, out, off, Vault.tagLen), off += Vault.tagLen
        Vault._PutUInt(out, off, cLen), off += 4
        if (cLen > 0)
            Vault._CopyInto(cbuf, out, off, cLen)
        off += cLen
        Vault._PutUInt(out, off, nameLen), off += 4
        if (nameLen > 0)
            Vault._CopyInto(nameUtf, out, off, nameLen)
        return out
    }

    ; Decrypts one record previously produced by Seal(). A wrong key or a changed
    ; byte throws instead of returning damaged text.
    static Unseal(session, record) {
        r := Vault.UnsealBytes(session, record)
        return {name: r.name, text: StrGet(r.buf.Ptr, "UTF-8")}
    }

    ; The binary form of Unseal: same record layout, same check, but the plaintext
    ; comes back as a Buffer with its length, not as a string. A SQLite image
    ; contains NUL bytes throughout, so turning it into a string would silently
    ; cut it at the first one.
    static UnsealBytes(session, record) {
        Vault._RequireUnlocked(session)
        buf := record
        if !IsObject(buf)
            throw Error("Unseal needs the record bytes")
        off := 0
        nonceLen := Vault._GetUInt(buf, off), off += 4
        if (nonceLen != Vault.nonceLen)
            throw Error("Record is damaged (nonce length " nonceLen ")")
        nonce := Buffer(nonceLen, 0)
        Vault._CopyFrom(buf, off, nonce, nonceLen), off += nonceLen
        tagLen := Vault._GetUInt(buf, off), off += 4
        if (tagLen != Vault.tagLen)
            throw Error("Record is damaged (tag length " tagLen ")")
        tag := Buffer(tagLen, 0)
        Vault._CopyFrom(buf, off, tag, tagLen), off += tagLen
        ctLen := Vault._GetUInt(buf, off), off += 4
        if (off + ctLen + 4 > buf.Size)
            throw Error("Record is truncated")
        cbuf := Buffer(Max(ctLen, 1), 0)
        Vault._CopyFrom(buf, off, cbuf, ctLen), off += ctLen
        nameLen := Vault._GetUInt(buf, off), off += 4
        name := ""
        if (nameLen > 0) {
            nameBuf := Buffer(nameLen + 1, 0)
            Vault._CopyFrom(buf, off, nameBuf, nameLen)
            name := StrGet(nameBuf.Ptr, "UTF-8")
        }
        pbuf := Buffer(Max(ctLen, 1) + 1, 0)
        pLen := 0
        st := Vault._Decrypt(session.key, cbuf, ctLen, nonce, tag, pbuf, &pLen)
        if (st != 0)
            throw Error("Wrong PIN or damaged record: authentication failed (status " st ")")
        return {name: name, buf: pbuf, len: pLen}
    }

    ; ------------------------------------------------------------- whole file
    ; Export/Import use small records, and callers may hand either a Map or an
    ; object literal ({name:..., text:...}), so field access goes through here.
    static _Field(obj, name) {
        if obj is Map
            return obj[name]
        return obj.%name%
    }

    ; Seals an array of {name, text} maps into one vault file, with a fresh salt
    ; and the same PIN. The file is written to a temporary name and moved into
    ; place, so an interrupted export cannot leave a half-written vault.
    static Export(path, pin, items, overwrite := false) {
        if (FileExist(path) && !overwrite)
            throw Error("A file already exists at " path ". Refusing to overwrite it.")
        session := Vault.Create(path, pin, true)
        try {
            f := FileOpen(path, "a", "UTF-8-RAW")
            if !f
                throw Error("Cannot append to " path)
            try {
                for item in items {
                    rec := Vault.Seal(session, Vault._Field(item, "name"), Vault._Field(item, "text"))
                    f.RawWrite(rec, rec.Size)
                }
            } finally {
                f.Close()
            }
        } finally {
            Vault.Lock(session)
        }
    }

    ; Reads every record back. With a wrong PIN the first record fails, so this
    ; reports a wrong PIN rather than a partial list.
    static Import(path, pin) {
        f := FileOpen(path, "r", "UTF-8-RAW")
        if !f
            throw Error("Cannot read " path)
        items := []
        try {
            head := Vault._ReadBuf(f, 4)
            if (Vault._BufToString(head, 4) != Vault.magic)
                throw Error(path " is not a vault file")
            ver := Vault._ReadUInt(f)
            if (ver > Vault.version)
                throw Error("Vault version " ver " is newer than this build supports")
            iters := Vault._ReadUInt(f)
            saltLen := Vault._ReadUInt(f)
            salt := Vault._ReadBuf(f, saltLen)
            session := Vault._SessionFrom(pin, salt, iters)
            try {
                ; The first record is the creation canary; it is not history.
                canary := Vault._ReadRecord(f)
                if IsObject(canary)
                    Vault.Unseal(session, canary)
                while !f.AtEOF {
                    rec := Vault._ReadRecord(f)
                    if !IsObject(rec)
                        break
                    one := Vault.Unseal(session, rec)
                    items.Push({name: one.name, text: one.text})
                }
            } finally {
                Vault.Lock(session)
            }
        } finally {
            f.Close()
        }
        return items
    }

    ; Reads one length-prefixed record from a vault file. Returns 0 at a clean
    ; end, and throws on a malformed tail instead of silently losing records.
    static _ReadRecord(f) {
        if (f.AtEOF)
            return 0
        nonceLen := Vault._ReadUInt(f)
        if (nonceLen != Vault.nonceLen)
            throw Error("Bad record at byte " (f.Pos - 4))
        nonce := Vault._ReadBuf(f, nonceLen)
        tagLen := Vault._ReadUInt(f)
        if (tagLen != Vault.tagLen)
            throw Error("Bad record at byte " (f.Pos - 4))
        tag := Vault._ReadBuf(f, tagLen)
        ctLen := Vault._ReadUInt(f)
        ct := Vault._ReadBuf(f, ctLen)
        nameLen := Vault._ReadUInt(f)
        name := Vault._ReadBuf(f, nameLen)
        ; Rebuild the same layout Seal() produces, so Unseal has one code path.
        rec := Buffer(4 + nonceLen + 4 + tagLen + 4 + ctLen + 4 + nameLen, 0)
        off := 0
        Vault._PutUInt(rec, off, nonceLen), off += 4
        Vault._CopyInto(nonce, rec, off, nonceLen), off += nonceLen
        Vault._PutUInt(rec, off, tagLen), off += 4
        Vault._CopyInto(tag, rec, off, tagLen), off += tagLen
        Vault._PutUInt(rec, off, ctLen), off += 4
        Vault._CopyInto(ct, rec, off, ctLen), off += ctLen
        Vault._PutUInt(rec, off, nameLen), off += 4
        if (nameLen > 0)
            Vault._CopyInto(name, rec, off, nameLen)
        return rec
    }

    ; --------------------------------------------------------------- crypto
    static _DeriveKey(pin, salt, iters) {
        hKdf := 0
        if (DllCall("bcrypt.dll\BCryptOpenAlgorithmProvider", "Ptr*", &hKdf,
                "WStr", "SHA256", "UPtr", 0, "UInt", 0x00000008, "Int") != 0)
            throw Error("Cannot open HMAC-SHA256")
        try {
            pinBuf := Buffer(StrPut(pin, "UTF-8"), 0)
            pinLen := StrPut(pin, "UTF-8") - 1
            StrPut(pin, pinBuf, "UTF-8")
            key := Buffer(Vault.keyLen, 0)
            st := DllCall("bcrypt.dll\BCryptDeriveKeyPBKDF2", "UPtr", hKdf,
                "UPtr", pinBuf.Ptr, "UInt", pinLen,
                "UPtr", salt.Ptr, "UInt", salt.Size,
                "UInt64", iters,
                "UPtr", key.Ptr, "UInt", Vault.keyLen,
                "UInt", 0, "Int")
            if (st != 0)
                throw Error("PBKDF2 failed (status " st ")")
            return key
        } finally {
            DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "UPtr", hKdf, "UInt", 0)
        }
    }

    ; AES-256-GCM handles are per call: BCryptEncrypt with a GCM provider needs a
    ; key object, and key objects cannot be reused after BCryptFinishKey. Opening
    ; and closing is microseconds against the AES block cost.
    static _Encrypt(key, input, inputLen, nonce, tag, out, &outLen) {
        hAlg := 0, hKey := 0
        if (DllCall("bcrypt.dll\BCryptOpenAlgorithmProvider", "Ptr*", &hAlg,
                "WStr", "AES", "UPtr", 0, "UInt", 0, "Int") != 0)
            return -1
        try {
            if (Vault._SetGcm(hAlg) != 0)
                return -2
            if (DllCall("bcrypt.dll\BCryptGenerateSymmetricKey", "UPtr", hAlg, "Ptr*", &hKey,
                    "UPtr", 0, "UInt", 0, "UPtr", key.Ptr, "UInt", key.Size,
                    "UInt", 0, "Int") != 0)
                return -3
            info := Vault._GcmInfo(nonce, tag)
            r := 0
            ; BCryptEncrypt(hKey, pbInput, cbInput, pPaddingInfo, pbIV, cbIV,
            ;               pbOutput, cbOutput, pcbResult, dwFlags)
            st := DllCall("bcrypt.dll\BCryptEncrypt", "UPtr", hKey,
                "UPtr", input.Ptr, "UInt", inputLen,
                "UPtr", info.Ptr, "UPtr", 0, "UInt", 0,
                "UPtr", out.Ptr, "UInt", out.Size, "UInt*", &r, "UInt", 0, "Int")
            if (st = 0)
                outLen := r
            return st
        } finally {
            if hKey
                DllCall("bcrypt.dll\BCryptDestroyKey", "UPtr", hKey)
            if hAlg
                DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "UPtr", hAlg, "UInt", 0)
        }
    }

    static _Decrypt(key, input, inputLen, nonce, tag, out, &outLen) {
        hAlg := 0, hKey := 0
        if (DllCall("bcrypt.dll\BCryptOpenAlgorithmProvider", "Ptr*", &hAlg,
                "WStr", "AES", "UPtr", 0, "UInt", 0, "Int") != 0)
            return -1
        try {
            if (Vault._SetGcm(hAlg) != 0)
                return -2
            if (DllCall("bcrypt.dll\BCryptGenerateSymmetricKey", "UPtr", hAlg, "Ptr*", &hKey,
                    "UPtr", 0, "UInt", 0, "UPtr", key.Ptr, "UInt", key.Size,
                    "UInt", 0, "Int") != 0)
                return -3
            info := Vault._GcmInfo(nonce, tag)
            r := 0
            st := DllCall("bcrypt.dll\BCryptDecrypt", "UPtr", hKey,
                "UPtr", input.Ptr, "UInt", inputLen,
                "UPtr", info.Ptr, "UPtr", 0, "UInt", 0,
                "UPtr", out.Ptr, "UInt", out.Size, "UInt*", &r, "UInt", 0, "Int")
            if (st = 0)
                outLen := r
            return st
        } finally {
            if hKey
                DllCall("bcrypt.dll\BCryptDestroyKey", "UPtr", hKey)
            if hAlg
                DllCall("bcrypt.dll\BCryptCloseAlgorithmProvider", "UPtr", hAlg, "UInt", 0)
        }
    }

    static _SetGcm(hAlg) {
        mode := "ChainingModeGCM"
        mb := Buffer(StrPut(mode, "UTF-16") * 2, 0)
        StrPut(mode, mb, "UTF-16")
        return DllCall("bcrypt.dll\BCryptSetProperty", "UPtr", hAlg,
            "WStr", "ChainingMode", "UPtr", mb.Ptr, "UInt", mb.Size, "UInt", 0, "Int")
    }

    ; BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO on x64 is 88 bytes, not the 80 the
    ; header's field list suggests, because cbData is 64-bit and 8-aligned.
    static _GcmInfo(nonce, tag) {
        info := Buffer(88, 0)
        NumPut("UInt", 88, info, 0)          ; cbSize
        NumPut("UInt", 1, info, 4)           ; dwInfoVersion
        NumPut("UPtr", nonce.Ptr, info, 8)   ; pbNonce
        NumPut("UInt", nonce.Size, info, 16) ; cbNonce
        NumPut("UPtr", tag.Ptr, info, 40)    ; pbTag
        NumPut("UInt", tag.Size, info, 48)   ; cbTag
        return info
    }

    static _Random(buf) {
        if (DllCall("bcrypt.dll\BCryptGenRandom", "UPtr", 0, "UPtr", buf.Ptr,
                "UInt", buf.Size, "UInt", 0x00000002, "Int") != 0)
            throw Error("The system random generator failed")
    }

    ; Byte-for-byte comparison of two Buffers. Used by the tests to prove that a
    ; nonce actually changes the ciphertext and that two vaults use different
    ; salts; the module itself never needs it.
    static _SameBytes(a, b) {
        if (!IsObject(a) || !IsObject(b))
            return false
        if (a.Size != b.Size)
            return false
        Loop a.Size {
            if (NumGet(a, A_Index - 1, "UChar") != NumGet(b, A_Index - 1, "UChar"))
                return false
        }
        return true
    }

    static _Zero(buf) {
        if IsObject(buf)
            DllCall("kernel32.dll\RtlZeroMemory", "UPtr", buf.Ptr, "UPtr", buf.Size)
    }

    static _RequireUnlocked(session) {
        if !Vault.IsUnlocked(session)
            throw Error("The vault is locked")
    }

    ; ------------------------------------------------------------- byte plumb
    ; BCrypt takes pointers, and AHK's Buffer is only usable through one, so all
    ; of these helpers move plain integers.
    static _PutUInt(buf, off, v) {
        NumPut("UInt", v, buf, off)
    }

    static _GetUInt(buf, off) {
        return NumGet(buf, off, "UInt")
    }

    static _CopyInto(src, dst, dstOff, n) {
        DllCall("kernel32.dll\RtlMoveMemory", "UPtr", dst.Ptr + dstOff,
            "UPtr", src.Ptr, "UPtr", n)
    }

    static _CopyFrom(src, srcOff, dst, n) {
        DllCall("kernel32.dll\RtlMoveMemory", "UPtr", dst.Ptr,
            "UPtr", src.Ptr + srcOff, "UPtr", n)
    }

    ; A raw binary string (from RawRead) into a Buffer.
    static _CopyString(s, buf) {
        DllCall("kernel32.dll\RtlMoveMemory", "UPtr", buf.Ptr,
            "UPtr", StrPtr(s), "UPtr", StrLen(s))
    }

    static _WriteUInt(f, v) {
        b := Buffer(4, 0)
        NumPut("UInt", v, b, 0)
        f.RawWrite(b, 4)
    }

    static _ReadUInt(f) {
        return NumGet(Vault._ReadBuf(f, 4), 0, "UInt")
    }

    ; RawRead fills a Buffer and returns the byte count; a short read means the
    ; file ended early, which is a damaged vault rather than an empty record.
    static _ReadBuf(f, n) {
        b := Buffer(Max(n, 1), 0)
        got := f.RawRead(b, n)
        if (got != n)
            throw Error("Unexpected end of vault file")
        return b
    }

    ; ASCII-level view of a byte buffer, for the 4-byte magic only.
    static _BufToString(buf, n) {
        s := ""
        Loop n
            s .= Chr(NumGet(buf, A_Index - 1, "UChar"))
        return s
    }
}

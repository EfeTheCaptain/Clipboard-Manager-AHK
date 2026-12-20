; modules/store.ahk
; PIN-protected live history storage.
;
; What is on disk:
;   <store>              one CVLT file: header, creation canary and a sealed
;                        record named ":database" containing sqlite3_serialize's
;                        complete image (items, card columns and FTS5 index).
;   <store>.files/<id>   separately stored content (for example PNG bytes), each
;                        an independently sealed CVLT record, never a plaintext
;                        payload. The id is a SHA-256 hex fingerprint.
;
; There is no plaintext SQLite file, no SQLite WAL and no plaintext payload
; folder. The live database is opened on :memory:. journal_mode=MEMORY and
; temp_store=MEMORY keep SQLite's journal and temporary b-trees out of disk
; files. Saving serializes the complete image and replaces the sealed file via a
; same-directory temporary file and MoveFileEx(REPLACE_EXISTING|WRITE_THROUGH).
;
; Cryptography is not invented here: Vault already uses PBKDF2-HMAC-SHA256 and
; AES-256-GCM through Windows bcrypt. A wrong PIN or an authenticated-record
; change both fail GCM authentication; those two cases cannot honestly be told
; apart. Structural damage (bad magic, truncation, impossible lengths) is
; reported separately.
;
; Honest limits:
;   - Plaintext rows and the key exist in process memory while unlocked. UI lock
;     hides the window and deliberately leaves the key available for capture, as
;     agreed. Locking the UI is not wiping process memory.
;   - Windows can swap process memory; temp_store=MEMORY is not a guarantee that
;     the OS never pages plaintext. SSD wear-levelling can retain old ciphertext.
;   - Saving rewrites the database image. A debounce avoids doing that for every
;     copy, but very large histories need measurement before this design is
;     called fast. Nothing here claims otherwise.

#Include %A_LineFile%\..\vault.ahk
#Include %A_LineFile%\..\cards.ahk

class SecureStore {
    static session := 0
    static path := ""
    static blobDir := ""
    static canaryRecord := 0
    static dirty := false
    static lastError := ""
    static debounceMs := 1000
    static dbRecordName := ":database"

    ; Opens or creates a store. Returns {ok, reason, path}. No caller needs to
    ; catch the ordinary wrong-PIN case; structural and I/O failures are returned
    ; too, with a reason that can be shown without pretending the file was read.
    static Open(path, pin, allowCreate := false) {
        if SecureStore.session
            return {ok: false, reason: "store_already_open", path: path}
        SecureStore.lastError := ""
        if !FileExist(path) {
            if !allowCreate
                return {ok: false, reason: "no_store", path: path}
            try {
                session := Vault.Create(path, pin, false)
                SecureStore.session := session
                SecureStore.path := path
                SecureStore.blobDir := path ".files"
                main := SecureStore._ReadMain(session)
                SecureStore.canaryRecord := main.canary
                SQLiteTest.InitMemory()
                Cards.EnsureSchema()
                SecureStore.dirty := true
                SecureStore.Save()
                return {ok: true, reason: "created", path: path}
            } catch as e {
                SecureStore._AbortOpen()
                return {ok: false, reason: "create_failed", detail: e.Message, path: path}
            }
        }
        size := 0
        try size := FileGetSize(path)
        if (size = 0)
            return {ok: false, reason: "empty_file", path: path}
        session := 0
        try {
            main := SecureStore._ReadHeader(path)
            session := Vault._SessionFrom(pin, main.salt, main.iters)
            recs := SecureStore._ReadRecords(main.file, session)
            ; _ReadRecords authenticates the canary first and returns the db image.
            if !recs.db
                throw Error("The store has no database record")
            SQLiteTest.LoadImage(recs.db.buf, recs.db.len)
            SecureStore.session := session
            SecureStore.path := path
            SecureStore.blobDir := path ".files"
            SecureStore.canaryRecord := recs.canary
            SecureStore.dirty := false
            return {ok: true, reason: "opened", path: path}
        } catch as e {
            if session
                Vault.Lock(session)
            try SQLiteTest.Close()
            reason := (e.Message ~= "authentication failed") ? "unlock_failed" : "damaged_store"
            return {ok: false, reason: reason, detail: e.Message, path: path}
        }
    }

    ; Header plus canary, used immediately after Vault.Create, which has already
    ; derived the session and written both.
    static _ReadMain(session) {
        head := SecureStore._ReadHeader(SecureStore.path)
        recs := SecureStore._ReadRecords(head.file, session)
        return {canary: recs.canary}
    }

    static _ReadHeader(path) {
        f := FileOpen(path, "r", "UTF-8-RAW")
        if !f
            throw Error("Cannot read " path)
        ; The caller owns the returned File and passes it to _ReadRecords, whose
        ; finally closes it. Keeping it open here is deliberate, not a leak.
        magic := Vault._BufToString(Vault._ReadBuf(f, 4), 4)
        if (magic != Vault.magic) {
            f.Close()
            throw Error(path " is not a CVLT store")
        }
        ver := Vault._ReadUInt(f)
        if (ver < 1 || ver > Vault.version) {
            f.Close()
            throw Error("Unsupported store version " ver)
        }
        iters := Vault._ReadUInt(f)
        if (iters < 1) {
            f.Close()
            throw Error("Invalid key derivation count")
        }
        saltLen := Vault._ReadUInt(f)
        if (saltLen != Vault.saltLen) {
            f.Close()
            throw Error("Invalid salt length " saltLen)
        }
        salt := Vault._ReadBuf(f, saltLen)
        return {file: f, iters: iters, salt: salt}
    }

    ; Reads and authenticates the canary before any database byte is used. A
    ; second record named :database is required for an existing store; additional
    ; records are rejected rather than silently ignored, because this writer
    ; never produces them and ignoring one could hide damage.
    static _ReadRecords(f, session) {
        canary := 0, db := 0
        try {
            canary := Vault._ReadRecord(f)
            if !IsObject(canary)
                throw Error("The store has no canary")
            plain := Vault.Unseal(session, canary)
            if (plain.name != Vault.canaryName || plain.text != Vault.canaryText)
                throw Error("The canary is not a clipboard store canary")
            while !f.AtEOF {
                rec := Vault._ReadRecord(f)
                if !IsObject(rec)
                    break
                one := Vault.UnsealBytes(session, rec)
                if (one.name = SecureStore.dbRecordName) {
                    if db
                        throw Error("The store contains two database records")
                    db := one
                } else {
                    throw Error("Unexpected record [" one.name "] in the store")
                }
            }
            return {canary: canary, db: db}
        } finally {
            f.Close()
        }
    }

    ; --------------------------------------------------------------- saving
    static MarkDirty() {
        SecureStore.dirty := true
        SetTimer(SecureStore._DebouncedSaveTimer(), -SecureStore.debounceMs)
    }

    ; One stored bound _DebouncedSave timer object: SetTimer matches timers by
    ; object identity and every ObjBindMethod call creates a new object, so
    ; Close()'s fresh-instance cancel never stopped an armed debounce (same
    ; proven pattern as Picker._SearchTimer, probed 2026-12-20). Sharing one
    ; object also makes MarkDirty a true debounce: re-arming resets the wait.
    static _debouncedSaveFn := 0
    static _DebouncedSaveTimer() {
        if (!SecureStore._debouncedSaveFn)
            SecureStore._debouncedSaveFn := ObjBindMethod(SecureStore, "_DebouncedSave")
        return SecureStore._debouncedSaveFn
    }

    static _DebouncedSave() {
        if !SecureStore.session || !SecureStore.dirty
            return false
        try {
            SecureStore.Save()
            return true
        } catch as e {
            ; Keep dirty=true so the next copy or shutdown tries again. The error
            ; is visible to the product; claiming "saved" here would lose history.
            SecureStore.lastError := e.Message
            return false
        }
    }

    static Save() {
        SecureStore._RequireOpen()
        image := SQLiteTest.Serialize()
        dbRec := Vault.SealBytes(SecureStore.session, SecureStore.dbRecordName, image.buf, image.len)
        SecureStore._WriteMainAtomic([SecureStore.canaryRecord, dbRec])
        SecureStore.dirty := false
        SecureStore.lastError := ""
        return {ok: true, bytes: FileGetSize(SecureStore.path)}
    }

    static _WriteMainAtomic(records) {
        tmp := SecureStore.path ".tmp"
        f := FileOpen(tmp, "w", "UTF-8-RAW")
        if !f
            throw Error("Cannot create " tmp)
        try {
            magic := Buffer(4, 0)
            StrPut(Vault.magic, magic, "UTF-8")
            f.RawWrite(magic, 4)
            Vault._WriteUInt(f, Vault.version)
            Vault._WriteUInt(f, SecureStore.session.iterations)
            Vault._WriteUInt(f, SecureStore.session.salt.Size)
            f.RawWrite(SecureStore.session.salt, SecureStore.session.salt.Size)
            ; A CVLT record is self-delimiting: nonce, tag, ciphertext and name
            ; each carry their own length. Adding a record length here would make
            ; Vault._ReadRecord interpret those bytes as the nonce length.
            for rec in records
                f.RawWrite(rec, rec.Size)
        } finally {
            f.Close()
        }
        SecureStore._Replace(tmp, SecureStore.path)
    }

    static _Replace(tmp, path) {
        ; MOVEFILE_REPLACE_EXISTING=1, MOVEFILE_WRITE_THROUGH=2. The temporary
        ; file is beside the destination, so the replacement cannot cross volumes.
        if !DllCall("kernel32.dll\MoveFileExW", "WStr", tmp, "WStr", path, "UInt", 0x3)
            throw Error("Cannot replace " path " (Windows error " DllCall("kernel32.dll\GetLastError", "UInt") ")")
    }

    ; ------------------------------------------------------ separate content
    ; ids are fingerprints, not user paths. Refusing separators and other names
    ; keeps a damaged database from turning a payload id into an arbitrary file
    ; delete or write.
    static _BlobPath(id) {
        if !RegExMatch(id, "^[0-9a-fA-F]{64}$")
            throw Error("A payload id must be a SHA-256 hex fingerprint")
        return SecureStore.blobDir "\" StrLower(id) ".cbin"
    }

    static PutBlob(buf, len) {
        SecureStore._RequireOpen()
        if !IsObject(buf) || len < 0 || buf.Size < len
            throw Error("PutBlob needs a Buffer and its byte length")
        id := Hash.FingerprintBytes(buf)
        path := SecureStore._BlobPath(id)
        if !DirExist(SecureStore.blobDir)
            DirCreate(SecureStore.blobDir)
        rec := Vault.SealBytes(SecureStore.session, "blob:" id, buf, len)
        tmp := path ".tmp"
        f := FileOpen(tmp, "w", "UTF-8-RAW")
        if !f
            throw Error("Cannot create " tmp)
        try {
            f.RawWrite(rec, rec.Size)
        } finally {
            f.Close()
        }
        SecureStore._Replace(tmp, path)
        return {id: id, bytes: len}
    }

    ; Returns {id, buf, len}; 0 means no such payload. Authentication failure is
    ; not converted to an empty image: it throws and names damaged ciphertext.
    static GetBlob(id) {
        SecureStore._RequireOpen()
        path := SecureStore._BlobPath(id)
        if !FileExist(path)
            return 0
        f := FileOpen(path, "r", "UTF-8-RAW")
        if !f
            throw Error("Cannot read " path)
        try {
            rec := Vault._ReadRecord(f)
            if !IsObject(rec)
                throw Error("Empty payload record")
            if !f.AtEOF
                throw Error("Extra bytes after payload record")
            one := Vault.UnsealBytes(SecureStore.session, rec)
            if (one.name != "blob:" StrLower(id))
                throw Error("Payload id does not match its encrypted name")
            return {id: StrLower(id), buf: one.buf, len: one.len}
        } finally {
            f.Close()
        }
    }

    static DeleteBlob(id) {
        SecureStore._RequireOpen()
        path := SecureStore._BlobPath(id)
        if FileExist(path)
            FileDelete(path)
    }

    ; --------------------------------------------------------------- closing
    ; True when $pin would open this store, without replacing the live session.
    ; The UI lock keeps capture running and may keep the derived key in memory,
    ; but showing the history again must still require the PIN. Verification
    ; derives a separate key from the same salt and authenticates the canary, then
    ; wipes that temporary key. A wrong PIN therefore cannot reveal the window.
    static VerifyPin(pin) {
        SecureStore._RequireOpen()
        if (pin = "")
            return false
        session := 0
        try {
            session := Vault._SessionFrom(pin, SecureStore.session.salt, SecureStore.session.iterations)
            plain := Vault.Unseal(session, SecureStore.canaryRecord)
            return (plain.name = Vault.canaryName && plain.text = Vault.canaryText)
        } catch {
            return false
        } finally {
            if session
                Vault.Lock(session)
        }
    }

    static Flush() {
        if !SecureStore.session
            return {ok: false, reason: "not_open"}
        if !SecureStore.dirty
            return {ok: true, reason: "clean"}
        return SecureStore.Save()
    }

    static Close(save := true) {
        SetTimer(SecureStore._DebouncedSaveTimer(), 0)
        if !SecureStore.session
            return
        if save && SecureStore.dirty
            SecureStore.Save()
        try SQLiteTest.Close()
        Vault.Lock(SecureStore.session)
        SecureStore._Clear()
    }

    static _AbortOpen() {
        try SQLiteTest.Close()
        if SecureStore.session
            Vault.Lock(SecureStore.session)
        SecureStore._Clear()
    }

    static _Clear() {
        SecureStore.session := 0
        SecureStore.path := ""
        SecureStore.blobDir := ""
        SecureStore.canaryRecord := 0
        SecureStore.dirty := false
    }

    static _RequireOpen() {
        if !SecureStore.session || !SQLiteTest.db
            throw Error("The secure store is not open")
    }
}

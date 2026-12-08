; stage0_lib/capture.ahk
; Clipboard capture logic: handler (Critical) + worker
; Dependencies: utils.ahk (QPC, Log, RingBuffer, ClipFmt, ProcInfo),
;               hash.ahk (Hash.Fingerprint), database.ahk (SQLiteTest)
;
; Loading this file starts nothing: the only OnClipboardChange() call is inside
; Init(), which callers invoke explicitly.

class Capture {
    static handlerActive := false
    static workerTimer := 0
    static lastSeq := 0
    static handlerInvocations := 0
    static sequenceBumps := 0
    static onChangeCount := 0
    static currentCopy := Map()  ; tracks current copy being processed
    static copyCount := 0

    ; Initialize: register clipboard listener, start worker timer
    static Init(runId) {
        Log.Open(runId)
        OnClipboardChange(Capture._OnChange)
        Capture.workerTimer := SetTimer(Capture._Worker, 0)  ; run once, re-arm from worker
        Capture._Worker()  ; prime it
    }

    ; Store one already-obtained text value: fingerprint it, insert it, and let a
    ; repeated fingerprint refresh the existing row (D28) instead of adding one.
    ; Empty text is skipped. The caller supplies the text; this method never
    ; touches the clipboard, so it is usable with a disposable database and
    ; synthetic input before real capture is wired to it.
    ; Returns {status, fp, id, ts} where status is inserted/refreshed/skipped_empty.
    static IntakeText(text) {
        if (text = "")
            return {status: "skipped_empty", fp: "", id: 0, ts: 0}
        fp := Hash.Fingerprint(text)
        isNew := SQLiteTest.InsertText(fp, text, "text", StrLen(text), "")
        rows := SQLiteTest.Query("SELECT id, timestamp FROM items WHERE fingerprint = ?", fp)
        return {
            status: isNew ? "inserted" : "refreshed",
            fp: fp,
            id: rows.Length ? rows[1]["id"] : 0,
            ts: rows.Length ? rows[1]["timestamp"] : 0
        }
    }

    ; Store text that _Worker has just read. Never throws: the worker runs from
    ; a timer, so a storage failure must become one log flag instead of a modal
    ; error that stops capture. The returned token is a fixed status string; it
    ; never contains clipboard text or credentials.
    static StoreCapturedText(text) {
        if (text = "")
            return "capture_skipped_empty"
        if !SQLiteTest.db
            return "capture_skipped_no_db"
        try {
            r := Capture.IntakeText(text)
            return "capture_stored_" r.status
        } catch {
            return "capture_store_error"
        }
    }

    ; Clipboard change handler - MUST be tiny (< 2 ms)
    static _OnChange() {
        Critical
        Capture.handlerInvocations++
        qpc := QPC.Now()
        seq := DllCall("user32.dll\GetClipboardSequenceNumber", "UInt")
        
        ; Count sequence bumps per copy (for T1 reporting)
        if seq != Capture.lastSeq && Capture.lastSeq != 0
            Capture.sequenceBumps++
        Capture.lastSeq := seq
        
        ; Enqueue job
        RingBuffer.Push({qpc: qpc, seq: seq})
        
        ; Re-arm worker if not running
        if !Capture.workerTimer
            Capture.workerTimer := SetTimer(Capture._Worker, 0)
    }

    ; Row for the clipboard-open-failure path. Kept as its own method so the
    ; exact CSV line can be exercised without opening the clipboard at all.
    ; Array.Join does not exist in AutoHotkey v2 (F40/F41); JoinLines does.
    ;
    ; The 11 columns here are the ones Log.Write follows with its prepended
    ; run_id, so the finished line matches the 12-column header:
    ;   qpc_us, seq_num, owner_proc, owner_class, fg_proc, fg_title,
    ;   focus_proc, formats, read_time_us, retries, flags
    ; The failed open read nothing, so every data column stays empty and the
    ; reason lives in flags (for example open_failed_after_3s).
    static OpenFailureRow(job, seq, retries, flags) {
        return JoinLines([job.qpc, seq, "", "", "", "", "", "", "", retries, JoinLines(flags, "|")], ",")
    }

    ; Worker: does the real capture work
    static _Worker() {
        Critical Off
        job := RingBuffer.Pop()
        if !job {
            Capture.workerTimer := 0
            return
        }
        
        ; Re-arm for next item
        if RingBuffer.Count() > 0
            Capture.workerTimer := SetTimer(Capture._Worker, 0)
        else
            Capture.workerTimer := 0

        startQpc := QPC.Now()
        seq := job.seq
        retries := 0
        flags := []

        ; Open clipboard with bounded retries (Branch A / Branch B)
        opened := false
        maxRetries := 300  ; ~3 seconds at 10ms intervals
        Loop maxRetries {
            if DllCall("user32.dll\OpenClipboard", "Ptr", 0) {
                opened := true
                break
            }
            ; Check sequence number
            newSeq := DllCall("user32.dll\GetClipboardSequenceNumber", "UInt")
            if newSeq = seq {
                ; Branch A: sequence unchanged - keep retrying
                retries++
                Sleep(10)
            } else {
                ; Branch B: sequence changed - abandon this read
                flags.Push("seq_changed_during_retry")
                Capture.lastSeq := newSeq
                ; Re-enqueue with new sequence number
                RingBuffer.Push({qpc: job.qpc, seq: newSeq})
                return
            }
        }

        if !opened {
            flags.Push("open_failed_after_3s")
            Log.Write(Capture.OpenFailureRow(job, seq, retries, flags), true)
            return
        }

        ; Enumerate formats
        formats := ClipFmt.Enum()
        formatStrs := []
        hasText := false
        hasImage := false
        hasHDROP := false
        textContent := ""
        imageData := ""
        imageFmt := 0
        readStart := QPC.Now()

        for fmt in formats {
            formatStrs.Push(fmt.id ":" fmt.name)
            if fmt.id = 13 || fmt.id = 1 {  ; CF_UNICODETEXT, CF_TEXT
                hasText := true
            } else if fmt.id = 15 {  ; CF_HDROP
                hasHDROP := true
            } else if fmt.name ~= "i)PNG" || fmt.id = 17 || fmt.id = 8 {  ; PNG, CF_DIBV5, CF_DIB
                hasImage := true
            }
        }

        ; Read text first (cheap, always rendered)
        if hasText {
            hData := DllCall("user32.dll\GetClipboardData", "UInt", 13, "Ptr")  ; CF_UNICODETEXT
            if !hData
                hData := DllCall("user32.dll\GetClipboardData", "UInt", 1, "Ptr")  ; CF_TEXT
            if hData {
                size := DllCall("kernel32.dll\GlobalSize", "Ptr", hData, "UPtr")
                ptr := DllCall("kernel32.dll\GlobalLock", "Ptr", hData, "Ptr")
                if ptr {
                    textContent := StrGet(ptr, size // 2, "UTF-16")
                    DllCall("kernel32.dll\GlobalUnlock", "Ptr", hData)
                }
            }
        }

        ; Read image (prefer PNG -> CF_DIBV5 -> CF_DIB)
        if hasImage {
            pngFmt := DllCall("user32.dll\RegisterClipboardFormatW", "Str", "PNG", "UInt")
            imgFmts := [pngFmt, 17, 8]  ; PNG, CF_DIBV5, CF_DIB
            for fmt in imgFmts {
                if fmt = 0
                    continue
                hData := DllCall("user32.dll\GetClipboardData", "UInt", fmt, "Ptr")
                if hData {
                    imageFmt := fmt
                    size := DllCall("kernel32.dll\GlobalSize", "Ptr", hData, "UPtr")
                    ptr := DllCall("kernel32.dll\GlobalLock", "Ptr", hData, "Ptr")
                    if ptr {
                        ; Store raw bytes for fingerprinting
                        buf := Buffer(size)
                        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", buf.Ptr, "Ptr", ptr, "UPtr", size)
                        imageData := buf
                        DllCall("kernel32.dll\GlobalUnlock", "Ptr", hData)
                    }
                    break
                }
            }
        }

        ; Close clipboard
        DllCall("user32.dll\CloseClipboard")

        ; Persist the text only after the clipboard is released: the store uses
        ; WAL with synchronous=FULL, and holding the clipboard during that I/O
        ; would stall every other application. StoreCapturedText never throws,
        ; so a failure becomes one log flag instead of a dialog that halts
        ; capture. Only this fixed status token is logged, never the text.
        if (textContent != "")
            flags.Push(Capture.StoreCapturedText(textContent))

        ; Re-check sequence number (catch-up)
        newSeq := DllCall("user32.dll\GetClipboardSequenceNumber", "UInt")
        if newSeq != seq {
            flags.Push("changed_during_read")
            ; Re-read with new sequence number
            seq := newSeq
            Capture.lastSeq := seq
            ; Note: catch-up recovers ONLY the last copy, not intermediate ones
            ; This is logged as a flag for analysis
        }

        readTimeUs := QPC.Now() - readStart

        ; Source app identification (3 candidates)
        ownerHwnd := DllCall("user32.dll\GetClipboardOwner", "Ptr")
        ownerProc := "", ownerClass := ""
        if ownerHwnd {
            ownerPid := ProcInfo.GetPID(ownerHwnd)
            ownerProc := ProcInfo.GetName(ownerPid)
            ownerClass := ProcInfo.GetClass(ownerHwnd)
        } else {
            flags.Push("owner_missing")
        }

        fgHwnd := DllCall("user32.dll\GetForegroundWindow", "Ptr")
        fgProc := "", fgTitle := ""
        if fgHwnd {
            fgPid := ProcInfo.GetPID(fgHwnd)
            fgProc := ProcInfo.GetName(fgPid)
            fgTitle := ProcInfo.GetTitle(fgHwnd)
        }

        focusHwnd := 0, focusProc := ""
        guiInfo := Buffer(48)
        NumPut(48, guiInfo, 0, "UInt")  ; cbSize
        if DllCall("user32.dll\GetGUIThreadInfo", "UInt", 0, "Ptr", guiInfo.Ptr) {
            focusHwnd := NumGet(guiInfo, 40, "Ptr")  ; hwndFocus
            if focusHwnd {
                focusPid := ProcInfo.GetPID(focusHwnd)
                focusProc := ProcInfo.GetName(focusPid)
            }
        }

        ; Build format string with sizes (byte count, not GlobalSize)
        formatDetails := []
        for fmt in formats {
            hData := DllCall("user32.dll\GetClipboardData", "UInt", fmt.id, "Ptr")
            bytes := 0
            if hData {
                ptr := DllCall("kernel32.dll\GlobalLock", "Ptr", hData, "Ptr")
                if ptr {
                    gsize := DllCall("kernel32.dll\GlobalSize", "Ptr", hData, "UPtr")
                    bytes := gsize  ; Upper bound only
                    DllCall("kernel32.dll\GlobalUnlock", "Ptr", hData)
                }
            }
            formatDetails.Push(fmt.id ":" fmt.name ":" bytes)
        }

        ; Flags
        if hasHDROP
            flags.Push("cf_hdrop")
        if readTimeUs > 200000
            flags.Push("slow_format")
        if Capture.handlerInvocations > 1
            flags.Push("handler_inv:" Capture.handlerInvocations)
        if Capture.sequenceBumps > 0
            flags.Push("seq_bumps:" Capture.sequenceBumps)

        ; Log row
        row := job.qpc ","
            seq ","
            ownerProc "|" ownerClass ","
            fgProc "|" fgTitle ","
            focusProc ","
            JoinLines(formatDetails, ";") ","
            readTimeUs ","
            retries ","
            JoinLines(flags, "|")
        
        Log.Write(row, true)

        ; Reset per-copy counters
        Capture.handlerInvocations := 0
        Capture.sequenceBumps := 0
        Capture.onChangeCount := 0
        Capture.copyCount++

        ; If more items in queue, worker will be re-armed
    }

    ; Get stats for T1 reporting
    static GetStats() {
        return {
            copyCount: Capture.copyCount,
            lastSeq: Capture.lastSeq
        }
    }

    static Shutdown() {
        if Capture.workerTimer
            SetTimer(Capture.workerTimer, 0)
        OnClipboardChange(Capture._OnChange, 0)  ; unregister
        Log.Close()
    }
}

; Helper: DllCall wrapper for GetClipboardSequenceNumber
GetClipboardSequenceNumber() {
    return DllCall("user32.dll\GetClipboardSequenceNumber", "UInt")
}
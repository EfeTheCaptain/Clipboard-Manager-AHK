; stage0_lib/capture.ahk
; Clipboard capture logic: handler (Critical) + worker
; Dependencies: utils.ahk (QPC, Log, RingBuffer, ClipFmt, ProcInfo),
;               hash.ahk (Hash.Fingerprint), database.ahk (SQLiteTest)
;
; Loading this file starts nothing: the only OnClipboardChange() call is inside
; Init(), which callers invoke explicitly.

class Capture {
    static handlerActive := false
    static workerFn := 0         ; timer callback object, kept so it can be deleted
    static armDelayMs := -1      ; one-shot delay; tests lengthen it to time a cancel
    static workerPending := false  ; a one-shot worker timer is armed
    static workerRunning := false  ; a worker is actively draining the queue
    static workerRuns := 0         ; diagnostic count of actual worker starts
    static timerArmFailures := 0   ; diagnostic count of failed SetTimer calls
    static shuttingDown := false
    static lastSeq := 0
    static handlerInvocations := 0
    static sequenceBumps := 0
    static onChangeCount := 0
    static currentCopy := Map()  ; tracks current copy being processed
    static copyCount := 0

    ; Initialize: register the clipboard listener. A worker is armed only when
    ; the first job is enqueued; loading/initializing alone reads no clipboard.
    static Init(runId) {
        Log.Open(runId)
        ; AHK v2 SetTimer rejects an unbound static method reference; keep a
        ; bound object so ArmWorker and Shutdown can both use it.
        Capture.workerFn := ObjBindMethod(Capture, "_Worker")
        Capture.shuttingDown := false
        OnClipboardChange(Capture._OnChange)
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
    ;
    ; The product passes its own store function (kind detection plus the card
    ; columns) through StoreWith(); with nothing set this falls back to the
    ; Stage 0 text insert, so the old tests and probes keep their behaviour.
    static storeFn := 0

    static StoreWith(fn) {
        Capture.storeFn := fn
    }

    static StoreCapturedText(text, hasHtml := false, hasSpreadsheet := false) {
        if (text = "")
            return "capture_skipped_empty"
        if !SQLiteTest.db
            return "capture_skipped_no_db"
        try {
            if Capture.storeFn {
                Capture.storeFn.Call(text, hasHtml, hasSpreadsheet)
                return "capture_stored"
            }
            r := Capture.IntakeText(text)
            return "capture_stored_" r.status
        } catch {
            return "capture_store_error"
        }
    }

    ; The picture counterpart. $imageFn is the product's picture writer; with
    ; nothing set, the picture is counted as skipped rather than silently stored
    ; as text. Only the fixed status token is returned, never picture bytes.
    static imageFn := 0
    static guardSeconds := 0
    static lastText := ""
    static lastQpc := 0
    static ignoreList := []

    static StoreImageWith(fn) {
        Capture.imageFn := fn
    }

    static StoreCapturedImage(buf, len, format := 0) {
        if !IsObject(buf) || len <= 0
            return "capture_skipped_image_empty"
        if !SQLiteTest.db
            return "capture_skipped_no_db"
        if !Capture.imageFn
            return "capture_skipped_image_no_writer"
        try {
            Capture.imageFn.Call(buf, len, format)
            return "capture_stored_image"
        } catch {
            return "capture_store_image_error"
        }
    }

    ; Sets the duplicate-suppression window in whole seconds. 0 (the default)
    ; disables the guard: every copy is stored, exactly as before.
    static ConfigureGuard(seconds) {
        Capture.guardSeconds := Max(0, Integer(seconds))
    }

    ; True when this job is a repeat of the previous stored copy inside the
    ; guard window: same text, still within guardSeconds of that copy's QPC.
    static _GuardSkips(text, qpcUs) {
        if (Capture.guardSeconds <= 0 || Capture.lastQpc = 0)
            return false
        if (text != Capture.lastText)
            return false
        return (qpcUs - Capture.lastQpc) < (Capture.guardSeconds * 1000000)
    }

    static _GuardRemember(text, qpcUs) {
        Capture.lastText := text
        Capture.lastQpc := qpcUs
    }

    ; Builds the ignore list from a free-form spec: comma/semicolon/pipe/space
    ; separated process names. Matching is case-insensitive and ignores a
    ; trailing ".exe", so "Keepass.exe" and "keepass" are the same entry.
    static ConfigureIgnoreApps(spec) {
        list := []
        norm := RegExReplace("" . spec, "[,\s;|]+", ",")
        for p in StrSplit(norm, ",") {
            e := StrLower(Trim(p))
            if (e != "")
                list.Push(e)
        }
        Capture.ignoreList := list
    }

    static IsIgnoredApp(procName) {
        n := StrLower(Trim("" . procName))
        if (n = "")
            return false
        base := RegExReplace(n, "\.exe$", "")
        for e in Capture.ignoreList {
            eb := RegExReplace(e, "\.exe$", "")
            if (base = eb)
                return true
        }
        return false
    }

    ; Queue one clipboard job. Only the queue push and the pending-state
    ; decision are Critical; the worker's clipboard read and database write run
    ; outside any Critical section. A job arriving after Shutdown is refused:
    ; its run's log and database are gone, so accepting it would only strand it.
    static Enqueue(job) {
        prev := Critical()
        try {
            if (Capture.shuttingDown)
                return
            RingBuffer.Push(job)
            Capture._ArmLocked(job)
        } finally {
            Critical(prev)
        }
    }

    ; Pop one job from the shared queue. RingBuffer.Pop() updates `tail`, the
    ; backing array and `filled` across several statements, so a timer callback
    ; interrupting it could otherwise observe or produce a half-updated queue.
    ; Only that pop is Critical; the returned job is processed outside the lock.
    ; Returns "" when the queue is empty, like RingBuffer.Pop() itself.
    static _PopJob() {
        prev := Critical()
        try {
            return RingBuffer.Pop()
        } finally {
            Critical(prev)
        }
    }

    ; Arm the one-shot worker timer unless one is already pending or a worker is
    ; already running. AutoHotkey v2 uses the absolute value as the delay and
    ; only a NEGATIVE period means "run once"; a period of 0 deletes the timer.
    ; SetTimer returns no useful value in v2, so pending is tracked explicitly.
    ; pending is set only after SetTimer returns: if the call throws, no timer
    ; exists, and leaving pending true would stop every later arm and strand the
    ; queue. Caller must hold the state lock (Critical).
    static _ArmLocked(job := "") {
        if (Capture.shuttingDown || Capture.workerRunning || Capture.workerPending)
            return
        try {
            SetTimer(Capture.workerFn, Capture.armDelayMs)
            Capture.workerPending := true
        } catch {
            ; Fixed diagnostic only: never the exception message.
            Capture.workerPending := false
            Capture.timerArmFailures++
            if IsObject(job)
                try Log.Write(Capture.TimerArmFailureRow(job), true)
        }
    }

    ; Row for a job that could not even arm a worker timer. Same 11 columns that
    ; Log.Write follows with its prepended run_id; the reason is in flags.
    static TimerArmFailureRow(job) {
        return JoinLines([job.qpc, job.seq, "", "", "", "", "", "", "", 0, "timer_arm_failed"], ",")
    }

    static ArmWorker() {
        prev := Critical()
        try {
            Capture._ArmLocked()
        } finally {
            Critical(prev)
        }
    }

    ; Timer entry point. Pending and running are separate: pending means a timer
    ; is armed, running means a worker is actually processing. A callback can
    ; therefore enqueue during processing without starting a second worker.
    static _Worker() {
        ; An unbound static method ref is not callable as processFn here; bind
        ; it exactly as the timer callback is bound in Init().
        Capture.RunWorker(ObjBindMethod(Capture, "ProcessJob"))
    }

    ; Process every queued job. Only the two state transitions are Critical;
    ; processFn (the clipboard read and DB write in production) is not. The
    ; final Critical block re-checks the queue under the lock, so an enqueue
    ; arriving during processing cannot be stranded. Any thrown job is logged
    ; and the remaining jobs still run. `processFn` is the test seam.
    static RunWorker(processFn) {
        prev := Critical()
        try {
            Capture.workerPending := false  ; this one-shot has fired
            if (Capture.shuttingDown || Capture.workerRunning)
                return
            Capture.workerRunning := true
            Capture.workerRuns++
        } finally {
            Critical(prev)
        }

        try {
            loop {
                ; Shutdown drops queued jobs and closes the log/database. Do not
                ; start another job after that: nothing is left to write it to.
                if Capture.shuttingDown
                    break
                job := Capture._PopJob()
                if !job
                    break
                try {
                    processFn(job)
                } catch {
                    ; ProcessJob closes the clipboard in its own finally block.
                    ; A fixed token only: never the text or exception message.
                    ; Log.Write is a no-op once the log is closed by Shutdown.
                    try Log.Write(Capture.WorkerErrorRow(job), true)
                }
            }
        } finally {
            prev := Critical()
            try {
                Capture.workerRunning := false
                Capture.workerPending := false
                if (!Capture.shuttingDown && RingBuffer.Count() > 0)
                    Capture._ArmLocked()
            } finally {
                Critical(prev)
            }
        }
    }

    ; Row for a job that threw while being processed. Same 11 columns that
    ; Log.Write follows with its prepended run_id.
    static WorkerErrorRow(job) {
        return JoinLines([job.qpc, job.seq, "", "", "", "", "", "", "", 0, "worker_error"], ",")
    }

    ; Clipboard change handler - MUST be tiny (< 2 ms)
    ; OnClipboardChange calls this with one argument (the data type). A
    ; zero-parameter signature raises "Too many parameters passed to function."
    ; at the first real change, so the documented asterisk form is required.
    static _OnChange(*) {
        Critical
        Capture.handlerInvocations++
        ; AHK names are case-insensitive: a local named `qpc` would shadow the
        ; global QPC class on the right-hand side of this assignment.
        qpcUs := QPC.Now()
        seq := DllCall("user32.dll\GetClipboardSequenceNumber", "UInt")
        
        ; Count sequence bumps per copy (for T1 reporting)
        if seq != Capture.lastSeq && Capture.lastSeq != 0
            Capture.sequenceBumps++
        Capture.lastSeq := seq
        
        ; Queue the job and ensure exactly one worker timer is pending
        Capture.Enqueue({qpc: qpcUs, seq: seq})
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

    ; Process one queued job: read the clipboard and hand its text to storage.
    static ProcessJob(job) {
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

        ; From here on the clipboard is owned by this job. The finally block
        ; closes it on success and on any error; the failed-open branch above
        ; deliberately does not close a clipboard it never opened.
        try {
        ; Enumerate formats
        formats := ClipFmt.Enum()
        formatStrs := []
        hasText := false
        hasImage := false
        hasHDROP := false
        hasHtml := false
        hasSpreadsheet := false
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
            } else if fmt.name ~= "i)^(HTML Format|text/html)$" {  ; HTML fragment on the clipboard
                hasHtml := true
            } else if fmt.name ~= "i)^(Biff[0-9]*|XL Table|MSExcel|Calc[0-9]*)$" {  ; spreadsheet ranges
                hasSpreadsheet := true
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

        ; Release the clipboard before any database write. Clearing `opened`
        ; keeps the outer finally from closing it twice.
        if (opened) {
            DllCall("user32.dll\CloseClipboard")
            opened := false
        }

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
        NumPut("UInt", 48, guiInfo.Ptr, 0)  ; cbSize
        if DllCall("user32.dll\GetGUIThreadInfo", "UInt", 0, "Ptr", guiInfo.Ptr) {
            focusHwnd := NumGet(guiInfo, 40, "Ptr")  ; hwndFocus
            if focusHwnd {
                focusPid := ProcInfo.GetPID(focusHwnd)
                focusProc := ProcInfo.GetName(focusPid)
            }
        }

        ; A copy whose source or target is on the ignore list is dropped whole:
        ; no text row and no picture row. The flag stays in the log so the skip
        ; is visible instead of looking like a lost copy.
        ignored := Capture.IsIgnoredApp(ownerProc) || Capture.IsIgnoredApp(fgProc)
        if ignored
            flags.Push("capture_skipped_ignored_app")

        ; Persist the text only after the clipboard is released: the store uses
        ; WAL with synchronous=FULL, and holding the clipboard during that I/O
        ; would stall every other application. StoreCapturedText never throws,
        ; so a failure becomes one log flag instead of a dialog that halts
        ; capture. Only this fixed status token is logged, never the text.
        ; A repeat of the previous copy inside guardSeconds is skipped, so a
        ; program that rewrites the clipboard with the same text does not refresh
        ; the same card over and over.
        if (!ignored && textContent != "") {
            if Capture._GuardSkips(textContent, job.qpc)
                flags.Push("capture_skipped_duplicate_guard")
            else {
                flag := Capture.StoreCapturedText(textContent, hasHtml, hasSpreadsheet)
                flags.Push(flag)
                ; Only a stored copy arms the guard: a failed store must not
                ; make the retry look like a duplicate of itself.
                if (flag = "capture_stored" || flag = "capture_stored_inserted" || flag = "capture_stored_refreshed")
                    Capture._GuardRemember(textContent, job.qpc)
            }
        }

        ; A picture is stored only when there was no text (spec §3 rule 1: a
        ; picture with text is the text). Same no-throw rule: a failure is a
        ; status flag, never a dialog that would halt capture.
        if (!ignored && hasImage && textContent = "") {
            if IsObject(imageData) && imageData.Size > 0
                flags.Push(Capture.StoreCapturedImage(imageData, imageData.Size, imageFmt))
            else
                flags.Push("capture_skipped_image_unread")
        }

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

        ; Log row. Explicit concatenation: AHK v2 parses a variable followed by
        ; a quoted string on the next continued line as a call, not as concat.
        row := job.qpc . "," . seq . "," . ownerProc . "," . ownerClass . "," . fgProc . "," . fgTitle . "," . focusProc . "," . JoinLines(formatDetails, ";") . "," . readTimeUs . "," . retries . "," . JoinLines(flags, "|")
        
        Log.Write(row, true)

        ; Reset per-copy counters
        Capture.handlerInvocations := 0
        Capture.sequenceBumps := 0
        Capture.onChangeCount := 0
        Capture.copyCount++
        } finally {
            ; Only close what this job actually opened. By this point a normal
            ; path has already set opened := false; an error path may not have.
            if (opened)
                DllCall("user32.dll\CloseClipboard")
        }
    }

    ; Get stats for T1 reporting
    static GetStats() {
        return {
            copyCount: Capture.copyCount,
            lastSeq: Capture.lastSeq
        }
    }

    static Shutdown() {
        ; Unregister first: no new clipboard event may enqueue during or after
        ; the teardown below.
        OnClipboardChange(Capture._OnChange, 0)
        prev := Critical()
        try {
            Capture.shuttingDown := true
            if Capture.workerFn {
                try SetTimer(Capture.workerFn, 0)  ; cancel a pending one-shot
            }
            Capture.workerPending := false
            ; Queued jobs belong to the run that is ending: its log and database
            ; are about to close, so leaving them would only strand work. Dropping
            ; them under the state lock is safe because every enqueue path now
            ; checks shuttingDown and returns.
            while (RingBuffer.Pop()) {
            }
            ; Do not clear `running` out from under a live worker: its finally
            ; block clears it and, with shuttingDown set, arms nothing.
        } finally {
            Critical(prev)
        }
        ; File I/O is not queue state; keep it outside the lock.
        Log.Close()
    }
}

; Helper: DllCall wrapper for GetClipboardSequenceNumber
GetClipboardSequenceNumber() {
    return DllCall("user32.dll\GetClipboardSequenceNumber", "UInt")
}
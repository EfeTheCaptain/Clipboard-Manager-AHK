; modules/paste.ahk
; Verified pick-and-paste logic (from stage0_t8_paste.ahk, T8).
; Module form: no test runs on load. Callers use the Paste class.
;
; Timing is microsecond-based: Now() returns microseconds, so a focus deadline
; is `t0 + timeoutMs * 1000` and `focusMs` is reported as `focus.ticks / 1000`.
;
; The pipeline:
;   1. Record the target window handle BEFORE our picker window appears.
;   2. User picks an item and presses Enter.
;   3. Reactivate the target; it must actually become foreground.
;   4. Only then put text on the clipboard and send Ctrl+V.
;   5. Verify by reading the target back - never trust SendInput's return value,
;      which reports events queued, not events delivered.
;
; Four decisions, each logged so a missing paste is explained:
;   sent              focus restored and integrity allows it
;   refused_focus     target did not become foreground within 150 ms
;   refused_elevated  target has higher integrity than this process
;   refused_no_target no window handle was recorded
;
; Measured (T8, AutoHotkey 2.0.26, QPC 10 MHz, Notepad3 target):
;   Decision function:     6 of 6 correct (synthetic inputs)
;   Positive control:      20 of 20 pastes verified in the target document
;     focus restore:       min 0.02 ms, median 0.04 ms, max 0.12 ms
;     SendInput -> verified: min 2.2 ms, median 2.5 ms, max 14.1 ms
;   Full path (Win+V records, Enter pastes): 10 of 10 verified
;     Enter -> verified:   min 19.2 ms, median 23.3 ms, max 38.1 ms
;   Focus-loss negative:   5 of 5 refused, 0 SendInput calls, token never arrived
;   No-target negative:    refused_no_target, 0 SendInput calls
;   Elevated target:       not exercised for real (harness is elevated itself);
;                          covered by synthetic decision cases only.

#Requires AutoHotkey v2.0

class Paste {
    static sendInputCalls := 0
    static focusTimeoutMs := 150
    static verifyTimeoutMs := 1000

    ; Reading the target back is a CAPABILITY that is OFF by default.
    ; No class is read unless the caller passes an explicit allowlist, and even
    ; Scintilla controls are absent from the default list. This deliberately
    ; refuses to scrape arbitrary user-application content (cancel/copy of a
    ; document, a browser, an editor) until general verification behavior is
    ; agreed separately. The only intended opt-in so far is a known disposable
    ; synthetic test target, e.g. Paste.VerifyPaste(hwnd, tok, ms, ["Edit"]).
    static readableClassPrefixes := []
    ; Per-message budget for a single WM_GETTEXTLENGTH / WM_GETTEXT. A hung
    ; control yields an "unreadable" result instead of blocking the caller.
    ; This is also capped by the remaining OVERALL verification deadline.
    static readTimeoutMs := 1000
    ; VERIFICATION-ONLY allocation bound (in UTF-16 chars). It exists so a
    ; corrupt/lying GetTextLength cannot trigger a runaway allocation during
    ; read-back. It does NOT cap what can be stored or pasted: storage and the
    ; clipboard path never consult it.
    ;
    ; Measured working-set rise during a read is ~2 bytes/char (the WM_GETTEXT
    ; UTF-16 buffer); it can reach ~4 bytes/char as an upper bound when the
    ; resulting AHK string copy is alive at the same instant. 1,000,000 chars
    ; therefore costs roughly 2-4 MB peak working set, a deliberately small
    ; verification budget. (Memory figures are estimates from a synthetic probe,
    ; not a continuous sampler.) Raise per process only if a genuinely large
    ; item must be confirmed and the memory target allows it.
    static maxVerifyChars := 1000000

    ; ------------------------------------------------------------
    ; Integrity level, as the RID of the process mandatory label
    ; _IntegrityRid(hToken) queries the mandatory-label RID of an
    ; already-opened token handle.
    ; ------------------------------------------------------------
    static _IntegrityRid(hToken) {
        needed := 0
        DllCall("advapi32\GetTokenInformation", "Ptr", hToken, "Int", 25,
            "Ptr", 0, "UInt", 0, "UInt*", &needed, "Int")
        buf := Buffer(needed, 0)
        ok := DllCall("advapi32\GetTokenInformation", "Ptr", hToken, "Int", 25,
            "Ptr", buf.Ptr, "UInt", needed, "UInt*", &needed, "Int")
        if !ok
            return -1

        pSid := NumGet(buf, 0, "Ptr")
        count := DllCall("advapi32\GetSidSubAuthorityCount", "Ptr", pSid, "Ptr")
        subCount := NumGet(count, 0, "UChar")
        pSub := DllCall("advapi32\GetSidSubAuthority", "Ptr", pSid, "UInt", subCount - 1, "Ptr")
        rid := NumGet(pSub, 0, "UInt")
        return rid
    }

    ; Self integrity RID: GetCurrentProcess() -> OpenProcessToken -> RID.
    static SelfRid() {
        hProc := DllCall("kernel32\GetCurrentProcess", "Ptr")
        hToken := 0
        ok := DllCall("advapi32\OpenProcessToken", "Ptr", hProc, "UInt", 0x0008,
            "Ptr*", &hToken, "Int")
        if !ok
            return -1
        rid := Paste._IntegrityRid(hToken)
        DllCall("kernel32\CloseHandle", "Ptr", hToken)
        return rid
    }

    ; Target integrity RID: open process, open its token, query RID.
    static ProcessRid(hwnd) {
        pid := 0
        DllCall("user32\GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid)
        hProc := DllCall("kernel32\OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
        if !hProc
            return -1
        hToken := 0
        ok := DllCall("advapi32\OpenProcessToken", "Ptr", hProc, "UInt", 0x0008,
            "Ptr*", &hToken, "Int")
        if !ok {
            DllCall("kernel32\CloseHandle", "Ptr", hProc)
            return -1
        }
        rid := Paste._IntegrityRid(hToken)
        DllCall("kernel32\CloseHandle", "Ptr", hToken)
        DllCall("kernel32\CloseHandle", "Ptr", hProc)
        return rid
    }

    ; ------------------------------------------------------------
    ; The decision, isolated so it can be exercised with synthetic inputs
    ; ------------------------------------------------------------
    ; Returns: "sent" | "refused_elevated" | "refused_focus" | "refused_no_target"
    ; Performs no input of its own; the caller acts on the answer.
    static DecideSend(targetHwnd, focusRestored, targetRid, selfRid) {
        if (targetHwnd = 0)
            return "refused_no_target"
        if !focusRestored
            return "refused_focus"
        ; UIPI: a lower-integrity process cannot send input to a higher one.
        if (targetRid >= 0 && selfRid >= 0 && targetRid > selfRid)
            return "refused_elevated"
        return "sent"
    }

    ; ------------------------------------------------------------
    ; Focus restore, measured (microseconds)
    ; ------------------------------------------------------------
    ; Returns {ok: boolean, ticks: int} with ticks in microseconds.
    static RestoreFocus(targetHwnd, timeoutMs) {
        t0 := Paste.Now()
        DllCall("user32\SetForegroundWindow", "Ptr", targetHwnd)
        deadline := t0 + timeoutMs * 1000
        while (Paste.Now() < deadline) {
            if (DllCall("user32\GetForegroundWindow", "Ptr") = targetHwnd)
                return {ok: true, ticks: Paste.Now() - t0}
            Sleep(1)
        }
        return {ok: false, ticks: Paste.Now() - t0}
    }

    ; ------------------------------------------------------------
    ; A counted send, so "was input sent" is an assertion, not an opinion
    ; ------------------------------------------------------------
    static SendPasteKeys() {
        Paste.sendInputCalls++
        SendInput("^v")
    }

    ; ------------------------------------------------------------
    ; Finding the main window, and the trap that guards it
    ; ------------------------------------------------------------
    ; Notepad3 (and other Scintilla apps) own a second top-level window,
    ; class "CallTip". WinExist("ahk_exe ...") returns that one first, and it
    ; cannot take focus, so activation did nothing and keystrokes went
    ; elsewhere. The frame window is identified by its class, which is stable.
    static FindMainWindow(exeName, frameClass) {
        for id in WinGetList("ahk_exe " exeName) {
            if (WinGetClass("ahk_id " id) = frameClass)
                return id
        }
        return 0
    }

    ; ------------------------------------------------------------
    ; Reading the target back
    ; ------------------------------------------------------------
    ; Reading is a CAPABILITY that is OFF by default. No class is read unless
    ; the caller supplies an explicit allowlist, and even Scintilla is absent
    ; from the default (empty) list. This refuses to scrape arbitrary
    ; user-application content until general verification behavior is agreed
    ; separately. The only intended opt-in is a known disposable synthetic test
    ; target, e.g. Paste.VerifyPaste(hwnd, tok, ms, ["Edit"]).
    ;
    ; All reads use SendMessageTimeoutW with a hard per-message budget, and the
    ; caller may pass an absolute deadline (a Paste.Now() microsecond instant)
    ; that clamps every message to the time actually remaining. That gives a
    ; true OVERALL deadline, not just a per-message timeout.
    ;
    ; Returns the first child matching a prefix (prefixes tried in order), or 0
    ; when nothing matches. NEVER throws on an unsupported/unreadable target.
    static _FindChildByPrefix(frameHwnd, prefix) {
        child := 0
        while true {
            child := DllCall("user32\FindWindowExW", "Ptr", frameHwnd, "Ptr", child,
                "Ptr", 0, "Ptr", 0, "Ptr")
            if !child
                return 0
            cls := ""
            try cls := WinGetClass("ahk_id " child)
            if (cls != "" && SubStr(cls, 1, StrLen(prefix)) = prefix)
                return child
        }
    }

    static EditorHwnd(frameHwnd, classPrefixes := "") {
        if !frameHwnd
            return 0
        prefixes := IsObject(classPrefixes) ? classPrefixes : Paste.readableClassPrefixes
        for p in prefixes {
            h := Paste._FindChildByPrefix(frameHwnd, p)
            if h
                return h
        }
        return 0
    }

    ; Structured read: {ok, text, reason, chars}. Never throws.
    ;
    ; GATED: this is the ONLY function that reads a control, and it refuses to
    ; read unless the control's own window class matches a prefix in the
    ; allowlist (classPrefixes, or the module default - empty by default). A
    ; direct TryReadEditorText/ReadEditorText call therefore cannot read an
    ; arbitrary application's control even if its hwnd is known: an explicit
    ; class opt-in is required, and its presence is NOT proof the target is
    ; trusted - it only proves the caller chose to read that class.
    ;
    ; deadlineUs (optional) is an absolute Paste.Now() microsecond instant; when
    ; given, the per-message timeout is min(readTimeoutMs, time remaining), so a
    ; read cannot outlive the caller's overall deadline. A reported length above
    ; maxVerifyChars is refused as an allocation safeguard (verification only;
    ; never consulted by storage or paste). Everything at or below it is read in
    ; full - there is no 4095 truncation.
    static TryReadEditorText(editorHwnd, deadlineUs := 0, classPrefixes := "") {
        if !editorHwnd
            return {ok: false, text: "", reason: "no_editor", chars: 0}
        prefixes := IsObject(classPrefixes) ? classPrefixes : Paste.readableClassPrefixes
        if !Paste._ClassAllowed(editorHwnd, prefixes)
            return {ok: false, text: "", reason: "class_not_allowed", chars: 0}
        perMsg := Paste._MsgBudgetMs(deadlineUs)
        if (perMsg <= 0)
            return {ok: false, text: "", reason: "deadline_exceeded", chars: 0}
        lenRes := 0
        ok := DllCall("user32\SendMessageTimeoutW", "Ptr", editorHwnd, "UInt", 0x000E,
            "UPtr", 0, "Ptr", 0, "UInt", 0x0002, "UInt", perMsg, "UPtr*", &lenRes, "Ptr")
        if !ok
            return {ok: false, text: "", reason: "length_timeout", chars: 0}
        n := lenRes
        if (n <= 0)
            return {ok: true, text: "", reason: "empty", chars: 0}
        if (n > Paste.maxVerifyChars)
            return {ok: false, text: "", reason: "length_exceeds_guard", chars: n}
        perMsg := Paste._MsgBudgetMs(deadlineUs)
        if (perMsg <= 0)
            return {ok: false, text: "", reason: "deadline_exceeded", chars: n}
        buf := Buffer((n + 2) * 2, 0)
        gotRes := 0
        ok := DllCall("user32\SendMessageTimeoutW", "Ptr", editorHwnd, "UInt", 0x000D,
            "UPtr", n + 1, "Ptr", buf.Ptr, "UInt", 0x0002, "UInt", perMsg, "UPtr*", &gotRes, "Ptr")
        if !ok
            return {ok: false, text: "", reason: "read_timeout", chars: n}
        txt := StrGet(buf, "UTF-16")
        return {ok: true, text: txt, reason: "ok", chars: StrLen(txt)}
    }

    ; Per-message budget = min(readTimeoutMs, ms remaining until deadlineUs).
    ; deadlineUs 0 means "no overall deadline": just readTimeoutMs.
    ; If the deadline has already been reached, return 0 so the caller can
    ; refuse to send any message at all (a true overall deadline).
    static _MsgBudgetMs(deadlineUs) {
        if (deadlineUs > 0) {
            remainingMs := (deadlineUs - Paste.Now()) // 1000
            if (remainingMs < 1)
                return 0
            return (remainingMs < Paste.readTimeoutMs) ? remainingMs : Paste.readTimeoutMs
        }
        return Paste.readTimeoutMs
    }

    ; True only when hwnd's own window class begins with a prefix in the list.
    ; Empty list => never allowed. This is the gate the reader enforces, so a
    ; direct read of an arbitrary control is refused regardless of hwnd.
    static _ClassAllowed(hwnd, prefixes) {
        if !IsObject(prefixes) || prefixes.Length = 0
            return false
        cls := ""
        try cls := WinGetClass("ahk_id " hwnd)
        if (cls = "")
            return false
        for p in prefixes
            if (p != "" && SubStr(cls, 1, StrLen(p)) = p)
                return true
        return false
    }

    ; Backwards-compatible string reader. Returns "" when unreadable.
    static ReadEditorText(editorHwnd, deadlineUs := 0, classPrefixes := "") {
        r := Paste.TryReadEditorText(editorHwnd, deadlineUs, classPrefixes)
        return r.ok ? r.text : ""
    }

    ; Empties the document through WM_SETTEXT, so each paste starts from a
    ; known state and a match cannot come from text left earlier.
    ; Caller-initiated only: never called automatically after a paste, so a
    ; user's target is never cleared behind their back. No-throw on unsupported.
    static ClearTarget(frameHwnd, classPrefixes := "") {
        editor := Paste.EditorHwnd(frameHwnd, classPrefixes)
        if (editor = 0)
            return false
        empty := Buffer(2, 0)
        res := 0
        ok := DllCall("user32\SendMessageTimeoutW", "Ptr", editor, "UInt", 0x000C,
            "UPtr", 0, "Ptr", empty.Ptr, "UInt", 0x0002, "UInt", 500, "UPtr*", &res, "Ptr")
        return ok ? true : false
    }

    ; Polls the document until it equals the token, or the OVERALL deadline
    ; expires. Returns {verified, ticks, gotLength, status, reason} with ticks in
    ; microseconds. status is one of:
    ;   "verified"            read back and EQUALS the token
    ;   "unverified"          readable, but no match before the deadline
    ;   "no_readable_target"  no allowlisted control / class gate refused; NOTHING read
    ;   "unreadable"          control timed out / length guard tripped
    ;   "deadline_exceeded"   overall deadline hit with no successful read
    ; timeoutMs is the whole verification budget: one absolute deadline governs
    ; both the poll loop and every individual message.
    ;
    ; "verified" means ONLY that the readable target's text matched the token at
    ; the moment of reading. It is NOT independent proof that our keystroke
    ; produced it: the target could already have contained the same text. So the
    ; outcome the UI reports is "paste sent, not confirmed" unless a stronger,
    ; causal confirmation exists.
    ; "unverified"/"unreadable"/"deadline_exceeded"/"no_readable_target" describe
    ; a paste the caller may still report as sent; they are never treated as
    ; "target empty" or as a failed send, and never trigger a retry or a clear.
    static VerifyPaste(frameHwnd, tok, timeoutMs, classPrefixes := "") {
        t0 := Paste.Now()
        deadline := t0 + timeoutMs * 1000
        editor := Paste.EditorHwnd(frameHwnd, classPrefixes)
        if (editor = 0)
            return {verified: false, ticks: Paste.Now() - t0, gotLength: 0,
                status: "no_readable_target", reason: "no_readable_control"}
        gotLen := 0
        lastReason := "no_read_attempted"
        lastOk := false
        while (Paste.Now() < deadline) {
            r := Paste.TryReadEditorText(editor, deadline, classPrefixes)
            lastOk := r.ok
            lastReason := r.reason
            gotLen := r.chars
            if (r.ok && r.text = tok)
                return {verified: true, ticks: Paste.Now() - t0, gotLength: gotLen,
                    status: "verified", reason: "match"}
            if (r.reason = "deadline_exceeded" || r.reason = "class_not_allowed" || (!r.ok && (r.reason = "length_timeout" || r.reason = "read_timeout")))
                break
            Sleep(5)
        }
        status := lastOk ? "unverified" : (lastReason = "deadline_exceeded" ? "deadline_exceeded" : (lastReason = "class_not_allowed" ? "no_readable_target" : "unreadable"))
        return {verified: false, ticks: Paste.Now() - t0, gotLength: gotLen,
            status: status, reason: lastReason}
    }

    ; ------------------------------------------------------------
    ; QPC timing helpers (self-contained; does not require modules/utils.ahk)
    ; Now() returns microseconds.
    ; ------------------------------------------------------------
    static InitQPC() {
        global _pasteQpcFreq, _pasteQpcBuf
        if (IsSet(_pasteQpcFreq) && _pasteQpcFreq)
            return
        fbuf := Buffer(8, 0)
        DllCall("kernel32\QueryPerformanceFrequency", "Ptr", fbuf.Ptr)
        _pasteQpcFreq := NumGet(fbuf, 0, "Int64")
        _pasteQpcBuf := Buffer(8)
    }

    static Now() {
        global _pasteQpcBuf, _pasteQpcFreq
        DllCall("kernel32\QueryPerformanceCounter", "Ptr", _pasteQpcBuf.Ptr)
        return Round(NumGet(_pasteQpcBuf, 0, "Int64") * 1000000 / _pasteQpcFreq)
    }
}

; One-time init so the QPC helpers work when this file is #Include'd.
Paste.InitQPC()

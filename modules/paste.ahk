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
    ; The editor is a child of the frame with class "Scintilla"
    ; (ClassNN "Scintilla1"). ControlGetText sends WM_GETTEXT with no timeout
    ; and blocked the harness for over three minutes. The replacement uses
    ; SendMessageTimeoutW with a hard 200 ms budget.
    static EditorHwnd(frameHwnd) {
        return ControlGetHwnd("Scintilla1", "ahk_id " frameHwnd)
    }

    static ReadEditorText(editorHwnd) {
        if (editorHwnd = 0)
            return ""
        buf := Buffer(8192, 0)
        res := 0
        ok := DllCall("user32\SendMessageTimeoutW", "Ptr", editorHwnd, "UInt", 0x000D,
            "UPtr", 4096, "Ptr", buf.Ptr, "UInt", 0x0002, "UInt", 200, "UPtr*", &res, "Ptr")
        if !ok
            return ""
        return StrGet(buf, "UTF-16")
    }

    ; Empties the document through WM_SETTEXT, so each paste starts from a
    ; known state and a match cannot come from text left earlier.
    static ClearTarget(frameHwnd) {
        editor := Paste.EditorHwnd(frameHwnd)
        if (editor = 0)
            return false
        empty := Buffer(2, 0)
        res := 0
        DllCall("user32\SendMessageTimeoutW", "Ptr", editor, "UInt", 0x000C,
            "UPtr", 0, "Ptr", empty.Ptr, "UInt", 0x0002, "UInt", 500, "UPtr*", &res, "Ptr")
        return true
    }

    ; Polls the document until it equals the token, or the timeout expires.
    ; Returns {verified: boolean, ticks: int, gotLength: int} with ticks in
    ; microseconds.
    static VerifyPaste(frameHwnd, tok, timeoutMs) {
        editor := Paste.EditorHwnd(frameHwnd)
        t0 := Paste.Now()
        deadline := t0 + timeoutMs * 1000
        gotLen := 0
        while (Paste.Now() < deadline) {
            got := Paste.ReadEditorText(editor)
            gotLen := StrLen(got)
            if (got = tok)
                return {verified: true, ticks: Paste.Now() - t0, gotLength: gotLen}
            Sleep(5)
        }
        return {verified: false, ticks: Paste.Now() - t0, gotLength: gotLen}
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

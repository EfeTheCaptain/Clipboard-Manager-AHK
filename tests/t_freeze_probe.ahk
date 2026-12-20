#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_freeze_probe.ahk
; Evidence probes for the picker freeze (SPEC S11.8). Synthetic only: disposable
; db tests\t_freeze_probe.db, no clipboard, NO visible window (hidden
; Picker._Build, exactly like t_picker_ui.ahk). Diagnostic probe, not a suite
; lane; run via tools\run_freeze_probe.ps1.
;   P1  stuck re-entrancy flag makes refreshes silently no-op
;   P3  _Dismiss/_OnPick/_CheckFocusLost with gui=0 raise (unhandled -> modal
;       error dialog = freeze; P3c additionally runs the REAL focus-lost timer
;       tick with a dead gui and asserts no OnError fired)
;   P4  a pending _ApplySearch debounce is NOT cancelled by _Dismiss (fires
;       after dismissal against hidden controls)
;   P5  timer loop stays alive across hide/Close
; Historical note: an earlier P2 shape hung forever and the hang itself was
; evidence: with a built-but-NEVER-SHOWN gui, a focus-watcher dismissal ran
; _RestoreFocus's while/Sleep inside the timer thread after the main thread had
; ended its auto-execute section; with MaxThreads=1 nothing pumped timers and
; the process never exited. P5 keeps the question without that shape.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir "\t_freeze_probe_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

g_db := A_ScriptDir "\t_freeze_probe.db"
if FileExist(g_db)
    FileDelete(g_db)

g_pass := 0
g_fail := 0

; Marker before the error handler exists: proves the script loaded and the
; auto-execute thread started. An empty results file means the process died
; at LOAD time (load-time errors cannot be caught by OnError at all).
FileAppend("FP:LOADED`n", g_out, "UTF-8")

; AHK v2 OnError contract: the callback receives (Thrown, Mode); parameters
; omitted from the END require a trailing *. A 1-param Handler is an invalid
; callback — it is never called and the error falls through to the modal
; #32770 dialog (the exact freeze shape).
OnError(Handler)
Handler(err, *) {
    global g_out, g_fail, g_db
    ; database.ahk throws plain strings; never read e.Message unguarded.
    msg := (IsObject(err) && err.HasProp("Message")) ? err.Message : String(err)
    FileAppend("FP:ONERROR " . msg . "`n", g_out, "UTF-8")
    g_fail += 1
    try Picker.Close()
    try SQLiteTest.Close()
    for f in [g_db, g_db "-wal", g_db "-shm"] {
        try if FileExist(f)
            FileDelete(f)
    }
    ExitApp(9)
}

Check(cond, label) {
    global g_pass, g_fail
    if (cond) {
        g_pass += 1
        FileAppend("FP:PASS " . label . "`n", g_out, "UTF-8")
    } else {
        g_fail += 1
        FileAppend("FP:FAIL " . label . "`n", g_out, "UTF-8")
    }
}

; Timer flags are globals: timer callbacks never see locals.
p2TimerFired := false
p2TimerFired2 := false
P2f1() {
    global p2TimerFired
    p2TimerFired := true
}
P2f2() {
    global p2TimerFired2
    p2TimerFired2 := true
}

lvCountSafe() {
    global Picker
    try {
        return Picker.lv.GetCount()
    } catch {
        return -1
    }
}

for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

SQLiteTest.Init(g_db)
Cards.EnsureSchema()

r1 := Cards.Add("FP Seed Alpha")
r2 := Cards.Add("FP Seed Beta")
r3 := Cards.Add("FP Seed Gamma")
FileAppend("FP:SEED ids=" . r1.id . "," . r2.id . "," . r3.id . "`n", g_out, "UTF-8")

; ============================ P1: stuck re-entrancy flag no-op =================
FileAppend("FP:== P1: stuck re-entrancy flag no-op ==`n", g_out, "UTF-8")

Picker._Build()
Picker._Refresh(true)
nWarm := lvCountSafe()
Check(nWarm = 3, "P1 baseline _Refresh(true) -> 3 rows (got " . nWarm . ")")

; Simulate a crash landing between refreshing := true and its finally-clear.
Picker.refreshing := true
Picker._Refresh(true)
Picker._Refresh(true)
try {
    Cards.Delete(r2.id)
} catch as e {
    FileAppend("FP:CARDS_DELETE_ERR " . ((IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)) . "`n", g_out, "UTF-8")
}
Picker._Refresh(true)
nStuck := lvCountSafe()
Check(nStuck = 3, "P1 refreshing=true -> rows still 3 (stale/no-op, got " . nStuck . ")")
if (nStuck != 3)
    FileAppend("FP:REFUTED-BY-NUMBERS rows changed while refreshing=true (got " . nStuck . ")`n", g_out, "UTF-8")

Picker.refreshing := false
Picker._Refresh(true)
nClear := lvCountSafe()
Check(nClear = 2, "P1 recovery after clearing flag -> 2 rows (got " . nClear . ")")

; ============================ P3: gui-less throw paths ========================
; _Dismiss touches Picker.gui without a guard (picker.ahk:757-762). If it can
; run while gui = 0 (Close happened in between), it raises a runtime error; on
; a timer/OnMessage thread an unhandled error is a modal dialog = freeze. Here
; the error is catchable; P3a proves the throw exists.
FileAppend("FP:== P3: _Dismiss with gui=0 raises (would-be dialog) ==`n", g_out, "UTF-8")

g_p3threw := false
P3try() {
    global g_p3threw
    try {
        Picker._Dismiss(false)
        g_p3threw := false
    } catch as e {
        g_p3threw := true
    }
}
try {
    if Picker.gui
        Picker.Close()
    P3try()
    FileAppend("FP:P3a gui=0 _Dismiss threw=" . g_p3threw . "`n", g_out, "UTF-8")
    Check(g_p3threw = true, "P3a _Dismiss with gui=0 raises a runtime error (CONFIRMS unguarded path)")
} catch as e {
    FileAppend("FP:P3a_EXCEPTION " . ((IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)) . "`n", g_out, "UTF-8")
}

; P3b: the REAL timer tick. _CheckFocusLost guards !Picker.gui itself
; (picker.ahk:776-777), so calling it with gui=0 must NOT raise. If it stays
; silent, the watcher timer is not the gui-less throw path; if it raises, any
; tick landing after Close would pop the modal error dialog = freeze.
g_p3bthrew := false
try {
    Picker._CheckFocusLost()
} catch as e {
    g_p3bthrew := true
}
FileAppend("FP:P3b gui=0 _CheckFocusLost threw=" . g_p3bthrew . "`n", g_out, "UTF-8")
Check(g_p3bthrew = false, "P3b _CheckFocusLost with gui=0 does not raise (self-guarded)")

; P3c: the REAL dismissal race. Window shown NoActivate, focus watcher armed,
; then Close() (destroys gui) while the watcher timer is still armed. The next
; real 200 ms tick runs _CheckFocusLost against a dead session. If the guard is
; insufficient the tick raises on the TIMER thread; OnError below records it as
; FP:P3c_ONERROR instead of a dialog. The window is never activated (NoActivate)
; and hidden again within milliseconds.
FileAppend("FP:== P3c: live watcher tick after Close ==`n", g_out, "UTF-8")

g_p3cErrors := 0
P3cOnError(err, *) {
    global g_p3cErrors, g_out
    g_p3cErrors += 1
    msg := (IsObject(err) && err.HasProp("Message")) ? err.Message : String(err)
    FileAppend("FP:P3c_ONERROR " . msg . "`n", g_out, "UTF-8")
}
try {
    Picker._Build()
    Picker.prevHwnd := 0
    Picker._StartFocusWatch()
    Picker.gui.Show("NoActivate w320 h200")
    Sleep(150)
    Picker.Close()          ; gui := 0 while the watcher timer is still armed
    Sleep(700)              ; >= 3 watcher periods on a dead session
    FileAppend("FP:P3c errors-after-close=" . g_p3cErrors . "`n", g_out, "UTF-8")
    Check(g_p3cErrors = 0, "P3c real watcher ticks after Close raise nothing (guarded)")
} catch as e {
    FileAppend("FP:P3c_EXCEPTION " . ((IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)) . "`n", g_out, "UTF-8")
    g_fail += 1
}
OnError(P3cOnError, 1)          ; register (false was the same as 0 = never)

; ============================ P4: pending debounce cancelled by dismissal =====
; _Dismiss used to cancel neither the -180 _ApplySearch debounce nor the
; _CheckIdle tick, so a keystroke within 180 ms before dismissal fired a full
; _Refresh against hidden controls afterwards. Pre-fix this FAILS (the debounce
; ran while hidden and the query survived); the fix cancels the debounce and
; resets the search state in _Dismiss.
FileAppend("FP:== P4: dismissal cancels the pending debounce and clears the query ==`n", g_out, "UTF-8")

try {
    Picker._Build()
    Picker.prevHwnd := 0
    Picker.search.Value := "FP"
    Picker._OnSearchChanged()          ; arms the real -180 debounce
    Picker._Dismiss(false)             ; must cancel it and clear the query
    Sleep(400)                         ; a surviving debounce would have fired
    nHidden := lvCountSafe()
    qAfter := Picker.search.Value
    FileAppend("FP:P4 rows-while-hidden=" . nHidden . " query-after-dismiss=[" . qAfter . "]`n", g_out, "UTF-8")
    ; needle refresh hid rows; the query itself also survived. Both are gone
    ; after the fix.
    Check(qAfter = "", "P4 query cleared by _Dismiss (pre-fix: survived)")
    Check(Picker.clearBtn.Visible = false, "P4 X hidden after _Dismiss")
    Check(Picker.searchHint.Visible = true, "P4 placeholder shown after _Dismiss")
} catch as e {
    FileAppend("FP:P4_EXCEPTION " . ((IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)) . "`n", g_out, "UTF-8")
    g_fail += 1
}
; ============================ P5: loop alive across hide/Close ================
FileAppend("FP:== P5: timer loop alive across dismissal/Close (no window shown) ==`n", g_out, "UTF-8")

try {
    Picker._Build()
    p2TimerFired := false
    SetTimer(P2f1, -180)
    Sleep(400)
    Check(p2TimerFired = true, "P5a own one-shot fires while a built session exists")

    ; Hide directly (what _Dismiss does minus focus games), then prove a
    ; freshly armed one-shot still fires.
    Picker.gui.Hide()
    p2TimerFired2 := false
    SetTimer(P2f2, -180)
    Sleep(400)
    FileAppend("FP:P5b own-timer-armed-after-hide-fired=" . p2TimerFired2 . "`n", g_out, "UTF-8")
    Check(p2TimerFired2 = true, "P5b own one-shot armed AFTER hide still fires (loop idles)")

    Picker.Close()
    p2TimerFired := false
    SetTimer(P2f1, -180)
    Sleep(400)
    FileAppend("FP:P5c own-timer-armed-after-Close-fired=" . p2TimerFired . "`n", g_out, "UTF-8")
    Check(p2TimerFired = true, "P5c own one-shot armed AFTER Picker.Close() still fires (loop alive post-close)")
} catch as e {
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    FileAppend("FP:P5_EXCEPTION " . msg . "`n", g_out, "UTF-8")
    g_fail += 1
}

; ============================ tail ============================
Say(s) {
    global g_out
    FileAppend(s . "`n", g_out, "UTF-8")
}
Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
if (g_fail == 0) {
    Say("ALL_ASSERTIONS_PASS")
} else {
    Say("ASSERTIONS_FAILED")
}

SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)
ExitApp(g_fail = 0 ? 0 : 1)

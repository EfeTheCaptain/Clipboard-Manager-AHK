#Requires AutoHotkey v2.0
; Off, not Force: Force would silently terminate an already-running copy, which
; for a clipboard tool means killing the process that holds the database and the
; listener. The mutex below does that job properly: say so once, then exit.
#SingleInstance Off
; clipboard.ahk - the main script.
;
; What it does, in order, and nothing else:
;   1. reads settings.ini (a missing file is fine, defaults are used);
;   2. reads armed.flag (a missing file is fine, nothing is armed);
;   3. with --report, prints what it would do and exits, touching nothing;
;   4. takes the single-instance lock;
;   5. if history is not armed, says so and exits without touching the database,
;      the clipboard or the keyboard;
;   6. opens history.db only if CheckDatabase accepts it (and creates it only on
;      a first armed run);
;   7. registers the clipboard listener only if capture is armed;
;   8. opens the window on the hotkey (or immediately with --show).
;
; Every one of those decisions is in modules/product.ahk and has a test. This
; file is the thin part that cannot be tested without being the real product, so
; it is kept small enough to read in one sitting.
;
; Honest limits, stated here because this is the file the owner opens:
;   - history.db is PLAINTEXT. modules/vault.ahk can seal an export with a PIN,
;     but nothing in this path encrypts the live database.
;   - paste is not implemented as an automatic Ctrl+V here. Picking an item puts
;     its text on the clipboard; sending the keystroke is modules/paste.ahk's
;     decision and is not wired in this build. With paste unarmed, nothing is
;     placed at all.
;   - images are shown and can be deleted, and cannot be put back on the
;     clipboard yet (modules/recall.ahk refuses them by name).

#Include %A_ScriptDir%\modules\utils.ahk
#Include %A_ScriptDir%\modules\settings.ahk
#Include %A_ScriptDir%\modules\product.ahk
#Include %A_ScriptDir%\modules\capture.ahk
#Include %A_ScriptDir%\modules\picker.ahk
#Include %A_ScriptDir%\modules\recall.ahk

; ------------------------------------------------------------------ own errors
; A clipboard tool that dies with a dialog is worse than one that logs and stops.
; This writes the message and line to logs/startup_error.txt, then exits.
OnError(Fatal)

Fatal(e, mode) {
    line := Format("{} @ {}{}{}`n", e.Message, e.Line, e.File, "`n", e.Stack)
    try {
        if !DirExist(A_ScriptDir . "\logs")
            DirCreate(A_ScriptDir . "\logs")
        FileAppend(line, A_ScriptDir . "\logs\startup_error.txt", "UTF-8")
    }
    ExitApp(1)
}

; True when this process has somewhere to write standard output. A GUI script
; started from Explorer has no stdout handle at all â€” GetStdHandle returns 0 and
; FileAppend("*") throws "(6) The handle is invalid" â€” while a redirected or
; piped run returns a real handle even though there is no console window. The
; handle value is the honest test, not GetConsoleWindow.
HasStdout() {
    return DllCall("kernel32.dll\GetStdHandle", "Int", -11, "Ptr") != 0
}

; --------------------------------------------------------------------- startup
; Settings and arming are read before the single-instance lock, because --report
; has to work while the tool is already running: "what would this copy do" is a
; question you ask about the running one.
settingsPath := A_ScriptDir . "\settings.ini"
dbPath := A_ScriptDir . "\history.db"
flagPath := A_ScriptDir . "\" Product.flagFile

load := Settings.Load(settingsPath)
arming := Product.ReadArming(flagPath)
decide := Product.Decide(load, arming)
banner := Product.Banner(decide, flagPath)

; --report prints what the tool would do and exits. No dialog, no lock, no
; database, no listener, no clipboard: this is the mode a test and a curious
; owner use.
if HasArg("report") {
    text := JoinLines(banner, "`n")
    if HasStdout()
        FileAppend(text "`n", "*", "UTF-8")
    else
        MsgBox(text, "Clipboard: what this copy would do", "Iconi T8")
    ExitApp(0)
}

; Not armed: say so once, leave a note in logs/, and leave. No database, no
; listener, no hotkey. This is the state a fresh copy is in. Written to stdout
; as well as the log so a script or a terminal can read it; the message box is
; only the fallback when there is nowhere to write.
if !decide.history {
    text := JoinLines(banner, "`n")
    try {
        if !DirExist(A_ScriptDir . "\logs")
            DirCreate(A_ScriptDir . "\logs")
        FileAppend(text "`n", A_ScriptDir . "\logs\startup.txt", "UTF-8")
    }
    shown := false
    if HasStdout() {
        FileAppend(text "`n", "*", "UTF-8")
        shown := true
    }
    if !shown
        MsgBox(text, "Clipboard is not armed", "Iconi T8")
    ExitApp(0)
}

; One copy only, from here on: this process may hold the database, a listener
; and a global hotkey. The mutex name is the stage 0 one, so an older build
; running during an upgrade is also detected.
if !SingleInstance.TryAcquire() {
    MsgBox("Clipboard is already running." "`n`n"
        . "Press your hotkey (Win+V by default) to open its window.", "Clipboard", "Iconi T3")
    ExitApp(0)
}

; ------------------------------------------------------------------ database
; History is armed, so the first run is allowed to create an empty history.db.
; That is the only creation this build does: an existing but empty file is a
; damaged history and is refused, never repaired or replaced, because losing a
; history is not something the owner should discover after the fact.
check := Product.CheckDatabase(dbPath, decide.history)
if !check.ok {
    MsgBox("No history database to open (`" " check.reason "`")." "`n`n"
        . "Expected: " dbPath "`n"
        . "This build does not rename, repair or replace an existing history."
        . "`n`nIf the file is empty or damaged, move it aside yourself and start again.",
        "Clipboard", "Icon! T8")
    SingleInstance.Release()
    ExitApp(2)
}

creating := (check.reason = "create_new")
; Init's second parameter is "may create", not "this is new": false opens the
; database READ-ONLY, which would break the schema step. The gate above already
; decided whether creating is allowed, so this passes yes.
SQLiteTest.Init(dbPath, true)
Cards.EnsureSchema()
if creating {
    try {
        if !DirExist(A_ScriptDir . "\logs")
            DirCreate(A_ScriptDir . "\logs")
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " created an empty history at " dbPath "`n",
            A_ScriptDir . "\logs\startup.txt", "UTF-8")
    }
}

; -------------------------------------------------------------- clipboard use
; Placing a picked item on the clipboard is only allowed when paste is armed.
; The writer is A_Clipboard; Recall still decides whether a card may be placed.
if decide.paste
    Recall.Arm(PlaceText)

PlaceText(s) {
    A_Clipboard := s
}

; The item callback: place it if allowed, then the count and time move. The
; bookkeeping happens only if the placement actually happened, so a refused
; image does not look "used".
;
; The text is placed first and focus is given back by the window before this
; returns. Nothing here sends a keystroke: with paste armed, the owner still
; presses Ctrl+V. That is honest for this build, and it cannot paste into the
; wrong window.
OnPick(id) {
    if !id
        return
    payload := Recall.Payload(id)
    res := Recall.Place(payload)
    if res.placed
        Recall.MarkUsed(id)
}

OnDelete(id) {
    ; Cards.Delete already ran inside the window; the file, if any, was removed
    ; there too. Nothing to do, kept as an explicit seam for a log line later.
}

; ------------------------------------------------------------------ the hotkey
; Not named `hotkey`: that is the name of the built-in Hotkey function, and a
; local variable with the same name makes the call on the next line fail.
hk := load.values.Has("hotkey") ? load.values["hotkey"] : "#v"
if (Trim(hk) = "")
    hk := "#v"
try {
    ; Not marked "~", so pressing it does not also reach the focused application.
    Hotkey(hk, ShowWindow)
} catch as e {
    MsgBox("Cannot register the hotkey [" hk "]: " e.Message "`n`n"
        . "Another program may own it. Change `"hotkey`" in settings.ini.",
        "Clipboard", "Icon! T8")
}

ShowWindow(*) {
    if Picker.gui
        Picker.gui.Hide()
    lockMinutes := load.values.Has("lock_minutes") ? load.values["lock_minutes"] : 0
    res := Picker.Open(OnPick, OnDelete, lockMinutes, DropKey)
}

; --show opens the window immediately instead of waiting for the hotkey. It is
; how the owner can check an armed copy without registering a global key, and
; how a run can be started from a script without typing anything.
if HasArg("show")
    ShowWindow()

; Called when the window locks itself after idleness. There is no live key in
; this build (the database is plaintext), so this only records that it happened;
; wiring the vault key here is the change that makes this line matter.
DropKey() {
    ; Intentionally empty until the vault is in the product path. Leaving it
    ; empty is honest; pretending to drop a key that does not exist is not.
}

; -------------------------------------------------------------------- capture
; Registered LAST, after the window exists, so a clipboard change can never
; arrive at a half-built program. Capture.StoreCapturedText writes through
; Cards.Add via the same intake rule the tests use.
if decide.capture {
    Capture.Init(FormatTime(, "yyyyMMdd_HHmmss"))
    Capture.StoreWith(CaptureProductText)
}

; Replaces the stage 0 text path with the product one: kind detection and the
; card columns. Never shows a dialog from a clipboard callback â€” that would halt
; capture mid-copy. It does not swallow the failure either: the exception goes
; back to StoreCapturedText, which turns it into "capture_store_error" so the log
; says a copy was lost instead of claiming it was stored.
CaptureProductText(text) {
    Product.IntakeText(text, "", "")
}

OnExit(Shutdown)

Shutdown(reason, code) {
    try StopWatching()
    try Picker.Close()
    try SQLiteTest.Close()
    try SingleInstance.Release()
    return 0
}

StopWatching() {
    if decide.capture
        Capture.Shutdown()
}

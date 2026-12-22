#Requires AutoHotkey v2.0
; Off, not Force: Force would silently terminate an already-running copy, which
; for a clipboard tool means killing the process that holds the database and the
; listener. The mutex below does that job properly: say so once, then exit.
#SingleInstance Off
global usingVault
global load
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
;   - history.db is PLAINTEXT unless vault_file is set in settings.ini. Setting it
;     switches storage to modules/store.ahk: the database and its FTS index live
;     on :memory: and are saved as a sealed image with PBKDF2 + AES-256-GCM.
;   - the vault PIN is asked for at launch and never stored. The derived key stays
;     in memory while the tool runs, because capture must keep working while the
;     UI is locked, as agreed. An idle lock hides the window and asks for the PIN
;     again to show it; it is not a claim that process memory was wiped.
;   - paste is wired but only when "paste" is in armed.flag. Picking an item puts
;     the payload on the clipboard; modules/deliver.ahk then decides whether a
;     Ctrl+V may be sent, and sends it only after the target window is verified
;     foreground and not higher integrity than this process. "sent" and
;     "confirmed" are reported as separate facts; read-back verification is off by
;     default. With paste unarmed, nothing is placed at all.
;   - images are stored on disk separately (a plaintext PNG, or a sealed sidecar
;     record in vault mode) and can be placed back on the clipboard as a picture
;     through Recall.ArmImages. A card with no stored bytes -- an oversize image
;     kept only as a note -- is refused by name rather than faked.

#Include %A_ScriptDir%\modules\utils.ahk
#Include %A_ScriptDir%\modules\settings.ahk
#Include %A_ScriptDir%\modules\product.ahk
#Include %A_ScriptDir%\modules\picture.ahk
#Include %A_ScriptDir%\modules\capture.ahk
#Include %A_ScriptDir%\modules\picker.ahk
#Include %A_ScriptDir%\modules\recall.ahk
#Include %A_ScriptDir%\modules\richpaste.ahk
#Include %A_ScriptDir%\modules\settingsui.ahk
#Include %A_ScriptDir%\modules\transfer.ahk
#Include %A_ScriptDir%\modules\deliver.ahk
#Include %A_ScriptDir%\modules\store.ahk
#Include %A_ScriptDir%\modules\store_wiring.ahk
#Include %A_ScriptDir%\modules\startup.ahk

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

; ------------------------------------------------- settings -> runtime wiring
; The settings window edits load.values in place and then calls
; ClearSettingsFlag (through SettingsUi's onClosed). appliedKeys remembers what
; was last pushed into the layers, so a save only touches changed keys.
appliedKeys := Map()

ApplySettingsToRuntime() {
    global load, appliedKeys
    v := load.values
    needRefresh := false
    sp := v.Has("search_prefix_kb") ? v["search_prefix_kb"] : 100
    if !appliedKeys.Has("search_prefix_kb") || appliedKeys["search_prefix_kb"] != sp {
        SQLiteTest.ConfigureSearchPrefix(sp)
        if SQLiteTest.db {
            try SQLiteTest.SyncSearchPrefixes()
        }
        appliedKeys["search_prefix_kb"] := sp
    }
    fr := v.Has("first_rows") ? v["first_rows"] : 100
    if !appliedKeys.Has("first_rows") || appliedKeys["first_rows"] != fr {
        appliedKeys["first_rows"] := fr
        Picker.ConfigurePageSize(fr)
    }
    pl := v.Has("preview_lines") ? v["preview_lines"] : 30
    if !appliedKeys.Has("preview_lines") || appliedKeys["preview_lines"] != pl {
        appliedKeys["preview_lines"] := pl
        Picker.ConfigurePreviewLines(pl)
        needRefresh := true
    }
    rg := v.Has("row_gap") ? v["row_gap"] : 0
    if !appliedKeys.Has("row_gap") || appliedKeys["row_gap"] != rg {
        appliedKeys["row_gap"] := rg
        Picker.ConfigureRowGap(rg)
    }
    hf := v.Has("hide_from_capture") ? v["hide_from_capture"] : 1
    if !appliedKeys.Has("hide_from_capture") || appliedKeys["hide_from_capture"] != hf {
        appliedKeys["hide_from_capture"] := hf
        Picker.ConfigureHideFromCapture(hf ? true : false)
    }
    dg := v.Has("duplicate_guard_seconds") ? v["duplicate_guard_seconds"] : 1
    if !appliedKeys.Has("duplicate_guard_seconds") || appliedKeys["duplicate_guard_seconds"] != dg {
        appliedKeys["duplicate_guard_seconds"] := dg
        Capture.ConfigureGuard(dg)
    }
    ia := v.Has("ignore_apps") ? v["ignore_apps"] : "Photoshop.exe"
    if !appliedKeys.Has("ignore_apps") || appliedKeys["ignore_apps"] != ia {
        appliedKeys["ignore_apps"] := ia
        Capture.ConfigureIgnoreApps(ia)
    }
    sw := v.Has("start_with_windows") ? v["start_with_windows"] : 0
    if !appliedKeys.Has("start_with_windows") || appliedKeys["start_with_windows"] != sw {
        appliedKeys["start_with_windows"] := sw
        Startup.Apply(sw ? true : false)
    }
    if (needRefresh && IsObject(Picker.gui) && DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))
        Picker._Refresh(true)
}

ApplySettingsToRuntime()

; -------------------------------------------------------------- database/store
; Two storage shapes, chosen by vault_file in settings.ini:
;   empty  - the plaintext history.db from earlier builds (unchanged);
;   a path - the PIN-protected store in modules/store.ahk. Nothing is written to
;            history.db in that mode, and the database lives on :memory:.
; An existing store is always opened, never replaced by a new plaintext history.
usingVault := (IsObject(decide.vault) && decide.vault.enabled)
if usingVault {
    ; A bare file name in settings.ini means "next to this script". Resolving it
    ; here keeps a shortcut launch (whose working directory may differ) from
    ; opening a different file than the one in the tool's own folder.
    if !RegExMatch(decide.vault.file, "^(?:[A-Za-z]:\\|\\\\|/)")
        decide.vault.file := A_ScriptDir . "\" . decide.vault.file
    created := !FileExist(decide.vault.file)
    pin := AskPin(created)
    if (pin = "") {
        MsgBox("A PIN is needed to open the encrypted history." "`n`n"
            . "File: " decide.vault.file "`n`n"
            . "Nothing was opened or changed.", "Clipboard", "Iconi T8")
        SingleInstance.Release()
        ExitApp(3)
    }
    if created {
        allowed := Product.VaultCreateAllowed(decide, pin)
        if !allowed.ok {
            MsgBox("Refusing to create the encrypted history (" allowed.reason ").",
                "Clipboard", "Icon! T8")
            SingleInstance.Release()
            ExitApp(3)
        }
    }
    opened := SecureStore.Open(decide.vault.file, pin, created)
    if !opened.ok {
        pin := ""
        MsgBox(StoreFailureText(opened), "Clipboard", "Icon! T8")
        SingleInstance.Release()
        ExitApp(2)
    }
    if created {
        warning := Vault.PinWarning(pin)
        LogStartup("created an empty encrypted history at " decide.vault.file)
    }
    pin := ""   ; the PIN is not kept; the vault session holds only the derived key
    if (created && warning != "")
        MsgBox("The encrypted history was created." "`n`n" warning, "Clipboard", "Icon! T20")
} else {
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
    if creating
        LogStartup("created an empty history at " dbPath)
}

; A short PIN is allowed, because refusing one would push the owner to write it
; on a note; it is not called secure. The warning is computed while the PIN still
; exists (above) and shown once, at creation.

; ------------------------------------------------------------ storage saving
; A vault save is what makes a copy durable: it writes the sealed database image.
; The store debounces a burst of copies and Close() flushes on exit, so the
; newest copy is not lost. A failed save leaves the store dirty and is visible
; through SecureStore.lastError; nothing here converts it to "stored".
; The plaintext path needs no save: SQLite writes it directly.

; One small helper for the log line, so both storage paths write the same shape.
LogStartup(text) {
    try {
        if !DirExist(A_ScriptDir . "\logs")
            DirCreate(A_ScriptDir . "\logs")
        FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") " " text "`n",
            A_ScriptDir . "\logs\startup.txt", "UTF-8")
    }
}

; -------------------------------------------------------------- clipboard use
; Placing a picked item on the clipboard is only allowed when paste is armed.
; The writer is A_Clipboard; Recall still decides whether a card may be placed.
if decide.paste {
    Recall.Arm(PlaceText, PlaceRich)
    Recall.ArmImages(Store_LoadPicture, PutPicture)
}

PlaceText(s) {
    A_Clipboard := s
}

PlaceRich(s) {
    RichPaste.PlaceBoth(s)
}

; The item callback. The window has already hidden itself and given focus back,
; and it passes that focus result in. Recall.Place puts the text on the
; clipboard only if recall was armed with a writer; Deliver then decides whether
; a Ctrl+V may be sent, sends it if paste was asked for, and reports sent and
; confirmed as separate facts.
;
; This is the one place that can type into another application. It does so only
; when "paste" is in armed.flag, and the keystroke goes only after the target is
; actually foreground and not higher integrity than this process.
OnPick(id, focus := 0) {
    if !id
        return
    payload := Recall.Payload(id)
    target := 0
    if decide.paste
        target := Picker.prevHwnd
    ; A class static must be bound with ObjBindMethod before it is handed to another
    ; function: taken as a bare value, its call receives the arguments in the wrong
    ; slots, which either throws or silently drops the first one.
    res := Deliver.Run(payload, ObjBindMethod(Recall, "Place"), ObjBindMethod(Paste, "SendPasteKeys"), target,
        decide.paste, 0)
    if res.placed {
        Recall.MarkUsed(id)
        if usingVault
            SecureStore.Save()   ; an explicit pick must be durable, not debounced
    }
    ; A refusal is not silent: it is written where the startup log is written, so
    ; "I picked it and nothing pasted" has an answer. No dialog: the caller may
    ; already be typing elsewhere.
    if (res.status != "placed" && res.status != "sent")
        LogStartup("pick " id " status=" res.status " reason=" res.reason)
}

OnDelete(id) {
    ; Cards.Delete already ran inside the window; the payload, if any, was removed
    ; there too. The vault image has to be saved for the deletion to persist.
    if usingVault
        SecureStore.Save()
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

; A vault session is unlocked at launch, so the first window does not ask twice.
; Once an idle lock or an explicit hide has happened, showing the window requires
; the PIN again even though capture may still hold the derived key in memory.
uiUnlocked := true

ShowWindow(*) {
    if Picker.gui
        Picker.Hide()
    global uiUnlocked
    if (usingVault && !uiUnlocked) {
        pin := AskPin(false)
        if (pin = "")
            return
        if !SecureStore.VerifyPin(pin) {
            pin := ""
            MsgBox("That PIN does not open this history.", "Clipboard", "Icon! T8")
            return
        }
        pin := ""
        uiUnlocked := true
    }
    lockMinutes := load.values.Has("lock_minutes") ? load.values["lock_minutes"] : 0
    ; The window deletes a card's payload, but only the product knows that a vault
    ; picture's bytes are a sealed record rather than a file.
    Picker.deletePayload := DeletePayload
    Picker.AttachImageLoader(Store_LoadPicture)
    Picker.AttachSettingsOpener(OpenPickerSettings)
    Picker.AttachSettingsCloser(ClosePickerSettings)
    SettingsUi.AttachFilePicker(PickTransferFile)
    SettingsUi.AttachTransfer(ExportHistory, ImportHistory)
    pwPct := load.values.Has("picker_width_pct") ? load.values["picker_width_pct"] : 85
    phPct := load.values.Has("picker_height_pct") ? load.values["picker_height_pct"] : 80
    Picker.ConfigureSize(pwPct, phPct)
    previewFontSize := load.values.Has("preview_font_size") ? load.values["preview_font_size"] : 14
    Picker.ConfigurePreviewFont(previewFontSize)
    Picker.Open(OnPick, OnDelete, lockMinutes, OnIdleLock)
}

OpenPickerSettings() {
    sg := SettingsUi.Open(Picker.gui ? Picker.gui.Hwnd : 0, load.values, settingsPath, ClearSettingsFlag)
    ; Open returns 0 when a window is already open: the flag must stay set
    ; then, or the next click into settings reads as click-outside.
    if !sg && !SettingsUi.IsOpen()
        Picker.settingsOpen := false
}

ClearSettingsFlag() {
    Picker.settingsOpen := false
    ApplySettingsToRuntime()
}

ClosePickerSettings() {
    SettingsUi.CloseOpen()
}

; --------------------------------------------------- history export / import
; SPEC 14.4.5: the settings window never opens a dialog and never touches
; SQLite; it calls back into these closures with the path the owner chose.
PickTransferFile(mode, suggested := "") {
    if (mode = "import")
        return FileSelect(3, A_ScriptDir, "Import clipboard history", "Clipboard history export (*.db)")
    ; "S16": Save dialog with the overwrite prompt; the suggested filename is
    ; prefilled in the edit field (FileSelect RootDir\Filename form).
    return FileSelect("S16", A_ScriptDir . "\" . suggested, "Export clipboard history", "Clipboard history export (*.db)")
}

ExportHistory(file) {
    return Transfer.Export(SQLiteTest.db, file)
}

ImportHistory(file) {
    res := Transfer.Import(SQLiteTest.db, file)
    ; SPEC 14.4.4: a successful import in vault mode is sealed by the normal
    ; debounced save; plaintext mode writes directly and needs nothing extra.
    if (IsObject(res) && res.ok && usingVault)
        SecureStore.MarkDirty()
    return res
}

; --show opens the window immediately instead of waiting for the hotkey. It is
; how the owner can check an armed copy without registering a global key.
if HasArg("show")
    ShowWindow()

; Called when the window hides itself after idleness. The agreed behavior keeps
; capture running and may keep the key in memory; it does not keep the window
; readable, so the next show asks for the PIN. For a plaintext database there is
; no key to drop and no PIN to ask; the window simply hides.
OnIdleLock() {
    global uiUnlocked
    uiUnlocked := false
}

; ------------------------------------------------------ PIN and failure wording
; An InputBox, not a command-line PIN: a PIN passed as an argument would be
; visible to every process on the machine through the command line. The answer
; is never written anywhere; only the derived key survives, inside Vault.
AskPin(creating) {
    title := creating ? "Create the encrypted clipboard history"
        : "Unlock the clipboard history"
    prompt := creating
        ? "Choose a PIN. It is the only way to open this history; there is no recovery."
        : "Enter the PIN for the encrypted clipboard history."
    try {
        ; Password masks the PIN on screen; it is never written to a file or a
        ; command line either. Hiding it from the screen is the only part a dialog
        ; can do, and it is worth doing.
        ib := InputBox(prompt, title, "w420 h150 Password", "")
        if (ib.Result != "OK")
            return ""
        return ib.Value
    } catch {
        return ""
    }
}

; The store already names its refusals. This turns them into sentences without
; hiding which case happened, and never says a damaged or locked store opened.
StoreFailureText(opened) {
    reason := IsObject(opened) ? opened.reason : "unknown"
    detail := ""
    if IsObject(opened) {
        if opened is Map {
            if opened.Has("detail")
                detail := opened["detail"]
        } else if opened.HasOwnProp("detail")
            detail := opened.detail
    }
    if (reason = "unlock_failed")
        return "The PIN did not open the history, or the encrypted file has been changed."
            . "`n`nNothing was read. The file was left exactly as it was."
    if (reason = "damaged_store")
        return "The encrypted history is damaged or is not a clipboard store."
            . "`n`nNothing was read or replaced." (detail != "" ? "`n`n" detail : "")
    if (reason = "empty_file")
        return "The encrypted history file is empty. Nothing was read or replaced."
    return "The encrypted history could not be opened (" reason ")."
        . (detail != "" ? "`n`n" detail : "")
}

; -------------------------------------------------------------------- capture
; Registered LAST, after the window exists, so a clipboard change can never
; arrive at a half-built program. Capture.StoreCapturedText writes through
; Cards.Add via the same intake rule the tests use.
if decide.capture {
    Capture.Init(FormatTime(, "yyyyMMdd_HHmmss"))
    Capture.StoreWith(CaptureProductText)
    Capture.StoreImageWith(CaptureProductImage)
}

OnExit(Shutdown)

Shutdown(reason, code) {
    try StopWatching()
    try Picker.Close()
    if usingVault {
        ; The debounce may not have fired yet. Flushing here is the difference
        ; between the newest copy being saved and being lost at exit.
        try SecureStore.Flush()
        try SecureStore.Close(true)
    } else {
        try SQLiteTest.Close()
    }
    try SingleInstance.Release()
    return 0
}

StopWatching() {
    if decide.capture
        Capture.Shutdown()
}

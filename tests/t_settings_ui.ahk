#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_settings_ui.ahk
; Synthetic tests for modules/settingsui.ahk (SPEC 12.5, ROADMAP M-RT3).
;
; The window is BUILT HIDDEN and never shown: Build() only creates controls, so
; no window, no focus, no message box. Every file is a temp .ini under
; %TEMP%\opencode and is deleted at the end; the real settings.ini,
; clipboard_vault.db and the clipboard are never touched.
;
; Assertions: validation refusals write nothing and leave the handed-in Map
; alone; a valid save round-trips through Settings.Load on a temp ini, updates
; the Map in place, keeps unknown keys and runs the callback; the apply-time
; hint lists the SPEC 12.5.5 live/restart split; vault_file is a plain path and
; no secret appears in any control. Handlers are called directly with a 0 swin,
; exactly as the product's closures call them with the real Gui.

#Include %A_ScriptDir%\..\modules\settingsui.ahk

g_out := A_ScriptDir . "\t_settings_ui_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_out
    FileAppend("ONERROR " e.Message " @" e.Line "`n", g_out, "UTF-8")
    ExitApp(9)
}

g_pass := 0
g_fail := 0
Say(s) {
    global g_out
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

; The window's own onClosed hook: a counter, so "the callback ran" is provable.
g_closed := 0
MarkClosed() {
    global g_closed
    g_closed += 1
}

; A fresh values Map from the real defaults (the product hands over load.values).
FreshValues() {
    values := Map()
    for k, v in Settings.defaults
        values[k] := v
    return values
}

tmpDir := EnvGet("TEMP") . "\opencode"
DirCreate(tmpDir)
iniPath := tmpDir . "\_settingsui_test.ini"
pctPath := tmpDir . "\_settingsui_pct.ini"
killFiles() {
    global iniPath, pctPath
    if FileExist(iniPath)
        FileDelete(iniPath)
    if FileExist(pctPath)
        FileDelete(pctPath)
}
killFiles()

; ------------------------------------------------------- a) one control per key
values := FreshValues()
swin := SettingsUi.Build(0, values, iniPath, MarkClosed)
CheckTrue("the built window is a Gui", swin is Gui)
Check("Settings.defaults holds the 18 spec keys", Settings.defaults.Count, 18)
CheckTrue("every default key has a control", swin._ctl.Count = Settings.defaults.Count)
missing := ""
for key, def in Settings.defaults
    if !swin._ctl.Has(key)
        missing .= key . " "
Check("no default key is missing a control", missing, "")
CheckTrue("hide_from_capture is a checkbox", swin._ctl["hide_from_capture"] is Gui.CheckBox)
CheckTrue("start_with_windows is a checkbox", swin._ctl["start_with_windows"] is Gui.CheckBox)
CheckTrue("lock_minutes is a choice list", swin._ctl["lock_minutes"] is Gui.DDL)
CheckTrue("a numeric key is an edit, not a flag", swin._ctl["big_text_kb"] is Gui.Edit)
CheckTrue("a 1-default non-flag key is an edit", swin._ctl["duplicate_guard_seconds"] is Gui.Edit)
CheckTrue("the first percentage is an edit", swin._ctl["picker_width_pct"] is Gui.Edit)
CheckTrue("a string key is an edit", swin._ctl["hotkey"] is Gui.Edit)
Check("the lock list starts on the default choice",
    SettingsUi._ChoiceToMinutes(SettingsUi._Raw(swin._ctl["lock_minutes"])), 60)

; ------------------------------------- b) an out-of-range pct refuses the save
; A pre-written file proves "writes nothing" (it must be byte identical).
if FileExist(iniPath)
    FileDelete(iniPath)
FileAppend("[settings]`nhotkey = #z`n", iniPath, "UTF-8")
fileBefore := FileRead(iniPath, "UTF-8")
closedBefore := g_closed
mapBefore := values["picker_width_pct"]
swin._ctl["picker_width_pct"].Value := "200"
ok := SettingsUi._OnSave(0, values, iniPath, MarkClosed, swin._ctl, swin._status)
Check("an out-of-range percentage refuses the save", ok, false)
Check("a refused save leaves the file untouched", FileRead(iniPath, "UTF-8"), fileBefore)
Check("a refused save leaves the Map alone", values["picker_width_pct"], mapBefore)
Check("a refused save runs no callback", g_closed - closedBefore, 0)
CheckTrue("the status says Not saved", InStr(swin._status.Value, "Not saved") > 0)
CheckTrue("the status names the offending key", InStr(swin._status.Value, "picker_width_pct") > 0)

CheckTrue("the problem reads as plain label then key then colon",
    InStr(swin._status.Value, "Window Width (picker_width_pct): must be between 30 and 100") > 0)

; A non-numeric percentage is refused the same way.
swin._ctl["picker_width_pct"].Value := "abc"
ok := SettingsUi._OnSave(0, values, iniPath, MarkClosed, swin._ctl, swin._status)
Check("a non-numeric percentage refuses the save", ok, false)
CheckTrue("the status asks for a whole number", InStr(swin._status.Value, "whole number") > 0)
swin._ctl["picker_width_pct"].Value := "85"

; -------------------------------------- c) a non-choice lock value is refused
lk := swin._ctl["lock_minutes"]
try {
    lk.Value := "not choice"
} catch as e {
}
; A DropDownList normally clamps to a real choice; if it did, swap in a fake
; control that keeps the bad text so _Validate sees it (the same read path the
; product uses on a real list).
if (SettingsUi._Raw(swin._ctl["lock_minutes"]) != "not choice")
    swin._ctl["lock_minutes"] := {Text: "not choice", Value: "not choice"}
lockBefore := values["lock_minutes"]
closedBefore := g_closed
ok := SettingsUi._OnSave(0, values, iniPath, MarkClosed, swin._ctl, swin._status)
Check("a non-choice lock value refuses the save", ok, false)
Check("the refused lock value leaves the Map alone", values["lock_minutes"], lockBefore)
Check("the refused lock value runs no callback", g_closed - closedBefore, 0)
CheckTrue("the status names lock_minutes", InStr(swin._status.Value, "lock_minutes") > 0)
CheckTrue("the status lists the agreed choices", InStr(swin._status.Value, "1 h") > 0)

CheckTrue("the lock problem carries the plain label",
    InStr(swin._status.Value, "Auto-Lock (lock_minutes): must be one of") > 0)
swin._ctl["lock_minutes"] := lk

; --------------------------------------- d) a non-numeric number is refused
numCtl := swin._ctl["big_text_kb"]
numBefore := numCtl.Value
numCtl.Value := "abc"
ok := SettingsUi._OnSave(0, values, iniPath, MarkClosed, swin._ctl, swin._status)
Check("a non-numeric number refuses the save", ok, false)
CheckTrue("the status names big_text_kb", InStr(swin._status.Value, "big_text_kb") > 0)
numCtl.Value := numBefore

; ------------------------------------------------ i) the percentage range rules
Check("validation accepts 30", SettingsUi._Validate(Map("picker_width_pct", {Value: "30"})).problems.Length, 0)
Check("validation accepts 100", SettingsUi._Validate(Map("picker_width_pct", {Value: "100"})).problems.Length, 0)
Check("validation refuses 29", SettingsUi._Validate(Map("picker_width_pct", {Value: "29"})).problems.Length, 1)
Check("validation refuses 101", SettingsUi._Validate(Map("picker_width_pct", {Value: "101"})).problems.Length, 1)
Check("validation refuses a non-numeric pct", SettingsUi._Validate(Map("picker_width_pct", {Value: "abc"})).problems.Length, 1)
Check("validation refuses a non-choice lock", SettingsUi._Validate(Map("lock_minutes", {Value: "not choice"})).problems.Length, 1)
Check("validation accepts a real lock choice", SettingsUi._Validate(Map("lock_minutes", {Value: "2.5 h"})).problems.Length, 0)
Check("validation accepts a checkbox key", SettingsUi._Validate(Map("hide_from_capture", {Value: 1})).problems.Length, 0)
Check("validation accepts any text key", SettingsUi._Validate(Map("hotkey", {Value: "#v"})).problems.Length, 0)

Check("validation accepts preview font 10", SettingsUi._Validate(Map("preview_font_size", {Value: "10"})).problems.Length, 0)
Check("validation accepts preview font 28", SettingsUi._Validate(Map("preview_font_size", {Value: "28"})).problems.Length, 0)
Check("validation refuses preview font 9", SettingsUi._Validate(Map("preview_font_size", {Value: "9"})).problems.Length, 1)
Check("validation refuses preview font 29", SettingsUi._Validate(Map("preview_font_size", {Value: "29"})).problems.Length, 1)
pf := SettingsUi._Validate(Map("preview_font_size", {Value: "9"})).problems[1]
CheckTrue("the font problem starts with plain label and key",
    InStr(pf, "Preview Font Size (preview_font_size): must be between 10 and 28") = 1)

; slice 15: ranged numeric keys are refused by the window before any write
Check("validation accepts row_gap 40", SettingsUi._Validate(Map("row_gap", {Value: "40"})).problems.Length, 0)
Check("validation refuses row_gap 41", SettingsUi._Validate(Map("row_gap", {Value: "41"})).problems.Length, 1)
Check("validation accepts negative row_gap", SettingsUi._Validate(Map("row_gap", {Value: "-30"})).problems.Length, 0)
Check("validation refuses row_gap -31", SettingsUi._Validate(Map("row_gap", {Value: "-31"})).problems.Length, 1)
rgp := SettingsUi._Validate(Map("row_gap", {Value: "41"})).problems[1]
CheckTrue("the row gap problem names label, key and range",
    InStr(rgp, "Row Gap (row_gap): must be between -30 and 40 (got 41).") = 1)
Check("validation accepts first_rows 1", SettingsUi._Validate(Map("first_rows", {Value: "1"})).problems.Length, 0)
Check("validation refuses first_rows 0", SettingsUi._Validate(Map("first_rows", {Value: "0"})).problems.Length, 1)
Check("validation accepts first_rows 2000", SettingsUi._Validate(Map("first_rows", {Value: "2000"})).problems.Length, 0)
Check("validation refuses first_rows 2001", SettingsUi._Validate(Map("first_rows", {Value: "2001"})).problems.Length, 1)
Check("validation accepts preview_lines 5", SettingsUi._Validate(Map("preview_lines", {Value: "5"})).problems.Length, 0)
Check("validation refuses preview_lines 4", SettingsUi._Validate(Map("preview_lines", {Value: "4"})).problems.Length, 1)
Check("validation accepts search_prefix_kb 1", SettingsUi._Validate(Map("search_prefix_kb", {Value: "1"})).problems.Length, 0)
Check("validation refuses search_prefix_kb 0", SettingsUi._Validate(Map("search_prefix_kb", {Value: "0"})).problems.Length, 1)
Check("validation accepts duplicate_guard_seconds 0", SettingsUi._Validate(Map("duplicate_guard_seconds", {Value: "0"})).problems.Length, 0)
Check("validation refuses duplicate_guard_seconds -1", SettingsUi._Validate(Map("duplicate_guard_seconds", {Value: "-1"})).problems.Length, 1)
Check("validation accepts big_text_kb 0", SettingsUi._Validate(Map("big_text_kb", {Value: "0"})).problems.Length, 0)
Check("validation refuses big_text_kb 102401", SettingsUi._Validate(Map("big_text_kb", {Value: "102401"})).problems.Length, 1)

; slice 16: hover info panel wraps instead one long tooltip line
Check("hover box width fixed wrap width", SettingsUi._HoverW > 200 && SettingsUi._HoverW < 800, true)
SettingsUi._ClearHoverTip()
SettingsUi._ShowHover("ignore_apps", 10, 10)
CheckTrue("hover shows info panel", SettingsUi._tooltipShown)
CheckTrue("the panel exists after hover", !IsObject(SettingsUi._hoverBox) ? false : InStr(SettingsUi._hoverBox._txt.Value, "Separate") > 0)
hx := 0, hy := 0, hw := 0, hh := 0
WinGetPos(&hx, &hy, &hw, &hh, SettingsUi._hoverBox.Hwnd)
CheckTrue("hover panel height measured, not screen-tall box", hh > 0 && hh < 400)
SettingsUi._ClearHoverTip()
Check("moving off hides panel", SettingsUi._tooltipShown, false)

Check("the width default is 85 percent", Settings.defaults["picker_width_pct"], 85)
Check("the height default is 80 percent", Settings.defaults["picker_height_pct"], 80)
FileAppend("picker_width_pct = 150`n", pctPath, "UTF-8")
rPct := Settings.Load(pctPath)
Check("an out-of-range pct falls back to 85", rPct.values["picker_width_pct"], 85)
Check("the fallback is reported once", rPct.problems.Length, 1)
CheckTrue("the report quotes the 30-100 range", InStr(rPct.problems[1], "30-100") > 0)

; ------------------------------------------------------- e) a valid save
if FileExist(iniPath)
    FileDelete(iniPath)
values := FreshValues()
values["zzz_extra"] := "keep"
swin := SettingsUi.Build(0, values, iniPath, MarkClosed)
swin._ctl["picker_width_pct"].Value := "90"
closedBefore := g_closed
ok := SettingsUi._OnSave(0, values, iniPath, MarkClosed, swin._ctl, swin._status)
Check("a valid save returns true", ok, true)
CheckTrue("the save wrote the file", FileExist(iniPath))
Check("the save ran the callback once", g_closed - closedBefore, 1)
CheckTrue("the status says Saved", InStr(swin._status.Value, "Saved") > 0)
CheckTrue("the handed-in Map is still a Map", values is Map)
Check("the Map was updated in place", values["picker_width_pct"], 90)
Check("an untouched key keeps its value", values["hotkey"], "#v")
CheckTrue("numbers stay typed in the Map", values["picker_width_pct"] is Integer)
loaded := Settings.Load(iniPath)
Check("the saved pct round-trips through Load", loaded.values["picker_width_pct"], 90)
Check("the round trip is clean", loaded.problems.Length, 0)
Check("an unknown key survives the save", loaded.values["zzz_extra"], "keep")
Check("the unknown key is still in the Map", values["zzz_extra"], "keep")
Check("the lock choice survives the round trip", loaded.values["lock_minutes"], 60)

; ---------------------------------------- f) Close and Esc both run the callback
closedBefore := g_closed
rClose := SettingsUi._OnClose(0, values, MarkClosed, swin._ctl, swin._status)
Check("Close returns 0", rClose, 0)
Check("Close runs the callback", g_closed - closedBefore, 1)
closedBefore := g_closed
rEsc := SettingsUi._OnEscape(0, values, MarkClosed, swin._ctl, swin._status)
Check("Esc returns 0", rEsc, 0)
Check("Esc runs the callback", g_closed - closedBefore, 1)
rNoCb := SettingsUi._OnClose(0, values, 0, swin._ctl, swin._status)
Check("Close without a callback still returns 0", rNoCb, 0)

; ---------------------------------------------------------- g) the hint line
; ---------------------------------------------------------- g) labels, hover info, layout
labelKeys := ["hotkey", "images_folder", "text_folder", "hide_from_capture", "big_text_kb",
    "search_prefix_kb", "image_note_mb", "duplicate_guard_seconds", "first_rows", "row_gap",
    "preview_lines", "ignore_apps", "start_with_windows", "lock_minutes", "vault_file",
    "picker_width_pct", "picker_height_pct", "preview_font_size"]
wanted := Map("hotkey", "Hotkey", "images_folder", "Images Folder", "text_folder", "Text Folder",
    "hide_from_capture", "Hide From Capture", "big_text_kb", "Big Text Size",
    "search_prefix_kb", "Search Depth (KB)", "image_note_mb", "Image Note Size (MB)",
    "duplicate_guard_seconds", "Duplicate Guard", "first_rows", "Rows Shown First",
    "row_gap", "Row Gap", "preview_lines", "Preview Lines", "ignore_apps", "Ignore Apps",
    "start_with_windows", "Start With Windows", "lock_minutes", "Auto-Lock",
    "vault_file", "Vault File", "picker_width_pct", "Window Width",
    "picker_height_pct", "Window Height", "preview_font_size", "Preview Font Size")
for k in labelKeys {
    Check("Label(" k ") is plain English", SettingsUi.Label(k), wanted[k])
    CheckTrue("Label(" k ") has no underscore", InStr(SettingsUi.Label(k), "_") = 0)
    CheckTrue("Info(" k ") names the key", InStr(SettingsUi.Info(k), "Key: " k ".") > 0)
    CheckTrue("_CtlOpts(" k ") is light on dark",
        InStr(SettingsUi._CtlOpts(k), "cD8D8D8") > 0 && InStr(SettingsUi._CtlOpts(k), "2E2E2E") > 0)
}

CheckTrue("the font info carries the range with an en dash",
    InStr(SettingsUi.Info("preview_font_size"), "(monospace, 10" . Chr(0x2013) . "28)") > 0)
CheckTrue("the width info carries the range with an en dash",
    InStr(SettingsUi.Info("picker_width_pct"), "(30" . Chr(0x2013) . "100)") > 0)
CheckTrue("no top hint control", !IsObject(swin._hint))
Check("18 rows built", swin._ctl.Count, 18)
SettingsUi._openGui := swin

; no row rect may overlap another or leave the fixed client rect
rects := []
for k, r in swin._controls
    rects.Push([k, r[1], r[2], r[3], r[4]])
bad := ""
eps := 0.5
for i, a in rects {
    if (a[2] < 0 || a[3] < 0 || a[2] + a[4] > SettingsUi._W + eps || a[3] + a[5] > SettingsUi._H + eps)
        bad .= "outside:" a[1] " "
    for j, b in rects {
        if (j <= i)
            continue
        if (a[2] < b[2] + b[4] && b[2] < a[2] + a[4] && a[3] < b[3] + b[5] && b[3] < a[3] + a[5])
            bad .= a[1] "/" b[1] " "
    }
}
Check("row rects never overlap and stay inside the window", bad, "")

; the hover seam maps the middle of every row control to that key's info
hoverBad := ""
for k, r in swin._controls {
    if (SettingsUi._HoverTextFor(r[1] + r[3] / 2, r[2] + r[4] / 2) != SettingsUi.Info(k))
        hoverBad .= k " "
}
Check("hover maps every row to its own info", hoverBad, "")
Check("hover outside every row is empty", SettingsUi._HoverTextFor(1, 1), "")

; slice 15: a row is hovered as one band (label + input), not only the input
fullRowBad := ""
for k, r in swin._controls {
    if (SettingsUi._HoverKeyFor(r[1] + 2, r[2] + r[4] / 2) != k)
        fullRowBad .= k " "
    if (SettingsUi._HoverTextFor(r[1] + 2, r[2] + r[4] / 2) != SettingsUi.Info(k))
        fullRowBad .= k " "
}
Check("the whole row band answers with its own info", fullRowBad, "")
Check("hover at the window corner maps to no key", SettingsUi._HoverKeyFor(1, 1), "")
Check("hover in the right margin maps to no key", SettingsUi._HoverKeyFor(SettingsUi._W - 2, swin._controls["hotkey"][2] + swin._controls["hotkey"][4] / 2), "")
CheckTrue("the hover show counter is a number", SettingsUi._hoverShows + 0 >= 0)

; slice 15: renamed labels, removed dead key, unit + separator info text
Check("the search depth label names its unit", SettingsUi.Label("search_prefix_kb"), "Search Depth (KB)")
Check("the image note label names its unit", SettingsUi.Label("image_note_mb"), "Image Note Size (MB)")
CheckTrue("the row gap info carries its -30..40 range with an en dash", InStr(SettingsUi.Info("row_gap"), "(-30" . Chr(0x2013) . "40)") > 0)
CheckTrue("the row gap info explains what 0 does", InStr(SettingsUi.Info("row_gap"), "0 gives a row the 52 px base height") > 0)
Check("row_gap defaults to 0", Settings.defaults["row_gap"], 0)
CheckTrue("the ignore apps info explains the separators", InStr(SettingsUi.Info("ignore_apps"), "comma") > 0 && InStr(SettingsUi.Info("ignore_apps"), "spaces, semicolons or |") > 0)

; Save and Close side by side with a real gap, both inside
swin._btnSave.GetPos(&sx, &sy, &sw2, &sh2)
swin._btnClose.GetPos(&cx2, &cy2, &cw2, &ch2)
CheckTrue("Save and Close have a gap of at least 12 px", cx2 - (sx + sw2) >= 12 && cx2 > sx)
CheckTrue("Close is fully inside the window", cx2 + cw2 <= SettingsUi._W + eps)
CheckTrue("both buttons are at least 30 px tall", sh2 >= 30 && ch2 >= 30)
CheckTrue("the buttons sit below the last row", sy > SettingsUi._H - 80)

; hover handler registration seam
SettingsUi.Build(0, FreshValues(), iniPath, 0)
Check("Build registers the hover handler", SettingsUi._hoverRegistered, 1)
SettingsUi._RunClosed(0)
Check("_RunClosed unregisters the hover handler", SettingsUi._hoverRegistered, 0)

; moving the pointer off the settings window clears the info box
SettingsUi._openGui := swin
SettingsUi._tooltipShown := true
SettingsUi._OnMouseMove(0, 0, 0, 0)
Check("moving off the settings window clears the tooltip", SettingsUi._tooltipShown, false)
SettingsUi._tooltipShown := true
SettingsUi._ClearHoverTip()
Check("the clear seam empties the tooltip flag", SettingsUi._tooltipShown, false)

; slice 15: hover decision shows once per row and only on change
SettingsUi._ClearHoverTip()
beforeShows := SettingsUi._hoverShows
shown1 := SettingsUi._ShowHover("hotkey", 100, 100)
Check("first hover on row returns true", shown1, true)
Check("first hover shows tooltip", SettingsUi._tooltipShown, true)
Check("first hover increments _hoverShows", SettingsUi._hoverShows, beforeShows + 1)
shown2 := SettingsUi._ShowHover("hotkey", 130, 108)
Check("a repeated move in same row returns false", shown2, false)
Check("a repeated move in same row keeps tooltip shown", SettingsUi._tooltipShown, true)
Check("a repeated move in same row does not increment _hoverShows", SettingsUi._hoverShows, beforeShows + 1)
shown3 := SettingsUi._ShowHover("images_folder", 200, 300)
Check("moving another row returns true", shown3, true)
Check("moving another row increments _hoverShows", SettingsUi._hoverShows, beforeShows + 2)
shown4 := SettingsUi._ShowHover("", 0, 0)
Check("moving off row returns false", shown4, false)
Check("moving off every row clears tooltip", SettingsUi._tooltipShown, false)
Check("moving off row does not increment _hoverShows", SettingsUi._hoverShows, beforeShows + 2)

; ------------------------------------------------- h) no secret in the window
vaultPath := "G:\Vault\clipboard\hist.bin"
secretValues := FreshValues()
secretValues["vault_file"] := vaultPath
guiS := SettingsUi.Build(0, secretValues, iniPath, 0)
Check("vault_file shows the fed-in path", guiS._ctl["vault_file"].Value, vaultPath)
CheckTrue("vault_file is a plain editable path", guiS._ctl["vault_file"] is Gui.Edit)
CheckTrue("the vault label is not a secret box", InStr(guiS._hintText, "PIN") = 0)
dump := guiS._hintText . "`n" . guiS._status.Value
for key, ctl in guiS._ctl {
    t := ""
    try {
        t := "" . ctl.Value
    } catch as e {
        t := ""
    }
    dump .= "`n" . key . "=" . t
}
CheckTrue("no PIN appears in any control", InStr(dump, "PIN") = 0)
CheckTrue("no password is stored in the window", InStr(dump, "password") = 0)
CheckTrue("the vault path is the only vault text", InStr(dump, vaultPath) > 0)

; ------------------------------------------------------------- one window only
; A live settings window must block a second Open (two windows would each hold
; a stale snapshot of values and the older save could clobber the newer one).
SettingsUi._openGui := guiS
second := SettingsUi.Open(0, secretValues, iniPath, 0)
Check("a second Open while one is alive is refused", second, 0)
CheckTrue("the refused second window is not the live one", second != guiS)
SettingsUi._RunClosed(0)
Check("_RunClosed clears the open-window handle", SettingsUi._openGui, 0)
CheckTrue("_RunClosed cleared it to a plain 0, not an object", !IsObject(SettingsUi._openGui))

; --------------------------------------------------------- IsOpen refusal path
SettingsUi._openGui := guiS
Check("IsOpen true while a window lives", SettingsUi.IsOpen(), true)
SettingsUi._RunClosed(0)
Check("IsOpen false once released", SettingsUi.IsOpen(), false)

; --------------------------------------------------- CloseOpen releases window
; The picker lock/hide path closes the settings window: the handle must be
; destroyed and cleared so the next Open is not refused.
hOld := guiS.Hwnd
SettingsUi._openGui := guiS
Check("CloseOpen reports a window closed", SettingsUi.CloseOpen(), true)
Check("CloseOpen clears the open-window handle", SettingsUi._openGui, 0)
CheckTrue("CloseOpen destroyed the window", !DllCall("user32.dll\IsWindow", "Ptr", hOld))
Check("CloseOpen with nothing open returns false", SettingsUi.CloseOpen(), false)

; ------------------------------------------------------------- spec 14.4
; A. Source scan
src := FileRead(A_ScriptDir . "\..\modules\settingsui.ahk", "UTF-8")
Check("src has no FileSelect", InStr(src, "FileSelect"), 0)
Check("src has no MsgBox(", InStr(src, "MsgBox("), 0)
CheckTrue("src has AttachFilePicker", InStr(src, "static AttachFilePicker(") > 0)
CheckTrue("src has AttachTransfer", InStr(src, "static AttachTransfer(") > 0)

; B. Info texts
Check("preview_font_size info text exact", SettingsUi.Info("preview_font_size"),
    "Text size of both preview panes (monospace, 10" . Chr(0x2013) . "28). Key: preview_font_size. Applies at the next open.")
CheckTrue("export info mentions not encrypted", InStr(SettingsUi.Info("export"), "not encrypted") > 0)
CheckTrue("import info nonempty", SettingsUi.Info("import") != "")

; C. Open window with export/import buttons
srcGui := SettingsUi.Build(0, FreshValues(), iniPath, 0)
CheckTrue("srcGui._btnExport exists", IsObject(srcGui._btnExport))
CheckTrue("srcGui._btnImport exists", IsObject(srcGui._btnImport))
Check("Export label", srcGui._btnExport.Text, "Export" . Chr(0x2026))
Check("Import label", srcGui._btnImport.Text, "Import" . Chr(0x2026))
srcGui._btnExport.GetPos(&ex, &ey, &ew, &eh)
srcGui._btnImport.GetPos(&ix, &iy, &iw, &ih)
srcGui._btnSave.GetPos(&sx, &sy, &sw, &sh)
srcGui._btnClose.GetPos(&cx, &cy, &cw, &ch)
srcGui._status.GetPos(&stx, &sty, &stw, &sth)
CheckTrue("Export inside client area", ex >= 0 && ey >= 0 && ex + ew <= SettingsUi._W + 0.5 && ey + eh <= SettingsUi._H + 0.5)
CheckTrue("Import inside client area", ix >= 0 && iy >= 0 && ix + iw <= SettingsUi._W + 0.5 && iy + ih <= SettingsUi._H + 0.5)
Overlap(aX, aY, aW, aH, bX, bY, bW, bH) {
    return (aX < bX + bW && bX < aX + aW && aY < bY + bH && bY < aY + aH)
}
CheckTrue("Export vs Import no overlap", !Overlap(ex, ey, ew, eh, ix, iy, iw, ih))
CheckTrue("Export vs Save no overlap", !Overlap(ex, ey, ew, eh, sx, sy, sw, sh))
CheckTrue("Export vs Close no overlap", !Overlap(ex, ey, ew, eh, cx, cy, cw, ch))
CheckTrue("Export vs status no overlap", !Overlap(ex, ey, ew, eh, stx, sty, stw, sth))
CheckTrue("Import vs Save no overlap", !Overlap(ix, iy, iw, ih, sx, sy, sw, sh))
CheckTrue("Import vs Close no overlap", !Overlap(ix, iy, iw, ih, cx, cy, cw, ch))
CheckTrue("Import vs status no overlap", !Overlap(ix, iy, iw, ih, stx, sty, stw, sth))

; D. Hover
SettingsUi._openGui := srcGui
Check("hover Export returns Info export", SettingsUi._HoverTextFor(ex + ew / 2, ey + eh / 2), SettingsUi.Info("export"))
Check("hover Import returns Info import", SettingsUi._HoverTextFor(ix + iw / 2, iy + ih / 2), SettingsUi.Info("import"))

; E. Stubs
g_pickCalls := 0
g_pickMode := ""
g_pickDefault := ""
g_pickReturn := ""
g_exportCalls := 0
g_exportPath := ""
g_exportRes := 0
g_importCalls := 0
g_importPath := ""
g_importRes := 0
PickStub(mode, defaultName) {
    global g_pickCalls, g_pickMode, g_pickDefault
    g_pickCalls += 1
    g_pickMode := mode
    g_pickDefault := defaultName
    return g_pickReturn
}
ExportStub(path) {
    global g_exportCalls, g_exportPath
    g_exportCalls += 1
    g_exportPath := path
    return g_exportRes
}
ImportStub(path) {
    global g_importCalls, g_importPath
    g_importCalls += 1
    g_importPath := path
    return g_importRes
}
g_pickReturn := "X:\scratch\out.db"
g_exportRes := {ok: true, count: 7, reason: ""}
SettingsUi.AttachTransfer(ExportStub, ImportStub)
SettingsUi.AttachFilePicker(PickStub)
ok := SettingsUi._OnExport(srcGui, srcGui._status)
Check("export ok returns true", ok, true)
Check("export status", srcGui._status.Value, "Exported 7 items to X:\scratch\out.db.")
Check("pick mode export", g_pickMode, "export")
CheckTrue("pick default form", RegExMatch(g_pickDefault, "^clipboard-history-\d{8}\.db$") > 0)
Check("export calls", g_exportCalls, 1)
Check("export path only", g_exportPath, "X:\scratch\out.db")

g_importRes := {ok: true, imported: 3, skipped: 2, reason: ""}
g_pickReturn := "X:\scratch\in.db"
ok := SettingsUi._OnImport(srcGui, srcGui._status)
Check("import ok returns true", ok, true)
Check("import status", srcGui._status.Value, "Imported 3, skipped 2.")
Check("import calls", g_importCalls, 1)
Check("import path", g_importPath, "X:\scratch\in.db")

g_importRes := {ok: false, imported: 0, skipped: 0, reason: "File is not a compatible clipboard history export."}
ok := SettingsUi._OnImport(srcGui, srcGui._status)
Check("refusal returns false", ok, false)
Check("refusal status", srcGui._status.Value, "File is not a compatible clipboard history export.")

g_pickReturn := "X:\scratch\out.db"
g_exportRes := {ok: false, count: 0, reason: "No open history."}
ok := SettingsUi._OnExport(srcGui, srcGui._status)
Check("no open history returns false", ok, false)
Check("no open history status", srcGui._status.Value, "No open history.")

g_pickReturn := ""
beforeExportCalls := g_exportCalls
prevStatus := srcGui._status.Value
ok := SettingsUi._OnExport(srcGui, srcGui._status)
Check("cancel returns false", ok, false)
Check("cancel does not increase export calls", g_exportCalls - beforeExportCalls, 0)
Check("cancel leaves status unchanged", srcGui._status.Value, prevStatus)

SettingsUi.AttachTransfer(0, 0)
g_pickReturn := "X:\a.db"
ok := SettingsUi._OnExport(srcGui, srcGui._status)
Check("unattached export returns false", ok, false)
Check("unattached export status", srcGui._status.Value, "No open history.")
ok := SettingsUi._OnImport(srcGui, srcGui._status)
Check("unattached import returns false", ok, false)
Check("unattached import status", srcGui._status.Value, "No open history.")

SettingsUi.AttachTransfer(0, 0)
SettingsUi.AttachFilePicker(0)

SettingsUi.CloseOpen()

; ------------------------------------------------------------- cleanup
killFiles()

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

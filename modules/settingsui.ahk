#Requires AutoHotkey v2.0
; modules/settingsui.ahk
; The settings window for M-RT3 (SPEC 12.5, ROADMAP M-RT3).
;
; Builds ONE hidden-capable Gui per open, owned by the picker hwnd (`+Owner`), a
; fixed size centred on the picker's monitor. It never focuses, never steals a
; key, and never calls Show outside the product wiring. The picker must never
; be dismissed by clicking outside, so there is NO click-outside or focus-loss
; dismiss handling at all: the window closes only through its Save button, its
; Close button, or the Esc handler (and, defensively, when the owner window
; goes away, which can only close the owned window).
;
; One control per Settings.defaults key (17). Control type follows the default:
; string -> Edit, 0/1 -> Checkbox, lock_minutes -> ComboBox over
; Settings.lockChoices, the two percentages -> Edit restricted to 30-100 by
; validation. Every Edit row carries a label so the owner can tell the keys
; apart. vault_file is a plain editable path; no PIN or secret is ever shown,
; read or stored by this window. The window reads only the values Map it is
; handed.
;
; Save validates every control with the same semantics as Settings._Parse
; (type, lock_minutes closed choice, percentage 30-100). On any problem it
; refuses the write, shows the problem text inline in the window (a Text
; control, never a MsgBox) and keeps the window open. On a valid save it calls
; Settings.Save with the settings path, reads the file back with Settings.Load
; to confirm the round trip, and updates the caller's Map IN PLACE so live keys
; apply without restart; the callback then closes. Every exit path (Save+close,
; Close, Esc, owner close) invokes onClosed so the product can clear
; Picker.settingsOpen.
;
; No MsgBox anywhere in this file on purpose: a message box needs the GUI to be
; shown/active and would be a second window on top of the settings dialog.
;
; This is an included library module, not an entry script: no #SingleInstance
; and no #NoTrayIcon here.

; A_LineFile, not A_ScriptDir: the same module is included by tests that live in
; another folder, and the dependencies sit next to this file.
#Include %A_LineFile%\..\utils.ahk
#Include %A_LineFile%\..\settings.ahk

class SettingsUi {
    ; Fixed client size (SPEC 12.5.2). Percentages are not used here on purpose:
    ; the window size is fixed, independent of the picker's size settings.
    static _W := 560
    static _H := 640

    ; --- apply-time table from SPEC 12.5.5 -----------------------------------
    ; Shown as a hint line in the window so the owner knows what a save does NOW
    ; and what waits for the next launch. Declared inside the class: a static
    ; property assigned before the class exists does not survive parsing.
    static _LiveKeys := ["picker_width_pct", "picker_height_pct", "lock_minutes",
        "images_folder", "image_note_mb"]
    static _RestartKeys := ["hotkey", "start_with_windows"]

    ; 0/1 flags are the only keys rendered as checkboxes. Every other numeric key
    ; (big_text_kb, search_prefix_kb, image_note_mb, duplicate_guard_seconds,
    ; first_rows, row_lines, preview_lines, both percentages) is an Edit, so the
    ; owner types a number and _Validate decides the acceptable range. A
    ; checkbox for those would hide the current value or offer a meaningless on.
    static _FlagKeys := ["hide_from_capture", "start_with_windows"]
    static _PctKeys := ["picker_width_pct", "picker_height_pct"]
    static _openGui := 0
    static _IsFlag(key) {
        for k in SettingsUi._FlagKeys
            if (k = key)
                return true
        return false
    }

    static _IsPct(key) {
        for k in SettingsUi._PctKeys
            if (k = key)
                return true
        return false
    }

    ; ------------------------------------------------------------------ build
    static _Build(ownerHwnd, values, settingsPath, onClosed) {
        w := SettingsUi._W
        h := SettingsUi._H

        ; +Owner ties the window to the picker and -Resize keeps the fixed size
        ; (no -MinSize hack: the window simply cannot be resized). The owner
        ; option is only added when a picker hwnd exists, so a test build with
        ; owner 0 asks for no owner rather than for window 0.
        opts := "-MaximizeBox -Resize"
        if (ownerHwnd)
            opts := "+Owner" . ownerHwnd . " " . opts
        sg := Gui(opts, "Settings")
        sg.SetFont("s10", "Segoe UI")
        sg.BackColor := "2E2E2E"

        ; The hint line: the live / next-launch split. Static text, one line,
        ; updated if the key list ever changes.
        hintText := "Applies now: " . SettingsUi._LiveList()
        hintText .= "   |   next launch: " . SettingsUi._RestartList()
        hintText .= "   |   everything else at its next read."
        hint := sg.AddText("x12 y8 w" . (w - 24) . " cD8D8D8", hintText)
        hint.SetFont("s8", "Segoe UI")

        ; One control per default key, in default order, one row each. A numeric
        ; limit on the percentages is only a convenience for the user; the real
        ; check is _Validate below, so an Edit can still hold something wrong.
        ; 17 rows at 26 px starting at 34 end at 476, clear of the status line
        ; at h-84 and the buttons at h-46.
        ctrls := Map()
        y := 34
        rowH := 26
        labelW := 150
        ctlX := 18 + labelW + 6
        ctlW := w - ctlX - 18
        for key, def in Settings.defaults {
            cur := values.Has(key) ? values[key] : def
            label := key
            if (key = "vault_file")
                label := "vault_file (path, not a secret)"
            ctl := 0
            if (key = "lock_minutes") {
                choices := []
                for m in Settings.lockChoices
                    choices.Push(Settings.LockLabel(m))
                sg.AddText("x18 y" . y . " w" . labelW . " cD8D8D8", label)
                ctl := sg.AddDropDownList("x" . ctlX . " y" . y . " w" . ctlW, choices)
                ctl.Text := Settings.IsLockChoice(cur) ? Settings.LockLabel(cur) : choices[1]
            } else if SettingsUi._IsFlag(key) {
                ; The key IS the checkbox label, so a flag gets the whole row.
                ctl := sg.AddCheckBox("x18 y" . y . " w" . (w - 36), key)
                ctl.Value := cur ? 1 : 0
            } else {
                ; Every remaining key is text: numbers as an editable number, so
                ; a value outside the default is typeable; strings as plain text
                ; (vault_file included - a path, never a secret).
                sg.AddText("x18 y" . y . " w" . labelW . " cD8D8D8", label)
                ctl := sg.AddEdit("x" . ctlX . " y" . y . " w" . ctlW, "" . cur)
                ctl.SetFont("s9", "Segoe UI")
            }
            ctrls[key] := ctl
            y += rowH
        }

        ; The status line: problem text after a refused save, cleared on the
        ; next keystroke/save attempt. No MsgBox is ever used.
        status := sg.AddText("x18 y" . (h - 84) . " w" . (w - 36) . " cFF9A9A",
            "Changes save with Save. Closes with Close or Esc.")
        status.SetFont("s9", "Segoe UI")

        ; Handlers are closures with fixed arguments, so they are called with the
        ; same parameter list the tests use; the Gui's own event arguments are
        ; simply ignored (the outer name wins).
        btnSave := sg.AddButton("x" . (w - 140) . " y" . (h - 46) . " w110 h30", "Save")
        btnSave.OnEvent("Click",
            (gBtn, gInfo) => SettingsUi._OnSave(sg, values, settingsPath, onClosed, ctrls, status))

        btnClose := sg.AddButton("x" . (w - 100) . " y" . (h - 46) . " w84 h30", "Close")
        btnClose.OnEvent("Click",
            (gBtn, gInfo) => SettingsUi._OnClose(sg, values, onClosed, ctrls, status))

        ; Esc closes like Close. No other key handling: Esc in the picker is the
        ; picker's job and must not reach a closed settings window.
        sg.OnEvent("Escape",
            (gGui) => SettingsUi._OnEscape(sg, values, onClosed, ctrls, status))

        ; Owner close (the picker being destroyed) is the only other exit: the
        ; owned window goes with it and the callback still runs so the flag is
        ; not stuck.
        sg.OnEvent("Close",
            (gGui) => SettingsUi._OnClose(sg, values, onClosed, ctrls, status))

        sg._ctl := ctrls
        sg._status := status
        sg._hint := hint
        sg._hintText := hintText
        sg._values := values
        sg._settingsPath := settingsPath
        sg._onClosed := onClosed
        sg._ownerHwnd := ownerHwnd
        return sg
    }

    ; --- hint text -----------------------------------------------------------
    static _LiveList() {
        return "picker_width_pct, picker_height_pct (next open), lock_minutes (next ShowWindow), images_folder, image_note_mb (next capture)"
    }

    static _RestartList() {
        return "hotkey (registered once at startup), start_with_windows"
    }

    ; --- reading controls ----------------------------------------------------
    ; The current text of a control. A DropDownList keeps a label in Value and a
    ; control never shown keeps its Text; Text is tried first so a value that is
    ; not in the choice list can still be seen and refused.
    static _Raw(ctl) {
        if !IsObject(ctl)
            return ""
        try {
            t := ctl.Text
            if (!IsObject(t) && t != "")
                return "" . t
        } catch as e {
            t := ""
        }
        try {
            v := ctl.Value
            if !IsObject(v)
                return "" . v
        } catch as e {
            v := ""
        }
        return ""
    }

    ; Maps a ComboBox label back to a lock_minutes value, or -1 when the text is
    ; not one of the agreed choices (0 = "never" is a real choice, so no sentinel
    ; value of 0 is usable).
    static _ChoiceToMinutes(text) {
        for m in Settings.lockChoices
            if (Settings.LockLabel(m) = text)
                return m
        if RegExMatch("" . text, "^-?\d+$") && Settings.IsLockChoice(Integer(text))
            return Integer(text)
        return -1
    }

    ; --- validation ----------------------------------------------------------
    ; Returns {problems: [string]} where each problem names the key and the
    ; value. Empty means the values are acceptable and safe to write. Checkbox
    ; keys are always valid (their value can only be 0 or 1).
    static _Validate(ctrls) {
        problems := []
        for key, def in Settings.defaults {
            if !ctrls.Has(key)
                continue
            ctl := ctrls[key]
            if SettingsUi._IsFlag(key)
                continue
            raw := SettingsUi._Raw(ctl)
            if (key = "lock_minutes") {
                if !Settings.IsLockChoice(SettingsUi._ChoiceToMinutes(raw)) {
                    msg := "lock_minutes is not one of " . Settings.LockChoicesText()
                    problems.Push(msg . " (you picked [" . raw . "]).")
                }
                continue
            }
            if (Type(def) = "Integer" || Type(def) = "Float") {
                if !RegExMatch(raw, "^-?\d+$") {
                    problems.Push(key . " must be a whole number (got [" . raw . "]).")
                    continue
                }
                if SettingsUi._IsPct(key) {
                    n := Integer(raw)
                    if (n < 30 || n > 100)
                        problems.Push(key . " must be between 30 and 100 (got " . n . ").")
                }
            }
            ; string defaults: any text is accepted, including an empty vault path
        }
        return {problems: problems}
    }

    ; Writes the controls into the values Map IN PLACE (the same object the
    ; product passed in), so live keys take effect without restart.
    static _ApplyControls(values, ctrls) {
        for key, def in Settings.defaults {
            if !ctrls.Has(key)
                continue
            ctl := ctrls[key]
            if SettingsUi._IsFlag(key) {
                v := 0
                try {
                    v := ctl.Value ? 1 : 0
                } catch as e {
                    v := 0
                }
                values[key] := v
                continue
            }
            raw := SettingsUi._Raw(ctl)
            if (key = "lock_minutes") {
                min := SettingsUi._ChoiceToMinutes(raw)
                if Settings.IsLockChoice(min)
                    values[key] := min
                continue
            }
            if (Type(def) = "Integer" || Type(def) = "Float")
                values[key] := Integer(raw)
            else
                values[key] := raw
        }
    }

    ; --- handlers ------------------------------------------------------------
    static _CopyValues(values) {
        copy := Map()
        for k, v in values
        copy[k] := v
        return copy
    }

    ; Save: validate every control first. Any problem means NO write, no Map
    ; update, and the problem text is shown inline (a Text control), never a
    ; MsgBox. A valid save writes through Settings.Save with the settings path,
    ; re-reads the file with Settings.Load to prove the round trip, updates the
    ; handed-in Map in place and closes (which invokes onClosed).
    static _OnSave(ctrl, values, settingsPath, onClosed, ctrls, status) {
        res := SettingsUi._Validate(ctrls)
        if (res.problems.Length > 0) {
            status.Value := "Not saved: " . JoinLines(res.problems, " ")
            return false
        }
        pending := SettingsUi._CopyValues(values)
        SettingsUi._ApplyControls(pending, ctrls)
        try {
            Settings.Save(settingsPath, pending)
        } catch as e {
            status.Value := "Not saved: " . e.Message
            return false
        }
        ; Round trip: the file on disk must read back we just wrote.
        loaded := Settings.Load(settingsPath)
        if (loaded.problems.Length > 0) {
            status.Value := "Not saved: file does not read back cleanly (" . JoinLines(loaded.problems, " ") . ")."
            return false
        }
        ; Only now is it safe to change the live values the picker reads.
        for key, v in loaded.values
        values[key] := v
        status.Value := "Saved " . settingsPath . ". Settings applied."
        SettingsUi._RunClosed(onClosed)
        SettingsUi._Hide(ctrl)
        return true
    }

    static _OnClose(ctrl, values, onClosed, ctrls, status) {
        SettingsUi._RunClosed(onClosed)
        SettingsUi._Hide(ctrl)
        return 0
    }

    static _OnEscape(ctrl, values, onClosed, ctrls, status) {
        SettingsUi._RunClosed(onClosed)
        SettingsUi._Hide(ctrl)
        return 0
    }

    ; Every exit path calls this, so the product always clears Picker.settingsOpen
    ; and the click-outside dismissal cannot stay disabled.
    static _RunClosed(onClosed) {
        SettingsUi._openGui := 0
        if IsObject(onClosed) && HasMethod(onClosed, "Call")
            onClosed.Call()
    }

    ; Closes the live settings window immediately (picker lock/hide path calls
    ; this) and clears the open-window handle so the next Open is not refused.
    ; Returns true when a window was closed.
    static CloseOpen() {
        sg := SettingsUi._openGui
        if !IsObject(sg)
            return false
        SettingsUi._openGui := 0
        try {
            if DllCall("user32.dll\IsWindow", "Ptr", sg.Hwnd)
                sg.Destroy()
        } catch as e {
        }
        return true
    }

    ; True when a live settings window exists (the already-open refusal path).
    static IsOpen() {
        return IsObject(SettingsUi._openGui) && DllCall("user32.dll\IsWindow", "Ptr", SettingsUi._openGui.Hwnd)
    }

    ; Hides the window when the handler was given one; the tests call the same
    ; handlers with a plain 0, so this must never assume a Gui.
    static _Hide(ctrl) {
        if !IsObject(ctrl)
            return
        try {
            if (ctrl is Gui)
                ctrl.Hide()
        } catch as e {
        }
    }

    ; --- entry points ---------------------------------------------------------
    ; Builds the window hidden and returns the Gui; nothing is shown and no
    ; callback runs until the owner explicitly saves/closes. Tests use this.
    static Build(ownerHwnd, values, settingsPath, onClosed := 0) {
        return SettingsUi._Build(ownerHwnd, values, settingsPath, onClosed)
    }

    ; Product entry point: builds then shows on the picker's monitor. The GUI is
    ; created with +Owner so closing the picker closes it; the fixed size is
    ; applied on Show and the window is centred on the monitor holding the
    ; picker.
    static Open(ownerHwnd, values, settingsPath, onClosed := 0) {
        if (IsObject(SettingsUi._openGui) && DllCall("user32.dll\IsWindow", "Ptr", SettingsUi._openGui.Hwnd))
            return 0
        sg := SettingsUi.Build(ownerHwnd, values, settingsPath, onClosed)
        SettingsUi._openGui := sg
        sg.Show("w" . SettingsUi._W . " h" . SettingsUi._H . " NoActivate")
        gx := 0
        gy := 0
        gw := 0
        gh := 0
        sg.GetPos(&gx, &gy, &gw, &gh)
        mon := SettingsUi._MonitorForOwner(ownerHwnd)
        wx := 0
        wy := 0
        ww := 0
        wh := 0
        ; The return value of MonitorGetWorkArea differs between builds, so the
        ; outputs are checked instead: a zero-sized work area means "no answer".
        MonitorGetWorkArea(mon, &wx, &wy, &ww, &wh)
        if (ww <= 0 || wh <= 0)
            MonitorGetWorkArea(MonitorGetPrimary(), &wx, &wy, &ww, &wh)
        sg.Move(wx + (ww - gw) // 2, wy + (wh - gh) // 2)
        return sg
    }

    ; The monitor containing the picker's top-left corner, or the primary
    ; monitor when there is no picker (test builds) or the picker is gone.
    static _MonitorForOwner(ownerHwnd) {
        if !ownerHwnd
            return MonitorGetPrimary()
        px := 0
        py := 0
        try {
            WinGetPos(&px, &py, , , "ahk_id " . ownerHwnd)
        } catch as e {
            return MonitorGetPrimary()
        }
        count := MonitorGetCount()
        i := 1
        while (i <= count) {
            l := 0
            t := 0
            r := 0
            b := 0
            MonitorGet(i, &l, &t, &r, &b)
            if (r > l && b > t && px >= l && px < r && py >= t && py < b)
                return i
            i += 1
        }
        return MonitorGetPrimary()
    }
}

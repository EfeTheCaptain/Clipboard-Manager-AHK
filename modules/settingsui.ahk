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
; One control per Settings.defaults key (18). Control type follows the default:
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
    static _H := 780

    ; Apply timing is carried per key by Info(key) (SPEC 13.4) and shown in the
    ; row's hover info box; the old top hint line is gone (SPEC 13.1.3).

    ; 0/1 flags are the only keys rendered as checkboxes. Every other numeric key
    ; (big_text_kb, search_prefix_kb, image_note_mb, duplicate_guard_seconds,
    ; first_rows, row_gap, preview_lines, both percentages) is an Edit, so the
    ; owner types a number and _Validate decides the acceptable range. A
    ; checkbox for those would hide the current value or offer a meaningless on.
    static _FlagKeys := ["hide_from_capture", "start_with_windows"]
    static _PctKeys := ["picker_width_pct", "picker_height_pct"]
    static _FontKey := "preview_font_size"
    static _MinFont := 10
    static _MaxFont := 28
    static _openGui := 0
    static _hoverRegistered := 0
    static _tooltipShown := false
    static _hoverKey := ""
    static _hoverShows := 0
    static _hoverCb := 0
    ; The wrapped hover panel (a borderless always-on-top Gui), or 0 when none
    ; has been built yet. Created on the first hover, hidden on the way out.
    static _hoverBox := 0
    static _filePickFn := 0
    static _exportFn := 0
    static _importFn := 0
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

    ; Plain-English Title Case label for a key, verbatim SPEC 13.4.
    static Label(key) {
        switch key {
            case "hotkey": return "Hotkey"
            case "images_folder": return "Images Folder"
            case "text_folder": return "Text Folder"
            case "hide_from_capture": return "Hide From Capture"
            case "big_text_kb": return "Big Text Size"
            case "search_prefix_kb": return "Search Depth (KB)"
            case "image_note_mb": return "Image Note Size (MB)"
            case "duplicate_guard_seconds": return "Duplicate Guard"
            case "first_rows": return "Rows Shown First"
            case "row_gap": return "Row Gap"
            case "preview_lines": return "Preview Lines"
            case "ignore_apps": return "Ignore Apps"
            case "start_with_windows": return "Start With Windows"
            case "lock_minutes": return "Auto-Lock"
            case "vault_file": return "Vault File"
            case "picker_width_pct": return "Window Width"
            case "picker_height_pct": return "Window Height"
            case "preview_font_size": return "Preview Font Size"
        }
        return key
    }

    ; Hover info for a key: sentence + "Key: <key>." + apply timing (SPEC 13.4).
    static Info(key) {
        switch key {
            case "hotkey": return "Keyboard shortcut that opens the picker. Key: hotkey. Applies next launch (registered once at startup)."
            case "images_folder": return "Folder where copied images are saved as files. Key: images_folder. Applies at the next capture."
            case "text_folder": return "Folder where very large text items are saved as files. A relative name is next to the app. Key: text_folder. Applies at the next capture."
            case "hide_from_capture": return "Keep the picker window out of screenshots and screen recordings. Key: hide_from_capture. Applies at the next open."
            case "big_text_kb": return "Text items bigger than this many kilobytes are saved as files in the Text Folder instead of inside the database (0 keeps everything in the database). Key: big_text_kb. Applies at the next capture."
            case "search_prefix_kb": return "How many kilobytes of each item search looks through; text past this depth is not found by search. Key: search_prefix_kb. Applies at the next search."
            case "image_note_mb": return "Image copies bigger than this many megabytes are stored as a note instead of a full image. Key: image_note_mb. Applies at the next capture."
            case "duplicate_guard_seconds": return "Copies of exactly the same text repeated within this many seconds are ignored instead of being counted again (0 turns this off). Key: duplicate_guard_seconds. Applies at the next capture."
            case "first_rows": return "How many rows the list loads before it needs to page. Key: first_rows. Applies at the next list refresh."
            case "row_gap": return "Space between list rows in pixels (-30" . Chr(0x2013) . "40). 0 gives a row the 52 px base height; a positive value adds space above and below it, a negative value tightens the row. Key: row_gap. Applies at the next list refresh."
            case "preview_lines": return "How many lines the preview pane prepares for long items before it shows '... +N more lines'. Key: preview_lines. Applies to the next selected item."
            case "ignore_apps": return "Program names whose copies are never captured. Separate several names with commas (spaces, semicolons or | also work); .exe is optional. Key: ignore_apps. Applies at the next capture."
            case "start_with_windows": return "Run the tool automatically when you sign in. Key: start_with_windows. Applies at the next sign-in."
            case "lock_minutes": return "Lock the window after this idle time. Key: lock_minutes. Applies at the next open."
            case "vault_file": return "Path of the encrypted export file. A path, never a secret; the PIN is not stored here. Key: vault_file. Applies next launch."
            case "picker_width_pct": return "Picker width as a percent of the screen (30" . Chr(0x2013) . "100). Key: picker_width_pct. Applies at the next open."
            case "picker_height_pct": return "Picker height as a percent of the screen (30" . Chr(0x2013) . "100). Key: picker_height_pct. Applies at the next open."
            case "preview_font_size": return "Text size of both preview panes (monospace, 10" . Chr(0x2013) . "28). Key: preview_font_size. Applies at the next open."
            case "export": return "Save a copy of the whole clipboard history to a file. The file is not encrypted: it holds every item in plain form, including passwords. Applies immediately."
            case "import": return "Merge another clipboard history export file into this history. Existing items are kept; duplicates are skipped. Applies immediately."
        }
        return ""
    }

    ; Light text on dark background for every row control (checkboxes included).
    static _CtlOpts(key) {
        return "cD8D8D8 Background2E2E2E"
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
        sg.SetFont("s11", "Segoe UI")
        sg.BackColor := "2E2E2E"
        ; Remove the resize border the group still has: the window is fixed.
        try
            DllCall("user32.dll\SetWindowLong", "Ptr", sg.Hwnd, "Int", -16
                , "Ptr", DllCall("GetWindowLong", "Ptr", sg.Hwnd, "Int", -16
                    , "Ptr") & ~0x00000200)
        catch as e {
        }

        ; 18 rows at 36 px starting at 34 end at 682, clear of the status line
        ; at h-84 and the buttons at h-46.
        ctrls := Map()
        rowRects := Map()
        y := 34
        rowH := 36
        labelW := 150
        ctlX := 18 + labelW + 6
        ctlW := w - ctlX - 18
        for key, def in Settings.defaults {
            cur := values.Has(key) ? values[key] : def
            label := SettingsUi.Label(key)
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
                ctl := sg.AddCheckBox("x18 y" . y . " w" . (w - 36)
                    . " " . SettingsUi._CtlOpts(key), label)
                ctl.Value := cur ? 1 : 0
            } else {
                ; Every remaining key is text: numbers as an editable number, so
                ; a value outside the default is typeable; strings as plain text
                ; (vault_file included - a path, never a secret).
                sg.AddText("x18 y" . y . " w" . labelW . " " . SettingsUi._CtlOpts(key), label)
                ctl := sg.AddEdit("x" . ctlX . " y" . y . " w" . ctlW
                    . " " . SettingsUi._CtlOpts(key), "" . cur)
                ctl.SetFont("s11", "Segoe UI")
            }
            ctrls[key] := ctl
            rowRects[key] := [12, y, w - 24, rowH]
            y += rowH
        }

        ; The status line: problem text after a refused save, cleared on the
        ; next keystroke/save attempt. No MsgBox is ever used.
        status := sg.AddText("x18 y" . (h - 84) . " w" . (w - 36) . " cFF9A9A",
            "Changes save with Save. Closes with Close or Esc.")
        status.SetFont("s11", "Segoe UI")
        sg._status := status

        ; Handlers are closures with fixed arguments, so they are called with the
        ; same parameter list the tests use; the Gui's own event arguments are
        ; simply ignored (the outer name wins).
        btnSave := sg.AddButton("x" . (w - 240) . " y" . (h - 46) . " w110 h30 "
            . SettingsUi._CtlOpts("hotkey"), "Save")
        btnSave.OnEvent("Click",
            (gBtn, gInfo) => SettingsUi._OnSave(sg, values, settingsPath, onClosed, ctrls, status))

        btnClose := sg.AddButton("x" . (w - 110) . " y" . (h - 46) . " w80 h30 "
            . SettingsUi._CtlOpts("hotkey"), "Close")
        btnClose.OnEvent("Click",
            (gBtn, gInfo) => SettingsUi._OnClose(sg, values, onClosed, ctrls, status))
        sg._btnSave := btnSave
        sg._btnClose := btnClose
        btnExport := sg.AddButton("x18 y" . (h - 46) . " w110 h30 "
            . SettingsUi._CtlOpts("hotkey"), "Export" . Chr(0x2026))
        btnExport.OnEvent("Click",
            (gBtn, gInfo) => SettingsUi._OnExport(sg, status))
        btnImport := sg.AddButton("x138 y" . (h - 46) . " w110 h30 "
            . SettingsUi._CtlOpts("hotkey"), "Import" . Chr(0x2026))
        btnImport.OnEvent("Click",
            (gBtn, gInfo) => SettingsUi._OnImport(sg, status))
        sg._btnExport := btnExport
        sg._btnImport := btnImport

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
        sg._hint := 0
        sg._hintText := ""
        sg._values := values
        sg._settingsPath := settingsPath
        sg._onClosed := onClosed
        sg._ownerHwnd := ownerHwnd
        ; Row-band rects (label + control), captured before the controls are
        ; moved; _HoverTextFor hit-tests these.
        sg._controls := rowRects
        sg._controls["export"] := [SettingsUi._RectOf(btnExport, "x"), SettingsUi._RectOf(btnExport, "y"),
            SettingsUi._RectOf(btnExport, "w"), SettingsUi._RectOf(btnExport, "h")]
        sg._controls["import"] := [SettingsUi._RectOf(btnImport, "x"), SettingsUi._RectOf(btnImport, "y"),
            SettingsUi._RectOf(btnImport, "w"), SettingsUi._RectOf(btnImport, "h")]
        return sg
    }

    ; The stored rect of one control in window coordinates (x, y, w, h), or
    ; [0,0,0,0] when the window has not laid the control out yet.
    static _RectOf(ctl, part) {
        if !IsObject(ctl)
            return 0
        try {
            ctl.GetPos(&rx, &ry, &rw, &rh)
        } catch as e {
            return 0
        }
        if (part = "x")
            return rx
        if (part = "y")
            return ry
        if (part = "w")
            return rw
        if (part = "h")
            return rh
        return 0
    }

    static _HoverKeyFor(cx, cy) {
        if !IsObject(SettingsUi._openGui) || !IsObject(SettingsUi._openGui._controls)
            return ""
        gui := SettingsUi._openGui
        for key, r in gui._controls {
            if (cx >= r[1] && cx < r[1] + r[3] && cy >= r[2] && cy < r[2] + r[4])
                return key
        }
        return ""
    }

    ; Pure seam: the info text for a client-space point, or "" when the point is
    ; over no stored row control. Also used by the WM_MOUSEMOVE handler.
    static _HoverTextFor(cx, cy) {
        k := SettingsUi._HoverKeyFor(cx, cy)
        return (k = "") ? "" : SettingsUi.Info(k)
    }

    ; Width in pixels of the wrapped hover box; the text wraps inside it, so a
    ; long info sentence becomes a short block instead of one endless line.
    static _HoverW := 420
    ; Decision seam for the hover info box: build/place the wrapped panel only
    ; when the hovered key changed (or was cleared), so repeated moves inside one
    ; row keep the existing panel. Returns true when it was (re)shown.
    static _ShowHover(k, sx, sy) {
        if (k = "") {
            SettingsUi._ClearHoverTip()
            return false
        }
        if (k = SettingsUi._hoverKey && SettingsUi._tooltipShown)
            return false
        SettingsUi._hoverKey := k
        SettingsUi._ShowHoverBox(k, sx, sy)
        SettingsUi._hoverShows += 1
        SettingsUi._tooltipShown := true
        return true
    }
    ; Places the wrapped info panel beside the hovered row: right of the pointer
    ; when there is room, left of it when the right edge would leave the screen,
    ; clamped to the monitor work area. A plain Text control in a tool-window
    ; Gui is used because a ToolTip cannot wrap.
    static _ShowHoverBox(k, sx, sy) {
        box := SettingsUi._hoverBox
        if !IsObject(box) {
            box := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000000", "")
            box.BackColor := "2E2E2E"
            box.SetFont("s10", "Segoe UI")
            box.MarginX := 10
            box.MarginY := 8
            txt := box.AddText("w" . (SettingsUi._HoverW - 20) . " cD8D8D8", "")
            txt.SetFont("s10", "Segoe UI")
            box._txt := txt
            SettingsUi._hoverBox := box
        }
        box._txt.Value := SettingsUi.Info(k)
        ; Measure the wrapped text, then size the window and place it.
        txtW := SettingsUi._txtWrappedH(box._txt, SettingsUi._HoverW - 20)
        h := txtW + 16
        h := Min(h, 520)
        DllCall("user32.dll\GetCursorPos", "Ptr", (pt := Buffer(8, 0)))
        mx := NumGet(pt, 0, "Int")
        my := NumGet(pt, 4, "Int")
        mon := DllCall("user32.dll\MonitorFromPoint", "Int64", (my << 32) | (mx & 0xFFFFFFFF)
            , "UInt", 2, "Ptr")
        mi := Buffer(40, 0)
        NumPut("UInt", 40, mi, 0)
        left := 0, top := 0, right := 0, bottom := 0
        if DllCall("user32.dll\GetMonitorInfo", "Ptr", mon, "Ptr", mi) {
            left := NumGet(mi, 4, "Int"), top := NumGet(mi, 8, "Int")
            right := NumGet(mi, 12, "Int"), bottom := NumGet(mi, 16, "Int")
        }
        w := SettingsUi._HoverW
        bx := sx + 18
        if (right && bx + w > right - 4)
            bx := sx - w - 18
        if (right && bx < left + 4)
            bx := left + 4
        by := sy - 8
        if (bottom && by + h > bottom - 4)
            by := bottom - h - 4
        if (top && by < top + 4)
            by := top + 4
        if !DllCall("user32.dll\IsWindowVisible", "Ptr", box.Hwnd)
            box.Show("NoActivate x" . bx . " y" . by . " w" . w . " h" . h)
        else {
            box.Move(bx, by, w, h)
            box.Show("NoActivate")
        }
    }
    ; Height in pixels of the wrapped text at the given width, measured with a
    ; memory DC and the control's own font, plus one line of slack.
    static _txtWrappedH(txtCtl, innerW) {
        hwnd := txtCtl.Hwnd
        hdc := DllCall("user32.dll\GetDC", "Ptr", hwnd, "Ptr")
        hf := DllCall("user32.dll\SendMessageW", "Ptr", hwnd, "Int", 0x31, "Ptr", 0, "Ptr")
        old := hf ? DllCall("gdi32.dll\SelectObject", "Ptr", hdc, "Ptr", hf, "Ptr") : 0
        rc := Buffer(16, 0)
        NumPut("Int", 0, rc, 0)
        NumPut("Int", 0, rc, 4)
        NumPut("Int", innerW, rc, 8)
        NumPut("Int", 4000, rc, 12)
        hh := DllCall("user32.dll\DrawTextW", "Ptr", hdc, "Ptr", StrPtr(txtCtl.Value)
            , "Int", -1, "Ptr", rc.Ptr, "UInt", 0x0010 | 0x0400, "Int")
        if (old)
            DllCall("gdi32.dll\SelectObject", "Ptr", hdc, "Ptr", old, "Ptr")
        DllCall("user32.dll\ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
        return NumGet(rc, 12, "Int")
    }

    ; WM_MOUSEMOVE (process-global in AHK v2, so filter inside): only when the
    ; open settings window is visible and the message came from it or one of
    ; its child controls. The tooltip is (re)shown only when the hovered row key
    ; changes, so moving inside one row does not clear and redraw it.
    static _OnMouseMove(wParam, lParam, msg, hwnd) {
        gui := SettingsUi._openGui
        if !IsObject(gui) || !DllCall("user32.dll\IsWindowVisible", "Ptr", gui.Hwnd) {
            SettingsUi._ClearHoverTip()
            return
        }
        root := DllCall("user32.dll\GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
        if (root != gui.Hwnd) {
            SettingsUi._ClearHoverTip()
            return
        }
        pt := Buffer(8, 0)
        if !DllCall("user32.dll\GetCursorPos", "Ptr", pt.Ptr) {
            SettingsUi._ClearHoverTip()
            return
        }
        sx := NumGet(pt, 0, "Int")
        sy := NumGet(pt, 4, "Int")
        DllCall("user32.dll\ScreenToClient", "Ptr", gui.Hwnd, "Ptr", pt.Ptr)
        SettingsUi._ShowHover(SettingsUi._HoverKeyFor(NumGet(pt, 0, "Int"), NumGet(pt, 4, "Int")), sx, sy)
    }

    ; One tooltip at a time: clears the info box when the pointer leaves a row,
    ; the settings window, or moves to another window of this process.
    static _ClearHoverTip() {
        SettingsUi._hoverKey := ""
        if IsObject(SettingsUi._hoverBox)
            SettingsUi._hoverBox.Hide()
        SettingsUi._tooltipShown := false
    }

    static _UnregisterHover() {
        try if IsObject(SettingsUi._hoverCb)
            OnMessage(0x0200, SettingsUi._hoverCb, 0)
        try ToolTip()
        SettingsUi._hoverRegistered := 0
        SettingsUi._tooltipShown := false
        SettingsUi._hoverKey := ""
        try if IsObject(SettingsUi._hoverBox)
            SettingsUi._hoverBox.Destroy()
        SettingsUi._hoverBox := 0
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
                    msg := SettingsUi.Label(key) . " (" . key . "): must be one of "
                        . Settings.LockChoicesText()
                    problems.Push(msg . " (you picked [" . raw . "]).")
                }
                continue
            }
            if (Type(def) = "Integer" || Type(def) = "Float") {
                if !RegExMatch(raw, "^-?\d+$") {
                    problems.Push(SettingsUi.Label(key) . " (" . key
                        . "): must be a whole number (got [" . raw . "]).")
                    continue
                }
                if (SettingsUi._IsPct(key)) {
                    n := Integer(raw)
                    if (n < 30 || n > 100)
                        problems.Push(SettingsUi.Label(key) . " ("
                            . key . "): must be between 30 and 100 (got " . n . ").")
                } else if (key = SettingsUi._FontKey) {
                    n := Integer(raw)
                    if (n < SettingsUi._MinFont || n > SettingsUi._MaxFont)
                        problems.Push(SettingsUi.Label(key) . " ("
                            . key . "): must be between 10 and 28 (got " . n . ").")
                } else if (Settings.ranges.Has(key)) {
                    n := Integer(raw)
                    rng := Settings.ranges[key]
                    if (n < rng[1] || n > rng[2])
                        problems.Push(SettingsUi.Label(key) . " (" . key
                            . "): must be between " . rng[1] . " and " . rng[2]
                            . " (got " . n . ").")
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
    ; Export… / Import… (SPEC 14.4): the injected file picker returns the chosen
    ; path ("" = cancelled); the injected closure returns the transfer result
    ; object. Results and refusals land in the inline status line only.
    static _OnExport(sg, status) {
    if !IsObject(SettingsUi._filePickFn)
    return false
    path := SettingsUi._filePickFn.Call("export", "clipboard-history-" . FormatTime(A_Now, "yyyyMMdd") . ".db")
    if (Type(path) != "String" || path = "")
    return false
    if !IsObject(SettingsUi._exportFn) {
    status.Value := "No open history."
    return false
    }
    res := SettingsUi._exportFn.Call(path)
    if (IsObject(res) && res.HasProp("ok") && res.ok && res.HasProp("count")) {
    status.Value := "Exported " . res.count . " items to " . path . "."
    return true
    }
    reason := ""
    if (IsObject(res) && res.HasProp("reason") && res.reason != "")
    reason := res.reason
    if (reason != "")
    status.Value := reason
    else
    status.Value := "Export failed."
    return false
    }
    static _OnImport(sg, status) {
    if !IsObject(SettingsUi._filePickFn)
    return false
    path := SettingsUi._filePickFn.Call("import", "")
    if (Type(path) != "String" || path = "")
    return false
    if !IsObject(SettingsUi._importFn) {
    status.Value := "No open history."
    return false
    }
    res := SettingsUi._importFn.Call(path)
    if (IsObject(res) && res.HasProp("ok") && res.ok && res.HasProp("imported") && res.HasProp("skipped")) {
    status.Value := "Imported " . res.imported . ", skipped " . res.skipped . "."
    return true
    }
    reason := ""
    if (IsObject(res) && res.HasProp("reason") && res.reason != "")
    reason := res.reason
    if (reason != "")
    status.Value := reason
    else
    status.Value := "Import failed."
    return false
    }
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
        SettingsUi._UnregisterHover()
        SettingsUi._openGui := 0
        if IsObject(onClosed)
            onClosed()
    }

    ; Closes the live settings window immediately (picker lock/hide path calls
    ; this) and clears the open-window handle so the next Open is not refused.
    ; Returns true when a window was closed.
    static CloseOpen() {
        sg := SettingsUi._openGui
        if !IsObject(sg)
            return false
        SettingsUi._UnregisterHover()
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
        sg := SettingsUi._Build(ownerHwnd, values, settingsPath, onClosed)
        SettingsUi._openGui := sg
        if !IsObject(sg)
            return sg
        SettingsUi._UnregisterHover()
        SettingsUi._hoverCb := ObjBindMethod(SettingsUi, "_OnMouseMove")
        OnMessage(0x0200, SettingsUi._hoverCb)
        SettingsUi._hoverRegistered := 1
        return sg
    }

    ; Product entry point: builds then shows on the picker's monitor. The GUI is
    ; created with +Owner so closing the picker closes it; the fixed size is
    ; applied on Show and the window is centred on the monitor holding the
    ; picker.
    ; Injected seams (SPEC 14.4.5): the file dialog and the SQL work are never
    ; reachable from a headless test. The caller (clipboard.ahk) supplies both;
    ; settingsui only passes the chosen path to the transfer closures.
    static AttachFilePicker(fn) {
        SettingsUi._filePickFn := fn
    }
    static AttachTransfer(exportFn, importFn) {
        SettingsUi._exportFn := exportFn
        SettingsUi._importFn := importFn
    }
    static Open(ownerHwnd, values, settingsPath, onClosed := 0) {
        if (IsObject(SettingsUi._openGui) && DllCall("user32.dll\IsWindow", "Ptr", SettingsUi._openGui.Hwnd))
            return 0
        sg := SettingsUi._Build(ownerHwnd, values, settingsPath, onClosed)
        SettingsUi._openGui := sg
        if !IsObject(sg)
            return 0
        SettingsUi._UnregisterHover()
        SettingsUi._hoverCb := ObjBindMethod(SettingsUi, "_OnMouseMove")
        OnMessage(0x0200, SettingsUi._hoverCb)
        SettingsUi._hoverRegistered := 1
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

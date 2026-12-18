; modules/picker.ahk
; The history window: tabs with counts, a search box, one page of rows, a
; preview pane, and a time filter.
;
; Source of truth: docs/SPEC_v1.txt section 5 ("The window"), read literally
; where it is testable:
;   - tabs All, Text, Links, Code, Tables, Web, Images
;   - newest 100 rows, more when you scroll; pinned first
;   - every typed word must appear, in any order; case ignored; source app and
;     window title count as part of the item
;   - preview shows the first 30 lines, or the picture
;   - Up/Down move, Ctrl+Left / Ctrl+Right and Tab change tab, Enter picks,
;     Del deletes, Ctrl+P pins, Esc closes.
;
; What this file does NOT do (deliberately):
;   - It never reads or writes the clipboard. Picking an item calls a callback
;     the caller supplies; the default callback records the id and closes, so
;     a caller that has no clipboard authority cannot paste anything.
;   - It never creates or migrates a database on its own: the caller opens the
;     database first, so the window can be pointed at a disposable file in a
;     test and at history.db in the product.
;
; Measured output: Picker.Open() returns {openMs, rows, total}. The caller
; reports it; the window does not print timings on screen.

#Include %A_LineFile%\..\utils.ahk
#Include %A_LineFile%\..\cards.ahk
#Include %A_LineFile%\..\format.ahk
#Include %A_LineFile%\..\settings.ahk

class Picker {
    static gui := 0
    static lv := 0
    static tabCtl := 0
    static search := 0
    static timeCtl := 0
    static vagueCtl := 0
    static preview := 0
    static status := 0
    static tabs := ["All", "Text", "Links", "Code", "Tables", "Web", "Images"]
    static tabKinds := ["all", "text", "link", "code", "table", "web", "image"]
    static pageSize := 100
    static rows := []          ; id per ListView row, 1-based
    static kind := "all"
    static sinceUs := 0
    static vague := false
    static similar := false
    static similarCtl := 0
    static loaded := 0         ; rows currently in the control
    static total := 0          ; rows matching the current filter
    static searchTimer := 0
    static onPick := 0
    static onDelete := 0
    ; Deletes a card's stored payload when deleting the card. Set by the product,
    ; which knows whether a payload is a file or a sealed vault record; left 0, the
    ; window deletes a plaintext file when one exists.
    static deletePayload := 0
    static openMs := 0
    ; Auto-lock: how many minutes of no keyboard or mouse input an open window may
    ; sit before it hides itself and asks the caller to lock the vault. 0 = never.
    static lockMinutes := 0
    static onLock := 0
    ; The window that was in front when this one opened, so focus can go back
    ; there after a pick. 0 means "unknown", which is not the same as "none".
    static prevHwnd := 0

    ; Opens the window on an already-open database. $onPick receives the card id
    ; (or 0 when the window is empty). $onDelete receives the card id.
    ; $lockAfterMinutes enables auto-lock; $onLock is called once when the window
    ; hides itself for idleness, so the caller can drop the vault key.
    static Open(onPick := 0, onDelete := 0, lockAfterMinutes := 0, onLock := 0) {
        Picker.onPick := onPick
        Picker.onDelete := onDelete
        Picker.lockMinutes := lockAfterMinutes
        Picker.onLock := onLock
        ; Read before the window is shown: after Show the foreground is this
        ; window, and the one to give focus back to would be lost.
        Picker.prevHwnd := DllCall("user32.dll\GetForegroundWindow", "Ptr")
        t0 := QPC.Now()
        Picker._Build()
        Picker._Refresh(true)
        Picker.gui.Show("w980 h560")
        Picker._StartFocusWatch()
        ; Force layout and paint so the measured time really means "visible".
        Picker.gui.GetClientPos(&cx, &cy, &cw, &ch)
        DllCall("user32.dll\UpdateWindow", "Ptr", Picker.gui.Hwnd)
        Picker.openMs := (QPC.Now() - t0) / 1000
        Picker._ArmLockTimer()
        return {openMs: Picker.openMs, rows: Picker.loaded, total: Picker.total}
    }

    ; ------------------------------------------------------------- auto-lock
    ; A 2 second tick, not a timer set to the threshold: the threshold can be
    ; changed from settings while the window is open, and a fixed timer would have
    ; to be cancelled and restarted on every change.
    static _ArmLockTimer() {
        if (Picker.lockMinutes > 0)
            SetTimer(ObjBindMethod(Picker, "_CheckIdle"), 2000)
        else
            SetTimer(ObjBindMethod(Picker, "_CheckIdle"), 0)
    }

    static _CheckIdle() {
        if !Picker.gui || !Picker.lockMinutes
            return
        if !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd) {
            ; Hidden windows do not need locking, and a hidden window must not
            ; keep calling back to a caller that already locked.
            return
        }
        if (Picker._ShouldLockNow())
            Picker.LockNow()
    }

    ; Split out so a test can ask the question without waiting minutes: the real
    ; system idle time cannot be forced, and a test that sleeps five minutes is
    ; not a test.
    static _ShouldLockNow(nowTick := 0) {
        return IdleTracker.ShouldLock(Picker.lockMinutes, 0, nowTick)
    }

    ; Performs the lock, separate from the timer so it can be driven directly.
    ; It hides the window before calling back: the caller drops the key in that
    ; callback, and the window must not be on screen showing plaintext rows while
    ; the key is gone. A window that is already hidden does nothing and does not
    ; call back again, so a caller that has already locked is not told twice.
    static LockNow() {
        if !Picker.gui
            return false
        if !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd)
            return false
        ; Stop watching before hiding: a dismissal of this kind must not then be
        ; mistaken for a click outside, and the watcher would only see a window it
        ; has already put away.
        Picker._StopFocusWatch()
        Picker.gui.Hide()
        if Picker.onLock
            Picker.onLock.Call()
        return true
    }

    static Close() {
        SetTimer(ObjBindMethod(Picker, "_CheckIdle"), 0)
        if Picker.gui {
            Picker.gui.Destroy()
            Picker.gui := 0
            Picker.lv := 0
        }
    }

    ; ------------------------------------------------------------------ build
    static _Build() {
        if Picker.gui
            return
        ; No title bar and no window buttons: the window is put away by clicking
        ; outside it or by pressing Escape, so a caption close button would only be
        ; a second way to do what clicking outside already does. The title is kept
        ; for tools that find the window by name; it is simply not drawn.
        ; +E0x08000000 (WS_EX_TOOLWINDOW) keeps a transient picker out of Alt+Tab.
        g := Gui("+Resize +MinSize720x420 -Caption +E0x08000000", "Clipboard History")
        g.BackColor := "323232"
        g.SetFont("s10 cD8D8D8", "Segoe UI")
        g.MarginX := 10
        g.MarginY := 8

        Picker.search := g.Add("Edit", "x10 y8 w400 h28 Background323232 cD8D8D8", "")
        Picker.search.OnEvent("Change", ObjBindMethod(Picker, "_OnSearchChanged"))

        Picker.timeCtl := g.Add("ComboBox", "x420 y8 w140 Background323232 cD8D8D8", ["Any time", "Today", "Last 7 days", "Last 30 days"])
        Picker.timeCtl.Value := 1
        Picker.timeCtl.OnEvent("Change", ObjBindMethod(Picker, "_OnFilterChanged"))

        ; Off = exact keyword search (every word must match); on = any-word search
        ; (any word suffices, best matches first). Session-only state, default off.
        Picker.vagueCtl := g.Add("Checkbox", "x570 y11 w150 h24 cD8D8D8", "Any-word search")
        Picker.vagueCtl.OnEvent("Click", ObjBindMethod(Picker, "_OnVagueChanged"))

        Picker.similarCtl := g.Add("Checkbox", "x730 y11 w240 h24 cD8D8D8", "Typo/suffix-tolerant search")
        Picker.similarCtl.OnEvent("Click", ObjBindMethod(Picker, "_OnSimilarChanged"))

        ; The list and the preview belong to the window, not to a tab page.
        ; They are created BEFORE the tab control so that no later control is
        ; reparented into a page: the tabs act as a selector strip, and the same
        ; list stays visible whichever tab is selected. This is also what keeps
        ; memory flat, because switching tabs never builds a second control.
        Picker.lv := g.Add("ListView", "x10 y80 w620 h420 -Multi Background323232 cD8D8D8", ["Kind", "Item", "Details", "Age"])
        Picker.lv.ModifyCol(1, 92)
        Picker.lv.ModifyCol(2, 330)
        Picker.lv.ModifyCol(3, 180)
        Picker.lv.ModifyCol(4, 90)
        Picker.lv.OnEvent("ItemFocus", ObjBindMethod(Picker, "_OnFocus"))
        Picker.lv.OnEvent("DoubleClick", ObjBindMethod(Picker, "_OnPick"))

        ; An Edit control in AHK v2 is always multiline; there is no
        ; "Multiline" option, and passing one is an "Invalid option" error.
        ; +Wrap is what makes a long line readable: the control breaks it at the
        ; visible width and re-breaks it when the window is resized, and vscroll
        ; reaches the lines that fall below. Wrapping is the control's own layout,
        ; so the text handed to the control is never rewritten - hard line breaks
        ; survive, and the stored and pasted bytes are untouched.
        Picker.preview := g.Add("Edit", "x640 y80 w310 h420 ReadOnly +Wrap vscroll Background323232 cD8D8D8", "")

        ; Height is the header strip only. A taller tab control would paint a
        ; page rectangle over the list.
        Picker.tabCtl := g.Add("Tab3", "x10 y46 w960 h26", Picker.tabs)
        Picker.tabCtl.OnEvent("Change", ObjBindMethod(Picker, "_OnTabChanged"))

        Picker.status := g.Add("StatusBar", "", "")
        Picker.status.SetText("")

        g.OnEvent("Close", ObjBindMethod(Picker, "_OnClose"))
        g.OnEvent("Escape", ObjBindMethod(Picker, "_OnClose"))
        g.OnEvent("Size", ObjBindMethod(Picker, "_OnSize"))

        ; Wheel and page keys are taken at the window level: the ListView only
        ; holds one page, so reaching the end of it means "load more", not
        ; "scroll the control".
        OnMessage(0x020A, ObjBindMethod(Picker, "_OnWheel"))   ; WM_MOUSEWHEEL
        OnMessage(0x0100, ObjBindMethod(Picker, "_OnKeyDown")) ; WM_KEYDOWN

        Picker.gui := g
    }

    ; ---------------------------------------------------------------- filters
    ; Switching tabs programmatically needs two messages: TCM_SETCURSEL moves the
    ; strip, and a TCN_SELCHANGE notification makes the dialog manager repaint.
    ; Sending only the first leaves the strip on the new tab while the window
    ; still behaves as if the old one were selected, which is a trap the probe
    ; in this project hit.
    ;
    ; The state change and the refresh are done HERE, not by waiting for the
    ; Change event: the event is delivered by the control, and relying on it made
    ; the window apply the previous tab's filter (one switch behind) and, when
    ; both paths ran, query the same page twice.
    static SelectTab(idx) {
        idx := Max(1, Min(idx, Picker.tabs.Length))
        h := Picker.tabCtl.Hwnd
        Picker.switching := true
        try {
            SendMessage(0x130C, idx - 1, 0, , "ahk_id " h)     ; TCM_SETCURSEL
            nm := Buffer(24, 0)
            NumPut("Ptr", h, nm, 0)                            ; NMHDR.hwndFrom
            NumPut("UPtr", 0, nm, 8)                           ; NMHDR.idFrom
            NumPut("Int", -551, nm, 16)                        ; TCN_SELCHANGE
            SendMessage(0x004E, h, nm.Ptr, , "ahk_id " Picker.gui.Hwnd)  ; WM_NOTIFY
        } finally {
            Picker.switching := false
        }
        Picker.kind := Picker.tabKinds[idx]
        Picker._Refresh(true)
        return idx
    }

    ; Only a tab change that did not come from SelectTab (that is, a real click
    ; or a keystroke on the control itself) needs to apply the filter here.
    static _OnTabChanged(*) {
        if (Picker.switching)
            return
        Picker.kind := Picker.tabKinds[Picker._CurrentTabIndex()]
        Picker._Refresh(true)
    }

    static _CurrentTabIndex() {
        ; TCM_GETCURSEL (0x130B) on the SysTabControl32 gives the live selection.
        sel := SendMessage(0x130B, 0, 0, , "ahk_id " Picker.tabCtl.Hwnd)
        if (sel < 0)
            sel := 0
        return Min(sel + 1, Picker.tabs.Length)
    }

    static _OnFilterChanged(*) {
        v := Picker.timeCtl.Value
        now := SQLiteTest._WallClockUs()
        day := 86400 * 1000000
        if (v = 2) {
            ; "Today" means since local midnight. Local midnight is the epoch
            ; instant whose local date is today, so it is computed by moving back
            ; the local clock time of now.
            Picker.sinceUs := Picker._LocalMidnightUs()
        } else if (v = 3) {
            Picker.sinceUs := now - 7 * day
        } else if (v = 4) {
            Picker.sinceUs := now - 30 * day
        } else {
            Picker.sinceUs := 0
        }
        Picker._Refresh(true)
    }

    static _LocalMidnightUs() {
        st := Buffer(16, 0)
        DllCall("kernel32.dll\GetLocalTime", "Ptr", st)
        consumed := NumGet(st, 8, "UShort") * 3600 + NumGet(st, 10, "UShort") * 60 + NumGet(st, 12, "UShort")
        return SQLiteTest._WallClockUs() - consumed * 1000000
    }

    ; Any-word search is session-only state; the checkbox value is 1 when
    ; checked and 0 when unchecked, so compare explicitly.
    static _OnVagueChanged(*) {
        Picker.vague := (Picker.vagueCtl.Value = 1)
        if (Picker.vague) {
            Picker.similar := false
            if (Picker.similarCtl)
                Picker.similarCtl.Value := 0
        }
        Picker._Refresh(true)
    }

    static _OnSimilarChanged(*) {
        Picker.similar := (Picker.similarCtl.Value = 1)
        if (Picker.similar) {
            Picker.vague := false
            if (Picker.vagueCtl)
                Picker.vagueCtl.Value := 0
        }
        Picker._Refresh(true)
    }

    static _OnSearchChanged(*) {
        ; Re-run the query shortly after typing stops, not on every keystroke.
        SetTimer(ObjBindMethod(Picker, "_ApplySearch"), -180)
    }

    static _ApplySearch() {
        Picker._Refresh(true)
    }

    ; ---------------------------------------------------------------- queries
    ; A refresh must never overlap another. The list is emptied row by row
    ; through the control, and a second refresh entered during that window used
    ; to append the same page again, which produced duplicated ids across pages.
    ; A refresh that arrives while one is running is coalesced into a single
    ; follow-up run rather than dropped, so the newest filter always wins.
    static refreshing := false
    static refreshPending := 0
    static switching := false

    ; $reset true reloads the first page; false appends the next page.
    static _Refresh(reset) {
        if (Picker.refreshing) {
            Picker.refreshPending := reset ? 1 : Picker.refreshPending
            return
        }
        Picker.refreshing := true
        try {
            Picker._RefreshInner(reset)
        } finally {
            Picker.refreshing := false
        }
        if (Picker.refreshPending) {
            pending := Picker.refreshPending
            Picker.refreshPending := 0
            Picker._Refresh(pending = 1)
        }
    }

    static _RefreshInner(reset) {
        needle := Picker.search.Value
        if (reset) {
            ; similar = typo/suffix-tolerant trigram ranking, NOT meaning/semantic search.
            ; Tab counts unchanged (Cards.Counts).
            Picker.total := Picker.similar
                ? Cards.SearchCountSimilar(needle, Picker.kind, Picker.sinceUs)
                : Picker.vague
                    ? Cards.SearchCountVague(needle, Picker.kind, Picker.sinceUs)
                    : Cards.SearchCount(needle, Picker.kind, Picker.sinceUs)
            Picker.lv.Delete()
            Picker.rows := []
            Picker.loaded := 0
        }
        if (Picker.loaded >= Picker.total) {
            Picker._UpdateChrome()
            return
        }
        page := Picker.similar
            ? Cards.PageSimilar(needle, Picker.kind, Picker.loaded, Picker.pageSize, Picker.sinceUs)
            : Picker.vague
                ? Cards.PageVague(needle, Picker.kind, Picker.loaded, Picker.pageSize, Picker.sinceUs)
                : Cards.Page(needle, Picker.kind, Picker.loaded, Picker.pageSize, Picker.sinceUs)
        now := SQLiteTest._WallClockUs()
        for _, row in page {
            Picker.lv.Add("", Fmt.KindLabel(row), Fmt.Title(row, now), Fmt.Detail(row), Fmt.Ago(row["timestamp"], now))
            Picker.rows.Push(row["id"])
        }
        Picker.loaded += page.Length
        if (reset && Picker.loaded > 0)
            Picker.lv.Modify(1, "Select Focus")
        Picker._UpdateChrome()
    }

    static _UpdateChrome() {
        counts := Cards.Counts()
        Picker._SetTabTitles(counts)
        filtered := (Trim(Picker.search.Value) != "")
            || (Picker.kind != "all")
            || (Picker.sinceUs > 0)
        Picker.status.SetText(Picker.StatusText(Picker.loaded, Picker.total, filtered))
    }

    ; The one line under the list. A pure function so the wording can be checked
    ; without a window: "No items match" is only true when something is filtering.
    ; A fresh empty history has nothing to match, and saying "match" would send
    ; the owner looking for a filter they never set.
    static StatusText(shown, total, filtered) {
        if (total = 0)
            return filtered ? "No items match" : "No history yet"
        if (shown >= total)
            return Format("{} items", total)
        return Format("{} of {} shown", shown, total)
    }

    ; Tab titles carry their counts, which the spec asks for. The Tab3 control
    ; does not expose its titles through AHK, so TCM_SETITEMW is used directly.
    ; TCITEMW on x64: mask(0) dwState(4) dwStateMask(8) pad(12) pszText(16)
    ;                 cchTextMax(24) iImage(28) pad lParam(32..39)
    static _SetTabTitles(counts) {
        if !Picker.tabCtl
            return
        h := Picker.tabCtl.Hwnd
        Loop Picker.tabs.Length {
            idx := A_Index - 1
            k := Picker.tabKinds[A_Index]
            n := (k = "all") ? counts.total : (counts.byKind.Has(k) ? counts.byKind[k] : 0)
            text := Picker.tabs[A_Index] . " (" . n . ")"
            item := Buffer(48, 0)
            NumPut("UInt", 0x0001, item, 0)          ; TCIF_TEXT
            NumPut("Ptr", StrPtr(text), item, 16)
            NumPut("Int", StrLen(text), item, 24)
            SendMessage(0x133D, idx, item.Ptr, , "ahk_id " h)   ; TCM_SETITEMW
        }
    }

    ; --------------------------------------------------------------- previews
    static _SelectedRow() {
        n := Picker.lv.GetNext(0, "F")
        if !n
            n := Picker.lv.GetNext()
        return n
    }

    static _OnFocus(*) {
        n := Picker._SelectedRow()
        if !n {
            Picker.preview.Value := ""
            return
        }
        if (n > Picker.rows.Length)
            return
        id := Picker.rows[n]
        full := Cards.Full(id)
        if !IsObject(full) {
            Picker.preview.Value := "(item vanished)"
            return
        }
        Picker.preview.Value := Fmt.Preview(full, full["text_content"], 30)
    }

    ; -------------------------------------------------------------- interaction
    ; Order matters here and used to be wrong for a paste: the window has to be
    ; hidden and focus given back BEFORE the caller acts, or a keystroke sent by
    ; the caller lands on this window instead of the target. So the focus result
    ; is handed to the callback rather than computed after it.
    static _OnPick(*) {
        n := Picker._SelectedRow()
        id := (n && n <= Picker.rows.Length) ? Picker.rows[n] : 0
        ; The focus watcher must stop before this window disappears, or the act of
        ; handing focus to the paste target would read as a click outside and run a
        ; second dismissal behind the callback.
        Picker._StopFocusWatch()
        Picker.gui.Hide()
        focus := Picker._RestoreFocus()
        if Picker.onPick {
            Picker.onPick.Call(id, focus)
        }
    }

    ; Every way of putting the window away ends up here: Escape, the close event,
    ; the idle lock, and clicking outside. Hiding is the whole operation - this
    ; process keeps running and the clipboard listener stays registered, so a copy
    ; made after this is still captured. The focus watcher is stopped first so a
    ; dismissal can never re-enter itself.
    ; restoreFocus is true when this application initiated the dismissal and the
    ; user's next keystroke belongs to the window that had focus before; it is false
    ; for click-outside, where the user has just chosen a new window and taking the
    ; focus back would undo that choice.
    static _Dismiss(restoreFocus := true) {
        Picker._StopFocusWatch()
        Picker.gui.Hide()
        if restoreFocus
            Picker._RestoreFocus()
    }

    ; A borderless window has no caption to click, so it is put away the way a menu
    ; is: when something else takes the foreground. Checked on a timer rather than
    ; by a hook, because a hook would see every keystroke in every application.
    static _StartFocusWatch() {
        SetTimer(ObjBindMethod(Picker, "_CheckFocusLost"), 200)
    }

    static _StopFocusWatch() {
        SetTimer(ObjBindMethod(Picker, "_CheckFocusLost"), 0)
    }

    static _CheckFocusLost() {
        if !Picker.gui
            return
        ; A hidden window has nothing to dismiss, and acting anyway could hand
        ; focus to a stale window long after the pick.
        if !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd) {
            Picker._StopFocusWatch()
            return
        }
        fg := DllCall("user32.dll\GetForegroundWindow", "Ptr")
        if (fg = 0)
            return
        own := Picker.gui.Hwnd
        if (fg = own)
            return
        ; A control of this window reports a different handle from the window
        ; itself, so ask which top-level window the focused control belongs to
        ; before treating it as "somewhere else". This is what keeps typing in the
        ; search box and clicking the list or the checkboxes from closing the window.
        ft := DllCall("user32.dll\GetAncestor", "Ptr", fg, "UInt", 2, "Ptr")
        if (ft = own || ft = 0)
            return
        ; This process may raise a modal box of its own (a refusal or a warning).
        ; Its class is #32770 and its owner is this window, so it is not a click
        ; outside and must not dismiss anything.
        if (Picker._ClassOf(fg) = "#32770" && DllCall("user32.dll\GetWindow", "Ptr", fg, "UInt", 4, "Ptr") = own)
            return
        Picker._Dismiss(false)
    }

    ; Reads a window's class name. The buffer is passed as .Ptr, not as the Buffer
    ; object: a Buffer handed to a "Str" parameter throws at runtime, and this runs
    ; on a timer while the window is open, so it must not be able to throw. The name
    ; is used only to recognise this process's own modal boxes, which are not a
    ; click outside.
    static _ClassOf(hwnd) {
        if !hwnd
            return ""
        buf := Buffer(512, 0)
        if !DllCall("user32.dll\GetClassNameW", "Ptr", hwnd, "Ptr", buf.Ptr, "Int", 256)
            return
        return StrGet(buf, "UTF-16")
    }

    static _OnClose(*) {
        Picker._Dismiss()
    }

    static _DeleteSelected() {
        n := Picker._SelectedRow()
        if !n || n > Picker.rows.Length
            return
        id := Picker.rows[n]
        res := Cards.Delete(id)
        ; The card is gone; its payload goes after it (Addendum Decision C). The
        ; window cannot know how a payload is stored -- a plaintext PNG is a file,
        ; a vault picture is a sealed record with no file to name -- so the caller
        ; may supply the deletion. Without one, only a real file is removed.
        if (IsObject(res) && res.payload != "") {
            if Picker.deletePayload
                Picker.deletePayload.Call(res.payload)
            else if FileExist(res.payload)
                FileDelete(res.payload)
        }
        if Picker.onDelete
            Picker.onDelete.Call(id)
        Picker._Refresh(true)
    }

    static _TogglePinSelected() {
        n := Picker._SelectedRow()
        if !n || n > Picker.rows.Length
            return
        Cards.TogglePin(Picker.rows[n])
        Picker._Refresh(true)
    }

    static _OnWheel(wParam, lParam, msg, hwnd) {
        if !Picker.gui || !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd)
            return
        ; delta is the high word of wParam; negative means wheel down.
        delta := (wParam >> 16) & 0xFFFF
        if (delta >= 0x8000)
            delta -= 0x10000
        if (delta < 0) {
            n := Picker.lv.GetNext()
            if (n = 0 || n = Picker.loaded)
                Picker._Refresh(false)
        }
    }

    static _OnKeyDown(wParam, lParam, msg, hwnd) {
        if !Picker.gui || !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd)
            return
        inSearch := Picker._FocusIsSearch()
        switch wParam {
            case 0x28:   ; VK_DOWN
                Picker._MoveSelection(1)      ; allowed while typing: pick from results
            case 0x26:   ; VK_UP
                Picker._MoveSelection(-1)
            case 0x22:   ; VK_NEXT (PageDown)
                if !inSearch
                    Picker._MoveSelection(15)
            case 0x21:   ; VK_PRIOR (PageUp)
                if !inSearch
                    Picker._MoveSelection(-15)
            case 0x24:   ; VK_HOME
                if !inSearch
                    Picker._SelectRow(1)
            case 0x23:   ; VK_END
                if !inSearch
                    Picker._SelectRow(Picker.loaded)
            case 0x25:   ; VK_LEFT with Ctrl
                if GetKeyState("Ctrl", "P")
                    Picker._StepTab(-1)
            case 0x27:   ; VK_RIGHT with Ctrl
                if GetKeyState("Ctrl", "P")
                    Picker._StepTab(1)
            case 0x09:   ; VK_TAB
                Picker._StepTab(GetKeyState("Shift", "P") ? -1 : 1)
            case 0x0D:   ; VK_RETURN
                ; Enter picks even while the caret is in the search box: that is
                ; the normal flow (type, then Enter). The box is single-line, so
                ; Enter has no editing meaning there.
                Picker._OnPick()
            case 0x2E:   ; VK_DELETE
                if !inSearch
                    Picker._DeleteSelected()
            case 0x50:   ; VK_P
                if GetKeyState("Ctrl", "P")
                    Picker._TogglePinSelected()
            case 0x1B:   ; VK_ESCAPE
                Picker._Dismiss()
        }
        ; Swallow the keys this window owns while the focus is in the search box,
        ; so Enter cannot also activate a dialog default and Tab cannot move the
        ; caret out of the box behind the user's back.
        if inSearch && (wParam = 0x0D || wParam = 0x09 || wParam = 0x28 || wParam = 0x26)
            return 1
    }

    static _FocusIsSearch() {
        return DllCall("GetFocus", "Ptr") = Picker.search.Hwnd
    }

    ; ------------------------------------------------------- giving focus back
    ; The window is opened by a hotkey, so the application the owner was typing
    ; in loses focus. Hiding the window does not give it back: the foreground
    ; ends up on nothing, and a paste sent afterwards has no target. This puts
    ; focus back on whatever was in front before the window appeared.
    ;
    ; The candidate is the window that was foreground when the automation saw it
    ; (Picker.prevHwnd, captured before Show). Two guards are checked first, and
    ; both are real:
    ;   - the window we took focus from may have closed meanwhile, so it must
    ;     still exist;
    ;   - this process must not be giving focus to itself or to one of its own
    ;     windows, which would be a no-op that looks like success.
    ; A failure here is not fatal and is not hidden: the return value says what
    ; happened, so a caller that sends a paste can refuse instead of typing into
    ; whatever happens to be focused.
    static _RestoreFocus(timeoutMs := 120) {
        target := Picker.CanRestoreFocus(Picker.prevHwnd, Picker.gui ? Picker.gui.Hwnd : 0)
        if !target.ok
            return target
        DllCall("user32.dll\SetForegroundWindow", "Ptr", target.hwnd)
        deadline := QPC.Now() + timeoutMs * 1000
        while QPC.Now() < deadline {
            if DllCall("user32.dll\GetForegroundWindow", "Ptr") = target.hwnd
                return {ok: true, hwnd: target.hwnd, reason: ""}
            Sleep(1)
        }
        return {ok: false, hwnd: target.hwnd, reason: "focus_not_taken"}
    }

    ; The decision, split out so it can be tested without a real foreground
    ; window: is this candidate one we may give focus back to?
    static CanRestoreFocus(candidate, selfHwnd) {
        if !candidate
            return {ok: false, hwnd: 0, reason: "no_previous_window"}
        if (candidate = selfHwnd)
            return {ok: false, hwnd: 0, reason: "previous_is_self"}
        if !DllCall("user32.dll\IsWindow", "Ptr", candidate)
            return {ok: false, hwnd: 0, reason: "previous_window_gone"}
        pid := 0
        DllCall("user32.dll\GetWindowThreadProcessId", "Ptr", candidate, "UInt*", &pid)
        if (pid = DllCall("kernel32.dll\GetCurrentProcessId", "UInt"))
            return {ok: false, hwnd: 0, reason: "previous_is_self"}
        return {ok: true, hwnd: candidate, reason: ""}
    }

    static _MoveSelection(delta) {
        n := Picker._SelectedRow()
        if !n
            n := 1
        target := n + delta
        ; Scrolling past the end of what is loaded loads the next page.
        if (target > Picker.loaded) {
            Picker._Refresh(false)
            if (target > Picker.loaded)
                target := Picker.loaded
        }
        Picker._SelectRow(target)
    }

    static _SelectRow(n) {
        if (Picker.loaded = 0)
            return
        n := Max(1, Min(n, Picker.loaded))
        Picker.lv.Modify(n, "Select Focus")
        Picker.lv.Modify(n, "Vis")
        Picker._OnFocus()
    }

    static _StepTab(step) {
        cur := Picker._CurrentTabIndex()
        next := cur + step
        if (next < 1)
            next := Picker.tabs.Length
        if (next > Picker.tabs.Length)
            next := 1
        Picker.SelectTab(next)
        ; Put the caret back where the user was typing, if they were.
        Picker.lv.Focus()
    }

    ; ------------------------------------------------------------------ layout
    static _OnSize(g, minMax, w, h) {
        if (minMax = -1)
            return
        Picker.gui.GetClientPos(, , &cw, &ch)
        bodyTop := 80
        bodyH := ch - bodyTop - 30
        if (bodyH < 120)
            bodyH := 120
        listW := Round((cw - 40) * 0.65)
        prevW := cw - 40 - listW - 10
        Picker.tabCtl.Move(10, 46, cw - 20, 26)
        Picker.lv.Move(10, bodyTop, listW, bodyH)
        Picker.preview.Move(10 + listW + 10, bodyTop, prevW, bodyH)
    }
}


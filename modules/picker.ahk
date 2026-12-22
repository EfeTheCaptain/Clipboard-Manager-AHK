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
#Include %A_LineFile%\..\thumbs.ahk

class Picker {
    static gui := 0
    static lv := 0
    static theme := 0
    static imageLoader := 0
    static picCtl := 0
    static picFrame := 0
    static thumbIL := 0
    static tabLabels := []
    static tabIdx := 1
    static thumbCache := 0
    static previewCache := 0
    static cachedPreviewId := 0
    static thumbSlot := 2
    static slotOwner := 0
    static search := 0
    static searchHint := 0
    static clearBtn := 0
    static timeCtl := 0
    static vagueCtl := 0
    static preview := 0
    static previewProse := 0
    static previewMono := 0
    static previewIsMono := false
    static themeRefusals := []
    static previewFontSize := 14
    ; Rows of preview text kept from the item's own text (ConfigurePreviewLines).
    static previewLines := 30
    ; Extra pixels between thumbnail rows, added to the image list cell height
    ; and to each letterboxed bitmap (ConfigureRowGap).
    static rowGap := 0
    ; SetWindowDisplayAffinity: keep the window out of screen capture when true.
    static hideFromCapture := false
    static widthPct := 85
    static heightPct := 80
    static settingsOpen := false
    static settingsOpener := 0
    static settingsCloser := 0
    static gearBtn := 0
    static status := 0
    static tabs := ["All", "Text", "Links", "Code", "Tables", "Web", "Images"]
    static tabKinds := ["all", "text", "link", "code", "table", "web", "image"]
    static pageSize := 100
    static rows := []          ; id per ListView row, 1-based
    static kind := "all"
    static sinceUs := 0
    static vague := false
    static similar := true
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
        ; Every session starts with an empty box, whatever happened to the last
        ; one (hide-then-reopen through the hotkey never rebuilds the window,
        ; so clearing on the way out is not enough on its own).
        Picker._ResetSearchState()
        Picker._Refresh(true)
        ; Percentage size from the cursor monitor's work area (§12.2): applied
        ; on every open so a reopen never keeps a previous window size.
        wa := Picker._CursorWorkArea()
        if (IsObject(wa)) {
            sz := Picker._SizeForWork(wa.w, wa.h, Picker.widthPct, Picker.heightPct)
            Picker.gui.Show("w" sz.w " h" sz.h)
        } else {
            sw := DllCall("user32\GetSystemMetrics", "Int", 0)
            sh := DllCall("user32\GetSystemMetrics", "Int", 1)
            sz := Picker._SizeForWork(sw, sh, Picker.widthPct, Picker.heightPct)
            Picker.gui.Show("w" sz.w " h" sz.h)
        }
        ; Hide-from-capture must be applied before the first paint of a visible
        ; window; ignored (returns 0) where the OS does not support it.
        try Picker._ApplyCaptureAffinity(Picker.gui.Hwnd)
        ; The tab strip cannot be laid out before Show(): a window that was never
        ; shown reports a 0x0 client area, so the strip would keep its build-time
        ; geometry on the first paint.
        Picker._LayoutTabs()
        Picker._PlaceOnCursorMonitor()
        Picker._StartFocusWatch()
        ; Re-evaluate and force the hint after its parent is first shown.
        Picker._UpdateSearchHint()
        DllCall("user32.dll\ShowWindow", "Ptr", Picker.searchHint.Hwnd, "Int", Picker.searchHint.Visible ? 1 : 0)
        DllCall("user32.dll\UpdateWindow", "Ptr", Picker.searchHint.Hwnd)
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
    ; One stored bound _CheckIdle timer object, same identity rule as
    ; _SearchTimer(): SetTimer matches timers by object identity and every
    ; ObjBindMethod call creates a new object, so a fresh-instance cancel
    ; never stopped the armed tick (probed 2026-12-20). The dead cancel let
    ; the 2 s tick survive Close and re-arm another one on every Open.
    static _idleCheckFn := 0
    static _IdleTimer() {
        if (!Picker._idleCheckFn)
            Picker._idleCheckFn := ObjBindMethod(Picker, "_CheckIdle")
        return Picker._idleCheckFn
    }

    static _ArmLockTimer() {
        if (Picker.lockMinutes > 0)
            SetTimer(Picker._IdleTimer(), 2000)
        else
            SetTimer(Picker._IdleTimer(), 0)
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
        Picker._CloseSettingsWindow()
        if !Picker.gui
            return false
        if !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd)
            return false
        ; Hide() stops the watcher, cancels a pending search debounce and resets
        ; the search state before hiding; a lock dismissal must not then be
        ; mistaken for a click outside by the watcher.
        Picker.Hide()
        if Picker.onLock
            Picker.onLock.Call()
        return true
    }

    ; The product attaches a loader so image rows can show a thumbnail and a
    ; preview; tests leave it 0 and get the placeholder icon plus fallback text.
    static AttachImageLoader(fn) {
        Picker.imageLoader := fn
    }

    static Close() {
        SetTimer(Picker._IdleTimer(), 0)
        Picker._CloseSettingsWindow()
        ; A close can land while the search debounce is still pending (type,
        ; then close within the 180 ms window). Cancel it and the focus watch
        ; here so nothing fires against controls Destroy() is about to remove.
        SetTimer(Picker._SearchTimer(), 0)
        Picker._StopFocusWatch()
        ; Leave no query behind even if the controls are about to be destroyed:
        ; a rebuilt window must not inherit a stale box, hint, or X state.
        if Picker.gui
            Picker._ResetSearchState()
        if Picker.gui {
            if (Picker.thumbIL) {
                DllCall("comctl32\ImageList_Destroy", "Ptr", Picker.thumbIL)
                Picker.thumbIL := 0
            }
            if (Picker.thumbCache)
                Picker.thumbCache.Clear()
            if (Picker.previewCache)
                Picker.previewCache.Clear()
            Picker.thumbCache := 0
            Picker.previewCache := 0
            Picker.slotOwner := 0
            Picker.tabLabels := []
            Picker.picCtl := 0
            Picker.picFrame := 0
            Picker.preview := 0
            Picker.previewProse := 0
            Picker.previewMono := 0
            Picker.gearBtn := 0
            Picker.previewIsMono := false
            
            Picker.cachedPreviewId := 0
            Picker.thumbSlot := 2
            Picker.tabIdx := 1
            Picker.gui.Destroy()
            Picker.gui := 0
            Picker.lv := 0
        }
    }

    ; Builds the shared thumbnail ImageList: a cell of 52 x (52 + rowGap) so a
    ; row gap needs no extra control, slot 1 filled with the theme-colored
    ; placeholder, then the slot bookkeeping reset. Separate from _Build because
    ; a row-gap change has to rebuild the list without rebuilding the window.
    static _CreateThumbList() {
        cy := 52 + Picker.rowGap
        Picker.thumbIL := DllCall("comctl32\ImageList_Create", "Int", 52, "Int", cy, "UInt", 0x20, "Int", 65, "Int", 65, "Ptr")
        hdcScr := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
        hdcMem := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdcScr, "Ptr")
        phBmp := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", hdcScr, "Int", 52, "Int", cy, "Ptr")
        oldBmp := DllCall("gdi32\SelectObject", "Ptr", hdcMem, "Ptr", phBmp, "Ptr")
        br := DllCall("gdi32\CreateSolidBrush", "UInt", 0x323232, "Ptr")
        rc := Buffer(16, 0)
        NumPut("Int", 0, rc, 0)
        NumPut("Int", 0, rc, 4)
        NumPut("Int", 52, rc, 8)
        NumPut("Int", cy, rc, 12)
        DllCall("user32\FillRect", "Ptr", hdcMem, "Ptr", rc.Ptr, "Ptr", br)
        DllCall("gdi32\SelectObject", "Ptr", hdcMem, "Ptr", oldBmp, "Ptr")
        DllCall("gdi32\DeleteObject", "Ptr", br)
        DllCall("gdi32\DeleteDC", "Ptr", hdcMem)
        DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", hdcScr)
        DllCall("comctl32\ImageList_Add", "Ptr", Picker.thumbIL, "Ptr", phBmp, "Ptr", 0)
        DllCall("gdi32\DeleteObject", "Ptr", phBmp)
        Picker.slotOwner := Map()
        if (Picker.thumbCache)
            Picker.thumbCache.Clear()
        Picker.thumbSlot := 2
    }

    ; Swaps in a new image list for the live control (row-gap change) and
    ; re-renders, so every thumbnail is letterboxed at the new cell height.
    static _RebuildThumbList() {
        if (!Picker.gui || !IsObject(Picker.lv))
            return
        if Picker.thumbIL {
            DllCall("comctl32\ImageList_Destroy", "Ptr", Picker.thumbIL)
            Picker.thumbIL := 0
        }
        Picker._CreateThumbList()
        Picker.lv.SetImageList(Picker.thumbIL, 1)
        if DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd)
            Picker._Refresh(true)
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
        Picker.theme := Map(
            "window", "2E2E2E",
            "control", "323232",
            "text", "D8D8D8",
            "accent", "465A7E"
        )
        g := Gui("-Caption +E0x08000000", "Clipboard History")
        g.BackColor := "2E2E2E"
        g.SetFont("s13 cD8D8D8", "Segoe UI")
        g.MarginX := 10
        g.MarginY := 8
        ; Fixed-size window (§12.2): remove the resize frame explicitly so no
        ; drag-resize is possible and the size test's style check always holds.
        wsStyle := DllCall("user32\GetWindowLongPtrW", "Ptr", g.Hwnd, "Int", -16, "Ptr")
        DllCall("user32\SetWindowLongPtrW", "Ptr", g.Hwnd, "Int", -16, "Ptr", wsStyle & ~0x00040000)
        DllCall("user32\SetWindowPos", "Ptr", g.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0027)

        Picker.search := g.Add("Edit", "x10 y8 w430 h30 Background323232 cD8D8D8", "")
        Picker.search.OnEvent("Change", ObjBindMethod(Picker, "_OnSearchChanged"))
        ; Darker "Search…" hint over the empty box. Separate Static, so it can
        ; never enter the query; WS_EX_TRANSPARENT (0x80) keeps clicks on the
        ; Edit underneath. Visible only while the box is empty AND unfocused.
        Picker.searchHint := g.Add("Text", "x16 y13 w200 h22 Background323232 c808080", "Search…")
        Picker.searchHint.Visible := false
        exStyle := DllCall("user32\GetWindowLongPtr", "Ptr", Picker.searchHint.Hwnd, "Int", -20, "Ptr")
        DllCall("user32\SetWindowLongPtr", "Ptr", Picker.searchHint.Hwnd, "Int", -20, "Ptr", exStyle | 0x80, "Ptr")
        Picker.search.OnEvent("Focus", ObjBindMethod(Picker, "_OnSearchFocus"))
        Picker.search.OnEvent("LoseFocus", ObjBindMethod(Picker, "_OnSearchLoseFocus"))
        ; X clear button, inside the Edit's right-edge padding (Edit ends at x440,
        ; timeCtl starts at x450), and after the hint so it paints on top.
        Picker.clearBtn := g.Add("Button", "x416 y11 w18 h20 Background323232 cD8D8D8", "X")
        Picker.clearBtn.OnEvent("Click", ObjBindMethod(Picker, "_OnClearClick"))
        Picker.clearBtn.Visible := false

        Picker.timeCtl := g.Add("ComboBox", "x450 y8 w140 Background323232 cD8D8D8", ["Any time", "Today", "Last 7 days", "Last 30 days"])
        Picker.timeCtl.Value := 1
        Picker.timeCtl.OnEvent("Change", ObjBindMethod(Picker, "_OnFilterChanged"))

        ; Unchecked = typo/suffix-tolerant search (the default); checked = any-word
        ; search (any word suffices, best matches first). Session-only state.
        Picker.vagueCtl := g.Add("Checkbox", "x600 y12 w160 h26 cD8D8D8", "Any-word search")
        Picker.gearBtn := g.Add("Button", "x766 y12 w34 h26 Background323232 cD8D8D8", Chr(0x2699))
        Picker.gearBtn.OnEvent("Click", ObjBindMethod(Picker, "_OnGearClick"))
        Picker.vagueCtl.OnEvent("Click", ObjBindMethod(Picker, "_OnVagueChanged"))

        ; The list and the preview belong to the window, not to a tab page.
        ; They are created BEFORE the tab control so that no later control is
        ; reparented into a page: the tabs act as a selector strip, and the same
        ; list stays visible whichever tab is selected. This is also what keeps
        ; memory flat, because switching tabs never builds a second control.
        ; Image thumbnails: one ImageList shared by every row, cell 52 wide by
        ; 52 + rowGap tall. Slot 1 is a theme-colored placeholder; slots 2..65
        ; hold up to 64 thumbnails, and slotOwner tracks which card owns a slot
        ; so a replaced slot forgets it. _CreateThumbList also resets that state.
        Picker._CreateThumbList()
        Picker.lv := g.Add("ListView", "x10 y80 w660 h420 -Multi -Hdr Background323232 cD8D8D8", ["Item", "Age"])
        Picker.lv.SetImageList(Picker.thumbIL, 1)
        ; Column budget reserves visible vertical scrollbar (SM_CXVSCROLL)
        ; and ListView borders (2 x SM_CXEDGE) so horizontal bar never
        ; needed; _OnSize refits same formula on resize.
        edge := 2 * DllCall("user32\GetSystemMetrics", "Int", 45)
        vsb := DllCall("user32\GetSystemMetrics", "Int", 2)
        col1W := 660 - 90 - vsb - edge
        col2W := 90
        if (col1W < 120) {
            col1W := 120
            col2W := 660 - vsb - edge - col1W
            if (col2W < 40)
                col2W := 40
        }
        Picker.lv.ModifyCol(1, col1W)
        Picker.lv.ModifyCol(2, col2W)
        Picker.lv.OnEvent("ItemFocus", ObjBindMethod(Picker, "_OnFocus"))
        Picker.lv.OnEvent("Click", ObjBindMethod(Picker, "_OnFocus"))
        Picker.lv.OnEvent("DoubleClick", ObjBindMethod(Picker, "_OnPick"))
        Picker.thumbCache := ThumbCache()
        Picker.previewCache := ThumbPreviewCache()

        ; An Edit control in AHK v2 is always multiline; there is no
        ; "Multiline" option, and passing one is an "Invalid option" error.
        ; The preview is a monospace, non-wrapping pane: diagrams and code keep
        ; their columns only when every glyph has the same advance and long lines
        ; scroll instead of re-breaking. -Wrap turns word wrapping off (which also
        ; sets ES_AUTOHSCROLL) and +HScroll adds the horizontal scrollbar; the
        ; control never rewrites the text, so stored and pasted bytes are untouched.
        Picker.previewProse := g.Add("Edit", "x680 y80 w370 h420 ReadOnly +Wrap Background323232 cD8D8D8", "")
        Picker.previewProse.SetFont("s" Picker.previewFontSize " cD8D8D8", "Consolas")
        Picker.preview := Picker.previewProse
        Picker.previewMono := g.Add("Edit", "x680 y80 w370 h420 ReadOnly -Wrap Background323232 cD8D8D8", "")
        Picker.previewMono.SetFont("s" Picker.previewFontSize " cD8D8D8", "Consolas")
        Picker.previewMono.Visible := false
        ; Scrollbars stay visible and themed dark (SPEC 14.1.2): refused
        ; call leaves control light and recorded, never thrown.
        Picker._ApplyDarkTheme(Picker.lv.Hwnd)
        Picker._ApplyDarkTheme(Picker.previewProse.Hwnd)
        Picker._ApplyDarkTheme(Picker.previewMono.Hwnd)
        ; The image preview is a Picture control created lazily on the first
        ; image selection (in _OnFocus); it shares this pane with the Edit above.

        ; Tab strip: a row of clickable Text labels instead of Tab3, so the
        ; strip follows the dark theme without owner-draw. The selected label
        ; gets the accent background; counts ride in the label text.
        Picker.tabLabels := []
        lx := 10
        Loop Picker.tabs.Length {
            bg := (A_Index = 1) ? "465A7E" : "2E2E2E"
            lbl := g.Add("Text", "x" lx " y46 w128 h30 Center +0x200 +0x4000 Background" bg " cD8D8D8", Picker.tabs[A_Index])
            lbl.OnEvent("Click", ObjBindMethod(Picker, "_OnLabelTabClick", A_Index))
            Picker.tabLabels.Push(lbl)
            lx += 130
        }
        Picker.tabIdx := 1

        Picker.status := g.Add("Text", "x10 y596 w1040 h26 cD8D8D8 Background2E2E2E", "")

        g.OnEvent("Close", ObjBindMethod(Picker, "_OnClose"))
        g.OnEvent("Escape", ObjBindMethod(Picker, "_OnClose"))
        g.OnEvent("Size", ObjBindMethod(Picker, "_OnSize"))

        ; Wheel and page keys are taken at the window level: the wheel scrolls
        ; the list through _WheelList and asks for more rows only when the
        ; bottom of the loaded rows is reached.
        OnMessage(0x020A, ObjBindMethod(Picker, "_OnWheel"))   ; WM_MOUSEWHEEL
        OnMessage(0x0100, ObjBindMethod(Picker, "_OnKeyDown")) ; WM_KEYDOWN

        Picker.gui := g
        Picker._UpdateSearchHint()
        Picker._UpdateClearBtn()
    }

    ; ---------------------------------------------------------------- filters
    ; SelectTab drives everything itself: a label click and the keyboard path
    ; both end here, and the state change and the refresh happen in one place,
    ; so there is no control event to race or arrive one switch late.
    static SelectTab(idx) {
        idx := Max(1, Min(idx, Picker.tabs.Length))
        Picker.tabIdx := idx
        Picker.kind := Picker.tabKinds[idx]
        Picker._RestyleTabs()
        Picker._Refresh(true)
        return idx
    }

    ; A label click is the only tab change SelectTab does not originate itself.
    static _OnLabelTabClick(idx, *) {
        Picker.SelectTab(idx)
    }

    static _CurrentTabIndex() {
        return Picker.tabIdx
    }

    ; Dark scrollbars on Windows 11 (SPEC 14.1.2): documented system theming,
    ; no new dependency, no owner-draw. refused leaves control light
    ; and appended Picker.themeRefusals, never thrown.
    static _ApplyDarkTheme(hwnd) {
        if !hwnd
            return false
        ok := true
        try {
            hr := DllCall("uxtheme\SetWindowTheme", "Ptr", hwnd, "WStr", "DarkMode_Explorer", "Ptr", 0, "Int")
            if (hr != 0) {
                Picker.themeRefusals.Push("SetWindowTheme:" . hr)
                ok := false
            }
        } catch Any as e {
            Picker.themeRefusals.Push("SetWindowTheme threw")
            ok := false
        }
        try {
            v := Buffer(4, 0)
            NumPut("Int", 1, v, 0)
            hr2 := DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 20, "Ptr", v.Ptr, "UInt", 4, "Int")
            if (hr2 != 0) {
                Picker.themeRefusals.Push("DwmSetWindowAttribute:" . hr2)
                ok := false
            }
        } catch Any as e {
            Picker.themeRefusals.Push("DwmSetWindowAttribute threw")
            ok := false
        }
        return ok
    }
 
     static ConfigurePreviewFont(size) {
         if !IsNumber(size)
             size := 14
         size := Integer(size)
         if (size = 0)
             size := 14
         if (size < 10)
             size := 10
         if (size > 28)
             size := 28
         Picker.previewFontSize := size
         ; SPEC 14.2: apply at once to both preview Edits when they exist.
         if IsObject(Picker.previewProse) {
             Picker.previewProse.SetFont("s" Picker.previewFontSize " cD8D8D8", "Consolas")
             if IsObject(Picker.previewMono)
                 Picker.previewMono.SetFont("s" Picker.previewFontSize " cD8D8D8", "Consolas")
         }
     }
 
    ; Rows per page (List view pageSize); re-renders the list when visible.
    static ConfigurePageSize(n) {
        n := Integer(n)
        if (n < 1)
            n := 1
        if (n > 2000)
            n := 2000
        changed := (Picker.pageSize != n)
        Picker.pageSize := n
        if (changed && IsObject(Picker.gui) && DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))
            Picker._Refresh(true)
    }

    ; Preview rows kept from the item's own text.
    static ConfigurePreviewLines(n) {
        n := Integer(n)
        if (n < 5)
            n := 5
        if (n > 500)
            n := 500
        Picker.previewLines := n
    }

    ; Extra pixels between rows; rebuilds the image list at the new cell height.
    static ConfigureRowGap(px) {
        px := Integer(px)
        if (px < 0)
            px := 0
        if (px > 40)
            px := 40
        Picker.rowGap := px
        if IsObject(Picker.gui) && IsObject(Picker.lv)
            Picker._RebuildThumbList()
    }

    ; WDA_EXCLUDEFROMCAPTURE (0x11) when true, WDA_NONE (0) otherwise.
    static ConfigureHideFromCapture(flag) {
        Picker.hideFromCapture := flag ? true : false
    }

    static _ApplyCaptureAffinity(hwnd) {
        return DllCall("user32\SetWindowDisplayAffinity", "Ptr", hwnd, "UInt", Picker.hideFromCapture ? 0x11 : 0)
    }

    ; Whole-row wheel (SPEC 14.1.4, recorded variant B): list's own
    ; WM_VSCROLL (0x0115) with SB_LINEDOWN (1) / SB_LINEUP (0), three times
    ; per notch, moves top index exactly +3 / -3. Pixel LVM_SCROLL was
    ; source half-glyph rows (mangled text) and gone.
    static _WheelList(notches) {
         if !IsObject(Picker.lv)
             return
         hwnd := Picker.lv.Hwnd
         if (notches < 0) {
             steps := -notches
             Loop steps {
                 top := DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x1027, "Ptr", 0, "Ptr", 0, "Int")
                 perPage := DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x1028, "Ptr", 0, "Ptr", 0, "Int")
                 if (perPage <= 0)
                     perPage := 1
                 if (top + perPage >= Picker.loaded && Picker.total > Picker.loaded) {
                     Picker._Refresh(false)
                 } else {
                     Loop 3
                         DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x0115, "Ptr", 1, "Ptr", 0)
                 }
             }
         } else if (notches > 0) {
             top0 := DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x1027, "Ptr", 0, "Ptr", 0, "Int")
             if (top0 != 0) {
                 steps := notches
                 Loop steps {
                     top := DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x1027, "Ptr", 0, "Ptr", 0, "Int")
                     if (top = 0)
                         break
                     Loop 3
                         DllCall("user32\SendMessageW", "Ptr", hwnd, "UInt", 0x0115, "Ptr", 0, "Ptr", 0)
                 }
             }
         }
     }

    static AttachSettingsOpener(fn) {
        Picker.settingsOpener := fn
    }

    ; Registers the closer the picker lock/hide path calls to drop any open
    ; settings window before the picker hides.
    static AttachSettingsCloser(fn) {
        Picker.settingsCloser := fn
    }

    ; Clears the open flag and closes any settings window the product owns, so
    ; a hide/lock never leaves a settings window alive (or the gear dead because
    ; the open-window handle was never released).
    static _CloseSettingsWindow() {
        Picker.settingsOpen := false
        if Picker.settingsCloser {
            try {
                Picker.settingsCloser.Call()
            } catch as e {
            }
        }
    }

    static _OnGearClick(*) {
        if !Picker.settingsOpener
            return
        Picker.settingsOpen := true
        try {
            Picker.settingsOpener.Call()
        } catch as e {
            Picker.settingsOpen := false
        }
    }

    ; Work-area rectangle {x,y,w,h} of the monitor under the cursor, or 0.
    static _CursorWorkArea() {
        pt := Buffer(8, 0)
        if !DllCall("user32\GetCursorPos", "Ptr", pt)
            return 0
        packed := NumGet(pt, 0, "UInt") | (NumGet(pt, 4, "Int") << 32)
        hmon := DllCall("user32\MonitorFromPoint", "Int64", packed, "UInt", 2, "Ptr")
        if !hmon
            return 0
        ; MONITORINFOEXW: cbSize(0) rcMonitor(4..19) rcWork(20..35) dwFlags(36)
        mi := Buffer(104, 0)
        NumPut("UInt", 104, mi, 0)
        if !DllCall("user32\GetMonitorInfoW", "Ptr", hmon, "Ptr", mi)
            return 0
        wl := NumGet(mi, 20, "Int"), wt := NumGet(mi, 24, "Int")
        wr := NumGet(mi, 28, "Int"), wb := NumGet(mi, 32, "Int")
        return {x: wl, y: wt, w: wr - wl, h: wb - wt}
    }

    ; Percentage bounds 30-100 (§12.2 rule 3); non-numeric input falls back.
    static _PctValue(v, def) {
        if !IsNumber(v)
            return def
        n := Round(v)
        return Max(30, Min(100, n))
    }

    static ConfigureSize(wpct := 85, hpct := 80) {
        Picker.widthPct := Picker._PctValue(wpct, 85)
        Picker.heightPct := Picker._PctValue(hpct, 80)
    }

    ; Pure percentage sizing (§12.2 rule 4): w/h are percentages of the work
    ; area, clamped to [760,ww] x [440,wh] (whole work area when smaller than
    ; the minimum); x/y are the centred offsets within the work area.
    static _SizeForWork(ww, wh, wpct, hpct) {
        wp := Picker._PctValue(wpct, 85)
        hp := Picker._PctValue(hpct, 80)
        w := Round(ww * wp / 100)
        h := Round(wh * hp / 100)
        if (ww < 760)
            w := ww
        else
            w := Max(760, Min(w, ww))
        if (wh < 440)
            h := wh
        else
            h := Max(440, Min(h, wh))
        return {w: w, h: h, x: (ww - w) // 2, y: (wh - h) // 2}
    }

    ; Places the window on the monitor that holds the mouse pointer, centred in
    ; that monitor's usable area (taskbar excluded). Monitors may sit at negative
    ; coordinates and may be smaller than the window, so the clamp keeps the whole
    ; window reachable. Called on every open, not only the first.
    static _PlaceOnCursorMonitor() {
        if !Picker.gui
            return
        wa := Picker._CursorWorkArea()
        if !IsObject(wa)
            return
        wl := wa.x, wt := wa.y, ww := wa.w, wh := wa.h
        wr := wl + ww, wb := wt + wh
        Picker.gui.GetPos(, , &gw, &gh)
        x := wl + Integer((ww - gw) / 2)
        y := wt + Integer((wh - gh) / 2)
        ; Pin the top-left first, then pull the bottom-right back in only if the
        ; window actually fits the work area. Clamping both sides unconditionally
        ; pushes the top edge off-screen on a monitor smaller than the window.
        if (x < wl)
            x := wl
        if (y < wt)
            y := wt
        if (gw <= ww && x + gw > wr)
            x := wr - gw
        if (gh <= wh && y + gh > wb)
            y := wb - gh
        ; Gui coordinates are in the script's DPI space and Move() takes the same
        ; space the Gui was built in, so no manual scaling is applied here.
        Picker.gui.Move(x, y)
    }

    static _RestyleTabs() {
        if !Picker.tabLabels.Length
            return
        Loop Picker.tabLabels.Length {
            bg := (A_Index = Picker.tabIdx) ? Picker.theme["accent"] : Picker.theme["window"]
            Picker.tabLabels[A_Index].Opt("Background" bg)
        }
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
        ; The typo/suffix-tolerant ranking is always the default, so turning the
        ; any-word option off returns to it.
        Picker.similar := !Picker.vague
        Picker._Refresh(true)
    }

    static _OnSearchChanged(*) {
        ; Keep the empty-box hint in sync at once, not only after the timer.
        Picker._UpdateSearchHint()
        Picker._UpdateClearBtn()
        ; Re-run the query shortly after typing stops, not on every keystroke.
        SetTimer(Picker._SearchTimer(), -180)
    }

    ; The single bound _ApplySearch timer object. SetTimer identifies a timer by
    ; object identity, and every ObjBindMethod call creates a new object, so
    ; arming with one fresh binding and cancelling with another never matches
    ; (probed 2026-12-20: stray _ApplySearch fires survived every dismissal).
    ; One stored instance makes the debounce real; every arm/cancel site must
    ; go through _SearchTimer().
    static _applySearchFn := 0
    static _SearchTimer() {
        if (!Picker._applySearchFn)
            Picker._applySearchFn := ObjBindMethod(Picker, "_ApplySearch")
        return Picker._applySearchFn
    }

    static _ApplySearch() {
        Picker._Refresh(true)
    }

    ; Show X only while there is a query. Keeps the button in sync without a
    ; dependency on the focus state.
    static _UpdateClearBtn() {
        if (!Picker.clearBtn)
            return
        Picker.clearBtn.Visible := (Picker.search.Value != "")
    }

    ; Click on X: clear the query, drop the debounce and refresh now. Never
    ; deletes a row and never moves the selection beyond what a refresh does.
    static _OnClearClick(*) {
        Picker.search.Value := ""
        SetTimer(Picker._SearchTimer(), 0)
        Picker._UpdateSearchHint()
        Picker._UpdateClearBtn()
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
    ; Test seam (M-SR1 / ROADMAP 24): counts every entry into _Refresh, so a
    ; headless lane can assert no stray debounce fired after a dismissal.
    static refreshCount := 0
    static switching := false

    ; $reset true reloads the first page; false appends the next page.
    static _Refresh(reset) {
        ; Count every entry, including guard-returns: a stray _ApplySearch that
        ; fires after a dismissal must stay visible even once the gui is gone.
        Picker.refreshCount++
        ; A pending debounce can fire after the window is gone (close while a
        ; search is still being typed): touching the controls then throws.
        if !Picker.gui
            return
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
            if (reset)
                Picker._OnFocus()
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
            iconOpt := ""
            if (row.Has("kind") && row["kind"] = "image") {
                iconOpt := ""
                if Picker.imageLoader {
                    slot := 1
                    try {
                        c := Picker.thumbCache.Get(row["id"])
                        if (c)
                            slot := c.slot
                        else if (row.Has("image_path")) {
                            lp := Picker.imageLoader.Call(row["image_path"])
                            if (IsObject(lp) && lp.ok) {
                                lb := Thumb.Letterbox(lp.png, lp.len, 52, 0x323232, 52 + Picker.rowGap)
                                if (lb.ok) {
                                    slot := Picker.thumbSlot
                                    if (Picker.slotOwner.Has(slot)) {
                                        oldId := Picker.slotOwner[slot]
                                        if (oldId != row["id"])
                                            Picker.thumbCache.Forget(oldId)
                                    }
                                    Picker.slotOwner[slot] := row["id"]
                                    DllCall("comctl32\ImageList_Replace", "Ptr", Picker.thumbIL, "Int", slot - 1, "Ptr", lb.hbm, "Ptr", 0)
                                    DllCall("gdi32\DeleteObject", "Ptr", lb.hbm)
                                    Picker.thumbCache.Put(row["id"], slot, 0)
                                    Picker.thumbSlot += 1
                                    if (Picker.thumbSlot > 65)
                                        Picker.thumbSlot := 2
                                }
                            }
                        }
                    } catch as e {
                        slot := 1
                    }
                    if (slot > 1)
                        iconOpt := "Icon" slot
                }
            }
            Picker.lv.Add(iconOpt, Fmt.Title(row, now), Fmt.Ago(row["timestamp"], now))
            Picker.rows.Push(row["id"])
        }
        Picker.loaded += page.Length
        if (reset && Picker.loaded > 0)
            Picker.lv.Modify(1, "Select Focus")
        ; Keep the preview in step with the selection: a tab switch or a new
        ; query resets the selection to the top row, so the pane must show that
        ; row too instead of the item that was selected before.
        if reset
            Picker._OnFocus()
        Picker._UpdateChrome()
    }

    static _UpdateChrome() {
        counts := Cards.Counts()
        Picker._SetTabTitles(counts)
        filtered := (Trim(Picker.search.Value) != "")
            || (Picker.kind != "all")
            || (Picker.sinceUs > 0)
        Picker.status.Value := Picker.StatusText(Picker.loaded, Picker.total, filtered)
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
        if !Picker.tabLabels.Length
            return
        ; The All tab excludes images (cards._Where allowlist), so its
        ; count is the total minus the image count.
        allCount := counts.total - (counts.byKind.Has("image") ? counts.byKind["image"] : 0)
        Loop Picker.tabs.Length {
            k := Picker.tabKinds[A_Index]
            n := (k = "all") ? allCount : (counts.byKind.Has(k) ? counts.byKind[k] : 0)
            text := Picker.tabs[A_Index] . " (" . n . ")"
            Picker.tabLabels[A_Index].Value := text
        }
        Picker._LayoutTabs()
        Picker._RestyleTabs()
    }

    ; Gives each tab label the width its own title needs, so a big count or a
    ; narrow window clips nothing. Measurement uses the labels' real font
    ; (WM_GETFONT), never an assumed size. Titles are not modified here.
    static _LayoutTabs() {
        if !Picker.tabLabels.Length
            return
        Picker.gui.GetClientPos(, , &cw, &ch)
        if (cw < 100)
            return
        n := Picker.tabLabels.Length
        gap := 2
        first := Picker.tabLabels[1]
        hf := DllCall("user32\SendMessageW", "Ptr", first.Hwnd, "UInt", 0x31, "Ptr", 0, "Ptr", 0)
        hdc := DllCall("user32\GetDC", "Ptr", first.Hwnd)
        prev := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", hf)
        need := []
        total := 0
        Loop n {
            lbl := Picker.tabLabels[A_Index]
            szb := Buffer(8, 0)
            tw := 0
            DllCall("gdi32\GetTextExtentPoint32W", "Ptr", hdc, "Ptr", StrPtr(lbl.Value), "Int", StrLen(lbl.Value), "Ptr", szb)
            tw := NumGet(szb, 0, "Int")
            w := tw + 14
            if (w < 48)
                w := 48
            need.Push(w)
            total += w
        }
        DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", prev)
        DllCall("user32\ReleaseDC", "Ptr", first.Hwnd, "Ptr", hdc)
        room := (cw - 20) - (n - 1) * gap
        if (total > room) {
            ; Shrink proportionally. Floor() keeps every width at or below its
            ; share of the room, so the row can never pass the client's right
            ; edge; under extreme crowding the ellipsis style is the only
            ; visible effect - the label text itself is never modified.
            k := room / total
            sum := 0
            Loop n {
                w := Floor(need[A_Index] * k)
                if (w < 1)
                    w := 1
                need[A_Index] := w
                sum += w
            }
            ; Last resort for a client too small for any proportional share:
            ; an even split always fits.
            if (sum > room) {
                w := Floor(room / n)
                if (w < 1)
                    w := 1
                Loop n
                    need[A_Index] := w
            }
        }
        lx := 10
        Loop n {
            lbl := Picker.tabLabels[A_Index]
            lbl.Move(lx, 46, need[A_Index], 30)
            ; A centered Static does not repaint its text correctly after
            ; Move(); without the explicit invalidate the old centered glyphs
            ; stay on screen and the label reads clipped ("All (37"). Repaint
            ; each label at its new rectangle (proven on real pixels).
            DllCall("user32\InvalidateRect", "Ptr", lbl.Hwnd, "Ptr", 0, "Int", 1)
            DllCall("user32\UpdateWindow", "Ptr", lbl.Hwnd)
            lx += need[A_Index] + gap
        }
    }

    ; --------------------------------------------------------------- previews
    static _SelectedRow() {
        n := Picker.lv.GetNext(0, "F")
        if !n
            n := Picker.lv.GetNext()
        return n
    }

    ; Decodes the loader's PNG bytes and composes a pane-sized letterbox
    ; HBITMAP: theme background, image scaled to fit with its aspect kept.
    ; Never throws; every GDI+/GDI handle is freed on every path. The returned
    ; HBITMAP is owned by the caller.
    static _ComposePreview(lp, pw, ph) {
        hbmSrc := 0, cellBmp := 0, memSrc := 0, memDst := 0, brush := 0, ok := false
        pBitmap := 0
        try {
            if !IsObject(lp) || !lp.ok
                return {ok: false, hbm: 0, reason: "loader failed"}
            if (pw <= 0 || ph <= 0)
                return {ok: false, hbm: 0, reason: "zero-size"}
            im := ImagePutBuffer({ptr: lp.png.Ptr, size: lp.len})
            if !IsObject(im) || !im.pBitmap
                return {ok: false, hbm: 0, reason: "decode failed"}
            pBitmap := im.pBitmap
            DllCall("gdiplus\GdipGetImageWidth", "Ptr", pBitmap, "UInt*", &iw := 0)
            DllCall("gdiplus\GdipGetImageHeight", "Ptr", pBitmap, "UInt*", &ih := 0)
            fit := Thumb.Fit(pw - 16, ph - 16, iw, ih)
            if !fit.ok
                return {ok: false, hbm: 0, reason: fit.reason}
            ox := (pw - fit.w) // 2
            oy := (ph - fit.h) // 2
            if DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "Ptr", pBitmap, "Ptr*", &hbmSrc := 0, "UInt", 0xFF323232) || !hbmSrc
                return {ok: false, hbm: 0, reason: "bitmap convert failed"}
            hdcScr := DllCall("user32\GetDC", "Ptr", 0, "Ptr")
            memSrc := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdcScr, "Ptr")
            memDst := DllCall("gdi32\CreateCompatibleDC", "Ptr", hdcScr, "Ptr")
            cellBmp := DllCall("gdi32\CreateCompatibleBitmap", "Ptr", hdcScr, "Int", pw, "Int", ph, "Ptr")
            cellBmp &= 0xFFFFFFFF  ; GDI handles are 32-bit; AHK signs a high-bit handle negative.
            brush := DllCall("gdi32\CreateSolidBrush", "UInt", 0x323232, "Ptr")
            oldSrc := DllCall("gdi32\SelectObject", "Ptr", memSrc, "Ptr", hbmSrc, "Ptr")
            oldDst := DllCall("gdi32\SelectObject", "Ptr", memDst, "Ptr", cellBmp, "Ptr")
            rc := Buffer(16, 0)
            NumPut("Int", 0, rc, 0)
            NumPut("Int", 0, rc, 4)
            NumPut("Int", pw, rc, 8)
            NumPut("Int", ph, rc, 12)
            DllCall("user32\FillRect", "Ptr", memDst, "Ptr", rc.Ptr, "Ptr", brush)
            if DllCall("gdi32\StretchBlt", "Ptr", memDst, "Int", ox, "Int", oy, "Int", fit.w, "Int", fit.h, "Ptr", memSrc, "Int", 0, "Int", 0, "Int", iw, "Int", ih, "UInt", 0x00CC0020) {
                DllCall("gdi32\SelectObject", "Ptr", memSrc, "Ptr", oldSrc)
                DllCall("gdi32\SelectObject", "Ptr", memDst, "Ptr", oldDst)
                ok := true
            }
            DllCall("user32\ReleaseDC", "Ptr", 0, "Ptr", hdcScr)
        } catch as e {
            return {ok: false, hbm: 0, reason: "decode error"}
        } finally {
            if (brush)
                DllCall("gdi32\DeleteObject", "Ptr", brush)
            if (memSrc)
                DllCall("gdi32\DeleteDC", "Ptr", memSrc)
            if (memDst)
                DllCall("gdi32\DeleteDC", "Ptr", memDst)
            if (pBitmap)
                DllCall("gdiplus\GdipDisposeImage", "Ptr", pBitmap)
            if (hbmSrc)
                DllCall("gdi32\DeleteObject", "Ptr", hbmSrc)
            if (!ok && cellBmp)
                DllCall("gdi32\DeleteObject", "Ptr", cellBmp)
        }
        return ok ? {ok: true, hbm: cellBmp, reason: ""} : {ok: false, hbm: 0, reason: "compose failed"}
    }

    static _OnFocus(*) {
        n := Picker._SelectedRow()
        if !n {
            Picker.previewIsMono := false
            Picker._HidePicture()
            Picker.previewProse.Value := ""
            Picker.previewMono.Value := ""
            return
        }
        if (n > Picker.rows.Length)
            return
        id := Picker.rows[n]
        full := Cards.Full(id)
        if !IsObject(full) {
            Picker.previewIsMono := false
            Picker._HidePicture()
            Picker.previewProse.Value := "(item vanished)"
            return
        }
        if (full.Has("kind") && full["kind"] = "image" && full["image_path"] != ""
            && Picker.imageLoader) {
            Picker._ShowImagePreview(id, full)
            return
        }
        ; Per-kind preview (§12.3.2): code/table use the no-wrap mono Edit,
        ; everything else (text/list/web/link/image notes) the wrapped prose
        ; Edit. The stored text itself is never rewritten.
        kind := full.Has("kind") ? full["kind"] : ""
        text := Fmt.Preview(full, Cards.ItemText(full), Picker.previewLines)
        Picker._HidePicture()
        if (kind = "code" || kind = "table") {
            Picker.previewIsMono := true
            Picker.previewProse.Visible := false
            Picker.previewMono.Value := text
            Picker.previewMono.Visible := true
        } else {
            Picker.previewIsMono := false
            Picker.previewMono.Visible := false
            Picker.previewProse.Value := text
            Picker.previewProse.Visible := true
        }
    }

    ; The image preview shares the text pane. One update point: called only
    ; from _OnFocus, so the picture and the selection can never disagree. Any
    ; failure hands the pane straight back to the Edit with the reason; the
    ; UI thread never throws from an image problem.
    static _ShowImagePreview(id, full) {
        Picker.previewProse.GetPos(&px, &py, &pw, &ph)
        pane := {x: px, y: py, w: pw, h: ph}
        if (pane.w < 48 || pane.h < 48) {
            Picker.previewIsMono := false
            Picker._HidePicture()
            Picker.previewProse.Value := "[Image preview unavailable: pane too small]"
            return
        }
        hbm := Picker.previewCache.Get(id)
        if (!hbm) {
            lp := Picker.imageLoader.Call(full["image_path"])
            r := Picker._ComposePreview(lp, pane.w - 8, pane.h - 8)
            if (!r.ok) {
                Picker.previewIsMono := false
                Picker._HidePicture()
                Picker.previewProse.Value := "[Image preview unavailable: " r.reason "]"
                return
            }
            hbm := r.hbm
            Picker.previewCache.Put(id, hbm)
        }
        if (!Picker.picCtl) {
            Picker.picFrame := Picker.gui.Add("Text",
                "x" pane.x " y" pane.y " w" pane.w " h" pane.h " Hidden Background465A7E", "")
            Picker.picCtl := Picker.gui.Add("Picture",
                "x" (pane.x + 4) " y" (pane.y + 4) " w" (pane.w - 8) " h" (pane.h - 8) " Hidden Background323232", "")
        }
        Picker.previewProse.Visible := false
        Picker.previewMono.Visible := false
        Picker.picFrame.Move(pane.x, pane.y, pane.w, pane.h)
        Picker.picFrame.Visible := true
        Picker.picCtl.Move((pane.x + 4), (pane.y + 4), (pane.w - 8), (pane.h - 8))
        Picker.picCtl.Value := "HBITMAP:*" hbm
        Picker.picCtl.Visible := true
        Picker.cachedPreviewId := id
    }

    ; Hands the pane back from the Picture to the active text Edit.
    static _HidePicture() {
        if (Picker.picCtl) {
            Picker.picCtl.Visible := false
            Picker.picFrame.Visible := false
        }
        if Picker.previewIsMono {
            Picker.previewProse.Visible := false
            Picker.previewMono.Visible := true
        } else {
            Picker.previewMono.Visible := false
            Picker.previewProse.Visible := true
        }
    }

    ; -------------------------------------------------------------- interaction
    ; Order matters here and used to be wrong for a paste: the window has to be
    ; hidden and focus given back BEFORE the caller acts, or a keystroke sent by
    ; the caller lands on this window instead of the target. So the focus result
    ; is handed to the callback rather than computed after it.
    static _OnPick(*) {
        Picker._CloseSettingsWindow()
        n := Picker._SelectedRow()
        id := (n && n <= Picker.rows.Length) ? Picker.rows[n] : 0
        ; The focus watcher must stop before this window disappears, or the act of
        ; handing focus to the paste target would read as a click outside and run a
        ; second dismissal behind the callback.
        Picker._StopFocusWatch()
        ; Cancel a pending search debounce before hiding: a stray _ApplySearch
        ; must not fire during the paste callback below.
        SetTimer(Picker._SearchTimer(), 0)
        Picker.gui.Hide()
        focus := Picker._RestoreFocus()
        if Picker.onPick {
            Picker.onPick.Call(id, focus)
        }
        ; SPEC 11.9 item 5 order: the reset runs LAST, after the callback, so the
        ; callback still sees the query as it was typed. The id was captured
        ; above, so nothing here can alter the pick.
        Picker._ResetSearchState()
    }

    ; Hides the window the way the ShowWindow hotkey path does: stop the watcher,
    ; cancel a pending search debounce, reset the search state, then hide. Every
    ; hide path cancels the debounce and resets, so a hide-then-reopen through the
    ; hotkey (which never rebuilds the window) can never inherit a stale query.
    static Hide() {
        Picker._CloseSettingsWindow()
        Picker._StopFocusWatch()
        SetTimer(Picker._SearchTimer(), 0)
        Picker._ResetSearchState()
        Picker.gui.Hide()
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
        Picker._CloseSettingsWindow()
        Picker._StopFocusWatch()
        ; A keystroke inside the 180 ms debounce window would otherwise fire
        ; _ApplySearch right after dismissal, running a full refresh against
        ; hidden controls. Close() and _OnClearClick already cancel it; every
        ; hide path must.
        SetTimer(Picker._SearchTimer(), 0)
        Picker._ResetSearchState()
        Picker.gui.Hide()
        if restoreFocus
            Picker._RestoreFocus()
    }

    ; A borderless window has no caption to click, so it is put away the way a menu
    ; is: when something else takes the foreground. Checked on a timer rather than
    ; by a hook, because a hook would see every keystroke in every application.
    ; Same stored-instance rule as _SearchTimer/_IdleTimer: the 200 ms focus
    ; poll is armed on every Open and "stopped" on dismiss/Close, and a
    ; fresh ObjBindMethod cancel never matched, so the poll survived every
    ; dismissal and accumulated one more timer per Open (probed 2026-12-20).
    static _focusLostFn := 0
    static _FocusLostTimer() {
        if (!Picker._focusLostFn)
            Picker._focusLostFn := ObjBindMethod(Picker, "_CheckFocusLost")
        return Picker._focusLostFn
    }

    static _StartFocusWatch() {
        SetTimer(Picker._FocusLostTimer(), 200)
    }

    static _StopFocusWatch() {
        SetTimer(Picker._FocusLostTimer(), 0)
    }

    static _CheckFocusLost() {
        if Picker.settingsOpen
            return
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
        ; SPEC 14.3.2: transient proof message until the next refresh repaints
        ; the counts line; only when a row was really removed.
        if (IsObject(res) && res.deleted)
            Picker.status.Value := "Item deleted permanently."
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
        if Picker.settingsOpen
            return
        if !Picker._BelongsToPicker(hwnd)
            return
        ; delta is the high word of wParam; negative means wheel down.
        delta := (wParam >> 16) & 0xFFFF
        if (delta >= 0x8000)
            delta -= 0x10000
        ; Preview pane (§12.3.1): the scrollbars are hidden, so the wheel must
        ; still scroll the active preview Edit. Detected by the cursor being
        ; over the pane, or by the message target being a preview Edit.
        overPreview := (hwnd = Picker.previewMono.Hwnd || hwnd = Picker.previewProse.Hwnd)
        if !overPreview {
            pt := Buffer(8, 0)
            if DllCall("user32\GetCursorPos", "Ptr", pt.Ptr) {
                DllCall("user32\ScreenToClient", "Ptr", Picker.gui.Hwnd, "Ptr", pt.Ptr)
                cxp := NumGet(pt, 0, "Int"), cyp := NumGet(pt, 4, "Int")
                Picker.previewProse.GetPos(&px, &py, &pw, &ph)
                if (cxp >= px && cxp < px + pw && cyp >= py && cyp < py + ph)
                    overPreview := true
            }
        }
        if overPreview {
            ; Over an active picture preview nothing to scroll: swallow the wheel
            ; instead of paging the list behind it.
            if !(Picker.picCtl && Picker.picCtl.Visible) {
                active := Picker.previewIsMono ? Picker.previewMono : Picker.previewProse
                lines := -Round(delta / 120) * 3
                if (lines != 0)
                    DllCall("user32\SendMessageW", "Ptr", active.Hwnd, "UInt", 0x00B6, "Ptr", 0, "Int", lines)
            }
            return
        }
        Picker._WheelList(delta < 0 ? -Round(-delta / 120) : Round(delta / 120))
    }

    ; Feeds one character into the search box the way a real keystroke would.
    ; The box is focused first so the caret is where the character lands. Assigning
    ; Value puts the caret at the START of the box, so the caret is moved back to the
    ; end: without that, the next character the user types is inserted before this
    ; one and the word comes out scrambled.
    static _FeedSearchChar(ch) {
        Picker.search.Focus()
        Picker.search.Value .= ch
        n := StrLen(Picker.search.Value)
        ; EM_SETSEL (0x00B1) with both ends at the new length puts the caret last.
        DllCall("user32\SendMessageW", "Ptr", Picker.search.Hwnd, "UInt", 0x00B1, "Ptr", n, "Ptr", n)
        Picker._OnSearchChanged()
    }

    static _OnKeyDown(wParam, lParam, msg, hwnd) {
        if !Picker.gui || !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd)
            return
        if Picker.settingsOpen
            return
        if !Picker._BelongsToPicker(hwnd)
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
        ; Type-anywhere-to-search: a printable key while the box is unfocused
        ; focuses the box and feeds the character into it (same result as
        ; typing one char into a focused box). No Ctrl/Alt, and the key must
        ; not be double-delivered, so swallow it.
        if (!inSearch && !GetKeyState("Ctrl", "P") && !GetKeyState("Alt", "P") && !GetKeyState("Shift", "P")) {
            isPrint := (wParam >= 0x30 && wParam <= 0x39)
                || (wParam >= 0x41 && wParam <= 0x5A)
                || wParam = 0xBA || wParam = 0xBB || wParam = 0xBC
                || wParam = 0xBD || wParam = 0xBE || wParam = 0xBF
            if (isPrint) {
                code := wParam
                ; Letters are ASCII already (A-Z); digits pass through unchanged.
                ; The OEM punctuation VKs are NOT ASCII (Chr(0xBD) is not "-"),
                ; so map each to its US-layout unshifted character. The guard
                ; above excludes Shift, so the unshifted form is the right one.
                if (code >= 0x41 && code <= 0x5A)
                    code += 32
                else {
                    switch wParam {
                        case 0xBA: code := 0x3B   ; ;
                        case 0xBB: code := 0x3D   ; =
                        case 0xBC: code := 0x2C   ; ,
                        case 0xBD: code := 0x2D   ; -
                        case 0xBE: code := 0x2E   ; .
                        case 0xBF: code := 0x2F   ; /
                    }
                }
                Picker._FeedSearchChar(Chr(code))
                return 1
            }
        }
        ; Swallow every key this window acts on, whatever control has focus.
        ; When the ListView holds focus, returning 0 lets its own default handler
        ; also move the selection, so one Up/Down press jumps two rows (1,3,5).
        switch wParam {
            case 0x0D, 0x09, 0x28, 0x26, 0x22, 0x21, 0x24, 0x23:
                return 1
            case 0x2E:
                if !inSearch
                    return 1
            case 0x25, 0x27:
                if GetKeyState("Ctrl", "P")
                    return 1
        }
    }

    ; OnMessage is process-global, so keys and wheel from another window (the
    ; settings window) still land here. A message with no target (direct test
    ; calls pass 0) is treated as ours; any other must be rooted at the picker.
    static _BelongsToPicker(hwnd) {
        if !hwnd
            return true
        if !Picker.gui
            return false
        return DllCall("user32\GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") = Picker.gui.Hwnd
    }

    static _FocusIsSearch() {
        return DllCall("GetFocus", "Ptr") = Picker.search.Hwnd
    }

    static _OnSearchFocus(*) {
        Picker.searchHint.Visible := false
    }

    static _OnSearchLoseFocus(*) {
        Picker._UpdateSearchHint()
    }

    static _UpdateSearchHint() {
        Picker.searchHint.Visible := (Picker.search.Value = "" && !Picker._FocusIsSearch())
    }

    ; Puts the search box back the way the owner left it: query gone, placeholder
    ; hint showing, X hidden. Called on every way the window goes away (hide,
    ; dismissal, lock, pick, close) and again at open, so no session inherits a
    ; stale query. Tab, time filter and the vague/similar toggles are NOT touched:
    ; the owner asked only for the search text to clear. Safe before any controls
    ; exist (guard below) and cheap enough to call twice in one path.
    static _ResetSearchState() {
        if (!Picker.search)
            return
        Picker.search.Value := ""
        if Picker.searchHint
            Picker.searchHint.Visible := true
        if Picker.clearBtn
            Picker.clearBtn.Visible := false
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
        ; Top row: the search box takes whatever is left after the fixed-width
        ; combo and checkboxes, so the row still fits at the 760x440 minimum.
        comboW := 140, vagueW := 160, gearW := 34, gap := 10
        freeW := cw - 20 - comboW - vagueW - gearW - 3 * gap
        searchW := freeW > 150 ? freeW : 150
        Picker.search.Move(10, 8, searchW, 30)
        Picker.timeCtl.Move(10 + searchW + gap, 8, comboW, 30)
        vagueX := 10 + searchW + gap + comboW + gap
        Picker.vagueCtl.Move(vagueX, 12, vagueW, 26)
        Picker.gearBtn.Move(vagueX + vagueW + gap, 12, gearW, 26)
        ; The X clear button sits in the Edit's right-edge padding (build-time
        ; x416 = 10 + 430 - 24); follow the Edit so at the 760x440 minimum it
        ; stays inside the box instead of landing on the Any-word checkbox.
        Picker.clearBtn.Move(10 + searchW - 24, 11, 18, 20)
        ; Tab strip: every label gets the width its own title needs, so counts
        ; and narrow widths clip nothing (see _LayoutTabs).
        Picker._LayoutTabs()
        bodyTop := 80
        bodyH := ch - bodyTop - 34
        if (bodyH < 120)
            bodyH := 120
        ; 10 left margin + 10 gap + 10 right margin = 30 (12.4). Both panes
        ; must end at cw - 10, so listW + prevW = cw - 30.
        listW := Round((cw - 30) * 0.55)
        prevW := cw - 30 - listW
        Picker.lv.Move(10, bodyTop, listW, bodyH)
        Picker.previewProse.Move(10 + listW + 10, bodyTop, prevW, bodyH)
        Picker.previewMono.Move(10 + listW + 10, bodyTop, prevW, bodyH)
        if (Picker.picFrame)
            Picker.picFrame.Move(10 + listW + 10, bodyTop, prevW, bodyH)
        if (Picker.picCtl)
            Picker.picCtl.Move(10 + listW + 10 + 4, bodyTop + 4, prevW - 8, bodyH - 8)
        Picker.status.Move(10, ch - 30, cw - 20, 26)
        ; Columns refit list client width (§12.3.5, §14.1.3): budget
        ; reserves visible vertical scrollbar (SM_CXVSCROLL) and
        ; ListView borders (2 x SM_CXEDGE) so horizontal bar never needed.
        edge := 2 * DllCall("user32\GetSystemMetrics", "Int", 45)
        vsb := DllCall("user32\GetSystemMetrics", "Int", 2)
        col1W := listW - 90 - vsb - edge
        col2W := 90
        if (col1W < 120) {
            col1W := 120
            col2W := listW - vsb - edge - col1W
            if (col2W < 40)
                col2W := 40
        }
        Picker.lv.ModifyCol(1, col1W)
        Picker.lv.ModifyCol(2, col2W)
        ; Cached previews are sized for the old pane; refit for the new one.
        if (Picker.previewCache) {
            Picker.previewCache.Clear()
            Picker.cachedPreviewId := 0
            Picker._OnFocus()
        }
    }
}


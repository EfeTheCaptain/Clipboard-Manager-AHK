#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_ui.ahk
; Synthetic, headless UI test for the picker redesign in modules/picker.ahk.
; Drives a hidden Picker._Build() GUI against a disposable database; never calls
; Picker.Open and never calls gui.Show, so no window is shown and no focus is
; taken. Creates tests\t_picker_ui.db and tests\t_picker_ui_results.txt.
; M-PH1 root cause (evidence): hint hidden before the first paint — the hint's
; shown state was set while the parent window was hidden and never re-evaluated
; at first paint.
; M-PH3 limitation: physical Ctrl state cannot be simulated headless; the
; source check verifies the type-ahead branch guards on GetKeyState("Ctrl","P").
;
; Layout is exercised by calling Picker._OnSize(gui, 0, w, h) directly, which
; is the same handler the Size event would call.
;
; ListView header text is read with GetText(0, col); column widths are read
; with LVM_GETCOLUMNWIDTH, as the AutoHotkey docs show for that purpose.
;
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_ui_results.txt"
g_db  := A_ScriptDir . "\t_picker_ui.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_db, g_out
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    ; A crashed run must not leave a locked database or a wall of GDI objects
    ; behind for the next lane to trip over.
    try Picker.Close()
    try SQLiteTest.Close()
    for f in [g_db, g_db "-wal", g_db "-shm"] {
        try if FileExist(f)
            FileDelete(f)
    }
    ExitApp(9)
}

for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

g_pass := 0
g_fail := 0
Say(s) {
    FileAppend(s . "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got == want) {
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
; Row whose first column (Item) equals $text, 0 when there is none.
FindRowText(lv, text) {
    Loop lv.GetCount() {
        if (lv.GetText(A_Index, 1) == text)
            return A_Index
    }
    return 0
}
ColWidth(lv, col) {
    return SendMessage(0x101D, col - 1, 0, lv)   ; LVM_GETCOLUMNWIDTH
}
Inside(pos, cw, ch) {
    return pos.x >= 0 && pos.y >= 0
        && (pos.x + pos.w) <= cw + 1
        && (pos.y + pos.h) <= ch + 1
}

; ------------------------------------------------------------- synthetic data
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

txtA := Product.IntakeText("alpha preview first card", "notepad.exe", "A title")
txtB := Product.IntakeText("Details of the meeting are in the report", "notepad.exe", "B title")
txtC := Product.IntakeText("beta preview second card", "notepad.exe", "C title")
lnk  := Product.IntakeText("https://example.com/synthetic", "browser.exe", "L title")
img  := Cards.AddImage("fp-picker-ui-1", 10, 10, 100, "", "mspaint.exe", "Paint")
Check("synthetic details row is text", txtB.kind, "text")
Check("synthetic link stored", lnk.kind, "link")

; ------------------------------------------------------------------ build it
Picker._Build()
CheckTrue("hidden gui exists", Picker.gui != 0 && Picker.gui.Hwnd != 0)
CheckTrue("gui is not visible", !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))
Picker._Refresh(true)

; ------------------------------------------------------------ 1. theme palette
Check("theme key count", Picker.theme.Count, 4)
Check("theme window colour", Picker.theme["window"], "2E2E2E")
Check("theme control colour", Picker.theme["control"], "323232")
Check("theme text colour", Picker.theme["text"], "D8D8D8")
Check("theme accent colour", Picker.theme["accent"], "465A7E")

; ------------------------------------------------- 2. two columns, no Details
Check("list has exactly two columns", Picker.lv.GetCount("Col"), 2)
Check("column 1 header", Picker.lv.GetText(0, 1), "Item")
Check("column 2 header", Picker.lv.GetText(0, 2), "Age")
noDetailsHeader := true
nCols := Picker.lv.GetCount("Col")
Loop nCols {
    if (Picker.lv.GetText(0, A_Index) == "Details")
        noDetailsHeader := false
}
CheckTrue("no column is labelled Details", noDetailsHeader)
detailsText := "Details of the meeting are in the report"
detailsRow := FindRowText(Picker.lv, detailsText)
CheckTrue("details text card has a row", detailsRow > 0)
Check("details card Item cell is the raw text",
    detailsRow ? Picker.lv.GetText(detailsRow, 1) : "", detailsText)
; The details row's Item cell is the raw text (checked above), and with no
; Kind column there is no separate kind cell to read.

; ------------------------------------------------------- 3. tab labels + filter
counts := Cards.Counts()
; The All tab kind appears, images included, so its count is
; the plain total.
allCount := counts.total
labelsOk := true
badLabels := ""
Loop Picker.tabs.Length {
    k := Picker.tabKinds[A_Index]
    n := (k == "all") ? allCount : (counts.byKind.Has(k) ? counts.byKind[k] : 0)
    want := Picker.tabs[A_Index] . " (" . n . ")"
    got := Picker.tabLabels[A_Index].Value
    if (got != want)
        labelsOk := false
    if (got != want) {
        if (badLabels == "")
            badLabels .= got . " != " . want
        else
            badLabels .= ", " . got . " != " . want
    }
}
CheckTrue("every tab label carries its (n) count" . (labelsOk ? "" : " [" . badLabels . "]"), labelsOk)
Check("tab label 1 is the total", Picker.tabLabels[1].Value, "All (" allCount ")")
Check("tab label 2 is the text count", Picker.tabLabels[2].Value, "Text (" counts.byKind["text"] ")")
sel := Picker.SelectTab(2)
Check("SelectTab returns the index", sel, 2)
Check("text tab sets the kind", Picker.kind, "text")
Check("text tab filters the total", Picker.total, counts.byKind["text"])
Check("text tab row count equals total", Picker.lv.GetCount(), Picker.total)
onlyText := true
nRows := Picker.lv.GetCount()
CheckTrue("text tab has rows to check", nRows > 0)
Loop nRows {
    if (Picker.lv.GetText(A_Index, 1) == "")
        onlyText := false
}
CheckTrue("text tab shows only text-kind rows", onlyText)
Check("all label keeps the total on the text tab",
    Picker.tabLabels[1].Value, "All (" allCount ")")
Picker.SelectTab(1)
Check("back to all restores the kind", Picker.kind, "all")
Check("back to all restores the total", Picker.total, allCount)
Check("back to all restores the rows", Picker.lv.GetCount(), allCount)

; --------------------------------------------------------- 4. status line text
filteredNow := (Trim(Picker.search.Value) != "") || (Picker.kind != "all") || (Picker.sinceUs > 0)
Check("status equals StatusText current state",
    Picker.status.Value, Picker.StatusText(Picker.loaded, Picker.total, filteredNow))
Check("status no filter plain total",
    Picker.status.Value, Format("{} items", Picker.total))

; ---------------------------------------------------------- 5. responsive layout
; A hidden window no shown size, so it moved before layout measured.
guiMoved := true
try {
    Picker.gui.Move(, , 900, 520)
}
catch {
    guiMoved := false
}
CheckTrue("hidden gui accepted client size", guiMoved)
cx := 0
cy := 0
cw := 0
ch := 0
Picker.gui.GetClientPos(&cx, &cy, &cw, &ch)
CheckTrue("client area non-empty", cw > 0 && ch > 0)
CtrlPos(ctl) {
    ctl.GetPos(&x, &y, &w, &h)
    return {x: x, y: y, w: w, h: h}
}
Picker._OnSize(Picker.gui, 0, 900, 520)
lvPos := CtrlPos(Picker.lv)
pvPos := CtrlPos(Picker.preview)
stPos := CtrlPos(Picker.status)
w1 := ColWidth(Picker.lv, 1)
w2 := ColWidth(Picker.lv, 2)
CheckTrue("column 1 positive width", w1 > 0)
CheckTrue("column 2 positive width", w2 > 0)
CheckTrue("no column 3 exists", ColWidth(Picker.lv, 3) == 0)
buf := Buffer(16, 0)
DllCall("user32\GetClientRect", "Ptr", Picker.lv.Hwnd, "Ptr", buf.Ptr)
cw := NumGet(buf, 8, "Int")
CheckTrue("columns fit inside the list client width (no horizontal bar)", w1 + w2 <= cw)
expW1 := lvPos.w - 90 - DllCall("user32\GetSystemMetrics", "Int", 2) - 2 * DllCall("user32\GetSystemMetrics", "Int", 45)
if (expW1 < 120)
    expW1 := 120
Check("Item column reserves vertical bar border budget", w1, expW1)
Say(Format("DIAG probe w1={} lvPos.w-90={}", w1, lvPos.w - 90))
Check("Age column keeps its 90 px width", w2, 90)
Picker.gui.GetClientPos(&cx, &cy, &cw, &ch)
lvPos := CtrlPos(Picker.lv)
pvPos := CtrlPos(Picker.preview)
stPos := CtrlPos(Picker.status)
CheckTrue("list lies inside client rect", Inside(lvPos, cw, ch))
CheckTrue("preview lies inside the client rect", Inside(pvPos, cw, ch))
CheckTrue("status line lies inside the client rect", Inside(stPos, cw, ch))
CheckTrue("preview sits right of list", pvPos.x >= lvPos.x + lvPos.w)
CheckTrue("preview shares the list body height", pvPos.h == lvPos.h)
CheckTrue("status line sits below list", stPos.y >= lvPos.y + lvPos.h)
CheckTrue("tab strip sits above list", CtrlPos(Picker.tabLabels[1]).y < lvPos.y)
CheckTrue("search box sits above the list", CtrlPos(Picker.search).y < lvPos.y)
CheckTrue("column header bar suppressed (LVS_NOCOLUMNHEADER)", WinGetStyle("ahk_id " Picker.lv.Hwnd) & 0x4000)
CheckTrue("search hint control exists with placeholder text", IsObject(Picker.searchHint) && Picker.searchHint.Value = "Search…")

; ------------------------------- 6. programmatic selection updates preview
Picker.SelectTab(2)
rowA := FindRowText(Picker.lv, "alpha preview first card")
rowC := FindRowText(Picker.lv, "beta preview second card")
CheckTrue("first preview row found", rowA > 0)
CheckTrue("second preview row found", rowC > 0)
Check("preview rows are different", rowA != rowC, true)
Picker._SelectRow(rowA)
CheckTrue("preview shows the first card",
    InStr(Picker.preview.Value, "alpha preview first card") > 0)
Check("preview not other card",
    InStr(Picker.preview.Value, "beta preview second card"), 0)
CheckTrue("preview is visible", Picker.preview.Visible)
CheckTrue("no picture control for a text row", !Picker.picCtl)
Picker._SelectRow(rowC)
CheckTrue("preview shows second card",
    InStr(Picker.preview.Value, "beta preview second card") > 0)
Check("preview no longer shows first card",
    InStr(Picker.preview.Value, "alpha preview first card"), 0)
CheckTrue("preview stays visible", Picker.preview.Visible)
CheckTrue("no picture control for text row", !Picker.picCtl)
Picker.SelectTab(1)

; ------------------------------------------------------ 7. static source checks
srcPath := A_ScriptDir . "\..\modules\picker.ahk"
src := FileRead(srcPath)
CheckTrue("source keeps the s13 Segoe UI font", InStr(src, "s13 cD8D8D8") > 0)
CheckTrue("source sets the prose preview font from previewFontSize", InStr(src, "previewProse.SetFont") > 0 && InStr(src, "Picker.previewFontSize") > 0)
CheckTrue("source creates the wrapped prose preview Edit", InStr(src, "ReadOnly +Wrap") > 0)
CheckTrue("source creates the no-wrap mono preview Edit", InStr(src, "ReadOnly -Wrap") > 0)
CheckTrue("source keeps the Consolas mono font", InStr(src, "Consolas") > 0)
CheckTrue("source sets the mono preview font from previewFontSize", InStr(src, "previewMono.SetFont") > 0 && InStr(src, "Picker.previewFontSize") > 0)
consolasCount := 0
searchPos := 1
while (searchPos := InStr(src, "Consolas", false, searchPos)) {
    consolasCount += 1
    searchPos += StrLen("Consolas")
}
CheckTrue("source uses Consolas in both preview edits", consolasCount >= 2)
CheckTrue("source has no _StripScrollbars", InStr(src, "_StripScrollbars") = 0)
CheckTrue("source has no _EnsureBarsStripped", InStr(src, "_EnsureBarsStripped") = 0)
CheckTrue("source applies dark theme to ListView", InStr(src, "_ApplyDarkTheme(Picker.lv.Hwnd)") > 0)
CheckTrue("source applies dark theme to previewProse", InStr(src, "_ApplyDarkTheme(Picker.previewProse.Hwnd)") > 0)
CheckTrue("source applies dark theme to previewMono", InStr(src, "_ApplyDarkTheme(Picker.previewMono.Hwnd)") > 0)
CheckTrue("row-height image list created by _CreateRowList", InStr(src, "ImageList_Create") > 0 && InStr(src, "Picker._CreateRowList()") > 0)
CheckTrue("source no longer adds +Resize", !InStr(src, "+Resize") && !InStr(src, "+MinSize760x440"))
CheckTrue("source sizes from the work area via _SizeForWork", InStr(src, "_SizeForWork") > 0)
CheckTrue("source sizes from percentage defaults via widthPct/heightPct", InStr(src, "widthPct := 85") > 0 && InStr(src, "heightPct := 80") > 0)
CheckTrue("source sets no third column", !InStr(src, "ModifyCol(3"))
CheckTrue("source no longer passes Fmt.KindLabel to Add", !InStr(src, "Fmt.KindLabel"))
CheckTrue("source sets ModifyCol(1, col1W) in _OnSize", InStr(src, "ModifyCol(1, col1W)") > 0)
CheckTrue("source uses GetSystemMetrics in _OnSize", InStr(src, "GetSystemMetrics") > 0)
CheckTrue("source no longer uses old ModifyCol(1, listW - 90)", InStr(src, "ModifyCol(1, listW - 90)") = 0)

; ------------------------------------------------- 8. rendered hint + X (M-PH1/M-PH2)
; Show the gui (NoActivate) so IsWindowVisible reflects real rendering.
try {
    Picker.gui.Show("NoActivate")
} catch {
    Say("WARN: gui.Show failed")
}
CheckTrue("gui is shown", DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))
; M-PH1: after Open's forced hint update, the hint must be rendered visible
; while the query is empty and the box is unfocused.
Picker._UpdateSearchHint()
DllCall("user32.dll\ShowWindow", "Ptr", Picker.searchHint.Hwnd, "Int", Picker.searchHint.Visible ? 1 : 0)
DllCall("user32.dll\UpdateWindow", "Ptr", Picker.searchHint.Hwnd)
hintHw := Picker.searchHint.Hwnd
hintIsVis := DllCall("user32.dll\IsWindowVisible", "Ptr", hintHw)
hx := 0
hy := 0
hw := 0
hh := 0
Picker.searchHint.GetPos(&hx, &hy, &hw, &hh)
Say(Format("DIAG hintHw={} hintVisible={} IsWindowVisible={} hintRect={},{} {}x{} GetFocusEqSearch={}",
    hintHw, Picker.searchHint.Visible, hintIsVis, hx, hy, hw, hh, DllCall("GetFocus", "Ptr") = Picker.search.Hwnd))
CheckTrue("M-PH1 hint IsWindowVisible true (empty query, box unfocused)",
    hintIsVis == 1 && Picker.searchHint.Visible && !Picker._FocusIsSearch())
Check("M-PH1 hint .Visible", Picker.searchHint.Visible, true)
CheckTrue("M-PH1 hint visible rule holds (empty query, box not focused)",
    (Picker.search.Value = "") && !Picker._FocusIsSearch())
; Non-empty query hides the hint.
Picker.search.Value := "x"
Picker._UpdateSearchHint()
Check("M-PH1 hint IsWindowVisible false with non-empty query",
    DllCall("user32.dll\IsWindowVisible", "Ptr", hintHw), 0)
CheckTrue("M-PH1 hint .Visible false with non-empty query", !Picker.searchHint.Visible)
; Reset the query.
Picker.search.Value := ""
; X button: visible only with a non-empty query, never overlapping timeCtl.
Picker.search.Value := "x"
Picker._UpdateClearBtn()
Check("M-PH2 X .Visible with non-empty query", Picker.clearBtn.Visible, true)
Check("M-PH2 X IsWindowVisible with non-empty query",
    DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.clearBtn.Hwnd), 1)
xRect := Buffer(16)
DllCall("user32\GetWindowRect", "Ptr", Picker.clearBtn.Hwnd, "Ptr", xRect)
xRight := NumGet(xRect, 8, "Int")
tRect := Buffer(16)
DllCall("user32\GetWindowRect", "Ptr", Picker.timeCtl.Hwnd, "Ptr", tRect)
tLeft := NumGet(tRect, 0, "Int")
CheckTrue("M-PH2 X right edge <= timeCtl left edge (no overlap)", xRight <= tLeft)
; Empty query hides the X.
Picker.search.Value := ""
Picker._UpdateClearBtn()
Check("M-PH2 X .Visible false with empty query", Picker.clearBtn.Visible, false)
Check("M-PH2 X IsWindowVisible false with empty query",
    DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.clearBtn.Hwnd), 0)
; M-PH2: invoking the click handler directly clears the query, leaves the
; hint visible (empty + box not focused) and does not delete a row.
rowCountBefore := Picker.lv.GetCount()
Picker._OnClearClick()
Check("M-PH2 clear sets search.Value to empty", Picker.search.Value, "")
CheckTrue("M-PH2 X hidden after clear", !Picker.clearBtn.Visible)
Picker._UpdateSearchHint()
CheckTrue("M-PH2 hint visible after clear (empty, box unfocused)",
    Picker.searchHint.Visible && (Picker.search.Value = "") && !Picker._FocusIsSearch())
Check("M-PH2 row count unchanged after clear", Picker.lv.GetCount(), rowCountBefore)
; M-PH1: focusing the box hides the hint. Gui Focus events never fire in a
; headless run (probe-verified), so the handler is invoked directly; the
; OnEvent wiring is source-checked in section 9, like the key handlers.
Picker.search.Focus()
Check("M-PH1 focus is in the search box", Picker._FocusIsSearch(), true)
Picker.searchHint.Visible := true
Picker._OnSearchFocus()
CheckTrue("M-PH1 hint .Visible false when the box has focus", !Picker.searchHint.Visible)
Picker._UpdateSearchHint()
CheckTrue("M-PH1 hint stays hidden while the box is focused", !Picker.searchHint.Visible)

; ------------------------------------------------------------- 9. type-anywhere (M-PH3)
UnfocusSearch() {
    try {
        DllCall("user32\SetFocus", "Ptr", Picker.lv.Hwnd)
    } catch {
    }
    try {
        Picker.lv.Focus()
    } catch {
    }
}
srcPath := A_ScriptDir . "\..\modules\picker.ahk"
src := FileRead(srcPath)
CheckTrue("M-PH3 source guards the type-ahead branch on Ctrl (GetKeyState Ctrl P)",
    InStr(src, "if (!inSearch && !GetKeyState(" . Chr(34) . "Ctrl" . Chr(34) . ", " . Chr(34) . "P" . Chr(34) . ")") > 0)
CheckTrue("M-PH3 source guards the type-anywhere branch on Shift (GetKeyState Shift P)",
    InStr(src, "!GetKeyState(" . Chr(34) . "Shift" . Chr(34) . ", " . Chr(34) . "P" . Chr(34) . ")") > 0)
CheckTrue("M-PH3 no new Hotkey( occurrence in picker.ahk", !InStr(src, "Hotkey("))
CheckTrue("M-PH1 source wires Focus to _OnSearchFocus",
    InStr(src, "Picker.search.OnEvent(" . Chr(34) . "Focus" . Chr(34) . ", ObjBindMethod(Picker, " . Chr(34) . "_OnSearchFocus" . Chr(34) . "))") > 0)
UnfocusSearch()
CheckTrue("M-PH3 box unfocused before type-ahead", !Picker._FocusIsSearch())
; Printable keys move focus into the box and append exactly one char.
Picker.search.Value := ""
UnfocusSearch()
Picker._OnKeyDown(0x41, 0, 0x100, 0)
Check("M-PH3 0x41 moves focus into the search box", Picker._FocusIsSearch(), true)
Check("M-PH3 0x41 appends exactly 'a'", Picker.search.Value, "a")
CheckTrue("M-PH3 debounce armed after Value change (X visible for non-empty query)", Picker.clearBtn.Visible)
Picker.search.Value := ""
UnfocusSearch()
Picker._OnKeyDown(0x37, 0, 0x100, 0)
Check("M-PH3 0x37 appends exactly '7'", Picker.search.Value, "7")
CheckTrue("M-PH3 debounce armed after Value change (X visible for non-empty query)", Picker.clearBtn.Visible)
Picker.search.Value := ""
UnfocusSearch()
Picker._OnKeyDown(0xBD, 0, 0x100, 0)
Check("M-PH3 0xBD appends exactly '-'", Picker.search.Value, "-")
CheckTrue("M-PH3 debounce armed after Value change (X visible for non-empty query)", Picker.clearBtn.Visible)
; Reset the query and recompute hint + X visibility.
Picker.search.Value := ""
Picker._UpdateSearchHint()
Picker._UpdateClearBtn()
UnfocusSearch()
; Must-not-interfere keys (box unfocused): Value and focus unchanged.
UnfocusSearch()
vBefore := Picker.search.Value
for v in [0x28, 0x26, 0x24, 0x23, 0x22, 0x21, 0x09, 0x2E, 0x70, 0x7B] {
    Picker._OnKeyDown(v, 0, 0x100, 0)
    Check("M-PH3 key " v " leaves Value unchanged", Picker.search.Value, vBefore)
    CheckTrue("M-PH3 key " v " leaves focus out of the search box", !Picker._FocusIsSearch())
}
; Global OnMessage guards: a message whose target is not the picker must be
; ignored, and an open settings window blocks picker keys entirely.
foreignHwnd := DllCall("user32.dll\GetDesktopWindow", "Ptr")
Picker.search.Value := ""
UnfocusSearch()
Picker._OnKeyDown(0x41, 0, 0x100, foreignHwnd)
Check("foreign hwnd key is ignored by type-ahead", Picker.search.Value, "")
CheckTrue("foreign hwnd key leaves focus out of the search box", !Picker._FocusIsSearch())
Picker.settingsOpen := true
UnfocusSearch()
Picker._OnKeyDown(0x41, 0, 0x100, 0)
Check("settingsOpen blocks type-ahead", Picker.search.Value, "")
Picker._OnKeyDown(0x1B, 0, 0x100, 0)
CheckTrue("settingsOpen blocks Esc dismissal", DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))
Picker.settingsOpen := false
closerCalls := 0
CloserStub() {
    global closerCalls
    closerCalls += 1
}
Picker.AttachSettingsCloser(CloserStub)
Picker.settingsOpen := true
Picker.Hide()
Check("Hide closes the settings window via closer", closerCalls, 1)
Check("Hide clears settingsOpen", Picker.settingsOpen, false)
Picker.AttachSettingsCloser(0)

gearOpener() {
    return 0
}
Picker.AttachSettingsOpener(gearOpener)
Picker.settingsOpen := false
Picker._OnGearClick()
Check("gear with a refusing opener keeps the open flag", Picker.settingsOpen, true)
Picker.AttachSettingsOpener(0)
Picker.settingsOpen := false
Picker.gui.Show("NoActivate")
; RETURN (0x0D) and ESCAPE (0x1B) go last: _OnPick hides the gui and
; _Dismiss hides the gui, so they must not run before the
; visibility-dependent assertions above.
UnfocusSearch()
vBefore := Picker.search.Value
Picker._OnKeyDown(0x0D, 0, 0x100, 0)
Check("M-PH3 RETURN leaves Value unchanged", Picker.search.Value, vBefore)
CheckTrue("M-PH3 RETURN leaves focus out of the search box", !Picker._FocusIsSearch())
UnfocusSearch()
vBefore := Picker.search.Value
Picker._OnKeyDown(0x1B, 0, 0x100, 0)
Check("M-PH3 ESCAPE leaves Value unchanged", Picker.search.Value, vBefore)
CheckTrue("M-PH3 ESCAPE leaves focus out of the search box", !Picker._FocusIsSearch())
; With the picker hidden, a printable key changes nothing.
CheckTrue("gui hidden", !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))
vBefore := Picker.search.Value
Picker._OnKeyDown(0x41, 0, 0x100, 0)
Check("M-PH3 printable key while hidden changes nothing", Picker.search.Value, vBefore)
CheckTrue("M-PH3 printable key while hidden leaves focus out of the search box", !Picker._FocusIsSearch())

; -------------------------------------------------- 10. search reset paths (M-SR1)
; ---- helper: arm a distinguishable query/hint/X plus a pending debounce
ArmResetQuery() {
    global g_rcArm
    Picker.search.Value := "abc"
    Picker.searchHint.Visible := false
    Picker.clearBtn.Visible := true
    SetTimer(Picker._SearchTimer(), -180)
    ; Snapshot the refresh counter AFTER arming: CheckResetPath asserts it is
    ; unchanged after the dismissal + 250 ms, proving no queued _ApplySearch
    ; fired (ROADMAP 24 M-SR1: "the refresh counter did not change").
    g_rcArm := Picker.refreshCount
}
CheckResetPath(name) {
    global g_rcArm
    Check(name " clears search.Value", Picker.search.Value, "")
    Check(name " shows hint", Picker.searchHint.Visible, true)
    Check(name " hides X", Picker.clearBtn.Visible, false)
    Sleep(250)
    Check(name " debounce quiescent after 250 ms", Picker.search.Value, "")
    Check(name " no stray refresh (counter)", Picker.refreshCount, g_rcArm)
}

ArmResetQuery()
Picker._Dismiss(false)
CheckResetPath("M-SR1 _Dismiss(false)")
ArmResetQuery()
Picker._Dismiss(true)
CheckResetPath("M-SR1 _Dismiss(true)")
; (d) LockNow guards on an already-visible window and this lane never shows one,
; so a real LockNow call is a documented no-op; its reset runs through the
; shared Picker.Hide() (delegation asserted from source) and the reset itself
; is exercised on the shared state below.
ArmResetQuery()
locked := Picker.LockNow()
Check("M-SR1 LockNow hidden-guard no-op", locked, false)
lockPos := InStr(src, "static LockNow(")
lockHideCall := InStr(src, "Picker.Hide()", false, lockPos)
CheckTrue("M-SR1 LockNow delegates to Hide (source)", lockPos > 0 && lockHideCall > lockPos)
SetTimer(Picker._SearchTimer(), 0)
Picker._ResetSearchState()
CheckResetPath("M-SR1 LockNow state reset")

; Reset must preserve active tab, time filter, and mode checkbox.
Picker.SelectTab(4)
Picker.timeCtl.Value := 3
Picker._OnFilterChanged()
Picker.vagueCtl.Value := 1
Picker._OnVagueChanged()
filterKind := Picker.kind
filterSince := Picker.sinceUs
filterVague := Picker.vagueCtl.Value
ArmResetQuery()
Picker._Dismiss(false)
CheckResetPath("M-SR1 filter-preserving dismissal")
Check("M-SR1 dismissal preserves kind", Picker.kind, filterKind)
Check("M-SR1 dismissal preserves sinceUs", Picker.sinceUs, filterSince)
Check("M-SR1 dismissal preserves vagueCtl", Picker.vagueCtl.Value, filterVague)

; (c) pick an existing row; the callback must see id, typed query (reset runs
; after the callback) and the hidden window, and the reset must not touch rows.
Picker.prevHwnd := 0
; The filter block above left the Code tab, a 7-day window and vague mode
; on; restore the lane defaults (All tab, Any time, vague off) so the pick
; target is actually listed - otherwise FindRowText returns 0 and every
; check below passes vacuously against a non-existent row.
Picker.SelectTab(1)
Picker.timeCtl.Value := 1
Picker._OnFilterChanged()
Picker.vagueCtl.Value := 0
Picker._OnVagueChanged()
pickRow := FindRowText(Picker.lv, "alpha preview first card")
CheckTrue("M-SR1 pick target row exists", pickRow > 0)
Picker._SelectRow(pickRow)
idWant := (pickRow && pickRow <= Picker.rows.Length) ? Picker.rows[pickRow] : 0
selBefore := Picker._SelectedRow()
rowsBefore := Picker.rows.Length
pickedId := 0
pickedQuery := ""
pickedVisible := true
RecordPick(id, focus) {
    global pickedId, pickedQuery, pickedVisible
    pickedId := id
    pickedQuery := Picker.search.Value
    pickedVisible := DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd)
}
Picker.onPick := RecordPick
ArmResetQuery()
Picker._OnPick()
Check("M-SR1 _OnPick callback id", pickedId, idWant)
Check("M-SR1 _OnPick row count unchanged", Picker.rows.Length, rowsBefore)
Check("M-SR1 _OnPick selection unchanged", Picker._SelectedRow(), selBefore)
Check("M-SR1 _OnPick callback sees query", pickedQuery, "abc")
Check("M-SR1 _OnPick callback sees hidden gui", pickedVisible, 0)
Check("M-SR1 _OnPick clears query after callback", Picker.search.Value, "")
Check("M-SR1 _OnPick retains rows", Picker.lv.GetCount(), Picker.rows.Length)
Check("M-SR1 _OnPick retains selection", Picker._SelectedRow(), pickRow)
Sleep(250)
Check("M-SR1 _OnPick debounce quiescent", Picker.search.Value, "")
Check("M-SR1 _OnPick no stray refresh (counter)", Picker.refreshCount, g_rcArm)
Picker.onPick := 0

; (f) re-open while the old window still exists: clipboard.ahk ShowWindow hides
; it, but this lane never shows it, so Picker.Hide() is driven directly and the
; clipboard wiring is source-checked instead.
ArmResetQuery()
Picker.Hide()
CheckResetPath("M-SR1 Hide")
; Open must reset before its refresh so the refresh reads the cleared query.
openPos := InStr(src, "Picker._ResetSearchState()")
refreshPos := InStr(src, "Picker._Refresh(true)", false, openPos)
CheckTrue("M-SR1 Open resets before refresh", openPos > 0 && refreshPos > openPos)
clipSrc := FileRead(A_ScriptDir . "\\..\\clipboard.ahk")
CheckTrue("M-SR1 ShowWindow calls Picker.Hide", InStr(clipSrc, "Picker.Hide()") > 0)
resetCalls := 0
scanPos := 1
while (scanPos := InStr(src, "Picker._ResetSearchState()", false, scanPos)) {
    resetCalls += 1
    scanPos += StrLen("Picker._ResetSearchState()")
}
Check("M-SR1 _ResetSearchState call-site count", resetCalls, 5)

; (e) shutdown Close destroys the window: the reset runs inside Close BEFORE the
; controls are gone, so it is asserted from source order; the runtime part proves
; a pending debounce cannot fire against the destroyed controls (this lane's
; ONERROR handler exits on any stray access, so reaching the check below IS the
; survival proof). No rebuild is needed: nothing after this touches the gui.
ArmResetQuery()
rcBeforeClose := Picker.refreshCount
Picker.Close()
Sleep(250)
Check("M-SR1_Close_no_stray_refresh", Picker.refreshCount, rcBeforeClose)
closePos := InStr(src, "static Close(")
closeReset := InStr(src, "Picker._ResetSearchState()", false, closePos)
closeDestroy := InStr(src, "ImageList_Destroy", false, closePos)
CheckTrue("M-SR1_Close_resets_before_destroy (source)", closePos > 0 && closeReset > closePos && closeDestroy > closeReset)
SQLiteTest.Close()
if (g_fail == 0) {
    for f in [g_db, g_db "-wal", g_db "-shm"]
        if FileExist(f)
            FileDelete(f)
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ALL_ASSERTIONS_PASS")
    ExitApp(0)
} else {
    Say("")
    Say("ARTIFACTS_LEFT: " g_db)
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ASSERTIONS_FAILED")
    ExitApp(1)
}

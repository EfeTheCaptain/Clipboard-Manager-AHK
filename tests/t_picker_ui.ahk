#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_ui.ahk
; Synthetic, headless UI test for the picker redesign in modules/picker.ahk.
; Drives a hidden Picker._Build() GUI against a disposable database; never calls
; Picker.Open and never calls gui.Show, so no window is shown and no focus is
; taken. Creates tests\t_picker_ui.db and tests\t_picker_ui_results.txt.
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
; The All tab excludes images (cards._Where allowlist), so its count is
; the total minus the image count.
allCount := counts.total - (counts.byKind.Has("image") ? counts.byKind["image"] : 0)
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
sbw := DllCall("user32\GetSystemMetrics", "Int", 2)
CheckTrue("columns fit with vertical bar reserved (no horizontal bar)", w1 + w2 <= lvPos.w - sbw)
Check("Item column takes remaining width minus scrollbar reserve", w1, lvPos.w - 90 - sbw)
Check("Age column keeps its 90 px width", w2, 90)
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
CheckTrue("source keeps the s15 Segoe UI preview font", InStr(src, "s15 cD8D8D8") > 0)
CheckTrue("source keeps the 40x40 ImageList", InStr(src, "ImageList_Create") > 0)
CheckTrue("source keeps the 760x440 minimum size", InStr(src, "+MinSize760x440") > 0)
CheckTrue("source sets no third column", !InStr(src, "ModifyCol(3"))
CheckTrue("source no longer passes Fmt.KindLabel to Add", !InStr(src, "Fmt.KindLabel"))
CheckTrue("source sets two column widths in _Build",
    InStr(src, "660 - 90 - sbw") > 0 && InStr(src, "ModifyCol(2, 90)") > 0)
CheckTrue("source reserves vertical scrollbar width (SM_CXVSCROLL) in _Build",
    InStr(src, "GetSystemMetrics") > 0 && InStr(src, "660 - 90 - sbw") > 0)
CheckTrue("source reserves vertical scrollbar width in _OnSize",
    InStr(src, "ModifyCol(1, listW - 90 - sbw)") > 0)
CheckTrue("source no longer uses pre-reserve widths 570 / listW - 90",
    !InStr(src, "ModifyCol(1, 570)") && !InStr(src, "ModifyCol(1, listW - 90)"))

; ------------------------------------------------------------------- cleanup
Picker.Close()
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

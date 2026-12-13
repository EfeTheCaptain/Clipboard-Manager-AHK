#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker.ahk
; Drives modules/picker.ahk against a DISPOSABLE database with synthetic rows.
;
; Safety: this test never reads or writes the clipboard, never opens history.db,
; and never pastes anywhere. It creates tests\t_picker.db, fills it with
; obviously fake rows, opens the real window on it, drives it, records what
; happened, then deletes the db.
;
; The window is really created and shown, so this needs an interactive desktop.
; It closes itself, so it can run unattended.
;
; Two AHK facts this test has to respect, both found by probing:
;   - assigning Edit.Value does NOT fire its Change event (only real typing and
;     WM_COMMAND/EN_CHANGE do), so the search path is driven with WM_COMMAND;
;   - Tab3.UseTab() chooses where new controls are created, it does not select a
;     tab, so tab switching goes through Picker.SelectTab().
;
; Output: tests\t_picker_results.txt plus tests\t_picker_timing.txt.
; Exit code 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_results.txt"
g_tim := A_ScriptDir . "\t_picker_timing.txt"
g_db  := A_ScriptDir . "\t_picker.db"
if FileExist(g_out)
    FileDelete(g_out)
if FileExist(g_tim)
    FileDelete(g_tim)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_picker_results.txt", "UTF-8")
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

; ------------------------------------------------------------- synthetic data
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

; 250 text items so paging has more than one page.
Loop 250 {
    n := A_Index
    text := "synthetic row " . n . "`nsecond line of " . n
    Cards.Add(text, "text", (Mod(n, 2) ? "notepad.exe" : "code.exe"), "Synthetic " . n)
}
; One of each other kind, at the top of the list.
linkId := Cards.Add("https://example.com/synthetic-link", "link", "chrome.exe", "Example page").id
codeId := Cards.Add("alpha {`n    beta;`n}", "code", "code.exe", "snippet.ahk").id
tableId := Cards.Add("a`tb`nc`td", "table", "excel.exe", "sheet").id
webId := Cards.Add("<p>web</p>", "web", "chrome.exe", "web page").id
img := Cards.Add("", "image", "mspaint.exe", "Untitled - Paint", Map("fp", "picker-img-0001", "image_path", "C:\synthetic\picker.png", "width", 640, "height", 480))
imgId := img.id
before := Cards.Counts()

; ------------------------------------------------------------------ open it
picked := {id: -1}
OnPick(id, focus := 0) {
    picked.id := id
}
res := Picker.Open(OnPick)
FileAppend(Format("open_ms={:.2f}`nrows_shown={}`ntotal={}`n", res.openMs, res.rows, res.total), g_tim, "UTF-8")

CheckTrue("already-open window reports its hwnd", Picker.gui.Hwnd != 0)
CheckTrue("window is visible", DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))
Check("first page holds one page of rows", res.rows, Picker.pageSize)
Check("reported total is every item", res.total, before.total)
CheckTrue("open reported a duration", res.openMs > 0)

; The list is visible next to the tab strip, not hidden behind it.
CheckTrue("list is visible", DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.lv.Hwnd))
CheckTrue("preview is visible", DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.preview.Hwnd))

; Tab titles must carry counts.
tabText := GetTabText(Picker.tabCtl.Hwnd, 0)
CheckTrue("All tab shows the total count", InStr(tabText, "(" before.total ")") > 0)

; The list was filled with labels, not raw text. Newest first: the image is last.
firstKind := Picker.lv.GetText(1, 1)
Check("newest item is the image", firstKind, "[IMAGE]")
Check("list row count equals rows loaded", Picker.lv.GetCount(), Picker.pageSize)

; --------------------------------------------------------------- search path
; Type into the search box the way the control reports typing: set the text,
; then post the EN_CHANGE notification the edit would send.
; Before this was a fixed Sleep(420) -- "longer than the 180 ms debounce" -- which
; is a guess about how long the message loop will take, not a wait for the result.
; Under load the debounce timer can fire late, so the assertion read Picker.total
; before _RefreshInner had run and saw the previous query's number. Wait for the
; window to agree with the query layer instead; the fixed sleep stays only as a
; backstop against a genuine hang turning a failure into an infinite loop.
WaitFor(pred, ms := 5000) {
    t0 := A_TickCount
    while (A_TickCount - t0 < ms) {
        if pred.Call()
            return true
        Sleep(20)
    }
    return false
}
TypeSearch(text) {
    Picker.search.Value := text
    cid := DllCall("user32.dll\GetDlgCtrlID", "Ptr", Picker.search.Hwnd, "Int")
    PostMessage(0x0111, (cid & 0xFFFF) | (0x0300 << 16), Picker.search.Hwnd, , "ahk_id " Picker.gui.Hwnd)
    want := Cards.SearchCount(text, "all", 0)
    WaitFor(() => Picker.total = want)
}
TypeSearch("synthetic row 7")
CheckTrue("search narrowed the result", Picker.total < 20 && Picker.total > 0)
Check("search total matches the query layer", Picker.total, Cards.SearchCount("synthetic row 7", "all", 0))

TypeSearch("no-such-text-anywhere")
Check("no match shows zero", Picker.total, 0)
Check("no match leaves no rows", Picker.lv.GetCount(), 0)

TypeSearch("")
Check("clearing search restores the total", Picker.total, before.total)

; --------------------------------------------------------------- tab switching
Picker.SelectTab(7)   ; Images
Check("images tab filters to images", Picker.total, 1)
Check("images tab shows the image row", Picker.lv.GetCount(), 1)
Check("images tab row is the image", Picker.lv.GetText(1, 1), "[IMAGE]")

Picker.SelectTab(3)   ; Links
Check("links tab filters to links", Picker.total, 1)
Check("links tab row is the link", Picker.lv.GetText(1, 1), "link")
Check("links tab kind label column", Picker.lv.GetText(1, 3) != "", true)

Picker.SelectTab(1)   ; All
Check("back to All restores the total", Picker.total, before.total)

; Tab counts must be independent of the selected tab.
CheckTrue("tab titles still show counts after switching", InStr(GetTabText(Picker.tabCtl.Hwnd, 6), "(1)") > 0)

; --------------------------------------------------------------- preview pane
Picker.SelectTab(7)
Picker._SelectRow(1)
Sleep(60)
CheckTrue("preview of an image names the file", InStr(Picker.preview.Value, "C:\synthetic\picker.png") > 0)

Picker.SelectTab(2)   ; Text
Picker._SelectRow(1)
Sleep(60)
CheckTrue("preview of text shows the stored text", InStr(Picker.preview.Value, "second line of") > 0)

Picker.SelectTab(1)
Sleep(40)

; ------------------------------------------------------------------- paging
Check("page one is full", Picker.loaded, Picker.pageSize)
Picker._Refresh(false)
Check("loading page two adds rows", Picker.loaded, Picker.pageSize * 2)
Check("control holds both pages", Picker.lv.GetCount(), Picker.pageSize * 2)
CheckTrue("loaded never exceeds the total", Picker.loaded <= Picker.total)
; Loading past the end must stop, not loop.
Loop 5
    Picker._Refresh(false)
Check("loading past the end stops at the total", Picker.loaded, Picker.total)
seen := Map()
dupes := 0
for _, id in Picker.rows {
    if seen.Has(id)
        dupes += 1
    seen[id] := true
}
Check("no row appears twice across pages", dupes, 0)
Check("every row is present exactly once", seen.Count, Picker.total)

; Hold the window with every row loaded so the memory sampler outside this
; script can observe the steady state instead of only the first paint.
Sleep(2000)

; --------------------------------------------------- keyboard and selection
Picker._SelectRow(1)
Picker._MoveSelection(3)
Check("moving down three selects row four", Picker._SelectedRow(), 4)
Picker._MoveSelection(-2)
Check("moving up two selects row two", Picker._SelectedRow(), 2)
Picker._SelectRow(999999)
Check("selection is clamped to the last loaded row", Picker._SelectedRow(), Picker.loaded)

; A real WM_KEYDOWN posted to the window must pick, not just the method.
Picker._SelectRow(2)
wantId := Picker.rows[2]
picked.id := -1
PostKey(Picker.gui.Hwnd, 0x0D)
Sleep(300)
Check("Enter delivered the picked id", picked.id, wantId)
CheckTrue("Enter hid the window", !DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd))

Picker.gui.Show()
Sleep(120)
Picker._Refresh(true)

; Enter must also work while the caret is in the search box (type, then Enter).
Picker.search.Focus()
Picker._SelectRow(3)
wantId2 := Picker.rows[3]
picked.id := -1
PostKey(Picker.search.Hwnd, 0x0D)
Sleep(300)
Check("Enter from the search box still picks", picked.id, wantId2)
Picker.gui.Show()
Sleep(100)
Picker._Refresh(true)

; Delete removes the focused card from db and list.
cntBefore := Cards.Counts().total
Picker._SelectRow(1)
delId := Picker.rows[1]
Picker._DeleteSelected()
Sleep(120)
Check("Del removed one card", Cards.Counts().total, cntBefore - 1)
CheckTrue("deleted card is gone", Cards.Full(delId) = 0)

; Ctrl+P pins.
Picker._SelectRow(1)
pinId := Picker.rows[1]
Picker._TogglePinSelected()
Sleep(80)
Check("pin toggles the card", Cards.Full(pinId)["pinned"], 1)
Check("pinned card sorts to row one", Picker.rows[1], pinId)
Picker._TogglePinSelected()
Check("unpin toggles back", Cards.Full(pinId)["pinned"], 0)

; Time narrowing through the real control path.
Picker.timeCtl.Value := 3   ; Last 7 days
Picker._OnFilterChanged()
Sleep(80)
Check("7 day filter matches the query layer",
    Picker.total, Cards.SearchCount("", "all", SQLiteTest._WallClockUs() - 7 * 86400 * 1000000))
CheckTrue("7 day filter keeps the synthetic rows", Picker.total > 0)

; A bound in the future must exclude everything.
Picker.sinceUs := SQLiteTest._WallClockUs() + 86400 * 1000000
Picker._Refresh(true)
Check("future time bound shows nothing", Picker.total, 0)
Check("future time bound leaves the list empty", Picker.lv.GetCount(), 0)

Picker.timeCtl.Value := 1
Picker._OnFilterChanged()
Sleep(60)
Check("Any time restores everything", Picker.total, Cards.Counts().total)

; ------------------------------------------------------- giving focus back
; After a pick the window is hidden, and the application the owner was typing in
; should get focus back or a paste has no target. The guard is a pure function,
; so the refusals can be checked without a real foreground window.
Check("no previous window is a refusal", Picker.CanRestoreFocus(0, 0).ok, false)
Check("no previous window says why", Picker.CanRestoreFocus(0, 0).reason, "no_previous_window")
Check("the window itself is not a target", Picker.CanRestoreFocus(1234, 1234).reason, "previous_is_self")

; A window that no longer exists must not be focused: SetForegroundWindow on a
; dead handle is a silent no-op, and the caller would think focus was restored.
Check("a gone window is refused", Picker.CanRestoreFocus(0x7FFF0000, 0).reason, "previous_window_gone")

; A real window belonging to another process is accepted. The desktop window is
; used because it always exists and is owned by the shell, not by this test.
desk := DllCall("user32.dll\GetDesktopWindow", "Ptr")
CheckTrue("the shell's desktop window is accepted", Picker.CanRestoreFocus(desk, Picker.gui ? Picker.gui.Hwnd : 0).ok)
Check("an accepted window reports the handle", Picker.CanRestoreFocus(desk, 0).hwnd, desk)

;----------------------------------------------------------- status wording; The line under the list must not claim a filter is hiding things when the
; history is simply empty. Checked as a pure function so it needs no window.
Check("an empty unfiltered history says there is none", Picker.StatusText(0, 0, false), "No history yet")
Check("an empty filtered list says nothing matches", Picker.StatusText(0, 0, true), "No items match")
Check("a full single page reports the total", Picker.StatusText(12, 12, false), "12 items")
Check("a partial page reports both numbers", Picker.StatusText(200, 5000, false), "200 of 5000 shown")

; --------------------------------------------------------------- auto-lock
; The window owns no vault key in this test, so the callback only records that it
; fired. The idle question itself is exercised with explicit ticks: the system's
; real idle time cannot be forced in a test.
lockCalls := 0
OnLock() {
    global lockCalls
    lockCalls += 1
}
Picker.lockMinutes := 5
Picker.onLock := OnLock
Picker.gui.Show()
Sleep(120)
CheckTrue("a short idle does not lock", !Picker._ShouldLockNow(DllCall("kernel32.dll\GetTickCount64", "Int64")))
; Hand ShouldLock explicit ticks: five minutes of idle passes a five minute
; threshold, and one minute does not.
CheckTrue("one minute idle does not pass a five minute threshold",
    !IdleTracker.ShouldLock(Picker.lockMinutes, 1000, 1000 + 60 * 1000))
CheckTrue("six minutes idle exceeds a five minute threshold",
    IdleTracker.ShouldLock(Picker.lockMinutes, 1, 6 * 60 * 1000 + 2))
Picker.lockMinutes := 0
CheckTrue("a zero threshold never locks", !Picker._ShouldLockNow())
Picker.lockMinutes := 5
; Hide it: a hidden window must not call the lock callback.
Picker.gui.Hide()
Sleep(80)
Picker._CheckIdle()
Check("a hidden window does not ask for a lock", lockCalls, 0)
Picker.gui.Show()
Sleep(80)
Picker.lockMinutes := 0
Picker._CheckIdle()
Check("a disabled lock does not ask for a lock", lockCalls, 0)

; The actual lock: on a visible window it hides the window and calls back once.
Picker.gui.Show()
Sleep(80)
locked1 := Picker.LockNow()
CheckTrue("locking a visible window reports that it acted", locked1)
Check("locking calls the caller exactly once", lockCalls, 1)
Check("the window is hidden after locking",
    DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd), 0)
locked2 := Picker.LockNow()
CheckTrue("locking an already hidden window reports nothing done", !locked2)
Check("an already hidden window does not call again", lockCalls, 1)

; ------------------------------------------------------------------- cleanup
Picker.Close()
SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

; ---------------------------------------------------------------- helpers
GetTabText(h, idx) {
    buf := Buffer(512, 0)
    item := Buffer(48, 0)
    NumPut("UInt", 0x0001, item, 0)
    NumPut("Ptr", buf.Ptr, item, 16)
    NumPut("Int", 255, item, 24)
    r := SendMessage(0x133C, idx, item.Ptr, , "ahk_id " h)   ; TCM_GETITEMW
    return r ? StrGet(buf.Ptr, "UTF-16") : ""
}

; Posts a key to a control so the window's WM_KEYDOWN path runs for real.
PostKey(hwnd, vk) {
    PostMessage(0x0100, vk, 0x001C0001, , "ahk_id " hwnd)
    PostMessage(0x0101, vk, 0xC01C0001, , "ahk_id " hwnd)
}


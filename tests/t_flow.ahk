#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_flow.ahk
; The product loop minus the paste: window -> picked card -> payload -> placed ->
; card used -> the window shows the new count.
;
; Why this test exists: modules/picker.ahk, modules/recall.ahk and
; modules/cards.ahk each pass their own tests, which proves the parts work and
; not that they fit. This drives the real window, lets it call back exactly as
; the product does, and checks that the callback's work is visible where the
; owner would look for it: the count on the row and the count on the tab.
;
; Safety: the clipboard is never read or written. The "writer" is a local
; function that records what it was handed. The database is disposable and
; synthetic. No history.db is opened.
;
; Output: tests\t_flow_results.txt. Exit code 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk
#Include %A_ScriptDir%\..\modules\recall.ahk

g_out := A_ScriptDir . "\t_flow_results.txt"
g_db  := A_ScriptDir . "\t_flow.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", g_out, "UTF-8")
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

wantText := "flow target text`r`nsecond line"
targetId := Cards.Add(wantText, "text", "notepad.exe", "Untitled").id
Cards.Add("https://example.com/flow", "link", "chrome.exe", "Example").id
imageRef := "vault:flow-img-0001"
imageId := Cards.Add("", "image", "mspaint.exe", "Untitled - Paint",
    Map("fp", "flow-img-0001", "image_path", imageRef, "width", 10, "height", 10)).id

; ------------------------------------------------------- the product callback
; This is the wiring the product needs: what happens after Enter. It is written
; here as a plain function because no entry point exists yet; the point is that
; the pieces compose, and that the composition is testable.
sent := []
FakeWriter(s) {
    sent.Push(s)
}
Recall.Arm(FakeWriter)

g_picked := 0
g_used := 0
OnPick(id, focus := 0) {
    global g_picked, g_used
    g_picked := id
    if !id
        return
    r := Recall.Place(Recall.Payload(id))
    if r.placed {
        Recall.MarkUsed(id)
        g_used += 1
    }
}

; ------------------------------------------------------------------- the window
res := Picker.Open(OnPick)
Sleep(120)
Check("the window opened", Picker.gui != 0, true)
Check("the window loaded every synthetic row", Picker.loaded, 3)

; Select the target card the way a user would: by its row position. The list is
; newest first, so the image is row 1, the link row 2 and the text row 3.
Check("row order is newest first", Picker.rows[3], targetId)
Picker._SelectRow(3)
Sleep(60)
Check("the preview shows the selected card's text",
    InStr(Picker.preview.Value, "flow target text") > 0, true)

; -------------------------------------------------------------- Enter the loop
; _OnPick is what Enter calls. Driving it directly keeps the test independent of
; keyboard focus, which is a different failure mode tested in t_picker.ahk.
Picker._OnPick()
Sleep(60)

Check("the callback received the selected id", g_picked, targetId)
Check("exactly one placement reached the writer", sent.Length, 1)
Check("the writer received the card's stored bytes", sent[1], wantText)
Check("the card was marked used once", g_used, 1)
Check("the window hid itself after picking",
    DllCall("user32.dll\IsWindowVisible", "Ptr", Picker.gui.Hwnd), 0)

; The bookkeeping must be visible in the window, not only in the database: the
; next open is what the owner reads.
full := Cards.Full(targetId)
Check("the used card now counts two copies", full["copy_count"], 2)

Picker.gui.Show()
Sleep(80)
Picker._Refresh(true)
r := RowOf(targetId)
CheckTrue("the used card moved to the top of the list", r = 1)
detail := Picker.lv.GetText(r, 3)
CheckTrue("the row shows the new count", InStr(detail, "x2") > 0)
CheckTrue("the tab title carries the same total",
    InStr(GetTabText(Picker.tabCtl.Hwnd, 0), "(3)") > 0)

; ------------------------------------------- an image with no image writer armed
; Here only the text writer is armed. A picture must be refused by name, so it is
; not counted as used and nothing is typed; t_recall proves the armed path.
imgRow := RowOf(imageId)
CheckTrue("the image is in the list", imgRow > 0)
Picker._SelectRow(imgRow)
Sleep(40)
g_used := 0
g_picked := 0
Picker._OnPick()
Sleep(60)
Check("picking an image still reports it", g_picked, imageId)
Check("an image with no image writer is not counted as used", g_used, 0)
Check("an image with no image writer adds nothing to the clipboard", sent.Length, 1)

; -------------------------------------- deleting a picture also deletes its bytes
; The window cannot know a vault picture is a sealed record with no file to name,
; so when the product supplies a payload deleter, Delete chooses by reference and
; the file fallback is skipped. This proves the seam, not the vault itself.
Picker._SelectRow(imgRow)
Sleep(40)
deletedRefs := []
FakePayloadDelete(ref) {
    global deletedRefs
    deletedRefs.Push(ref)
}
Picker.deletePayload := FakePayloadDelete
Picker._DeleteSelected()
Sleep(80)
Check("deleting a picture asks for its payload", deletedRefs.Length, 1)
Check("the payload request names the stored reference", deletedRefs[1], imageRef)
Check("the picture row is gone", Cards.Full(imageId), 0)
Picker.deletePayload := 0

; ------------------------------------------------- a deleted card, still selected
Cards.Delete(imageId)
Picker._Refresh(true)
Sleep(60)
Check("deleting outside the window shrinks the list", Picker.loaded, 2)

Picker.Close()
Recall.Disarm()

FileAppend(Format("PASS_COUNT={}`nFAIL_COUNT={}`n", g_pass, g_fail), g_out, "UTF-8")
if (g_fail = 0)
    FileAppend("ALL_ASSERTIONS_PASS`n", g_out, "UTF-8")
else
    FileAppend("ASSERTIONS_FAILED`n", g_out, "UTF-8")

SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)
ExitApp(g_fail = 0 ? 0 : 1)

; ---------------------------------------------------------------- helpers
; The list position of a card id, or 0. Looking the row up instead of assuming
; an order is what caught a real behaviour: marking a card used moves it to the
; top, because its time moved.
RowOf(id) {
    for i, rid in Picker.rows {
        if (rid = id)
            return i
    }
    return 0
}
; Reads a tab title the same way tests/t_picker.ahk does: TCITEMW with a text
; pointer at offset 16, TCM_GETITEMW (0x133C).
GetTabText(h, idx) {
    buf := Buffer(512, 0)
    item := Buffer(48, 0)
    NumPut("UInt", 0x0001, item, 0)
    NumPut("Ptr", buf.Ptr, item, 16)
    NumPut("Int", 255, item, 24)
    r := SendMessage(0x133C, idx, item.Ptr, , "ahk_id " h)
    return r ? StrGet(buf.Ptr, "UTF-16") : ""
}

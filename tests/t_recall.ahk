#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_recall.ahk
; Drives modules/recall.ahk against a DISPOSABLE database and a fake writer.
;
; Safety: this test never reads or writes the real clipboard, never opens
; history.db and never pastes anywhere. The "writer" it arms is a local function
; that records the string it was handed; nothing is placed on the clipboard.
;
; What is proven here:
;   - a picked text card produces exactly the bytes that were stored, not the
;     tidied form used for comparison;
;   - every refusal names itself and none of them write anything;
;   - placing is impossible until a writer is armed, and arming/disarming works;
;   - a used card gains one to its count and moves its time, without adding a
;     row and without touching its text, kind, pin or first-copied time.
;
; Output: tests/t_recall_results.txt. Exit code 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\recall.ahk

g_out := A_ScriptDir . "\t_recall_results.txt"
g_db  := A_ScriptDir . "\t_recall.db"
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

; The stored text deliberately differs from its tidy form: trailing blank lines
; and CRLF line endings are dropped for the fingerprint but must come back.
body := "line one`r`nline two`r`n`r`n"
textId := Cards.Add(body, "text", "notepad.exe", "Untitled").id
linkId := Cards.Add("https://example.com/x", "link", "chrome.exe", "Example").id
imageId := Cards.Add("", "image", "mspaint.exe", "Untitled - Paint",
    Map("fp", "recall-img-0001", "image_path", "C:\synthetic\recall.png", "width", 100, "height", 50)).id
noteId := Cards.Add("", "image", "mspaint.exe", "Huge - Paint",
    Map("fp", "recall-img-0002", "width", 9000, "height", 9000)).id
emptyId := Cards.Add("", "text", "unknown.exe", "").id

; ------------------------------------------------------------------- deciding
Check("a text card is decided as text", Recall.Decide(Cards.Full(textId)), "text")
Check("an image card is decided as image", Recall.Decide(Cards.Full(imageId)), "image")
Check("an image note is decided as image", Recall.Decide(Cards.Full(noteId)), "image")
Check("an empty text card is decided as empty", Recall.Decide(Cards.Full(emptyId)), "empty")
Check("a missing row is decided as gone", Recall.Decide(0), "gone")

; ------------------------------------------------------------------- payloads
pText := Recall.Payload(textId)
CheckTrue("a text payload is ok", pText.ok)
Check("a text payload carries the stored bytes", pText.text, body)
Check("a text payload reports no image", pText.imagePath, "")

pImage := Recall.Payload(imageId)
CheckTrue("an image payload is not ok", !pImage.ok)
Check("an image payload says why", pImage.status, "image")
Check("an image payload passes on the stored path", pImage.imagePath, "C:\synthetic\recall.png")
Check("an image payload carries no text", pImage.text, "")

pNote := Recall.Payload(noteId)
Check("an image note has no path to pass on", pNote.imagePath, "")

pGone := Recall.Payload(999999)
Check("a deleted card makes no payload", pGone.status, "gone")

; -------------------------------------------------------------- place refusals
; Nothing can reach the clipboard before a writer is armed.
Recall.Disarm()
r := Recall.Place(Recall.Payload(textId))
CheckTrue("placing is refused while unarmed", !r.placed)
Check("the unarmed refusal names itself", r.reason, "clipboard_not_armed")
Check("nothing was placed while unarmed", Recall.placed, 0)

; Armed, but the payload cannot be placed.
sent := []
FakeWriter(s) {
    sent.Push(s)
}
Recall.Arm(FakeWriter)

r := Recall.Place(Recall.Payload(imageId))
CheckTrue("an image is refused", !r.placed)
Check("the image refusal names itself", r.reason, "image_not_supported")
r := Recall.Place(Recall.Payload(emptyId))
Check("an empty card refusal names itself", r.reason, "empty_item")
r := Recall.Place(Recall.Payload(999999))
Check("a gone card refusal names itself", r.reason, "item_gone")
Check("no refusal reached the writer", sent.Length, 0)
Check("no refusal counted as placed", Recall.placed, 0)

; --------------------------------------------------------------- place a text
r := Recall.Place(Recall.Payload(linkId))
CheckTrue("a text payload is placed", r.placed)
Check("placed has no reason attached", r.reason, "")
Check("the writer received exactly one string", sent.Length, 1)
Check("the writer received the stored bytes", sent[1], "https://example.com/x")
Check("placing was counted", Recall.placed, 1)

r := Recall.Place(Recall.Payload(textId))
Check("the second placement carries multi-line bytes", sent[2], body)

Recall.Disarm()
r := Recall.Place(Recall.Payload(textId))
Check("disarming stops further placement", r.reason, "clipboard_not_armed")
Check("disarming did not forget earlier placements", Recall.placed, 2)

; -------------------------------------------------------------- bookkeeping
before := Cards.Full(textId)
rowsBefore := Cards.Counts().total
used := Recall.MarkUsed(textId)
CheckTrue("using a card reports an update", used.updated)
Check("using a card adds one to the count", used.count, before["copy_count"] + 1)
CheckTrue("using a card moves its time forward", used.timestamp > before["timestamp"])
Check("using a card adds no row", Cards.Counts().total, rowsBefore)

after := Cards.Full(textId)
Check("the bytes survive being used", after["text_content"], before["text_content"])
Check("the kind survives being used", after["kind"], before["kind"])
Check("the pin survives being used", after["pinned"], before["pinned"])
Check("the first-copied time survives being used", after["first_copied"], before["first_copied"])
Check("the fingerprint survives being used", after["fingerprint"], before["fingerprint"])

usedMissing := Recall.MarkUsed(999999)
CheckTrue("using a deleted card reports nothing done", !usedMissing.updated)

; Pinned cards must survive the same way; pin one and use it.
Cards.TogglePin(linkId)
pinBefore := Cards.Full(linkId)
Recall.MarkUsed(linkId)
pinAfter := Cards.Full(linkId)
Check("a pinned card stays pinned when used", pinAfter["pinned"], pinBefore["pinned"])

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

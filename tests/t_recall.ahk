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
CheckTrue("an image without an image writer is refused", !r.placed)
Check("the unarmed-image refusal names itself", r.reason, "image_not_armed")
r := Recall.Place(Recall.Payload(noteId))
CheckTrue("an image note is refused", !r.placed)
Check("an image note refusal names itself", r.reason, "image_note")
r := Recall.Place(Recall.Payload(emptyId))
Check("an empty card refusal names itself", r.reason, "empty_item")
r := Recall.Place(Recall.Payload(999999))
Check("a gone card refusal names itself", r.reason, "item_gone")
Check("no refusal reached the writer", sent.Length, 0)
Check("no refusal counted as placed", Recall.placed, 0)


; --------------------------------------------------------------- place a picture
; The loader and writer are stubs: no sidecar, no clipboard. What is proven is the
; decision order and that bytes (not a path) reach the writer.
loadedRefs := []
imgWrites := []
FakeLoader(ref) {
    global loadedRefs
    loadedRefs.Push(ref)
    if (ref = "C:\synthetic\recall.png")
        return {ok: true, png: Buffer(16, 7), len: 16}
    return {ok: false}
}
FakeImageWriter(png, len) {
    global imgWrites
    imgWrites.Push({size: png.Size, len: len, byte0: NumGet(png, 0, "UChar")})
}
Recall.ArmImages(FakeLoader, FakeImageWriter)
r := Recall.Place(Recall.Payload(imageId))
CheckTrue("an armed image is placed", r.placed)
Check("the image loader was asked for the stored path", loadedRefs.Length, 1)
Check("the loader was given the card's reference", loadedRefs[1], "C:\synthetic\recall.png")
Check("the image writer was called once", imgWrites.Length, 1)
Check("the image writer got the loaded bytes", imgWrites[1].len, 16)
Check("the image bytes reached the writer intact", imgWrites[1].byte0, 7)

; A note row has no reference, so the loader is never called for it.
before := loadedRefs.Length
r := Recall.Place(Recall.Payload(noteId))
Check("an image note is refused even when armed", r.reason, "image_note")
Check("a note never reaches the loader", loadedRefs.Length, before)

; A loader that cannot read the stored bytes is a distinct refusal.
BadLoader(ref) {
    return {ok: false}
}
Recall.ArmImages(BadLoader, FakeImageWriter)
r := Recall.Place(Recall.Payload(imageId))
Check("an unreadable picture names itself", r.reason, "image_unreadable")

; A loader (or a damaged sealed record) can throw instead of returning. A paste
; must not turn that into a dialog, so it is the same named refusal.
ThrowLoader(ref) {
    throw Error("synthetic damaged record")
}
Recall.ArmImages(ThrowLoader, FakeImageWriter)
r := Recall.Place(Recall.Payload(imageId))
Check("a loader that throws is a named refusal", r.reason, "image_unreadable")

; A writer that cannot reach the clipboard is also named, and is not counted.
ThrowWriter(png, len) {
    throw Error("synthetic clipboard refusal")
}
Recall.ArmImages(FakeLoader, ThrowWriter)
r := Recall.Place(Recall.Payload(imageId))
Check("a writer that throws is a named refusal", r.reason, "image_write_failed")

Recall.Disarm()
; Re-arm the text writer for the text-placement checks below; Disarm clears both.
Recall.Arm(FakeWriter)


r := Recall.Place(Recall.Payload(linkId))
CheckTrue("a text payload is placed", r.placed)
Check("placed has no reason attached", r.reason, "")
Check("the writer received exactly one string", sent.Length, 1)
Check("the writer received the stored bytes", sent[1], "https://example.com/x")
Check("placing was counted", Recall.placed, 2)  ; the picture above also counted

r := Recall.Place(Recall.Payload(textId))
Check("the second placement carries multi-line bytes", sent[2], body)

Recall.Disarm()
r := Recall.Place(Recall.Payload(textId))
Check("disarming stops further placement", r.reason, "clipboard_not_armed")
Check("disarming did not forget earlier placements", Recall.placed, 3)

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


; ------------------------------------------------------ rich writer result routing
; A code/diagram card goes to the rich writer when one is armed. PlaceBoth never
; throws: it RETURNS {placed, reason}. A rich write that reports failure must be
; refused, not counted as placed (otherwise the caller pastes stale clipboard).
codeId := Cards.Add("A---B`r`n|   |`r`n+---+", "code", "notepad.exe", "Diagram").id
codeSent := []
richSent := []
FakePlain(s) {
    global codeSent
    codeSent.Push(s)
}
FakeRichOk(s) {
    global richSent
    richSent.Push(s)
    return {placed: true, reason: ""}
}
FakeRichFail(s) {
    return {placed: false, reason: "open_clipboard_failed"}
}
Recall.Arm(FakePlain, FakeRichOk)
beforePlaced := Recall.placed
rc := Recall.Place(Recall.Payload(codeId))
CheckTrue("a code card is placed through the rich writer", rc.placed)
Check("the rich writer got the code text", richSent.Length, 1)
Check("the plain writer was not used for a code card", codeSent.Length, 0)
Check("a successful rich place counts once", Recall.placed, beforePlaced + 1)

Recall.Arm(FakePlain, FakeRichFail)
beforePlaced := Recall.placed
rcf := Recall.Place(Recall.Payload(codeId))
CheckTrue("a failed rich write is refused", !rcf.placed)
Check("the failed rich reason is passed through", rcf.reason, "open_clipboard_failed")
Check("a failed rich write does not count as placed", Recall.placed, beforePlaced)
Check("a failed rich write does not fall through to the plain writer", codeSent.Length, 0)
Recall.Arm(FakeWriter)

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

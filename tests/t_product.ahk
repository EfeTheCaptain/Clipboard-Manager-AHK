#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_product.ahk
; The safety decisions in modules/product.ahk: what the tool is allowed to do.
;
; Safety: no clipboard, no window, no database, no real history.db. The only
; files created are underscore-prefixed scratch files inside tests/, deleted at
; the end. The arming file under test is a copy in tests/, never the real one.
;
; What is proven:
;   - a missing, empty or unreadable arming file arms nothing;
;   - each word arms exactly its own capability;
;   - a typo is reported instead of quietly meaning "off";
;   - capture or paste without history is refused, not half-enabled;
;   - a database is only accepted if it exists and is not empty.
;
; Output: tests/t_product_results.txt.

#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\capture.ahk

g_out := A_ScriptDir . "\t_product_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    ; database.ahk throws plain strings in places, not Error objects, so this
    ; reporter must not assume .Message exists or it hides the real failure.
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    ExitApp(9)
}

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

JoinAll(arr) {
    s := ""
    for v in arr
        s .= (s = "" ? "" : "`n") . v
    return s
}

flag := A_ScriptDir . "\_product_armed.flag"
scratch := A_ScriptDir . "\_product_history.db"
for f in [flag, scratch]
    if FileExist(f)
        FileDelete(f)

WriteFlag(text) {
    global flag
    if FileExist(flag)
        FileDelete(flag)
    FileAppend(text, flag, "UTF-8")
}

; -------------------------------------------------------------- no flag at all
a := Product.ReadArming(flag)
Check("a missing arming file arms no history", a.armed["history"], false)
Check("a missing arming file arms no capture", a.armed["capture"], false)
Check("a missing arming file arms no paste", a.armed["paste"], false)
Check("a missing arming file is silent, not a problem", a.problems.Length, 0)

d := Product.Decide(Map("values", Map(), "problems", []), a)
Check("nothing armed means no history", d.history, false)
Check("nothing armed means no capture", d.capture, false)
Check("nothing armed means no paste", d.paste, false)
Check("nothing armed reports no problems", d.problems.Length, 0)

; -------------------------------------------------------------- one word
WriteFlag("history")
a := Product.ReadArming(flag)
Check("history alone arms history", a.armed["history"], true)
Check("history alone does not arm capture", a.armed["capture"], false)
Check("history alone does not arm paste", a.armed["paste"], false)

; -------------------------------------------------------------- all three
WriteFlag("history capture paste")
a := Product.ReadArming(flag)
Check("all words arm history", a.armed["history"], true)
Check("all words arm capture", a.armed["capture"], true)
Check("all words arm paste", a.armed["paste"], true)
d := Product.Decide(Map("values", Map(), "problems", []), a)
Check("all armed enables capture", d.capture, true)
Check("all armed enables paste", d.paste, true)

; Commas and mixed case are accepted; the file is meant to be hand-edited.
WriteFlag("History, CAPTURE")
a := Product.ReadArming(flag)
Check("a comma and mixed case still arm capture", a.armed["capture"], true)
Check("a comma still arms history", a.armed["history"], true)

; -------------------------------------------------------------- a typo
WriteFlag("paset")
a := Product.ReadArming(flag)
Check("a typo arms nothing", a.armed["paste"], false)
Check("a typo is reported once", a.problems.Length, 1)
CheckTrue("the report quotes the word", InStr(a.problems[1], "paset") > 0)

; -------------------------------------------------------------- half arming
WriteFlag("capture")
a := Product.ReadArming(flag)
d := Product.Decide(Map("values", Map(), "problems", []), a)
Check("capture without history is refused", d.capture, false)
CheckTrue("capture without history is explained", d.problems.Length >= 1)

WriteFlag("paste")
a := Product.ReadArming(flag)
d := Product.Decide(Map("values", Map(), "problems", []), a)
Check("paste without history is refused", d.paste, false)

; -------------------------------------------------------------- empty flag
WriteFlag("")
a := Product.ReadArming(flag)
Check("an empty arming file arms nothing", a.armed["history"], false)
Check("an empty arming file is not a problem", a.problems.Length, 0)

; The first line is the word list; later lines are for the owner's notes.
WriteFlag("history`nthis line is a note and must not arm capture")
a := Product.ReadArming(flag)
Check("only the first line is read for words", a.armed["capture"], false)
Check("the first line still arms history", a.armed["history"], true)

; A settings problem must reach the caller through Decide.
s := Map("values", Map(), "problems", ["No settings file; using defaults."])
WriteFlag("history")
a := Product.ReadArming(flag)
d := Product.Decide(s, a)
CheckTrue("a settings problem is passed on", d.problems.Length >= 1)

; -------------------------------------------------------------- the database
Check("a missing database is not opened", Product.CheckDatabase(scratch).ok, false)
Check("a missing database says why", Product.CheckDatabase(scratch).reason, "no_history")

; A missing history is only created when the caller says it may be. Without the
; flag the answer is no; with it, the answer is yes and the reason says so.
create := Product.CheckDatabase(scratch, true)
Check("a missing database may be created when allowed", create.ok, true)
Check("creating a database says it is new", create.reason, "create_new")
CheckTrue("deciding to create creates nothing yet", !FileExist(scratch))

; An existing file is opened either way; allowCreate must not change its answer.
FileAppend("x", scratch, "UTF-8")
Check("an existing file is accepted with create allowed", Product.CheckDatabase(scratch, true).ok, true)
if FileExist(scratch)
    FileDelete(scratch)

; A truly empty file, not one holding a byte-order mark: FileAppend("") still
; writes the BOM, which would be 3 bytes of content and pass the size check.
if FileExist(scratch)
    FileDelete(scratch)
fh := FileOpen(scratch, "w")
fh.Close()
Check("an empty file is not opened", Product.CheckDatabase(scratch).ok, false)
Check("an empty file says why", Product.CheckDatabase(scratch).reason, "empty_file")

FileAppend("x", scratch, "UTF-8")
sizeBefore := FileGetSize(scratch)
Check("a file with content is accepted", Product.CheckDatabase(scratch).ok, true)
Check("an accepted file has no reason", Product.CheckDatabase(scratch).reason, "")
Check("the accepted path is reported back", Product.CheckDatabase(scratch).path, scratch)
Check("checking a database does not resize it", FileGetSize(scratch), sizeBefore)

; -------------------------------------------------------------- intake
; The intake rule: text in, a card of the right kind out. A disposable database
; and synthetic strings only; nothing here reads the clipboard.
idb := A_ScriptDir . "\_product_intake.db"
for f in [idb, idb "-wal", idb "-shm"]
    if FileExist(f)
        FileDelete(f)
SQLiteTest.Init(idb)
Cards.EnsureSchema()

r := Product.IntakeText("hello there", "notepad.exe", "Untitled")
Check("intake stores a plain line", r.status, "inserted")
Check("intake labels a plain line text", r.kind, "text")
CheckTrue("intake returns an id", r.id > 0)

r := Product.IntakeText("https://example.com/one", "chrome.exe", "Example")
Check("intake labels a bare URL a link", r.kind, "link")

r := Product.IntakeText("a`t1`nb`t2", "excel.exe", "Book1")
Check("intake labels tab-aligned lines a table", r.kind, "table")

r := Product.IntakeText("if x {`n    y`n}`n    z", "code.exe", "main.ahk")
Check("intake labels indented lines code", r.kind, "code")

r := Product.IntakeText("just words", "chrome.exe", "Page", true)
Check("intake labels HTML-only content web", r.kind, "web")

r := Product.IntakeText("")
Check("intake skips empty text", r.status, "skipped_empty")

; The same text twice is the same card, so a repeated copy is not a new row.
first := Product.IntakeText("repeat me", "app.exe", "T")
second := Product.IntakeText("repeat me", "other.exe", "T2")
Check("a repeated copy refreshes", second.status, "refreshed")
Check("a repeated copy keeps the same id", second.id, first.id)

Cards.Delete(first.id)

; ------------------------------------------------------------ capture hand-off
; capture.ahk writes whatever it read through StoreCapturedText. With nothing
; set it falls back to the Stage 0 text insert; the product sets its own store
; function so a captured string gets a kind and the card columns. Proving the
; hook here means the entry point's one extra line is the only untested part.
;
; These functions are global because the auto-execute section is global in AHK
; v2: a nested function inside it is not a closure over these names.
global g_hookSeen := []

HookStore(text, hasHtml := false, hasSpreadsheet := false) {
    global g_hookSeen
    g_hookSeen.Push(text)
}
BoomStore(text, hasHtml := false, hasSpreadsheet := false) {
    throw Error("synthetic store failure")
}

global g_flagSeen := []

FlagStore(text, hasHtml := false, hasSpreadsheet := false) {
    global g_flagSeen
    g_flagSeen.Push([hasHtml, hasSpreadsheet])
}

; The hook itself: Capture.StoreWith replaces the store, and StoreCapturedText
; calls it with the text it was given. Driven directly, so no listener and no
; clipboard.
Capture.StoreWith(HookStore)
Check("a set store function is called", Capture.StoreCapturedText("hook 1"), "capture_stored")
Check("the store function got the text", g_hookSeen.Length, 1)
Check("the text arrived unchanged", g_hookSeen[1], "hook 1")

; The flags-only table path: HTML and spreadsheet format flags must reach the
; store hook untouched, and a plain call must keep both off. Synthetic text only.
Capture.StoreWith(FlagStore)
Check("a flagged store call is stored", Capture.StoreCapturedText("flag html", true, false), "capture_stored")
Check("a plain store call is stored", Capture.StoreCapturedText("flag none"), "capture_stored")
Check("the flag hook saw two calls", g_flagSeen.Length, 2)
Check("the html flag reached the store", g_flagSeen[1][1], true)
Check("the spreadsheet flag stayed off without the format", g_flagSeen[1][2], false)
Check("a plain call keeps the html flag off", g_flagSeen[2][1], false)
Check("a plain call keeps the spreadsheet flag off", g_flagSeen[2][2], false)
Capture.StoreWith(HookStore)

; Empty text is still skipped before the hook, so the hook cannot bypass it.
Check("empty text never reaches the store", Capture.StoreCapturedText(""), "capture_skipped_empty")
Check("the store was not called for empty text", g_hookSeen.Length, 1)

; A store that throws is reported as one status, not raised into the timer.
Capture.StoreWith(BoomStore)
Check("a failing store is a status, not a throw", Capture.StoreCapturedText("hook 2"), "capture_store_error")

; Back to the built-in path, which is what an untouched Stage 0 caller gets.
Capture.StoreWith(0)
Check("clearing the hook restores the built-in path", Capture.StoreCapturedText("hook 3"), "capture_stored_inserted")

SQLiteTest.Close()

; The missing-database guard comes before the hook: with no database open the
; store must not be reached at all.
Capture.StoreWith(HookStore)
Check("a missing database never reaches the store", Capture.StoreCapturedText("hook 4"), "capture_skipped_no_db")
Check("a missing database added nothing to the store", g_hookSeen.Length, 1)
Capture.StoreWith(0)

for f in [idb, idb "-wal", idb "-shm"]
    if FileExist(f)
        FileDelete(f)

; ------------------------------------------------------------ vault decision
; vault_file is the owner's switch to encrypted storage. An empty value means
; the plaintext path; a path means the encrypted store. The decision only names
; the file; opening it is modules/store.ahk's job, tested in t_store.ahk.
dv := Product.Decide(Map("values", Map("vault_file", ""), "problems", []), Map("armed", Map("history", true), "problems", []))
Check("no vault_file means the plaintext path", dv.vault.enabled, false)

dv := Product.Decide(Map("values", Map("vault_file", " history.cvault "), "problems", []), Map("armed", Map("history", true), "problems", []))
Check("a vault_file enables encrypted storage", dv.vault.enabled, true)
Check("the vault path is trimmed", dv.vault.file, "history.cvault")
Check("a vault file does not change whether history is armed", dv.history, true)

; Creation is allowed only when configured AND a non-empty PIN was supplied.
; An empty PIN would create a file anyone can open under the name "encrypted".
dvOff := Product.Decide(Map("values", Map("vault_file", ""), "problems", []), Map("armed", Map("history", true), "problems", []))
Check("creation is refused when no vault is configured", Product.VaultCreateAllowed(dvOff, "some pin").reason, "not_configured")
Check("creation is refused with an empty PIN", Product.VaultCreateAllowed(dv, "").reason, "empty_pin")
Check("creation is refused with a whitespace PIN", Product.VaultCreateAllowed(dv, "   ").reason, "empty_pin")
CheckTrue("creation is allowed with a configured file and a PIN", Product.VaultCreateAllowed(dv, "some pin").ok)

; -------------------------------------------------------------- the banner
dOff := Product.Decide(Map("values", Map(), "problems", []), Product.ReadArming(A_ScriptDir . "\_product_no_such.flag"))
b := Product.Banner(dOff, "armed.flag")
Check("the banner has at least one line", b.Length >= 1, true)
CheckTrue("the banner names history off", InStr(b[1], "history off") > 0)
CheckTrue("the banner says nothing was opened", InStr(JoinAll(b), "nothing was opened") > 0)
CheckTrue("the banner tells the owner the file to create", InStr(JoinAll(b), "armed.flag") > 0)

WriteFlag("history capture")
dOn := Product.Decide(Map("values", Map(), "problems", []), Product.ReadArming(flag))
b := Product.Banner(dOn, "armed.flag")
CheckTrue("an armed banner says history ON", InStr(b[1], "history ON") > 0)
CheckTrue("an armed banner says capture ON", InStr(b[1], "capture ON") > 0)
CheckTrue("an armed banner does not lecture", InStr(JoinAll(b), "nothing was opened") = 0)

; A problem must appear in the banner, not only in the decision.
dBad := Product.Decide(Map("values", Map(), "problems", ["No settings file."]), Map("armed", Map("history", true), "problems", []))
b := Product.Banner(dBad, "armed.flag")
CheckTrue("a problem reaches the banner", InStr(JoinAll(b), "! No settings file.") > 0)

; ------------------------------------------------------------ picture intake
; IntakeImage applies the size rule and writes bytes before the card exists.
; The save functions here are stubs: no file, no sidecar, no real bytes. The
; database was closed above, so a fresh disposable one is opened for this part.
pdb := A_ScriptDir . "\_product_picture.db"
for f in [pdb, pdb "-wal", pdb "-shm"]
    if FileExist(f)
        FileDelete(f)
SQLiteTest.Init(pdb)
Cards.EnsureSchema()
savedCalls := 0
SaveOk(png, len, fp) {
    global savedCalls
    savedCalls++
    return {ok: true, ref: "synthetic/pic.png"}
}
SaveFail(png, len, fp) {
    return {ok: false, ref: ""}
}
png := Buffer(64, 0)
NumPut("UChar", 0x89, png, 0)

; Under the limit: bytes stored first, then the card points at them.
r := Product.IntakeImage("pic-fp-0001", png, png.Size, 640, 480, "Paint.exe", "Untitled", 10, SaveOk)
Check("a small picture is inserted", r.status, "inserted")
Check("a small picture is not a note", r.note, false)
Check("a small picture reports its stored byte count", r.bytes, png.Size)
Check("a small picture called the writer once", savedCalls, 1)
Check("a small picture is labelled an image", Cards.Full(r.id)["kind"], "image")
Check("a small picture keeps the writer's path", Cards.Full(r.id)["image_path"], "synthetic/pic.png")
Check("a small picture keeps its width", Cards.Full(r.id)["image_w"], 640)

; Over the limit: a note row, no writer call, no path, no bytes.
before := savedCalls
r := Product.IntakeImage("pic-fp-0002", png, 11 * 1024 * 1024, 4000, 3000, "Paint.exe", "Huge", 10, SaveOk)
Check("an oversized picture is stored as a note", r.note, true)
Check("an oversized picture writes no bytes", r.bytes, 0)
Check("an oversized picture did not call the writer", savedCalls, before)
Check("an oversized note has no path", Cards.Full(r.id)["image_path"], "")
Check("an oversized note is still an image", Cards.Full(r.id)["kind"], "image")

; A writer failure must not create a card that points at nothing.
beforeTotal := Cards.Counts().total
r := Product.IntakeImage("pic-fp-0003", png, png.Size, 10, 10, "Paint.exe", "T", 10, SaveFail)
Check("a failed write is named", r.status, "image_save_failed")
Check("a failed write creates no card", Cards.Counts().total, beforeTotal)

; Empty input is refused before the writer is asked.
savedCalls := 0
r := Product.IntakeImage("", png, png.Size, 10, 10, "P", "T", 10, SaveOk)
Check("an empty fingerprint is refused", r.status, "skipped_image_empty")
Check("an empty picture never reaches the writer", savedCalls, 0)

; -------------------------------------------------------------- cleanup
SQLiteTest.Close()
for f in [pdb, pdb "-wal", pdb "-shm"]
    if FileExist(f)
        FileDelete(f)
if FileExist(flag)
    FileDelete(flag)
if FileExist(scratch)
    FileDelete(scratch)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

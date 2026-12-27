#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_cards.ahk
; Synthetic tests for modules/cards.ahk against a DISPOSABLE database created in
; this folder on every run. No clipboard, no window, no production history file.
;
; Requires sqlite3.dll next to this script (same build as the repo root copy;
; it is a local, git-ignored file).
;
; Run:  AutoHotkey64.exe tests\t_cards.ahk
; Writes tests\t_cards_results.txt; exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk

g_out := A_ScriptDir . "\t_cards_results.txt"
g_db  := A_ScriptDir . "\t_cards.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_cards_results.txt", "UTF-8")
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

; -------------------------------------------------------------- open the layer
SQLiteTest.Init(g_db)
rep1 := Cards.EnsureSchema()
cols := Cards._Columns()
CheckTrue("schema adds kind", cols.Has("kind"))
CheckTrue("schema adds source_app", cols.Has("source_app"))
CheckTrue("schema adds copy_count", cols.Has("copy_count"))
CheckTrue("schema adds pinned", cols.Has("pinned"))
CheckTrue("fresh db reports added columns", rep1.added.Length >= 10)

; Idempotent: a second call must not add anything or throw.
rep2 := Cards.EnsureSchema()
Check("schema is idempotent", rep2.added.Length, 0)

; Guard: a foreign items table must be refused, not altered.
SQLiteTest.Close()
foreign := A_ScriptDir . "\t_cards_foreign.db"
if FileExist(foreign)
    FileDelete(foreign)
SQLiteTest.Init(foreign)
SQLiteTest.Exec("CREATE TABLE items (id INTEGER PRIMARY KEY, bob TEXT)")
refused := ""
try {
    Cards.EnsureSchema()
} catch as e {
    refused := e.Message
}
CheckTrue("foreign table refused", InStr(refused, "refusing to alter") > 0)
SQLiteTest.Close()
if FileExist(foreign)
    FileDelete(foreign)

; Re-open the real test db.
SQLiteTest.Init(g_db)

; ------------------------------------------------------------------- inserting
r1 := Cards.Add("alpha beta", "text", "notepad.exe", "Untitled - Notepad")
Check("first add inserted", r1.status, "inserted")

; Same text, different trailing whitespace: tidy form makes it the SAME item.
r2 := Cards.Add("alpha beta`r`n", "text", "code.exe", "main.ahk")
Check("whitespace variant is a duplicate", r2.status, "refreshed")
Check("duplicate keeps one row", r2.id, r1.id)

; Stored bytes stay the ORIGINAL, not the tidy form.
stored := Cards.Full(r1.id)
Check("stored text is the original bytes", stored["text_content"], "alpha beta")
Check("duplicate increments copy_count", stored["copy_count"], 2)
Check("duplicate remembers newest source", stored["source_app"], "code.exe")

; Different inner spacing is a different item (spec: one extra space = new item).
r3 := Cards.Add("alpha  beta", "text")
Check("inner-space difference is a new item", r3.status, "inserted")

; Distinct kinds, plus an image row that has no text but a source app.
r4 := Cards.Add("https://Example.COM/path?utm_source=x", "link", "chrome.exe", "Page title")
r5 := Cards.Add("line one`nline two`nline three", "list")
r6 := Cards.Add("", "image", "mspaint.exe", "Untitled - Paint", Map("fp", "img-fp-0001", "image_path", "C:\synthetic\img.png", "width", 800, "height", 600))
Check("link added", r4.status, "inserted")
Check("image added", r6.status, "inserted")

; Two different pictures must stay two cards even though neither has text. This
; is the collapse the image fingerprint rule exists to prevent.
r7 := Cards.Add("", "image", "mspaint.exe", "Second - Paint", Map("fp", "img-fp-0002", "image_path", "C:\synthetic\img2.png", "width", 10, "height", 10))
Check("a second picture is a second card", r7.status, "inserted")
CheckTrue("the two pictures have different ids", r7.id != r6.id)

; An image with no fingerprint is refused instead of being given a false one.
threw := false
try Cards.Add("", "image", "mspaint.exe", "No fp")
catch
    threw := true
CheckTrue("an image without a picture fingerprint is refused", threw)

; An empty text card is its own kind, not a picture. It shares the empty-text
; fingerprint with every other empty card, which is why the kind is hashed in.
r8 := Cards.Add("", "text", "unknown.exe", "")
Check("empty text is a text card", r8.status = "inserted" || r8.status = "refreshed", true)
Check("empty text is not an image", Cards.Full(r8.id)["kind"], "text")

; ---------------------------------------------------------------------- counts
c := Cards.Counts()
Check("counts total", c.total, 7)
Check("counts text", c.byKind["text"], 3)
Check("counts link", c.byKind["link"], 1)
Check("counts list", c.byKind["list"], 1)
Check("counts image", c.byKind["image"], 2)

; ------------------------------------------------------------------------ page
page := Cards.Page("", "all", 0, 100)
Check("page returns kind, images included", page.Length, 7)
Check("page newest first", page[1]["id"], r8.id)
Check("page count equals total", page.Length, c.total)

Check("kind tab filters rows", Cards.Page("", "text", 0, 100).Length, 3)

; Pinned rows come first regardless of time.
Cards.TogglePin(r5.id)
page := Cards.Page("", "all", 0, 100)
Check("pinned sorts first", page[1]["id"], r5.id)
Check("pinned count is reported", page[1]["pinned"], 1)
Cards.TogglePin(r5.id)
page := Cards.Page("", "all", 0, 100)
Check("unpin restores time order", page[1]["id"], r8.id)

; Paging: two rows per page, no row repeats and no row is skipped.
seen := Map()
ok := true
Loop 4 {
    p := Cards.Page("", "all", (A_Index - 1) * 2, 2)
    if (p.Length > 2 || p.Length = 0)
        ok := false
    for _, row in p {
        if seen.Has(row["id"])
            ok := false
        seen[row["id"]] := true
    }
}
CheckTrue("paging covers every row exactly once", ok && seen.Count = 7)

; ---------------------------------------------------------------------- search
Check("search any word order", Cards.Page("three two one", "all", 0, 100).Length, 1)
Check("search ignores case", Cards.Page("ALPHA", "all", 0, 100).Length, 2)
Check("search matches words, not literal spacing", Cards.Page("alpha beta", "all", 0, 100).Length, 2)
Check("search finds link by host", Cards.Page("example.com", "all", 0, 100).Length, 1)
Check("search finds image by source app", Cards.Page("mspaint", "image", 0, 100).Length, 2)
Check("search finds image by window title", Cards.Page("paint", "image", 0, 100).Length, 2)
Check("the two pictures are distinguished by their own titles", Cards.Page("Second", "image", 0, 100).Length, 1)
Check("search with kind filter", Cards.Page("beta", "text", 0, 100).Length, 2)
Check("search with wrong kind is empty", Cards.Page("beta", "link", 0, 100).Length, 0)
Check("search no match is empty", Cards.Page("zzzznotpresent", "all", 0, 100).Length, 0)

; Punctuation that is not valid FTS5 syntax must not throw.
threw := ""
hits := 0
try {
    hits := Cards.Page("C++ / -x (unbalanced", "all", 0, 100).Length
} catch as e {
    threw := e.Message
}
Check("punctuation search does not throw", threw, "")
Check("punctuation search returns rows", hits, 0)

; Punctuation must also still FIND the row that contains it. The old test only
; proved "does not throw, matches nothing", which a query silently swallowed to
; zero rows would also pass. These are tokens a bare FTS5 MATCH rejects.
p1 := Cards.Add("see bug-report: src/app.ahk and a-b_c@example.com", "text").id
Check("a hyphenated word is found", Cards.Page("bug-report", "all", 0, 100).Length, 1)
Check("a colon-terminated word is found", Cards.Page("bug-report:", "all", 0, 100).Length, 1)
Check("a path fragment is found", Cards.Page("src/app.ahk", "all", 0, 100).Length, 1)
Check("an email-like token is found", Cards.Page("a-b_c@example.com", "all", 0, 100).Length, 1)
Check("a bracketed phrase is found", Cards.Page("bug-report: src/app.ahk", "all", 0, 100).Length, 1)
Check("the punctuated count agrees with the page", Cards.SearchCount("bug-report", "all"), 1)
Check("an operator-only query matches nothing", Cards.Page("- : ()", "all", 0, 100).Length, 0)
Cards.Delete(p1)
; Whole-word search (SPEC 17, 2026-12-27): query words must be whole tokens;
; punctuation around the token is fine; letter fragments and substrings never match.
b1 := Cards.Add("-burn in log", "text").id
b2 := Cards.Add("run burn* now", "text").id
b3 := Cards.Add("burn..", "text").id
b4 := Cards.Add("b u r n", "text").id
b5 := Cards.Add("only -urn here", "text").id
b6 := Cards.Add("burning wood", "text").id
b7 := Cards.Add("no match at all", "turnip.exe", "Turnip").id
Check("burn prefix finds -burn and burning", Cards.SearchCount("burn", "all"), 4)
Check("burn prefix excludes spaced letters", Cards.Page("burn", "all", 0, 100).Length, 4)
Check("whole word urn does not match Turnip app", Cards.SearchCount("urn", "all"), 1)
Check("whole word turnip matches app Turnip", Cards.SearchCount("turnip", "all"), 1)
CheckTrue("burn* token query finds star row", Cards.Page("burn*", "all", 0, 100).Length >= 1)
CheckTrue("burn.. token query finds rows", Cards.Page("burn..", "all", 0, 100).Length >= 1)
Check("meta: letters inside app name do not match", Cards.SearchCount("urnip", "all"), 0)
Check("whole word burning matches only burning", Cards.SearchCount("burning", "all"), 1)
b8 := Cards.Add("burn notes", "text", "tool.exe", "Report Tool").id
Check("word in text and other word in title matches", Cards.SearchCount("burn report", "all"), 1)
Check("title-only word matches metadata", Cards.SearchCount("report tool", "all"), 1)
Check("plural title word matches stem", Cards.SearchCount("tools", "all"), 1)
Check("title prefix word matches", Cards.SearchCount("tool", "all"), 1)
for bid in [b1, b2, b3, b4, b5, b6, b7, b8]
Cards.Delete(bid)

; SearchCount must agree with the rows it describes (same WHERE clause).
for q in ["alpha", "beta", "mspaint", "zzzznotpresent", ""] {
    Check("count matches page for [" q "]", Cards.SearchCount(q, "all"), Cards.Page(q, "all", 0, 1000).Length)
}
; -------------------------------------------- partial and plural words (SPEC 18)
H1 := Cards.Add("heretic", "text")
H2 := Cards.Add("heretics", "text")
Check("heret prefix finds both", Cards.SearchCount("heret", "all"), 2)
Check("heretic prefix finds both", Cards.SearchCount("heretic", "all"), 2)
Check("heretics stem finds both", Cards.SearchCount("heretics", "all"), 2)
Check("he prefix finds both", Cards.SearchCount("he", "all"), 2)
Check("her prefix finds both", Cards.SearchCount("her", "all"), 2)
Check("here prefix finds both", Cards.SearchCount("here", "all"), 2)
Check("hereti prefix finds both", Cards.SearchCount("hereti", "all"), 2)
Check("heretik finds nothing", Cards.SearchCount("heretik", "all"), 0)
Check("single letter finds nothing", Cards.SearchCount("h", "all"), 0)
Check("scattered itr finds nothing", Cards.SearchCount("itr", "all"), 0)
Check("scattered i t r finds nothing", Cards.SearchCount("i t r", "all"), 0)
Check("hitr finds nothing", Cards.SearchCount("hitr", "all"), 0)
Check("punctuation-only query does not throw", Cards.SearchCount("^^", "all"), 0)
hp := Cards.Page("heretic", "all", 0, 100)
Check("exact heretic ranks exact row first", hp.Length ? hp[1]["id"] : 0, H1.id)
Check("heretic page has both", hp.Length, 2)
hp := Cards.Page("heretics", "all", 0, 100)
Check("exact heretics ranks plural row first", hp.Length ? hp[1]["id"] : 0, H2.id)
hp := Cards.Page("heret", "all", 0, 100)
Check("prefix-only newest first", hp.Length ? hp[1]["id"] : 0, H2.id)
Check("heret count equals page length", Cards.SearchCount("heret", "all"), hp.Length)
Cards.TogglePin(H1.id)
hp := Cards.Page("heretics", "all", 0, 100)
Check("pinned partial still below exact", hp.Length ? hp[1]["id"] : 0, H2.id)
hp := Cards.Page("heret", "all", 0, 100)
Check("pin moves row up within score group", hp.Length ? hp[1]["id"] : 0, H1.id)
Cards.TogglePin(H1.id)
Cards.Delete(H1.id)
Cards.Delete(H2.id)

; ---------------------------------------------------------- time narrowing
nowUs := SQLiteTest._WallClockUs()
old := Cards.Add("time narrow old", "text")
SQLiteTest.Query("UPDATE items SET timestamp = ? WHERE id = ?", nowUs - 40 * 86400000000, old.id)
mid := Cards.Add("time narrow mid", "text")
SQLiteTest.Query("UPDATE items SET timestamp = ? WHERE id = ?", nowUs - 3 * 86400000000, mid.id)
Check("no time bound sees both", Cards.Page("time narrow", "all", 0, 10).Length, 2)
Check("7 day bound drops the old row", Cards.Page("time narrow", "all", 0, 10, nowUs - 7 * 86400000000).Length, 1)
Check("1 day bound drops both", Cards.Page("time narrow", "all", 0, 10, nowUs - 86400000000).Length, 0)
Check("time bound respected by count", Cards.SearchCount("time narrow", "all", nowUs - 7 * 86400000000), 1)
Check("time bound composes with kind", Cards.Page("time narrow", "text", 0, 10, nowUs - 7 * 86400000000).Length, 1)
Check("time bound composes with wrong kind", Cards.Page("time narrow", "link", 0, 10, nowUs - 7 * 86400000000).Length, 0)
for _, r in [old, mid]
    Cards.Delete(r.id)

; ---------------------------------------------------------------------- delete
del := Cards.Delete(r4.id)
Check("delete removes one row", del.deleted, 1)
Check("delete reports nothing for text row", del.payload, "")
Check("row is gone", Cards.Counts().total, 6)
Check("deleted row leaves the search index", Cards.Page("example.com", "all", 0, 100).Length, 0)

delImg := Cards.Delete(r6.id)
Check("delete returns image payload path", delImg.payload, "C:\synthetic\img.png")
Check("image is gone from counts", Cards.Counts().total, 5)

; --------------------------------------------------------- AddImage (pictures)
; AddImage is the one writer for a captured picture: fingerprint from the bytes,
; pixel size, byte size, and where the bytes live. It must not need a text value
; and must not hash the empty string.
ai := Cards.AddImage("img-fp-addimage-1", 1920, 1080, 48213, "C:\synthetic\shot.png", "ScreenClip.exe", "Snipping Tool")
Check("AddImage inserts a picture", ai.status, "inserted")
Check("AddImage returns an id", ai.id > 0, true)
af := Cards.Full(ai.id)
Check("AddImage labels the card an image", af["kind"], "image")
Check("AddImage records the pixel width", af["image_w"], 1920)
Check("AddImage records the pixel height", af["image_h"], 1080)
Check("AddImage records the byte size", af["size"], 48213)
Check("AddImage records where the bytes live", af["image_path"], "C:\synthetic\shot.png")
Check("AddImage keeps the source app", af["source_app"], "ScreenClip.exe")
CheckTrue("AddImage row text is a readable note", InStr(af["text_content"], "1920x1080") > 0)

; Same picture bytes again: same fingerprint, one row, refreshed count.
ai2 := Cards.AddImage("img-fp-addimage-1", 1920, 1080, 48213, "C:\synthetic\shot.png")
Check("a repeated picture refreshes, does not add", ai2.status, "refreshed")
Check("a repeated picture is the same row", ai2.id, ai.id)

; A different picture with identical dimensions is a different row: the
; fingerprint, not the size, is the identity.
ai3 := Cards.AddImage("img-fp-addimage-2", 1920, 1080, 51999, "C:\synthetic\shot2.png")
Check("an equal-size different picture is a new row", ai3.status, "inserted")
Check("two pictures with equal sizes stay distinct", ai3.id != ai.id, true)

threwImg := false
try Cards.AddImage("", 10, 10, 100, "C:\synthetic\nofp.png")
catch
    threwImg := true
CheckTrue("AddImage refuses a picture with no fingerprint", threwImg)
Check("kind count still names three images", Cards.Counts().byKind["image"], 3)

SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)








#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_search_vague.ahk
; Synthetic tests for vague (OR) search in modules/cards.ahk against a DISPOSABLE
; database created in this folder on every run. No clipboard, no window, no
; production history file.
;
; Requires sqlite3.dll next to this script (same build as the repo root copy;
; it is a local, git-ignored file).
;
; Run:  AutoHotkey64.exe tests\t_search_vague.ahk
; Writes tests\t_search_vague_results.txt; exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\product.ahk

g_out := A_ScriptDir . "\t_search_vague_results.txt"
g_db  := A_ScriptDir . "\t_search_vague.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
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
Cards.EnsureSchema()

; ------------------------------------------------------------------- seed data
; A contains both query words; B/C each contain one; D none; E has no text hit but
; its source_title carries a query word; L is a link row; I is an image row;
; Lst is a list row (3+ pure-text lines), so it must be in vague recall.
rA := Product.IntakeText("peculiar purple thing in garage", "notepad.exe", "Untitled")
rB := Product.IntakeText("purple thing", "notepad.exe", "B title")
rC := Product.IntakeText("garage door opener", "notepad.exe", "C title")
rD := Product.IntakeText("unrelated row", "notepad.exe", "D title")
rL := Product.IntakeText("https://example.com/vague", "chrome.exe", "Example")
rI := Cards.AddImage("img-fp-sv-1", 10, 10, 100, "C:\synthetic\sv.png", "mspaint.exe", "Paint")
rE := Product.IntakeText("something else entirely", "app.exe", "purple")
; List row: 3 pure-text lines under ~80 chars, so Kinds classifies it as 'list'.
rList := Product.IntakeText("milk`neggs`nrice", "notepad.exe", "shopping")

; -------------------------------------------------------------- exact sanity
; Exact mode keeps its AND semantics: only a row with BOTH words matches.
Check("exact count purple garage", Cards.SearchCount("purple garage", "all"), 1)
ep := Cards.Page("purple garage", "all", 0, 100)
Check("exact page first id", ep.Length ? ep[1]["id"] : 0, rA.id)
Check("exact empty page includes image", Cards.Page("", "all", 0, 100).Length, 8)
Check("exact no match", Cards.SearchCount("zzzznotpresent", "all"), 0)

; -------------------------------------------------------------- vague mode
; OR semantics: rows with either word match.
CheckTrue("vague count purple garage >= 3", Cards.SearchCountVague("purple garage", "", 0) >= 3)
Check("vague count purple garage", Cards.SearchCountVague("purple garage", "", 0), 4)

; Source title row is found even though its text has neither word.
vp := Cards.PageVague("purple garage", "", 0, 100)
foundE := false
for _, row in vp
    if (row["id"] = rE.id)
        foundE := true
CheckTrue("source-title row found in vague", foundE)

; Ranking: A (2 words) before B/C (1 word).
vpr := Cards.PageVague("purple garage", "", 0, 10)
Check("vague ranking first id", vpr.Length ? vpr[1]["id"] : 0, rA.id)

; -------------------------------------------------------------- kind restriction
; Empty kind includes every kind, images included.
Check("vague empty kind image", Cards.SearchCountVague("", "", 0), 8)
; Kind link returns only the link row.
Check("vague kind link count", Cards.SearchCountVague("", "link", 0), 1)
vpl := Cards.PageVague("", "link", 0, 10)
Check("vague kind link first id", vpl.Length ? vpl[1]["id"] : 0, rL.id)
; The list row is stored with kind 'list' and is included in vague recall.
Check("seeded list row kind", Cards.Full(rList.id)["kind"], "list")
vListRows := Cards.PageVague("", "", 0, 100)
foundList := false
for _, row in vListRows
    if (row["id"] = rList.id)
        foundList := true
CheckTrue("vague empty kind includes list row", foundList)
; Kind list returns only the list row.
Check("vague kind list count", Cards.SearchCountVague("", "list", 0), 1)
vplList := Cards.PageVague("", "list", 0, 10)
Check("vague kind list first id", vplList.Length ? vplList[1]["id"] : 0, rList.id)
; An image source word surfaces image row in vague mode too.
Check("vague includes image by source word", Cards.SearchCountVague("paint", "", 0), 1)

; -------------------------------------------------------------- time narrowing
nowUs := SQLiteTest._WallClockUs()
rF := Product.IntakeText("purple ancient", "notepad.exe", "F title")
SQLiteTest.Query("UPDATE items SET timestamp = ? WHERE id = ?", nowUs - 40 * 86400000000, rF.id)
Check("vague no time bound sees old purple row", Cards.SearchCountVague("purple", "", 0), 4)
Check("vague time bound drops old row", Cards.SearchCountVague("purple", "", nowUs - 7 * 86400000000), 3)

; -------------------------------------------------------------- page/count consistency
Check("vague count matches large page", Cards.SearchCountVague("", "", 0), Cards.PageVague("", "", 0, 1000).Length)
seen := Map()
ok := true
collected := 0
totalVague := Cards.SearchCountVague("", "", 0)
pages := (totalVague + 1) // 2
Loop pages {
    p := Cards.PageVague("", "", (A_Index - 1) * 2, 2)
    if (p.Length = 0 || p.Length > 2)
        ok := false
    for _, row in p {
        if seen.Has(row["id"])
            ok := false
        seen[row["id"]] := true
        collected += 1
    }
}
CheckTrue("vague paging covers all rows exactly once", ok && collected = totalVague && seen.Count = totalVague)

; -------------------------------------------------------------- empty needle
Check("empty vague = all rows", Cards.SearchCountVague("", "", 0), 9)
; -------------------------------------------------- whole-word in any-word mode
w1 := Product.IntakeText("-burn in log", "notepad.exe", "W1")
w2 := Product.IntakeText("run burn* now", "notepad.exe", "W2")
w3 := Product.IntakeText("b u r n", "notepad.exe", "W3")
w4 := Product.IntakeText("only -urn here", "notepad.exe", "W4")
Check("vague whole word burn count", Cards.SearchCountVague("burn", "", 0), 2)
Check("exact burn excludes spaced letters", Cards.SearchCount("burn", "", 0), 2)
Check("vague whole word urn count", Cards.SearchCountVague("urn", "", 0), 1)
Check("vague burn report count", Cards.SearchCountVague("burn report", "", 0), 2)
for wid in [w1.id, w2.id, w3.id, w4.id]
Cards.Delete(wid)

; -------------------------------------------------------------- cleanup
if (g_fail = 0) {
    SQLiteTest.Close()
    for f in [g_db, g_db "-wal", g_db "-shm"]
        if FileExist(f)
            FileDelete(f)
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ALL_ASSERTIONS_PASS")
    ExitApp(0)
} else {
    SQLiteTest.Close()
    Say("")
    Say("ARTIFACTS_LEFT: " g_db)
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ASSERTIONS_FAILED")
    ExitApp(1)
}

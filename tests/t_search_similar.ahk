#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_search_similar.ahk
; Synthetic tests for meaning-based (character-trigram) recall in modules/cards.ahk.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\product.ahk

g_out := A_ScriptDir . "\t_search_similar_results.txt"
g_db  := A_ScriptDir . "\t_search_similar.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line Chr(10), g_out, "UTF-8")
    ExitApp(9)
}

for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

g_pass := 0
g_fail := 0
Say(s) {
    global g_out
    FileAppend(s . Chr(10), g_out, "UTF-8")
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

SQLiteTest.Init(g_db)
Cards.EnsureSchema()

rA := Product.IntakeText("peculiar purple thing in garage", "notepad.exe", "Untitled")
rB := Product.IntakeText("purple thing", "notepad.exe", "B title")
rC := Product.IntakeText("garage door opener", "notepad.exe", "C title")
rD := Product.IntakeText("unrelated row", "notepad.exe", "D note") ; title avoids trigram overlap test queries
rI := Cards.AddImage("img-fp-ss-1", 10, 10, 100, "C:\synthetic\ss.png", "mspaint.exe", "Paint")
rList := Product.IntakeText("milk`neggs`nrice", "notepad.exe", "shopping")
rTR1 := Product.IntakeText("kitaplar masada duruyor", "notepad.exe", "TR1 title")
tr2text := "kap" Chr(0x131) "y" Chr(0x131) " " "a" Chr(0xE7) "ar m" Chr(0x131) "s" Chr(0x131) "n"
rTR2 := Product.IntakeText(tr2text, "notepad.exe", "TR2 title")

; (1) truncated query ranks A first; contains B,C; D absent
sp := Cards.PageSimilar("purple garag", "", 0, 100)
Check("similar first id purple garag", sp.Length ? sp[1]["id"] : 0, rA.id)
ids := Map()
for _, row in sp
    ids[row["id"]] := true
CheckTrue("similar contains B", ids.Has(rB.id))
CheckTrue("similar contains C", ids.Has(rC.id))
CheckTrue("similar excludes D", !ids.Has(rD.id))

; (2) count = page length
Check("similar count eq page", Cards.SearchCountSimilar("purple garag", "", 0), Cards.PageSimilar("purple garag", "", 0, 1000).Length)

; (3) paging covers all kept rows exactly once
totalSim := Cards.SearchCountSimilar("purple garag", "", 0)
seen := Map()
ok := true
collected := 0
pages := (totalSim + 1) // 2
Loop pages {
    p := Cards.PageSimilar("purple garag", "", (A_Index - 1) * 2, 2, 0)
    if (p.Length = 0 || p.Length > 2)
        ok := false
    for _, row in p {
        if seen.Has(row["id"])
            ok := false
        seen[row["id"]] := true
        collected += 1
    }
}
CheckTrue("similar paging exact", ok && collected = totalSim && seen.Count = totalSim)

; (4) TR contrast: exact 0, similar contains TR1
Check("exact kitap masa count", Cards.SearchCount("kitap masa", "all"), 0)
spTR := Cards.PageSimilar("kitap masa", "", 0, 100)
foundTR1 := false
for _, row in spTR
    if (row["id"] = rTR1.id)
        foundTR1 := true
CheckTrue("similar contains TR1", foundTR1)

; (5) folded Turkish: kapi acar contains TR2
spTR2 := Cards.PageSimilar("kapi acar", "", 0, 100)
foundTR2 := false
for _, row in spTR2
    if (row["id"] = rTR2.id)
        foundTR2 := true
CheckTrue("similar contains TR2 folded", foundTR2)

; (6) list row: milk egg matches eggs
spList := Cards.PageSimilar("milk egg", "", 0, 100)
foundList := false
for _, row in spList
    if (row["id"] = rList.id)
        foundList := true
CheckTrue("similar contains list row", foundList)
CheckTrue("similar list count >=1", Cards.SearchCountSimilar("milk egg", "list", 0) >= 1)

; (7) image included in all-kind pool
Check("similar paint count finds image", Cards.SearchCountSimilar("paint", "", 0), 1)

; (8) empty needle: count equality, image present
Check("empty similar count eq", Cards.SearchCountSimilar("", "", 0), Cards.PageSimilar("", "", 0, 1000).Length)
foundImg := false
for _, row in Cards.PageSimilar("", "", 0, 1000)
    if (row["id"] = rI.id)
        foundImg := true
CheckTrue("empty similar includes image", foundImg)

; (9) time bound drops TR1
nowUs := SQLiteTest._WallClockUs()
SQLiteTest.Query("UPDATE items SET timestamp = ? WHERE id = ?", nowUs - 40 * 86400000000, rTR1.id)
Check("similar time bound drops TR1", Cards.SearchCountSimilar("kitap masa", "", nowUs - 7 * 86400000000), 0)

; (10) exact/vague regression spot-check
Check("exact purple garage still 1", Cards.SearchCount("purple garage", "all"), 1)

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

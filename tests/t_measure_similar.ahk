#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_measure_similar.ahk
; Disposable performance/memory probe for meaning-based recall.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\product.ahk

g_out := A_ScriptDir . "\t_measure_similar_results.txt"
g_db  := A_ScriptDir . "\t_measure_similar.db"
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

words := StrSplit("apple banana cherry date elderberry fig grape honey ice jam kiwi lemon mango nectarine olive peach quince raspberry strawberry tomato umbrella vanilla walnut xylophone yogurt zucchini purple garage milk egg rice door opener table chair lamp book pen paper cup plate fork spoon knife bowl", " ")
titles := ["Alpha", "Beta", "Gamma", "Delta"]

SQLiteTest.Init(g_db)
Cards.EnsureSchema()

FileAppend("READY_P0" . Chr(10), g_out, "UTF-8")
Sleep(20000)

Loop 20000 {
    i := A_Index
    if (Mod(i, 20) = 0) {
        if (Mod(i, 40) = 0)
            text := "kitaplar masada duruyor item" i
        else
            text := "kap" Chr(0x131) "y" Chr(0x131) " a" Chr(0xE7) "ar m" Chr(0x131) "s" Chr(0x131) "n item" i
    } else {
        w1 := words[Mod(i * 7, words.Length) + 1]
        w2 := words[Mod(i * 13, words.Length) + 1]
        w3 := words[Mod(i * 19, words.Length) + 1]
        text := w1 " " w2 " " w3 " item" i
    }
    title := titles[Mod(i, titles.Length) + 1]
    Product.IntakeText(text, "notepad.exe", title)
}

dummy := Cards.PageSimilar("purple garag", "", 0, 50)
dummy := Cards.PageSimilar("kitap masa", "", 0, 50)
dummy := Cards.PageSimilar("kapi acar", "", 0, 50)
dummy := Cards.PageSimilar("milk egg", "", 0, 50)
dummy := Cards.SearchCountVague("milk egg", "", 0)
dummy := Cards.SearchCount("purple garage", "all")

FileAppend("READY_P1 rows=" . Cards.SearchCount("", "all") . Chr(10), g_out, "UTF-8")
Sleep(60000)
ExitApp(0)

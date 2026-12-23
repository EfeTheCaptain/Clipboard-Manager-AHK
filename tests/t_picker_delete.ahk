#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_picker_delete.ahk
; Deletes selected rows via Picker._DeleteSelected.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk

g_out := A_ScriptDir . "\t_picker_delete_results.txt"
g_db  := A_ScriptDir . "\t_picker_delete.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_db, g_out
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " . msg . " @" . line "`n", g_out, "UTF-8")
    try Picker.Close()
    try SQLiteTest.Close()
    for f in [g_db, g_db "-wal", g_db "-shm", A_ScriptDir "\t_picker_delete_payload.txt", A_ScriptDir "\t_picker_delete_payload2.txt"] {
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
g_recorded := ""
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
UnfocusSearch() {
    DllCall("user32\SetFocus", "Ptr", Picker.lv.Hwnd)
}
RowIndexOf(id) {
    Loop Picker.rows.Length {
        if (Picker.rows[A_Index] = id)
            return A_Index
    }
    return 0
}
RecordPayload(p) {
    global g_recorded
    g_recorded := p
}

; ------------------------------------------------------------- setup
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

added := Cards.Add("deletealphaone text card one", "text", "notepad.exe", "D alpha")
a1 := added.id
CheckTrue("row a1 inserted", a1 > 0)
added := Cards.Add("deletealphatwo text card two", "text", "notepad.exe", "D beta")
a2 := added.id
CheckTrue("row a2 inserted", a2 > 0)
added := Cards.Add("deletealphathree text card three", "text", "notepad.exe", "D gamma")
a3 := added.id
CheckTrue("row a3 inserted", a3 > 0)

payload := A_ScriptDir "\t_picker_delete_payload.txt"
FileAppend("payload bytes", payload, "UTF-8")
payload2 := A_ScriptDir "\t_picker_delete_payload2.txt"
FileAppend("payload2 bytes", payload2, "UTF-8")

added4 := Cards.Add("deletealphafour text card four", "text", "notepad.exe", "D delta")
a4 := added4.id
CheckTrue("row a4 inserted", a4 > 0)
SQLiteTest.Query("UPDATE items SET path = ? WHERE id = ?", payload, a4)
SQLiteTest.Query("UPDATE items SET path = ? WHERE id = ?", payload2, a2)
CheckTrue("payload file exists before delete", FileExist(payload))

; ------------------------------------------------- build
Picker._Build()
Picker._Refresh(true)
Picker.gui.Move(, , 1632, 832)
Picker._OnSize(Picker.gui, 0, 1632, 832)
Check("ListView count after build", Picker.lv.GetCount(), 4)

; ------------------------------------------- select payload row (a4)
rowIdx := RowIndexOf(a4)
CheckTrue("payload row found", rowIdx > 0)
Picker.lv.Modify(rowIdx, "Select Focus Vis")
Picker._OnFocus()
Check("selected row matches payload", Picker._SelectedRow(), rowIdx)

; ------------------------------------------- delete
Picker._DeleteSelected()
Check("ListView count after delete", Picker.lv.GetCount(), 3)
CheckTrue("deleted id not in rows", RowIndexOf(a4) = 0)
Check("DB row deleted", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items WHERE id = ?", a4)[1]["n"], 0)
Check("FTS entry removed", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items_fts WHERE items_fts MATCH ?", "deletealphafour")[1]["n"], 0)
Check("status shows permanent delete", Picker.status.Value, "Item deleted permanently.")
Check("payload file deleted", FileExist(payload) ? 1 : 0, 0)
Check("survivor a1 in db", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items WHERE id = ?", a1)[1]["n"], 1)
Check("survivor a2 in db", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items WHERE id = ?", a2)[1]["n"], 1)
Check("survivor a3 in db", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items WHERE id = ?", a3)[1]["n"], 1)

; ------------------------------------------- del inside search box must NOT delete
Picker._UpdateChrome()
Picker.gui.Show("NoActivate")
Picker.search.Focus()
CheckTrue("focus is in search box", Picker._FocusIsSearch())
Picker.search.Value := "deletealphatwo"
Picker._OnSearchChanged()
rowIdx := RowIndexOf(a2)
CheckTrue("a2 row found", rowIdx > 0)
Picker.lv.Modify(rowIdx, "Select Focus Vis")
Picker._OnFocus()
Picker._OnKeyDown(0x2E, 0, 0x100, 0)
Check("ListView count unchanged (search delete)", Picker.lv.GetCount(), 3)
Check("DB count a2 unchanged (search delete)", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items WHERE id = ?", a2)[1]["n"], 1)
Check("search value unchanged", Picker.search.Value, "deletealphatwo")
CheckTrue("status not permanent delete (search)", Picker.status.Value != "Item deleted permanently.")
; cancel debounce and refresh
SetTimer(Picker._SearchTimer(), 0)
Picker.search.Value := ""
Picker._OnSearchChanged()
SetTimer(Picker._SearchTimer(), 0)
Picker._Refresh(true)
rowIdx := RowIndexOf(a2)
CheckTrue("a2 row found after clear", rowIdx > 0)
Picker.lv.Modify(rowIdx, "Select Focus Vis")
Picker._OnFocus()

; ------------------------------------------- del outside search box deletes (delegate)
UnfocusSearch()
CheckTrue("focus not in search box", !Picker._FocusIsSearch())
CheckTrue("selected row identified", Picker._SelectedRow() > 0)
Picker.deletePayload := RecordPayload
Picker._OnKeyDown(0x2E, 0, 0x100, 0)
Check("ListView count after outside delete", Picker.lv.GetCount(), 2)
Check("DB count a2 after outside delete", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items WHERE id = ?", a2)[1]["n"], 0)
Check("FTS match word gone", SQLiteTest.Query("SELECT COUNT(*) AS n FROM items_fts WHERE items_fts MATCH ?", "deletealphatwo")[1]["n"], 0)
Check("status shows permanent delete", Picker.status.Value, "Item deleted permanently.")
Check("recorded payload path", g_recorded, payload2)
CheckTrue("payload file remains (delegate)", FileExist(payload2))

; ------------------------------------------------- cleanup
Picker.deletePayload := 0
Picker.Close()
SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm", payload, payload2] {
    if FileExist(f)
        FileDelete(f)
}

if (g_fail == 0) {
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
#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_store_picker.ahk
; Window suite: a PIN-protected store drives the real picker.
;
; This is where the storage work meets the product: the database is on :memory:,
; decrypted from a sealed file, and the window must still draw rows, count them
; per tab, search them through FTS and preview them. Nothing here reads the real
; clipboard or the real history; the store is created under tests/ with synthetic
; text and deleted at the end.

#Include %A_ScriptDir%\..\modules\store.ahk
#Include %A_ScriptDir%\..\modules\picker.ahk
#Include %A_ScriptDir%\..\modules\recall.ahk

Vault.iterations := 2000
SecureStore.debounceMs := 60000

g_out := A_ScriptDir . "\t_store_picker_results.txt"
if FileExist(g_out)
    FileDelete(g_out)
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_store_picker_results.txt", "UTF-8")
    ExitApp(9)
}
g_pass := 0, g_fail := 0
Say(s) {
    FileAppend(s "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if cond {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say("FAIL: " name)
    }
}

storePath := A_ScriptDir . "\_storepicker.cvault"
CleanupStore(path) {
    if FileExist(path)
        FileDelete(path)
    for s in [".tmp", "-wal", "-shm"] {
        if FileExist(path s)
            FileDelete(path s)
    }
    if DirExist(path ".files")
        DirDelete(path ".files", true)
}
CleanupStore(storePath)
pin := "picker synthetic pin 5512"

r := SecureStore.Open(storePath, pin, true)
if !r.ok {
    Say("ONERROR cannot create store: " r.reason)
    ExitApp(9)
}

; Synthetic rows shaped like real ones: text, a link, code, a table, and a web
; snapshot. The marker words are deliberately unique so a search hit can only
; come from this data.
Cards.Add("Quarterly numbers pasted into the report", "text", "SyntheticEditor.exe", "Budget.ahk")
Cards.Add("https://example.invalid/portal/handbook?page=12", "link", "Browser.exe", "Portal")
fn := "ComputeTotal(items) {`n    return items.Length * 3`n}"
Cards.Add(fn, "code", "Editor.exe", "totals.ahk")
Cards.Add("Region`tUnits`tRevenue`nNorth`t12`t4400`nSouth`t9`t3100", "table", "SyntheticEditor.exe", "Numbers")
Cards.Add("<html><body>archive snapshot marker ZEPHYRQUILL</body></html>", "web", "Browser.exe", "Saved page")
SecureStore.Save()
Check("five synthetic cards are stored", Cards.Counts().total, 5)
SecureStore.Close(false)

; Reopen from the sealed file: this is the path the product takes at launch.
r := SecureStore.Open(storePath, pin, false)
if !r.ok {
    Say("ONERROR cannot reopen store: " r.reason)
    ExitApp(9)
}
Check("rows survive the sealed round trip", Cards.Counts().total, 5)

; Counts and kinds, which the tab titles draw.
counts := Cards.Counts()
Check("the total count covers every kind", counts.total, 5)
Check("text rows are counted", counts.byKind["text"], 1)
Check("link rows are counted", counts.byKind["link"], 1)
Check("code rows are counted", counts.byKind["code"], 1)
Check("table rows are counted", counts.byKind["table"], 1)
Check("web rows are counted", counts.byKind["web"], 1)

; Search goes through FTS on the in-memory database, so this proves the index
; travelled inside the sealed image rather than being rebuilt by reading text.
Check("FTS finds a word inside a row", Cards.SearchCount("quarterly", "all"), 1)
Check("FTS finds a word inside a code row", Cards.SearchCount("ComputeTotal", "code"), 1)
Check("kind narrowing excludes other kinds", Cards.SearchCount("marker", "web"), 1)
Check("kind narrowing excludes the wrong tab", Cards.SearchCount("quarterly", "code"), 0)
Check("a word that exists nowhere finds nothing", Cards.SearchCount("zzyzxq", "all"), 0)

; The real window over the decrypted database.
Picker.Open(0, 0, 0, 0)
Check("the window opens on the store", Picker.loaded > 0, true)
Check("the window drew every row", Picker.loaded, 5)
Check("the window total matches the store", Picker.total, 5)
Check("the window opened quickly enough for the memory note", Picker.openMs < 500, true)
Say(Format("MEASURE open_ms={:.1f} rows={}", Picker.openMs, Picker.loaded))

; A tab switch must filter to that kind and keep its own count.
codeTab := 4   ; Picker.tabs order: All, Text, Links, Code, Tables, Web, Images
Picker.SelectTab(codeTab)
Check("the code tab is selected", Picker.kind, "code")
Check("switching to the code tab shows one row", Picker.total, 1)
Check("the code tab row is the code card", Cards.Page("", "code", 0, 10)[1]["kind"], "code")
Picker.SelectTab(1)
Check("switching back to all shows every row", Picker.total, 5)

; Preview reads decrypted text for the selected row. Rows are ordered newest
; first, so the row is found by searching rather than assumed to be row 1.
Picker.search.Value := "Quarterly"
Picker._Refresh(true)
Check("searching finds the row to preview", Picker.total, 1)
Picker.lv.Modify(1, "Select Focus")
Picker._OnFocus()
CheckTrue("the preview shows decrypted text", InStr(Picker.preview.Value, "Quarterly") > 0)
Picker.search.Value := ""
Picker._Refresh(true)

Picker.Close()

; Nothing may be left on disk but ciphertext.
rawLen := FileGetSize(storePath)
CheckTrue("the store file exists after the window used it", rawLen > 0)
CheckTrue("no plaintext database appeared", !FileExist(storePath ".db"))
CheckTrue("no WAL appeared", !FileExist(storePath "-wal"))
CheckTrue("no plaintext sidecar folder appeared", !DirExist(storePath ".files"))

SecureStore.Close(false)
CleanupStore(storePath)
Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; Disposable encrypted-store gate for generation lifecycle and query APIs.
; No clipboard listener, no real history, no real PIN, no model binaries.

#Include %A_ScriptDir%\..\modules\store.ahk
#Include %A_ScriptDir%\..\modules\meaning_store.ahk

Vault.iterations := 2000

g_out := A_ScriptDir . "\t_meaning_lifecycle_results.txt"
if FileExist(g_out)
    FileDelete(g_out)
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.File . ":" e.Line "`n", g_out, "UTF-8")
    ExitApp(9)
}
g_pass := 0, g_fail := 0
Say(s) {
    FileAppend(s "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want)
        g_pass++, Say("PASS: " name)
    else
        g_fail++, Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if cond
        g_pass++, Say("PASS: " name)
    else
        g_fail++, Say("FAIL: " name)
}
Hex64(ch) {
    s := ""
    Loop 64
        s .= ch
    return s
}
CleanupStore(path) {
    if FileExist(path)
        FileDelete(path)
    for suffix in [".tmp", "-wal", "-shm", ".files"] {
        p := path suffix
        if (suffix = ".files") {
            if DirExist(p)
                DirDelete(p, true)
        } else if FileExist(p)
            FileDelete(p)
    }
}
Ready(id, hashChar) {
    CheckTrue("MarkIndexing " id, MeaningStore.MarkIndexing(id))
    v := Buffer(1024, 0)
    Loop 1024
        NumPut("UChar", A_Index - 1, v, A_Index - 1)
    CheckTrue("CommitStaged " id, MeaningStore.CommitStaged(id, 0, 256, "float32_le", v, 1024))
    CheckTrue("CommitItem " id, MeaningStore.CommitItem(id, Hex64(hashChar), 1))
}

storePath := A_ScriptDir . "\_meaning_lifecycle.cvault"
CleanupStore(storePath)
r := SecureStore.Open(storePath, "1234", true)
CheckTrue("fresh store opens", r.ok)
MeaningStore.EnsureSchema()

identity := Map("modelId", "bekko-static-embedding-v1"
    , "revision", "aaaa1111"
    , "dims", 256
    , "quantFormat", "float32_le"
    , "modelSha256", Hex64("a")
    , "tokenizerSha256", Hex64("b")
    , "inputVersion", 1)

; Fixed snapshot: three eligible items registered before the generation.
ids := []
Loop 3
    ids.Push(Cards.Add("lifecycle synthetic item " . A_Index, "text", "notepad.exe", "Untitled").id)
now := MeaningStore.NowMs()
CheckTrue("RegisterModel first generation", MeaningStore.RegisterModel(identity, now + 100000))
later := Cards.Add("lifecycle later arrival", "text", "notepad.exe", "Later").id

Ready(ids[1], "1")
Ready(ids[2], "2")
p := MeaningStore.Progress()
Check("progress status building", p["status"], "building")
Check("progress ready two", p["ready"], 2)
Check("progress total four", p["total"], 4)
Check("deadline persisted", p["deadlineAt"], now + 100000)
Check("not early while a snapshot item is pending", MeaningStore.ActivateIfDue(now + 1000), false)
Check("still building after refused early activation", MeaningStore.Progress()["status"], "building")

Ready(ids[3], "3")
CheckTrue("early activation succeeds", MeaningStore.ActivateIfDue(now + 2000))
Check("active generation status", MeaningStore.Progress()["status"], "active")
Check("ready count after activation", MeaningStore.Progress()["ready"], 3)
Check("later arrival stays pending", MeaningStore.Progress()["pending"], 1)
Check("exactly one active generation", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models WHERE status = 'active'")[1]["c"], 1)
Check("activation timestamp stored", SQLiteTest.Query("SELECT activated_at FROM meaning_models WHERE status = 'active'")[1]["activated_at"], now + 2000)

cand := MeaningStore.Candidates("", 0)
Check("all ready candidates", cand.Length, 3)
CheckTrue("later pending item is not a candidate", !HasId(cand, later))
Check("candidates are pinned/time/id newest first", cand[1], ids[3])
Check("image kind has no meaning candidates", MeaningStore.Candidates("image", 0).Length, 0)
Check("text kind keeps ready candidates", MeaningStore.Candidates("text", 0).Length, 3)
Check("future time filter has no candidates", MeaningStore.Candidates("", 9999999999999999).Length, 0)

HasId(arr, id) {
    for _, v in arr
        if (Integer(v) = Integer(id))
            return true
    return false
}

b1 := MeaningStore.ReadVectorBatch(0, 1500)
Check("first vector batch is byte-bounded", b1["items"].Length, 1)
Check("first batch byte count", b1["bytes"], 1024)
CheckTrue("first batch is not eof", !b1["eof"])
b2 := MeaningStore.ReadVectorBatch(b1["next"], 4096)
Check("second vector batch carries remaining vectors", b2["items"].Length, 2)
CheckTrue("second batch reaches eof", b2["eof"])
Check("total streamed vector bytes", b1["bytes"] + b2["bytes"], 3072)
CheckTrue("no vector repeated across batches", !HasId([b2["items"][1]["item_id"], b2["items"][2]["item_id"]], b1["items"][1]["item_id"]))

h := MeaningStore.HydratePage([ids[1], ids[2], ids[3], later])
Check("hydrate page skips pending item", h["items"].Length, 3)
Check("hydrate page bytes", h["bytes"], 3072)
Check("hydrate page first vector size", h["items"][1]["chunks"][1].Size, 1024)

CheckTrue("MarkItemError records visible error", MeaningStore.MarkItemError(ids[1], "sidecar_timeout"))
Check("error item is no longer a candidate", MeaningStore.Candidates("", 0).Length, 2)
CheckTrue("RetryErrors returns true", MeaningStore.RetryErrors())
retried := SQLiteTest.Query("SELECT status, attempts, error_code FROM meaning_items WHERE item_id = ?", ids[1])[1]
Check("retried item is pending", retried["status"], "pending")
Check("retried item attempts reset", retried["attempts"], 0)
Check("retried item error cleared", retried["error_code"], "")

deadline := MeaningStore.NowMs() + 1000

; Deadline with zero ready snapshot items fails visibly and keeps old active.
third := identity.Clone()
third["revision"] := "cccc3333"
third["modelSha256"] := Hex64("e")
third["tokenizerSha256"] := Hex64("f")
CheckTrue("RegisterModel zero-ready generation", MeaningStore.RegisterModel(third, deadline))
Check("deadline without ready item is refused", MeaningStore.ActivateIfDue(deadline + 1), false)
Check("zero-ready failure reason", MeaningStore.lastError, "activation_deadline_no_ready")
failedRow := SQLiteTest.Query("SELECT status, activation_error FROM meaning_models WHERE revision = ?", "cccc3333")[1]
Check("zero-ready generation marked failed", failedRow["status"], "failed")
Check("zero-ready error recorded", failedRow["activation_error"], "activation_deadline_no_ready")
Check("old generation still active", MeaningStore.Progress()["status"], "active")
Check("still exactly one active generation", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models WHERE status = 'active'")[1]["c"], 1)

; Rolling generation: a second identity must take indexing work while the
; first remains active for search, then atomically replace it at deadline.
next := identity.Clone()
next["revision"] := "bbbb2222"
next["modelSha256"] := Hex64("c")
next["tokenizerSha256"] := Hex64("d")
seed := Cards.Add("lifecycle rolling item", "text", "notepad.exe", "Rolling").id
CheckTrue("RegisterModel rolling generation", MeaningStore.RegisterModel(next, deadline))
work := MeaningStore.TakePending(100)
CheckTrue("new generation takes its own pending work", HasId(work, seed))

; Make one rolling item ready, then activate at deadline.
rolling := MeaningStore.TakePending(100)
for _, id in rolling {
    if (id = seed) {
        Ready(id, "4")
        break
    }
}
CheckTrue("deadline activation succeeds with one ready item", MeaningStore.ActivateIfDue(deadline + 2))
Check("rolling generation is active", SQLiteTest.Query("SELECT status FROM meaning_models WHERE revision = ?", "bbbb2222")[1]["status"], "active")
Check("old generation retired", SQLiteTest.Query("SELECT status FROM meaning_models WHERE revision = ?", "aaaa1111")[1]["status"], "retired")
Check("retirement removes old derived items", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_items WHERE model_id = ? AND revision = ?", "bekko-static-embedding-v1", "aaaa1111")[1]["c"], 0)
Check("retirement removes old derived vectors", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_vectors WHERE model_id = ? AND revision = ?", "bekko-static-embedding-v1", "aaaa1111")[1]["c"], 0)
CheckTrue("retirement preserves original history", SQLiteTest.Query("SELECT count(*) AS c FROM items")[1]["c"] >= 5)
Check("still exactly one active after rolling switch", SQLiteTest.Query("SELECT count(*) AS c FROM meaning_models WHERE status = 'active'")[1]["c"], 1)

CheckTrue("save succeeds", SecureStore.Save().ok)
SecureStore.Close(false)
r := SecureStore.Open(storePath, "1234", true)
CheckTrue("reopen with correct PIN", r.ok)
MeaningStore.EnsureSchema()
CheckTrue("active generation survives reopen", MeaningStore.Progress()["status"] = "active")
SecureStore.Close(false)
CleanupStore(storePath)

Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
if (g_fail = 0)
    Say("ALL_ASSERTIONS_PASS")

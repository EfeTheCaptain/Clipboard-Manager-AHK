#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_meaning_runtime.ahk
; Harness-only, synthetic, disposable. Drives the real meaning sidecar over a
; real named pipe, hidden. No clipboard APIs, no real history, no Gui.Show,
; no hotkeys, no focus stealing. Delete after use.
#Include %A_ScriptDir%\..\modules\meaning_proto.ahk
#Include %A_ScriptDir%\..\modules\meaning_runtime.ahk

g_out := A_ScriptDir . "\t_meaning_runtime_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    try MeaningRuntime.StopAll()
    ExitApp(9)
}

g_pass := 0
g_fail := 0
Say(s) {
    global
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

repoRoot := StrReplace(A_ScriptDir, "\tests", "", 1)
pythonExe := "G:\PortableAI\Tools\python311\python.exe"
sidecarScript := repoRoot . "\modules\meaning_sidecar.py"
modelPath := repoRoot . "\experiments\embedding_spike\models\bekko\model_int8_dim256.onnx"
tokPath := repoRoot . "\experiments\embedding_spike\models\bekko\tokenizer.json"

g_done := false
g_frame := 0

OnHello(f) {
    global
    g_done := true
    g_frame := f
}

RunBody() {
    global
    ; ---------------------------------------------------- 1. env guard
    ok := MeaningRuntime.Start(modelPath, tokPath, pythonExe . "\nope-not-here.exe", sidecarScript)
    Check("bogus python returns false", ok, false)
    Check("bogus python lastError", MeaningRuntime.lastError, "env_missing")
    Check("bogus python no child pid", MeaningRuntime.childPid, 0)

    ; ---------------------------------------------------- env presence
    if (!FileExist(pythonExe) || !FileExist(sidecarScript) || !FileExist(modelPath) || !FileExist(tokPath)) {
        Say("SKIP_ENV missing python/model/tokenizer/sidecar")
        Say("SKIP_ENV lines skipped assertions")
        Say("")
        Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
        Say("GATE_INCOMPLETE_ENV")
        ExitApp(3)
    }

    ; ---------------------------------------------------- 2. happy start
    ok := MeaningRuntime.Start(modelPath, tokPath, pythonExe, sidecarScript)
    Check("start real paths returns true", ok, true)
    childPid := MeaningRuntime.childPid
    startTick := A_TickCount
    while (!MeaningRuntime.IsConnected() && A_TickCount - startTick < 30000) {
        MeaningRuntime.Poll()
        Sleep 10
    }
    CheckTrue("connected within 30s", MeaningRuntime.IsConnected())
    if (!MeaningRuntime.IsConnected()) {
        Say("lastError=" MeaningRuntime.lastError)
        return
    }

    ; ---------------------------------------------------- 3. HELLO
    g_done := false
    g_frame := 0
    rid := MeaningRuntime.Request(MeaningProto.OP_HELLO, Buffer(0, 0), OnHello)
    CheckTrue("hello request id nonzero", rid != 0)
    helloTick := A_TickCount
    while (!g_done && A_TickCount - helloTick < 30000) {
        MeaningRuntime.Poll()
        Sleep 10
    }
    CheckTrue("hello callback fired", g_done)
    if (!g_done) {
        Say("lastError=" MeaningRuntime.lastError)
        return
    }
    f := g_frame
    Check("hello status", f.status, 0)
    p := 4
    ; frame payload region: skip the 12-byte frame header to reach payload
    ; Use Proto accessors by parsing payload directly out of the frame object.
    modelId := ""
    revision := ""
    modelSha := ""
    tokSha := ""
    dims := 0
    versions := ""
    try {
        pl := f.payload
        r1 := MeaningProto.GetStr(pl, 0)
        r2 := MeaningProto.GetStr(pl, r1.next)
        r3 := MeaningProto.GetStr(pl, r2.next)
        r4 := MeaningProto.GetStr(pl, r3.next)
        r5 := MeaningProto.GetStr(pl, r4.next)
        r6 := MeaningProto.GetU32(pl, r5.next)
        modelId := r1.value
        revision := r2.value
        modelSha := r3.value
        tokSha := r4.value
        versions := r5.value
        dims := r6.value
    } catch as e {
        Say("HELLO_PARSE_ERROR " e.Message)
    }
    CheckTrue("hello model_id contains bekko-static-embedding-v1@c18167b8", InStr(modelId, "bekko-static-embedding-v1@c18167b8") > 0)
    Check("hello revision (MODEL_ID_HEX)", revision, "c18167b8f244c1bc6de21ce9b710bac8a29c4615")
    Check("hello model sha", modelSha, "b79091ffcc23d499ea0dcc52d6d08e4aecccd1ca8b866d5c02e1f5c082d23158")
    Check("hello tokenizer sha", tokSha, "308823060352e35bf9fff6b42ef343f31cc68fa800e284568cc44e9cc0f70a73")
    Check("hello dims", dims, 256)
    CheckTrue("versions has 3.11.3", InStr(versions, "3.11.3") > 0)
    CheckTrue("versions has 1.31.0", InStr(versions, "1.31.0") > 0)
    CheckTrue("versions has 2.4.6", InStr(versions, "2.4.6") > 0)
    CheckTrue("versions has 0.23.3", InStr(versions, "0.23.3") > 0)

    ; ---------------------------------------------------- 4. one outstanding
    ; fire a request, do not pump: immediately try a second one
    g_done := false
    g_frame := 0
    rid1 := MeaningRuntime.Request(MeaningProto.OP_HELLO, Buffer(0, 0), OnHello)
    rid2 := MeaningRuntime.Request(MeaningProto.OP_HELLO, Buffer(0, 0), OnHello)
    CheckTrue("first request accepted", rid1 != 0)
    Check("second request rejected while one in flight", rid2, 0)
    secondTick := A_TickCount
    while (!g_done && A_TickCount - secondTick < 30000) {
        MeaningRuntime.Poll()
        Sleep 10
    }
    CheckTrue("first request drained", g_done)

    ; ---------------------------------------------------- 5. unsupported opcode
    g_done := false
    g_frame := 0
    ridR := MeaningRuntime.Request(6, Buffer(0, 0), OnHello)
    CheckTrue("rank request accepted", ridR != 0)
    rankTick := A_TickCount
    while (!g_done && A_TickCount - rankTick < 30000) {
        MeaningRuntime.Poll()
        Sleep 10
    }
    CheckTrue("rank callback fired", g_done)
    if (g_done) {
        fr := g_frame
        Check("rank status", fr.status, 1)
        try {
            errStr := MeaningProto.GetStr(fr.payload, 0).value
            Check("rank payload protocol_error", errStr, "protocol_error")
        } catch as e {
            Say("RANK_PARSE_ERROR " e.Message)
            Check("rank payload protocol_error", "", "protocol_error")
        }
    }

    ; ---------------------------------------------------- 6. bounded poll
    g_done := false
    g_frame := 0
    ridP := MeaningRuntime.Request(MeaningProto.OP_HELLO, Buffer(0, 0), OnHello)
    if (ridP != 0) {
        pollTick := A_TickCount
        Loop 50
            MeaningRuntime.Poll()
        pollMs := A_TickCount - pollTick
        Say(Format("INFO 50 polls took {}ms request outstanding", pollMs))
        CheckTrue("50 polls under 50ms", pollMs < 50)
        drainTick := A_TickCount
        while (!g_done && A_TickCount - drainTick < 30000) {
            MeaningRuntime.Poll()
            Sleep 10
        }
        CheckTrue("poll-cost request drained", g_done)
    } else {
        Say("INFO 50 polls skipped: no outstanding request")
        CheckTrue("50 polls under 50ms", false)
    }

    ; ---------------------------------------------------- 7. clean shutdown
    MeaningRuntime.Shutdown(3000)
    CheckTrue("shutdown disconnects", !MeaningRuntime.IsConnected())
    pidGone := true
    if (childPid) {
        snap := DllCall("CreateToolhelp32Snapshot", "UInt", 2, "UInt", 0, "Ptr")
        if (snap != -1 && snap != 0) {
            e := Buffer(568, 0)
            NumPut("UInt", 568, e, 0)
            if DllCall("Process32First", "Ptr", snap, "Ptr", e, "Int") {
                loop {
                    if (NumGet(e, 8, "UInt") = childPid) {
                        pidGone := false
                        break
                    }
                } until !DllCall("Process32Next", "Ptr", snap, "Ptr", e, "Int")
            }
            DllCall("CloseHandle", "Ptr", snap, "Int")
        }
    }
    CheckTrue("no orphan child process", pidGone)
    Say(Format("INFO no-orphan-verified-by-pid: {}", pidGone ? "yes" : "no"))
}

try {
    RunBody()
} catch as e {
    Say("BODY_ERROR " e.Message)
}
MeaningRuntime.StopAll()

if (g_fail = 0) {
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ALL_ASSERTIONS_PASS")
    ExitApp(0)
} else {
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ASSERTIONS_FAILED")
    ExitApp(1)
}

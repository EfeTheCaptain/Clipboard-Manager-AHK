#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon
; Warnings open a modal dialog before line 1 and /ErrorStdOut does not capture
; them, so a warning here would look like a hang. Off for this file.
#Warn All, Off

outPath := A_ScriptDir "\t10_out.txt"
try FileDelete outPath

noOnError := false
for arg in A_Args
    if (arg = "--no-onerror")
        noOnError := true

Write(s) {
    global outPath
    FileAppend(s "`n", outPath, "UTF-8")
}

caught := false
modeSeen := ""
msgSeen := ""
continued := false

MyHandler(err, mode) {
    global caught, modeSeen, msgSeen
    caught := true
    modeSeen := mode
    msgSeen := err.Message
    Write("handler entered: mode=" mode ", message=" err.Message)
    return true
}

Check() {
    global caught, modeSeen, msgSeen, continued
    Write("check timer fired: caught=" caught " message=" msgSeen " continued_after_throw=" continued)
    ok := false
    if (caught && msgSeen = "test") {
        Write("PASS 1/2: OnError received Error(`"test`"), mode=" modeSeen)
        ok := true
    } else {
        Write("FAIL 1/2: handler did not receive the expected error")
    }
    if (caught) {
        Write("PASS 2/2: the process survived the throw; this timer ran 800 ms later, so a recovery step can run")
    } else {
        Write("FAIL 2/2: nothing recorded the error")
    }
    Write("NOTE: the statement after the throw did not execute (continued_after_throw=" continued ").")
    Write("      AHK 2.0.26 ends the thread at the throw even when OnError returns true.")
    Write("      Recovery therefore means: handler ran, process alive, later timer runs - not resumption.")
    ExitApp(ok ? 0 : 1)
}

SetTimer(Check, 800)

; ---- control: identical throw, no handler ----
if noOnError {
    Write("control: OnError NOT registered; throwing at top level now")
    throw Error("test")
    Write("control: CONTINUED AFTER THROW - must never appear")
    ExitApp 9
}

OnError(MyHandler)
Write("OnError registered; throwing at top level of the auto-execute thread")
throw Error("test")
Write("main: CONTINUED AFTER THROW - expected not to appear")
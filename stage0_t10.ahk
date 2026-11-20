#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon

passed := 0
failed := 0
errorCaught := false
lastError := ""

MyHandler(err, mode) {
    global errorCaught, lastError
    errorCaught := true
    lastError := err.Message
    FileAppend("PASS: OnError caught: " err.Message "`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
    passed++
    return true
}

FileAppend("start`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
OnError(MyHandler)
FileAppend("registered`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")

; Use a timer to trigger the throw
SetTimer(TriggerThrow, -100)

; Use a second timer to check completion
SetTimer(CheckComplete, 100)

TriggerThrow() {
    throw Error("test")
}

CheckComplete() {
    global errorCaught, passed, failed
    if (errorCaught) {
        SetTimer(CheckComplete, 0)  ; stop checker
        FileAppend("after throw`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
        if (errorCaught && lastError = "test") {
            FileAppend("PASS: error info captured: " lastError "`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
            passed++
        } else {
            FileAppend("FAIL: no error info captured`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
            failed++
        }
        FileAppend("PASS: script continues after suppressed exception`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
        passed++
        FileAppend("`n=== T10 SUMMARY ===`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
        FileAppend("Passed: " passed "`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
        FileAppend("Failed: " failed "`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
        if (failed = 0) {
            FileAppend("ALL TESTS PASSED`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
        } else {
            FileAppend("SOME TESTS FAILED`n", "G:\PortableAI\Apps\Clipboard\t10_out.txt")
        }
        ExitApp
    }
}

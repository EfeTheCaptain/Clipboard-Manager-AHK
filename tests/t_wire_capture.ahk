#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_wire_capture.ahk
; Synthetic tests for the pure statics of modules/capture.ahk:
; ConfigureGuard / _GuardSkips / _GuardRemember / ConfigureIgnoreApps / IsIgnoredApp.
; No clipboard listener, no clipboard reads, no database. Safe to run anywhere.
;
; Run:  AutoHotkey64.exe tests\t_wire_capture.ahk
; Writes tests\t_wire_capture_results.txt; exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\capture.ahk

g_out := A_ScriptDir . "\t_wire_capture_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_wire_capture_results.txt", "UTF-8")
    ExitApp(9)
}

g_pass := 0
g_fail := 0
Say(s) {
    global g_out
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

; ------------------------------------------------------------- A) ignore list
Capture.ConfigureIgnoreApps("Photoshop.exe, Code | keepass; notepad")
Check("A1 ignoreList has 4 entries", Capture.ignoreList.Length, 4)

CheckTrue("A2 photoshop ignored", Capture.IsIgnoredApp("photoshop"))
CheckTrue("A2 Photoshop.exe ignored", Capture.IsIgnoredApp("Photoshop.exe"))
CheckTrue("A2 PHOTOSHOP.EXE ignored", Capture.IsIgnoredApp("PHOTOSHOP.EXE"))

CheckTrue("A3 code ignored", Capture.IsIgnoredApp("code"))
CheckTrue("A3 Code.exe ignored", Capture.IsIgnoredApp("Code.exe"))

CheckTrue("A4 keepass ignored", Capture.IsIgnoredApp("keepass"))
CheckTrue("A4 keepass.exe ignored", Capture.IsIgnoredApp("keepass.exe"))

CheckTrue("A5 notepad ignored", Capture.IsIgnoredApp("notepad"))

CheckTrue("A6 chrome not ignored", !Capture.IsIgnoredApp("chrome"))
CheckTrue("A7 empty not ignored", !Capture.IsIgnoredApp(""))
CheckTrue("A8 photoshop.exe.bak not ignored", !Capture.IsIgnoredApp("photoshop.exe.bak"))

Capture.ConfigureIgnoreApps("")
Check("A9 empty spec clears list", Capture.ignoreList.Length, 0)
CheckTrue("A9 empty spec no photoshop", !Capture.IsIgnoredApp("photoshop"))

Capture.ConfigureIgnoreApps(" ,;| ")
Check("A10 separators only clears list", Capture.ignoreList.Length, 0)

Capture.ConfigureIgnoreApps("FinePrint.exe")
CheckTrue("A11 FinePrint ignored", Capture.IsIgnoredApp("FinePrint"))
CheckTrue("A11 Fine not ignored", !Capture.IsIgnoredApp("Fine"))

; ------------------------------------------------------------- B) duplicate guard
Capture.ConfigureGuard(0)
Check("B12 guardSeconds 0", Capture.guardSeconds, 0)

Capture.ConfigureGuard(-5)
Check("B13 negative clamps to 0", Capture.guardSeconds, 0)

Capture.ConfigureGuard(3)
Check("B14 guardSeconds 3", Capture.guardSeconds, 3)

Capture.ConfigureGuard(0)
Capture._GuardRemember("hello", 1000000)
Check("B15 guard off never skips", Capture._GuardSkips("hello", 1000001), false)

Capture.ConfigureGuard(5)
Capture._GuardRemember("hello", 1000000)
Check("B16 skip inside window", Capture._GuardSkips("hello", 1500000), true)

Check("B17 boundary just inside skips", Capture._GuardSkips("hello", 1000000 + 5 * 1000000 - 1), true)
Check("B17 boundary just outside does not skip", Capture._GuardSkips("hello", 1000000 + 5 * 1000000 + 1), false)

Check("B18 different text does not skip", Capture._GuardSkips("other", 1500000), false)

Capture._GuardRemember("hello", 9000000)
Check("B19 window restarts from latest remember", Capture._GuardSkips("hello", 9500000), true)

Capture.ConfigureGuard(0)
Check("B20 guard off again does not skip", Capture._GuardSkips("hello", 9500001), false)

; reset state so nothing leaks
Capture.ConfigureGuard(0)
Capture._GuardRemember("", 0)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

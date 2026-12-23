#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_wire_startup.ahk
; Synthetic tests for modules/startup.ahk against a THROWAWAY HKCU key.
; Never touches the real Run key or the real value name.
;
; Run:  AutoHotkey64.exe tests\t_wire_startup.ahk
; Writes tests\t_wire_startup_results.txt; exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\startup.ahk

g_out := A_ScriptDir . "\t_wire_startup_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_wire_startup_results.txt", "UTF-8")
    ExitApp(9)
}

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

tk := "HKCU\Software\ClipboardWireTest_" . ProcessExist()
tn := "StartupTest"
try RegDelete(tk, tn)
try RegDeleteKey(tk)
; ------------------------------------------------- constants and CommandLine
Check("ValueName is ClipboardHistory", Startup.ValueName, "ClipboardHistory")
CheckTrue("RunKey is the CurrentVersion\Run key", InStr(Startup.RunKey, "CurrentVersion\Run") > 0)

cl := Startup.CommandLine()
CheckTrue("CommandLine starts with a quote", SubStr(cl, 1, 1) = '"')
CheckTrue("CommandLine contains the script path", InStr(cl, A_ScriptFullPath) > 0)
CheckTrue("CommandLine contains the interpreter path", A_AhkPath != "" && InStr(cl, A_AhkPath) > 0)

; ------------------------------------------------- fresh key is not enabled
CheckTrue("fresh key reports disabled", !Startup.IsEnabled(tk, tn))

; ------------------------------------------------- enable
CheckTrue("Apply(true) returns truthy", Startup.Apply(true, tk, tn))
CheckTrue("enabled reports true", Startup.IsEnabled(tk, tn))
Check("stored value is CommandLine()", RegRead(tk, tn), Startup.CommandLine())

; ------------------------------------------------- idempotent re-enable
CheckTrue("second Apply(true) returns truthy", Startup.Apply(true, tk, tn))
CheckTrue("still enabled after second Apply(true)", Startup.IsEnabled(tk, tn))

; ------------------------------------------------- foreign value is not enabled
RegWrite("notepad.exe", "REG_SZ", tk, tn)
CheckTrue("a different command line is not enabled", !Startup.IsEnabled(tk, tn))
CheckTrue("Apply(true) restores CommandLine", Startup.Apply(true, tk, tn))
CheckTrue("enabled after restore", Startup.IsEnabled(tk, tn))
Check("restored value is CommandLine()", RegRead(tk, tn), Startup.CommandLine())

; ------------------------------------------------- disable
CheckTrue("Apply(false) returns truthy", Startup.Apply(false, tk, tn))
CheckTrue("disabled reports false", !Startup.IsEnabled(tk, tn))
threw := false
try {
    RegRead(tk, tn)
} catch {
    threw := true
}
CheckTrue("value is gone after Apply(false)", threw)

; ------------------------------------------------- disabling twice is safe
CheckTrue("second Apply(false) returns truthy", Startup.Apply(false, tk, tn))

; ------------------------------------------------- cleanup (real key untouched)
try RegDelete(tk, tn)
try RegDeleteKey(tk)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)
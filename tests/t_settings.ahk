#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_settings.ahk
; Synthetic tests for modules/settings.ahk (settings.ini reading/writing and the
; idle rule). No window, no clipboard, no real settings.ini: every file here is
; created in tests/ with a name starting with an underscore and deleted.

#Include %A_ScriptDir%\..\modules\settings.ahk

g_out := A_ScriptDir . "\t_settings_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_settings_results.txt", "UTF-8")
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

tmp(name) {
    return A_ScriptDir . "\_settings_" . name
}

WriteRaw(path, text) {
    if FileExist(path)
        FileDelete(path)
    FileAppend(text, path, "UTF-8")
}

; ------------------------------------------------------------- missing file
p := tmp("none.ini")
if FileExist(p)
    FileDelete(p)
r := Settings.Load(p)
Check("missing file yields the default hotkey", r.values["hotkey"], "#v")
Check("missing file yields the default lock minutes", r.values["lock_minutes"], 60)
Check("missing file yields the default first rows", r.values["first_rows"], 100)
Check("missing file is reported", r.problems.Length, 1)
CheckTrue("the report names the path", InStr(r.problems[1], "none.ini") > 0)

; ------------------------------------------------------------- normal read
p := tmp("ok.ini")
WriteRaw(p, "; a comment`n[settings]`nhotkey = ^!c`nfirst_rows = 250`nignore_apps = Notepad.exe, Code.exe`nlock_minutes = 150`n")
r := Settings.Load(p)
Check("a string key keeps its text", r.values["hotkey"], "^!c")
Check("a number key is an integer", r.values["first_rows"], 250)
Check("a comma list stays one string", r.values["ignore_apps"], "Notepad.exe, Code.exe")
Check("lock minutes is read", r.values["lock_minutes"], 150)
Check("an unmentioned key keeps its default", r.values["preview_lines"], 30)
Check("a clean file reports no problems", r.problems.Length, 0)
CheckTrue("numbers are typed, not text", Type(r.values["first_rows"]) = "Integer")

; ------------------------------------------------------------- bad values
p := tmp("bad.ini")
WriteRaw(p, "first_rows = many`npreview_lines = 12`nhide_from_capture = maybe`n")
r := Settings.Load(p)
Check("a bad number falls back to the default", r.values["first_rows"], 100)
Check("a good number next to it still applies", r.values["preview_lines"], 12)
Check("a bad flag falls back to the default", r.values["hide_from_capture"], 1)
Check("each bad value is reported", r.problems.Length, 2)
CheckTrue("the report quotes the bad value", InStr(r.problems[1], "many") > 0)

; --------------------------------------------------- malformed lines survive
p := tmp("mess.ini")
WriteRaw(p, "no equals here`n = orphan value`nhotkey = #z`n")
r := Settings.Load(p)
Check("a line without '=' is ignored", r.values["hotkey"], "#z")
Check("both malformed lines are reported", r.problems.Length, 2)

; ------------------------------------------------------------- round trip
p := tmp("rt.ini")
if FileExist(p)
    FileDelete(p)
vals := Map()
for k, v in Settings.defaults
    vals[k] := v
vals["hotkey"] := "^!q"
vals["first_rows"] := 321
vals["future_key"] := "kept"
Settings.Save(p, vals)
CheckTrue("save created the file", FileExist(p))
r2 := Settings.Load(p)
Check("a saved string survives", r2.values["hotkey"], "^!q")
Check("a saved number survives", r2.values["first_rows"], 321)
Check("an unknown key survives a round trip", r2.values["future_key"], "kept")
Check("a round trip has no problems", r2.problems.Length, 0)
CheckTrue("the file is human readable", InStr(FileRead(p, "UTF-8"), "hotkey = ^!q") > 0)
CheckTrue("the file has a comment header", SubStr(FileRead(p, "UTF-8"), 1, 1) = ";")

; Save again over the same path must replace, not append.
Settings.Save(p, vals)
r3 := Settings.Load(p)
Check("saving twice does not duplicate keys", r3.problems.Length, 0)
CheckTrue("saving twice leaves one hotkey line",
    (StrLen(FileRead(p, "UTF-8")) - StrLen(StrReplace(FileRead(p, "UTF-8"), "hotkey = "))) = 9)

; --------------------------------------------------------------- defaults
Check("the spec's hotkey default is Win+V", Settings.defaults["hotkey"], "#v")
Check("the spec's image note default is 10 MB", Settings.defaults["image_note_mb"], 10)
Check("the spec's first rows default is 100", Settings.defaults["first_rows"], 100)
Check("the spec's preview lines default is 30", Settings.defaults["preview_lines"], 30)
Check("the spec's duplicate guard default is 1 second", Settings.defaults["duplicate_guard_seconds"], 1)
Check("auto-lock defaults to one hour", Settings.defaults["lock_minutes"], 60)
Check("no vault file by default", Settings.defaults["vault_file"], "")

; -------------------------------------------------- the auto-lock choice set
; The owner asked for five durations and a one hour default. A file that says
; something else is reported and the default is used, rather than a silent
; clamp: "locks after 7 minutes" was never agreed.
Check("1 h is an accepted choice", Settings.IsLockChoice(60), true)
Check("2.5 h is an accepted choice", Settings.IsLockChoice(150), true)
Check("4 h is an accepted choice", Settings.IsLockChoice(240), true)
Check("6 h is an accepted choice", Settings.IsLockChoice(360), true)
Check("12 h is an accepted choice", Settings.IsLockChoice(720), true)
Check("never is an accepted choice", Settings.IsLockChoice(0), true)
Check("the old 10 minute prototype value is refused", Settings.IsLockChoice(10), false)
Check("a 7 minute value is refused", Settings.IsLockChoice(7), false)
Check("every accepted value is offered", Settings.lockChoices.Length, 6)
Check("the choices are named in hours and never", Settings.LockChoicesText(), "1 h, 2.5 h, 4 h, 6 h, 12 h, never")
Check("2.5 h is labelled exactly", Settings.LockLabel(150), "2.5 h")
Check("never is labelled, not left blank", Settings.LockLabel(0), "never")

p := tmp("lock.ini")
WriteRaw(p, "lock_minutes = 7`n")
r := Settings.Load(p)
Check("an unagreed lock value falls back to one hour", r.values["lock_minutes"], 60)
Check("the unagreed lock value is reported", r.problems.Length, 1)
CheckTrue("the report lists the accepted values", InStr(r.problems[1], "1 h, 2.5 h, 4 h, 6 h, 12 h, never") > 0)

WriteRaw(p, "lock_minutes = 0`n")
r := Settings.Load(p)
Check("never is honoured, not replaced by the default", r.values["lock_minutes"], 0)
Check("choosing never is not reported as a problem", r.problems.Length, 0)

; --------------------------------------------------------------- idle rule
m := 60 * 1000
Check("idle never locks when the threshold is 0", IdleTracker.ShouldLock(0, 0, 10 * m), false)
Check("idle does not lock before the threshold", IdleTracker.ShouldLock(5, 1000, 1000 + 4 * m), false)
Check("idle locks exactly at the threshold", IdleTracker.ShouldLock(5, 1000, 1000 + 5 * m), true)
Check("idle locks past the threshold", IdleTracker.ShouldLock(5, 1000, 1000 + 6 * m), true)
Check("a clock that moved backwards does not lock", IdleTracker.ShouldLock(5, 2000, 1000), false)
Check("a 1 minute threshold works", IdleTracker.ShouldLock(1, 1000, 1000 + m), true)

; The real system call must return a tick that is not in the future.
last := IdleTracker.LastInputTick()
now := DllCall("kernel32.dll\GetTickCount64", "Int64")
CheckTrue("the system idle time is readable", last > 0)
CheckTrue("the system idle tick is not in the future", last <= now)
CheckTrue("a threshold far above the measured idle does not lock",
    !IdleTracker.ShouldLock(10000, last, now))

; ------------------------------------------------------------- cleanup
for f in [tmp("none.ini"), tmp("ok.ini"), tmp("bad.ini"), tmp("mess.ini"), tmp("rt.ini"), tmp("rt.ini.tmp")]
    if FileExist(f)
        FileDelete(f)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)


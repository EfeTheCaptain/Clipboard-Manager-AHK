; modules/startup.ahk
; Start-with-Windows wiring: one HKCU Run value pointing at this script.
; No top-level effects: nothing is read or written until Apply() is called.
class Startup {
    static RunKey := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
    static ValueName := "ClipboardHistory"

    ; The command line stored in the Run value: interpreter and script, both
    ; quoted so a path with spaces survives. Without an interpreter path the
    ; script is stored alone (it must then be directly runnable).
    static CommandLine() {
        if (A_AhkPath = "")
            return '"' . A_ScriptFullPath . '"'
        return '"' . A_AhkPath . '" "' . A_ScriptFullPath . '"'
    }

    ; True only when the stored value exists and equals CommandLine().
    static IsEnabled(key := "", name := "") {
        k := (key = "" ? Startup.RunKey : key)
        n := (name = "" ? Startup.ValueName : name)
        try {
            return RegRead(k, n) = Startup.CommandLine()
        } catch Any as e {
            return false
        }
    }

    ; Idempotent: writes only when the stored value differs from CommandLine();
    ; deletes only when a value exists. Returns true when the registry is in
    ; the requested state afterwards, false when the registry refused.
    static Apply(enabled, key := "", name := "") {
        k := (key = "" ? Startup.RunKey : key)
        n := (name = "" ? Startup.ValueName : name)
        if enabled {
            want := Startup.CommandLine()
            cur := ""
            try cur := RegRead(k, n)
            catch Any as e {
                cur := ""
            }
            if (cur = want)
                return true
            try {
                RegWrite(want, "REG_SZ", k, n)
                return true
            } catch Any as e {
                return false
            }
        }
        cur := ""
        have := false
        try {
            cur := RegRead(k, n)
            have := true
        } catch Any as e {
            have := false
        }
        if !have
            return true
        try {
            RegDelete(k, n)
            return true
        } catch Any as e {
            return false
        }
    }
}
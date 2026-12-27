; modules/settings.ahk
; settings.ini: the small file next to the script that holds the tool's choices.
;
; Source of truth: docs/SPEC_v1.txt section 12, which lists the folder layout and
; the keys with their defaults. Two keys are added here for features the spec
; asks for elsewhere but never named a setting for:
;   lock_minutes   - how long the window may sit idle before it locks (0 = never)
;   vault_file     - the encrypted export, if the owner turns sealing on
;   picker_width_pct / picker_height_pct - picker window size, percent of the
;     monitor work area (30-100), applied to the next open and by the settings
;     window when saved
;
; Rules this file follows:
;   - A missing key is the default, not an error. A broken or unreadable INI is
;     not fatal either: defaults are used and the problem is reported, because a
;     clipboard tool that refuses to start over a mistake in settings.ini is worse
;     than one that starts with defaults.
;   - A value that cannot be parsed is reported and replaced by the default, so a
;     bad value never reaches the rest of the program as a wrong type.
;   - Unknown keys are preserved on load and written back on save, so a newer
;     build does not silently delete a setting an older one added.
;   - The file is written as plain "key = value" text, one per line, so the owner
;     can open it in Notepad. INI sections are accepted on read for compatibility
;     with the spec's "[settings]" shape but everything is written to one section.

; LockChoicesText uses JoinLines. Include the dependency here rather than relying
; on the caller: when it was missing, /validate raised a #Warn dialog and a test
; looked hung instead of naming the real fault. The direction is one way only:
; settingsui.ahk includes this file, never the reverse, and settingsui.ahk
; includes utils.ahk itself for the same reason.
#Include %A_LineFile%\..\utils.ahk

class Settings {
    static section := "settings"

    ; Key -> default. Types are the type of the default (Integer or String), and
    ; parsing follows that type rather than guessing from the text.
    static defaults := Map(
        "hotkey", "#v",
        "images_folder", "ClipboardImages",
        "text_folder", "ClipboardText",
        "hide_from_capture", 1,
        "big_text_kb", 50,
        "search_prefix_kb", 100,
        "image_note_mb", 10,
        "duplicate_guard_seconds", 1,
        "first_rows", 100,
        "row_gap", 0,
        "preview_lines", 30,
        "ignore_apps", "Photoshop.exe",
        "start_with_windows", 0,
        "lock_minutes", 60,
        "vault_file", "",
        "picker_width_pct", 85,
        "picker_height_pct", 80,
        "preview_font_size", 14
    )

    ; How long the window may sit idle before it locks, in minutes. The owner
    ; asked for five choices and a one hour default; 0 is kept as the explicit
    ; "never lock" opt-out. Any other number is refused at load with the list,
    ; because "lock after 7 minutes" was never agreed and a silent clamp would
    ; hide that the file says something the tool does not do.
    static lockChoices := [60, 150, 240, 360, 720, 0]

    ; Closed ranges for the slice-15 numeric keys. A value outside its range is
    ; refused and replaced by the default, like the percentage and font checks
    ; below. first_rows 1..2000, preview_lines 5..500 and row_gap -30..40
    ; (0 = a row at its 52 px base height) are the
    ; spec's own clamps (SPEC 15.2, 15.3, 15.4); the ceilings on the other
    ; three are sanity caps only (0 = off for big_text_kb and the guard;
    ; search_prefix_kb has a 1 KB floor from SPEC 15.5).
    static ranges := Map(
        "first_rows", [1, 2000],
        "preview_lines", [5, 500],
        "row_gap", [-30, 40],
        "big_text_kb", [0, 102400],
        "search_prefix_kb", [1, 1024],
        "duplicate_guard_seconds", [0, 3600]
    )

    ; Human wording for a choice, used by the report so the number is never the
    ; only thing the owner sees.
    static LockLabel(minutes) {
        if (minutes <= 0)
            return "never"
        if (Mod(minutes, 60) = 0)
            return (minutes // 60) . " h"
        return (minutes / 60) . " h"
    }

    ; ---------------------------------------------------------------- reading
    ; Returns {values: Map, problems: [string], path: string}. $values always has
    ; an entry for every default key.
    static Load(path) {
        values := Map()
        for k, v in Settings.defaults
            values[k] := v
        problems := []
        if !FileExist(path) {
            problems.Push("No settings file at " path "; using defaults.")
            return {values: values, problems: problems, path: path}
        }
        text := ""
        try {
            text := FileRead(path, "UTF-8")
        } catch as e {
            problems.Push("Cannot read " path " (" e.Message "); using defaults.")
            return {values: values, problems: problems, path: path}
        }
        for rawLine in StrSplit(StrReplace(text, "`r`n", "`n"), "`n") {
            line := Trim(rawLine)
            if (line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "#")
                continue
            if (SubStr(line, 1, 1) = "[") {
                idx := InStr(line, "]")
                if idx > 1
                    continue
                problems.Push("Line is not a section header: " line)
                continue
            }
            eq := InStr(line, "=")
            if !eq {
                problems.Push("Line has no '=' and was ignored: " line)
                continue
            }
            key := Trim(SubStr(line, 1, eq - 1))
            val := Trim(SubStr(line, eq + 1))
            if (key = "") {
                problems.Push("Line has no key and was ignored: " line)
                continue
            }
            if !Settings.defaults.Has(key) {
                ; Keep it, as a string, so a round trip does not lose it.
                values[key] := val
                continue
            }
            parsed := Settings._Parse(key, val, Settings.defaults[key])
            if (parsed = Settings._Bad) {
                problems.Push(Format("{} = [{}] is not a valid {}; using {}.",
                    key, val, Settings._TypeName(Settings.defaults[key]), Settings.defaults[key]))
                continue
            }
            values[key] := parsed
            ; lock_minutes has a closed set of agreed values, so it is checked
            ; after parsing rather than in _Parse (which is type-only and shared).
            if (key = "lock_minutes" && !Settings.IsLockChoice(parsed)) {
                problems.Push(Format("lock_minutes = [{}] is not one of {}; using {} ({}).",
                    val, Settings.LockChoicesText(), Settings.defaults["lock_minutes"],
                    Settings.LockLabel(Settings.defaults["lock_minutes"])))
                values[key] := Settings.defaults["lock_minutes"]
            }
            ; Picker percentages: closed range 30-100. 0 would mean "never size
            ; the window", which no owner asked for; 150 would clip the picker.
            ; Refused and replaced by the default, like a broken integer above.
            ; Not checked for lock_minutes: its choices (60, 150, 240, 360, 720
            ; and 0) are all small and must not be range-checked like a size.
            if ((key = "picker_width_pct" || key = "picker_height_pct")
                && (parsed < 30 || parsed > 100)) {
                problems.Push(Format("{} = [{}] is outside 30-100; using {}.",
                    key, val, Settings.defaults[key]))
                values[key] := Settings.defaults[key]
            }
            ; Preview font size: closed range 10-28 (SPEC 13.3, 13.0.3).
            if (key = "preview_font_size" && (parsed < 10 || parsed > 28)) {
                problems.Push(Format("{} = [{}] is outside 10-28; using {}.",
                    key, val, Settings.defaults[key]))
                values[key] := Settings.defaults[key]
            }
            if Settings.ranges.Has(key) {
                rr := Settings.ranges[key]
                if (parsed < rr[1] || parsed > rr[2]) {
                    problems.Push(Format("{} = [{}] is outside {}-{}; using {}.",
                        key, val, rr[1], rr[2], Settings.defaults[key]))
                    values[key] := Settings.defaults[key]
                }
            }
        }
        return {values: values, problems: problems, path: path}
    }

    static IsLockChoice(minutes) {
        for m in Settings.lockChoices
            if (m = minutes)
                return true
        return false
    }

    ; "1 h, 2.5 h, 4 h, 6 h, 12 h, never", built from the list so the message
    ; cannot drift away from the values the tool actually accepts.
    static LockChoicesText() {
        parts := []
        for m in Settings.lockChoices
            parts.Push(m <= 0 ? "never" : Settings.LockLabel(m))
        return JoinLines(parts, ", ")
    }

    ; A sentinel object, compared by reference: a string sentinel cannot work,
    ; because an empty value compares equal to a sentinel that begins with Chr(0)
    ; (the comparison stops at the null), which made every empty setting look
    ; invalid.
    static _Bad := {bad: true}

    static _TypeName(v) {
        return (Type(v) = "Integer" || Type(v) = "Float") ? "number" : "text"
    }

    static _Parse(key, text, default) {
        if (Type(default) = "Integer" || Type(default) = "Float") {
            if !RegExMatch(text, "^-?\d+$")
                return Settings._Bad
            return Integer(text)
        }
        return text
    }

    ; ----------------------------------------------------------------- writing
    ; Writes every key. A short header explains the two lines that matter, so the
    ; file is readable without the spec at hand. Returns the byte count written.
    static Save(path, values) {
        keys := []
        for k, _ in values
            keys.Push(k)
        ; Defaults first, in their declared order, then any extra key alphabetically.
        ordered := []
        for k, _ in Settings.defaults
            ordered.Push(k)
        extras := []
        for k in keys
            if !Settings.defaults.Has(k)
                extras.Push(k)
        ; Sort() sorts a string's characters, not an array; an array of extras is
        ; sorted by writing it to a newline list and back.
        if (extras.Length > 1) {
            joined := ""
            for k in extras
                joined .= (joined = "" ? "" : "`n") . k
            sorted := []
            for k in StrSplit(Sort(joined), "`n")
                if (k != "")
                    sorted.Push(k)
            extras := sorted
        }
        for k in extras
            ordered.Push(k)

        text := "; Clipboard manager settings.`n"
        text .= "; One 'key = value' per line. Changes take effect at the next start.`n"
        text .= "; [settings]`n"
        for k in ordered {
            v := values.Has(k) ? values[k] : Settings.defaults[k]
            text .= k . " = " . v . "`n"
        }
        return Settings._WriteText(path, text)
    }

    ; Writes to a temporary file and replaces the target, so an interrupted save
    ; cannot leave a half-written settings file that loses every setting.
    static _WriteText(path, text) {
        tmp := path . ".tmp"
        try {
            if FileExist(tmp)
                FileDelete(tmp)
            FileAppend(text, tmp, "UTF-8")
            if FileExist(path)
                FileDelete(path)
            FileMove(tmp, path)
        } catch as e {
            if FileExist(tmp)
                FileDelete(tmp)
            throw Error("Cannot write " path " (" e.Message ")")
        }
        return StrLen(text)
    }
}

; modules/settings.ahk also holds the idle rule, because both answer "what does
; the owner want" and both are tested without a window.
;
; IdleTracker answers one question: has the user been away long enough that the
; window should lock? It reads the system-wide last-input time, so it counts time
; the user spent in other applications too, which is the point: a clipboard
; window left open on screen must not stay unlocked while nobody is at the PC.
class IdleTracker {
    ; $thresholdMinutes 0 means "never lock".
    static ShouldLock(thresholdMinutes, lastInputTick := 0, nowTick := 0) {
        if (thresholdMinutes <= 0)
            return false
        if (lastInputTick = 0)
            lastInputTick := IdleTracker.LastInputTick()
        if (nowTick = 0)
            nowTick := DllCall("kernel32.dll\GetTickCount64", "Int64")
        ; GetTickCount64 wraps after 584 million years; a negative difference can
        ; only mean the input tick is in the future, which is not a lock reason.
        elapsed := nowTick - lastInputTick
        if (elapsed < 0)
            return false
        return elapsed >= thresholdMinutes * 60 * 1000
    }

    static LastInputTick() {
        st := Buffer(8 + 4 + 4 + 4 + 8, 0)
        ; LASTINPUTINFO is {cbSize: UINT, dwTime: DWORD}. dwTime is a 32-bit
        ; GetTickCount value, so it must be extended against 64-bit now, not
        ; compared directly, or the check breaks after 49.7 days of uptime.
        NumPut("UInt", 8, st, 0)
        if !DllCall("user32.dll\GetLastInputInfo", "Ptr", st)
            return 0
        dw := NumGet(st, 4, "UInt")
        now := DllCall("kernel32.dll\GetTickCount64", "Int64")
        low := now & 0xFFFFFFFF
        high := now >> 32
        ; Reconstruct the 64-bit tick whose low 32 bits equal dw.
        cand := (high << 32) | dw
        if (cand > now)
            cand -= 0x100000000
        return cand
    }
}


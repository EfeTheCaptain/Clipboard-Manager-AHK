; stage0_lib/utils.ahk
; Common utilities: QPC timing, logging, helpers
; No external dependencies

class QPC {
    static freq := 0

    static Init() {
        if QPC.freq = 0 {
            buf := Buffer(8)
            DllCall("kernel32.dll\QueryPerformanceFrequency", "Ptr", buf.Ptr)
            QPC.freq := NumGet(buf, 0, "Int64")
        }
    }

    static Now() {
        QPC.Init()
        buf := Buffer(8)
        DllCall("kernel32.dll\QueryPerformanceCounter", "Ptr", buf.Ptr)
        ts := NumGet(buf, 0, "Int64")
        return Round(ts * 1000000 / QPC.freq)
    }

    static ResolutionUs() {
        QPC.Init()
        return Round(1000000 / QPC.freq, 3)
    }

    static ElapsedUs(start, end) {
        return end - start
    }
}

class Log {
    static file := ""
    static runId := ""
    static buffer := []
    static flushEvery := 50

    static Open(runId, prefix := "stage0_log") {
        Log.runId := runId
        Log.file := A_ScriptDir "\" prefix "_" runId ".csv"
        header := "run_id,qpc_us,seq_num,owner_proc,owner_class,fg_proc,fg_title,focus_proc,formats,read_time_us,retries,flags"
        FileAppend(header "`n", Log.file, "UTF-8")
    }

    static Write(row, flushNow := false) {
        if !Log.file
            return
        row := Log.runId "," row
        Log.buffer.Push(row)
        ; Flush after appending: flushing first leaves the current row buffered
        ; until the next write or Close, so live listeners see a stale log.
        if flushNow || Log.buffer.Length >= Log.flushEvery {
            Log._Flush()
        }
    }

    static _Flush() {
        if Log.buffer.Length = 0
            return
        content := ""
        for _, line in Log.buffer
            content .= line "`n"
        FileAppend(content, Log.file, "UTF-8")
        Log.buffer := []
    }

    static Close() {
        Log._Flush()
        Log.file := ""
        Log.runId := ""
    }
}

class EmitterLog {
    static file := ""
    static runId := ""

    static Open(runId) {
        EmitterLog.runId := runId
        EmitterLog.file := A_ScriptDir "\stage0_emitter_log_" runId ".csv"
        header := "run_id,text_id,qpc_send_us,set_ok"
        FileAppend(header "`n", EmitterLog.file, "UTF-8")
    }

    static Write(textId, qpcSendUs, setOk) {
        if !EmitterLog.file
            return
        line := EmitterLog.runId "," textId "," qpcSendUs "," (setOk ? "1" : "0")
        FileAppend(line "`n", EmitterLog.file, "UTF-8")
    }

    static Close() {
        EmitterLog.file := ""
        EmitterLog.runId := ""
    }
}

class PickLog {
    static file := ""

    static Open() {
        PickLog.file := A_ScriptDir "\stage0_pick_log.csv"
        if !FileExist(PickLog.file) {
            header := "run_id,qpc_us,target_hwnd,target_proc,target_il,tool_il,send_decision,latency_us"
            FileAppend(header "`n", PickLog.file, "UTF-8")
        }
    }

    static Write(runId, qpcUs, targetHwnd, targetProc, targetIL, toolIL, sendDecision, latencyUs) {
        if !PickLog.file
            return
        line := runId "," qpcUs "," targetHwnd "," targetProc "," targetIL "," toolIL "," sendDecision "," latencyUs
        FileAppend(line "`n", PickLog.file, "UTF-8")
    }
}

class Heartbeat {
    static timer := 0
    static callback := 0
    static running := false
    static lastTick := 0
    static maxGapUs := 100000
    static gaps := []

    static Start() {
        Heartbeat.lastTick := QPC.Now()
        ; SetTimer needs a callable object. `Heartbeat._Tick` used as a value is
        ; not a valid callback function in AutoHotkey v2 and raises
        ; "Invalid callback function" (F41); a bound method is.
        ;
        ; The bound object is kept so Stop() can pass the *same* object to
        ; SetTimer. A fresh ObjBindMethod() would be a different object, and
        ; SetTimer identifies a timer by its callback, so the timer would
        ; survive and keep firing after Stop().
        Heartbeat.callback := ObjBindMethod(Heartbeat, "_Tick")
        SetTimer(Heartbeat.callback, 10)
        Heartbeat.running := true
    }

    static _Tick() {
        now := QPC.Now()
        gap := now - Heartbeat.lastTick
        if gap > Heartbeat.maxGapUs
            Heartbeat.gaps.Push({gap: gap, at: now})
        Heartbeat.lastTick := now
    }

    static Stop() {
        if Heartbeat.running {
            SetTimer(Heartbeat.callback, 0)
            Heartbeat.running := false
        }
        return Heartbeat.gaps
    }
}

class ProcInfo {
    static GetName(pid) {
        try {
            hProc := DllCall("kernel32.dll\OpenProcess", "UInt", 0x0410, "Int", 0, "UInt", pid, "Ptr")
            if !hProc
                return "pid:" pid
            buf := Buffer(260 * 2)
            len := DllCall("psapi.dll\GetModuleFileNameExW", "Ptr", hProc, "Ptr", 0, "Ptr", buf.Ptr, "UInt", 260, "UInt")
            DllCall("kernel32.dll\CloseHandle", "Ptr", hProc)
            if len = 0
                return "pid:" pid
            path := StrGet(buf.Ptr, len, "UTF-16")
            ; SplitPath returns an array: [1] is the file name, [2] the folder,
            ; [3] the extension, [4] the drive. An earlier version asked for
            ; parts.Name, which does not exist and threw on every call (F41).
            parts := StrSplit(path, "\")
            return parts[parts.Length]
        } catch {
            return "pid:" pid
        }
    }

    static GetClass(hwnd) {
        buf := Buffer(256 * 2)
        DllCall("user32.dll\GetClassNameW", "Ptr", hwnd, "Ptr", buf.Ptr, "Int", 256)
        return StrGet(buf.Ptr, "UTF-16")
    }

    static GetTitle(hwnd) {
        len := DllCall("user32.dll\GetWindowTextLengthW", "Ptr", hwnd)
        if len = 0
            return ""
        buf := Buffer((len + 1) * 2)
        DllCall("user32.dll\GetWindowTextW", "Ptr", hwnd, "Ptr", buf.Ptr, "Int", len + 1)
        return StrGet(buf.Ptr, "UTF-16")
    }

    static GetPID(hwnd) {
        pid := 0
        buf := Buffer(4)
        DllCall("user32.dll\GetWindowThreadProcessId", "Ptr", hwnd, "Ptr", buf.Ptr)
        return NumGet(buf, 0, "UInt")
    }

    static GetIntegrityLevel(pid) {
        try {
            hProc := DllCall("kernel32.dll\OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
            if !hProc
                return -1
            hToken := 0
            bufToken := Buffer(8)
            if !DllCall("kernel32.dll\OpenProcessToken", "Ptr", hProc, "UInt", 0x0008, "Ptr", bufToken.Ptr) {
                DllCall("kernel32.dll\CloseHandle", "Ptr", hProc)
                return -1
            }
            hToken := NumGet(bufToken, 0, "Ptr")
            DllCall("kernel32.dll\CloseHandle", "Ptr", hProc)
            size := 0
            bufSize := Buffer(4)
            DllCall("advapi32.dll\GetTokenInformation", "Ptr", hToken, "UInt", 25, "Ptr", 0, "UInt", 0, "Ptr", bufSize.Ptr)
            size := NumGet(bufSize, 0, "UInt")
            buf := Buffer(size)
            if !DllCall("advapi32.dll\GetTokenInformation", "Ptr", hToken, "UInt", 25, "Ptr", buf.Ptr, "UInt", size, "Ptr", bufSize.Ptr) {
                DllCall("kernel32.dll\CloseHandle", "Ptr", hToken)
                return -1
            }
            DllCall("kernel32.dll\CloseHandle", "Ptr", hToken)
            sid := NumGet(buf, 0, "Ptr")
            subAuthCount := NumGet(sid + 1, 0, "UChar")
            il := NumGet(sid + 8 + (subAuthCount - 1) * 4, 0, "UInt")
            if il >= 0x3000
                return 4
            else if il >= 0x2000
                return 3
            else if il >= 0x1000
                return 2
            else if il >= 0x4000
                return 1
            else
                return 0
        } catch {
            return -1
        }
    }
}

class ClipFmt {
    static names := Map()

    static _Init() {
        ClipFmt.names := Map()
        ClipFmt.names[1] := "CF_TEXT"
        ClipFmt.names[2] := "CF_BITMAP"
        ClipFmt.names[3] := "CF_METAFILEPICT"
        ClipFmt.names[4] := "CF_SYLK"
        ClipFmt.names[5] := "CF_DIF"
        ClipFmt.names[6] := "CF_TIFF"
        ClipFmt.names[7] := "CF_OEMTEXT"
        ClipFmt.names[8] := "CF_DIB"
        ClipFmt.names[9] := "CF_PALETTE"
        ClipFmt.names[10] := "CF_PENDATA"
        ClipFmt.names[11] := "CF_RIFF"
        ClipFmt.names[12] := "CF_WAVE"
        ClipFmt.names[13] := "CF_UNICODETEXT"
        ClipFmt.names[14] := "CF_ENHMETAFILE"
        ClipFmt.names[15] := "CF_HDROP"
        ClipFmt.names[16] := "CF_LOCALE"
        ClipFmt.names[17] := "CF_DIBV5"
        ClipFmt.names[18] := "CF_MAX"
        return true
    }

    static GetName(fmt) {
        ; Map has no Count() method in AutoHotkey v2; its size is .Size.
        ; The earlier version called Count() and threw before reading anything,
        ; so no format name could ever be resolved (F41).
        if ClipFmt.names.Count = 0
            ClipFmt._Init()
        if ClipFmt.names.Has(fmt)
            return ClipFmt.names[fmt]
        buf := Buffer(256 * 2)
        len := DllCall("user32.dll\GetClipboardFormatNameW", "UInt", fmt, "Ptr", buf.Ptr, "Int", 256)
        if len > 0 {
            name := StrGet(buf.Ptr, len, "UTF-16")
            ClipFmt.names[fmt] := name
            return name
        }
        return "fmt_" fmt
    }

    static Enum() {
        formats := []
        fmt := DllCall("user32.dll\EnumClipboardFormats", "UInt", 0, "UInt")
        while fmt {
            formats.Push({id: fmt, name: ClipFmt.GetName(fmt)})
            fmt := DllCall("user32.dll\EnumClipboardFormats", "UInt", fmt, "UInt")
        }
        return formats
    }
}

class RingBuffer {
    static capacity := 256
    static items := []
    ; AutoHotkey arrays are 1-based: valid indexes are 1 through capacity.
    ; An earlier version started at 0 and threw "Invalid index" on the first
    ; push (F41).
    static head := 1
    static tail := 1
    ; Named `filled`, not `count`: a field and the method Count() collide
    ; case-insensitively in an AutoHotkey v2 class body, and the class then
    ; fails to load with "Property is read-only. Specifically: count" (F40).
    static filled := 0

    static Push(item) {
        ; AutoHotkey v2 arrays cannot be extended by index assignment:
        ; `a := [], a[1] := x` raises "Invalid index". Only Push() grows an
        ; array, and assignment is valid inside the existing length (F41).
        RingBuffer._EnsureSlots()
        if RingBuffer.filled = RingBuffer.capacity {
            RingBuffer.tail := RingBuffer.tail + 1
            if RingBuffer.tail > RingBuffer.capacity
                RingBuffer.tail := 1
        } else {
            RingBuffer.filled++
        }
        ; Assign into a local reference, not through the class name.
        ; `RingBuffer.items[i] := x` is rejected as well, because the class
        ; field is resolved as a property rather than a writable container.
        ; Arrays are references, so the element still lands in the shared one.
        items := RingBuffer.items
        items[RingBuffer.head] := item
        RingBuffer.head := RingBuffer.head + 1
        if RingBuffer.head > RingBuffer.capacity
            RingBuffer.head := 1
    }

    ; Grows the backing array to the configured capacity, once.
    static _EnsureSlots() {
        items := RingBuffer.items
        while (items.Length < RingBuffer.capacity)
            items.Push("")
    }

    static Pop() {
        if RingBuffer.filled = 0
            return
        items := RingBuffer.items
        item := items[RingBuffer.tail]
        items[RingBuffer.tail] := ""
        RingBuffer.tail := RingBuffer.tail + 1
        if RingBuffer.tail > RingBuffer.capacity
            RingBuffer.tail := 1
        RingBuffer.filled--
        return item
    }

    static Peek() {
        if RingBuffer.filled = 0
            return
        items := RingBuffer.items
        return items[RingBuffer.tail]
    }

    static Count() {
        return RingBuffer.filled
    }
}

class SingleInstance {
    static mutex := 0
    static name := "Global\ClipboardManager_Stage0"

    static TryAcquire() {
        SingleInstance.mutex := DllCall("kernel32.dll\CreateMutexW", "Ptr", 0, "Int", 1, "Str", SingleInstance.name, "Ptr")
        err := DllCall("kernel32.dll\GetLastError", "UInt")
        if err = 183 {
            DllCall("kernel32.dll\CloseHandle", "Ptr", SingleInstance.mutex)
            SingleInstance.mutex := 0
            return false
        }
        return true
    }

    static Release() {
        if SingleInstance.mutex {
            DllCall("kernel32.dll\ReleaseMutex", "Ptr", SingleInstance.mutex)
            DllCall("kernel32.dll\CloseHandle", "Ptr", SingleInstance.mutex)
            SingleInstance.mutex := 0
        }
    }
}

class EnvInfo {
    static Collect() {
        info := {}
        info.qpc_resolution_us := QPC.ResolutionUs()
        info.ahk_path := "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe"
        info.ahk_version := A_AhkVersion
        info.ahk_file_version := FileGetVersion(info.ahk_path)
        info.sqlite_dll := A_ScriptDir "\sqlite3.dll"
        info.sqlite_version := ""
        info.sqlite_compile_options := ""
        info.os_version := A_OSVersion
        info.os_build := DllCall("kernel32.dll\GetVersion", "UInt") & 0xFFFF
        try {
            info.os_product := RegRead("HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "ProductName")
        } catch {
            info.os_product := "Unknown"
        }
        try {
            info.os_build := RegRead("HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "CurrentBuildNumber")
        } catch {
            info.os_build := "0"
        }
        info.disk_type := "SSD"
        try {
            info.clipboard_history := RegRead("HKCU\Software\Microsoft\Clipboard", "EnableClipboardHistory")
        } catch {
            info.clipboard_history := "?"
        }
        try {
            info.clipboard_policy := RegRead("HKLM\SOFTWARE\Policies\Microsoft\Windows\System", "AllowClipboardHistory")
        } catch {
            info.clipboard_policy := "?"
        }
        info.folder_onedrive := InStr(A_ScriptDir, "OneDrive") ? "yes" : "no"
        info.monitors := ""
        try {
            ; The callback is a named function, not a fat arrow with a block.
            ; An arrow function body must be a single expression; a `{ ... }`
            ; block there is parsed as an object literal and fails with
            ; "Missing propertyname: in object literal" (F40).
            info.monitors := DescribeMonitors()
        } catch {
            info.monitors := "?"
        }
        info.dpi := A_ScreenDPI
        try {
            info.wer_localdumps := RegRead("HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps", "DumpFolder")
        } catch {
            info.wer_localdumps := "not_configured"
        }
        return info
    }

    static WriteReport(info) {
        lines := []
        lines.Push("=== ENVIRONMENT ===")
        lines.Push("QPC Resolution (us): " info.qpc_resolution_us)
        lines.Push("OS: " info.os_product " Build " info.os_build)
        lines.Push("AHK Runtime: " info.ahk_path " (v" info.ahk_version ", file v" info.ahk_file_version ")")
        lines.Push("SQLite DLL: " info.sqlite_dll)
        lines.Push("Disk: " info.disk_type)
        lines.Push("Clipboard History (HKCU): " info.clipboard_history)
        lines.Push("Clipboard Policy (HKLM): " info.clipboard_policy)
        lines.Push("Folder on OneDrive: " info.folder_onedrive)
        lines.Push("Monitors:`n" info.monitors)
        lines.Push("DPI: " info.dpi)
        lines.Push("WER LocalDumps: " info.wer_localdumps)
        return JoinLines(lines)
    }
}

EnumDisplayMonitors(hdc, rect, callbackAddress) {
    return DllCall("user32.dll\EnumDisplayMonitors", "Ptr", hdc, "Ptr", rect, "Ptr", callbackAddress, "Ptr", 0, "Int")
}

; Returns one line per monitor, in the same form the report uses.
;
; The callback is created explicitly with CallbackCreate. Passing a function
; object to a DllCall "Ptr" parameter did not produce a usable callback here,
; and the failure was swallowed by a try/catch that wrote "?" - the monitor
; list was silently empty in every environment report (F41).
DescribeMonitors() {
    global monitorLines, monitorIndex
    monitorLines := ""
    monitorIndex := 0
    callbackAddress := CallbackCreate(MonitorEnumProc, "Fast", 4)
    try {
        EnumDisplayMonitors(0, 0, callbackAddress)
    } finally {
        CallbackFree(callbackAddress)
    }
    return monitorLines
}

MonitorEnumProc(hm, hdc, rect, lparam) {
    global monitorLines, monitorIndex
    monitorIndex++
    mi := Buffer(40, 0)
    ; NumPut in AutoHotkey v2 is NumPut(type, value, target, offset); the older
    ; value-first order raises "Invalid parameter(s)" (F41).
    NumPut("UInt", 40, mi, 0)
    DllCall("user32.dll\GetMonitorInfoW", "Ptr", hm, "Ptr", mi.Ptr, "Int")
    left := NumGet(mi, 4, "Int")
    top := NumGet(mi, 8, "Int")
    right := NumGet(mi, 12, "Int")
    bottom := NumGet(mi, 16, "Int")
    monitorLines .= "Monitor " monitorIndex ": " left "," top " " (right - left) "x" (bottom - top) "`n"
    return 1   ; keep enumerating
}

GetArg(name, default := "") {
    for i, arg in A_Args {
        if arg = "--" name {
            ; A_Args may end at the flag with no value after it.
            if (i + 1 <= A_Args.Length)
                return A_Args[i + 1]
            return default
        }
        if InStr(arg, "--" name "=")
            return SubStr(arg, InStr(arg, "=") + 1)
    }
    return default
}

HasArg(name) {
    for arg in A_Args
        if arg = "--" name || InStr(arg, "--" name "=")
            return true
    return false
}

; Joins an array of strings with a separator.
; AutoHotkey v2 arrays have no Join method; this was called as lines.Join()
; and would have thrown on every use (F40).
JoinLines(items, sep := "`n") {
    out := ""
    for i, item in items {
        if (i > 1)
            out .= sep
        out .= item
    }
    return out
}
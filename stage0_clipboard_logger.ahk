#Requires AutoHotkey v2.0
#SingleInstance Force

LOG_FILE := "G:\PortableAI\Apps\Clipboard\clipboard_log.csv"
try FileDelete LOG_FILE
FileAppend("Timestamp,Sequence,EventType,OwnerProcess,ForegroundProcess,ForegroundTitle,FormatID,FormatName,ByteCount,TotalFormats,TotalTimeUs`n", LOG_FILE)

OnClipboardChange(OnClipChange)
return

OnClipChange(type) {
    global LOG_FILE
    buf := Buffer(8)
    DllCall("QueryPerformanceCounter", "Ptr", buf.Ptr)
    startTime := NumGet(buf, 0, "Int64")
    
    opened := false
    Loop 10 {
        if DllCall("OpenClipboard", "Ptr", 0, "Int") {
            opened := true
            break
        }
        Sleep(5)
    }
    if !opened {
        return
    }
    
    ownerHwnd := DllCall("GetClipboardOwner", "Ptr")
    ownerName := "unknown"
    if ownerHwnd {
        try {
            ownerName := WinGetProcessName("ahk_id " ownerHwnd)
        } catch {
            ownerName := "unknown"
        }
        if (ownerName = "") {
            ownerName := "unknown"
        }
    }
    
    fgHwnd := DllCall("GetForegroundWindow", "Ptr")
    fgName := "unknown"
    if fgHwnd {
        try {
            fgName := WinGetProcessName("ahk_id " fgHwnd)
        } catch {
            fgName := "unknown"
        }
        if (fgName = "") {
            fgName := "unknown"
        }
    }
    
    fgTitle := ""
    if fgHwnd {
        titleBuf := Buffer(260 * 2, 0)
        DllCall("GetWindowTextW", "Ptr", fgHwnd, "Ptr", titleBuf.Ptr, "Int", 260)
        fgTitle := StrGet(titleBuf, "UTF-16")
    }
    
    fmt := 0
    totalFormats := 0
    seq := A_TickCount
    while fmt := DllCall("EnumClipboardFormats", "UInt", fmt, "UInt") {
        totalFormats++
        hData := DllCall("GetClipboardData", "UInt", fmt, "Ptr")
        byteCount := 0
        if hData {
            byteCount := DllCall("GlobalSize", "Ptr", hData, "UPtr")
        }
        fmtName := GetFmtName(fmt)
        FileAppend(seq "," type "," ownerName "," fgName "," fgTitle "," fmt "," fmtName "," byteCount "," totalFormats ",0`n", LOG_FILE)
    }
    
    buf2 := Buffer(8)
    DllCall("QueryPerformanceCounter", "Ptr", buf2.Ptr)
    endTime := NumGet(buf2, 0, "Int64")
    buf3 := Buffer(8)
    DllCall("QueryPerformanceFrequency", "Ptr", buf3.Ptr)
    freq := NumGet(buf3, 0, "Int64")
    totalTimeUs := Round((endTime - startTime) * 1000000 / freq)
    FileAppend(seq "," type "," ownerName "," fgName "," fgTitle ",0,SUMMARY,0," totalFormats "," totalTimeUs "`n", LOG_FILE)
    
    DllCall("CloseClipboard")
}

GetFmtName(fmtId) {
    static names := Map(
        1, "CF_TEXT",
        8, "CF_DIB",
        13, "CF_UNICODETEXT",
        15, "CF_HDROP",
        17, "CF_DIBV5"
    )
    if names.Has(fmtId) {
        return names[fmtId]
    }
    buf := Buffer(256, 0)
    len := DllCall("GetClipboardFormatName", "UInt", fmtId, "Ptr", buf.Ptr, "Int", 256, "Int")
    if len > 0 {
        return StrGet(buf, "UTF-16")
    }
    return "Format_" fmtId
}

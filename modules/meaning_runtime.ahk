#Requires AutoHotkey v2.0
; modules/meaning_runtime.ahk - harness-only duplex overlapped named pipe runtime.
; No clipboard, no history, no UI, no network, no model file access. Calls MeaningProto.* only.

class MeaningRuntime {
    static lastError := ""
    static state := "idle"
    static hPipe := 0
    static pSec := 0
    static pumpFn := 0
    static pSa := 0
    static childPid := 0
    static pipeName := ""
    static readOv := 0
    static writeOv := 0
    static connectOv := 0
    static connectIssued := 0
    static readDone := 0
    static readBuf := 0
    static accBuf := 0
    static accLen := 0
    static wrBuf := 0
    static pendingId := 0
    static pendingCb := 0
    static nextId := 1
    static tConnect := 0
    static tRequest := 0
    static tShutdown := 0

    static BufPtr(buf) {
        if (buf = 0)
            return 0
        return buf.Ptr
    }

    static Reset() {
        MeaningRuntime.readOv := 0
        MeaningRuntime.writeOv := 0
        MeaningRuntime.readBuf := 0
        MeaningRuntime.accBuf := 0
        MeaningRuntime.accLen := 0
        MeaningRuntime.wrBuf := 0
        MeaningRuntime.pendingId := 0
        MeaningRuntime.pendingCb := 0
        MeaningRuntime.childPid := 0
    }

    static Start(modelPath, tokenizerPath, pythonExe, sidecarScript) {
        MeaningRuntime.lastError := ""
        if (modelPath = "" || tokenizerPath = "" || pythonExe = "" || sidecarScript = "") {
            MeaningRuntime.lastError := "env_missing"
            return false
        }
        if (!FileExist(pythonExe) || !FileExist(sidecarScript)) {
            MeaningRuntime.lastError := "env_missing"
            return false
        }
        if (!MeaningRuntime.StartPipe()) {
            MeaningRuntime.lastError := (MeaningRuntime.lastError = "") ? "pipe_create_failed" : MeaningRuntime.lastError
            MeaningRuntime.StopAll()
            return false
        }
        cmd := '"' pythonExe '" "' sidecarScript '" --model "' modelPath '" --tokenizer "' tokenizerPath '" --pipe "' MeaningRuntime.pipeName '"'
        rootDir := ""
        scDir := ""
        p := InStr(sidecarScript, "\",, -1)
        if (p > 1)
            scDir := SubStr(sidecarScript, 1, p - 1)
        p2 := InStr(scDir, "\",, -1)
        if (p2 > 1) {
            candidate := SubStr(scDir, 1, p2 - 1)
            if (DirExist(candidate))
                rootDir := candidate
        }
        pid := MeaningRuntime.LaunchChild(cmd, rootDir)
        if (!pid) {
            MeaningRuntime.lastError := "child_start_failed"
            MeaningRuntime.StopAll()
            return false
        }
        MeaningRuntime.childPid := pid
        MeaningRuntime.state := "connecting"
        MeaningRuntime.tConnect := A_TickCount
        return true
    }

    static StartPipe() {
        MeaningRuntime.Reset()
        MeaningRuntime.lastError := ""
        MeaningRuntime.pipeName := "\\.\pipe\clipboard-meaning-" . Random(100000000, 999999999) . "-" . Random(100000000, 999999999)
        MeaningRuntime.pSec := 0
        sa := Buffer(16 + A_PtrSize, 0)
        NumPut("UInt", sa.Size, sa, 0)
        MeaningRuntime.pSa := sa
        sidStr := MeaningRuntime.CurrentUserSid()
        if (sidStr != "") {
            sddl := "D:P(A;;GA;;;SY)(A;;GA;;;" . sidStr . ")"
            pSD := 0
            cbSD := 0
            if DllCall("advapi32\ConvertStringSecurityDescriptorToSecurityDescriptorW", "Str", sddl, "UInt", 1, "Ptr*", &pSD, "UInt*", &cbSD, "Int") {
                MeaningRuntime.pSec := pSD
                NumPut("Ptr", pSD, sa, A_PtrSize)
            } else {
                MeaningRuntime.lastError := "pipe_security_failed"
                return false
            }
        }
        h := DllCall("CreateNamedPipe", "Str", MeaningRuntime.pipeName, "UInt", 1073741827, "UInt", 8, "UInt", 1, "UInt", 65536, "UInt", 65536, "UInt", 0, "Ptr", sa, "Ptr")
        if (h = -1 || h = 0) {
            MeaningRuntime.lastError := "pipe_create_failed"
            return false
        }
        MeaningRuntime.hPipe := h
        MeaningRuntime.readBuf := Buffer(65536, 0)
        MeaningRuntime.accBuf := Buffer(65540, 0)
        MeaningRuntime.accLen := 0
        MeaningRuntime.connectOv := 0
        MeaningRuntime.connectIssued := 0
        MeaningRuntime.readDone := 0
        return true
    }

    static LaunchChild(cmdLine, workDir) {
        try {
            cbuf := Buffer((StrLen(cmdLine) + 2) * 2, 0)
            StrPut(cmdLine, cbuf, "UTF-16")
            si := Buffer(104, 0)
            NumPut("UInt", 104, si, 0)
            pi := Buffer(24, 0)
            wd := (workDir != "") ? workDir : 0
            r := DllCall("CreateProcessW", "Ptr", 0, "Ptr", cbuf.Ptr, "Ptr", 0, "Ptr", 0, "Int", 0, "UInt", 0x08000000, "Ptr", 0, "WStr", wd, "Ptr", si.Ptr, "Ptr", pi.Ptr, "Int")
            if (!r)
                return 0
            childPid := NumGet(pi, 16, "UInt")
            hProc := NumGet(pi, 0, "Ptr")
            hThread := NumGet(pi, 8, "Ptr")
            if (hProc)
                DllCall("CloseHandle", "Ptr", hProc, "Int")
            if (hThread)
                DllCall("CloseHandle", "Ptr", hThread, "Int")
            return childPid
        } catch as e {
            return 0
        }
    }

    static CurrentUserSid() {
try {
    tok := 0
    if !DllCall("advapi32\OpenProcessToken", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "UInt", 8, "Ptr*", &tok, "Int")
        return ""
    need := 0
    DllCall("advapi32\GetTokenInformation", "Ptr", tok, "UInt", 1, "Ptr", 0, "UInt", 0, "UInt*", &need, "Int")
    if (need <= 0)
        return ""
    tbuf := Buffer(need, 0)
    gotN := 0
    if !DllCall("advapi32\GetTokenInformation", "Ptr", tok, "UInt", 1, "Ptr", tbuf.Ptr, "UInt", tbuf.Size, "UInt*", &gotN, "Int")
        return ""
    pSid := NumGet(tbuf, 0, "Ptr")
    if (pSid = 0)
        return ""
    pStr := 0
    if !DllCall("advapi32\ConvertSidToStringSidW", "Ptr", pSid, "Ptr*", &pStr, "Int")
        return ""
    sidStr := StrGet(pStr)
    DllCall("kernel32\LocalFree", "Ptr", pStr)
    return sidStr
} catch as e {
    return ""
}
}

    static NewOv() {
        o := Buffer(A_PtrSize * 4 + 8, 0)
        NumPut("Ptr", DllCall("CreateEvent", "Ptr", 0, "Int", 1, "Int", 0, "Ptr", 0, "Ptr"), o, A_PtrSize * 3)
        return o
    }

    static FreeOv(ov) {
        if (ov = 0)
            return
        hEv := NumGet(ov, A_PtrSize * 3, "Ptr")
        if (hEv)
            DllCall("CloseHandle", "Ptr", hEv, "Int")
    }

    static IsConnected() {
        return MeaningRuntime.state = "ready"
    }

    static Request(opcode, payloadBuffer, callback) {
        if (!MeaningRuntime.IsConnected() || MeaningRuntime.pendingId != 0)
            return 0
        if (opcode < 1 || opcode > 14)
            return 0
        srcBuf := (payloadBuffer = 0) ? Buffer(0, 0) : payloadBuffer
        try {
            fr := MeaningProto.Frame(MeaningRuntime.nextId, opcode, srcBuf)
        } catch as e {
            MeaningRuntime.Fail("protocol_error")
            return 0
        }
        MeaningRuntime.pendingId := MeaningRuntime.nextId
        MeaningRuntime.pendingCb := callback
        MeaningRuntime.wrBuf := fr
        MeaningRuntime.writeOv := MeaningRuntime.NewOv()
        MeaningRuntime.nextId += 1
        MeaningRuntime.tRequest := A_TickCount
        MeaningRuntime.tShutdown := A_TickCount
        if !DllCall("WriteFile", "Ptr", MeaningRuntime.hPipe, "Ptr", fr.Ptr, "UInt", fr.Size, "UIntP", &nw := 0, "Ptr", MeaningRuntime.BufPtr(MeaningRuntime.writeOv), "Int") {
            err := DllCall("GetLastError", "UInt")
            if (err != 997 && err != 996) {
                MeaningRuntime.Fail((err = 109) ? "closed" : "protocol_error")
                return 0
            }
        }
        MeaningRuntime.state := "writing"
        return MeaningRuntime.pendingId
    }

    static Poll() {
        st := MeaningRuntime.state
        if (st = "connecting")
            MeaningRuntime.PollConnect()
        else if (st = "writing")
            MeaningRuntime.PollWrite()
        else if (st = "reading")
            MeaningRuntime.PollRead()
        if (MeaningRuntime.state != "closed" && MeaningRuntime.state != "idle")
            MeaningRuntime.CheckTimeouts()
    }

    static PollConnect() {
        if (!MeaningRuntime.connectIssued) {
            MeaningRuntime.connectOv := MeaningRuntime.NewOv()
            MeaningRuntime.connectIssued := 1
            if DllCall("ConnectNamedPipe", "Ptr", MeaningRuntime.hPipe, "Ptr", MeaningRuntime.BufPtr(MeaningRuntime.connectOv), "Int") {
                MeaningRuntime.GotConnection()
                return
            }
            err := DllCall("GetLastError", "UInt")
            if (err = 535) {
                MeaningRuntime.GotConnection()
                return
            }
            if (err != 997 && err != 996)
                MeaningRuntime.Fail("protocol_error")
            return
        }
        n := 0
        if DllCall("GetOverlappedResultEx", "Ptr", MeaningRuntime.hPipe, "Ptr", MeaningRuntime.BufPtr(MeaningRuntime.connectOv), "UIntP", &n, "UInt", 0, "Int") {
            MeaningRuntime.GotConnection()
            return
        }
        err2 := DllCall("GetLastError", "UInt")
        if (err2 = 535) {
            MeaningRuntime.GotConnection()
            return
        }
        if (err2 != 997 && err2 != 996)
            MeaningRuntime.Fail("protocol_error")
    }

    static GotConnection() {
        MeaningRuntime.FreeOv(MeaningRuntime.connectOv)
        MeaningRuntime.connectOv := 0
        MeaningRuntime.state := "ready"
    }

    static PollWrite() {
        n := 0
        if DllCall("GetOverlappedResultEx", "Ptr", MeaningRuntime.hPipe, "Ptr", MeaningRuntime.BufPtr(MeaningRuntime.writeOv), "UIntP", &n, "UInt", 0, "Int") {
            MeaningRuntime.FreeOv(MeaningRuntime.writeOv)
            MeaningRuntime.writeOv := 0
            MeaningRuntime.wrBuf := 0
            MeaningRuntime.state := "reading"
            MeaningRuntime.StartRead()
        } else {
            err := DllCall("GetLastError", "UInt")
            if (err != 997 && err != 996)
                MeaningRuntime.Fail((err = 109) ? "closed" : "protocol_error")
        }
    }

    static StartRead() {
        if (MeaningRuntime.state != "reading")
            return
        MeaningRuntime.FreeOv(MeaningRuntime.readOv)
        MeaningRuntime.readOv := MeaningRuntime.NewOv()
        MeaningRuntime.readDone := 0
        if !DllCall("ReadFile", "Ptr", MeaningRuntime.hPipe, "Ptr", MeaningRuntime.readBuf.Ptr, "UInt", 65536, "UIntP", &n := 0, "Ptr", MeaningRuntime.BufPtr(MeaningRuntime.readOv), "Int") {
            err := DllCall("GetLastError", "UInt")
            if (err != 997 && err != 996) {
                MeaningRuntime.Fail((err = 109) ? "closed" : "protocol_error")
            }
        }
    }

    static PollRead() {
        if (MeaningRuntime.readDone) {
            MeaningRuntime.StartRead()
            return
        }
        n := 0
        if !DllCall("GetOverlappedResultEx", "Ptr", MeaningRuntime.hPipe, "Ptr", MeaningRuntime.BufPtr(MeaningRuntime.readOv), "UIntP", &n, "UInt", 0, "Int") {
            err := DllCall("GetLastError", "UInt")
            if (err = 997 || err = 996)
                return
            MeaningRuntime.Fail((err = 109 || err = 232 || n = 0) ? "closed" : "protocol_error")
            return
        }
        if (n = 0) {
            MeaningRuntime.Fail("closed")
            return
        }
        MeaningRuntime.readDone := 1
        srcBuf := MeaningRuntime.readBuf
        dst := MeaningRuntime.accBuf
        off := MeaningRuntime.accLen
        i := 0
        while (i < n && off + i + 4 <= dst.Size) {
            NumPut("UChar", NumGet(srcBuf, i, "UChar"), dst, off + i)
            i += 1
        }
        MeaningRuntime.accLen += i
        if (i < n) {
            MeaningRuntime.Fail("protocol_error")
            return
        }
        if (MeaningRuntime.accLen < 4) {
            MeaningRuntime.StartRead()
            return
        }
        need := NumGet(dst, 0, "UInt") + 4
        if (need < 12 || need > MeaningProto.MAX_FRAME_BYTES) {
            MeaningRuntime.Fail("protocol_error")
            return
        }
        if (MeaningRuntime.accLen < need) {
            MeaningRuntime.StartRead()
            return
        }
        one := Buffer(need, 0)
        j := 0
        while (j < need) {
            NumPut("UChar", NumGet(dst, j, "UChar"), one, j)
            j += 1
        }
        rest := MeaningRuntime.accLen - need
        k := 0
        while (k < rest) {
            NumPut("UChar", NumGet(dst, need + k, "UChar"), dst, k)
            k += 1
        }
        MeaningRuntime.accLen := rest
        MeaningRuntime.HandleFrame(one)
        if (MeaningRuntime.state = "reading")
            MeaningRuntime.StartRead()
    }

    static HandleFrame(srcBuf) {
        cb := MeaningRuntime.pendingCb
        try {
            f := MeaningProto.ParseFrame(srcBuf)
        } catch as e {
            MeaningRuntime.Fail("protocol_error")
            return
        }
        if (f.requestId != MeaningRuntime.pendingId)
            return
        MeaningRuntime.pendingId := 0
        MeaningRuntime.pendingCb := 0
        MeaningRuntime.state := "ready"
        if (cb != 0)
            cb(f)
    }

    static CheckTimeouts() {
        st := MeaningRuntime.state
        if (st = "connecting" && A_TickCount - MeaningRuntime.tConnect > 10000)
            MeaningRuntime.Fail("timeout")
        else if ((st = "writing" || st = "reading") && MeaningRuntime.pendingId != 0 && A_TickCount - MeaningRuntime.tRequest > 10000)
            MeaningRuntime.Fail("timeout")
        else if (st = "shutdown" && A_TickCount - MeaningRuntime.tShutdown > 2000)
            MeaningRuntime.ShutdownNow()
    }

    static Fail(code) {
        cb := MeaningRuntime.pendingCb
        MeaningRuntime.lastError := code
        MeaningRuntime.state := "unavailable"
        MeaningRuntime.pendingId := 0
        MeaningRuntime.pendingCb := 0
        MeaningRuntime.CloseAll()
        if (cb != 0)
            cb(0)
    }

    static Noop(f) {
        return
    }

    static Shutdown(deadlineMs) {
        if (MeaningRuntime.state = "idle" || MeaningRuntime.state = "unavailable")
            return true
        if (deadlineMs < 100)
            deadlineMs := 100
        if (MeaningRuntime.state = "ready")
            MeaningRuntime.Request(MeaningProto.OP_SHUTDOWN, 0, MeaningRuntime.Noop)
        end := A_TickCount + deadlineMs
        MeaningRuntime.state := "shutdown"
        while (A_TickCount < end && MeaningRuntime.childPid != 0) {
            MeaningRuntime.Poll()
        }
        MeaningRuntime.ShutdownNow()
        return true
    }

    static ShutdownNow() {
        MeaningRuntime.CloseAll()
        MeaningRuntime.state := "idle"
        MeaningRuntime.lastError := "closed"
    }

    static StopAll() {
        MeaningRuntime.CloseAll()
        MeaningRuntime.state := "idle"
    }

    static CloseAll() {
        if (MeaningRuntime.hPipe) {
            DllCall("CancelIoEx", "Ptr", MeaningRuntime.hPipe, "Ptr", 0, "Int")
            DllCall("DisconnectNamedPipe", "Ptr", MeaningRuntime.hPipe, "Int")
            DllCall("CloseHandle", "Ptr", MeaningRuntime.hPipe, "Int")
            MeaningRuntime.hPipe := 0
        }
        MeaningRuntime.FreeOv(MeaningRuntime.readOv)
        MeaningRuntime.FreeOv(MeaningRuntime.writeOv)
        MeaningRuntime.FreeOv(MeaningRuntime.connectOv)
        MeaningRuntime.connectOv := 0
        MeaningRuntime.connectIssued := 0
        MeaningRuntime._Kill(MeaningRuntime.childPid, 0)
        MeaningRuntime.childPid := 0
        if (MeaningRuntime.pSec) {
            DllCall("kernel32\LocalFree", "Ptr", MeaningRuntime.pSec)
            MeaningRuntime.pSec := 0
        }
        MeaningRuntime.Reset()
    }

    static _KillTree(parentPid) {
        kids := []
        snap := DllCall("CreateToolhelp32Snapshot", "UInt", 2, "UInt", 0, "Ptr")
        if (snap = -1 || snap = 0)
            return kids
        e := Buffer(568, 0)
        NumPut("UInt", 568, e, 0)
        if DllCall("Process32First", "Ptr", snap, "Ptr", e, "Int") {
            loop {
                if (NumGet(e, 32, "UInt") = parentPid)
                    kids.Push(NumGet(e, 8, "UInt"))
            } until !DllCall("Process32Next", "Ptr", snap, "Ptr", e, "Int")
        }
        DllCall("CloseHandle", "Ptr", snap)
        return kids
    }

    static _Kill(pid, depth) {
        if (pid <= 0 || depth > 4)
            return
        for _, kid in MeaningRuntime._KillTree(pid)
            MeaningRuntime._Kill(kid, depth + 1)
        h := DllCall("OpenProcess", "UInt", 0x1F0FFF, "Int", 0, "UInt", pid, "Ptr")
        if (h) {
            DllCall("TerminateProcess", "Ptr", h, "UInt", 1, "Int")
            DllCall("CloseHandle", "Ptr", h, "Int")
        }
    }

    static PumpLoop(intervalMs, maxMs) {
        if (MeaningRuntime.pumpFn != 0)
            MeaningRuntime.StopPump()
        MeaningRuntime.pumpFn := ObjBindMethod(MeaningRuntime, "Poll")
        SetTimer(MeaningRuntime.pumpFn, intervalMs)
        return true
    }

    static StopPump() {
        if (MeaningRuntime.pumpFn != 0) {
            SetTimer(MeaningRuntime.pumpFn, 0)
            MeaningRuntime.pumpFn := 0
        }
        return true
    }
}

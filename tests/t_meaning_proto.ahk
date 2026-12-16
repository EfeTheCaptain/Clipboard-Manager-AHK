#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_meaning_proto.ahk — headless protocol unit test for modules/meaning_proto.ahk.
; No GUI, no DB, no clipboard, no sidecar, no process spawn, no hotkeys.

g_out := A_ScriptDir . "\t_meaning_proto_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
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

#Include %A_ScriptDir%\..\modules\meaning_proto.ahk

; ------------------------------------------------------------- known-byte fixture
known := MeaningProto.Frame(1, MeaningProto.OP_HELLO)
Check("known frame length is 12", known.Size, 12)
Check("known frame size[0] is 8", NumGet(known, 0, "UInt"), 8)
Check("known frame requestId is 1", NumGet(known, 4, "UInt"), 1)
Check("known frame opcode is 1", NumGet(known, 8, "UChar"), 1)
Check("known frame status is 0", NumGet(known, 9, "UChar"), 0)
Check("known frame reserved is 0", NumGet(known, 10, "UShort"), 0)
Check("known frame length field is 8", NumGet(known, 0, "UInt"), 8)

; --------------------------------------------------- round-trip: strings
for _, s in ["", "hello", "Purple Garage", Chr(0x0130) "stanbul"] {
    buf := MeaningProto.PutStr(s)
    got := MeaningProto.GetStr(buf, 0)
    Check("string round trip len=" StrLen(s), got.next, buf.Size)
    Check("string round trip value len=" StrLen(s), got.value, s)
}
Check("string 0x0130 is UTF-8 2 bytes", MeaningProto.PutStr(Chr(0x0130)).Size, 6)
Check("string 0x015F is UTF-8 2 bytes", MeaningProto.PutStr(Chr(0x015F)).Size, 6)
Check("string empty length 0", MeaningProto.PutStr("").Size, 4)

; --------------------------------------------------- round-trip: signed i64
for _, v in [0, 1, -1, 2147483647, -2147483648, 9223372036854775807, -9223372036854775808, 1099511627776] {
    buf := MeaningProto.PutI64(v)
    got := MeaningProto.GetI64(buf, 0)
    Check("i64 round trip " v, got.value, v)
}
buf2 := MeaningProto.PutI64(1099511627776)
Check("i64 2^40 round trip", MeaningProto.GetI64(buf2, 0).value, 1099511627776)

; --------------------------------------------------- round-trip: u32 / u8
buf32 := MeaningProto.PutU32(4294967295)
g32 := MeaningProto.GetU32(buf32, 0)
Check("u32 max round trip", g32.value, 4294967295)
Check("u32 consumed 4 bytes", g32.next, 4)
bufu := MeaningProto.PutU8(255)
gu := MeaningProto.GetU8(bufu, 0)
Check("u8 255 round trip", gu.value, 255)
Check("u8 consumed 1 byte", gu.next, 1)

; --------------------------------------------------- round-trip: float32 array
fv := [0.5, -1.25, 0.0]
bufF := MeaningProto.PutF32Array(fv)
Check("f32 array size is 12", bufF.Size, 12)
Check("f32 array first is 0.5", NumGet(bufF, 0, "Float"), 0.5)
Check("f32 array second is -1.25", NumGet(bufF, 4, "Float"), -1.25)
Check("f32 array third is 0.0", NumGet(bufF, 8, "Float"), 0.0)
CheckTrue("f32 bits 0.5 are 0x3F000000", NumGet(bufF, 0, "UInt") = 0x3F000000)
CheckTrue("f32 bits 0.0 are 0x00000000", NumGet(bufF, 8, "UInt") = 0)
back := MeaningProto.GetF32Array(bufF, 3, 0)
Check("f32 array count back", back.values.Length, 3)
Check("f32 array offset consumed", back.next, 12)
Check("f32 array first back", back.values[1], 0.5)

; --------------------------------------------------- ParseFrame success
frame := MeaningProto.Frame(42, MeaningProto.OP_RANK, MeaningProto.PutStr("query"))
parsed := MeaningProto.ParseFrame(frame)
Check("parse requestId", parsed.requestId, 42)
Check("parse opcode", parsed.opcode, MeaningProto.OP_RANK)
Check("parse status ok", parsed.status, 0)
Check("parse payload length", parsed.payload.Size, MeaningProto.PutStr("query").Size)
Check("parse payload string", MeaningProto.GetStr(parsed.payload, 0).value, "query")

; ------------------------------------------------- ParseFrame crafted error frame
crafted := MeaningProto.Frame(7, MeaningProto.OP_CACHE_RESET, MeaningProto.PutStr("x"))
badBuf := Buffer(crafted.Size, 0)
Loop crafted.Size
    NumPut("UChar", NumGet(crafted, A_Index - 1, "UChar"), badBuf, A_Index - 1)
NumPut("UChar", 1, badBuf, 9)
parsedBad := MeaningProto.ParseFrame(badBuf)
Check("crafted parse requestId", parsedBad.requestId, 7)
Check("crafted parse opcode", parsedBad.opcode, MeaningProto.OP_CACHE_RESET)
Check("crafted parse status", parsedBad.status, 1)
Check("crafted payload string", MeaningProto.GetStr(parsedBad.payload, 0).value, "x")

; ---------------- helper: assert a call throws a fixed protocol_error
_ExpectProtocolError(name, fn) {
    caught := false
    msg := ""
    try {
        fn()
    } catch as e {
        caught := true
        msg := e.Message
    }
    CheckTrue("reject " name, caught)
    CheckTrue("reject " name " protocol_error", InStr(msg, "protocol_error") > 0)
}

_AppendByteToFrame(frameBuf) {
    full := Buffer(frameBuf.Size + 1, 0)
    Loop frameBuf.Size
        NumPut("UChar", NumGet(frameBuf, A_Index - 1, "UChar"), full, A_Index - 1)
    NumPut("UChar", 0, full, frameBuf.Size)
    return full
}

_ExpectProtocolError("zero length", () => MeaningProto.ParseFrame(Buffer(0, 0)))
_ExpectProtocolError("short 7 bytes", () => MeaningProto.ParseFrame(Buffer(7, 0)))
_ExpectProtocolError("oversized length", () => MeaningProto.ParseFrame((buf := Buffer(4, 0), NumPut("UInt", 67108865, buf, 0), buf)))
_ExpectProtocolError("reserved non-zero", () => MeaningProto.ParseFrame((buf := MeaningProto.Frame(1, MeaningProto.OP_HELLO), NumPut("UShort", 1, buf, 10), buf)))
_ExpectProtocolError("status 2", () => MeaningProto.ParseFrame((buf := MeaningProto.Frame(1, MeaningProto.OP_HELLO), NumPut("UChar", 2, buf, 9), buf)))
_ExpectProtocolError("trailing extra byte", () => MeaningProto.ParseFrame(_AppendByteToFrame(MeaningProto.Frame(1, MeaningProto.OP_HELLO))))
_ExpectProtocolError("string length exceeds remaining", () => MeaningProto.GetStr(MeaningProto.PutU32(50), 0))
_ExpectProtocolError("string length exceeds remaining GetStr", () => MeaningProto.GetStr(MeaningProto.PutU32(50), (off := 0)))
_ExpectProtocolError("truncated i64 GetI64", () => MeaningProto.GetI64(Buffer(4, 0), (off := 0)))
_ExpectProtocolError("truncated u32 GetU32", () => MeaningProto.GetU32(Buffer(2, 0), (off := 0)))
_ExpectProtocolError("truncated u8 GetU8", () => MeaningProto.GetU8(Buffer(0, 0), (off := 0)))
_ExpectProtocolError("GetF32Array beyond buffer", () => MeaningProto.GetF32Array(Buffer(4, 0), 2, (off := 0)))

; ------------------------------------------------------- negative length rejected
_ExpectProtocolError("negative u32 PutU32", () => MeaningProto.PutU32(-1))
_ExpectProtocolError("u32 max plus one PutU32", () => MeaningProto.PutU32(4294967296))
_ExpectProtocolError("i64 positive overflow", () => MeaningProto.PutI64(9223372036854775807.0))
_ExpectProtocolError("i64 negative overflow", () => MeaningProto.PutI64(-9223372036854775808.0))
_ExpectProtocolError("i64 non-numeric", () => MeaningProto.PutI64("9223372036854775807"))
CheckTrue("i64 i64 max accepted", MeaningProto.GetI64(MeaningProto.PutI64(9223372036854775807), 0).value = 9223372036854775807)
CheckTrue("i64 i64 min accepted", MeaningProto.GetI64(MeaningProto.PutI64(-9223372036854775807 - 1), 0).value = -9223372036854775807 - 1)

; --------------------------------------------------------------------- summary
if (g_fail = 0) {
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ALL_ASSERTIONS_PASS")
    ExitApp(0)
} else {
    Say("")
    Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
    Say("ASSERTIONS_FAILED")
    ExitApp(1)
}
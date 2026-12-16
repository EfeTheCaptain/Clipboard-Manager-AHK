#Requires AutoHotkey v2.0
; modules/meaning_proto.ahk — M1 protocol encoder/decoder for the meaning sidecar.
; Pure functions: no I/O, no DllCall, no UI, no clipboard. Little-endian throughout.

class MeaningProto {
    static VERSION := 1
    static MAX_FRAME_BYTES := 67108864
    static OP_HELLO := 1
    static OP_EMBED_OPEN := 2
    static OP_CACHE_RESET := 3
    static OP_CACHE_ADD := 4
    static OP_CACHE_REMOVE := 5
    static OP_RANK := 6
    static OP_STATUS := 7
    static OP_SHUTDOWN := 8
    static OP_EMBED_CHUNK := 9
    static OP_EMBED_FINISH := 10
    static OP_CACHE_POLICY := 11
    static OP_RANK_BEGIN := 12
    static OP_RANK_VECTORS := 13
    static OP_RANK_FINISH := 14
    static OK := 0
    static ERROR := 1

    static _Fail(what) {
        throw Error("protocol_error: " what)
    }

    static _BytesFromBuffer(buf) {
        if !(buf is Buffer)
            buf := MeaningProto._BufferFromBytes(buf)
        out := []
        n := buf.Size
        i := 0
        while (i < n) {
            out.Push(NumGet(buf, i, "UChar"))
            i += 1
        }
        return out
    }

    static _BufferFromBytes(arr) {
        if !(arr is Array)
            MeaningProto._Fail("buffer or byte array expected")
        out := Buffer(arr.Length, 0)
        i := 0
        while (i < arr.Length) {
            v := arr[i + 1]
            if !IsNumber(v) || IsFloat(v) || v < 0 || v > 255
                MeaningProto._Fail("byte out of range")
            NumPut("UChar", Integer(v), out, i)
            i += 1
        }
        return out
    }

    static _AppendBytes(a, b) {
        out := []
        for v in a
            out.Push(v)
        for v in b
            out.Push(v)
        return out
    }

    static _AsBuffer(x) {
        if (x is Buffer)
            return x
        return MeaningProto._BufferFromBytes(x)
    }

    static PutU32(v) {
        if !IsNumber(v) || IsFloat(v) || v < 0 || v > 0xFFFFFFFF
            MeaningProto._Fail("u32 out of range")
        buf := Buffer(4, 0)
        NumPut("UInt", Integer(v), buf, 0)
        return buf
    }

    static PutI64(v) {
        if (v is Object)
            MeaningProto._Fail("i64 out of range")
        if !(v is Integer)
            MeaningProto._Fail("i64 out of range")
        if !IsNumber(v) || IsFloat(v)
            MeaningProto._Fail("i64 out of range")
        if (v < -9223372036854775807 - 1 || v > 9223372036854775807)
            MeaningProto._Fail("i64 out of range")
        buf := Buffer(8, 0)
        NumPut("Int64", v, buf, 0)
        return buf
    }

    static PutU8(v) {
        if !IsNumber(v) || IsFloat(v) || v < 0 || v > 255
            MeaningProto._Fail("u8 out of range")
        buf := Buffer(1, 0)
        NumPut("UChar", Integer(v), buf, 0)
        return buf
    }

    static PutF32Array(arr) {
        if !(arr is Array)
            MeaningProto._Fail("f32 array expected")
        buf := Buffer(arr.Length * 4, 0)
        i := 0
        while (i < arr.Length) {
            v := arr[i + 1]
            if !IsNumber(v)
                MeaningProto._Fail("f32 value expected")
            NumPut("Float", v * 1.0, buf, i * 4)
            i += 1
        }
        return buf
    }

    static PutStr(s) {
        s := String(s)
        tmp := Buffer(StrPut(s, "UTF-8"), 0)
        StrPut(s, tmp, "UTF-8")
        n := tmp.Size - 1
        arr := MeaningProto._BytesFromBuffer(MeaningProto.PutU32(n))
        i := 0
        while (i < n) {
            arr.Push(NumGet(tmp, i, "UChar"))
            i += 1
        }
        return MeaningProto._BufferFromBytes(arr)
    }

    static _Offset(offset, what) {
        if !IsNumber(offset) || IsFloat(offset) || offset < 0
            MeaningProto._Fail(what " truncated")
        return Integer(offset)
    }

    static GetU32(srcBuf, offset) {
        buf := MeaningProto._AsBuffer(srcBuf)
        offset := MeaningProto._Offset(offset, "u32")
        if (offset + 4 > buf.Size)
            MeaningProto._Fail("u32 truncated")
        return {value: NumGet(buf, offset, "UInt"), next: offset + 4}
    }

    static GetI64(srcBuf, offset) {
        buf := MeaningProto._AsBuffer(srcBuf)
        offset := MeaningProto._Offset(offset, "i64")
        if (offset + 8 > buf.Size)
            MeaningProto._Fail("i64 truncated")
        return {value: NumGet(buf, offset, "Int64"), next: offset + 8}
    }

    static GetU8(srcBuf, offset) {
        buf := MeaningProto._AsBuffer(srcBuf)
        offset := MeaningProto._Offset(offset, "u8")
        if (offset + 1 > buf.Size)
            MeaningProto._Fail("u8 truncated")
        return {value: NumGet(buf, offset, "UChar"), next: offset + 1}
    }

    static GetStr(srcBuf, offset) {
        buf := MeaningProto._AsBuffer(srcBuf)
        offset := MeaningProto._Offset(offset, "string length")
        if (offset + 4 > buf.Size)
            MeaningProto._Fail("string length truncated")
        n := NumGet(buf, offset, "UInt")
        start := offset + 4
        if (n > buf.Size - start)
            MeaningProto._Fail("string truncated")
        bytes := []
        i := 0
        while (i < n) {
            bytes.Push(NumGet(buf, start + i, "UChar"))
            i += 1
        }
        MeaningProto._CheckUtf8(bytes)
        s := ""
        if (n > 0)
            s := StrGet(MeaningProto._BufferFromBytes(bytes), n, "UTF-8")
        return {value: s, next: start + n}
    }

    static GetF32Array(srcBuf, count, offset := 0) {
        buf := MeaningProto._AsBuffer(srcBuf)
        if !IsNumber(count) || IsFloat(count) || count < 0
            MeaningProto._Fail("f32 count invalid")
        count := Integer(count)
        offset := MeaningProto._Offset(offset, "f32")
        if (count > buf.Size || count * 4 > buf.Size - offset)
            MeaningProto._Fail("f32 truncated")
        vals := []
        i := 0
        while (i < count) {
            vals.Push(NumGet(buf, offset + i * 4, "Float"))
            i += 1
        }
        return {values: vals, next: offset + count * 4}
    }

    static _Cont(b, i) {
        return b[i] >= 0x80 && b[i] <= 0xBF
    }

    static _CheckUtf8(b) {
        n := b.Length
        i := 1
        while (i <= n) {
            c := b[i]
            if (c < 0x80) {
                i += 1
            } else if (c >= 0xC2 && c <= 0xDF) {
                if (i + 1 > n || !MeaningProto._Cont(b, i + 1))
                    MeaningProto._Fail("invalid utf-8")
                i += 2
            } else if (c >= 0xE0 && c <= 0xEF) {
                if (i + 2 > n || !MeaningProto._Cont(b, i + 1) || !MeaningProto._Cont(b, i + 2))
                    MeaningProto._Fail("invalid utf-8")
                if ((c = 0xE0 && b[i + 1] < 0xA0) || (c = 0xED && b[i + 1] >= 0xA0))
                    MeaningProto._Fail("invalid utf-8")
                i += 3
            } else if (c >= 0xF0 && c <= 0xF4) {
                if (i + 3 > n || !MeaningProto._Cont(b, i + 1) || !MeaningProto._Cont(b, i + 2) || !MeaningProto._Cont(b, i + 3))
                    MeaningProto._Fail("invalid utf-8")
                if ((c = 0xF0 && b[i + 1] < 0x90) || (c = 0xF4 && b[i + 1] >= 0x90))
                    MeaningProto._Fail("invalid utf-8")
                i += 4
            } else {
                MeaningProto._Fail("invalid utf-8")
            }
        }
    }

    static Frame(requestId, opcode, payload := "") {
        body := MeaningProto._BytesFromBuffer(MeaningProto.PutU32(requestId))
        body := MeaningProto._AppendBytes(body, MeaningProto._BytesFromBuffer(MeaningProto.PutU8(opcode)))
        body := MeaningProto._AppendBytes(body, MeaningProto._BytesFromBuffer(MeaningProto.PutU8(MeaningProto.OK)))
        body.Push(0)
        body.Push(0)
        if IsObject(payload)
            body := MeaningProto._AppendBytes(body, MeaningProto._BytesFromBuffer(payload))
        else if (payload != "")
            MeaningProto._Fail("payload must be Buffer or Array")
        if (body.Length - 8 > MeaningProto.MAX_FRAME_BYTES)
            MeaningProto._Fail("frame too large")
        head := MeaningProto._BytesFromBuffer(MeaningProto.PutU32(body.Length))
        return MeaningProto._BufferFromBytes(MeaningProto._AppendBytes(head, body))
    }

    static ParseFrame(srcBuf) {
        buf := MeaningProto._AsBuffer(srcBuf)
        if (buf.Size < 4)
            MeaningProto._Fail("frame too short")
        length := NumGet(buf, 0, "UInt")
        if (length < 8)
            MeaningProto._Fail("frame length too short")
        if (length > MeaningProto.MAX_FRAME_BYTES)
            MeaningProto._Fail("frame too large")
        if (length + 4 != buf.Size)
            MeaningProto._Fail("frame size mismatch")
        requestId := NumGet(buf, 4, "UInt")
        opcode := NumGet(buf, 8, "UChar")
        status := NumGet(buf, 9, "UChar")
        if (status != 0 && status != 1)
            MeaningProto._Fail("invalid status")
        reserved := NumGet(buf, 10, "UShort")
        if (reserved != 0)
            MeaningProto._Fail("non-zero reserved")
        plen := length - 8
        payload := Buffer(plen, 0)
        i := 0
        while (i < plen) {
            NumPut("UChar", NumGet(buf, 12 + i, "UChar"), payload, i)
            i += 1
        }
        return {requestId: requestId, opcode: opcode, status: status, payload: payload}
    }
}

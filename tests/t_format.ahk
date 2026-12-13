#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_format.ahk
; Synthetic tests for modules/format.ahk (row labels and preview text).
; No clipboard, no database, no window. Run: AutoHotkey64.exe tests\t_format.ahk

#Include %A_ScriptDir%\..\modules\format.ahk

g_out := A_ScriptDir . "\t_format_results.txt"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_format_results.txt", "UTF-8")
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

Row(fields) {
    m := Map()
    if fields is Map {
        for k, v in fields
            m[k] := v
    } else {
        for k, v in fields.OwnProps()
            m[k] := v
    }
    return m
}

; --------------------------------------------------------------- ago wording
now := 1800000000000000
S := 1000000
Check("ago under 5s is just now", Fmt.Ago(now - 3 * S, now), "just now")
Check("ago seconds", Fmt.Ago(now - 42 * S, now), "42s ago")
Check("ago minutes", Fmt.Ago(now - 7 * 60 * S, now), "7m ago")
Check("ago hours", Fmt.Ago(now - 5 * 3600 * S, now), "5h ago")
Check("ago days", Fmt.Ago(now - 3 * 86400 * S, now), "3d ago")
CheckTrue("ago over a week falls back to a date", InStr(Fmt.Ago(now - 30 * 86400 * S, now), "-") = 5)
CheckTrue("a day old still uses days", Fmt.Ago(now - 86400 * S, now) = "1d ago")
Check("ago zero timestamp is blank", Fmt.Ago(0, now), "")
Check("ago future is not negative", Fmt.Ago(now + 60 * S, now), "just now")

; ------------------------------------------------------------------- sizes
Check("size bytes", Fmt.Size(512), "512 B")
Check("size one kb", Fmt.Size(1024), "1.0 KB")
Check("size kb", Fmt.Size(2048), "2.0 KB")
Check("size mb", Fmt.Size(5 * 1024 * 1024), "5.0 MB")

; ------------------------------------------------------------- kind labels
Check("kind label text", Fmt.KindLabel(Row({kind: "text"})), "text")
Check("kind label image", Fmt.KindLabel(Row({kind: "image", image_path: "a.png"})), "[IMAGE]")
Check("kind label image note", Fmt.KindLabel(Row({kind: "image", image_path: ""})), "[IMAGE NOTE]")
Check("kind label missing kind is text", Fmt.KindLabel(Row({})), "text")

; ------------------------------------------------------------------- titles
Check("title first non-empty line",
    Fmt.Title(Row({kind: "text", prefix: "`n`n  hello there`nsecond"})),
    "  hello there")
Check("title empty text", Fmt.Title(Row({kind: "text", prefix: ""})), "(empty)")
Check("title is cut",
    StrLen(Fmt.Title(Row({kind: "text", prefix: Repeat("x", 400)}))),
    Fmt.maxLine)
CheckTrue("title image shows a date",
    RegExMatch(Fmt.Title(Row({kind: "image", timestamp: 1700000000000000, image_path: "a.png"})),
        "^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$"))

; ------------------------------------------------------------------ details
d := Fmt.Detail(Row({kind: "text", source_app: "notepad.exe", prefix: "a`nb`nc`nd", size: 2048, copy_count: 3, pinned: 1}))
Check("detail has app, extra lines, size, count, star", d, "notepad.exe  ... +3 lines  2.0 KB  x3  *")
d2 := Fmt.Detail(Row({kind: "text", source_app: "", prefix: "one", size: 10, copy_count: 1, pinned: 0}))
Check("detail single short line", d2, "10 B")
dImg := Fmt.Detail(Row({kind: "image", source_app: "mspaint.exe", image_w: 800, image_h: 600, size: 1048576, copy_count: 1}))
Check("detail image has pixels and size", dImg, "mspaint.exe  800x600  1.0 MB")
dTwo := Fmt.Detail(Row({kind: "text", prefix: "a`nb", size: 100, copy_count: 1}))
Check("detail two lines reports no extra", dTwo, "100 B")

; ------------------------------------------------------------------ previews
prev := Fmt.Preview(Row({kind: "text"}), "l1`nl2`nl3", 2)
Check("preview honours line limit and reports the rest", prev, "l1`nl2`n... +1 more lines")
prevAll := Fmt.Preview(Row({kind: "text"}), "l1`nl2", 30)
Check("preview short text is unchanged", prevAll, "l1`nl2")
Check("preview empty", Fmt.Preview(Row({kind: "text"}), ""), "(empty)")
prevCrlf := Fmt.Preview(Row({kind: "text"}), "a`r`nb", 30)
Check("preview normalises crlf", prevCrlf, "a`nb")
prevImg := Fmt.Preview(Row({kind: "image", image_path: "C:\x\1.png", image_w: 10, image_h: 20, size: 5}), "", 30)
Check("preview image path", prevImg, "[IMAGE] C:\x\1.png`n10x20  5 B")
prevNote := Fmt.Preview(Row({kind: "image", image_path: "", image_w: 9000, image_h: 9000, size: 100}), "", 30)
CheckTrue("preview image note is not shown as a file", InStr(prevNote, "[IMAGE NOTE]") = 1)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

Repeat(s, n) {
    r := ""
    Loop n
        r .= s
    return r
}


#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_kinds.ahk
; Synthetic tests for modules/kinds.ahk. No clipboard, no database, no window.
; Run:  AutoHotkey64.exe tests\t_kinds.ahk
; Writes tests\t_kinds_results.txt and exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\hash.ahk
#Include %A_ScriptDir%\..\modules\kinds.ahk

out := A_ScriptDir . "\t_kinds_results.txt"
if FileExist(out)
    FileDelete(out)

; An uncaught error here would otherwise be a modal dialog that /ErrorStdOut
; cannot redirect, which reads as a silent hang. Record it and exit non-zero.
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_kinds_results.txt", "UTF-8")
    ExitApp(9)
}

pass := 0
fail := 0
Say(s) {
    FileAppend(s . "`n", out, "UTF-8")
}
Check(name, got, want) {
    global pass, fail
    if (got = want) {
        pass += 1
        Say("PASS: " name)
    } else {
        fail += 1
        Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}
CheckTrue(name, cond) {
    global pass, fail
    if (cond) {
        pass += 1
        Say("PASS: " name)
    } else {
        fail += 1
        Say("FAIL: " name)
    }
}

hashStub := 0
; ---------------------------------------------------------------- kind: link
Check("link https single line", Kinds.Detect("https://example.com/a/b?x=1"), "link")
Check("link http single line", Kinds.Detect("http://example.com"), "link")
Check("link www single line", Kinds.Detect("www.example.com/path"), "link")
Check("link with space is text", Kinds.Detect("https://example.com/a b"), "text")
Check("link two lines is text", Kinds.Detect("https://a.example`nhttps://b.example"), "text")
Check("link uppercase scheme", Kinds.Detect("HTTPS://Example.COM/Path"), "link")

; ---------------------------------------------------------------- kind: table
tabs := "a`tb`tc`nd`te`tf"
Check("table two tab lines", Kinds.Detect(tabs), "table")
Check("table uneven tabs not table", Kinds.Detect("a`tb`nc`td`te"), "text")
Check("table one line with tabs not table", Kinds.Detect("a`tb`tc"), "text")
Check("table spreadsheet flag wins", Kinds.Detect("a`tb`tc`nd`te`tf", false, false, true), "table")
Check("table html table text", Kinds.Detect("<table><tr><td>1</td></tr></table>", false, true), "table")
Check("table single tab line is text", Kinds.Detect("just`tone`tline"), "text")

; ----------------------------------------------------------------- kind: code
code1 := "function f() {`n    return 1;`n}"
Check("code braces + indent", Kinds.Detect(code1), "code")
code2 := "a`nb`nc`n=> x"
Check("code arrow symbol", Kinds.Detect(code2), "code")
code3 := "one`ntwo`nthree"
Check("three plain lines not code", Kinds.Detect(code3), "list")
Check("two symbol lines not code (needs 3)", Kinds.Detect("a {`nb }"), "text")
codeFromWeb := "<p>x</p>`n<p>y</p>`nstring s = `"a`";"
Check("code before web", Kinds.Detect(codeFromWeb, false, true), "code")

; ------------------------------------------------------------ markup is code
Check("markup single line div is code", Kinds.Detect("<div class=`"x`">Hello</div>"), "code")
Check("markup multi-line document is code",
    Kinds.Detect("<!doctype html>`n<html>`n    <body><p>hi</p></body>`n</html>"), "code")
Check("markup single line p is code", Kinds.Detect("<p>a</p>"), "code")
Check("markup with leading whitespace is code", Kinds.Detect("  <p>a</p>   "), "code")
Check("markup unclosed prose-like is text",
    Kinds.Detect("<3"), "text")
Check("markup less-than is text",
    Kinds.Detect("I paid 5 < 10 for it"), "text")
Check("markup a < b is text",
    Kinds.Detect("a < b"), "text")
Check("markup a < b and a < c is text",
    Kinds.Detect("a < b and a < c"), "text")
Check("markup prose with stray < is text", Kinds.Detect("5 < 10 items and a < b"), "text")
Check("markup 200 char prose with stray < is text",
    Kinds.Detect("word word word word word word word word word word < word word word word word word word word word word word word word word"), "text")
Check("markup closing tag alone is code (spec 11.5.3 allows </)",
    Kinds.Detect("</div>"), "code")
Check("markup comment lead is text", Kinds.Detect("<!-- a note -->"), "text")

Check("markup table single line is table", Kinds.Detect("<table><tr><td>a</td><td>b</td></tr></table>"), "table")
Check("prose mentioning table tag is text", Kinds.Detect("wrap rows in <table> tags please"), "text")

; ----------------------------------------------------------------- kind: web
Check("web html only", Kinds.Detect("Hello world", false, true), "web")

; ----------------------------------------------------------------- kind: list
Check("list three short lines", Kinds.Detect("milk`neggs`nbread"), "list")
Check("list eighty char line ok", Kinds.Detect(Repeat("x", 80) "`nb`nc"), "list")
Check("list eighty-one char line too long", Kinds.Detect(Repeat("x", 81) "`nb`nc"), "text")

; ---------------------------------------------------------------- kind: image
Check("image flag wins", Kinds.Detect("ignored", true, true, true), "image")

; ----------------------------------------------------------------- kind: text
Check("text single line", Kinds.Detect("just one line"), "text")
Check("text empty", Kinds.Detect(""), "text")

; --------------------------------------------------------- tidy: line breaks
Check("tidy crlf to lf", Kinds.Tidy("a`r`nb", "text"), "a`nb")
Check("tidy cr to lf", Kinds.Tidy("a`rb", "text"), "a`nb")

; ------------------------------------------------------------ tidy: trailing
Check("tidy drops trailing blank lines", Kinds.Tidy("a`nb`n`n`n", "text"), "a`nb")
Check("tidy keeps inner blank line", Kinds.Tidy("a`n`nb", "text"), "a`n`nb")
Check("tidy strips trailing spaces per line (text)", Kinds.Tidy("a   `nb  ", "text"), "a`nb")
Check("tidy keeps trailing spaces in code", Kinds.Tidy("a   `nb  "), "a   `nb  ")
Check("tidy code strips trailing blank lines", Kinds.Tidy("x`n`n"), "x")
Check("tidy inner indentation untouched (code)", Kinds.Tidy("if x {`n    y`n}"), "if x {`n    y`n}")
Check("tidy inner spaces untouched (code)", Kinds.Tidy("a  b"), "a  b")
Check("tidy empty", Kinds.Tidy("`n`n", "text"), "")
Check("tidy code keeps tags (no stripping)", Kinds.Tidy("<div class=`"x`">a`n</div>", "code"), "<div class=`"x`">a`n</div>")
fpM1 := Kinds.FingerprintText("<div class=`"x`">Hello</div>   ", "code")
fpM2 := Kinds.FingerprintText("<div class=`"x`">Hello</div>", "code")
CheckTrue("fingerprint ignores trailing whitespace (code markup)", fpM1 = fpM2)
CheckTrue("fingerprint keeps tags: markup fp equals the identical no-stripping fp",
    fpM2 = Kinds.FingerprintText("<div class=`"x`">Hello</div>", "code"))

; ------------------------------------------------------- tidy: link lowering
Check("link lower scheme+host, path case kept",
    Kinds.NormalizeLink("HTTPS://Example.COM/Some/Path?Q=1"),
    "https://example.com/Some/Path?Q=1")
Check("link fragment kept byte exact",
    Kinds.NormalizeLink("https://Example.com/p#FrAg"),
    "https://example.com/p#FrAg")
Check("link utm removed", Kinds.NormalizeLink("https://e.com/p?utm_source=x&id=7"),
    "https://e.com/p?id=7")
Check("link fbclid removed", Kinds.NormalizeLink("https://e.com/p?fbclid=abc&a=1"),
    "https://e.com/p?a=1")
Check("link gclid removed", Kinds.NormalizeLink("https://e.com/p?gclid=abc"),
    "https://e.com/p")
Check("link all tracking removed -> no question mark",
    Kinds.NormalizeLink("https://e.com/p?utm_medium=a&fbclid=b&gclid=c"),
    "https://e.com/p")
Check("link other params keep order and case",
    Kinds.NormalizeLink("https://E.com/p?B=2&a=1"),
    "https://e.com/p?B=2&a=1")
Check("link http vs https stay different",
    Kinds.NormalizeLink("http://e.com/p") = Kinds.NormalizeLink("https://e.com/p") ? "same" : "different",
    "different")
Check("link www kept, host lowered",
    Kinds.NormalizeLink("WWW.Example.COM/Path"),
    "www.example.com/Path")
Check("link trailing spaces trimmed", Kinds.NormalizeLink("  https://e.com/p  "),
    "https://e.com/p")

; -------------------------------------------- fingerprint: same words differ format
fpA := Kinds.FingerprintText("Hello World", "text")
fpB := Kinds.FingerprintText("Hello World`r`n", "text")
CheckTrue("fingerprint ignores trailing blank lines", fpA = fpB)
fpC := Kinds.FingerprintText("Hello World   ", "text")
CheckTrue("fingerprint ignores trailing spaces (text)", fpA = fpC)
fpD := Kinds.FingerprintText("Hello  World", "text")
CheckTrue("fingerprint keeps inner spaces", fpA != fpD)
CheckTrue("fingerprint is not empty", StrLen(fpA) > 0)
fpL1 := Kinds.FingerprintText("https://E.com/p?utm_source=x", "link")
fpL2 := Kinds.FingerprintText("https://e.com/p", "link")
CheckTrue("tracking tag does not split a link into two items", fpL1 = fpL2)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", pass, fail))
Say(fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(fail = 0 ? 0 : 1)

Repeat(s, n) {
    r := ""
    Loop n
        r .= s
    return r
}

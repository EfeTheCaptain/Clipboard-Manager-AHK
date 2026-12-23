#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_richpaste.ahk
#Include %A_ScriptDir%\..\modules\utils.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\recall.ahk
#Include %A_ScriptDir%\..\modules\richpaste.ahk

g_out := A_ScriptDir . "\t_richpaste_results.txt"
g_db  := A_ScriptDir . "\t_richpaste.db"
if FileExist(g_out)
    FileDelete(g_out)

OnError(TestError)
TestError(e, mode) {
    global g_out
    FileAppend("ONERROR " e.Message " @" e.Line "`n", g_out, "UTF-8")
    ExitApp(9)
}

for f in [g_db, g_db "-wal", g_db "-shm"]
    if FileExist(f)
        FileDelete(f)

g_pass := 0
g_fail := 0
Say(s) {
    global g_out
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

ParseHeader(blob) {
    headerEnd := FindHeaderEnd(blob)
    if headerEnd < 0
        throw Error("header delimiter not found")
    headerText := StrGet(blob.Ptr, headerEnd, "UTF-8")
    result := {}
    result.startHTML := Integer(ExtractValue(headerText, "StartHTML:"))
    result.endHTML := Integer(ExtractValue(headerText, "EndHTML:"))
    result.startFragment := Integer(ExtractValue(headerText, "StartFragment:"))
    result.endFragment := Integer(ExtractValue(headerText, "EndFragment:"))
    result.headerSize := headerEnd
    return result
}

FindHeaderEnd(blob) {
    i := 0
    while i <= blob.Size - 2 {
        b0 := NumGet(blob, i, "UChar")
        b1 := NumGet(blob, i + 1, "UChar")
        if (b0 = 0x0A && b1 = 0x0A)
            return i + 2
        if (i + 3 < blob.Size && b0 = 0x0D && b1 = 0x0A
            && NumGet(blob, i + 2, "UChar") = 0x0D && NumGet(blob, i + 3, "UChar") = 0x0A)
            return i + 4
        i++
    }
    return -1
}

ExtractValue(text, key) {
    pos := InStr(text, key)
    if pos = 0
        return ""
    pos += StrLen(key)
    end := InStr(text, "`n", false, pos)
    if end = 0
        end := InStr(text, "`r", false, pos)
    if end = 0
        end := StrLen(text) + 1
    return Trim(SubStr(text, pos, end - pos))
}

ValidateOffsets(p, blob) {
    errs := []
    if (p.startHTML < 0)
        errs.Push("StartHTML<0")
    if (p.endHTML < p.startHTML)
        errs.Push("EndHTML<StartHTML")
    if (p.startFragment < p.startHTML)
        errs.Push("StartFragment<StartHTML")
    if (p.endFragment > p.endHTML)
        errs.Push("EndFragment>EndHTML")
    if (p.startFragment >= p.endFragment)
        errs.Push("StartFragment>=EndFragment")
    if (p.startHTML != p.headerSize)
        errs.Push("StartHTML!=headerSize")
    if (p.endHTML != blob.Size)
        errs.Push("EndHTML!=blobSize")
    return errs
}

CharPosToByteOffset(s, pos) {
    ; bytes before 1-based char pos in s
    if (pos <= 1)
        return 0
    prefix := SubStr(s, 1, pos - 1)
    return StrPut(prefix, "UTF-8") - 1
}

; ------------------------------------------------ Escaping
Check("Escape &<>", RichPaste.Escape("a&b<c>d"), "a&amp;b&lt;c&gt;d")
Check("Escape leaves other", RichPaste.Escape("abc123"), "abc123")

; ------------------------------------------------ Round trips
RoundTrip(input, label) {
    global g_pass, g_fail
    build := RichPaste.Build(input)
    CheckTrue(label " build ok", build.ok)
    blob := build.blob
    parsed := ParseHeader(blob)
    errs := ValidateOffsets(parsed, blob)
    CheckTrue(label " offsets valid", errs.Length = 0)

    fullText := StrGet(blob.Ptr, blob.Size, "UTF-8")
    ; CF_HTML fragment spans the bytes AFTER <!--StartFragment--> up to (not
    ; including) <!--EndFragment-->; the markers themselves are outside it.
    msChar := InStr(fullText, "<!--StartFragment-->")
    meChar := InStr(fullText, "<!--EndFragment-->")
    markerStartByte := CharPosToByteOffset(fullText, msChar + StrLen("<!--StartFragment-->"))
    markerEndByte := CharPosToByteOffset(fullText, meChar)
    CheckTrue(label " markers in range", parsed.startFragment = markerStartByte && parsed.endFragment = markerEndByte)

    openPos := InStr(fullText, "<pre>")
    closePos := InStr(fullText, "</pre>")
    content := SubStr(fullText, openPos + 5, closePos - (openPos + 5))
    unescaped := StrReplace(content, "&gt;", ">")
    unescaped := StrReplace(unescaped, "&lt;", "<")
    unescaped := StrReplace(unescaped, "&amp;", "&")
    Check(label " round trip text", unescaped, input)
    CheckTrue(label " round trip bytes", StrPut(unescaped, "UTF-8") = StrPut(input, "UTF-8"))
}

; 77-char / 37-line box diagram
diagram := ""
Loop 37 {
    line := ""
    Loop 77 {
        line .= (Mod(A_Index, 2) = 0) ? Chr(0x2502) : Chr(0x2500)
    }
    diagram .= line
    if (A_Index < 37)
        diagram .= "`r`n"
}
RoundTrip(diagram, "diagram")

RoundTrip("line1`r`nline2`r`n", "crlf")
RoundTrip("a`tb`tc", "tabs")
RoundTrip("Türkçe ğüşıöç İĞÜŞİÖÇ", "turkish")
RoundTrip(Chr(0x2500) Chr(0x2502) Chr(0x250C) Chr(0x2510), "boxglyphs")

; 1 MB synthetic
big := "a"
while StrLen(big) < 1000000
    big .= big
big := SubStr(big, 1, 1000000)
RoundTrip(big, "1mb")

; ------------------------------------------------ Kind gating
SQLiteTest.Init(g_db)
Cards.EnsureSchema()

codeId := Cards.Add("code text", "code", "app", "title").id
tableId := Cards.Add("table text", "table", "app", "title").id
textId := Cards.Add("plain text", "text", "app", "title").id
listId := Cards.Add("list text", "list", "app", "title").id
webId := Cards.Add("web text", "web", "app", "title").id
linkId := Cards.Add("link text", "link", "app", "title").id

Check("Payload.kind code", Recall.Payload(codeId).kind, "code")
Check("Payload.kind table", Recall.Payload(tableId).kind, "table")
Check("Payload.kind text", Recall.Payload(textId).kind, "text")
Check("Payload.kind list", Recall.Payload(listId).kind, "list")
Check("Payload.kind web", Recall.Payload(webId).kind, "web")
Check("Payload.kind link", Recall.Payload(linkId).kind, "link")

plainCalls := []
richCalls := []
FakePlain(s) {
    global plainCalls
    plainCalls.Push(s)
}
FakeRich(s) {
    global richCalls
    richCalls.Push(s)
}

; richWriter absent -> plain for all
Recall.Disarm()
plainCalls := []
richCalls := []
Recall.Arm(FakePlain)
for cid in [codeId, tableId, textId, listId, webId, linkId] {
    r := Recall.Place(Recall.Payload(cid))
    CheckTrue("absent rich placed", r.placed)
}
Check("absent rich: plain count", plainCalls.Length, 6)
Check("absent rich: rich count", richCalls.Length, 0)

; armed rich: code/table -> rich only; others -> plain only
Recall.Disarm()
plainCalls := []
richCalls := []
Recall.Arm(FakePlain, FakeRich)

r := Recall.Place(Recall.Payload(codeId))
CheckTrue("code placed", r.placed)
Check("code rich count", richCalls.Length, 1)
Check("code rich exact", richCalls[1], "code text")
Check("code plain count", plainCalls.Length, 0)

r := Recall.Place(Recall.Payload(tableId))
CheckTrue("table placed", r.placed)
Check("table rich count", richCalls.Length, 2)
Check("table rich exact", richCalls[2], "table text")
Check("table plain count", plainCalls.Length, 0)

for cid in [textId, listId, webId, linkId] {
    r := Recall.Place(Recall.Payload(cid))
    CheckTrue("other placed", r.placed)
}
Check("others plain count", plainCalls.Length, 4)
Check("others rich unchanged", richCalls.Length, 2)

SQLiteTest.Close()

FileAppend(Format("PASS_COUNT={}`nFAIL_COUNT={}`n", g_pass, g_fail), g_out, "UTF-8")
if (g_fail = 0)
    FileAppend("ALL_ASSERTIONS_PASS`n", g_out, "UTF-8")
else
    FileAppend("ASSERTIONS_FAILED`n", g_out, "UTF-8")

ExitApp(g_fail = 0 ? 0 : 1)
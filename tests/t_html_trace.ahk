#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_html_trace.ahk
;
; ROADMAP M-HT1: byte-identical pipeline trace. Synthetic only:
;   a disposable test DB under tests/. The paste stage is PROVEN STRUCTURALLY
;   by default: no clipboard read and no clipboard write at all. The physical
;   round trip (write + read back A_Clipboard) only runs with
;   --live-clipboard, which ADDS synthetic entries to the owner's live clipboard
;   manager history: deliberate use only, never the default.
;
; No listener, no window, no production history file.
;
; Run:  AutoHotkey64.exe tests\t_html_trace.ahk
;       AutoHotkey64.exe tests\t_html_trace.ahk --live-clipboard
; Writes tests\t_html_trace_results.txt; exits 0 only when every check passes.

#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\format.ahk
#Include %A_ScriptDir%\..\modules\cards.ahk
#Include %A_ScriptDir%\..\modules\recall.ahk

g_out := A_ScriptDir . "\t_html_trace_results.txt"
g_db  := A_ScriptDir . "\t_html_trace.db"
if FileExist(g_out)
    FileDelete(g_out)

liveClip := false
if (A_Args.Length > 0 && A_Args[1] = "--live-clipboard")
    liveClip := true
OnError(TestError)
TestError(e, mode) {
    ; database.ahk throws plain strings in places, not Error objects, so this
    ; reporter must not assume .Message exists or it hides the real failure.
    msg := (IsObject(e) && e.HasProp("Message")) ? e.Message : String(e)
    line := (IsObject(e) && e.HasProp("Line")) ? e.Line : 0
    FileAppend("ONERROR " msg " @" line "`n", g_out, "UTF-8")
    ExitApp(9)
}
g_pass := 0, g_fail := 0
Say(s) {
    FileAppend(s . "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}
CheckTrue(name, cond) {
    global g_pass, g_fail
    if cond {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say("FAIL: " name)
    }
}

; -------------------------------------------------------------- synthetic samples
; Single-line outerHTML from a browser, exactly the M-HT1 sample. CR-only or CRLF
; are NOT used: the pipeline is fed plain LF and bytes are compared as LF.
singleLine := '<div class="x">Hello</div>'
multiLine := "<!doctype html>`n<html>`n    <body><p>hi there</p></body>`n</html>"

samples := [singleLine, multiLine]

; ------------------------------------------------------------------ paste path
; capture->store->preview->paste round trip. PlaceText is the production
; writer (clipboard.ahk:234-236) and is a bare A_Clipboard := s assignment,
; so payload byte-identity IS paste byte-identity: when liveClip is false the
; clipboard is never read or written at all.

PlaceText(s) {
    A_Clipboard := s
}

; Clipboard safety: save the FULL clipboard (ClipboardAll), not just its text,
; so --live-clipboard cannot destroy a picture or file list the owner had
; copied. The default path never reads or writes the clipboard at all.
savedAll := 0
if liveClip
    savedAll := ClipboardAll()

SQLiteTest.Init(g_db)
Cards.EnsureSchema()

For i, sample in samples {
    name := (i = 1 ? "single-line div" : "multi-line document")

    r := Product.IntakeText(sample)
    full := Cards.Full(r.id)
    Check(name ": kind is code", r.kind, "code")
    Check(name ": stored text byte-identical", full["text_content"], sample)

    stored := full["text_content"]
    ; AHK v2 has no StrCount builtin; count newlines as StrSplit parts minus 1.
    CheckTrue(name ": stored newline count = input", StrSplit(StrReplace(stored, "`r`n", "`n"), "`n").Length - 1 = StrSplit(sample, "`n").Length - 1)

    ; preview differs from the input only by the documented normalisations:
    ; Fmt.Preview normalises CR -> LF and may add a "... +N more lines" suffix.
    row := full
    expectedPreview := StrReplace(StrReplace(sample, "`r`n", "`n"), "`r", "`n")
    rest := StrSplit(expectedPreview, "`n", , -1).Length - 30
    if (rest > 0)
        expectedPreview .= "`n... +" . rest . " more lines"
    Check(name ": preview = input with LF normalisation + suffix", Fmt.Preview(row, stored, 30), expectedPreview)

    ; paste stage: Recall.Decide -> payload text. With --live-clipboard the bytes
    ; are also physically written and read back.
    status := Recall.Decide(full)
    Check(name ": paste path status is text", status, "text")
    payload := Recall.Payload(r.id)
    Check(name ": paste payload text equals input", payload.text, sample)
    if liveClip {
        PlaceText(payload.text)
        Check(name ": clipboard equals input", A_Clipboard, sample)
    }
}

if !SQLiteTest.db {
    Say("NOTE: SQLiteTest.db not open; skipping extra paste round trip")
} else {
    r1 := Product.IntakeText(singleLine)
    p1 := Recall.Payload(r1.id)
    Check("extra paste payload single-line equals input", p1.text, singleLine)
    if liveClip {
        PlaceText(p1.text)
        Check("extra paste round trip single-line: clipboard equals input", A_Clipboard, singleLine)
    }
}

; ClipboardAll round-trips text, pictures and file collections, including the
; empty clipboard, so the owner's content is restored exactly.
if liveClip
    A_Clipboard := savedAll

; tidy/fingerprint never strip tags
fp := Kinds.FingerprintText(singleLine, "code")
CheckTrue("fingerprint for markup keeps tags (not equal to text form)", fp != Kinds.FingerprintText("Hello", "text"))

SQLiteTest.Close()
for f in [g_db, g_db "-wal", g_db "-shm", g_db "-files"]
    if FileExist(f)
        FileDelete(f)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
if g_fail
    ExitApp(1)
ExitApp(0)
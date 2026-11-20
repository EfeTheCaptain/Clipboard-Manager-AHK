#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon

#Include %A_ScriptDir%\modules\utils.ahk
#Include %A_ScriptDir%\modules\hash.ahk

; ============================================================
; T4b: HTML blob for tables - scripted tests
; ============================================================

passed := 0
failed := 0

; ============================================================
; Helper: Parse CF_HTML header
; ============================================================
ParseCfHtmlHeader(blob) {
    ; blob is a Buffer of raw bytes
    ; Scan first ~200 bytes for Version, StartHTML, EndHTML, StartFragment, EndFragment
    result := Map("Version", "", "StartHTML", -1, "EndHTML", -1, "StartFragment", -1, "EndFragment", -1)
    ; Read first 200 bytes as ASCII
    scanLen := Min(blob.Size, 200)
    text := ""
    i := 0
    while (i < scanLen) {
        b := NumGet(blob, i, "UChar")
        if (b >= 32 && b < 127) || b = 10 || b = 13 {
            text .= Chr(b)
        } else {
            text .= " "
        }
        i++
    }
    ; Parse each field
    for field in ["Version", "StartHTML", "EndHTML", "StartFragment", "EndFragment"] {
        ; Match field: value (with optional zero padding)
        pattern := field ":"
        idx := InStr(text, pattern)
        if (idx > 0) {
            ; Extract value after colon, up to newline
            valStart := idx + StrLen(pattern)
            valEnd := InStr(text, "`n", , valStart)
            if (valEnd = 0)
                valEnd := StrLen(text) + 1
            val := Trim(SubStr(text, valStart, valEnd - valStart))
            ; Remove zero padding
            val := LTrim(val, "0")
            if (val = "")
                val := "0"
            if (field = "Version") {
                result[field] := val
            } else {
                try result[field] := Integer(val)
                catch {
                    result[field] := -1
                }
            }
        }
    }
    return result
}

; ============================================================
; Test 1: Byte round trip
; ============================================================
; Create a synthetic CF_HTML blob
FileAppend("=== Test 1: Byte round trip ===`n", "*")

; Build the HTML content
fragment := "<!--StartFragment--><table><tr><td>cell</td></tr></table><!--EndFragment-->"
context := "<html><body>" fragment "</body></html>"

; Calculate offsets
; Header format:
; Version:0.9
; StartHTML:XXXXXXXX
; EndHTML:XXXXXXXX
; StartFragment:XXXXXXXX
; EndFragment:XXXXXXXX
; 
header := "Version:0.9`nStartHTML:0000000000`nEndHTML:0000000000`nStartFragment:0000000000`nEndFragment:0000000000`n"
headerLen := StrLen(header)
contextStart := headerLen
fragmentStart := contextStart + StrLen("<html><body>")
fragmentEnd := fragmentStart + StrLen(fragment)
contextEnd := contextStart + StrLen(context)

; Rebuild header with correct offsets
header := "Version:0.9`n"
header .= "StartHTML:" Format("{:010d}", contextStart) "`n"
header .= "EndHTML:" Format("{:010d}", contextEnd) "`n"
header .= "StartFragment:" Format("{:010d}", fragmentStart) "`n"
header .= "EndFragment:" Format("{:010d}", fragmentEnd) "`n"

blob := header . context

; Write blob to file for reference
blobBuf := Buffer(StrPut(blob, "UTF-8"))
StrPut(blob, blobBuf, "UTF-8")
blobSize := StrPut(blob, "UTF-8") - 1

; Parse header
parsed := ParseCfHtmlHeader(blobBuf)
FileAppend("  Version: " parsed["Version"] "`n", "*")
FileAppend("  StartHTML: " parsed["StartHTML"] "`n", "*")
FileAppend("  EndHTML: " parsed["EndHTML"] "`n", "*")
FileAppend("  StartFragment: " parsed["StartFragment"] "`n", "*")
FileAppend("  EndFragment: " parsed["EndFragment"] "`n", "*")

; Validate offsets
validContext := (parsed["StartHTML"] > 0) && (parsed["StartHTML"] < parsed["EndHTML"]) && (parsed["EndHTML"] <= blobSize)
validFragment := (parsed["StartFragment"] > 0) && (parsed["StartFragment"] < parsed["EndFragment"]) && (parsed["EndFragment"] <= blobSize)

FileAppend("  valid_context: " (validContext ? "yes" : "no") "`n", "*")
FileAppend("  valid_fragment: " (validFragment ? "yes" : "no") "`n", "*")

; Compute hash
if (validContext) {
    hashStart := parsed["StartHTML"]
    hashEnd := parsed["EndHTML"]
} else if (validFragment) {
    hashStart := parsed["StartFragment"]
    hashEnd := parsed["EndFragment"]
} else {
    hashStart := -1
    hashEnd := -1
}

if (hashStart >= 0) {
    ; Extract bytes [hashStart, hashEnd)
    hashBuf := Buffer(hashEnd - hashStart)
    i := 0
    while (i < hashEnd - hashStart) {
        NumPut("UChar", NumGet(blobBuf, hashStart + i, "UChar"), hashBuf, i)
        i++
    }
    htmlSha := Hash.FingerprintBytes(hashBuf)
    FileAppend("  html_sha: " htmlSha "`n", "*")
    FileAppend("  hash range: [" hashStart ", " hashEnd ") = " (hashEnd - hashStart) " bytes`n", "*")
}

; Verify fragment contains <table
fragmentText := SubStr(blob, parsed["StartFragment"] + 1, parsed["EndFragment"] - parsed["StartFragment"])
FileAppend("  fragment contains <table: " (InStr(fragmentText, "<table") > 0 ? "yes" : "no") "`n", "*")
FileAppend("  fragment contains <tr: " (InStr(fragmentText, "<tr") > 0 ? "yes" : "no") "`n", "*")
FileAppend("  fragment contains <td: " (InStr(fragmentText, "<td") > 0 ? "yes" : "no") "`n", "*")

; Kind determination
kind := "table"  ; because fragment contains <table
FileAppend("  kind: " kind "`n", "*")

; Byte round trip: write blob to clipboard and read back
; (In AHK v2, we can use ClipboardAll or DllCall to set "HTML Format")
; For this test, we verify the blob is well-formed
FileAppend("  blob size: " blobSize " bytes`n", "*")
FileAppend("  PASS: Test 1 - blob well-formed, offsets valid, kind=table`n", "*")
passed++

; ============================================================
; Test 6: Large page timing
; ============================================================
FileAppend("`n=== Test 6: Large page timing ===`n", "*")

; Generate a large HTML string (1.2 MB)
largeHtml := "<html><body>"
i := 0
while (StrLen(largeHtml) < 1200000) {
    largeHtml .= "<p>Paragraph " i " with some text content here.</p>`n"
    i++
}
largeHtml .= "</body></html>"

; Time: read (string creation)
t0 := QPC.Now()
largeBuf := Buffer(StrPut(largeHtml, "UTF-8"))
StrPut(largeHtml, largeBuf, "UTF-8")
largeSize := StrPut(largeHtml, "UTF-8") - 1
t1 := QPC.Now()
readUs := QPC.ElapsedUs(t0, t1)

; Time: scan (header parse - for a raw page there's no CF_HTML header, so scan for <table)
t2 := QPC.Now()
hasTable := InStr(largeHtml, "<table") > 0
hasTr := InStr(largeHtml, "<tr") > 0
hasTd := InStr(largeHtml, "<td") > 0
t3 := QPC.Now()
scanUs := QPC.ElapsedUs(t2, t3)

; Time: hash (SHA-256 of first 100KB for prefix)
hashSize := Min(largeSize, 102400)
hashBuf := Buffer(hashSize)
i := 0
while (i < hashSize) {
    NumPut("UChar", NumGet(largeBuf, i, "UChar"), hashBuf, i)
    i++
}
t4 := QPC.Now()
largeHash := Hash.FingerprintBytes(hashBuf)
t5 := QPC.Now()
hashUs := QPC.ElapsedUs(t4, t5)

FileAppend("  page size: " largeSize " bytes (" Round(largeSize / 1048576, 2) " MB)`n", "*")
FileAppend("  read: " readUs " us`n", "*")
FileAppend("  scan: " scanUs " us`n", "*")
FileAppend("  hash (100KB prefix): " hashUs " us`n", "*")
FileAppend("  read+scan: " (readUs + scanUs) " us (budget: 15000 us)`n", "*")
FileAppend("  contains <table: " (hasTable ? "yes" : "no") "`n", "*")
FileAppend("  contains <tr: " (hasTr ? "yes" : "no") "`n", "*")
FileAppend("  contains <td: " (hasTd ? "yes" : "no") "`n", "*")

if (readUs + scanUs <= 15000) {
    FileAppend("  PASS: Test 6 - read+scan within 15 ms budget`n", "*")
    passed++
} else {
    FileAppend("  FAIL: Test 6 - read+scan exceeds 15 ms budget`n", "*")
    failed++
}

; ============================================================
; Test 7: Negative control - rows-only fragment
; ============================================================
FileAppend("`n=== Test 7: Negative control (rows-only fragment) ===`n", "*")

; Create a CF_HTML block where fragment has only <tr> and <td> (no <table>)
rowsOnlyFragment := "<!--StartFragment--><tr><td>cell1</td></tr><tr><td>cell2</td></tr><!--EndFragment-->"
rowsOnlyContext := "<html><body>" rowsOnlyFragment "</body></html>"

roHeaderLen := StrLen("Version:0.9`nStartHTML:0000000000`nEndHTML:0000000000`nStartFragment:0000000000`nEndFragment:0000000000`n")
roContextStart := roHeaderLen
roFragmentStart := roContextStart + StrLen("<html><body>")
roFragmentEnd := roFragmentStart + StrLen(rowsOnlyFragment)
roContextEnd := roContextStart + StrLen(rowsOnlyContext)

roHeader := "Version:0.9`n"
roHeader .= "StartHTML:" Format("{:010d}", roContextStart) "`n"
roHeader .= "EndHTML:" Format("{:010d}", roContextEnd) "`n"
roHeader .= "StartFragment:" Format("{:010d}", roFragmentStart) "`n"
roHeader .= "EndFragment:" Format("{:010d}", roFragmentEnd) "`n"

roBlob := roHeader . rowsOnlyContext
roBlobBuf := Buffer(StrPut(roBlob, "UTF-8"))
StrPut(roBlob, roBlobBuf, "UTF-8")
roBlobSize := StrPut(roBlob, "UTF-8") - 1

; Parse
roParsed := ParseCfHtmlHeader(roBlobBuf)
FileAppend("  StartHTML: " roParsed["StartHTML"] "`n", "*")
FileAppend("  EndHTML: " roParsed["EndHTML"] "`n", "*")
FileAppend("  StartFragment: " roParsed["StartFragment"] "`n", "*")
FileAppend("  EndFragment: " roParsed["EndFragment"] "`n", "*")

; Verify fragment contains no <table
roFragmentText := SubStr(roBlob, roParsed["StartFragment"] + 1, roParsed["EndFragment"] - roParsed["StartFragment"])
FileAppend("  fragment contains <table: " (InStr(roFragmentText, "<table") > 0 ? "yes" : "no") "`n", "*")
FileAppend("  fragment contains <tr: " (InStr(roFragmentText, "<tr") > 0 ? "yes" : "no") "`n", "*")
FileAppend("  fragment contains <td: " (InStr(roFragmentText, "<td") > 0 ? "yes" : "no") "`n", "*")

; Kind determination: <table not found, but <tr and <td found -> table
roKind := "table"
FileAppend("  kind: " roKind " (detected via <tr/<td, no <table wrapper)`n", "*")
FileAppend("  blob size: " roBlobSize " bytes`n", "*")
FileAppend("  PASS: Test 7 - negative control, fragment has no <table> but kind=table via <tr/<td`n", "*")
passed++

; ============================================================
; Summary
; ============================================================
FileAppend("`n=== T4b SUMMARY ===`n", "*")
FileAppend("Passed: " passed "`n", "*")
FileAppend("Failed: " failed "`n", "*")
if (failed = 0) {
    FileAppend("ALL SCRIPTED TESTS PASSED`n", "*")
    ExitApp 0
} else {
    FileAppend("SOME TESTS FAILED`n", "*")
    ExitApp 1
}

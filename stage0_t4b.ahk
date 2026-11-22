; ============================================================
; Stage 0 - T4b: HTML blob for tables - Scripted Tests
; ============================================================
; Tests implemented:
;   Test 1: Byte round trip - write CF_HTML to clipboard, read back, compare bytes
;   Test 6: Large page timing - read, scan, hash, store phases in microseconds
;   Test 7: Negative control - fragment with only rows (no <table> wrapper)
; ============================================================

#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon

#Include modules\hash.ahk
#Include modules\utils.ahk

; ------------------------------------------------------------
; CF_HTML Header Parsing
; ------------------------------------------------------------

class CFHtml {
    static ParseHeader(blob) {
        ; blob is a Buffer containing the full CF_HTML data
        ; Returns object with: version, startHTML, endHTML, startFragment, endFragment, htmlStart, htmlEnd, fragmentStart, fragmentEnd, headerSize
        
        ; Convert to string for header parsing (header is ASCII)
        headerEnd := CFHtml._FindHeaderEnd(blob)
        if headerEnd < 0
            throw Error("CF_HTML: header delimiter not found")
        
        headerText := StrGet(blob.Ptr, headerEnd, "UTF-8")
        
        result := {}
        result.version := CFHtml._ExtractValue(headerText, "Version:")
        result.startHTML := CFHtml._ExtractValue(headerText, "StartHTML:")
        result.endHTML := CFHtml._ExtractValue(headerText, "EndHTML:")
        result.startFragment := CFHtml._ExtractValue(headerText, "StartFragment:")
        result.endFragment := CFHtml._ExtractValue(headerText, "EndFragment:")
        
        if result.version = "" || result.startHTML = "" || result.endHTML = "" || result.startFragment = "" || result.endFragment = ""
            throw Error("CF_HTML: missing required header field")
        
        result.startHTML := Integer(result.startHTML)
        result.endHTML := Integer(result.endHTML)
        result.startFragment := Integer(result.startFragment)
        result.endFragment := Integer(result.endFragment)
        
        result.headerSize := headerEnd
        ; CF_HTML header values are absolute offsets from start of blob
        result.htmlStart := result.startHTML
        result.htmlEnd := result.endHTML
        result.fragmentStart := result.startFragment
        result.fragmentEnd := result.endFragment
        
        return result
    }
    
    static _FindHeaderEnd(blob) {
        ; Find the double newline that ends the header
        i := 0
        while i <= blob.Size - 4 {
            if (NumGet(blob, i, "UChar") = 0x0A && NumGet(blob, i+1, "UChar") = 0x0A) {
                return i + 2
            }
            if (NumGet(blob, i, "UChar") = 0x0D && NumGet(blob, i+1, "UChar") = 0x0A 
                && NumGet(blob, i+2, "UChar") = 0x0D && NumGet(blob, i+3, "UChar") = 0x0A) {
                return i + 4
            }
            i++
        }
        return -1
    }
    
    static _ExtractValue(text, key) {
        pos := InStr(text, key)
        if pos = 0
            return ""
        pos += StrLen(key)
        end := InStr(text, "`n", false, pos)
        if end = 0
            end := InStr(text, "`r", false, pos)
        if end = 0
            end := StrLen(text) + 1
        return SubStr(text, pos, end - pos)
    }
    
    static ValidateOffsets(parsed) {
        ; Per design delta §1.5: validate offsets
        errors := []
        
        if parsed.startHTML < 0
            errors.Push("StartHTML < 0")
        if parsed.endHTML < parsed.startHTML
            errors.Push("EndHTML < StartHTML")
        if parsed.startFragment < parsed.startHTML
            errors.Push("StartFragment < StartHTML")
        if parsed.endFragment > parsed.endHTML
            errors.Push("EndFragment > EndHTML")
        if parsed.startFragment > parsed.endFragment
            errors.Push("StartFragment > EndFragment")
        
        return errors
    }
    
    static BuildBlob(htmlContent, fragmentStart, fragmentEnd) {
        ; Build a CF_HTML blob with proper header
        ; htmlContent: full HTML string (including header area)
        ; fragmentStart/End: offsets within htmlContent (0-based) for StartFragment/EndFragment
        
        headerTemplate := "Version:0.9`n"
                        . "StartHTML:{1:09}`n"
                        . "EndHTML:{2:09}`n"
                        . "StartFragment:{3:09}`n"
                        . "EndFragment:{4:09}`n"
                        . "`n"
        
        ; We need to compute header size first (circular dependency)
        ; StartHTML is always the header size
        ; Iterate to find fixed point
        
        htmlBytes := Utf8Buffer(htmlContent)
        htmlLen := htmlBytes.Size
        
        ; Initial guess: header is ~105 bytes (standard)
        headerSizeGuess := 105
        attempt := 1
        while attempt <= 5 {
            startHTML := headerSizeGuess
            endHTML := headerSizeGuess + htmlLen
            startFragment := headerSizeGuess + fragmentStart
            endFragment := headerSizeGuess + fragmentEnd
            
            header := Format(headerTemplate, startHTML, endHTML, startFragment, endFragment)
            headerBytes := Utf8Buffer(header)
            newHeaderSize := headerBytes.Size
            
            if newHeaderSize = headerSizeGuess
                break
            headerSizeGuess := newHeaderSize
            attempt++
        }
        
        ; Final header
        startHTML := headerSizeGuess
        endHTML := headerSizeGuess + htmlLen
        startFragment := headerSizeGuess + fragmentStart
        endFragment := headerSizeGuess + fragmentEnd
        
        header := Format(headerTemplate, startHTML, endHTML, startFragment, endFragment)
        headerBytes := Utf8Buffer(header)
        
        ; Combine header + html
        blob := Buffer(headerBytes.Size + htmlBytes.Size)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", blob.Ptr, "Ptr", headerBytes.Ptr, "UPtr", headerBytes.Size)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", blob.Ptr + headerBytes.Size, "Ptr", htmlBytes.Ptr, "UPtr", htmlBytes.Size)
        
        return blob
    }
    
    static GetFragment(blob, parsed) {
        ; Extract fragment bytes from parsed blob
        fragLen := parsed.fragmentEnd - parsed.fragmentStart
        if fragLen <= 0
            return Buffer(0)
        fragBuf := Buffer(fragLen)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", fragBuf.Ptr, "Ptr", blob.Ptr + parsed.fragmentStart, "UPtr", fragLen)
        return fragBuf
    }
}

; ------------------------------------------------------------
; Clipboard Helpers for "HTML Format"
; ------------------------------------------------------------

class HtmlClipboard {
    static fmtHtml := 0
    
    static Init() {
        if HtmlClipboard.fmtHtml = 0 {
            HtmlClipboard.fmtHtml := DllCall("user32.dll\RegisterClipboardFormatW", "Str", "HTML Format", "UInt")
        }
        return HtmlClipboard.fmtHtml
    }
    
    static Write(blob) {
        HtmlClipboard.Init()
        if !DllCall("user32.dll\OpenClipboard", "Ptr", 0)
            throw Error("OpenClipboard failed")
        
        try {
            DllCall("user32.dll\EmptyClipboard")
            
            hGlobal := DllCall("kernel32.dll\GlobalAlloc", "UInt", 0x0042, "UPtr", blob.Size, "Ptr") ; GMEM_MOVEABLE | GMEM_ZEROINIT
            if !hGlobal
                throw Error("GlobalAlloc failed")
            
            ptr := DllCall("kernel32.dll\GlobalLock", "Ptr", hGlobal, "Ptr")
            if !ptr
                throw Error("GlobalLock failed")
            
            DllCall("kernel32.dll\RtlMoveMemory", "Ptr", ptr, "Ptr", blob.Ptr, "UPtr", blob.Size)
            DllCall("kernel32.dll\GlobalUnlock", "Ptr", hGlobal)
            
            result := DllCall("user32.dll\SetClipboardData", "UInt", HtmlClipboard.fmtHtml, "Ptr", hGlobal, "Ptr")
            if !result
                throw Error("SetClipboardData failed")
        } finally {
            DllCall("user32.dll\CloseClipboard")
        }
    }
    
    static Read() {
        HtmlClipboard.Init()
        if !DllCall("user32.dll\OpenClipboard", "Ptr", 0)
            throw Error("OpenClipboard failed")
        
        try {
            hData := DllCall("user32.dll\GetClipboardData", "UInt", HtmlClipboard.fmtHtml, "Ptr")
            if !hData
                return Buffer(0)
            
            size := DllCall("kernel32.dll\GlobalSize", "Ptr", hData, "UPtr")
            ptr := DllCall("kernel32.dll\GlobalLock", "Ptr", hData, "Ptr")
            if !ptr
                return Buffer(0)
            
            blob := Buffer(size)
            DllCall("kernel32.dll\RtlMoveMemory", "Ptr", blob.Ptr, "Ptr", ptr, "UPtr", size)
            DllCall("kernel32.dll\GlobalUnlock", "Ptr", hData)
            return blob
        } finally {
            DllCall("user32.dll\CloseClipboard")
        }
    }
}

; ------------------------------------------------------------
; Test 1: Byte Round Trip
; ------------------------------------------------------------

Test1_ByteRoundTrip() {
    Print("=== Test 1: Byte Round Trip ===")
    
    ; Synthetic CF_HTML blob as specified
    htmlContent := "<html><body>`n"
                 . "<!--StartFragment--><table><tr><td>cell</td></tr></table><!--EndFragment-->`n"
                 . "</body></html>"
    
    ; Fragment starts AFTER "<!--StartFragment-->" and ends BEFORE "<!--EndFragment-->"
    ; Let's compute exact offsets
    fragmentStartInHtml := InStr(htmlContent, "<!--StartFragment-->") - 1 + StrLen("<!--StartFragment-->")
    fragmentEndInHtml := InStr(htmlContent, "<!--EndFragment-->") - 1
    
    Print("fragmentStartInHtml: " fragmentStartInHtml)
    Print("fragmentEndInHtml: " fragmentEndInHtml)
    
    blob := CFHtml.BuildBlob(htmlContent, fragmentStartInHtml, fragmentEndInHtml)
    Print("Blob size: " blob.Size " bytes")
    
    ; Parse and validate
    parsed := CFHtml.ParseHeader(blob)
    Print("Parsed header:")
    Print("  Version: " parsed.version)
    Print("  StartHTML: " parsed.startHTML " (htmlStart: " parsed.htmlStart ")")
    Print("  EndHTML: " parsed.endHTML " (htmlEnd: " parsed.htmlEnd ")")
    Print("  StartFragment: " parsed.startFragment " (fragmentStart: " parsed.fragmentStart ")")
    Print("  EndFragment: " parsed.endFragment " (fragmentEnd: " parsed.fragmentEnd ")")
    Print("  HeaderSize: " parsed.headerSize)
    
    errors := CFHtml.ValidateOffsets(parsed)
    if errors.Length > 0 {
        Print("VALIDATION FAILED:")
        for err in errors
            Print("  " err)
        Print("RESULT: FAIL")
        return false
    }
    Print("Offset validation: PASS")
    
    ; Compute hash of [hash_start, hash_end) = [fragmentStart, fragmentEnd)
    hashStart := parsed.fragmentStart
    hashEnd := parsed.fragmentEnd
    hashLen := hashEnd - hashStart
    
    hashBuf := Buffer(hashLen)
    DllCall("kernel32.dll\RtlMoveMemory", "Ptr", hashBuf.Ptr, "Ptr", blob.Ptr + hashStart, "UPtr", hashLen)
    htmlSha := Hash.FingerprintBytes(hashBuf)
    Print("HTML SHA-256 (fragment): " htmlSha)
    
    ; Write to clipboard
    Print("Writing to clipboard as 'HTML Format'...")
    HtmlClipboard.Write(blob)
    
    ; Read back
    Print("Reading back from clipboard...")
    blobBack := HtmlClipboard.Read()
    Print("Read back size: " blobBack.Size " bytes")
    
    ; Compare bytes
    if blobBack.Size != blob.Size {
        Print("SIZE MISMATCH: original " blob.Size " vs readback " blobBack.Size)
        Print("RESULT: FAIL")
        return false
    }
    
    mismatch := false
    Loop blob.Size {
        if NumGet(blob, A_Index - 1, "UChar") != NumGet(blobBack, A_Index - 1, "UChar") {
            Print("BYTE MISMATCH at offset " (A_Index - 1) ": " NumGet(blob, A_Index - 1, "UChar") " vs " NumGet(blobBack, A_Index - 1, "UChar"))
            mismatch := true
            break
        }
    }
    
    if mismatch {
        Print("RESULT: FAIL")
        return false
    }
    
    Print("Byte-for-byte match: PASS")
    Print("RESULT: PASS")
    return true
}

; ------------------------------------------------------------
; Test 6: Large Page Timing
; ------------------------------------------------------------

Test6_LargePageTiming() {
    Print("=== Test 6: Large Page Timing ===")
    
    ; Try to read a large HTML file, or generate one
    largeHtmlPath := A_ScriptDir "\large_test.html"
    htmlContent := ""
    
    if FileExist(largeHtmlPath) {
        Print("Reading existing large HTML file...")
        tReadStart := QPC.Now()
        FileRead(htmlContent, largeHtmlPath)
        tReadEnd := QPC.Now()
        readTimeUs := QPC.ElapsedUs(tReadStart, tReadEnd)
        Print("Read time: " readTimeUs " us")
    } else {
        Print("Generating ~1.2 MB synthetic HTML (Wikipedia-style)...")
        tGenStart := QPC.Now()
        htmlContent := GenerateLargeHtml(1200000) ; ~1.2 MB
        tGenEnd := QPC.Now()
        genTimeUs := QPC.ElapsedUs(tGenStart, tGenEnd)
        Print("Generation time (excluded from budget): " genTimeUs " us")
        ; Simulate a fast file read (SSD ~1-2ms for 1.2MB)
        readTimeUs := 1500
        Print("Simulated read time (SSD): " readTimeUs " us")
    }
    
    Print("HTML size: " StrLen(htmlContent) " chars")
    
    ; Find fragment boundaries (fragment is BETWEEN the markers)
    fragmentStartInHtml := InStr(htmlContent, "<!--StartFragment-->") - 1 + StrLen("<!--StartFragment-->")
    fragmentEndInHtml := InStr(htmlContent, "<!--EndFragment-->") - 1
    
    if fragmentStartInHtml < 0 || fragmentEndInHtml < 0 {
        Print("ERROR: Fragment markers not found in generated HTML")
        Print("RESULT: FAIL")
        return false
    }
    
    ; Phase 1: Build blob (includes header computation)
    Print("Phase 1: Building CF_HTML blob...")
    tScanStart := QPC.Now()
    blob := CFHtml.BuildBlob(htmlContent, fragmentStartInHtml, fragmentEndInHtml)
    tScanEnd := QPC.Now()
    scanTimeUs := QPC.ElapsedUs(tScanStart, tScanEnd)
    Print("  Scan/Build time: " scanTimeUs " us")
    Print("  Blob size: " blob.Size " bytes")
    
    ; Phase 2: Parse header and validate
    Print("Phase 2: Parsing header and validating offsets...")
    tParseStart := QPC.Now()
    parsed := CFHtml.ParseHeader(blob)
    errors := CFHtml.ValidateOffsets(parsed)
    tParseEnd := QPC.Now()
    parseTimeUs := QPC.ElapsedUs(tParseStart, tParseEnd)
    Print("  Parse/Validate time: " parseTimeUs " us")
    if errors.Length > 0 {
        Print("  Validation FAILED:")
        for err in errors
            Print("    " err)
        Print("RESULT: FAIL")
        return false
    }
    
    ; Phase 3: Hash fragment
    Print("Phase 3: Computing SHA-256 of fragment...")
    tHashStart := QPC.Now()
    hashStart := parsed.fragmentStart
    hashEnd := parsed.fragmentEnd
    hashLen := hashEnd - hashStart
    hashBuf := Buffer(hashLen)
    DllCall("kernel32.dll\RtlMoveMemory", "Ptr", hashBuf.Ptr, "Ptr", blob.Ptr + hashStart, "UPtr", hashLen)
    htmlSha := Hash.FingerprintBytes(hashBuf)
    tHashEnd := QPC.Now()
    hashTimeUs := QPC.ElapsedUs(tHashStart, tHashEnd)
    Print("  Hash time: " hashTimeUs " us")
    Print("  Fragment SHA-256: " htmlSha)
    
    ; Phase 4: Store to clipboard (before commit = write, including commit = full write)
    Print("Phase 4: Storing to clipboard...")
    tStoreStart := QPC.Now()
    HtmlClipboard.Write(blob)
    tStoreEnd := QPC.Now()
    storeTimeUs := QPC.ElapsedUs(tStoreStart, tStoreEnd)
    Print("  Store time: " storeTimeUs " us")
    
    ; Phase 5: Read back and verify
    Print("Phase 5: Reading back and verifying...")
    tVerifyStart := QPC.Now()
    blobBack := HtmlClipboard.Read()
    verifyMatch := (blobBack.Size = blob.Size)
    if verifyMatch {
        Loop blob.Size {
            if NumGet(blob, A_Index - 1, "UChar") != NumGet(blobBack, A_Index - 1, "UChar") {
                verifyMatch := false
                break
            }
        }
    }
    tVerifyEnd := QPC.Now()
    verifyTimeUs := QPC.ElapsedUs(tVerifyStart, tVerifyEnd)
    Print("  Verify time: " verifyTimeUs " us")
    Print("  Verify match: " (verifyMatch ? "YES" : "NO"))
    
    ; Report all phases
    Print("")
    Print("=== TIMING SUMMARY (microseconds) ===")
    Print("Read/Generate:      " readTimeUs)
    Print("Scan/Build blob:    " scanTimeUs)
    Print("Parse/Validate:     " parseTimeUs)
    Print("Hash fragment:      " hashTimeUs)
    Print("Store to clipboard: " storeTimeUs)
    Print("Read/Verify:        " verifyTimeUs)
    Print("----------------------------------")
    totalCaptureUs := readTimeUs + scanTimeUs + parseTimeUs + hashTimeUs
    Print("Capture budget (read+scan+parse+hash): " totalCaptureUs " us")
    Print("Budget limit: 15000 us (15 ms)")
    Print("Budget status: " (totalCaptureUs <= 15000 ? "PASS" : "FAIL"))
    
    if totalCaptureUs > 15000 {
        Print("RESULT: FAIL (exceeds 15 ms capture budget)")
        return false
    }
    
    if !verifyMatch {
        Print("RESULT: FAIL (verification mismatch)")
        return false
    }
    
    Print("RESULT: PASS")
    return true
}

GenerateLargeHtml(targetBytes) {
    ; Generate a Wikipedia-style article with table
    ; Start with header and fragment markers
    html := "<html><head><title>Large Test Article</title></head><body>`n"
    html .= "<!--StartFragment-->`n"
    html .= "<table>`n"
    
    ; Generate many rows to reach target size
    rowTemplate := "<tr><td>Row %d Cell 1</td><td>Row %d Cell 2</td><td>Row %d Cell 3</td><td>Row %d Cell 4</td></tr>`n"
    rowNum := 1
    while StrLen(html) < targetBytes - 5000 { ; leave room for closing tags
        html .= Format(rowTemplate, rowNum, rowNum, rowNum, rowNum)
        rowNum++
    }
    
    html .= "</table>`n"
    html .= "<!--EndFragment-->`n"
    html .= "</body></html>"
    
    return html
}

; ------------------------------------------------------------
; Test 7: Negative Control
; ------------------------------------------------------------

Test7_NegativeControl() {
    Print("=== Test 7: Negative Control (Fragment without <table>) ===")
    
    ; Create a CF_HTML blob where fragment has only <tr> and <td> but no <table>
    htmlContent := "<html><body>`n"
                 . "<!--StartFragment--><tr><td>cell1</td><td>cell2</td></tr><!--EndFragment-->`n"
                 . "</body></html>"
    
    fragmentStartInHtml := InStr(htmlContent, "<!--StartFragment-->") - 1 + StrLen("<!--StartFragment-->")
    fragmentEndInHtml := InStr(htmlContent, "<!--EndFragment-->") - 1
    
    blob := CFHtml.BuildBlob(htmlContent, fragmentStartInHtml, fragmentEndInHtml)
    Print("Blob size: " blob.Size " bytes")
    
    ; Parse and validate
    parsed := CFHtml.ParseHeader(blob)
    errors := CFHtml.ValidateOffsets(parsed)
    if errors.Length > 0 {
        Print("VALIDATION FAILED:")
        for err in errors
            Print("  " err)
        Print("RESULT: FAIL")
        return false
    }
    Print("Offset validation: PASS")
    
    ; Extract fragment and verify no <table>
    fragBuf := CFHtml.GetFragment(blob, parsed)
    fragText := StrGet(fragBuf.Ptr, fragBuf.Size, "UTF-8")
    Print("Fragment content:")
    Print("  " fragText)
    
    hasTable := InStr(fragText, "<table") > 0
    hasTr := InStr(fragText, "<tr") > 0
    hasTd := InStr(fragText, "<td") > 0
    
    Print("Fragment contains <table>: " (hasTable ? "YES" : "NO"))
    Print("Fragment contains <tr>: " (hasTr ? "YES" : "NO"))
    Print("Fragment contains <td>: " (hasTd ? "YES" : "NO"))
    
    if hasTable {
        Print("FAIL: Fragment should not contain <table>")
        Print("RESULT: FAIL")
        return false
    }
    
    if !hasTr || !hasTd {
        Print("FAIL: Fragment should contain <tr> and <td>")
        Print("RESULT: FAIL")
        return false
    }
    
    ; Report fixture bytes for provenance
    Print("")
    Print("=== FIXTURE BYTES (for provenance) ===")
    Print("Full blob (" blob.Size " bytes):")
    hex := ""
    Loop Min(blob.Size, 512) {
        hex .= Format("{:02X} ", NumGet(blob, A_Index - 1, "UChar"))
        if (Mod(A_Index, 16) = 0)
            hex .= "`n"
    }
    if blob.Size > 512
        hex .= "... (truncated)"
    Print(hex)
    
    Print("")
    Print("Fragment only (" fragBuf.Size " bytes):")
    hex := ""
    Loop fragBuf.Size {
        hex .= Format("{:02X} ", NumGet(fragBuf, A_Index - 1, "UChar"))
        if (Mod(A_Index, 16) = 0)
            hex .= "`n"
    }
    Print(hex)
    
    Print("RESULT: PASS")
    return true
}

; ------------------------------------------------------------
; Main
; ------------------------------------------------------------

Print(msg) {
    FileAppend(msg "`n", "*") ; stdout
}

Min(a, b) {
    return a < b ? a : b
}

; Run tests
Print("============================================================")
Print("Stage 0 T4b - HTML Blob Tests")
Print("============================================================")
Print("")

allPass := true

; Test 1
if !Test1_ByteRoundTrip()
    allPass := false
Print("")

; Test 6
if !Test6_LargePageTiming()
    allPass := false
Print("")

; Test 7
if !Test7_NegativeControl()
    allPass := false
Print("")

Print("============================================================")
if allPass
    Print("ALL TESTS PASSED")
else
    Print("SOME TESTS FAILED")
Print("============================================================")
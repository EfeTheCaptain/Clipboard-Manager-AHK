#Requires AutoHotkey v2.0
; modules/richpaste.ahk
; Pure CF_HTML builder + real-clipboard PlaceBoth. No clipboard access in Build.

class RichPaste {
    static fmtHtml := 0

    static Escape(text) {
        text := StrReplace(text, "&", "&amp;")
        text := StrReplace(text, "<", "&lt;")
        text := StrReplace(text, ">", "&gt;")
        return text
    }

    static _Utf8Buffer(str) {
        if (str = "")
            return Buffer(0)
        size := StrPut(str, "UTF-8") - 1
        roomy := Buffer(size + 1, 0)
        StrPut(str, roomy.Ptr, "UTF-8")
        exact := Buffer(size, 0)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", exact.Ptr, "Ptr", roomy.Ptr, "UPtr", size)
        return exact
    }

    static Build(text) {
        escaped := RichPaste.Escape(text)
        html := "<html><body><!--StartFragment--><pre>" . escaped . "</pre><!--EndFragment--></body></html>"

        ; byte offsets (UTF-8) of marker boundaries within html
        startMarker := "<!--StartFragment-->"
        endMarker := "<!--EndFragment-->"
        markerStartChar := InStr(html, startMarker)
        markerEndChar := InStr(html, endMarker)
        ; StartFragment is first byte AFTER start marker.
        prefixStart := (markerStartChar > 0) ? SubStr(html, 1, markerStartChar - 1 + StrLen(startMarker)) : ""
        ; EndFragment first byte OF end marker (end BEFORE it).
        prefixEnd := (markerEndChar > 0) ? SubStr(html, 1, markerEndChar - 1) : ""
        fragStart := StrPut(prefixStart, "UTF-8") - 1
        fragEnd := StrPut(prefixEnd, "UTF-8") - 1

        htmlBytes := RichPaste._Utf8Buffer(html)
        htmlLen := htmlBytes.Size

        headerTemplate := "Version:0.9`n"
            . "StartHTML:{1:09}`n"
            . "EndHTML:{2:09}`n"
            . "StartFragment:{3:09}`n"
            . "EndFragment:{4:09}`n"
            . "`n"

        headerSizeGuess := 105
        attempt := 1
        while attempt <= 10 {
            startHTML := headerSizeGuess
            endHTML := headerSizeGuess + htmlLen
            startFragment := headerSizeGuess + fragStart
            endFragment := headerSizeGuess + fragEnd

            header := Format(headerTemplate, startHTML, endHTML, startFragment, endFragment)
            headerBytes := RichPaste._Utf8Buffer(header)
            newHeaderSize := headerBytes.Size

            if (newHeaderSize = headerSizeGuess)
                break
            headerSizeGuess := newHeaderSize
            attempt++
        }

        startHTML := headerSizeGuess
        endHTML := headerSizeGuess + htmlLen
        startFragment := headerSizeGuess + fragStart
        endFragment := headerSizeGuess + fragEnd

        header := Format(headerTemplate, startHTML, endHTML, startFragment, endFragment)
        headerBytes := RichPaste._Utf8Buffer(header)

        blob := Buffer(headerBytes.Size + htmlBytes.Size)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", blob.Ptr, "Ptr", headerBytes.Ptr, "UPtr", headerBytes.Size)
        DllCall("kernel32.dll\RtlMoveMemory", "Ptr", blob.Ptr + headerBytes.Size, "Ptr", htmlBytes.Ptr, "UPtr", htmlBytes.Size)

        ; validate
        if !(startHTML >= 0 && endHTML >= startHTML && startFragment >= startHTML
            && endFragment <= endHTML && startFragment < endFragment)
            return {ok: false, blob: Buffer(0), reason: "invalid_offsets"}

        return {ok: true, blob: blob, reason: ""}
    }

    static _InitFmt() {
        if (RichPaste.fmtHtml = 0)
            RichPaste.fmtHtml := DllCall("user32.dll\RegisterClipboardFormatW", "Str", "HTML Format", "UInt")
        return RichPaste.fmtHtml
    }

    static PlaceBoth(text) {
        try {
            if !DllCall("user32.dll\OpenClipboard", "Ptr", 0)
                return {placed: false, reason: "open_clipboard_failed"}

            try {
                if !DllCall("user32.dll\EmptyClipboard")
                    return {placed: false, reason: "empty_clipboard_failed"}

                ; CF_UNICODETEXT = 13
                textSize := (StrLen(text) + 1) * 2
                hText := DllCall("kernel32.dll\GlobalAlloc", "UInt", 0x0042, "UPtr", textSize, "Ptr")
                if !hText
                    return {placed: false, reason: "globalalloc_text_failed"}
                pText := DllCall("kernel32.dll\GlobalLock", "Ptr", hText, "Ptr")
                if !pText {
                    DllCall("kernel32.dll\GlobalFree", "Ptr", hText)
                    return {placed: false, reason: "globallock_text_failed"}
                }
                StrPut(text, pText, "UTF-16")
                DllCall("kernel32.dll\GlobalUnlock", "Ptr", hText)
                if !DllCall("user32.dll\SetClipboardData", "UInt", 13, "Ptr", hText, "Ptr") {
                    DllCall("kernel32.dll\GlobalFree", "Ptr", hText)
                    return {placed: false, reason: "setclipboarddata_text_failed"}
                }

                build := RichPaste.Build(text)
                if !build.ok
                    return {placed: false, reason: build.reason}
                blob := build.blob

                fmt := RichPaste._InitFmt()
                if !fmt
                    return {placed: false, reason: "register_format_failed"}

                hHtml := DllCall("kernel32.dll\GlobalAlloc", "UInt", 0x0042, "UPtr", blob.Size, "Ptr")
                if !hHtml
                    return {placed: false, reason: "globalalloc_html_failed"}
                pHtml := DllCall("kernel32.dll\GlobalLock", "Ptr", hHtml, "Ptr")
                if !pHtml {
                    DllCall("kernel32.dll\GlobalFree", "Ptr", hHtml)
                    return {placed: false, reason: "globallock_html_failed"}
                }
                DllCall("kernel32.dll\RtlMoveMemory", "Ptr", pHtml, "Ptr", blob.Ptr, "UPtr", blob.Size)
                DllCall("kernel32.dll\GlobalUnlock", "Ptr", hHtml)
                if !DllCall("user32.dll\SetClipboardData", "UInt", fmt, "Ptr", hHtml, "Ptr") {
                    DllCall("kernel32.dll\GlobalFree", "Ptr", hHtml)
                    return {placed: false, reason: "setclipboarddata_html_failed"}
                }

                return {placed: true, reason: ""}
            } finally {
                DllCall("user32.dll\CloseClipboard")
            }
        } catch Error as e {
            return {placed: false, reason: e.Message}
        }
    }
}
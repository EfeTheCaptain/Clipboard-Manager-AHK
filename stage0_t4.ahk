#Requires AutoHotkey v2.0
#SingleInstance Force
#NoTrayIcon

#Include %A_ScriptDir%\stage0_lib\imageput.ahk
#Include %A_ScriptDir%\modules\utils.ahk

fixturesDir := A_ScriptDir "\stage0_fixtures\"

fixtures := [
    "camel.png",
    "camel (1).png",
    "dromedary.png",
    "dromedary (1).png",
    "icons8-moon-70.png",
    "icons8-sunny-64.png",
    "icons8-sunrise-64.png",
    "icons8-sunset-64.png",
    "mammal.png"
]

FileAppend("=== T4: Image Round Trip ===`n", "*")
FileAppend("Fixtures: " fixtures.Length "`n", "*")

for idx, fname in fixtures {
    fpath := fixturesDir . fname
    if !FileExist(fpath) {
        FileAppend("  " fname ": MISSING`n", "*")
        continue
    }
    
    fsize := FileGetSize(fpath)
    
    try {
        img := ImagePutBuffer(fpath)
        w := img.Width
        h := img.Height
        
        ; Count alpha pixels in source
        srcAlpha := 0
        i := 0
        while (i < w * h) {
            a := NumGet(img, i * 4 + 3, "UChar")
            if (a < 255)
                srcAlpha++
            i++
        }
        
        ; Save as PNG
        outPath := A_ScriptDir "\stage0_t4_out_" idx ".png"
        ImagePutFile(img, outPath)
        outSize := FileGetSize(outPath)
        
        ; Load saved PNG and count alpha
        img2 := ImagePutBuffer(outPath)
        savedAlpha := 0
        i := 0
        while (i < w * h) {
            a := NumGet(img2, i * 4 + 3, "UChar")
            if (a < 255)
                savedAlpha++
            i++
        }
        
        alphaSurvived := (srcAlpha = savedAlpha)
        FileAppend("  " fname ": " w "x" h " src=" fsize " bytes png=" outSize " bytes srcAlpha=" srcAlpha " savedAlpha=" savedAlpha " alphaSurvived=" (alphaSurvived ? "YES" : "NO") "`n", "*")
    } catch Error as e {
        FileAppend("  " fname ": ERROR " e.Message "`n", "*")
    }
}

FileAppend("=== T4 COMPLETE ===`n", "*")
ExitApp 0

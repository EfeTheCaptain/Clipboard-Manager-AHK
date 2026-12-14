#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/fresh_driver.ahk
; Fresh-process driver for the REAL modules/store_wiring.ahk wiring. Each phase
; is a separate process; no adapters are copied from the older product test.
; Synthetic data and disposable stores under tests\_fresh_store\ only. This
; script never calls PutPicture/PlaceText and registers no listener, hotkey, or
; window, so the real clipboard, history, settings, and armed.flag are untouched.
; PIN comes from CBFRESH_PIN. Vault.iterations remains at its production default.

#Include %A_ScriptDir%\..\modules\store.ahk
#Include %A_ScriptDir%\..\modules\product.ahk
#Include %A_ScriptDir%\..\modules\picture.ahk
#Include %A_ScriptDir%\..\modules\store_wiring.ahk

global usingVault := true
global load := {values: Map("image_note_mb", 10)}
SecureStore.debounceMs := 60000

g_log := ""
g_pass := 0, g_fail := 0
args := Map()
for raw in A_Args {
    eq := InStr(raw, "=")
    if (SubStr(raw, 1, 2) = "--" && eq > 3)
        args[SubStr(raw, 3, eq - 3)] := SubStr(raw, eq + 1)
}
g_log := args.Has("log") ? args["log"] : ""
OnError(FreshError)

pin := EnvGet("CBFRESH_PIN")
phase := args.Has("phase") ? args["phase"] : ""
store := args.Has("store") ? args["store"] : ""
fixture := args.Has("fixture") ? args["fixture"] : ""
expectDeleted := args.Has("expectdeleted") && args["expectdeleted"] = "1"

if (pin = "")
    GuardFail("CBFRESH_PIN_empty")
if !RegExMatch(phase, "^(?:create|read|delete|wrongpin)$")
    GuardFail("bad_phase")
if !IsScratchPath(store) || !RegExMatch(store, "(?i)\.cvlt$")
    GuardFail("store_outside_fresh_store")
if !IsScratchPath(fixture)
    GuardFail("fixture_outside_fresh_store")
if !IsScratchPath(g_log)
    GuardFail("log_outside_fresh_store")

if (phase = "create")
    PhaseCreate(store, pin, fixture)
else if (phase = "read")
    PhaseRead(store, pin, fixture, expectDeleted)
else if (phase = "delete")
    PhaseDelete(store, pin, fixture)
else
    PhaseWrongPin(store, pin)
ExitApp(2)

PhaseCreate(store, pin, fixture) {
    if FileExist(store)
        GuardFail("refuse_overwrite")
    t0 := NowUs()
    o := SecureStore.Open(store, pin, true)
    Say("MEASURE open_ms=" Round((NowUs() - t0) / 1000) " iterations=" Vault.iterations)
    CheckTrue("new encrypted store opens", o.ok)
    if !o.ok {
        Say("OPEN_FAIL reason=" (o.HasProp("reason") ? o.reason : "?"))
        ExitApp(1)
    }

    markerText := "FRESHMARKER beta 2468 body"
    secondText := "second fresh row 1357"
    r1 := CaptureProductText(markerText)
    idT1 := r1.id
    CheckTrue("first synthetic text inserted", idT1 > 0)
    r2 := CaptureProductText(secondText)
    idT2 := r2.id
    CheckTrue("second synthetic text inserted", idT2 > 0)

    dibA := MakeDib32(8, 8)
    ra := CaptureProductImage(dibA, dibA.Size, "dib")
    idA := ra.id
    CheckTrue("image A inserted", idA > 0)
    fullA := Cards.Full(idA)
    refA := fullA["image_path"]
    Check("image A uses a vault reference", SubStr(refA, 1, 6), "vault:")

    dibB := MakeDib32(6, 4)
    rb := CaptureProductImage(dibB, dibB.Size, "dib")
    idB := rb.id
    CheckTrue("image B inserted", idB > 0)
    fullB := Cards.Full(idB)
    refB := fullB["image_path"]
    Check("image B uses a vault reference", SubStr(refB, 1, 6), "vault:")

    ra2 := CaptureProductImage(dibA, dibA.Size, "dib")
    Check("same picture deduplicates through real wiring", ra2.id, idA)
    Check("four cards survive capture", Cards.Counts().total, 4)

    SecureStore.Save()
    SecureStore.Close()
    if FileExist(fixture)
        FileDelete(fixture)
    FileAppend("idT1=" idT1 "`nidT2=" idT2 "`nidA=" idA "`nidB=" idB
        . "`nrefA=" refA "`nrefB=" refB "`n", fixture, "UTF-8")
    FinishPhase("create")
}

PhaseRead(store, pin, fixture, expectDeleted) {
    t0 := NowUs()
    o := SecureStore.Open(store, pin, false)
    Say("MEASURE open_ms=" Round((NowUs() - t0) / 1000) " iterations=" Vault.iterations)
    if !o.ok {
        Say("OPEN_FAIL reason=" (o.HasProp("reason") ? o.reason : "?"))
        ExitApp(4)
    }
    fx := ReadFixture(fixture)
    idA := fx["idA"] + 0, idB := fx["idB"] + 0
    refA := fx["refA"], refB := fx["refB"]

    CheckTrue("first fresh text is searchable", Cards.SearchCount("2468") >= 1)
    CheckTrue("second fresh text is searchable", Cards.SearchCount("1357") >= 1)
    if expectDeleted {
        gone := Cards.Full(idA)
        CheckTrue("deleted card stays deleted", !IsObject(gone) && gone = 0)
        CheckTrue("deleted sealed blob stays gone", !FileExist(BlobPath(refA)))
        CheckImageRoundTrip(refB, idB, 6, 4, "surviving image B")
    } else {
        CheckImageRoundTrip(refA, idA, 8, 8, "image A")
        CheckImageRoundTrip(refB, idB, 6, 4, "image B")
    }
    SecureStore.Close()
    FinishPhase("read")
}

PhaseDelete(store, pin, fixture) {
    t0 := NowUs()
    o := SecureStore.Open(store, pin, false)
    Say("MEASURE open_ms=" Round((NowUs() - t0) / 1000) " iterations=" Vault.iterations)
    CheckTrue("store opens for deletion", o.ok)
    if !o.ok {
        Say("OPEN_FAIL reason=" (o.HasProp("reason") ? o.reason : "?"))
        ExitApp(4)
    }
    fx := ReadFixture(fixture)
    idA := fx["idA"] + 0
    refA := fx["refA"], refB := fx["refB"]
    del := Cards.Delete(idA)
    Check("deletion removes one row", del.deleted, 1)
    DeletePayload(del.payload)
    CheckTrue("deleted sealed blob is gone", !FileExist(BlobPath(refA)))
    CheckTrue("other sealed blob survives", FileExist(BlobPath(refB)))
    SecureStore.Save()
    SecureStore.Close()
    FinishPhase("delete")
}

PhaseWrongPin(store, pin) {
    o := SecureStore.Open(store, pin, false)
    Say("WRONGPIN ok=" o.ok " reason=" (o.HasProp("reason") ? o.reason : "?"))
    if !o.ok
        ExitApp(3)
    SecureStore.Close()
    ExitApp(1)
}

CheckImageRoundTrip(ref, id, w, h, label) {
    ld := Store_LoadPicture(ref)
    CheckTrue(label " loads through real wiring", ld.ok)
    if !ld.ok
        return
    dib := MakeDib32(w, h)
    conv := Picture.FromClipboard(dib, dib.Size, "dib")
    CheckTrue(label " canonical conversion succeeds", conv.ok)
    if !conv.ok
        return
    CheckTrue(label " bytes round trip exactly",
        ld.len = conv.len && BytesEqual(ld.png, conv.png, ld.len))
    Check(label " fingerprint matches the card",
        Picture.Fingerprint(ld.png, ld.len), Cards.Full(id)["fingerprint"])
}

ReadFixture(path) {
    fx := Map()
    for line in StrSplit(FileRead(path, "UTF-8"), "`n", "`r") {
        if (line = "")
            continue
        eq := InStr(line, "=")
        if eq
            fx[SubStr(line, 1, eq - 1)] := SubStr(line, eq + 1)
    }
    return fx
}

BlobPath(ref) {
    return SecureStore.blobDir . "\" . StrLower(SubStr(ref, 7)) . ".cbin"
}

IsScratchPath(path) {
    root := A_ScriptDir . "\_fresh_store\"
    return path != "" && InStr(path, root, false) = 1 && !InStr(path, "..")
}

GuardFail(why) {
    Say("GUARD_FAIL " why)
    ExitApp(2)
}

FinishPhase(name) {
    global g_fail
    Say("PHASE_DONE " name)
    ExitApp(g_fail ? 1 : 0)
}

FreshError(e, mode) {
    try Say("ONERROR " e.Message " @" e.Line)
    ExitApp(9)
}

Say(s) {
    global g_log
    if IsScratchPath(g_log)
        FileAppend(s "`n", g_log, "UTF-8")
}

Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass++
        Say("PASS: " name)
    } else {
        g_fail++
        Say(Format("FAIL: {} got=[{}] want=[{}]", name, got, want))
    }
}

CheckTrue(name, cond) {
    global g_pass, g_fail
    if cond {
        g_pass++
        Say("PASS: " name)
    } else {
        g_fail++
        Say("FAIL: " name)
    }
}

BytesEqual(a, b, len) {
    if (len < 0 || a.Size < len || b.Size < len)
        return false
    Loop len
        if (NumGet(a, A_Index - 1, "UChar") != NumGet(b, A_Index - 1, "UChar"))
            return false
    return true
}

NowUs() {
    static frequency := 0
    counter := 0
    if !frequency
        DllCall("kernel32.dll\QueryPerformanceFrequency", "Int64*", &frequency)
    DllCall("kernel32.dll\QueryPerformanceCounter", "Int64*", &counter)
    return (counter * 1000000) // frequency
}

; Copied from tests/t_picture.ahk: a synthetic 32-bpp top-down DIB.
MakeDib32(w, h) {
    hdr := 40, px := w * 4 * h
    d := Buffer(hdr + px, 0)
    NumPut("UInt", hdr, d, 0)
    NumPut("Int", w, d, 4)
    NumPut("Int", -h, d, 8)
    NumPut("UShort", 1, d, 12)
    NumPut("UShort", 32, d, 14)
    NumPut("UInt", 0, d, 16)
    NumPut("UInt", px, d, 20)
    Loop h {
        y := A_Index - 1
        Loop w {
            x := A_Index - 1
            off := hdr + (y * w + x) * 4
            NumPut("UChar", 0x20 + x * 20, d, off)
            NumPut("UChar", 0x60 + y * 20, d, off + 1)
            NumPut("UChar", 0xC8, d, off + 2)
            NumPut("UChar", 0xFF, d, off + 3)
        }
    }
    return d
}

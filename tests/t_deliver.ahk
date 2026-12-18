#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; tests/t_deliver.ahk
; Synthetic tests for modules/deliver.ahk, the pick-to-paste decision.
;
; Safety: no clipboard read, no clipboard write (the place function is a synthetic
; stub, not Recall's real writer), no keystroke (the send function counts calls
; instead of sending), no window is focused and nothing is read back from an
; application. The whole point is that "sent" and "confirmed" can be proven
; without doing either to a real program.

#Include %A_ScriptDir%\..\modules\deliver.ahk

g_out := A_ScriptDir . "\t_deliver_results.txt"
if FileExist(g_out)
    FileDelete(g_out)
OnError(TestError)
TestError(e, mode) {
    FileAppend("ONERROR " e.Message " @" e.Line "`n", A_ScriptDir . "\t_deliver_results.txt", "UTF-8")
    ExitApp(9)
}
g_pass := 0, g_fail := 0
Say(s) {
    FileAppend(s "`n", g_out, "UTF-8")
}
Check(name, got, want) {
    global g_pass, g_fail
    if (got = want) {
        g_pass++, Say("PASS: " name)
    } else {
        g_fail++, Say("FAIL: " name)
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

; ---- synthetic seams -------------------------------------------------------
; $placeResult is what the place function returns; $sent counts keystrokes.
placeResult := {placed: true, reason: ""}
placeCalls := 0
Place(payload) {
    global placeCalls, placeResult
    placeCalls++
    return placeResult
}
sent := 0
Send() {
    global sent
    sent++
}
verifyResult := 0
verifyCalls := 0
Verify(hwnd, tok, ms, prefixes) {
    global verifyCalls, verifyResult
    verifyCalls++
    return verifyResult
}
payload := {status: "text", text: "hello synthetic", id: 1}

; ---- the decision function alone ------------------------------------------
Check("paste off is not_armed",
    Deliver.Decide({paste: false, placed: true}), "not_armed")
Check("nothing placed is not_placed",
    Deliver.Decide({paste: true, placed: false}), "not_placed")
Check("no target is refused",
    Deliver.Decide({paste: true, placed: true, targetHwnd: 0}), "refused_no_target")
Check("focus not restored is refused",
    Deliver.Decide({paste: true, placed: true, targetHwnd: 1, focusRestored: false}), "refused_focus")
Check("a higher integrity target is refused",
    Deliver.Decide({paste: true, placed: true, targetHwnd: 1, focusRestored: true,
        targetRid: 0x3000, selfRid: 0x2000}), "refused_elevated")
Check("equal integrity is allowed",
    Deliver.Decide({paste: true, placed: true, targetHwnd: 1, focusRestored: true,
        targetRid: 0x2000, selfRid: 0x2000}), "send")
Check("unknown integrity (-1) is allowed, not assumed elevated",
    Deliver.Decide({paste: true, placed: true, targetHwnd: 1, focusRestored: true,
        targetRid: -1, selfRid: 0x2000}), "send")

; ---- paste not asked for: text is placed, no keystroke ---------------------
sent := 0, placeCalls := 0, verifyCalls := 0
r := Deliver.Run(payload, Place, Send, 0, false, Verify)
Check("paste off still places the text", r.placed, true)
Check("paste off never sends", r.sent, false)
Check("paste off never confirms", r.confirmed, false)
Check("paste off reports placed", r.status, "placed")
Check("paste off sent no keystroke", sent, 0)
Check("paste off did not read anything back", verifyCalls, 0)

; ---- a failed placement stops before focus or keys -------------------------
placeResult := {placed: false, reason: "item_gone"}
sent := 0
r := Deliver.Run(payload, Place, Send, 0, true, Verify)
Check("a failed placement reports not_placed", r.status, "not_placed")
Check("a failed placement names its reason", r.reason, "item_gone")
Check("a failed placement sends nothing", sent, 0)
placeResult := {placed: true, reason: ""}

; ---- real path with no target cannot be driven without a window, so the
;      refusal branch is exercised through Decide above. The synthetic target
;      here is this process's own console-less self: hwnd 0 is the honest "no
;      target" case and must never send.
sent := 0
r := Deliver.Run(payload, Place, Send, 0, true, Verify)
Check("with paste on and no target, nothing is sent", sent, 0)
Check("with paste on and no target, the reason is named", r.reason, "refused_no_target")
Check("no target is not reported as placed", r.status != "placed", true)
Check("no target is not confirmed", r.confirmed, false)

; ---- static method bound via ObjBindMethod vs bare taken value --------
; AHK v2 class statics: taken as a bare value they receive arguments in
; wrong slots (first argument dropped) and .Call throws "Missing a required
; parameter." when the arity does not line up. Run must be handed the bound
; wrapper so the static is invoked as a real method with all arguments.
class BoundPlace {
    static Place(p) {
        global boundReceived
        boundReceived := p
        return {placed: true, reason: ""}
    }
}
boundReceived := ""
sent := 0, placeCalls := 0, verifyCalls := 0
r := Deliver.Run(payload, ObjBindMethod(BoundPlace, "Place"), Send, 0, false, Verify)
Check("bound static Place ran with the payload", boundReceived = payload, true)
Check("bound static Place result is placed", r.placed, true)
Check("bound static Place path sent nothing", sent, 0)
Check("bound static Place path did not confirm", r.confirmed, false)

sent := 0
threw := false
ranInstead := false
; Clear the recorder first: the bound run above left a payload in it, and without
; this the "never ran" check below would pass even if the bare value did run.
boundReceived := ""
try {
    Deliver.Run(payload, BoundPlace.Place, Send, 0, false, Verify)
    ranInstead := true
} catch as e {
    threw := true
    Check("bare static Place .Call throws missing parameter", InStr(e.Message, "required parameter") > 0, true)
}
; One flag per outcome, so name says measured: if future interpreter
; stops rejecting bare value, fails instead quietly agreeing.
CheckTrue("bare static Place value throws when called", threw)
CheckTrue("bare static Place did not run", ranInstead = false)
Check("bare static Place never ran", boundReceived = "", true)

Say("")
Say(Format("PASS_COUNT={} FAIL_COUNT={}", g_pass, g_fail))
Say(g_fail = 0 ? "ALL_ASSERTIONS_PASS" : "ASSERTIONS_FAILED")
ExitApp(g_fail = 0 ? 0 : 1)

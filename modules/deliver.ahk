; modules/deliver.ahk
; The step between a picked card and a paste in the target application.
;
; Why this exists: modules/recall.ahk turns a card into a payload and places it
; on the clipboard. modules/paste.ahk knows how to give focus back and send
; Ctrl+V. Nothing decided the order or said what happened. This module is that
; decision, and it keeps two words apart that are easy to blur:
;
;   SENT       the placement and the keystroke were performed, and the focus
;              check did not refuse them. It does NOT claim the target received
;              the text: SendInput reports events queued, not events delivered.
;   CONFIRMED  the target was read back and its text equals the token. That is a
;              stronger claim, and it is only possible when a readable control
;              class is explicitly allowed (verification is off by default).
;
; Both are reported as separate fields, so a caller can never show "confirmed"
; for a send it did not verify. Refusals name themselves and send nothing.
;
; A paste keystroke is the only part of this build that types into another
; window. It is done only when the caller passes paste := true, which the product
; does only when the owner put "paste" in armed.flag.

#Include %A_LineFile%\..\paste.ahk

class Deliver {
    ; The decision, isolated so it can be exercised without a window, a clipboard
    ; or a keystroke. Returns a status word:
    ;   not_armed       paste was not requested; the caller may still place text
    ;   refused_no_target   no window handle was recorded
    ;   refused_focus       the target never became foreground
    ;   refused_elevated    the target runs at higher integrity; UIPI would block it
    ;   send            focus is ours; perform the keystroke
    ;   placed          text was placed but no keystroke was asked for
    ;
    ; $opts.paste is the word "paste" written by the owner in armed.flag. The
    ; parameter below is named withPaste because AHK identifiers are
    ; case-insensitive and `paste` would shadow the Paste class.
    static Decide(opts) {
        if !(IsObject(opts) && opts.paste)
            return "not_armed"
        if !opts.placed
            return "not_placed"
        if (opts.targetHwnd = 0)
            return "refused_no_target"
        if !opts.focusRestored
            return "refused_focus"
        if (opts.targetRid >= 0 && opts.selfRid >= 0 && opts.targetRid > opts.selfRid)
            return "refused_elevated"
        return "send"
    }

    ; Full path. $place puts the payload on the clipboard (Recall.Place).
    ; $sendFn performs the keystroke; the product passes Paste.SendPasteKeys and a
    ; test passes a synthetic function, so the flow can be proven without typing
    ; into anything real. $verifyFn is optional; when omitted, nothing is read.
    ;
    ; Returns {status, sent, confirmed, placed, reason, focus, verify}.
    static Run(payload, placeFn, sendFn, targetHwnd, withPaste, verifyFn := 0, classPrefixes := "") {
        placed := placeFn.Call(payload)
        res := {status: "", sent: false, confirmed: false,
            placed: (IsObject(placed) && placed.placed),
            reason: (IsObject(placed) ? placed.reason : "place_failed"),
            focus: 0, verify: 0}
        if !res.placed {
            res.status := "not_placed"
            return res
        }
        if !withPaste {
            res.status := "placed"
            return res
        }
        focus := Paste.RestoreFocus(targetHwnd, Paste.focusTimeoutMs)
        res.focus := focus
        selfRid := Paste.SelfRid()
        targetRid := (targetHwnd = 0) ? -1 : Paste.ProcessRid(targetHwnd)
        status := Deliver.Decide({paste: true, placed: true, targetHwnd: targetHwnd,
            focusRestored: focus.ok, targetRid: targetRid, selfRid: selfRid})
        res.status := status
        if (status != "send") {
            res.reason := status
            return res
        }
        sendFn.Call()
        res.sent := true
        res.status := "sent"
        res.reason := ""
        if IsObject(verifyFn) {
            v := verifyFn.Call(targetHwnd, payload.text, Paste.verifyTimeoutMs, classPrefixes)
            res.verify := v
            ; Only a real read-back that EQUALS the token earns "confirmed".
            ; An unreadable or unallowlisted target is not a failure of the send,
            ; and it is never promoted to confirmed.
            if (IsObject(v) && v.verified)
                res.confirmed := true
        }
        return res
    }
}

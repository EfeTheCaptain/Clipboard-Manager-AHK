# LOG

## 2026-12-22 (planner) — slice §13 / §26: settings readability, picker wheel, preview font

- Owner feedback read verbatim from `docs/CHANGES.md:119-124` (commit 8e45765). Wrote
  `docs/SPEC.md` §13 (with §12.3/§12.5 cross-references only; no existing item rewritten)
  and `docs/ROADMAP.md` §26 (W1/W2/W3 disjoint lanes, W3 last).
- Verified, not assumed: Save/Close physically overlap in settingsui.ahk (`btnSave` x
  = w−140 w110 vs `btnClose` x = w−100 w84 → overlap x460..530, w=560, line ~151/155);
  checkbox rows get no colour options (`sg.AddCheckBox(..., key)`, line ~128 → black
  text on dark); top hint is s8 (line ~100); labels are raw key names + parentheticals
  (lines ~115-117, 134); hint lists key names raw (line ~183-188).
- Verified: `_OnWheel` list branch (picker.ahk:1271-1312) only paginates on wheel-down
  at the last row — no scrolling in either direction; `_StripScrollbars` (:417) clears
  bits but `lv.Modify(n, "Vis")` in `_MoveSelection` (:1528-1529) re-asserts WS_VSCROLL
  after the two ad-hoc re-strip sites (:810, :1587), matching the owner's video (bar
  appears after arrow-nav, then native wheel works).
- Verified: picker Gui is rebuilt per `Open` (`Open` → `_Build`, :104), so a
  `preview_font_size` key applied at build = "next open" semantics, same as pct keys.
  Prose preview font is hard-coded s13 (:351); mono auto-fit candidate list is
  `[12,11,10,9]` per §12.3.3.
- Design pick [decided]: approach (i) — style bits stay stripped forever (§12.3.1
  guarantee outranks the fix), wheel scrolling implemented by us via `LVM_SCROLL`
  3 rows/notch both directions, pagination only at the end, and one idempotent
  `_EnsureBarsStripped()` choke point called after every mutation. Probe gate first in
  W2; recorded selection-based fallback stays inside the same approach if `LVM_SCROLL`
  is a no-op with bits stripped. Approach (ii) (keep style, hide bar) rejected: it
  violates §12.3.1's decided no-style-bits rule.
- Design pick [decided]: hover info via built-in `ToolTip` + pure `_HoverTextFor`
  hit-test seam (testable headless); plain-English label/info table in SPEC §13.4
  (18 keys) to copy verbatim; top hint paragraph removed (apply timing moved to hover
  boxes); `preview_font_size` default 14, range 10–28, prose at build, mono candidates
  capped at the chosen size, fit guarantee intact.
- Open risk: whether `LVM_SCROLL` scrolls a ListView whose WS_VSCROLL bits are
  stripped on this comctl version — decided by the W2 probe, fallback pre-specified;
  tests assert top-index either way.

## 2026-12-20 — HTML categorization / picker search UX planning

Decisions written to `docs/SPEC.md` §11.5–§11.7 and `docs/ROADMAP.md` §23.

- Read, not assumed: `kinds.ahk` order and helpers, `capture.ahk:338–397`,
  `cards.ahk:92–123`, `product.ahk:181–187`, `picker.ahk:83–102 / 207–217 / 292–311 /
  392–401 / 620–639 / 826–890`, `format.ahk:130–161`, `recall.ahk:92–100`,
  `clipboard.ahk:234–236`, `tests\t_kinds.ahk`, `tests\t_picker_ui.ahk:230`.
- Verified: capture extracts only `CF_UNICODETEXT`/`CF_TEXT` (`capture.ahk:347–354`,
  `StrGet`) and never reads `HTML Format` (`:338–339`), so the pipeline has no place that
  collapses newlines. Single-line `outerHTML` therefore points at the browser as the
  source, not the app — M-HT1 proves this with bytes.
- Verified: `_LooksLikeCode` needs ≥3 lines (`kinds.ahk:235`), so single-line markup can
  only fall to `text`/`web`. That is the categorization gap; rule is in SPEC §11.5.3.
- Verified: `Open()` never focuses the search Edit and `_UpdateSearchHint()` runs from
  `_Build()` before `Show()`, so a "hidden because focused" explanation is not supported;
  M-PH1 must assert rendered `IsWindowVisible`, not `.Value`.
- Assumptions listed at SPEC §11.5-1 and §11.6-1 (4 + 3 items) — rejectable in one pass.

## 2026-12-20 (orchestrator) — HTML slice repairs + picker re-dispatch
- t_kinds ran 62/64: doctype fixture (2-space indent, `<!` never markup per SPEC 11.5.3) and lone `</div>` fixture (spec regex allows `</` -> code) were fixture-vs-spec mismatches; kinds.ahk implementation verified verbatim-correct.
- SPEC 11.5 item 5 (_LooksLikeTable extension for raw single-line `<table`) was not implemented by the first pass; added to fix brief.
- CLIPBOARD SAFETY DECISION: t_html_trace.ahk as written writes synthetic text to the live A_Clipboard; the owner's running manager (PID 17008) would capture it into history, violating "preserve history / never touch live clipboard" (ROADMAP :1340-1342), which overrides M-HT1's physical-write bullet. Physical round-trip becomes opt-in (`--live-clipboard`); default path proves paste structurally via Recall.Payload byte-identity (PlaceText is a bare `A_Clipboard := s`, clipboard.ahk:234-236). Also removed a duplicated clipboard-restore block (lines 117-122).
- Picker coder partial run hit step cap and corrupted picker.ahk (deleted _StartFocusWatch() and exStyle := lines; X button at x450 collides with timeCtl; _OnClearClick referenced but undefined). picker.ahk reverted to HEAD (3249e7d); fresh coder dispatched with verified facts baked in.

## 2026-12-20 (orchestrator) — t_html_trace hang root-caused via diagnostics
- Two zz_html_diag probes (since deleted) proved: (1) test never called SQLiteTest.Init/Cards.EnsureSchema -> IntakeText threw plain-string "prepare failed (21)/(1)"; (2) test's TestError handler accessed e.Message on plain-string throws -> nested error -> unredirectable #32770 dialog -> silent hang with zero output (the t_product.ahk:29-31 trap).
- Also found: recall.ahk missing from includes (Recall undefined), and multi-line sample used 2-space indent (-> list, not code; same trap as the t_kinds doctype fixture).
- Production history DB was NOT touched: no DB was ever opened by the hung runs (Init never ran); diag runs used only tests\zz_html_diag.db (deleted).
- Fix brief: brief_html_fix2.md (5 surgical edits, single file). t_html_trace lane added to run_tests.ps1 list earlier this session.

## 2026-12-20 (orchestrator) - picker gate fixes + suite ALL_PASS milestone
- M-PH3 punctuation VK map (REAL product bug): type-anywhere appended Chr(wParam) for OEM VKs; punctuation VKs are not ASCII (Chr(0xBD) is not "-"). Fixed in picker.ahk _OnKeyDown: letters/digits unchanged, six OEM VKs (0xBA..0xBF) mapped to US-layout unshifted chars (0x3B,0x3D,0x2C,0x2D,0x2E,0x2F); outer guard already excludes Shift so unshifted is correct.
- Close() teardown (REAL product bug): closing the picker within 180 ms of typing left the _ApplySearch debounce armed; it fired against the destroyed search control -> "The control is destroyed" crash dialog (ONERROR @464 in t_picker_ui). Fixed: Close() now cancels the _ApplySearch debounce and stops the focus watch, and _Refresh gained an `if !Picker.gui return` guard.
- M-PH1 test fix (test-only): Gui Focus events never fire headless (probe-verified across 4 probes: programmatic Value/Focus, WinActivate, message-loop idle). Test now calls Picker._OnSearchFocus() directly (established pattern) and source-checks the OnEvent("Focus", ...) wiring at picker.ahk:222.
- t_store_product ruling (fixture-vs-spec, same category as the t_kinds fixes): r5 seeds single-line markup containing <table with NO flags and expected kind=text (pre-slice behavior). SPEC 11.5 item 5 mandates single-line markup containing <table -> table (kinds.ahk:213 cites it; t_kinds.ahk:101 asserts the same shape). Expectation updated to table; check renamed.
- Milestone: full suite SUITE_VERDICT=ALL_PASS, 22/22 lanes (t_picker_ui 126/126, t_store_product 57/57, t_kinds 66/66, t_html_trace 14/14). zz_* scratch files deleted. Next: reviewer audit, then two focused commits (HTML slice; picker slice). docs/*, run_tests.ps1, t_picker.ahk stay uncommitted; never push.
## 2026-12-20 (orchestrator) - reviewer round 1 outcome + post-review fixes
- Reviewer round 1 (ses_d6e9c785effevBoxs0hMIL6wao) returned INCOMPLETE: the review patch was unreadable (orchestrator error - PowerShell `>` redirect wrote UTF-16); review was done against the on-disk files instead. Its "nothing else changed" gap was closed by the orchestrator: patch regenerated as UTF-8, hunk scan shows all 18 hunks map to slice work, no stray changes.
- REAL finding fixed: clearBtn stayed at build-time x416 while _OnSize shrinks the Edit; at MinSize 760x440 (searchW=160, Edit 10-170, vagueCtl 330-490) the X landed on the Any-word checkbox (SPEC 11.1:211 no-overlap). Fixed: _OnSize now moves clearBtn to (10 + searchW - 24, 11) - reproduces build-time x416 at searchW=430.
- REAL finding fixed: t_html_trace --live-clipboard saved/restored only TEXT (A_Clipboard read), so an owner picture/file clipboard would be cleared by the test. Fixed: ClipboardAll() save + restore (round-trips text, pictures, file collections, empty).
- REFUTED: reviewer finding 11 claimed clipboard.ahk:234-236 has no PlaceText; byte check shows `PlaceText(s) { A_Clipboard := s }` exactly there - the test comment and the earlier LOG entry were correct.
- Noted, not acted: finding 1 (_MoveSelection -> _Refresh) is covered by the _Refresh guard; findings 8/9/10 (tautological assertions, dead Fmt.KindLabel, stale SPEC 11.1 three-column sentence) are pre-existing/out of scope.
- Gates after fixes: full suite SUITE_VERDICT=ALL_PASS 22/22 (t_picker_ui 126/126, t_html_trace 14/14, t_store_product 57/57, t_kinds 66/66). Two focused local commits next; docs/*, run_tests.ps1, t_picker.ahk stay uncommitted; no push.
## 2026-12-20 (orchestrator) - M-FR1 freeze evidence pass: verdict FREEZE_CAUSE=NONE_CONFIRMED
- Scope/artefacts: owner symptom - picker dismissable but tabs/controls dead, window responsive, script restart cured it. Evidence-first rule (SPEC 11.8): no cause claimed without proof. Artefacts: tests\t_freeze_probe.ahk + tools\run_freeze_probe.ps1 (diagnostic probe, not a suite lane; ROADMAP 24 had named t_picker_freeze.ahk / docs\FREEZE_EVIDENCE.md - this section is the evidence report, ROADMAP reconciliation by planner). Probe PASS 12/12; full suite after all edits SUITE_VERDICT=ALL_PASS 22/22.
- logs\startup_error.txt: ABSENT. The app registers OnError(Fatal) at clipboard.ahk:59 with the correct 2-param contract; minimal AHK scripts PROVED an OnError registered on the auto-execute thread is inherited by timer threads (handler fired, mode=[Exit], ExitApp(7)). So ANY unhandled throw in the app writes startup_error.txt and ExitApp(1) - the app EXITS, it never parks frozen. No startup_error.txt in owner logs => no throw ever occurred in the app.
- Mechanism verdicts (SPEC 11.8.2):
  - STUCK `refreshing` FLAG -> silent no-op refreshes: REPRODUCED in probe P1 (3/3): flag stuck true => rows stale, tabs/search look dead, window + hotkeys alive, restart cures - matches the owner symptom shape exactly. TRIGGER UNPROVEN (the finally always clears; no in-source path found that leaves it stuck) => cannot be confirmed as the cause. Leading unverified hypothesis: a slow pure-AHK trigram similar/vague ranking on a large history holding the flag for minutes on a timer thread.
  - OnMessage handler stacking: REFUTED by counts - one delivery per keypress, not two.
  - Timer starvation (MaxThreads=1): REFUTED by probe P5 - timer loop stays alive across hide/Close; own one-shot fires after hide.
  - #32770 dialog from unguarded dismissal: P3a proves _Dismiss with gui=0 CAN raise (unguarded path in source), but P3c proves the REAL watcher tick after Close raises nothing (self-guarded); the probe-only gui=0 guard was reverted as unreachable per evidence. And even a throw would log+exit via OnError(Fatal), not freeze.
  - sqlite blocking: REFUTED - database.ahk:87-89 sets journal_mode=WAL, busy_timeout=3000, synchronous=FULL; readers never block writers; worst-case contention throws after 3 s, so sqlite cannot pin the refreshing flag indefinitely.
  - FileDelete crash: REFUTED for the app - all six call sites (picker.ahk:860, settings.ahk:214/217/221, store.ahk:294, store_wiring.ahk:52) are FileExist-guarded. (Scratch harnesses DID hit unguarded FileDelete throwing Error (2) on an absent file - AHK v2 throws; that was test code, never app code.)
- Reproduced and fixed in this slice (M-SR1): P4 stray debounce - a pending _ApplySearch debounce was NOT cancelled by _Dismiss and fired after dismissal against hidden controls. Fix: _ResetSearchState() (picker.ahk:994; query/hint/X only, filters untouched) + debounce cancel on every hide path. Probe P4 is a regression assertion that fails pre-fix and passes post-fix.
- AHK v2 facts proven this session (for future harnesses): FileDelete on a nonexistent file THROWS Error (2) - always FileExist-guard; the OnError callback contract is (Thrown, Mode) and omitted trailing params require a star - a 1-param handler is an INVALID callback that never fires and the error falls through to the #32770 dialog (the exact freeze shape); OnError(fn, false) unregisters (false=0), use 1; an empty results file with a parked #32770 means the error escaped the handler.
- Verdict line: FREEZE_CAUSE=NONE_CONFIRMED. Per ROADMAP 24, M-FR2 is SKIPPED, not failed; the freeze stays open with the probe as the standing gate. Naming the stuck-flag trigger needs owner repro detail (what they were doing: search mode, history size) plus one LIVE session (M-SV1 - requires owner authorization, focus-stealing).
- In-flight note: M-SR1 spec-letter alignment (SPEC A11.9-2 items 1(f)/4/5) landing via two CODERs: Picker.Hide() + the ROADMAP-sanctioned one-line clipboard.ahk ShowWindow change; _OnPick reset moved to after onPick.Call; six-path headless reset assertions added to tests\t_picker_ui.ahk. Gates re-run before the focused commit.
## 2026-12-20 (orchestrator) - Timer-identity fix (commit b589076) + M-SR1 counter seam
- Correction to the M-SR1 record above: the debounce/idle/focus cancels inside the committed slice (7592b66) were INEFFECTIVE. SetTimer matches timers by object identity and every ObjBindMethod call creates a new object, so every fresh-instance cancel in the app was dead. Discovered when the ROADMAP-24 refresh-counter assertions failed 7/7 (the counter kept climbing after each supposedly-cancelled dismissal).
- Evidence probe (temp msr1_probe.ahk): T1 cross-instance cancel = STRAY_FIRED; T2 same-instance cancel = CANCEL_WORKED; T2b two fresh arms + one cross cancel = both fired; T3 programmatic Edit.Value := does NOT fire Change.
- Leaks proven by the same reading: the 2 s _CheckIdle tick survived Close and re-armed per Open; the 200 ms _CheckFocusLost poll survived every dismissal and accumulated one timer per Open (both guarded no-ops, but permanent accumulations); store.ahk _DebouncedSave had the identical dead-cancel pattern (stray fires were guarded no-ops).
- Fix (b589076, parent 7592b66, not pushed): one stored bound instance per timer family via accessor helpers - picker.ahk _SearchTimer()/_IdleTimer()/_FocusLostTimer(), store.ahk _DebouncedSaveTimer(); every arm/cancel site goes through them. Intended side effect: MarkDirty re-arming now resets the wait = true debounce.
- refreshCount seam: Picker.refreshCount++ at the top of _Refresh (counts guard-returns too); t_picker_ui asserts the counter is unchanged after each dismissal + 250 ms (ROADMAP 24 quiescence); the (f) block arms the query before Hide.
- Gates after fix: t_picker_ui 172/172; suite ALL_PASS 22/22; probe 12/12. One-off: the FIRST post-edit suite run reported SUITE_VERDICT=FAILURES=1 with the failing test name lost to output truncation; two subsequent full runs were ALL_PASS; no test depends on the changed debounce timing (t_store uses debounceMs=60000 with immediate Flush/Close). Cause NOT named - no evidence.
- Still open: M-SV1 live verification (needs owner authorization) and the freeze trigger naming (needs owner repro detail) - both questions put to the owner via the question tool.

## M-SV1 live sweep (owner-authorized; constraints verbatim in docs/INTERVIEW.md A1)
- Harness: tools/live_sweep.ahk (gitignored) - disposable host window as focus anchor, synthetic disposable DB only, every keystroke gated on a picker-foreground check, no mouse movement, no clipboard access; logs carry synthetic markers and window-class forensics only; DB deleted on exit. Verdict: LIVE_SWEEP PASS 31/31, exit=0. The sweep did not pause or reproduce the freeze; the cause stays open, exactly as the owner instructed.
- LIVE-VERIFIED (clean run): window shows and takes foreground on Open; real keystrokes reach the search box (query stored, rows filter); X appears with a query, clears it, hides again; placeholder hint hidden while the box is focused, becomes visible and renders non-zero once focus leaves the box with an empty query (S11b/S11c); owner repro shape (Images tab -> image-row select + preview -> Web -> Links -> All) completed with the picker holding foreground (fgClass forensics) and the refresh flag clear afterwards; programmatic pick hides, restores focus to the previous window, resets the query; re-show works; REAL Escape key dismisses, restores focus, clears the query, hint visible; zero #32770 error dialogs from the sweep process (S29).
- SPEC correction (live evidence): A11.6-1 assumption 2 is refuted - Open itself never calls search.Focus(), yet on live show the Edit holds focus (INFO line: GetFocus == search.Hwnd). Placeholder hidden at open is therefore correct per the decided state model (visible iff empty AND unfocused), not a defect.
- One earlier run failed S13/S17 (window was hidden by the focus-lost watcher mid-cycle). No forensics existed then; the run overlapped the owner clipboard.ahk restarting (PID 8540 -> 21548) and the clean re-run showed no churn and passed both with foreground held throughout. Consistent with an external focus steal triggering the designed click-outside dismissal; no product defect is named from one correlated occurrence.
- Harness anomaly (cause NOT named): on both sweep launches the new process stalled ~4-5 min at startup (before any picker code; ~0 CPU, no windows of its own), then ran every phase normally and exited 0 (final run 284.9 s total). Windowless probes from the same launcher finish in seconds. Harness/environment effect only; recorded for the pattern, no conclusion drawn.

## Tab-render slice (labels/counts corrupt+overlap after reload) - in progress
- Owner report B1: after reload, tab labels+counts render corrupted/overlap (screenshot not received in conversation). Rule: investigate evidence-first; headless cannot close it; visible check needed.
- Mechanism facts (code): tab strip is a row of static Text controls, build-time w128 h30, step 130px, fixed even split on resize; titles rewritten per refresh as 'Name (n)'.
- Headless evidence: ellipsis-width guard fires cleanly (test reached section 11; the guard itself threw no error).
- UNKNOWN (deliberate): real pixel widths of tab titles at the app font. A hidden-GUI measurement probe stalled (exit-by-timeout, zero output, empty stderr); cause NOT claimed (harness/environment; class of the earlier sweep startup stalls). Numbers arrive via the authorized visible check or owner.
- Interim product state: conservative width guard in _SetTabTitles (truncate at ~112px measure threshold to 12 chars + ellipsis). Final render strategy (ellipsis vs font shrink) pending real numbers.
- Test file t_picker_ui.ahk left in repair state by a CODER lane (stray closing brace; lost 'for' keyword in cleanup loop) - repair CODER dispatched; gate run by orchestrator after repair.

### Tab-render slice - suite green checkpoint
- Full suite: SUITE_VERDICT=ALL_PASS (22/22), t_picker_ui 172/172, after repair lanes (stray-brace/db-lock cleanup + restored section-11 checks).
- OPEN DEFECT (found during verification): the new headless tab-label section's CheckTrue calls did NOT execute (results contain no 'label N single-line / well-formed / clean' lines; PASS_COUNT=172 equals pre-section baseline). Suspected zero loop bounds: Picker.Close() clears Picker.tabLabels (picker.ahk:204) and section 11 runs AFTER Close - the restored section may iterate an empty array, or the checks silently short out. Root cause NOT claimed yet; repair lane dispatched with zero-bounds fix (_Build + _SetTabTitles re-prime if bounds are zero).
- Headless cannot close this slice either way; visible check (owner-approved, full-scope) harness ready at tools\tab_shot.ahk (gitignored dir tools\shots): states normal/large/narrow, BMP captures + MEAS lines with box vs text pixel widths, no mouse, no real history.

### Tab-render slice - real pixel measurements + two PROVEN defects
- Working measurement recipe (proven, exit 0): hf := DllCall("user32\SendMessageW", hwnd, 0x31 WM_GETFONT); hdc := DllCall("user32\GetDC", hwnd) (GetDC/ReleaseDC live in user32, NOT gdi32); SelectObject(hdc, hf); szb := Buffer(8,0); GetTextExtentPoint32W(..., "Ptr", szb); NumGet(szb, 0, "Int"). Text height 20 px at the app font (s13 Segoe UI).
- Widths at the app font: All (9)=45, Text (45)=67, Images (123)=98, Tables (1234)=103, Tables (12345)=112, Tables (123456)=121 px. Build-time label box 128 px (picker.ahk:325 w128 h30; x-step 130 at :328). Resize math lblW := Floor((cw-20)/7) clamped >= 60 with step lblW+2 (:1166-1172): 7 labels need 7*lblW+12 <= cw-20, which FAILS below client width 902 px (window ~922) because the 60 px clamp keeps the row wider than the client - a real overlap mechanism inside the app's own 760x440 minimum.
- Resize math re-checked (self-correction): right edge = 22 + 7*lblW with lblW = Floor((cw-20)/7) exceeds the client by at most 2 px, and the 60 px clamp only engages below cw 440 (unreachable; window minimum is 760). So the LAYOUT MATH does not overlap - the earlier "overlaps below cw 902" line in this log was wrong and is retracted.
- What DOES bite at narrow width: the box shrinks to ~103 px while real titles need 103-121 px (measured above), and the label style has no ellipsis / no word-wrap-off flag (picker.ahk:325 style is Center +0x200 only), so an over-wide title wraps and the 20 px second line lands on the row below - the clip/overlap shape reported.
- DEFECT 1 stands (proven): the width guard in _SetTabTitles passes "Ptr", szNeeded where szNeeded is the integer 0, so the measurement always fails and the guard has NEVER truncated. It must use a Buffer.
- DPI hypothesis tested and rejected: system DPI 96 (100 %) on a 2560x1440 screen, so no DPI double-scaling of the layout.
- Label style is Center +0x200 only (:325) - no ellipsis / no word-wrap-off style, so an over-wide title wraps and the 20 px second line paints over the row below (the clip/overlap shape reported).
- Fixed along the way: t_picker_ui section 11 ran after Picker.Close() (labels emptied at picker.ahk:204) so its checks never executed; it now rebuilds the GUI first - suite 207 assertions (was 172), full suite ALL_PASS.
- Earlier unnamed stalls SOLVED: an AHK script with a syntax error or an undeclared function call pops an error dialog that /ErrorStdOut cannot redirect, which looks like a silent stall. Both earlier probe stalls were probe bugs, not the environment.
- Next: owner-authorized visible check (3 clicks on our own corner window, approved) capturing actual pixels at default / large-count / narrow / repeat-refresh states.

### Tab-render slice - capture method notes (evidence tooling)
- I cannot view images (this orchestrator model has no image input), so "visually fixed" can never be MY judgment: proof must be pixel NUMBERS (glyph-row extents per label box, text bleeding past box edges) plus a PNG the owner can look at.
- Capture method chosen: show the real picker window OFF-SCREEN with NoActivate (x=-5000) so it has a real client rect and really paints, then ask the controls to paint into a memory DC via WM_PRINTCLIENT (0x0318; PRF_CLIENT 4 | PRF_ERASEBKGND 8, or 0x1C with PRF_CHILDREN on the parent). No window appears, no focus is stolen, pixels are the real rendering.
- Live measurement so far (real control font, WM_GETFONT): labels at 128x30 hold All (3)=45px, Text (2)=58, Links (1)=66, Code (0)=65, Tables (0)=76, Web (0)=60, Images (0)=80 - all fit with room to spare at build size. The wide cases only appear at narrow widths or 5-6 digit counts, so the visible states must include both.

### Tab-render slice - capture method PROVEN (no Show, no mouse, off-screen paint)
- PROVEN by throwaway probes: this AHK build HANGS on Gui.Show() when the script is launched from an agent (two variants stalled with zero output, no dialog). Never call Show from harness scripts.
- WORKING recipe: build the Gui, then size it hidden with user32\SetWindowPos(hwnd, 0, x, y, w, h, 0x0014) - a never-shown window then reports its real client size, and its static Text controls DO paint when sent WM_PRINTCLIENT (0x0318) with flags PRF_CLIENT|PRF_ERASEBKGND (0x0C): probe dumped 438 bright glyph pixels for 'Tables (1234)' in a 128x30 box. WM_PRINT (0x0317) with PRF_CHILDREN and PrintWindow(flag 2) both painted NOTHING (distinct colours = 1) - so per-CONTROL 0x0318 is the only proven capture path; a whole-row capture must paint each label separately into one band DC.
- API correction (retracts my earlier lesson line): Gui.Control.GetPos and Gui.GetClientPos REQUIRE &var out-params (bare names throw 'requires a VarRef'). The &-stripping rule applies ONLY to DllCall args (&var there throws 'VarRef has no property Ptr').
- Probe for the shipped width guard (m_guard.ahk): the guard's GetTextExtentPoint32W call with 'Ptr', szNeeded (an integer 0) RETURNS 0 and writes nothing -> the guard never truncates, confirmed at runtime, not just by reading. The Buffer form measures correctly (w=96 at StrLen 14).

### Tab-render slice - RENDER FIXED, proven by real pixels (numbers, not opinion)
- Product fix (modules/picker.ahk, uncommitted at time of writing): removed the dead width guard and the even-split layout; added _LayoutTabs() which measures each label with its OWN control font (WM_GETFONT + GetTextExtentPoint32W) and sizes/moves each box to that title's width (+14px pad, floor 48px), proportional-shrink fallback if the row cannot fit, and one safety style flag SS_ENDELLIPSIS (+0x4000). Called from _SetTabTitles (count changes) and _OnSize (resize). Tab names and counts are byte-identical to before - only box geometry changed.
- Capture method (no window shown, no mouse): hidden Gui sized via SetWindowPos, each label painted off-screen with WM_PRINTCLIENT. Analyzer tools\analyze_shots.ps1 turns pixels into numbers.
- BEFORE fix (captured): narrow state label i=5 'Tables (1234)' measured glyphX=0-102 inside a 103px box -> text CLIPPED flush to both box edges; 2 of 7 states reported fits=NO.
- AFTER fix (captured): same label glyphX=6-109 inside a 117px box -> centred with real margins. fits=NO count across all 48 measured labels = 0. Labels with a wrapped second line = 0. Repaint-stability diff (6 refreshes between two identical captures): 0 differing pixels. ANALYSIS_VERDICT: CLEAN.
- Gates: t_picker_ui PASS_COUNT=212 (was 207; +5 new M-TAB-FIT geometry assertions). Full suite tests\run_tests.ps1 = SUITE_VERDICT=ALL_PASS (22/22).
- Test-lane defects I repaired myself (proven copy-drop pattern, NOT product bugs): coder wrote doubled backslashes in DllCall module names ("user32\\\\SetWindowPos" -> LoadLibrary "Failed to load DLL"), called _OnSize() with no args (it is the 4-arg Size handler), used SubStr(v,0) which is empty in AHK v2 (needs -1). All three were in the test file only; each proved by a throwaway probe or the gate output before I changed it.
- Pre-existing, NOT my regression: tests/t_picker.ahk and tests/t_flow.ahk reference Picker.tabCtl, a property that does not exist in picker.ahk at HEAD either (Tab3 was replaced by Text labels earlier). Those two files are NOT in the run_tests.ps1 suite list, so the suite is green; flagged for a future cleanup slice, not touched here.

### Tab-render slice - reviewer round 1 -> shrink fix, and a test-harness self-correction
- Reviewer round 1 verdict FAIL with one real defect: the shrink branch clamped its scale factor UP to 0.35, so under extreme crowding the scaled row could exceed the room and the last label would sit past the client edge (an overlap). Fixed: shrink is now per-label Floor(need*k) with a minimum of 1, plus an even-split last resort; the up-clamp is gone. By construction sum(Floor(need_i*room/total)) <= room, so the row cannot overflow.
- Measured answer to the reviewer's 'reachable truncation' worry: at the app's window minimum (client 746, room 714 px) with 6-digit counts the natural widths total 737 px -> k about 0.969, and every shrunk box still beats its own measured title (Tables box 130 vs 104 px of glyphs). So no ellipsis is visible at any realistic count; a new assertion locks exactly that case.
- SELF-CORRECTION (probe, not assumption): I earlier described the 300/240 px tests as 'far below the app minimum'. A throwaway probe showed SetWindowPos reports success but the window clamps: asking 740/300/240 yields client 746x426 every time (AHK enforces +MinSize760x440). The shrink branch therefore is reached only by big counts at the minimum, never by a sub-minimum window. The checks still verify real invariants (inside client, non-degenerate, no overlap, titles byte-identical), so they were kept and their comments corrected; the false 'sub-minimum path exercised' claim is retracted.
- Probe gotcha logged: 'foreach x in [...]' is AHK v1 syntax and makes a v2 script die instantly with no output - use 'for x in [...]'.
- Gates after the shrink fix: t_picker_ui PASS_COUNT=217 (M-TAB-FIT now 10 assertions, all PASS); full suite SUITE_VERDICT=ALL_PASS; pixel re-run ANALYSIS_VERDICT=CLEAN with 0 differing pixels on the repaint pair.

### Tab-render slice CLOSED (commit d7e1294, product file only; not pushed)
- Reviewer round 2: VERDICT PASS (F1 overflow defect resolved; the two residuals - ellipsis at absurd digit counts, and the cw<100 early-return guard - accepted as unreachable). Its one remaining point (test comments claiming a sub-minimum path) was already self-corrected by me via the clamp probe before its reply, and the fix is now an ASSERTION, not a comment: 'M-TAB-FIT narrow request clamps to window minimum' proves client >= 700 after asking for 240 px.
- Final gates, all taken after the last edit: tools\run_one_test.ps1 t_picker_ui.ahk -> PASS_COUNT=218 FAIL_COUNT=0; tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS (22/22); pixel capture -> ANALYSIS_VERDICT CLEAN, 0 wrapped lines, 0 edge-clamped labels, 0 differing pixels between two captures 6 refreshes apart.
- Reviewer round 2 note for later: it could not run anything (read-only) and said so; every number it accepted came from my probes and tools\analyze_shots_report.txt. Nothing in this slice was certified by an unexecuted static check alone.
- Docs index (docs\README.md, 17 lines) now lists SPEC.md and INTERVIEW.md, which were missing from it.

### 2026-12-20 evening - placement regression, caret root cause, layout-aware typing
- REGRESSION the owner caught by eye: the new follow-the-pointer placement computed
  y = work-area-top + (work-height - window-height) / 3, i.e. one-third down, while
  the picker used to sit dead centre. Owner: 'why is it no longer centered? I liked
  it when it was centered.' Corrected to / 2 on both axes (true centre of the
  monitor holding the pointer). Proof the old behaviour was true centre: an earlier
  probe of the untouched window landed at 743,380 on a 2560x1440 work area with a
  1074x634 window = (2560-1074)/2, (1440-47-634)/2.
- Also corrected during review: the work-area clamp compared with '<=' instead of
  '>', which pulled an already-correct centred position to the right/bottom edge.
- Typing bug reproduced in six lines: setting an Edit's Value resets its selection
  to 0, so feeding 'a' by assignment then typing 'b' yields 'ba'. Placing the caret
  with EM_SETSEL (0x00B1) after the append yields 'ab'. Note EM_GETSEL is 0x00B0;
  the first probe read 0x00C0, which is not that message and always answered 0 - the
  reason two earlier caret assertions were meaningless.
- Keyboard layout here is Turkish 0x041F. ToUnicodeEx with the live keyboard state
  returns the right characters (0x49 -> dotless i, 0xDB -> g-breve, 0xDC -> c-cedilla,
  0xDD -> u-umlaut, 0xBA -> s-cedilla, 0xBF -> o-umlaut, 0xDE+shift -> dotted I), so
  the type-anywhere path is moving from a fixed A-Z/OEM table to a layout-aware
  translation plus one shared feeder that owns the caret.
- Owner approved the visual method: the owner opens the picker with their own
  hotkey; the harness only reads on-screen pixels and control rectangles. No clicks,
  no keys, no pointer movement, no closing of the owner's window.

## 2026-12-21 - arrow keys stepped two items per press

Reported: "Moving down the item list using arrow keys, it skips one item at every key press."

Cause, measured (not guessed). The picker watches WM_KEYDOWN with OnMessage AND moves the
selection itself. It never told Windows the key had been handled, so the same key press also
reached the focused list, which moved the selection a second time. A probe with a plain list
showed both halves: handler moves + message not swallowed = 5 -> 7; same handler with the
message swallowed = 5 -> 6. Up behaved the same way (5 -> 3 vs 5 -> 4).

Fix (modules/picker.ahk, end of _OnKeyDown): every key the window acts on is now swallowed.
Enter, Tab, Up and Down are swallowed in both modes. PageUp, PageDown, Home, End and Delete
are swallowed only while the caret is outside the search box, because there they edit text.

Regression test (tests/t_picker_ui.ahk section 15): a real WM_KEYDOWN is posted to the real
list of the shown picker window and the selection is read back - one Down press 2 -> 3, a
second 3 -> 4, one Up press 4 -> 3, and Down steps exactly one item with the caret in the
search box too. The first version of that test failed for the wrong reason: the fixtures left
only three rows, so stepping down from the last row wrapped to row 1 (correct product
behaviour). Six extra synthetic rows removed the artefact.

Same round, tab strip repaint: a label moved with Move() repaints nothing, so glyphs of the
previous, wider title stayed painted at the old x while the parent band repainted at the new
one - the owner sees a clipped first label and overlapping characters on its neighbour. Every
moved label and, on a tab change, the whole strip band are now force-redrawn with
RedrawWindow (RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW). Section 16 guards
that both repaint calls exist and that the strip geometry survives a repaint.

Gate: tools\run_one_test.ps1 t_picker_ui.ahk -> PASS PASS_COUNT=250 FAIL_COUNT=0.
Full suite tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS (22 files).

Still NOT proven: what the strip looks like on a real screen. That needs the owner to open the
the picker; tools\tab_live.ahk attach then reads pixels and control rectangles without
clicking, typing or moving the pointer. tools\open_proof.ahk no longer moves the mouse; it now
recomputes the placement maths for a hypothetical pointer on the second monitor.

## 2026-12-21 - INCIDENT: my edits froze the live app (reverted, then re-landed carefully)

Symptoms from the owner, in order: image preview broken, picker frozen after switching to the
Images tab, and items no longer clickable.

What actually happened. The app watches its own script files and reloads them (the process
command line shows /restart, and its PID changed 17204 -> 20476 at 08:32:57, within a minute of
my last write). My in-progress work was therefore loaded live. The working copy at that moment
had a broken tab-repaint patch and a broken preview-repaint patch sitting in it, so the owner
met a half-patched product: the freeze and the dead clicks were the reload, not three separate
product bugs. Lesson recorded: never leave the product file in a partially patched state, and
never assume edits are inert - this app adopts them immediately.

Recovery.
1. Working copy preserved first (backups\picker.ahk.wip-2026-12-21, 63182 bytes).
2. modules/picker.ahk reverted to the last good commit d7e1294, which already contains the
   arrow-key fix and the label width measurement.
3. Only the two changes the owner had already accepted by eye were re-applied by hand on top of
   that base: opening centred on the monitor holding the pointer, and the caret position after
   an inserted character (EM_SETSEL 0x00B1). Both were verified byte-for-byte first - the WIP
   copy only LOOKED damaged (missing comparison operators) because the display drops characters;
   the bytes were correct.
4. Everything not yet accepted by the owner was dropped: the forced-repaint calls on the tab
   strip and preview pane, and the refresh busy-flag self-heal.

Proof. Module loads standalone (sentinel printed, exit 0). tests\t_picker_ui.ahk ->
PASS PASS_COUNT=172 FAIL_COUNT=0. Full suite tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS
(15 files, self-consistent pair: the test file is at the same commit as the product file, so
the 246-check figure from the abandoned working copy no longer applies).

Deliberate method change after this: no further product edits until the owner confirms the app
is healthy, and each future edit is followed by a standalone load check plus the gate before the
file is left alone, so a reload can only ever pick up a whole, proven state.

Not yet proven, still open: whether the image-preview path has a real defect of its own, and
whether the Images tab is slow for a genuine reason. Both need to be re-tested against the
healthy base, and the preview picture can only be certified by the owner looking at it.

## 2026-12-21 - first launch after the hotkey shows a mangled tab strip

Reported: "on the first launch after pressing win+V the tabs look mangled. Pressing the shortcut
again fixes it."

Reading of the cause. Only on a cold start does the window change size after the strip has been
measured: Open() lays the strip out straight after Show(), but the first-shown window can settle
at its final size afterwards, and a size notification arriving then never re-measures the labels.
On the next press the window is already at that size, so no late notification arrives and the
strip is correct - which is exactly the difference the owner described.

Fix (modules/picker.ahk): Open() now arms a one-shot timer, 40 ms, that runs the same layout and
restyle pass once the window has settled, then disarms itself (SetTimer with Period 0 removes the
timer). Re-measuring is idempotent, so a warm open where the widths are already right is not
changed by the extra pass.

Proof so far: module loads standalone (sentinel printed, exit 0);
tools\run_one_test.ps1 t_picker_ui.ahk -> PASS PASS_COUNT=172 FAIL_COUNT=0;
tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS. Diff is +79/-1 in one file.

What is NOT proven: the cold-start appearance itself. The headless suite never shows a window
(by design, so it cannot steal focus), so it cannot reproduce a first-launch paint. Needs the
owner to start the app and press the hotkey twice from a cold start.

Side-effect recorded: while probing, the app was reloaded by the rollback and then exited, so
the hotkey stopped responding until it was started again. The reload-on-save behaviour means an
edit is a live deploy; probes were kept read-only and no owner process was killed on purpose.

## 2026-12-21 - my tab fix crashed the app and killed the script (reverted)

Reported: "it crashes and kills its own script."

The app told me the cause itself. logs\startup_error.txt read: "Function recursion limit exceeded.
@ 689 G:\PortableAI\Apps\Clipboard\modules\picker.ahk" at 09:44:12.

My bug, exactly. The one-shot tab relayout timer I added tried to disarm itself with
SetTimer(Picker._RelayoutTabsOnce(), 0). In AutoHotkey v2 each reference to a static method builds NEW function object, and SetTimer matches timers by object identity, so the cancel call named a
different object from the armed timer and cancelled nothing. The timer therefore kept firing,
each firing calling back into the same code, until the recursion limit was hit. The app error
handler logs and calls ExitApp, so the process ended and the hotkey died with it.

Two lessons, both recorded: cancel a timer by holding ONE saved function object (the repository
already does this in _SearchTimer/_FocusLostTimer for exactly this reason); and an app whose error
policy is log-and-exit turns any picker bug into a dead hotkey, so picker work needs proof that it
cannot loop before it is ever left in the file.

Recovery state. The relayout experiment is gone from modules/picker.ahk; the file is back to the
state the owner approved by eye: arrow-key fix (already committed in d7e1294), tab label widths,
first-open strip layout pass, centring on the monitor holding the pointer, and the search caret
fix. clipboard.ahk was also damaged while I was trying to add a resilience handler (string
escapes were mangled by my own tooling, twice) and was restored from git rather than patched
further; it is clean at HEAD, 413 lines, zero unbalanced string literals.

Proof of the recovered state: tests\t_picker_ui.ahk -> PASS PASS_COUNT=172 FAIL_COUNT=0
(this test loads picker.ahk and builds the real GUI, so it proves the file parses and the controls
are created); tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS.

Still open, not attempted again: the first-launch tab mangling. The safe shape of a fix is a
single saved timer object that can actually be cancelled, or reacting to the window size event
instead of a timer. Needs the owner to confirm the app is healthy first, and the proof has to be
an actual cold start, which the headless suite cannot produce.

## 2026-12-21 - slice M-PV-MONO landed
- modules/picker.ahk: preview Edit now ReadOnly -Wrap +HScroll vscroll, font s10 cD8D8D8 Consolas (was +Wrap / Segoe UI s15). Stored/pasted text path untouched.
- Gates (orchestrator-run, after last edit): tools\run_one_test.ps1 t_picker_ui -> PASS 193; tools\run_one_test.ps1 t_picker_vague -> PASS 25; tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS.
- Probe: non-wrapping Edit reports EM_GETLINECOUNT=2 for a 2000-char line (wrapping: 42 wide / 134 narrow); test bound nWide <= 2 chosen from that measurement.
- Reviewer-Combo round 1: INCOMPLETE. Finding 1 (unrelated modified test/docs files) = pre-existing uncommitted work from earlier slices, excluded from product commit. Finding 2 ("non-wrapping reports 1 line") refuted by measurement (2). Finding 3 (font face asserted by source string only, not live) accepted as low follow-up; live glyph-advance checks still prove column alignment.
- Commit: modules/picker.ahk only (product file). docs/* and tests/* remain uncommitted per standing rule.

## 2026-12-22 - slice planning: rich paste + percentage window + settings (not yet implemented)
- Owner answers recorded: paste "Formatted + plain" (CF_HTML <pre> + untouched CF_UNICODETEXT, no backticks); window by percentage of cursor-monitor work area, manual resize removed; all four scrollbars hidden; prose wraps again, only code/table no-wrap; gear opens a full settings window that outside clicks cannot dismiss.
- SPEC §12 and ROADMAP §25 written (M-RT1 richpaste/recall, M-RT2 picker layout, M-RT3 settings+settingsui, M-RT4 clipboard.ahk wiring; three parallel lanes, one file owner per task).
- Probes (no Gui.Show, no clipboard, temp dir only): owner diagram file S:\Downloads(Win10)\gemini-code-1797842011597.txt max line = 77 UTF-16 chars (37 lines) — char-counted, not byte-counted; Consolas 77-char widths by GetTextExtentPoint32W: s9=539, s10/11=693, s12=847 px; s13 raw probe showed U+2500 one px wider than 'A', so the mono auto-fit rule requires advance equality (space=U+2500=U+2502) at the chosen size instead of assuming a size. Pane maths at 85%x80% of 1920x1040 with a 55/45 list/preview split: preview inner ~707 px, so s11 (693 px) fits the 77-char line with zero horizontal overflow.
- Known consequence stated, not smoothed: lines longer than ~102 chars still overflow at the s9 floor; with all bars hidden they clip at the pane edge (owner chose no bars).
- Open risks: CF_HTML <pre> sufficiency for Google Docs / AI chatboxes is owner-verified after release (tests use fake writers, never the real clipboard); picker.settingsOpen flag stuck-true would disable click-outside dismissal, so every hide path clears it.
- Still open, not attempted again: first-launch tab mangling; picker freeze investigation (SPEC §11.8) until owner confirms app health.
## 2026-12-22 - review batch B fixes (picker guards, settings lifecycle, pane maths)
- Reviewer-Combo batch B findings triaged against current bytes; REAL: global OnMessage handlers acted while settings window open or message aimed elsewhere; LockNow/Hide cleared the flag but never released owned settings window (gear dead after reopen); gear set flag even with no opener; pane split double-counted margins (preview 706 vs 715, inner 698 vs 707); wheel over visible picture preview paged list; _MonoFit measured only longest-by-StrLen line. Fixed in modules/picker.ahk (AttachSettingsCloser/_CloseSettingsWindow/_BelongsToPicker, early returns, cw-30 split, wheel swallow, per-line max width) and modules/settingsui.ahk CloseOpen(); clipboard.ahk wires Picker.AttachSettingsCloser(ClosePickerSettings).
- Gates (orchestrator-run): /Validate clipboard.ahk exit 0, settingsui.ahk exit 0 (picker.ahk standalone exits 2 = known database.ahk sqlite3.dll include, not a syntax error); tools\run_one_test.ps1 t_picker_ui PASS 182 (+6), t_settings_ui PASS 78 (+4), t_picker_bars PASS 29, t_picker_size PASS 36, t_picker_vague PASS 25, t_recall PASS 63, t_richpaste PASS 60; tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS (15/15).
- DIAG after split fix: monoW=721 x=901 cw=1632 ch=832; mono size=12 line77W=693 paneInnerW=713 - matches SPEC §12.4 updated numbers (list 881, preview 721, inner ~713).
- SPEC §12.1 rule 2 and ROADMAP M-RT1 Done-when corrected: CF_HTML markers sit OUTSIDE [StartFragment, EndFragment] (standard Microsoft/Chromium convention), matching implemented richpaste.ahk and t_richpaste; SPEC §12.5 item 3 now states every exit path releases the owned settings window and the global handlers ignore non-picker targets.
- Commit: 8e45765 (clipboard.ahk, modules/picker.ahk, modules/recall.ahk, modules/settings.ahk, modules/richpaste.ahk, modules/settingsui.ahk). Tests, tools and docs stay uncommitted per standing rule. No push.

## 2026-12-22 11:10 - W2 probe result: LVM_SCROLL vs stripped scrollbar styles
- Probe (temp AHK, ListView 100 rows): style stripped to 0x50010009 (WS_HSCROLL/WS_VSCROLL clear). LVM_SCROLL dy=3*rh -> top index 0->3 and style became 0x50310009 (BOTH bits re-added). LVM_SCROLL dy=-3*rh -> top index 0, bits still re-added. lv.Modify(61,"Select Vis") -> top 46, bits present. strip + Modify(62,"Select Vis") -> top 47, bits present again. So LVM_SCROLL works with bits stripped, but every scroll/ensure-visible re-adds both style bits (matches owner report: bars pop up, then wheel works).
- Implication for W2: _EnsureBarsStripped() must run after EVERY programmatic scroll, selection change and page load, not just at open/refresh/resize.
## 2026-12-22 - slice 13 implemented, reviewed (2 rounds), committed 746f2d0
- W1 settingsui: plain-English Label/Info per SPEC 13.4 (en dash via Chr(0x2013)), Light-on-dark _CtlOpts for every row incl. checkboxes, s11 base font for labels/edits/status/buttons, fixed 560x780 with 18 rows, Save/Close gap 20 px, hover via OnMessage(0x0200) bound callback registered in Build/Open and unregistered on every close path, clear-on-leave seam _ClearHoverTip, real rects via GetPos, problem lines "Plain Label (key): must be ...".
- Reviewer round 1: tooltip stuck when pointer moved to picker (fixed), problem text form (fixed), dead tables removed, stale comments fixed, Build re-register leak fixed. Status cFF9A9A and _hint markers kept (pre-existing / test absence markers) - reviewer accepted round 2 (PASS).
- Gates (orchestrator-run): t_settings_ui PASS 169, t_settings PASS 67, t_picker_wheel PASS 21, t_picker_bars PASS 29, t_picker_ui PASS 183, t_picker_size PASS 36, t_richpaste PASS 60, t_first_run PASS 23, tests\run_tests.ps1 exit 0 SUITE_VERDICT=ALL_PASS.
- Pre-existing breakage NOT in the suite list, untouched: t_flow, t_picker (tabCtl removed in earlier slice), t_measure_similar TIMEOUT, fresh_driver NO_RESULT.
- Commit: 746f2d0 (clipboard.ahk, modules/picker.ahk, modules/settings.ahk, modules/settingsui.ahk). Tests, tools and docs stay uncommitted. No push.
## 2026-12-22 - probes for slice 14 (dark bars, mangled rows)
- Temp AHK probe (hidden Gui, never shown; probe_darkbar.ahk / probe_scroll2.ahk): ListView with 100 rows and a 52x52 ImageList. Never-shown window reports item rect height 24 (text metric) because the ImageList cell height is only applied on layout; GetWindowTheme returns 0 for a never-shown window so SetWindowTheme("DarkMode_Explorer") cannot be proven headless (no exception thrown).
- Style bits of the ListView are 0x5031400d already at build (both WS_HSCROLL 0x00100000 and WS_VSCROLL 0x00200000 set) when content overflows; they survive scrolling.
- LVM_SCROLL (0x1014) in report view quantizes to whole rows: dy=1.5*rh moves top index by 2 and the top item's rect top is 0 (no partial row); dy=-1.5*rh returns to 0. Native WM_VSCROLL SB_LINEDOWN x3 also lands top=3 with rect top 0.
- Conclusion: the half-glyph rows the owner screenshotted are not from pixel-granular LVM_SCROLL; the prime suspect is the slice-13 style-strip/restore churn (_StripScrollbars + SetWindowPos(SWP_FRAMECHANGED) after every wheel notch and selection), which shrinks/regrows the client area without a full invalidate and leaves stale pixels. Owner direction (keep bars, make them dark, no flicker) removes that churn entirely.
## 2026-12-22 - slice 14 probes: wheel variant B, column-fit bar threshold, transfer SQL
- probe_variant.ahk (hidden picker layout, 100 rows): _ListRowHeight()=24 (52 px ImageList cell not applied to a never-shown list); LVM_GETITEMSPACING (0x1011) returns 0x0 for wParam 0 and 1 in report view, so SPEC 14.1.4's pitch read is impossible. Variant B (the control's own WM_VSCROLL 0x0115: wParam 1 = SB_LINEDOWN, 0 = SB_LINEUP, 3 per notch) moves LVM_GETTOPINDEX (0x1027) exactly +3 / -3 per notch; LVM_SCROLL stays pixel-granular (probe: +1.5*rh -> top=2, topRectTop=-72 = partial row). Variant B ships.
- probe_hbar.ahk (hidden picker 1632x832, 40 rows, strip code still in place, V bit forced): with V=1 client width = ctrlW - 4 (border) - 17 (SM_CXVSCROLL) = 860 at ctrl 881; the H bit appears as soon as column widths are recomputed (ModifyCol) with sum > client width (sum 862/863/864 all H=1; sum 860 H=0). So the 12.3.5 budget must reserve border + SM_CXVSCROLL (GetClientRect minus SM_CXVSCROLL). With V present, 3x WM_VSCROLL SB_LINEDOWN from top 0 -> top 3, item rect top 0, style 0x5021400D (H=0 V=1).
- probe_hiddenbars/2 (plain ListView): hidden list with 40 rows reports V=1 itself; H appears when col sum > client width.
- probe_transfer.ahk: VACUUM INTO on the live handle writes a self-contained DB (36864 B) and THROWS rc=1 if the target exists; writing to a .part file then MoveFileExW(part, target, 1) replaces an existing target OK; ATTACH ... AS xfer_src works; PRAGMA xfer_src.table_info(items) via cached Query works and re-attach after DETACH works; items has 18 columns (id, fingerprint, text_content, prefix, format, size, timestamp, path, kind, source_app, source_title, first_copied, copy_count, pinned, html_blob, image_path, image_w, image_h) -> import copies 17 explicit columns (all except id); INSERT OR IGNORE ... SELECT + sqlite3_changes gave imported=4 skipped=1, second import changed=0; FTS items_fts auto-populated by triggers; bad file ATTACH throws rc=26 (string throw); empty (0-row) export attaches fine; InitMemory DB VACUUM INTO works.
- AHK v2 catch fact (probe t_catch_*): bare catch / catch as e only catches Error instances; SQLiteTest.Exec/Query throw plain strings, so wrappers must use `catch Any as e` and `IsObject(e) ? e.Message : String(e)`.
## 2026-12-22 - slice 14 shipped (pick/bar/font/delete/transfer)
- Coder lanes: Lane A (picker.ahk) finished by Expert lane after a partial first pass; Lane B (transfer.ahk + t_transfer.ahk) with orchestrator repairs; Lane C (settingsui.ahk) with string repairs; Lane D (clipboard.ahk wiring).
- Orchestrator-fixed test-script slips: Check vs CheckTrue misuses in t_picker_wheel/t_picker_bars/t_picker_delete, InStr 3-arg misuse, record-field vs id mixups in t_picker_delete, ui column-budget expectation computed from lv width.
- Product follow-ups from Reviewer round 1: delete status gated on res.deleted; Export live-file guard uses GetFullPathNameW normalised paths; ConfigurePreviewFont applies live (font growth assertions pass); narrow-window column clamp shrinks column 2 so no horizontal bar at clamped sizes.
- Gates: run_one_test t_picker_wheel 26 / t_picker_bars 38 / t_picker_delete 32 / t_picker_ui 190 / t_settings_ui 212 / t_transfer 62; suite ALL_PASS.
- Commit: 9f7e4dd (product files only: clipboard.ahk, modules/picker.ahk, modules/settingsui.ahk, modules/transfer.ahk); docs/tests stay uncommitted.

## 2026-12-22 - slice 15 dead settings wired (review fixes + gates)
- Reviewer batch 1/2/3 findings fixed: settingsui _Validate now checks Settings.ranges; settings.ahk ranges aligned to spec clamps (first_rows 1..2000, preview_lines 5..500, row_gap 0..40; other ceilings labelled sanity caps); clipboard.ahk search_prefix_kb cache assigned after sync; duplicate picker refresh removed; product.ahk IntakeText falls back to inline row on insert failure and returns early on refreshed duplicates (copy_count once), orphan file deleted; capture.ahk guard only armed on stored copies (inserted/refreshed tokens); database.ahk removed dead sqlite342Plus gate and uncalled CreateSchemaTrigram.
- Tests added: t_settings_ui range checks (row_gap/first_rows/preview_lines/search_prefix_kb/duplicate_guard/big_text_kb), t_wire_search D13-D16 (insert-failure fallback + orphan removal) and D5b (duplicate copy_count 2), t_settings/t_settings_ui first_rows bounds 1/0/2000/2001.
- Gates: run_one_test t_settings 128 / t_settings_ui 248 / t_wire_search 47 / t_wire_capture 27 / t_wire_picker 43 / t_wire_startup 19 / t_store_picker 27 / t_meaning_store 105 / t_meaning_lifecycle 67 / t_transfer 62 / t_richpaste 60 / t_freeze_probe 12 / t_picker_ui 190 / t_picker_images 54 / t_thumbs 108 / t_first_run 23; tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS (15 tests).

## 2026-12-23 - slice 16 log
- Hover panel lives in modules/settingsui.ahk (_ShowHoverBox, _txtWrappedH); row-gap clamp in modules/settings.ahk and modules/picker.ahk; image inclusion in modules/cards.ahk (_Filters, _SimilarPool).
- Lane lesson: the first picker lane stalled on a comment anchor whose text the orchestrator prompt had dropped words from; the follow-up told the lane to read the region and build oldString from the file, which worked. Verify comment text with a space-escaped dump, not by eye.
- One test assertion (t_picker_bars) wrongly assumed CreateCompatibleBitmap was gone; the preview composer still uses it. Narrowed to ImageList_Add/ImageList_Replace.
- Blank SQL from an empty clause list after removing the kind filter surfaced only at test time; _SimilarPool now uses the same (clauses.Length ? ... : "1=1") guard as _Where.

## 2026-12-27 - slice 17 log (whole-word search)
- Root cause: picker default `Picker.similar := true` called trigram cosine `Cards._SimilarRanked`, so "burn" matched "urn" trigrams; metadata branch used `LIKE '%word%'` substring.
- Lanes: A cards.ahk (similar API deleted, `_MetaSepCodes`/`_MetaExprSql`/`_MetaWord`, per-word OR in `_Where`/`_WhereVague`), B picker.ahk (similar removed, checkbox only), C tests (t_picker_similar rewritten, t_picker_vague/t_first_run edited, t_cards/t_search_vague blocks added, nest list line edited). Coders shell-denied; orchestrator ran all gates.
- Fixups: coder dropped `for` keyword on two `for x in [...]` lines (parse error at t_cards:230, t_search_vague:165) -> orchestrator repaired with edit; 5 wrong expectations in t_picker_similar (row C lacked "report", burn* count, urn count) -> fixed by coder lane then re-gated.
- Review: Reviewer-Combo-Standard flagged `_Where` all-text OR all-metadata as spec conflict -> changed to per-word OR; `_WhereVague` score now distinct words. Other notes: non-ASCII separators/`lower()` ASCII-only are per SPEC 17.0 A17-2/A17-4; separator list omits code 32 (space) harmlessly.
- Gates: tests\run_tests.ps1 SUITE_VERDICT=ALL_PASS (t_kinds 66, t_cards 95, t_format 31, t_vault 37, t_settings 132, t_store 53, t_picture 36, t_deliver 28, t_recall 63, t_product 99, t_store_product 57, t_search_vague 25, t_picker_vague 26, t_picker_similar 40); plus t_first_run 23, t_wire_search 47, t_wire_picker 48, t_picker_ui 190, t_picker_delete 32, t_picker_images 53. Not run: t_store_picker/t_flow window suite (owner go), t_picker fails on Picker.tabCtl pre-existing.
- Live app not restarted by orchestrator (PID untouched); restart needed to load new modules.

## 2026-12-23 - housekeeping + portable release
- Housekeeping deletions (only clearly generated fixtures): gate_c_proxy\{integration_test\integration.db, schema_test\real.db, schema_test\real_noindex.db, contract_test\contract.db} 721,035,264 B; stage0_db 39 files >=5 MB 8,853,137,344 B (manifest kept in temp: cleanup_stage0_db_manifest.txt); gate_c_proxy\spike_webview 70,037,153 B; experiments\embedding_spike models 343,485,900 B + pylibs 38,480,376 B + __pycache__ 77,580 B; stage0_t9_images 80,386,364 B; gate_b_mini\model 29,935,197 B + __pycache__ 27,982 B. Repo: ~4,468 files / 9.8 GB -> 3,000 files / 137.6 MB. Left: vault, *.files, backups, logs, gate_e_e2e, small fixtures, root scratch scripts. Regeneration record: docs\HOUSEKEEPING_2026-12-23.md.
- Vault payload check: clipboard_vault.db.files\ is real (modules\store.ahk:61,89,252,262) and holds sealed <sha256>.cbin CVLT records, not plaintext; safe-move set = vault file + .files\ folder (+ settings.ini).
- Portable release built outside the repo: G:\PortableAI\Releases\Clipboard\ClipboardManager\ (31 files, 3,544,707 B) and ClipboardManager-portable-2026-12-23.zip (1,668,477 B, sha256 C9F73ED9...8E75). Bundled unmodified AutoHotkey v2.0.26 + sqlite3.dll + 22 runtime modules + imageput.ahk + licenses/readme. No vault, PIN, settings.ini, logs, armed.flag.
- Extracted-ZIP verification (bundled exe only, installed AHK unused): 31 entry hashes match; 0 forbidden files; unarmed run exit 0, only logs\startup.txt created; --report exit 0; synthetic suite 15/15 PASS (t_kinds 66, t_cards 85, t_format 31, t_vault 37, t_settings 132, t_store 53, t_picture 36, t_deliver 28, t_recall 63, t_product 99, t_store_product 57, t_search_vague 21, t_picker_vague 25, t_search_similar 16, t_picker_similar 16). No windowed/clipboard/focus test run. Disposable extraction dir removed; live app PID 5628 untouched.
- Docs written: docs\PORTABLE_RELEASE.md, docs\HOUSEKEEPING_2026-12-23.md; docs\README.md index refreshed (17 entries).- Source snapshot archive (excludes vault/PIN/dbs/logs/settings/armed.flag): G:\PortableAI\Releases\Clipboard\Clipboard-source-2026-12-23.zip 16,109,862 B (2,544 entries incl .git), sha256 0677D5DF...24F9; 0 forbidden entries.

## 2026-12-27 - slice 18 (partial/prefix word search, one search mode)
- SPEC 18 + ROADMAP Slice 18 written by Planner-Combo-Standard; owner decision logged in INTERVIEW.md (Q-2026-12-27-b) and CHANGES.md.
- Lanes: A cards.ahk (new `_Stem`, `_Where` rewritten returning {sql, params, scoreSql, scoreParams}, Page ORDER BY match_score/pinned/timestamp/id, SearchCountVague/PageVague/_WhereVague deleted, _Filters lost vague param), B picker.ahk (vagueCtl/vague/_OnVagueChanged/checkbox deleted, gear button x600, _OnSize without vagueW), C1 t_cards.ahk (burn 3->4, heretic/heret block), C2 picker test files + run_tests.ps1. t_search_vague.ahk + t_picker_vague.ahk deleted (git rm). Coders shell-denied; orchestrator ran all gates.
- Fixups by orchestrator: (1) AHK v2 quote escape - `""""` and `` "`" `` both fail to parse; fixed to `Chr(34)` in cards.ahk _Where (4 lines); (2) t_picker_similar.ahk:136 CheckTrue with 3 args -> Check; (3) t_first_run.ahk lost its refresh trigger when the checkbox calls were deleted -> explicit `Picker._Refresh(true)` after each search set; (4) picker.ahk layout damage from a stalled lane (timeCtl x10, unindented gear block) repaired; (5) two dropped-word comments in cards.ahk restored.
- Review: Reviewer-Combo-Standard dispatched on the full changed-file set (see CHANGES.md for verdict).
- Gates: tests\run_tests.ps1 SUITE_VERDICT=ALL_PASS (12 tests: t_kinds 66, t_cards 114, t_format 31, t_vault 37, t_settings 132, t_store 53, t_picture 36, t_deliver 28, t_recall 63, t_product 99, t_store_product 57, t_picker_similar 37); singles t_first_run 23, t_picker_ui 189, t_picker_images 53, t_wire_search 47, t_wire_picker 48, t_picker_delete 32 - all PASS. Not run: t_store_picker/t_flow window suite (owner go); t_picker.ahk Picker.tabCtl pre-existing fail (not in suite list).
- Grep after change: no vague/Vague/Any-word/similar/Similar in modules\cards.ahk or modules\picker.ahk; remaining "typo" hits are unrelated pre-existing comments (database/product/settings/t_product); t_picker_similar filename kept by design.
- Live app not restarted (PID untouched); restart needed to load the new modules.

## 2026-12-27 - slice 18 review round + fixes
- Reviewer-Combo-Standard round 1: FAIL, 7 findings, 0 blocking. All fixed and re-gated: (1) "typo" -> "mistake" reword in modules\database.ahk:26, product.ahk:36, settings.ahk:16; modules grep typo|vague|similar|any-word = 0 (SPEC 18.4 criterion met). (2) FTS5 punctuation-prefix: probed `"^^"*` no throw; new t_cards check "punctuation-only query does not throw" (SearchCount("^^")=0). (3) _Where dedupe keyed on _MetaWord-normalised word (single loop; both base>=2 and else branches intact). (4) t_cards metadata plural/prefix checks added: SearchCount("tools")=1, SearchCount("tool")=1 against b8 (tool.exe / "Report Tool"). (5) nested-replace perf accepted as-is (low, single-user size). (6) stale untracked results files deleted. (7) picker.ahk ~1213 "checkboxes" comment dropped.
- Final gates after fixes: tests\run_tests.ps1 SUITE_VERDICT=ALL_PASS (12 tests, t_cards 116 at suite time); t_cards standalone 117 PASS; t_first_run 23, t_wire_search 47, t_wire_picker 48, t_picker_delete 32 all PASS. Round 2 reviewer confirmation dispatched.

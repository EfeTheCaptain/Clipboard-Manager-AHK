
## 2026-12-20 - Owner answers: outer-HTML symptom + fix scope + new picker asks

Q (symptom match): "I copied HTML element's outer HTML. It appeared collapsed onto one line and categorized Text. I don't know whether browser copied it way or clipboard manager changed it. different multiline HTML snippet retained its formatting and correctly categorized Code. I haven't observed copies missing."
Q (fix scope): "Choose C, but also trace synthetic outer-HTML text through capture, storage, preview and paste check whether anything collapses or alters it. If does, fix that. Raw HTML copied code should remain raw HTML and be categorized Code appropriate-not stripped tags or treated rendered web page. Test against ordinary prose and actual table-like content too. No HTML-blob storage or rich-format replay in change. Preserve existing history and use synthetic data only."
New picker asks: "Search... placeholder still missing. Also add X end search box clear query, and make typing anywhere in open picker start searching immediately. This should apply only while picker active, without interfering normal shortcuts or navigation."

## 2026-12-20 (orchestrator) - checkpoint questions (asked via question tool)
- Q1 (M-SV1 authorization): the live picker verification must briefly open the picker window on screen and drive it (placeholder render, X visibility, click-through, real dismissal); that steals focus for a few seconds. Authorize the live sweep, or stay headless-only (live items stay unverified)?
- Q2 (freeze repro detail): when the picker froze (tabs/controls dead but window responsive), what were you doing - typing search, browsing history, or idle? Roughly how large was the history? Needed to name the stuck-refresh-flag trigger.

- A1 (live sweep, verbatim): "Use disposable test window and synthetic content where practical. Don't click or type into other applications, and don't record history in logs or screenshots. Stop after brief sweep and report exactly passed. Don't promise sweep will reproduce or explain freeze; if doesn't, leave cause open."
- A2 (freeze repro, verbatim): "Regular work... opened clipboard manager, switched between tabs, checked image, web, clicked on images check previews, switched tabs again. And it froze. completely unresponsive but window dismisssable"
- A2 analysis (orchestrator): repro shape = tab cycling + image-row preview clicks, NOT search typing, NOT idle; window dismissable (dismiss path alive) while controls dead - matches the stuck-refreshing no-op shape (probe P1), trigger still unproven. New suspicion class: image/thumbnail + tab-switch path.

- B1 (new slice, verbatim): "reloading, tab labels and counts render corrupted and overlap, shown in screenshot. Investigate actual repaint/update behavior, including repeated count changes and resizing. Fix rendering without changing tab contents or counts. Use synthetic data. Don't call it visually fixed based only on headless tests; ask before short visible test, or I can check it. Don't inspect or log my real history."
- B1 analysis (orchestrator): slice opened. Standing rule: investigate evidence-first, fix only if evidence names a cause. Headless tests may support but cannot close; visual verification requires either a short visible test (with permission) or owner check. ASSUMED (noted, correctable): "reloading" = app hot-reload; screenshot text is not attached, proceeding from description.

## 2026-12-20 - visual verification method (blocking, needs the owner)
Question: the tab-label fix can only be proven by pixels that are ACTUALLY on the
monitor (a forced off-screen repaint cannot show leftover glyphs). How should the
final check be done, given it may take control of the keyboard/mouse?
- A (recommended): owner opens the picker with the hotkey on each monitor; a
  read-only harness reads the real on-screen strip pixels and every control
  rectangle while it is open. Never clicks, never sends keys, never moves the
  pointer, never closes the window.
- B: script opens the picker itself and moves the pointer to the other monitor to
  prove placement automatically (takes keyboard + mouse for a few seconds).
- C: skip visual proof, ship on measured numbers only.
Status: asked.

## Q-2026-12-21-b: diagram mangled sample
- Q: To find the exact problem I need to see the broken result itself... (paste / save file / describe)
- A (verbatim): "S:\Downloads(Win10)\diagram pasted.txt" / "S:\Downloads(Win10)\gemini-code-1797842011597.txt" - "pasting from notebook to notebook works correctly. When I paste it here it gets mangled. Characters are not wrong, the alignment is wrong. Here I paste here in this chatbox too:" + intact diagram text.
- INTERPRETED: text is intact everywhere it lands (saved file byte-equal to source); the visible misalignment is the picker preview pane's proportional font + word wrap. Fix = monospace, no wrap, horizontal scroll.
## Q-2026-12-22: paste format, window size, scrollbars, gear/options
- Q paste mode; owner asked "Is fanced same as recommended formatted ?" -> explained both are different mechanisms -> chose "Formatted + plain (Recommended)".
- Q window size: "Use margin and percentages of the screen. Manual window size manupilation is fragile and inconsistent. Also doesn't survive a reopen. We can get rid of that behavior. Maybe add a gear icon for options(shouldn't be dismissed by clicking outside of the window)"
- Q scroll bars: "Hide all bars. We're making the window bigger anyways so horizontal scroll shouldn't be needed. Make sure it's not needed for non wrapping diagrams and table content"
- Q gear scope: "Full settings window"
- Plan approval (7 assumptions): owner chose "Approve all (Recommended)" — fixed-size percentage window (drag-resize removed), rich+plain for code/table with no cap, vault_file shown as path, vault change next launch, split 55/45, width% 85 / height% 80.

## Q-2026-12-22-b: dead settings wiring scope + renames + row gap
- Q: ten settings do nothing; fix how? -> (verbatim): "Go with the 1st option. And remove the ones that you said "does nothing" from the settings menu. Also change Image Note Size to Image Note Size(MB) and Search Depth to Search Depth(KB), makes it more readable. Ignore apps, on the hover info add how to separate multiple executables. comma or space or pipe..."
- Q: wire all vs remove all? -> (verbatim): "Obviously to complete the job, Wire all 10; delete any that can't (Recommended) and the the housekeeping and cleanup the dead ones, don't leave any dead label."
- INTERPRETED: wire every one of the 10 dead settings to real behaviour; any that truly cannot be wired -> delete its row (no dead labels); add a Row Gap setting (row line gap) and fix hover popup; renames "Image Note Size (MB)" and "Search Depth (KB)"; Ignore Apps hover text must show the separator (comma).

## Q-2026-12-23-a: three issues after slice 15
- Q: row gap base? -> (verbatim): "Keep 52 px base, allow negative"
- Q: hover box form? -> (verbatim): "Wrapped box beside the row (Recommended)"
- Q: empty rectangle and images in All? -> (verbatim): "There is a slight but huge issue Images are not shown in the "all" tab or any other tab other than Images tab... Also mini preview box doesn't even work on the images tab... Big Preview pane on the right stays. Remove those mini preview boxes in my opinion"

## Q-2026-12-27-a: search should match words, not letter fragments
- Q: after making "burn" match only the word burn, what happens to the two existing search options (default partial/typo mode and the "Any-word search" checkbox)? -> (verbatim): "Which option closest I described ?"
- INTERPRETED: pick the option closest to the user's description -> Option A: default search requires every typed word to appear as a whole word (punctuation around the word is fine, e.g. -burn, burn*, -*burn!); the "Any-word search" checkbox stays (any typed word suffices); the partial/typo (trigram) mode is removed, so no new controls.
- Verified cause: Picker defaults similar := true (modules\picker.ahk:75) and runs Cards.PageSimilar / SearchCountSimilar, a character-trigram cosine (modules\cards.ahk:299-374); "burn" shares trigrams "urn" and "rn " with "-urn".

## Q-2026-12-27-b: partial/plural words + why the checkbox exists
- Q (owner, verbatim): "ok but time plurals doesn't work. ""heretic"" has no results but ""heretics"" multiple... I mean just one example there probably many partial words superseded others that won't show in results. For ""heretics"" he, her, here, heret, hereti, heretic, heretics; should show results. I don't want this randomized though. Such search involving letters i,t,r should NOT just show heretics result. What does ""Any-word search"" toggle do in app ? Why do we options ?"
- Q (asked via question tool): how should partial/plural words be found, and remove the "Any-word search" checkbox? -> owner picked "One search, partial words, no checkbox (Recommended)": remove the checkbox; every typed word must match a word in the item; a word prefix counts both ways (typing "heretics" finds "heretic"; typing "heret" finds "heretic"/"heretics"); exact whole-word rows listed first, then partial matches, newest first; no scattered-letter matching ("b u r n" never matches).
- INTERPRETED: search = per typed word, whole-word exact match OR prefix match against a word in the item (text or metadata); "heret" matches heretic/heretics; "heretics" matches heretic (singular and plural share prefix "heretic"? -> rule: match if one word is a prefix of the other? No: exact prefix AND, plus plural tolerance: query word matches token if token starts with query word OR query word starts with token and remainder is short suffix like "s"/"es"). Need planner to pin the exact rule for "heretics" -> "heretic".
- Decided: `Picker.vagueCtl` checkbox removed; one default search only; `PageVague`/`SearchCountVague` no longer reachable from UI (keep or delete - planner decides).
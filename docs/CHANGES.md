# CHANGES

## 2026-12-15 - Meaning-search next step (user decision)

USER SAID: "Build Bekko as optional meaning-search mode, off by default. Keep exact, any-word and typo search available. Use only synthetic data and disposable encrypted store; don't index my real history yet.

Measure complete query-to-visible-results time, cold and warm, and whole-tree private working set realistically sized synthetic index—at least 20,000 items if practical. Keep raw memory samples so peak checked.
Store content-derived vectors under same privacy protection history. Don't write plaintext vector index or silently download models during normal use. Keep indexing resumable and don't let block capture.
Report cross-language limitations honestly. This does not complete D40 or approve real-clipboard test. No focus-stealing window suite until I'm ready."

Classification: scope/design approval for SPEC stage. Directs planner spec + implementation of an optional Bekko meaning-search picker mode, off by default, synthetic/disposable store only at this stage. Does NOT approve indexing real history, D40 completion, real-clipboard armed test, or the focus-stealing window suite.

## 2026-12-16 - Revised measurement assumptions before implementation (user, verbatim)

USER SAID: "I'm open Python sidecar and harness-only first step, but show me A1–A6 in full before implementing them. Keep constraints:
Meaning search optional and off default. Label test checkbox 'Meaning search (beta),' but make clear not yet in product picker.
126 tokens chunk size, not history or item-size cap. Explain how long items handled and what, if anything, won't searchable.
Store content-derived vectors same encryption protection history. No plaintext index, cloud service or automatic model download.
Indexing must not block capture. Explain how incomplete indexing, model changes and restarts are handled.
Keep existing search modes and kind/time filters intact. Excluding images model must not remove app/title search.
Measure whole-tree private memory sidecar, app and index loaded, and end-to-end cold/warm query-to-visible-results time. Don't assume earlier 116 MiB result covers finished integration.
Use synthetic data and disposable store. Don't access my real clipboard or history, and don't start implementation until I've seen full assumptions and implications."

USER SAID: "20-minute measurement window and process-cold definition fine initial prototype. Please show me A1–A12 in full before implementation.
Changes measurement assumptions:
Treat 500 ms warm p95 stretch target, not new hard requirement. Report full query-to-results path and how compares my roughly one-second goal.
Measure whole process tree, including app, sidecar, model and synthetic index. Report exact bytes plus MB/MiB; don't silently treat 200 MB and 200 MiB identical.
hidden-window test useful approximation, but don't claim proves visible painted results. needs later window test I'm available.
100 ms memory sampling can miss short peaks or short-lived processes. Use finer sampling if practical, retain raw samples and describe any reported peak highest observed value.
Enqueueing work not by itself proof capture non-blocking. Test synthetic capture-to-durable-save latency and queue behavior while indexing active, and report failures or backlog.
Pin model and its tokenizer/configuration, versions or hashes. No automatic downloads or real clipboard data.
Use 20-minute budget initial measurement, not reason skip correctness checks. No implementation until I've seen complete assumptions."

Classification: scope/design change to SPEC.md assumptions A2/A3/A4/A9/A10/A11/A12 and measurement/verdict language. Explicit workflow constraint: NO implementation until the owner has seen the complete A1-A12 list and implications and approved it. Existing modes/filters and app/title metadata search must remain intact.

## 2026-12-16 - Approved A1-A12 with changes; prototype authorized (user, verbatim)

USER SAID: "Approve with these changes:

A4: Don't make an item unsearchable solely because it exceeds 4 MiB. Investigate bounded-memory streaming/chunking while preserving full storage. If a searchable-content limit is unavoidable, bring me the trade-off instead of silently adopting it. Long queries may be refused with a clear message; don't truncate them silently.
A8: Loading all vectors into memory may be used for the initial measurement if they fit, but don't make it a permanent requirement. Design for a bounded-memory cache or streaming from the encrypted store as history grows.
A6: Retiring old derived vectors must never delete original history. Describe deletion honestly; don't claim physical secure erasure. Explain how generation switching avoids mixed-model results and doesn't wait forever if new items keep arriving.
A5: Since there is no relevance cutoff, label results as potentially unrelated and include hard-negative queries in the experiment. Keep keyword modes and image metadata search available.
The remaining assumptions are acceptable for the synthetic, harness-only, opt-in experiment. The 500 ms p95 remains a stretch target; hidden timing is not a visible-window pass. Keep the model and vectors local and the vectors encrypted.

Revise the spec with those points, then proceed autonomously with the prototype. No real clipboard/history or product-picker activation without my approval."

Classification: final spec amendment + authorization to implement the synthetic, harness-only, opt-in prototype autonomously after revision. Still forbidden: real clipboard/history access, product-picker activation, model download, plaintext vectors, cloud use, focus-stealing window suite. Changes affect A4 (no 4 MiB exclusion; bounded-memory streaming/chunking; escalate unavoidable limits), A8 (in-memory cache allowed for initial measurement, design toward bounded cache/streaming), A6 (never delete source history; honest deletion wording; generation switch bounded), A5 (potentially-unrelated label + hard negatives).

## 2026-12-19
USER SAID: "a problem. win+V doesn't spawn the clipboard manager"
CLASS: bug report � picker fails to appear on the Win+V hotkey after the theme and table-flag commits.

### 2026-12-19 (diagnosis confirmed)
USER SAID: "right. you found it. that's the culprit"
CONFIRMED CAUSE: the Ditto forwarding script at C:\Users\W11 Custom\Documents\AutoHotkey\Ditto_clipboard.ahk (running since 00:33) owns Win+V through a $#v:: keyboard-hook hotkey that rewrites it to Alt+V for Ditto. That hook swallows the key before our app's RegisterHotkey-based Win+V can fire, which is why no picker window appears and no hotkey error dialog was shown.
DECISION: pending user choice -- neutralize the shim's Win+V grab / forward Win+V to our picker / change our app's hotkey.

### 2026-12-19 (resolved by user)
USER SAID: "Ditto_clipboard.ahk was the culprit, closing it solved it."
RESOLUTION: user terminated the Ditto forwarding script; Win+V now opens the picker. App code and hotkey registration were healthy throughout; neither recent commit was at fault.
RESIDUAL RISK: no auto-start hook found (Startup folders, registry Run, scheduled tasks, other scripts all clean), so the shim should not return on its own. If the user ever launches it again, it will swallow Win+V exactly as before.

## 2026-12-20 - Scrollbar cover decision (owner answer)

USER SAID: "cover bars & Try cover on synthetic test window first. Check wheel and keyboard scrolling in both panes, including resizing and content updates. Fit list columns eliminate horizontal scrollbar covering where possible. If cover fragile or adds substantial complexity, keep native bars visible and report limitation---don't ship broken scrolling. Ask before any focus-stealing test. Content fidelity and categorization remain priority; don't let scrollbar work delay fixes."

Classification: (b) design decision answering the orchestrator's scrollbar question. Constraints: (1) probe the cover approach on a synthetic window BEFORE product implementation; (2) wheel+keyboard must keep working in both panes incl. resize/content updates; (3) size list columns so no horizontal bar exists (only vertical gutters need covering); (4) if cover is fragile/complex, keep native bars visible and report - never ship broken scrolling; (5) any focus-stealing test needs owner go first; (6) scrollbar work must not delay content-fidelity/categorization fixes.

## 2026-12-20 01:3x - Priority work returned: outer-HTML formatting + incorrect categorization

USER SAID: "Good. Now return to the priority work: the outer-HTML formatting investigation and incorrect categorization. Use synthetic data and don't inspect my history. I'll check the visual redesign when convenient."

Classification: (a) task resumption with hard constraints. Constraints: (1) synthetic data only; (2) never inspect the owner's real clipboard history / production DB; (3) visual redesign confirmation deferred to owner convenience. Scope understood as: investigate how web/HTML-bearing copies are captured and formatted (whether outer HTML leaks into stored/preview text) and why items get incorrect kind categorization; report findings before any code change.

## 2026-12-20 - Scope decision + bug report + new picker features

USER SAID (scope): "Choose C, but also trace synthetic outer-HTML text through capture, storage, preview and paste check whether anything collapses or alters it. If does, fix that. Raw HTML copied code should remain raw HTML and be categorized Code appropriate-not stripped tags or treated rendered web page. Test against ordinary prose and actual table-like content too. No HTML-blob storage or rich-format replay in change. Preserve existing history and use synthetic data only."
Classification: (b) scope/design change. HTML fix scope = C (category rules only) PLUS a synthetic trace through capture->storage->preview->paste to detect any collapse/alteration (fix if found). Raw HTML must stay raw and categorize Code; no tag-stripping, no rendered-web treatment. No CF_HTML blob storage, no rich-format replay. Preserve existing history; synthetic data only.

USER SAID (bug): "Search... placeholder still missing."
Classification: (c) bug/mistake report. The redesign slice (8da1287) shipped the Search... placeholder; owner reports it not visible. Investigate + regression check.

USER SAID (new features): "add X end search box clear query, and make typing anywhere in open picker start searching immediately. This should apply only while picker active, without interfering normal shortcuts or navigation."
Classification: (b) scope/design change. Two new picker behaviors: (1) X button to clear the search query; (2) type-anywhere-to-search while picker is open. Hard constraint: only while picker active, must not interfere with normal shortcuts or navigation.

## 2026-12-20 15:30 - owner: freeze + search slice brief (classified: bug reports (c) + scope additions (b))
verbatim:
'Fix clipboard-manager issues, prioritizing freeze and search behavior:
Picker freeze: Once, picker could dismissed, but its tabs and other controls stopped responding. Windows remained responsive; restarting script fixed it. Investigate and fix what you can reproduce. Don't claim cause without evidence.
Search X: Make sure X appears there's query, clears it, and restores appropriate list without overlapping other controls.
Clear search on dismissal: When I dismiss picker, clear search so next time I open it, I start empty query. This should work regardless how picker dismissed.
Placeholder and typing: Verify that "Search..." appears box empty and unfocused, and typing anywhere in active picker starts search without breaking shortcuts or navigation.
Horizontal scrollbar: It still visible in screenshot. Keep issue open, but prioritize freeze and search.
You may use clipboard for testing; use harmless test content and don't log private contents. Preserve existing clipboard where possible, and report if restoration fails. Don't inspect history unnecessarily or delete existing data.
Ask before any focus-stealing window test. Commit focused fixes locally and report you reproduced versus remains unverified.'
classification: (c) freeze = intermittent bug report, evidence-first investigation only; horizontal scrollbar = known open defect, deferred this slice. (b) clear-search-on-dismissal is NEW behavior for all dismissal paths; X button + placeholder/type-anywhere = verification of existing spec items. New test permissions: harmless clipboard content allowed (preserve+restore, report failures); focus-stealing window tests require explicit prior owner confirmation.
## 2026-12-20 - new slice from user report (3 items, verbatim in this file)
- TAB RENDER NOT FIXED: user sees selected 'All' clipped at strip left, neighbour 'Text' with overlapping/leftover characters; later tabs more readable. My earlier 'pixel-stable' proof is RETRACTED as proof of correctness: a forced off-screen repaint cannot show stale or overlapping pixels, and the geometry checks measured the state AFTER a layout pass, while the reported artifact is the FIRST paint (a never-shown window reports client 0x0, so the pre-Show layout early-returns and the strip paints in build-time geometry, where label boxes physically overlapped by 8 px and no WS_CLIPCHILDREN/WS_CLIPSIBLINGS existed - both proven by reading live styles 0x840F0000 / 0x50004201). Also proven: measurement used label #1's font for all labels while fonts are per-control and bold measures wider (92 vs 81 px).
- MONITOR PLACEMENT (new feature): open on the monitor holding the mouse pointer, inside its work area, every open.
- TYPING AFTER SELECTION (new bug): caret stays at 0 while type-anywhere writes via Value .=, so fast typing reorders characters. PROVEN by a new failing assertion (EM_GETSEL returns caret=0 after appending). Fix not yet applied; failing test kept as a red marker so the suite says FAIL until it is fixed.
- Running-app verification FIRST, as instructed: live process (PID 15472, started 16:11) loaded modules\picker.ahk (edit 15:45, commit 16:04); the untracked duplicate gate_d_picker\picker.ahk contains no fix and nothing includes it. So the earlier fix DID ship and the visible defect persisted - the method was wrong, not the deployment.

## 2026-12-21 - new bug report: pasted diagram line characters garbled
- USER SAID (verbatim): "Ok good. A problem. I have this file. Copying it mangles the scheme. It doesn't preserve the formatting. It looks like this when I paste:" + attachment S:\Downloads(Win10)\gemini-code-1797842011597.txt (2697 bytes, 37 lines, UTF-8, LF, box-drawing diagram).
- User's chat-pasted sample compared to the attached file: 0 diffs (chat text was the INTACT expected diagram, so it is not the broken result).
- Answers: mangling type = "Line characters garbled" (option: the - | corners characters turn into ? or other letters/symbols); picker preview = "Preview is garbled too"; paste target = "all / any"; copy source = "any / all - Tried on browser and desktop notepad."; "This supposed to look like a diagram. I can see the original file designed correctly but when I copy and paste it it gets mangled."
- Evidence so far (read-only): capture reads CF_UNICODETEXT (13) with StrGet(ptr, size//2, "UTF-16"), falls back to CF_TEXT decoded as UTF-16 (capture.ahk:346-357) - but live log rows for the Notepad3 diagram copies list 13:CF_UNICODETEXT, so the ANSI fallback was NOT the path used. text_content is stored/read/previewed/pasted unchanged (Cards.Add, InsertText bind, Query UTF-8, Recall.Payload, A_Clipboard := s, Fmt.Preview line-break norm only). Preview Edit uses Segoe UI 15pt; Segoe UI HAS the box-drawing glyphs (GetGlyphIndicesW). Live log run 20261221_122031 has 51 rows, Notepad3 rows seq 945/1263/1268 for the gemini file all capture_stored.
- Next: ask owner for the actual mangled output (paste-back or saved .txt) to compare bytes and identify the transformation.
## 2026-12-21 - bug follow-up: diagram alignment (owner's mangled sample answer)
- ANSWER (verbatim, question tool): saved files "S:\Downloads(Win10)\diagram pasted.txt" and "S:\Downloads(Win10)\gemini-code-1797842011597.txt"; "pasting from notebook to notebook works correctly. When I paste it here it gets mangled. Characters are not wrong, the alignment is wrong." + pasted diagram text.
- BYTE CHECK: diagram pasted.txt (2733 bytes, CRLF added by Notepad) vs original (2697 bytes, LF) -> LF-normalized compare equal, 0 differing lines, same box-char counts (U+2502 55, U+2500 377, corners 9 each). Text path (capture -> store -> read -> clipboard -> paste) is byte-exact.
- DIAGNOSIS: the picker preview pane renders with proportional Segoe UI 15pt + word wrap (picker.ahk:314-315). Measured: Segoe UI 15pt averages 12.76 px/char on a diagram line; Consolas 10pt is a flat 7 px/char for space and box-drawing glyphs. Wrapped 77-char diagram lines + proportional spacing = the misalignment the owner sees; owner earlier answered the preview is garbled too.
- FIX SLICE (planned): preview Edit -> monospace Consolas s10, wrapping off, horizontal scroll (ReadOnly -Wrap +HScroll vscroll); regression check in tests/t_picker_ui.ahk measures the live preview font's advance for space vs box glyphs.
## 2026-12-22 - owner report: paste into Google Docs / AI chat boxes mangles + UI polish annotations
- USER SAID (verbatim): "Preview pane works. It still gets mangled when I paste it into google docs and other AI chatboxes. Can we preserve the diagram by using something else ? AI LLM chat usually wraps such code blocks and diagram into plaintext, or .md ? I'm not sure I'm just throwing some ideas."
- Screenshot annotations (verbatim): "can be this big" (bigger window), "increase line gap" (list rows), "increase font size" (preview), "doesn't wrap itself around accepted but only for tables and diagrams", "can we get rid of these scroll bars ?".
- Owner answers: paste mode = "Formatted + plain" (CF_HTML pre block alongside plain text for code/table cards; no backticks added). Window size = "Use margin and percentages of the screen. Manual window size manupilation is fragile and inconsistent. Also doesn't survive a reopen. We can get rid of that behavior. Maybe add a gear icon for options(shouldn't be dismissed by clicking outside of the window)". Scrollbars = "Hide all bars. We're making the window bigger anyways so horizontal scroll shouldn't be needed. Make sure it's not needed for non wrapping diagrams and table content". Gear = "Full settings window".
## 2026-12-22 owner feedback after M-RT checkpoint (commit 8e45765) - settings UI + picker wheel + preview font
Verbatim (screenshots pasted-image-1.png settings window, pasted-image-2.png picker):
"purple arrows, save and close are overalpped. Blue arrows, black text, unreadable. Yellow arrow, text is too small. Overall UI text is too small as well. Also instead function names like "ignore_apps" use plain english. "Ignore Apps" Do evert line. Instead explanations in parathesis use popup hover info box."
"main app window looks nice, It genuinely clean and I appreciate it. However @pasted-image-2.png mouse wheel doesn't work. It's pretty interesting bug. When move arrow keys page continues scroll below unlike mouse wheel. And then scroll bars pop up shown green arrows when I reach to red line. Then mouse wheel also start working."
"One more thing mention, preview pane items should have bigger font. Let me pick font size in options. I'd appreciate more easy read and user friendly settings UI. Good work so far."
Classification: (b) scope/design change - new settings-window presentation requirements, picker list wheel behaviour defect, new preview font-size option.
## 2026-12-22 11:14 - W2 probe recorded (ROADMAP 26 W2 done-when): variant A ships
- Hidden ListView (100 rows), style bits stripped to 0x50010009 (WS_HSCROLL|WS_VSCROLL clear). LVM_SCROLL (0x1014) dy=+3*17px -> top index 0->3; dy=-3*17px -> top 0. LVM_SCROLL scrolls with the bar hidden = variant A (selection-based fallback NOT needed).
- Side finding: after LVM_SCROLL and after lv.Modify(n,"Select Vis") the control re-adds BOTH scrollbar style bits (0x50310009). Hence _EnsureBarsStripped() must run after every scroll, selection change, populate and resize.
## 2026-12-22 (after 746f2d0) - owner feedback, verbatim
Some improvement and More problems:
[clipboard.png] This mangled text is not apparent on the top of the page but as I scroll down it is mangled and it stays that way.
scroll bars are not truly hidden so you implemented them in a way they quickly hide. If truly hidden scroll bars are not possible. Just make them dark. Flickering annoys me more.
Preview font size is increased but the rich text font size is not. Or it looks that way because they use different family of fonts. Let's use monospace font universally so that it works the best for both. Settings look better too, nice.
Let's add "del" key for deleting the item on the clipboard window (should delete permanently from the database as well if possible. )
Let's also introduce import export feature for the database clipboard history.
## 2026-12-22 - slice 14 probe decisions (ROADMAP 27.A)
- Wheel variant: SPEC 14.1.4's LVM_GETITEMSPACING pitch is unusable (returns 0x0 in report view, probed). Variant B ships: _WheelList sends the list's own WM_VSCROLL (0x0115), 3 x SB_LINEDOWN (1) / SB_LINEUP (0) per notch; top index moves exactly +3 / -3 and the top item rect starts at 0 (no partial row). LVM_SCROLL dropped.
- Dark bar refusal: SetWindowTheme(lv), SetWindowTheme(edit) and DwmSetWindowAttribute(hwnd, 20) all return 0 on the hidden picker (never-shown window, no theme yet); nothing thrown. Owner live-verifies darkness.
- Column fit: with the vertical bar visible the ListView client width shrinks by SM_CXVSCROLL (17). New budget: col1 = lv client width (GetClientRect) - SM_CXVSCROLL - 90 (probe: sum must be <= client width with V, else the H bit appears on the next ModifyCol).
## 2026-12-22 - slice 14 implementation (review + gates)
- Picker: strip/auto-fit symbols deleted; scrollbars stay and are themed via SetWindowTheme("DarkMode_Explorer") + DwmSetWindowAttribute(20); refusals recorded in Picker.themeRefusals (runtime only, never thrown). Dark appearance still needs owner live verification; if any control stays light, the refusal strings sit in that array. Whole-row wheel = variant B (WM_VSCROLL 0x0115, 3 per notch). Both preview Edits Consolas s<preview_font_size>; ConfigurePreviewFont applies immediately when the window exists. Column budget reserves SM_CXVSCROLL + 2xSM_CXEDGE and shrinks column 2 only when column 1 hits its 120 minimum. Status "Item deleted permanently." only when Cards.Delete reports deleted > 0.
- Transfer: Export = VACUUM INTO <file>.part + MoveFileExW; live-file guard normalises both paths with GetFullPathNameW. Import = ATTACH + table_info schema match + INSERT OR IGNORE explicit columns + sqlite3_changes counts, guarded DETACH. Non-history file (text/schema mismatch) refuses with "File is not a compatible clipboard history export."
- Wiring: clipboard.ahk includes transfer.ahk, attaches AttachFilePicker(PickTransferFile) and AttachTransfer(ExportHistory, ImportHistory) in ShowWindow; import marks the vault store dirty.
- Reviewer rounds: round 1 findings - non-SQLite reason refuted by t_transfer PASS; deleted>0 status guard and normalised path guard fixed; skipped-count semantics accepted per SPEC 14.4.2.
- Gates (orchestrator-run): t_picker_wheel 26, t_picker_bars 38, t_picker_delete 32, t_picker_ui 190, t_settings_ui 212, t_transfer 62, t_picker_size 36, t_richpaste 60, t_first_run 23, t_picker_images 54, t_picker_similar 16 - all PASS; tests\run_tests.ps1 SUITE_VERDICT=ALL_PASS.

## 2026-12-22 - owner feedback after slice 14: settings hover popup + dead settings questions
- Verbatim: "That's some good improvements. I like the current main window. On the settings window, info popup doesn't work properly. What does liner per row, image note size, rows shown first, search depth, preview lanes- do ? I want to increase the line gap of the main page items, can I do that from the settings ? Even when I choose 75 search depth, it shows "100 of 195 shown" Is that intended ?"
- Investigation (orchestrator, code read):
  - Hover popup: settingsui.ahk:252-259 stores only the right-hand input/checkbox/button rects (label Text controls at x18 w150 are not stored), so hovering the label text gives no popup; _OnMouseMove (:301-318) calls _ClearHoverTip() (ToolTip()) then ToolTip(txt) on every WM_MOUSEMOVE, so the tooltip is hidden and re-shown each move (flicker).
  - Settings wiring: only 8 of 18 keys reach product code (hotkey, images_folder, vault_file, lock_minutes, picker_width_pct, picker_height_pct, preview_font_size, image_note_mb). Nothing outside settings.ahk / settingsui.ahk reads: text_folder, hide_from_capture, big_text_kb, search_prefix_kb, duplicate_guard_seconds, first_rows, row_lines, preview_lines, ignore_apps, start_with_windows.
  - Specifics: picker.ahk:67 pageSize := 100 hard-coded; picker.ahk:1048 Fmt.Preview(..., 30) hard-coded; Fmt.Detail (format.ahk:103) has no callers; database.ahk:194/208 CreateSchema(searchPrefixKb) prefixChars unused and InsertText (:223) fixes prefix SubStr(text,1,4096); Cards.Add merges duplicates by fingerprint with no time window.
  - Rows shown: Picker._WheelList (:483-514) calls _Refresh(false) when top+perPage >= loaded, so "100 of 195 shown" = 100 loaded of 195 matches, next 100 load on scroll.
  - Row gap: no setting exists; list rows are one line (Title) plus Age.
- Decision taken: answer owner and ask one scope question (wire all dead settings + row gap vs. subset vs. hover-only fix).

## 2026-12-23 - owner feedback after slice 15 (commit 3de18ca): hover popup, empty box, row gap
- Verbatim: "Couple of issues. info popup box is not aligned and it's single infinitely expanding line I assume. There is an empty rectangle shape that I point with the left arrow on the main window, what is that ? 0 value line/row gap is too wide."
- Verbatim answers: Row Gap -> "Keep 52 px base, allow negative"; Hover box -> "Wrapped box beside the row (Recommended)".
- Verbatim second report: "There is a slight but huge issue Images are not shown in the "all" tab or any other tab other than Images tab... Also mini preview box doesn't even work on the images tab... Big Preview pane on the right stays. Remove those mini preview boxes in my opinion"
- Diagnosis: hover was a single-line ToolTip; the empty rectangle was the per-row thumbnail cell (never rendered) and the accent picFrame behind the Picture control; row gap 0 reserved the whole 52 px thumbnail cell; image rows were excluded from the All tab and from vague search by modules/cards.ahk _Filters.
- Slice 16 decided: hover panel wrapped beside the row (_HoverW 420, clamped to the work area) DONE; row_gap -30..40, base 52 px, floor 22 px DONE; picFrame removed DONE; pending: remove per-row thumbnails, show image rows in the All tab.

## 2026-12-23 - slice 16 finished: images in All, no in-row thumbnails, hover panel, negative row gap
- Owner verbatim (carried from the report above): remove the mini preview boxes, keep the big preview pane; images belong in the "all" tab; Row Gap "Keep 52 px base, allow negative"; Hover box "Wrapped box beside the row (Recommended)".
- modules/cards.ahk: `_Filters` and `_SimilarPool` drop the image exclusion (exact, any-word and typo paths all include images when kind is "" or "all"); a specific kind still filters `kind = ?`; `_SimilarPool` guards an empty clause list with `WHERE 1=1`.
- modules/picker.ahk: in-row thumbnails and the placeholder icon removed (`thumbIL`/`thumbCache`/`thumbSlot`/`slotOwner` gone); an empty row-height ImageList (width 1, height `Max(22, 52 + row_gap)`) keeps the Row Gap setting working; `ConfigureRowGap` clamps -30..40 and always rebuilds the list; All tab count = plain total; accent `picFrame` removed so the picture fills the preview pane.
- modules/settings.ahk: `row_gap` range [-30, 40].
- modules/settingsui.ahk: hover info is a wrapped panel beside the pointer (`_HoverW := 420`, flips left/up, clamped to the monitor work area, height via DrawTextW DT_WORDBREAK|DT_CALCRECT); row_gap info text reworded (no thumbnail mention).
- modules/thumbs.ahk: comment-only change; `ThumbCache`/`Thumb.Letterbox` stay as tested utilities.
- Spec/docs: docs/SPEC.md section 16 + supersession ledger + surgical reversals in 11/12/13/15; docs/ROADMAP.md section 29.
- Tests updated: t_cards, t_search_vague, t_picker_vague, t_search_similar, t_picker_similar, t_picker_ui, t_picker_images, t_picker_bars, t_wire_picker, t_settings_ui.
- Gates (orchestrator-run): t_cards 85, t_search_vague 21, t_picker_vague 25, t_search_similar 16, t_picker_similar 16, t_picker_ui 190, t_picker_images 53, t_picker_bars 39, t_wire_picker 48, t_settings_ui 254, t_settings 132, t_thumbs 108, tests\run_tests.ps1 SUITE_VERDICT=ALL_PASS.

## 2026-12-27 - user bug report: search matches letters, not words
User said verbatim:
"Search function searches the letters not words. I search for word ""burn"". Result show where ""-urn"" is found. I want *burn*. So -burn, burn-, burn*, burn! burn.., -*burn!; should be accepted but not things like b, u, r, n or and combination those letters. Search is not practical currently."

UNDERSTOOD AS: searching for a word should match whole-word (or punctuation-bounded) occurrences of that word (tokens such as "-burn", "burn-", "burn*", "burn!", "burn..", "-*burn!" accepted), and must NOT match items merely because the individual letters b, u, r, n appear scattered. Root cause to confirm: current search likely fuzzy/subsequence letter matching or trigram substring matching ("-urn" hit).

### 2026-12-27 - slice 17 implemented (whole-word search, similar mode removed)
- Owner picked Option A (default = every typed word must appear whole word); "Any-word search" checkbox kept; trigram/typo mode removed.
- modules/cards.ahk: deleted `PageSimilar`, `SearchCountSimilar`, `_SimilarPool`, `_SimilarRanked`, `_FoldSearch`, `_Trigrams`, `_SimCmp`. Added `_MetaSepCodes`, `_MetaExprSql`, `_MetaWord` (shared 29-code separator set). `_Where` now per-word `(FTS MATCH ? OR instr(padded lowercased app+title, ' nw ') > 0)` joined by AND; `_WhereVague` per-word OR with the same metadata test, words de-duplicated (distinct-word score). FTS branch/SanitizeFTS5 untouched.
- modules/picker.ahk: removed `static similar` and its branches; one checkbox "Any-word search", unchecked by default; `_OnVagueChanged` sets `Picker.vague` only.
- tests: rewrote `t_picker_similar.ahk`; updated `t_picker_vague.ahk`, `t_first_run.ahk`; added whole-word blocks to `t_cards.ahk` and `t_search_vague.ahk`; deleted `t_search_similar.ahk`, `t_measure_similar.ahk`; `tests/run_tests.ps1` line 26 drops the deleted file (owner-untouched runner, edited with owner's standing autonomy instruction).
- Gates (orchestrator-run): tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS (14 tests; t_cards 95, t_search_vague 25, t_picker_vague 26, t_picker_similar 40, t_first_run 23); also t_wire_search 47, t_wire_picker 48, t_picker_ui 190, t_picker_delete 32, t_picker_images 53. t_store_picker (window suite) not run - needs owner go. t_picker.ahk fails on Picker.tabCtl, pre-existing at HEAD.
- Reviewer-Combo-Standard pass: no blockers; per-word OR fix applied and re-gated.

### 2026-12-27 - owner follow-up (verbatim)
"ok but time plurals doesn't work. ""heretic"" has no results but ""heretics"" multiple... I mean just one example there probably many partial words superseded others that won't show in results.
For ""heretics"" he, her, here, heret, hereti, heretic, heretics; should show results. I don't want this randomized though. Such search involving letters i,t,r should NOT just show heretics result.
What does ""Any-word search"" toggle do in app ? Why do we options ?"
- Owner decision (question tool): one search, partial words, no checkbox. Remove "Any-word search"; every typed word must match a word in the item; word prefix counts both ways (heretics -> heretic; heret -> heretic/heretics); exact whole-word rows first, then partial matches, newest first; never scattered-letter matching.
- Bug/mistake report class (c): default whole-word search is too strict for plurals and partial words.
### 2026-12-27 - slice 18 implemented (partial/prefix word search, one search mode)
- modules/cards.ahk: new `_Stem` (A18-2: drop one final "s" when len>=4 and not ss/us/is); `_Where` rewritten to return `{sql, params, scoreSql, scoreParams}` - per typed word: FTS whole token OR metadata word prefix, plus plural-stem prefix (min length 2, A18-1); `Page` orders `match_score DESC, pinned DESC, timestamp DESC, id DESC`; `SearchCountVague`/`PageVague`/`_WhereVague` deleted; `_Filters` lost its vague param.
- modules/picker.ahk: `vagueCtl`/`vague`/`_OnVagueChanged`/checkbox removed; gear button x600 y12 w34 h26; `_OnSize` without `vagueW`; `_RefreshInner` always calls `Cards.SearchCount`/`Cards.Page`.
- tests: `t_picker_similar.ahk` rewritten (HasProp-absence + heretic/urn/burn cases); `t_cards.ahk` burn 3->4 + SPEC 18 block (heretic/heret/he/her/here/hereti/heretik/h/itr/"i t r"/hitr, exact-first, pin, metadata plural/prefix, punctuation-only); `t_search_vague.ahk` + `t_picker_vague.ahk` deleted (git rm); checkbox steps dropped from `t_first_run.ahk`/`t_picker_ui.ahk`/`t_picker_images.ahk`; `run_tests.ps1` -> 12 tests.
- Gates: suite ALL_PASS 12 tests; singles t_first_run 23, t_picker_ui 189, t_picker_images 53, t_wire_search 47, t_wire_picker 48, t_picker_delete 32 all PASS.
- Review round 1 (Reviewer-Combo-Standard): 7 findings, 0 blocking - all fixed: "typo" comments reworded in database/product/settings.ahk (modules grep typo|vague|similar|any-word = 0); FTS5 punctuation-prefix verified (`"^^"*` no throw) with new t_cards check; score dedupe now on normalised words; metadata plural/prefix tests added ("tools"/"tool" = 1); stale `t_picker_vague_results.txt`/`t_search_vague_results.txt` deleted; picker.ahk stale checkbox comment dropped. Finding 5 (nested replace perf) accepted as-is. Round 2 confirmation: see LOG.md.

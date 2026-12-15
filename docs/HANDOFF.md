# Handoff — Clipboard

Last updated: 2026-12-14. HEAD after this session: `5198761`.

## What this is

A local clipboard manager: AutoHotkey v2 + SQLite, a native window, uncapped
history, and a PIN-protected encrypted store for portable use. Not a rewrite —
the capture and storage path is plain AHK reading SQLite.

## State right now

Both suites green:

- headless: 11 tests, 571 checks, `SUITE_VERDICT=ALL_PASS` (includes
  `tests/t_store_product.ahk`, 52 checks — see below)
- window: 3 tests (picker 69, flow 21, store-picker 27), `ALL_PASS` on three
  consecutive runs

The window suite opens a real window and takes focus, so run it only when the
desktop is free.

## What works

- **Capture** (only when `capture` is in `armed.flag`): text and pictures, with
  duplicate folding, kind classification, and counts. `Capture.Init` is the only
  place `OnClipboardChange` is registered, so loading a module starts nothing.
- **Window**: hotkey (default `#v`, configurable), kind tabs with counts, search
  that survives punctuation, time narrowing, preview, delete.
- **Paste-back**: picking puts the payload on the clipboard; `Deliver` decides
  whether to send Ctrl+V after a foreground and integrity check. `sent` and
  `confirmed` are separate fields; read-back verification is off by default.
- **Pictures**: stored as one canonical PNG (plaintext file, or a sealed sidecar
  in vault mode) and placed back on the clipboard through GDI+.
- **Vault**: whole database serialized from `:memory:`, sealed with PBKDF2 +
  AES-256-GCM, only ciphertext on disk. No plaintext WAL or temp files. Wrong PIN
  and a changed byte both report `unlock_failed`; structural damage reports
  `damaged_store`.
- **Product storage, end to end** (`tests/t_store_product.ahk`, 52 checks):
  synthetic text and DIB-converted pictures go through the real `SecureStore` +
  `Product.IntakeText/IntakeImage` + `Cards` path on a disposable vault —
  duplicate picture folds to one card/one sealed blob, payload bytes and
  fingerprint survive a close/reopen byte-exactly, FTS search survives,
  deleting one picture removes only its blob (the other picture and both texts
  survive a second reopen), wrong PIN and flipped ciphertext (store and
  sidecar) are refused, and a plaintext-marker scan over every artifact finds
  no marker/token/PIN and no wal/shm/tmp files (positive control included).
  Measured headlessly: whole `t_store_product` process 737 ms; its in-process reopen was 0–15 ms **at test-only 2,000 PBKDF2 iterations, including derivation — not production cost**. A separate fresh-process run (new process per phase, real wiring module, production 200,000 iterations) measured vault opens 40–53 ms including fresh PIN-to-key derivation. Components: PBKDF2-HMAC-SHA256 via Windows bcrypt with a fresh 16-byte salt per vault; AES-256-GCM sealed store and per-payload sidecars; 12-byte nonce; 16-byte tag; canary check on open. A disposable
  probe with the product modules loaded and a vault open (no listener, window
  or clipboard app) sat at **5.56 MB private working set** (17.93 MB ordinary
  working set), steady over 10 samples. Probe files were deleted after use.

  Honest boundary: `clipboard.ahk` cannot be included headlessly (top-level
  app logic), so the suite imports the real `modules/store_wiring.ahk` (no
  copied adapters) and the real modules do all storage work. Separate-process
  reopen is exercised by `tests/fresh_driver.ahk`, driven by
  `tools/run_fresh_product.ps1`. Not exercised by it: the masked PIN prompt,
  the real-clipboard picture write (`PutPicture`), and a real clipboard read.
  The fresh wrapper scans every artifact file recursively. The marker scan
  covers current artifacts only — it says nothing about freed memory or
  deleted copies.
- **Auto-lock**: system-wide idle lock at 1 / 2.5 / 4 / 6 / 12 hours, default 1.
  Capture keeps running while locked; showing the window asks for the PIN again.

## How to launch safely

Nothing is armed by default — a launch touches no database, clipboard or keyboard.

1. `AutoHotkey64.exe clipboard.ahk --report` — prints what it would do and exits.
2. To enable history only, create `armed.flag` containing the single line
   `history`. Add `capture` and `paste` on that line when you want them.
3. `--show` opens the window immediately instead of waiting for the hotkey.

Plaintext `history.db` unless `vault_file` is set in `settings.ini`; setting it
switches to the encrypted store and the PIN is asked once at launch.

## Not verified, and what it needs

- **A real paste into a real application.** Would need a clean `.txt` source and
  your approval, because it touches the real clipboard and types into a window.
- **Real capture.** Registers the real clipboard listener; needs approval.
- **The hotkey and window coming up on a real, armed launch.** The window is
  exercised by tests and the decision path by `--report`, but no armed launch has
  been performed on your desktop.
- **The masked PIN prompt at real launch** (the prompt needs a desktop).

## Known limits, stated honestly

- A short PIN is brute-forceable by anyone who copies the store file. The crypto
  is standard; the entropy is whatever the PIN has.
- The derived key stays in memory while running, because capture must work while
  the UI is locked. The idle lock hides the window; it is not a memory wipe.
- Anything that reads the clipboard (Ditto, other clipboard tools) sees copied
  text before this program does. Encryption at rest does not change that.
- "sent" means the keystroke was queued, not that the target accepted it.

## Decisions an owner may want to make

1. **`docs/ROADMAP.md` §20.2 (M-B1) is stale.** It describes the FTS step-error
   throw and `SanitizeFTS5` as still to be written, and gates them behind
   approval. Both already exist (`modules/database.ahk:144` throws on
   `rc != 101`; `FTSSearch` falls back through `SanitizeFTS5`), and punctuated
   queries return their rows today — now pinned by a regression test. That file
   is your uncommitted work, so it was left untouched.
2. **Read-back verification.** Off by default. Turning it on for a chosen control
   class would upgrade "sent" to "confirmed" where it can actually be read.
3. **Deduplication policy.** Duplicate folding is current behaviour; whether a
   re-copy should move a row to the top instead is a product choice, not a bug.

## 2026-12-15 — vague (OR) search stand-in

- Commit `061ed19`: feat(search): `Cards.SearchCountVague` / `Cards.PageVague` / internal `Cards._WhereVague` in `modules/cards.ahk`. ANY typed word suffices across `text_content` FTS + `source_app`/`source_title` LIKE; ranked by matched-word count (`match_score` DESC, `pinned` DESC, `timestamp` DESC, `id` DESC).
- kind empty/all restricted to text/link/code/table/web (`list` and `image` excluded per ROADMAP R5 five-kind set); empty needle = all text-like rows; time narrowing (`sinceUs`) works in vague mode as in exact mode.
- Exact `Page`/`SearchCount` AND semantics unchanged.
- Verification: full headless `tests/run_tests.ps1` ALL_PASS (12 tests; new `tests/t_search_vague.ahk` 17/17); independent review PASS round 2 (one blocker claim refuted on cited lines; minors accepted follow-ups: `'list'` omission intentional, redundant `>=3`/`=4` checks harmless). Synthetic data only; app stayed unarmed; no window suite run.
- NOT done / next: (1) picker toggle NOT wired — `picker.ahk` still only exact `SearchCount`/`Page`; wiring toggle needs owner approval + focus-stealing window suite verification. (2) True semantic/embedding recall (ROADMAP layer 3) still outstanding: needs owner spike against own remembered items; lexical stand-in returns nothing for synonym-only queries.

## 2026-12-15 — vague search `list` kind + picker any-word toggle + similar (trigram) search

- Commits: `f92c68f` vague search includes `list` kind (pure text 3+ lines; images only excluded kind for ""/"all"); `3d50163` picker session-only `Any-word search` checkbox (default off = exact, on = any-word ranked), headless test t_picker_vague (18 checks, hidden _Build, never Show); `64edf9e` model-free similar search beginning step: character-trigram IDF-cosine in modules/cards.ahk (SearchCountSimilar/PageSimilar, 2000-row pool bound disclosed in comment, Turkish fold via Chr() codes), tests t_search_similar (16 checks EN+TR) + t_measure_similar probe.
- Gates: full headless suite ALL_PASS 14/14 (t_search_vague 21, t_picker_vague 18, t_search_similar 16; zero failures); clipboard.ahk /validate clean; independent reviewer PASS (2 initial claims refuted on-disk results evidence; duplicate-comment + pool-disclosure fixes landed).
- Memory (whole AHK process, WorkingSetPrivate by PID via Win32_PerfFormattedData_PerfProc_Process, tests/t_measure_similar.ahk): empty schema 3.04 MiB; 20,000 seeded rows + similar/vague/exact queries run 6.77 MiB; delta +3.73 MiB. Model-free beginning step adds ~0 model footprint vs embedding route estimate (e5-small int8 ~113 MiB weights + ~22 MB tokenizer + ORT runtime, whole tree ~160-210 MB) — embedding spike still pending owner remembered-items quality test (D40 protocol), not started.
- Still unverified (do not claim): focus-stealing window suite (needs owner approval), real armed launch / real clipboard / real paste / masked PIN at real launch, picker UI similar mode (API only so far).

## 2026-12-15 — picker typo/suffix-tolerant mode + embedding spike

- Commit `189059b`: picker third mode: checkbox labelled exactly "Typo/suffix-tolerant search" (session-only, default off; similar > any-word > exact precedence; checking similar clears vague and vice-versa; tab counts unchanged via `Cards.Counts`). Exact and any-word modes preserved. Layout: search w400, time x420 w140, vague x570 w150, similar x730 w240. Headless `tests/t_picker_similar.ahk` 30/30 (hidden `_Build`, never Show/Open): label/defaults, exact regression, vague preserved, mutual exclusion, similar order == direct `Cards.PageSimilar`, Turkish row found, LIST row contains+first in similar, IMAGE metadata: similar kind=image finds image source_app "mspaint" (total 1), exact All still finds image metadata, similar empty excludes image but includes list. Full headless suite 15/15 ALL_PASS (incl `t_picker_vague` 18, `t_search_similar` 16). Picker slice verified by orchestrator line inspection + suite; no separate reviewer round for picker.
- Commit `38ceed7`: embedding spike (`experiments/embedding_spike/run_spike.py` + `RESULTS.md`, reviewer PASS provenance/design disclosures amended in): `paraphrase-multilingual-MiniLM-L12-v2` quint8_avx2 int8 (118,453,870 B) chosen because CPU (Ryzen 5 5600) AVX2, no AVX512 (e5-small int8 upstream AVX512-VNNI only); Python 3.11.3 sidecar, onnxruntime 1.31.0, tokenizers local pylibs. WHOLE PROCESS TREE WorkingSetPrivate (root+child, by PID): idle interpreter 9.30 MiB → model-loaded idle 409.67 MiB → after encoding 320 corpus+88 queries 440.04 MiB. Quality on synthetic templated 320 items/80 queries hit@10: en_syn embedding 0.90 vs trigram 0.65/vague 0.40/exact 0; cross-lingual 0.90 vs trigram 0.15; tr_morph tie embedding=trigram=1.00; en_exact 1.00 all (query reuses item sentence by design). Single-query median 2.632 ms (measured run). Verdict: Python-sidecar FAILS ~150-200 MB budget by >2x (earlier 160-210 MB unmeasured estimate); STOP, no embedding shipped. Future in-process ORT via AHK DllCall unproven + D40 owner-items gate still pending. Model files (121.6 MB) + pylibs (36.7 MB) + logs/results stay gitignored/local only.
- Still unverified (do not claim): focus-stealing window suite (needs owner "ready"); picker typo mode visually/on-screen (headless hidden `_Build` only so far); real armed launch, real clipboard, real paste, masked PIN at real launch.

## 2026-12-15 — lower-memory meaning-search investigation

- Commit `beb5bf3`: lower-memory meaning-search investigation (`experiments/embedding_spike/CANDIDATES.md` + `run_candidate.py`); reviewer PASS; mechanism label corrected to "(inferred, not measured)".
- Measured whole-tree private WS including the app (AHK modules-loaded idle alone: 6,213,632 B / 5.93 MiB): A = multilingual MiniLM dynamic-quint8 lean, loaded 414.02 MiB / during-query max 433.68 MiB; B = same model static-int8 QDQ lean, 411.73 / 439.57 MiB. Lean session settings (1 thread / sequential / kSameAsRequested / no memory pattern) did not materially change results versus default.
- Load-on-demand: hidden idle is app-only 5.93 MiB; cold spawn ~2.1 s (A) / ~1.4 s (C), but FULL query-time peak exceeds the unchanged ~150-200 MB target by >2x the loaded phase. C = all-MiniLM-L6-v2 int8 ENGLISH ONLY lean: loaded 74.64 MiB; during-query max ~161 MiB including app; encoded idle including app ~160.9 MiB; warm single-query median 17.170 ms (1 thread). Synthetic quality hit@10, n=20/slice: C en_syn 1.00, tr_morph 0.70, cross 0.05; A/B en_syn 0.90/0.95, tr_morph 1.00, cross 0.90.
- Dead ends: q4 ONNX 397-399 MB (embeddings remain fp32); GGUF has no BERT path in llama.cpp; no multilingual model under 118M parameters; no published truncated multilingual MiniLM. Int8-gather graph surgery is unmeasured (~225 MB optimistic floor estimate). Owner decision pending: keep the shipped typo/suffix search only (not meaning search), choose English-only mode, accept a temporary >budget peak via an explicit target change, or pursue graph surgery. Nothing shipped/integrated; production files untouched; models, pylibs, and `results_*` remain local and gitignored.
- Still unverified (do not claim): focus-stealing window suite (needs owner "ready"); picker typo mode visually/on-screen; real armed launch, real clipboard, real paste, masked PIN at real launch; D40 owner-items quality gate for any meaning search.

## 2026-12-15 — Bekko static-embedding experiment

- Commit `f871ea1`: Bekko static-embedding experiment (`experiments/embedding_spike/BEKKO.md` + `run_bekko.py`; reviewer PASS round 1 and round 2). Model: `hotchpotch/bekko-static-embedding-v1` pinned revision `c18167b8f244c1bc6de21ce9b710bac8a29c4615`, `onnx/model_int8_dim256.onnx` (52,000,965 B only, not full-size); StaticEmbedding token lookup + mean pooling inside ONNX, output `sentence_embedding [batch,256]`; WordPiece vocab 200,000; NO repository code downloaded/executed; all inference local, no cloud. `run_bekko.py` copies `run_candidate.py` differing only in 3 defaults (bekko model/tokenizer/out-dir `results_bekko256`) + 1 blank line; drift risk noted.
- Measured whole-tree private WS incl app (app alone 6,213,632 B / 5.93 MiB): baseline 9.43 MiB, loaded idle 109.88 (115.81 incl app), during query-loop max 110.17 (116.10 incl app, recomputed from MiB — byte samples not retained, do not restate as byte-measured), encoded idle 114.75 (120.67 incl app). FITS the unchanged ~150-200 MB budget at every phase. Timing: cold spawn-to-ready ~1.4 s, session_create 0.032528 s, warm single-query median 0.089 ms, corpus 320 encode 0.006270 s (lean 1-thread).
- Quality hit@10 n=20/slice synthetic 320-item corpus: en_exact 1.00, en_syn 1.00, tr_morph 1.00, cross 0.55 (hit@5 0.40, hit@20 0.75). Hard-negative max cosine 0.388911. vs MiniLM A/B cross 0.90 @434-440 MiB (over budget), English-only L6 cross 0.05, shipped typo/suffix trigram (NOT meaning search) cross 0.15.
- Process note: two CODER attempts to write `BEKKO.md` dropped short words from the prose; orchestrator rewrote the report file directly and verified it; numbers unchanged, reviewer round 2 PASS on the rewritten text.
- Memory byte samples for all candidates + app idle remain orchestrator-measured; no sampling artifact in repo (reviewer unverified note).
- NOT shipped, no production changes, owner approval withheld; decision pending: run D40 owner-items quality gate, stop, or other direction. No custom memory surgery started.
- Still unverified (do not claim): focus-stealing window suite (needs owner ready), picker typo mode on-screen, real armed launch/clipboard/paste/PIN, D40 owner-items quality gate for any meaning search.

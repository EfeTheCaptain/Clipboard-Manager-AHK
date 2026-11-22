# Status

Where Stage 0 stands. Measured numbers only; nothing here is estimated.

Last updated: 22 November 2026 - T5 final numbers are now the English word corpus (earlier hex and one-token runs superseded); T9 and T11 in progress; T4, T10, T12 and Delete complete; FTS5 secure-delete verified.

---

## Why the code is not in this repository yet

The harness is not close to its final shape. Versioning it now would record a
series of intermediate debugging states (the folder currently holds about 250
throwaway scripts from that process) and bury the useful history. What is
worth keeping today is the reasoning, which is what this repository holds.

When the harness code stabilises, the ignore-everything rule at the top of
`.gitignore` gets removed and the real files get tracked.

---

## Environment (for the report's environment block)

| Item | Value |
|---|---|
| AHK | v2.0.26, `C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe` |
| SQLite | `sqlite3.dll` 3.50.4 x64 |
| OS | Windows 11 IoT Enterprise LTSC 2024, build 26100 |
| QPC | 10 000 000 Hz, 100 ns resolution |
| Clipboard history | `HKCU` setting = 0 (off) |
| Folder on OneDrive | No |
| Displays | 2560×1440 and 1920×1200, 96 DPI both |

---

## T1 — capture and sequence analysis: COMPLETE

| Source | Copies | seq advance | events/copy | Handler µs (med) | Worker µs (min / med / max) |
|---|---|---|---|---|---|
| Notepad3 | 19 | 5, constant | 1 | 56.0 | 247.4 / 379.8 / 2 022.7 |
| Brave | 14 | 8, constant | 1 | 48 | 368 / 607 / 1 440 |
| OpenCode | 20 | 7–8 | 1 | 36 | 309 / 756 / 2 095 |
| Explorer | 22 + 27 | 12–18 / 14 | 1 | 56 / 59 | 1 953 / 2 078 (combined median) / 31 557 |
| PowerShell `Set-Clipboard` | 6 | 9–12 | 1 | 49 | 214 / 669 / 966 |
| Google Sheets in Brave (Chromium path, substitute — not Excel) | 19 | 9, constant | 1 | 54 | 630 / 3 885 / 6 635 |
| Photoshop 2026 | — | skipped by owner request — install location `F:\Adobe\Adobe Photoshop 2026`, not launched | | | |
| Microsoft Excel | — | not installed | | | |

**Findings worth carrying forward.**

- One copy produced exactly one event in all 81+ rows. No missed copies at
  human speed, and source attribution by owner window was correct every time
  except one copy where Windows reported no owner at all.
- Sequence advance is a property of the application, not a constant. A fixed
  expected delta in product code would be a bug.
- Explorer publishes 11–13 formats per file copy and advertises
  `FileContents` without a handle. File bytes must come from the path in
  `CF_HDROP`. `CF_HDROP` was present in 22/22 file copies.
- Google Sheets produced large `HTML Format` (up to 68 KB) plus
  `Chromium Web Custom MIME Data Format` (up to 64 KB), giving the heaviest
  worker times of any source: median 3.9 ms, max 6.6 ms. Still inside budget,
  thinnest margin after Explorer.
- **One unexplained outlier.** Explorer row `seq=899` took 31 557 µs with the
  same format count and payload size as rows costing 1 752 µs. A repeat run of
  27 identical single-file copies did not reproduce it (max 5 486 µs). Recorded
  as a 1-in-40 excursion with no proven cause, not as resolved.
- Chart copy in Sheets produced no image format. Recorded as **not exercised**,
  not as a negative result.

---

## T2 — missed-copy test: COMPLETE

1 950 copies across 32 runs (five runs per gap), emitter and watcher as
separate processes.

| gap | runs | copies | notifications | seen-immediately | by-other-fire | final-only | never-seen |
|---|---|---|---|---|---|---|---|
| 10 ms | 5 | 250 | 250 | 40 | 202 | 0 | **8 (3.2%)** |
| 20 ms | 5 | 250 | 250 | 250 | 0 | 0 | 0 |
| 30 ms | 5 | 250 | 250 | 250 | 0 | 0 | 0 |
| 50 ms | 6 | 300 | 300 | 300 | 0 | 0 | 0 |
| 100 ms | 5 | 250 | 250 | 250 | 0 | 0 | 0 |
| 200 ms | 5 | 250 | 250 | 250 | 0 | 0 | 0 |
| 500 ms | 5 | 250 | 250 | 250 | 0 | 0 | 0 |

**The boundary is between 10 and 20 ms, and it is not a notification
boundary.** At 10 ms Windows delivered 50 notifications for 50 writes in every
single run. Nothing was dropped by Windows and nothing was discarded by the
watcher. The clipboard advanced faster than the reader could read: a read
returned a later write's content, and the intermediate write was never
observed. That is content expiry, not event loss.

Evidence: 202 of 250 were "seen by a different fire" at 10 ms and none were
at 20 ms. Latency median is 3.9–5.1 ms at 10 ms versus 0.43–0.46 ms at 20 ms,
because the handler is queueing behind the reader. First read of each burst
costs 425–901 µs against a steady-state median of 29–64 µs.

Per-run loss at 10 ms: 2, 2, 1, 1, 2 of 50. It never lost more than 2.

**Coalescing diagnostic** (100 writes back to back, average interval 7.00 ms):
Windows delivered 50 notifications for 100 writes. Of the 100 writes, 89 were
observed by the immediate re-read and 11 were never observed by any read. The
re-read is what keeps the capture rate at 89%; without it, all 89 would have
been lost.

**Two harness faults found and fixed during T2** — see F10 and F11. The
second one is worth noting: the "fixed" emitter spun for the last 25 ms, which
for any gap at or below 30 ms means spinning for the whole gap. It was caught
by reading the code path before running the short-gap test, not by luck.

**Two tooling traps** — F26 (a `powershell -File` argument list merged into
one number, turning a 2-minute run into an 85-minute one) and F27 (the
machine's comma decimal separator silently corrupting a comma separated
summary). All figures above were recomputed from raw logs by
`stage0_t2_analyze.ps1` with an invariant decimal separator.

---

## T5 - SQLite: COMPLETE (final: English word corpus)

Library and patched wrapper verified by a full round trip. SQLite 3.50.4, FTS5
enabled, 64-bit. The numbers below come from `stage0_t5_words.ahk` and
`stage0_t5_words_report.txt`; the same aggregates are in `docs/ROADMAP.md` 5.2.

Correction record: this section has now held three different datasets, so the
chain is recorded rather than deleted.

- First version: text the tokenizer read as one token per row, so index cost was
  invented (F55).
- Second version: random hex fragments, 362 tokens per row at 50k. That was an
  upper bound on index size with a vocabulary no real history has. Superseded;
  kept only as comparison in `stage0_t5_rerun_report.txt`.
- This version: an English word corpus, 191 distinct words, 959 tokens per row at
  50k (47.9 M token instances). The vocabulary is far smaller than real prose, so
  this corpus is optimistic about index size while carrying many more token
  instances per row than hex text. The truth for a real history lies between this
  dataset and the hex one.

Data: 60% about 200 B, 25% 2-10 KB, 10% 20-100 KB, 5% link-shaped. Mean row
4 649 bytes; 221.7 MB of text in 50 000 rows.

| Measurement | 5 000 rows | 20 000 rows | 50 000 rows |
|---|---|---|---|
| Text stored | 24.4 MB | 91.6 MB | 221.7 MB |
| Database file (main + WAL) | 70.2 MB | 242.9 MB | 563.1 MB |
| Bulk load, one transaction | 751 ms | 2 984 ms | 7 441 ms |
| FTS5 rebuild | 234 ms | 1 127 ms | 2 978 ms |
| 84 KB insert, index trigger on: median | 2 155 us | 1 984 us | 2 022 us |
| same: min / max | not recorded / 31.1 ms | not recorded / 34.9 ms | 1 840.2 us / 23.1 ms |
| same: inserts over the 15 ms budget | 1 of 100 | 4 of 100 | 5 of 100 |
| Two-word AND: median (rows matched) | 545 us (2 338) | 587 us (9 058) | 579 us (22 902) |
| One-char prefix: median (rows matched) | 12.4 ms (4 970) | 43.1 ms (19 498) | 67.5 ms (46 816) |
| same: samples over the 15 ms capture budget | 0 of 20 | 20 of 20 | 20 of 20 |

**The 84 KB insert is stable on this corpus.** The benchmark's largest item is
84 018 bytes; its own log labels the step "100 KB insert". Medians of 2.0 ms with
a tail to 31-35 ms reproduce the real shape: 1 to 5 inserts in 100 exceed the
15 ms capture budget, so FTS indexing of a large item cannot be assumed to fit on
the capture thread. The 4.3-13.8 ms swing measured on the hex corpus did not
reproduce. Ordinary small items were not re-measured on this corpus; the hex
figure for a roughly 200 B item was 0.95-1.04 ms.

**Search: two words fit, one character does not fit the capture budget but does
fit the spec.** Two most-frequent terms ANDed answer in 0.55-0.59 ms at every
size, with a 50k maximum of 0.98 ms.
A one-character prefix costs 12.4 / 43.1 / 67.5 ms median and exceeded 15 ms in
20 of 20 samples at every size, with a 50k maximum of 68.9 ms. Correction of a
framing error in the earlier version of this table: the 15 ms figure is the
capture budget, not a search budget. Spec section 6 line 107 asks for "Search
result after you stop typing: under 100 ms", and 67.5 ms median with a 68.9 ms
maximum meets that line at 50 000 rows. The open question is headroom at larger
histories, not the pass line. A `prefix='1'` index would cut this to
microseconds at roughly +4% disk and +7% insert cost (measured on the hex corpus,
not decided). The earlier "0.71 ms to 2.55 ms" figure came from the hex corpus
and is superseded.

**Privacy finding.** Deleted text was searched for in the raw bytes of the
database and its log:

- Before a checkpoint the text is **always** in `<db>-wal`, in every
  configuration, including `secure_delete=ON`.
- `secure_delete=ON` alone is not enough for the FTS5 index: the token stays in
  the index pages. Measured on a 24 KB probe database, the deleted token was
  found twice in the file with FTS5 `secure-delete` left at its default.
- With FTS5 `secure-delete=1` set, the same probe found the token zero times.
  MATCH correctness is unaffected: deleted tokens return no rows either way,
  live rows still match. The earlier "secure-delete breaks MATCH" claim is
  false on 3.50.4 (see F56).
- The option is accepted both as a CREATE option and as the runtime command
  `INSERT INTO t(t, rank) VALUES('secure-delete',1)`; the documentation
  describes only the second form.

**Space.** `auto_vacuum=NONE` never shrinks (18.5 MB stayed 18.5 MB after
deleting 1000 of 4000 rows). `auto_vacuum=INCREMENTAL` shrank at the delete
plus checkpoint with no `incremental_vacuum` call needed. A full VACUUM also
works. The plan's "nearly one-way" note is wrong here: the mode is reversible,
at the cost of a full VACUUM each way.

**Turkish search.** `unicode61 remove_diacritics 2` matched 16 of 18 query
cells; the two failures are both the dotless i, which no diacritic rule can
fold to a dotted i. Trigram matched 8 of 18, costs 2.3x the disk, and silently
returns **zero rows** for a one-character prefix query instead of failing.

**Tooling cost.** The wrapper's `Exec` is unusable for large inserts (10 KB did
not return in 170 s - see F28); `stage0_lib/prepared.ahk` provides prepared
statements against the same DLL. The rerun above uses `Exec` only for generated
bulk inserts, which it handles.

---

## T4, T4b, Delete, T12, T10 - COMPLETE, in short

These were finished after this file was first written; each line names the
artifact that holds the evidence.

| Task | File | Result |
|---|---|---|
| T4 images | `stage0_t4.ahk` | 9 of 9 fixtures round-tripped with alpha intact (source alpha equals saved alpha); 512x512 saved at 15 973-48 432 bytes, 64x64 and 70x70 at 1 427-2 360 bytes |
| T4b scripted | `stage0_t4b.ahk` | 3 of 3: byte-exact HTML round trip; a 1.2 MB page read and scanned in 1 853 us; a fragment with only `<tr>`/`<td>` rows is still classified as a table |
| T4b manual | owner, 20 November 2026 | A Wikipedia table pasted from Chrome into Google Sheets arrived almost instantly; the same table into Google Docs (75 pages) took about a second and stayed a table; 3x8 and 5x209 tab-separated blocks split into cells correctly; merged cells not confirmed on the large table |
| Delete | `stage0_delete.ahk` | 3 of 3: normal delete clears the card then removes the file; a file with no card is swept; a missing file does not break the card delete |
| T12 single instance | `stage0_t12.ahk` | 4 of 4: mutex created, second instance gets ERROR_ALREADY_EXISTS (183), mutex released, recreated |
| T10 watchdog | `stage0_t10.ahk` | 2 of 2 in-process plus a control: `throw Error("test")` from a timer is caught by `OnError` with message `test`, and the script keeps running (the checker timer fires 350 ms later and the process exits 0). Control with no handler: the script stops at the throw, writes nothing further and never reaches its summary |

Two things about T10 worth keeping. The throw is deferred to a timer because a
top-level unprotected throw ends the auto-execute thread before any assertion
can run; the expression under test is still `throw Error("test")`. And a
warning dialog blocks a script before its first line while `/ErrorStdOut` only
redirects syntax errors, so the test file carries `#Warn All, Off` with a
comment - see F53.

## T6 — hashing: COMPLETE

File `stage0_t6_compare.ahk`; numbers in `stage0_plan.md` under T6 and
`stage0_t6_compare_results.csv`.

BCrypt one-call `BCryptHash` verified against 3 published known-answer vectors
and, more importantly, against a hand-written AutoHotkey SHA-256 on 20 random
buffer lengths: **20 of 20 identical**. Timing was withheld until that passed,
because a table of timings for a hash that computes the wrong digest is worse
than no table.

| size | BCrypt median | custom AHK median | ratio |
|---|---|---|---|
| 1 KB | 4.7 µs | 3.95 ms | 841× |
| 4 KB | 5.5 µs | **15.04 ms** | 2 734× |
| 16 KB | 13.5 µs | 60.12 ms | 4 453× |
| 100 KB | 48.3 µs | 369.4 ms | 7 647× |
| 1 MB | 460.4 µs | 3 839.6 ms | 8 340× |
| 10 MB | 4.63 ms | not measured | — |
| 50 MB | 23.34 ms | not measured | — |

**Decisions:** use BCryptHash — the margin is two to three orders of magnitude.
A hand-written hash fits only for very small text, and at 4 KB it already
exceeds the whole capture budget.

**Hard constraint discovered:** hashing 50 MB takes about 23 ms even natively,
which cannot fit inside a 15 ms budget. Hashing must be capped near 30 MB or
moved off the capture path.

**Defect found in this test and fixed:** hex conversion inside the timed region
inflated a 1 KB hash from 4.7 µs to 21.9 µs. Timings now wrap the hash call
alone.

---

## T7 - window, hotkey, deletion cost: COMPLETE

Three measurements, all in `stage0_t7_checkpoint_findings.txt` and
`stage0_t7_findings.txt`.

| Measurement | Result |
|---|---|
| Delete one row + checkpoint, privacy settings, 50k rows | 7.13 ms median, **16.58 ms worst** |
| Same, FTS `secure-delete` left at default | 3.25 ms median, 3.86 ms worst |
| Checkpoint with an empty log | 0.126–0.132 ms median |
| `RegisterHotKey` Win+V | **registers** (GetLastError 0) — history is off on this machine |
| `RegisterHotKey` Win+Alt+V | registers |
| Key press → window visible, 40 presses | 18.2–18.9 ms median, 36 ms worst (pass line 200 ms) |
| Hotkey with Notepad3 / conhost focused | 5 of 5 each, 18.2 / 15.7 ms median |
| Per-monitor DPI request | **refused**, GetLastError 5; process stays system-aware |
| `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)` | accepted (return 1); not proven against a recorder |

**Deletion policy is now decided by measurement, not preference:** a
synchronous checkpoint after every delete is affordable at 7.1 ms median, so
deletion does not need batching and text does not need to sit in the log. The
tail does not fit — 16.6 ms worst case — so the secure delete is not safe to
assume on the UI thread.

**A 158–166 ms outlier was investigated, not explained away:** it was the first
write to a freshly copied 437 MB file, disappeared when moved into an untimed
warm-up, and is a file-system first-write stall rather than checkpoint cost.

Open from this task: registration with clipboard history enabled, a
non-100%-scaling monitor, a real screen recorder, Task Manager focus, and the
Turkish-keyboard hotkey test.

---

## T8 - pick and paste: COMPLETE, with one untested branch

File `stage0_t8_paste.ahk`; numbers in `stage0_t8_findings.txt`.

| Check | Result |
|---|---|
| Decision function, 6 synthetic cases | 6 of 6 correct |
| 20 pastes into Notepad3 | **20 of 20 verified in the document** |
| Full path: hotkey → Enter → paste | **10 of 10 verified**, 23.3 ms median (pass line 100 ms) |
| Focus stolen during the wait | 5 of 5 `refused_focus`, **0 `SendInput` calls** |
| No recorded target | `refused_no_target`, 0 calls |
| Elevated target | **not tested for real** — the harness is itself elevated (RID 0x2000) |

`SendInput`'s return value is not used as evidence anywhere; success means the
token was found in the target's own document, and each iteration uses a unique
token so a match cannot come from an earlier paste.

**Two implementation constraints found the hard way**, both recorded in FIXES:

- Find a window by **frame class**, not by executable name. Notepad3 owns a
  top-level `CallTip` window (`ACallTip`) that `WinExist("ahk_exe ...")` returns
  first; it cannot take focus, so every keystroke went nowhere. Two runs were
  spent blaming the paste code for a window-lookup bug.
- Read the target with a **timeout**. `ControlGetText` on the Scintilla editor
  blocked for over three minutes; `SendMessageTimeoutW(WM_GETTEXT, 200 ms)`
  returns "did not answer" instead.

The `refused_elevated` branch is proven by the decision rule but **not** by the
operating system, and must not be reported as a pass.

---

## Shared library state

| File | Executed by a test? | State |
|---|---|---|
| `stage0_lib/SQLite.ahk` + `prepared.ahk` | yes, T5 and T7 | used for every measurement |
| `stage0_lib/hash.ahk` | yes, `stage0_probe_normalize2.ahk` | **was unusable** — four defects (F39). Now: known-answer vectors PASS, CRLF/LF fingerprints equal, indentation changes the digest, UTF-8 byte counts correct |
| `stage0_lib/utils.ahk` | yes, `stage0_probe_utils.ahk` | **did not load at all**, then six functions failed at runtime (F40, F41). Now smoke-tested end to end: QPC, EnvInfo including both real monitors, ClipFmt names, RingBuffer wraparound, ProcInfo, SingleInstance, Heartbeat, argument helpers |
| `stage0_lib/capture.ahk`, `database.ahk`, `window.ahk`, `client.ahk`, `utils2.ahk`, `watchdog.ahk`, `crash.ahk` | **no** | written early, never executed |

`hash.ahk` was the file duplicate detection depends on, and it would have thrown
on the first copy the product ever saw. `utils.ahk` was worse: it did not
compile, and it is included by the capture, database and window libraries — so
T3 and T4 would have failed on the first run with a parse error rather than a
result.

Every remaining unexecuted library gets a smoke test before a task depends on
it, not after. This is now the standing rule, not a one-off.

---

## Stored form (Tidy converter): BUILT, TESTED, ACCEPTANCE-TESTED

The owner's requirement is that a pasted item carries no bold, no colour and no
clickable links, but keeps tables as tables and keeps bullets and numbering.
D31 records the decision. `parked/tidy.ahk` implements it (archived, not in v1).

| What | Result |
|---|---|
| Reads markup without any Windows HTML component | yes - the Windows parser executes script and can freeze the process (F42) |
| Unit tests, 12 fixed documents | 12 of 12 pass |
| Real paste into a real browser | PASS: 1 table, 3 rows, 8 cells, 1 bulleted list, 1 numbered list, 4 items |
| Styling or clickable link surviving that paste | none |
| Bracketed link address surviving that paste | yes |
| Conversion time, 6.5 KB page | 1.8 - 2.1 ms |
| Conversion time, 200-row table | 4.9 - 5.0 ms |
| Desktop word processor paste | **not tested - none installed on this machine** |
| Round trip back into an editor | not tested |

Evidence: `parked/stage0_tidy_findings.txt`, `parked/stage0_tidy_test.txt`,
`parked/stage0_tidy_paste.txt`.

All of these now live in `parked/`; their `#Include` lines still point at `%A_ScriptDir%\stage0_lib\`, so they do not run from `parked/` without that path being fixed. They are archived, not runnable, and that is intentional.

---

## T3 - format survey: Chromium and Firefox-lineage both measured

Two engines, because one proves nothing about the other.

| | Brave / Chromium | Waterfox / Firefox-lineage |
|---|---|---|
| formats published | 7 | **11** |
| HTML representations | one (`HTML Format`) | **two** (`HTML Format` + `text/html`) |
| private formats | 2 (RFH token, source URL) | **5** (DataObject, htmlcontext, htmlinfo, url-priv, Ole Private Data) |
| byte-stable across repeats | yes, x4 including tab switch | yes, x3 including page reload |
| relative links rewritten by browser | no | yes, to a local-file address |
| copies recorded | 4 Brave + 1 OpenCode | 3 |

Decision D32 changed the storage rule as a result: the Windows standard HTML is
kept, `text/html` is only a fallback, never both.

**Two converter defects were found only by real Firefox markup** (F48), after the
converter had already passed every synthetic test. Both fixed; 12 of 12 synthetic
tests and the browser paste test re-run and still pass.

**The first real-page run failed and was not a measurement.** The logger died on
the Wikipedia page with `0xc0000374` (heap corruption) and captured nothing. The
cause was a one-byte overflow in the shared hash helper, not in the clipboard
reading: `StrPut` writes a terminating null, and the buffer had no room for it
(F50). Fixed, and the logger then read synthetic 4 MB and 16 MB pages without
incident. The three copies still have to be taken again; until then there is no
real-page evidence for Waterfox.

**Not yet covered:** a real web page in Waterfox (only a local file), dragging a
selection across table cells, and the remaining T3 sources - Explorer, Notepad3,
MS Paint, an image copy, and a source application that exits immediately.

### Real-page run, first usable data

Three copies of `https://en.wikipedia.org/wiki/Firefox`, each after a reload that
was allowed to finish. 11 formats every time, ~1.2 MB of markup.

| | copy 1 | copy 2 | copy 3 |
|---|---|---|---|
| plain text chars | 129 816 | 129 816 | 129 816 |
| text fingerprint | identical to 2 and 3 | | |
| markup bytes | 1 202 401 | 1 202 401 | 1 202 401 |
| markup fingerprint | `7d33ae5a…` | `7d33ae5a…` | `b0098dbf…` |
| tag counts | same | same | same |
| link kinds | same | same | same |

- **Relative links are resolved.** 2 862 links: 2 009 already absolute to
  `en.wikipedia.org`, 2 785 `https:` overall, 59 `http:`, 2 left relative, 1 other.
  The `file:///` rewriting seen on a local file does not happen on a real address,
  which settles D33: a browser's own text is kept as published.
- **Two HTML representations again** (`HTML Format` + `text/html`), so D32 holds
  on a real page, not just a local file.
- **Text is byte-identical across all three copies.** That is the important one:
  repeated copying of the same page produces the same content.
- **One of the three copies had different markup** with identical text, identical
  tag counts and identical link kinds. The difference therefore sits in attribute
  values, which the converter discards - so it cannot create a second entry. Not
  yet proven by conversion, because the survey records fingerprints only.

An earlier run of the same page produced shrinking sizes: markup 720 962 →
533 511 → 497 166 bytes, text 81 775 → 81 668 → 81 659 characters. That run
copied while the page was still loading. Once loading was allowed to finish, the
size was steady at 1.2 MB. The "unstable" result was a timing artifact of the
test, not a property of the page.


Evidence: `stage0_waterfox_findings.txt`, `stage0_waterfox_realpage_findings.txt`,
`stage0_wf_realpage_pass1.csv`, `stage0_wf_realpage_pass1.txt`,
`stage0_waterfox_converted.txt`.

---

## Not started

Task numbers follow `stage0_plan.md`. An earlier version of this table used a
different numbering for T7 and T8; it was wrong and is corrected here.

| Task | What it covers |
|---|---|
| T3 | Format survey - **Chromium and Firefox-lineage measured**; remaining sources: Explorer, Notepad3, MS Paint, an image copy, and a source application that exits immediately; a real web page in Waterfox rather than a local file |
| T9 | Memory and freezes: in progress, storage harness only. Window memory belongs to Gate C. The old `2 GB cleanup path` line is withdrawn: R6 is no cap and no cleanup, so there is no cleanup path to measure. |
| T11 | Crash safety and WER interaction: in progress |
| Report | `stage0_report.txt` is stale and is being rewritten in this pass; never send the 17 November version to anyone. |

---

## Open questions for the product

These came out of measurement and are not decided yet:

1. **What happens below ~20 ms?** Windows coalesces and content expires before
   it can be read. Content loss at 10 ms is 3.2% (8 of 250), measured with a
   reader whose first read costs up to 0.9 ms. Must the product keep a
   re-read loop running, or is a defined loss rate acceptable? The answer
   depends on how fast the read path can be made, because the boundary is set
   by read cost, not by the notification path.
2. **Where does hashing live? — narrowed by T6.** BCrypt does 1 MB in 0.46 ms
   and 10 MB in 4.63 ms, so ordinary text is not a problem. At 50 MB it is
   23.3 ms, which cannot fit the 15 ms budget. Open: cap the item, or hash
   after it is visible? A cap is now the cheaper option, because measured cost
   is linear and the boundary sits between 10 and 50 MB.
3. **What is the source application when Windows reports no owner?** Accept
   the foreground fallback, or leave the item unattributed?
4. **Explorer's 31.6 ms excursion.** Unproven cause. Is a rare 30 ms capture
   acceptable, or does the design need a hard timeout with a degraded row?
5. **Licence provenance.** The MIT text is now vendored, but the copyright
   year and upstream commit are unrecorded. Both must be established from
   upstream before redistribution. ImagePut is not vendored at all yet.
6. **Should the first keystroke use an FTS5 prefix index?** Without one, a
   one-character search at 50k rows costs 67.5 ms median with a 68.9 ms
   maximum: over the 15 ms capture budget, but inside the 100 ms search line in
   spec section 6. With `prefix='1'` it costs 55.6 µs, for +4.2% disk and
   +6.9% insert cost. Measured, not decided.
7. **Is deletion allowed to cost a checkpoint? — ANSWERED by T7, yes.** A
   synchronous checkpoint after one delete costs 2.25 ms median (4.37 ms worst)
   on top of the delete, 7.13 ms total with the full privacy settings. That is
   affordable, so deletion does not need batching and text does not need to
   stay in the log. What remains open is only the tail: 16.58 ms worst case
   exceeds the 15 ms budget, so the secure delete must not be assumed to fit on
   the UI thread.
8. **Turkish dotless i. — DECIDED, with a correction to the premise.** Folding
   U+0131 and U+0130 to `i` on the *insert* side alone measured **17 of 18**,
   not 18 of 18; folding on insert *and* on the query reaches 18 of 18. The
   specification now requires both sides. Folding removes the distinction
   between `i` and `ı` in search (display is unaffected), which is accepted.
9. **Which index prefix limit should ship?** A 4 KB limit is a correctness
   limit, not a tuning limit: with it, a marker at character 6144 was found 0 of
   5000 times, and with 8 KB, 5000 of 5000. 8 KB cost +6.1% disk and +20.6%
   index-write time on dense 12 KB rows; no limit costs in proportion to how
   much long content the history holds. A product question, not a measurement
   one.
10. **When does conversion happen? - NEW, needs a decision.** Conversion of
   100 KB of markup takes 249 ms and 400 KB takes 3.0 s, measured on this
   machine after the two fixes in F51 and F52. A real Wikipedia article
   (1.2 MB) did not finish inside four minutes before those fixes; after them it
   is still seconds of work. The capture budget is 15 ms, so conversion cannot
   happen while the user is copying. Three shapes are possible: store the raw
   bytes at capture and convert when the item is pasted; convert in the
   background and let the item appear a moment later; or show large items as
   plain text only. This changes observable behaviour, so it needs a decision
   rather than a measurement.
11. **Does a second copy of a large page become a second entry?** Three copies
   of one article had identical text and identical markup except one, which
   differed in a way that survived hashing but not tag counting or link kinds.
   The best guess is attribute values, which the stored form discards - but the
   survey records fingerprints only, so the claim "one entry, not two" is not
   yet measured on a page that large.

---

## Outside review round - 20 November 2026

Five independent reviews of the plan packet were received and processed. The
findings and every decision taken from them are recorded in `docs/ROADMAP.md`
section 17 and `docs/DECISIONS.md` D39 to D46. Summary of what changed:

| Item | Before | Now |
|---|---|---|
| Embedding storage | nullable vector column with model name and dimension | versioned embedding table, D39 |
| Gate B | 20 items, hit in first few hundred | 50 items, blind queries, FTS baseline, recall at 10/20/50, D40 |
| Vector search | sqlite-vec extension | brute-force cosine in the sidecar, D41 |
| Capture metadata | content only | source app, window title, domain; burst grouping, D42 |
| Memory gate | per component | total process tree, idle / after scroll / after an hour, D43 |
| Describe-search UI | separate mode | keyword plus labelled semantic section, no silent takeover, D44 |
| Long items | assumed to fit | chunked with parent mapping, D45 |
| Images | unspecified | thumbnail in row, full size in OS viewer, D46 |

Corrections to claims previously made in this project, recorded in ROADMAP 17.2:
model name and dimension are not enough to identify an embedding space; a hit at
rank 250 is not a pass; a native ListView can draw 32-pixel thumbnails; and this
plan is not one language either.

### New open decisions

1. Images in describe-search. CLOSED 20 November 2026: declared text-only, see D47.
   No OCR, no captioning, no second pipeline.
2. Window title capture versus spec line 26. WITHDRAWN: this was my own error, not
   an open decision. Spec line 93 already says search "looks at the source app and
   the window title", so window titles are captured by design and were accepted when
   that line was written. Line 26 is about clip content ("Everything is saved,
   including passwords"), not about capture metadata. There is no conflict.
3. **Thumbnail size.** Open, assigned to Gate C, with a measurement attached, see
   D46.
4. **The memory-versus-rows trade.** Which requirement is refused if a warm window
   with per-kind rows costs 400 MB. This decides whether Gate C is pass-or-fail or
   a search for the cheapest acceptable window.

### Free measurement available now, before Gate C

Ortu is installed and is Tauri, which on Windows means WebView2. Its total process
tree working set, its idle-after-an-hour figure, and its window open-to-visible
time are measurable on this machine today, at no cost. This is the cheapest
evidence in the project, see ROADMAP 17.4.

---

## Images - decided 20 November 2026

Rule: an image is stored only when the picture is the whole copy. A page copy that
carries text and a picture stores the text, and the picture is discarded. Pictures
are copied separately when a picture is wanted. Owner instruction; full text in
`docs/SPEC_v1_addendum.txt` Section 2, reasoning in `docs/DECISIONS.md` D47,
application wording in README.md.

What this closes:

- The addendum's "Section 2 image rule, unresolved", which was due before Stage 1.
  The rule was decided in favour of the sentence the specification already had, so
  Section 3a needs no change and the earlier note saying it would is withdrawn.
- The "capture both" option. Rejected and recorded so it is not revisited.
- Images as a Gate B case. No OCR, no captioning, no vectors, no second model
  pipeline. R5 covers links, text, code, tables and web pages only.
- The conditional wording in D46 that put image bytes in the database. They are
  PNG files in a folder, per spec lines 74 to 80; the earlier sentence was wrong and
  is corrected.

What this opens or leaves open:

1. Thumbnail size. Spec line 91 says "Rows have no thumbnails" and spec line 125
   parks "image thumbnails". Both are now overridden: a thumbnail per image row is
   in v1. The size that makes an image recognisable in about one second is still a
   Gate C measurement, but it is a small question now that the tab is expected to
   hold a few hundred deliberate copies rather than every picture on every page.
2. The Images tab layout. DECIDED 21 November 2026: a grid of previews, see D48.
   Still open only within that: whether images also appear in the All tab, and on
   what rule. A one-line filter, decided late at no cost.
3. Secrets and sensitive applications, raised by four reviews. Unresolved, and the
   one review finding that conflicts with a deliberate owner policy, spec line 26.

Document sync for this decision:

| File | Change |
|---|---|
| README.md | New section near the top: what the tool is, and "Images are deliberately different, and this is not a bug" |
| docs/SPEC_v1_addendum.txt | Section 2 decided; Section 3a confirmed unchanged |
| docs/DECISIONS.md | D47 added; correction appended to D46 |
| docs/ROADMAP.md | 18.2 corrected, 18.2a added, R5 scoped, 16.8 rewritten |

---

## Ortu measured on this machine - 21 November 2026

Ortu 2.1.0, tray-resident, installed, in daily use. Measured because it is the closest
existing implementation of the same idea, and because spec line 16 permits moving one
part to Rust if a part fails.

### Memory

| Measure | Whole tree | Ortu.exe alone |
|---|---|---|
| Private working set (Task Manager "Memory" column) | 207.7 MB | 8.8 MB |
| Private commit | 310.3 MB | 10.6 MB |
| Working set | 543.2 MB | 41.5 MB |

| Process | Role | Private WS |
|---|---|---|
| msedgewebview2 renderer | active | 70.4 MB |
| msedgewebview2 renderer | idle | 52.4 MB |
| msedgewebview2 browser | | 47.6 MB |
| msedgewebview2 network utility | | 12.2 MB |
| msedgewebview2 gpu process | software rasteriser | 11.4 MB |
| Ortu.exe | native shell | 8.8 MB |
| msedgewebview2 storage utility | | 3.2 MB |
| msedgewebview2 crashpad handler | | 1.7 MB |

Private working set is the measure now used for R1 (D51), because it is what Task
Manager shows and therefore what the owner can check. Against a 150-200 MB budget,
207.7 MB is 4 percent over the top of the range, not 50 percent over. An earlier note
in this file said "exceeds by half again" using private commit; corrected.

Method note: this machine had 20 msedgewebview2.exe processes, shared with Portmaster
(6) and handy.exe (7). A naive total gave 1 088 MB, which was false. Attribution by
parent process was necessary. Separately, the `\Process(*)\Working Set - Private`
counter names all seven webview instances identically with no suffix, so a name-keyed
lookup silently drops six of them and produced a false 121 MB total once (F58b).

### Idle CPU while hidden

| Run | Duration | Visible window during run | CPU | Percent of one core | Percent of total CPU |
|---|---|---|---|---|---|
| Coarse sampler | 5 min | never | 11.9 s | 6.61 | 0.55 |
| Hidden-state test | 2 min | 0 of 231 samples | 8.52 s | 7.10 | 0.59 |
| Per-process attribution | 1 min | never | 3.56 s | 5.94 | 0.50 |
| 45 s attribution | 45 s | never | 2.88 s | 6.39 | 0.53 |

Min 5.94, median 6.61, max 7.10 percent of one core, all with both Ortu windows
confirmed hidden. The cumulative counter agrees: 2 238 CPU seconds over 8.8 hours is
7.06 percent. Cost sits in the GPU process continuously at 3.85 to 4.69 percent, and in
the renderer intermittently between 0 and 3.44.

This machine has 12 logical processors, so 6.6 percent of one core is about 0.55 percent
of total CPU and Task Manager shows "0%" or "1%". The owner checked Task Manager, saw
0-1 percent, and asked whether the larger figure was invented. Both figures are the same
measurement in different denominators (F58a). Percent of total CPU must be quoted
alongside, always.

**Ortu fails R8 as written.** Hiding the window does not make a WebView2 application
quiet.

### The GPU process is not using the GPU

Ortu's WebView2 GPU process runs with `--use-angle=d3d11-warp-webgl`, its browser with
`--disable-gpu`, and both renderers with `--disable-gpu-compositing`. WARP rasterises on
the CPU. Measured against `\GPU Engine(*)\Utilization Percentage`, the process burns 4.10
percent of one core while real GPU utilisation is 0.43 percent, and it sits on adapter
LUID `0x0000e485` while every other WebView2 application on this machine uses the
hardware adapter `0x0000bce3` with `--use-angle=default`.

So the largest part of the idle cost is a software compositor painting an off-screen
surface. This makes 6.6 percent a worst case rather than a typical one, and adds a fourth
Gate C question: idle CPU with hardware acceleration on and off (ROADMAP 19.2a).

### Faults found while measuring: F57, F58

F57: three runs watched `Process.MainWindowHandle`, which for a Tauri application returns
a 16x16 message window that always reports visible. F58: percent-of-one-core reported
without the machine-wide equivalent, and a name-keyed counter lookup that silently
dropped six processes. Both are in `docs/FIXES.md`.

### What this changes

- R8 added: with every window hidden, the process tree must use effectively no CPU.
- D51: R1's measure is now fixed as private working set of the whole tree, hidden.
- Gate C now has four equally weighted questions: memory, idle CPU, open-to-visible time,
  and hardware-versus-software acceleration cost.
- Spec line 88, "It stays loaded and hidden between uses", is a promise about speed that
  silently carries a CPU cost, and must be paired with a measured idle requirement.
- The 30 MB memory target is definitively unreachable. 150-200 MB remains reachable only
  if the model and window are budgeted against 207.7 MB of existing web-view cost, which
  they do not fit alongside.

### Still not measured

Open-to-visible time. Three attempts failed on the window probe, not on the timing, so
no number exists. This is the last cheap unknown before Gate C.

---

## Win+V is a local shim, not Ortu and not Windows - 21 November 2026

Found while investigating why four attempts to time Ortu's window failed.

**The chain on this machine:**

Win+V -> `C:\Users\W11 Custom\Documents\AutoHotkey\Ditto_clipboard.ahk` -> Alt+V ->
Ortu's Quick Access popup.

The script is four lines, 56 bytes, and named after Ditto but now points at Ortu. It
captures `$#v`, releases the Windows key, and sends `!v`. Alt+V is one of Ortu's three
registered global hotkeys.

**Probed with RegisterHotKey:**

| Combination | State |
|---|---|
| Win+V | free, nothing registers it |
| Alt+Shift+V | taken (Ortu) |
| Ctrl+Shift+C | taken (Ortu) |
| Alt+V | taken (Ortu) |
| Win+Shift+V | taken |
| Alt+Shift+C | free |

So the "Ortu gives me 100 items on Win+V" experience is Ortu's popup, reached through a
personal AutoHotkey shim. Neither Ortu nor Windows' panel owns Win+V here.

**Consequences, recorded as D50:**

1. Our application registers Win+V directly; spec line 95 already requires it, and
   nothing else claims it.
2. The shim must be removed when this app ships, because an AutoHotkey `$#v::` hook
   swallows the key before a RegisterHotKey handler sees it.
3. Any future hotkey test must pause that shim first, or it will open Ortu instead.
4. Whether our Win+V coexists with Windows' own clipboard history is untested.

**Also recorded:** the open-to-visible number still does not exist. Three failures were
caused by the wrong window handle (F57), and the fourth by this chain. It is now lower
value, because Gate C measures our own window rather than Ortu's.

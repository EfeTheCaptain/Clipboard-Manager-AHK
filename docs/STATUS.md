# Status

Where Stage 0 stands. Measured numbers only; nothing here is estimated.

Last updated: after T1, T2, T5, T7 and T8 completed; T6 partial.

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

## T5 — SQLite: COMPLETE

Library and patched wrapper verified by a full round trip. SQLite 3.50.4, FTS5
enabled, 64-bit. All numbers below are in `stage0_t5_findings.txt`; the raw
logs are `stage0_t5_perf_report_*`, `stage0_t5_sd_scan*`,
`stage0_t5_vacuum_report`, `stage0_t5_token_report`, `stage0_t5_limit_report`,
`stage0_t5_prefix_report`.

| Measurement | Result |
|---|---|
| Durable single insert (fsync included) | 0.95–1.04 ms median, 3.3 ms worst, flat from 5k to 50k rows |
| Insert inside a transaction | 45–54 µs per row, slight rise from 5k to 50k |
| Duplicate lookup on a hash index | 2.5–2.9 µs median |
| FTS5 two words, 50k rows | 1.46 ms; zero-hit queries 29 µs |
| LIKE scan, 50k rows | 287–474 ms for every shape tested |
| FTS5 one-char prefix, 50k, LIMIT 50 | 13.1 ms without a prefix index, **55.6 µs with `prefix='1'`** |
| Disk, 50k rows | 416.9 MB settled (842 bytes/row) |

**Variant comparison is a null result, and that is reported as one.**
`auto_vacuum` and `secure_delete` produced differences no larger than the
run-to-run spread on byte-identical data, so neither changes bulk insert cost
measurably. `auto_vacuum=INCREMENTAL` costs about 4% disk per row.

**Privacy finding, and it changes the specification.** Deleted text was
searched for in the raw bytes of the database and its log:

- Before a checkpoint the text is **always** in `<db>-wal`, in every
  configuration, including `secure_delete=ON`.
- `secure_delete=ON` alone is not enough: the FTS5 index keeps the token.
- FTS5's `secure-delete` default on this build does **not** clean up; it must
  be set explicitly to 1, and it is a runtime command, not a table option.
  Only `secure_delete=ON` **plus** explicit FTS5 `secure-delete=1` left
  nothing behind, and only when followed by a checkpoint.

**Space.** `auto_vacuum=NONE` never shrinks (18.5 MB stayed 18.5 MB after
deleting 1000 of 4000 rows). `auto_vacuum=INCREMENTAL` shrank at the delete
plus checkpoint with no `incremental_vacuum` call needed. A full VACUUM also
works. The plan's "nearly one-way" note is wrong here: the mode is reversible,
at the cost of a full VACUUM each way.

**Turkish search.** `unicode61 remove_diacritics 2` matched 16 of 18 query
cells; the two failures are both the dotless `ı`, which no diacritic rule can
fold to `i`. Trigram matched 8 of 18, costs 2.3× the disk, and silently
returns **zero rows** for a one-character prefix query instead of failing.

**Tooling cost.** The wrapper's `Exec` is unusable for inserts (10 KB did not
return in 170 s — see F28); `stage0_lib/prepared.ahk` provides prepared
statements against the same DLL.

---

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
D31 records the decision. `stage0_lib/tidy.ahk` implements it.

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

Evidence: `stage0_tidy_findings.txt`, `stage0_tidy_test.txt`,
`stage0_tidy_paste.txt`.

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
| T3 | Format survey - **Chromium and Firefox-lineage measured**; remaining sources: Explorer, Notepad3, MS Paint, an image copy, and a source application that exits immediately. Also a real web page in Waterfox rather than a local file |
| T4 | Image alpha round-trip and stored-bytes fidelity; fixtures are the owner's nine transparent PNGs in `stage0_fixtures/` (five 512×512 with a full alpha gradient, four 64–70 px icons), a Photopea export copied from a browser, a synthetic 32-bit DIB, and a handle-only push. Paint.NET and GIMP are not installed; Photoshop was excluded by the owner |
| T9 | Memory and freezes: working set, heartbeat gaps, 4K screenshot + 50 MB text; also confirms that images on disk are not loaded into memory, and measures the 2 GB cleanup path |
| T10 | Watchdog recovery using a thrown script error |
| T11 | Crash safety and WER interaction (check `LocalDumps` policy first) |
| T12 | Single-instance via named mutex |
| Report | `stage0_report.txt` must be rewritten with C1/C2/C3 sections, Q1–Q4, the unchanged PASS/FAIL table, and the capability notes |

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
   one-character search at 50k rows costs 13.1 ms with a result limit, close
   to the 15 ms budget. With `prefix='1'` it costs 55.6 µs, for +4.2% disk and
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

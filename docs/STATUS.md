# Status

Where Stage 0 stands. Measured numbers only; nothing here is estimated.

Last updated: after T1 and T2 completed.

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

1 000 copies, 20 runs, five runs at each of 50/100/200/500 ms, emitter and
watcher as separate processes.

| gap | runs | copies | seen-immediately | by-other-fire | final-only | never-seen |
|---|---|---|---|---|---|---|
| 50 ms | 5 | 250 | 250 | 0 | 0 | 0 |
| 100 ms | 5 | 250 | 250 | 0 | 0 | 0 |
| 200 ms | 5 | 250 | 250 | 0 | 0 | 0 |
| 500 ms | 5 | 250 | 250 | 0 | 0 | 0 |

Latency from write to handler entry: 380–497 µs median across all gaps,
868–895 µs worst case. Flat across gaps, as expected for a single round trip.

**Coalescing diagnostic** (100 writes back to back, one run): writes averaged
6.96 ms apart because the two processes contend; Windows delivered 50 of 100
notifications; the immediate re-read recovered 89; 11 were never seen. This is
OS coalescing under sustained contention, not watcher loss.

**Two harness faults found and fixed during T2** (both would have produced
false conclusions — see F10 and F11 in `FIXES.md`): a starved watcher and a
re-entrant worker.

---

## T5 — SQLite: PARTIAL

Library and patched wrapper verified by a full round trip: open, CREATE,
INSERT, SELECT returning 1 row and 2 headers, read-back correct, close — all
returning 0. SQLite reports version 3.50.4 from the loaded DLL.

**Not yet done:** the actual write and search latency benchmark against a
realistic history size, including index behaviour for large text. This is the
next task.

---

## T6 — hashing: PARTIAL

BCrypt one-call `BCryptHash` path verified against the SHA-256 known-answer
vector for "abc" (`ba7816bf…20015ad`), PASS.

| Size | Best | Median | Worst |
|---|---|---|---|
| 1 KB | 3.2 µs | 3.4 µs | 3.3 µs |
| 100 KB | 47.3 µs | 47.3 µs | 47.4 µs |
| 1 MB | 458.9 µs | 629.8 µs | 473.8 µs |
| 10 MB | 4 568.2 µs | 4 801.3 µs | 4 575.6 µs |
| 50 MB | 22 907.3 µs | 23 198.9 µs | 24 209.7 µs |

**Not yet done:** the comparison against the custom hash implementation, which
the report format requires side by side.

**Hard constraint discovered:** hashing 50 MB takes about 23 ms, which cannot
fit inside a 15 ms budget. Hashing must be capped near 30 MB or moved off the
capture path.

---

## Not started

| Task | What it covers |
|---|---|
| T3 | Image formats and clipboard ownership across applications |
| T4 | Image alpha round-trip (MS Paint `CF_DIB` / `CF_DIBV5`, plus a synthetic 32-bit DIB; Paint.NET and GIMP are not installed) |
| T7 | Database growth and pruning behaviour |
| T8 | Concurrency between capture and search |
| T9 | Startup and shutdown cost |
| T10 | Watchdog recovery using a thrown script error |
| T11 | Crash behaviour and WER interaction (check `LocalDumps` policy first) |
| T12 | Memory footprint under sustained copying |
| Report | `stage0_report.txt` must be rewritten with C1/C2/C3 sections, Q1–Q4, the unchanged PASS/FAIL table, and the capability notes |

---

## Open questions for the product

These came out of measurement and are not decided yet:

1. **What happens with sustained sub-10 ms copying?** Windows coalesces and
   content is genuinely lost. Is the product allowed to lose it, or must it
   keep a re-read loop running while contention lasts?
2. **Where does hashing live?** 15 ms cannot include a 30 MB+ hash. Cap the
   item, or hash asynchronously after the item is already visible in the UI?
3. **What is the source application when Windows reports no owner?** Accept
   the foreground fallback, or leave the item unattributed?
4. **Explorer's 31.6 ms excursion.** Unproven cause. Is a rare 30 ms capture
   acceptable, or does the design need a hard timeout with a degraded row?

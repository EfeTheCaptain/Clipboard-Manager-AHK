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

1. **What happens below ~20 ms?** Windows coalesces and content expires before
   it can be read. Content loss at 10 ms is 3.2% (8 of 250), measured with a
   reader whose first read costs up to 0.9 ms. Must the product keep a
   re-read loop running, or is a defined loss rate acceptable? The answer
   depends on how fast the read path can be made, because the boundary is set
   by read cost, not by the notification path.
2. **Where does hashing live?** 15 ms cannot include a 30 MB+ hash. Cap the
   item, or hash asynchronously after the item is already visible in the UI?
3. **What is the source application when Windows reports no owner?** Accept
   the foreground fallback, or leave the item unattributed?
4. **Explorer's 31.6 ms excursion.** Unproven cause. Is a rare 30 ms capture
   acceptable, or does the design need a hard timeout with a degraded row?
5. **Licence provenance.** The MIT text is now vendored, but the copyright
   year and upstream commit are unrecorded. Both must be established from
   upstream before redistribution. ImagePut is not vendored at all yet.

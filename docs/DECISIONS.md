# Decision log

Newest decisions are appended, not edited. When a decision is reversed, the
original stays and the reversal is recorded with the evidence that forced it.
That way the reasoning is auditable instead of looking obvious in hindsight.

Environment all of this was decided on:

| Item | Value |
|---|---|
| OS | Windows 11 IoT Enterprise LTSC 2024, build 26100 |
| AutoHotkey | v2.0.26, installed at `C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe` |
| SQLite | `sqlite3.dll` 3.50.4, x64, SHA-256 `99C296CA2B4372418EDBDCBD923AB0DF2CDBCF406782694D7376F2B01E5010C9` |
| Storage | CT1000P3PSSD8 (SSD) |
| Displays | 2560×1440 and 1920×1200, 96 DPI both |

---

## D1 — Stage 0 measures; it does not build the product

**Decision.** Only the measurements named in the plan are implemented. No
settings UI, no tray icon, no history browser, no database schema for real
data, no features "while we are here".

**Why.** Every design assumption in this project is currently unverified.
Building features on unverified assumptions is how a rewrite becomes
unavoidable later. Stage 0 exists to replace assumptions with numbers.

---

## D2 — Use the installed AutoHotkey v2, never download a runtime

**Decision.** Use `C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe`.
Record `A_AhkVersion` and the file version of the executable in every report.

**Why.** A portable folder that silently depends on a downloaded runtime is
not portable, and version drift between the test machine and a user machine
would invalidate the timing numbers.

---

## D3 — Self-contained folder; nothing in AppData or the registry

**Decision.** The only DLLs beside the scripts are `sqlite3.dll` and the
image library. All data files live in the script folder. Stage 0 databases
live in `stage0_db/` only. No registry writes, no AppData writes.

**Why.** This is a hard requirement of the product, so it must also be true
of the harness. Testing a configuration the product will not ship is wasted
work.

---

## D4 — Only two third-party libraries, both licence-checked first

**Decision.** RaptorX SQLite wrapper (v0.4.3, author RaptorX) for database
work; ImagePut (iseahound) for image work. Nothing else.

**Why.** Each dependency is a permanent liability in a portable folder. Both
were checked before use rather than after.

**Known gap, stated rather than hidden.** The upstream projects are MIT, but
no `LICENSE` file was vendored into `stage0_lib/`. The wrapper folder also
carries local patches (see F19–F21 in `FIXES.md`), so it is no longer pristine
upstream code. Before this ships, the licence file must be vendored and the
patches either upstreamed or documented as a maintained fork. ImagePut is not
present in the folder yet — it is only needed for the image round-trip test.

**Update.** `stage0_lib/LICENSE-SQLite-wrapper.txt` now exists and holds the
MIT text plus a provenance block. Two facts in that block are honestly marked
as not recorded, because the vendored source does not contain them and
inventing them would be worse than the gap: the copyright **year**, and the
upstream **commit**. The file was taken from a release archive, not a git
checkout. Both must be established from upstream before redistribution, and
the attribution line corrected if it differs.

ImagePut is still not vendored, so its licence and version are still unverified.

---

## D5 — One download window, then the network is closed

**Decision.** Official x64 `sqlite3.dll` and the two libraries were fetched
once. After that, nothing in the harness touches the network, and nothing
sends telemetry.

**Why.** Reproducibility. A measurement that depends on a network call is not
a measurement of the clipboard.

---

## D6 — All timing via QueryPerformanceCounter, never `A_TickCount`

**Decision.** Every duration is measured with `QueryPerformanceCounter` and
`QueryPerformanceFrequency`. The counter frequency and resolution are
reported in the environment block of the report.

**Why.** `A_TickCount` on this machine advances in 15.6 ms steps, which is
larger than the 15 ms budget being tested. Timing a 15 ms budget with a
15.6 ms clock is meaningless. Measured QPC frequency here is 10 000 000 Hz,
resolution 100 ns.

**Consequence for honest reporting.** Sleeping is also quantised to the same
15.6 ms tick, so `Sleep(1)` cannot be used to wait a few milliseconds. See
D9 and F12.

---

## D7 — Capture never calls `ClipboardAll()`

**Decision.** Read individual named formats with `GetClipboardData`, one at a
time. `GlobalSize` is recorded only as an upper bound.

**Why.** `ClipboardAll()` is known to trigger Excel's "no printers" failure.
A clipboard manager that breaks copying in Excel is not shippable. Reading
named formats avoids the whole problem and also tells us which formats are
actually present.

**Second reason for `GlobalSize` being an upper bound.** It reports the
allocated block, not the used length. Reporting it as the payload size would
overstate every row, so wherever the real length is derivable (text,
uncompressed DIB headers) the exact length is used and labelled `:N` instead
of `:<=N`.

---

## D8 — The change handler records only; a timer worker does the reading

**Decision.** The `OnClipboardChange` handler takes only the timestamp,
sequence number and window handles, then queues a job. A timer-driven worker
performs the slow work: enumerate formats, hash bytes, resolve the source
application, write the log row.

**Why.** The handler runs on the GUI thread and must return in well under
2 ms. Measured handler time is 28–84 µs, so there is plenty of headroom. If
the handler did the reading, a slow source application would block the
message loop and the app would appear to freeze while copying.

---

## D9 — The retry backoff is a yielding spin, not a sleep

**Decision.** When `OpenClipboard` fails, retry with `Sleep 0` (about 4 µs)
for the first 10 000 attempts, then fall back to `Sleep 1` so a long
contention window does not burn a full CPU core.

**Why, and this replaced an earlier decision.** The first version used
`Sleep(10)`. Measurement showed each retry actually cost a full 15.6 ms
timer quantum, which pushed three real Notepad3 reads to 15 030–18 185 µs —
over the 15 ms budget, caused by the harness, not the clipboard.

**The rejected fix.** Raising the timer resolution with
`timeBeginPeriod(1)` was tried first and **measured to have no effect** on
this build: `Sleep(1)` stayed at about 15 ms before and after. That call was
removed rather than left in as decoration.

**Evidence the new path works.** Under controlled contention, old versus new:
a 30 ms hold cost 2 retries / 30 152 µs with sleep, versus 16 099 µs with
spin. On real data, a Notepad3 read with 4 retries now costs 2 023 µs, where
a single retry previously cost over 15 ms.

**Honest limit.** When an application holds the clipboard for 120 ms, both
backoffs wait 110–125 ms. The fix only helps *brief* contention. Long
contention is bounded by the other application, not by our code.

---

## D10 — Copies are driven by a human, not synthesised

**Decision.** Real copies are performed manually by the operator. A scripted
input driver was built and then abandoned.

**Why.** The driver repeatedly stole focus, so copies landed from the wrong
application and rows were attributed to the wrong source. Manual copies are
slower but representative, and focus is easy to verify afterwards by checking
the owner process of every row.

**How validity is recovered afterwards.** Every row records the clipboard
owner, the foreground process and the focused process. Any row whose owner is
not the application under test is excluded and said so explicitly.

---

## D11 — A source application is identified by owner window, with fallbacks

**Decision.** Use `GetClipboardOwner()` first, then the foreground window,
then the focused window. Record all three plus a flag when the owner is
missing.

**Why.** The owner is not always available. It was observed returning NULL in
practice (one Google Sheets copy, `flags=owner_missing`, foreground was
`peekr.exe`), so a real application must have a fallback rather than assume
an owner always exists.

---

## D12 — Five T1 sources, with two substitutions declared openly

**Decision.**
- Photoshop 2026 is installed at `F:\Adobe\Adobe Photoshop 2026\Photoshop.exe`
  (v27.8.0.13, confirmed by Uninstall registry entry). **Skipped by owner
  request — not launched**, because launching it triggers Creative Cloud and
  network side effects. It is not "not installed" and must never be reported
  as such.
- Microsoft Excel is **not installed** on this machine: no App Paths entry,
  no uninstall entry, no `EXCEL.EXE` on disk.
- Google Sheets in Brave is used as a Chromium-path substitute and is
  **labelled as such**, never as an Excel row. It exercises the same
  Chromium clipboard code path as any other Chromium app, so it cannot tell
  us anything about Office.

**Why.** Filling a table with a plausible-looking row that was never measured
would poison every later decision based on it. A missing row is a fact; a
fabricated row is a defect.

---

## D13 — T2 is driven by a second process, and the watcher never ignores itself

**Decision.** The emitter is a separate AutoHotkey process from the watcher.
The watcher contains **no ignore-self logic at all** — verified by reading the
code: the handler enqueues every callback unconditionally.

**Why.** "Signature of a missed copy" is only meaningful if the watcher has no
reason to skip the copy. A process-ID-based self filter would be dangerous
here, because emitter and watcher share the image name `AutoHotkey64.exe`; a
name- or PID-based filter could silently discard the very events being
counted.

---

## D14 — T2's watcher never drops or abandons a queued job

**Decision.** Unlike the T1 watcher, the T2 watcher processes every queued
notification. When the sequence number has moved, it re-reads immediately, up
to 8 attempts or 100 ms, instead of abandoning the read.

**Why.** T1 deliberately coalesces to the newest copy, which is correct for a
product but fatal for a loss measurement: it would make the harness's own
policy look like clipboard loss. An abandon-without-re-read would report 100%
loss for every coalesced copy.

**Cost of the choice.** The T2 watcher is not the design that would ship. It
is an instrument. This distinction must survive into the report.

---

## D15 — Copies are classified into four buckets, not one loss percentage

**Decision.** Every emitted copy is one of:

| Bucket | Meaning |
|---|---|
| `seen-immediately` | The identifier appeared in a read owned by its own notification. |
| `seen-by-other-fire` | The identifier appeared in a read owned by a different notification, because the sequence had already moved. |
| `seen-only-by-final-read` | The identifier appeared only in the end-of-burst read. |
| `never-seen` | The identifier appeared in no read. This is the definition of "lost". |

`recovered` = seen-immediately + seen-by-other-fire.
`seen-only-by-final-read` is a **diagnostic, not a recovery**, because the
shipped application will not have an end-of-burst read.

**Why.** A single percentage hides the difference between "we got the event"
and "we did not get the event but happened to read its content anyway". Those
two have completely different consequences for the design.

---

## D16 — The fast-write diagnostic is labelled OS coalescing

**Decision.** The zero-gap case is a single diagnostic run: 100 writes as
fast as the emitter can manage. Its result is labelled "OS coalescing, not
watcher loss".

**Why.** Windows collapses clipboard updates while messages are already
pending. That is operating-system behaviour, not a defect in the harness, and
presenting it as a loss rate would be misleading.

---

## D17 — Watchdog tests throw a script-level error, never a native fault

**Decision.** The watchdog test raises `Error("test")` and nothing lower.

**Why.** A genuine access violation would invoke Windows Error Reporting,
which changes the machine state being measured and can leave crash dialogs
behind. A script-level exception exercises the same recovery path without
that risk.

---

## D18 — Single instance via a named mutex, not a lock file

**Decision.** Use a named mutex for single-instance enforcement.

**Why.** A lock file survives a crash and blocks the next start forever. A
mutex is owned by the process and released by the kernel when the process
dies, including when it is killed.

---

## D19 — Logs never contain clipboard content

**Decision.** Logs contain formats, sizes, hashes, timings and application
names. Never the text, never the bytes. Hashing is used to compare content
without storing it. In T2, the only text written is the emitter's own
identifier, and anything not matching the `T2-<tag>-<nnn>` pattern is logged
as `unrecognized`.

**Why.** Clipboard content is the most sensitive data on a desktop. A harness
that leaks it into a plain text file is worse than no harness.

---

## D20 — Database error messages are logged by code and operation, not text

**Decision.** Log the return code and the operation name. Do not interpolate
`sqlite3_errmsg` into logs.

**Why.** Error text can embed values or paths, and the codes are what the
retry logic actually branches on. Text is for debugging at the console, not
for the permanent record.

---

## D21 — Fix the bug before proposing a different technology

**Decision.** When SQLite appeared to hang or fail, the response was to read
the code and fix it — not to propose replacing SQLite, or switching to Rust,
Go, C#, or a sidecar process.

**Why.** All three apparent "SQLite is unreliable" faults were defects in our
own code (see F6–F8). Changing the platform would have hidden the defects and
cost a rewrite while keeping them.

**Extended at T5.** The same rule applied again. T5 found that the wrapper's
`Exec` cannot be used for real content (F28). The response was to add the
missing prepared-statement calls against the same `sqlite3.dll`, not to change
database, language or process model. The measurements then became usable, and
the wrapper itself was still used for `PRAGMA` and schema work.

---

## D22 — Deletion must be proven in the file, not in the query

**Decision.** Any claim that a deleted clipboard item is really gone is made
only after scanning the raw bytes of the database and its write-ahead log for
the content. A query returning no rows is not evidence.

**Why.** Measured at T5, a deleted item survived in the log in every
configuration, including with `secure_delete=ON`, and it also survived in the
database file after a checkpoint unless the FTS5 index was separately told to
delete securely. A test that only ran `SELECT` and saw zero rows would have
"passed" while the secrets were still on disk.

**Consequences.**
- The settings are `PRAGMA secure_delete=ON` and FTS5 `secure-delete=1`, set
  explicitly, because the FTS5 default on this build does not clean up.
- A checkpoint after deletion is part of the requirement, not housekeeping.
- The scan is a separate step with its own script, and it is repeated once to
  prove the result is stable.

---

## D23 — A comparison is only valid if both sides return the same rows

**Decision.** Search engine comparisons report the row count returned by each
side, and a comparison with different counts is treated as broken rather than
as a result.

**Why.** The first version compared FTS5 `MATCH 'w*'` against
`LIKE 'w%'` — 435 rows against 38. The timings were meaningless (F33). A row
count column in every results table makes the mistake visible instead of
plausible.

---

## D24 — Differences smaller than the run-to-run spread are not reported as wins

**Decision.** When two configurations differ by less than the observed spread
between repeats on identical data, the report says they are indistinguishable.

**Why.** At 50k rows `sd_off` measured 305.9 µs per row where `av_none`
measured 289.8 µs, on byte-identical data — a 5.5% difference with no
mechanism behind it. Publishing that as "secure_delete is 5% slower" would have
been a fabricated finding.

---

## D25 — Windows clipboard history off is a hard requirement, checked at startup

**Decision.** The product requires Windows clipboard history to be disabled. It
reads the setting at startup; if history is enabled it says so plainly and
declines to run rather than competing with it.

**Why, and what it replaces.** T7 measured that `RegisterHotKey` for Win+V
*registers* on this machine, contradicting the plan's expectation that Windows
reserves the key. The reservation belongs to the clipboard-history feature, not
to the key. That left one open question: with history enabled, does
registration fail, or does it succeed while Windows also opens its own panel on
the same key press?

The owner removed the question instead of answering it: history off is a
precondition of using this application, because two clipboard managers watching
one keyboard is not a supported configuration. The design therefore does not
need to behave well with history on; it needs to *detect* it.

**Consequences.**

- Win+V registration is treated as available in the supported configuration.
  The AutoHotkey hook remains the fallback for the separate case where another
  application already holds the key — T7 measured error 1409 for exactly that
  on Win+Shift+V.
- Startup reads `HKCU\Software\Microsoft\Clipboard\EnableClipboardHistory`. If
  it is 1, the application states that history must be turned off and stops.
  One value, not a compatibility layer.
- The requirement belongs in the documentation the user sees, not only in a
  log. A manager that silently loses copies to the built-in one is worse than
  one that refuses to start.

**What remains unproven, and why that is acceptable.** Behaviour with history
enabled was never measured. It is out of scope by product decision, not by
oversight, and the report says so rather than implying the case was tested.

---

## D26 — A copy is one item; text beats image, and every text format is kept

**Decision.** One clipboard copy produces one history item, never two. The
content rule, in the owner's words applied precisely:

1. If a copy carries **both an image and text**, the item stores the **text
   only**. The image is dropped.
2. If a copy carries **several text-shaped formats** (plain text, HTML, RTF,
   tabular text, code), the item keeps **all of them** where possible, so the
   formats survive.
3. When keeping them all is not possible, the fallback order is:
   **code indentation first, then table structure (columns and rows)**.

**Why.** This is a product rule, not a measurement result. It matches how the
owner actually works: a spreadsheet range pasted back as a 1-column text blob
loses its columns and is nearly useless, and code pasted back without
indentation is worse than useless. A picture copied alongside text is usually a
rendering of that same text, so keeping the image adds weight and no
information.

**What it means technically, stated plainly.**

- "Keeping formats" means storing the representations the source application
  published — in practice `text/plain` plus `text/html` and/or `text/rtf`.
  HTML and RTF are what carry column structure and indentation; plain text
  alone cannot.
- Search (T5) indexes **plain text only**. HTML and RTF are stored for paste
  fidelity and are not searched. This keeps one search column, one index, and
  the timings already measured.
- Paste-back restores every stored representation, so the target application
  picks what it understands. That is what makes "paste into Excel gives a
  table" work without any format-conversion logic of our own.
- Duplicate detection uses the **complete stored representation**, not the
  plain text. The same sentence copied from Word (bold) and from Notepad
  (plain) is two different copies with different bytes, so it is two items.
  Identical copies produce identical bytes and collapse to one.
- Rule 3 needs no new machinery if rule 2 holds: HTML and RTF already preserve
  both indentation and table structure. Rule 3 only matters on the path where
  a format must be dropped — for example an item over a size cap — and then
  the stored form must be the richest one that still fits.

**Cost, measured elsewhere.** Carrying several representations raises bytes per
item and raises the hashed size, which T6 shows is cheap: hashing 16 KB takes
0.014 ms natively. It does not raise insert cost materially because FTS5
indexes the plain text only.

**Open, and honestly unresolved.** Whether keeping *every* format a source
published is worth its disk cost on very large HTML payloads — Google Sheets
published up to 68 KB of HTML in T1 — is a size question for T9, not a
behavioural one.

---

## D27 — Images are stored exactly as copied, never re-encoded; over 10 MB is a placeholder

**Decision.**

1. The stored bytes are **the bytes the source application published**, with the
   format id that identifies them. No re-encoding, no resizing, no conversion to
   PNG, no metadata stripping. This application is a clipboard history, not an
   image converter.
2. Preference order when a source publishes more than one image
   representation: **registered `PNG` first**, then `CF_DIBV5`, then
   `CF_DIB` / `CF_BITMAP`.
3. An image larger than **10 MB** is stored as a placeholder item whose text is
   `[IMAGE] size >10mb`, with **no preview**. It still appears in the history.
4. Transparency is a hard requirement, not a cosmetic preference. The owner's
   words: a transparent logo coming back with a black box "is unacceptable".

**Why this order, and what it fixes.** Windows usually offers an image in up to
three forms at once, and only one of them is a real file:

| Format | What it actually is | Transparency |
|---|---|---|
| registered `PNG` | a complete PNG file | **carried in the bytes** |
| `CF_DIBV5` | raw bitmap, 32-bit, no file header | only if the source set a real alpha mask; the 4th byte is often padding |
| `CF_DIB` / `CF_BITMAP` | older raw bitmap | cannot carry alpha |

The black-box failure has one cause: choosing a bitmap format when a PNG was
available, or decoding and re-encoding with an encoder that ignores alpha.
Preferring PNG and never re-encoding removes both. Nothing errors when
transparency is lost, which is why it belongs to a measured test (T4), not to
inspection.

**The honest exception, stated plainly.** Not every source publishes PNG. MS
Paint publishes only a bitmap. In that case "store exactly as copied" still
holds — the bitmap bytes are stored with their format id and republished as the
same format on paste — but there is no alpha channel in the source to preserve,
so the question does not arise. What we must never do is convert a PNG into a
bitmap or a bitmap into a re-encoded PNG and call the result "as copied".

**Open question this decision does not answer.** What should paste do for an
item stored as the >10 MB placeholder? Candidates: refuse with a message, or
paste the placeholder text. Not decided here; it is a small, isolated question
that does not change the storage design.

**What T4 must prove.** That a transparent image copied from a real application
and pasted back still has its alpha channel, byte for byte, and that the
round-trip path reports which representation was chosen. Evidence comes from the
owner's existing transparent logos, Photopea exports copied from a browser, and
a generated transparent PNG pushed onto the clipboard by our own emitter. MS
Paint is included as the bitmap-only case, and the report says openly that
Photoshop and Paint.NET were not available on this machine.

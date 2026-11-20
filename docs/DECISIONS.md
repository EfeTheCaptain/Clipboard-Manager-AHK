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
- Duplicate detection is covered by D28. The short version here: the same
  content copied from Word (bold) and from Notepad (plain) is two items, because
  the set of stored formats differs; the same content copied twice from one
  source is one item.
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

## D27 — Every image is stored exactly as copied and pastes normally; 10 MB is a preview threshold only

**Decision.**

1. The stored bytes are **the bytes the source application published**, with the
   format id that identifies them. No re-encoding, no resizing, no conversion to
   PNG, no metadata stripping. This application is a clipboard history, not an
   image converter.
2. Preference order when a source publishes more than one image
   representation: **registered `PNG` first**, then `CF_DIBV5`, then
   `CF_DIB`, and **`CF_BITMAP` only when nothing else is offered** — the
   ticket-only case described in D29.
3. **Every image is stored, whatever its size, and every stored image pastes.**
   There is no size above which an image is skipped.
4. Above **10 MB** the item is stored without a **thumbnail**; the row label is
   the text `[IMAGE] size >10mb` so the user still knows what the entry is. The
   image itself is on disk and pastes exactly as copied.
5. Transparency is a hard requirement, not a cosmetic preference. The owner's
   words: a transparent logo coming back with a black box "is unacceptable".

**Why point 3 and 4 are separate, and why that matters.** An earlier draft of
this decision said a large image "is stored as a placeholder", which reads as if
the placeholder *is* the stored content. That is self-contradictory: a copy that
cannot be pasted has no purpose in a clipboard history. The owner's correction:
"We store the image on the ssd but leave a trace text so that user CAN KNOW at
least. otherwise what's the point? If it's copied that it's going to be pasted."

So the 10 MB rule governs **preview generation only** — the thumbnail that a
list row would otherwise draw. It never governs retention. Storing is
unconditional; drawing is what has a cost limit.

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

`CF_BITMAP` is the older exception and is covered by D29: it is a handle, not
bytes, so it is used only when a source offers nothing else, and then the pixels
are extracted once at capture.

**Consequence for disk, which is now a T9 question, not an image question.**
Unconditional storage means a copied 4K screenshot or a large PSD export lands
on disk at full size. That is accepted: the answer is the 2 GB soft limit with
notification and cleanup (D30), not a per-item image cap. Capping the item would
silently destroy copies the user made; capping the history keeps the newest
copies, which is what a clipboard is for.

**Not loaded into memory.** Storing an image on disk does not mean reading it
when the application opens. The list reads row labels; a thumbnail is decoded
only for rows that are actually on screen, and never for an item above 10 MB.
T9 measures this, because the owner expects it and an expectation that is not
measured is just a hope.

**What T4 must prove.** That a transparent image copied from a real application
and pasted back still has its alpha channel, byte for byte, and that the
round-trip path reports which representation was chosen. Evidence comes from the
owner's nine transparent PNGs in `stage0_fixtures/` — five at 512×512 with a full
alpha gradient (all 256 alpha values present) and four icons at 64–70 px with
soft edges — plus a Photopea export copied from a browser, plus a
generated transparent PNG pushed onto the clipboard by our own emitter. MS Paint
is included as the bitmap-only case, and the report says openly that Photoshop
and Paint.NET were not available on this machine.

Two of those fixtures, `camel.png` and `camel (1).png`, are different pictures of
the same subject. They are used in T3 as a **negative** dedupe case: a correct
implementation must keep them as two items, never merge them.

T4 also records the disk cost of each representation, which is the input for the
T9 size limit — not a reason to refuse a copy.

---

## D28 — Duplicate detection compares content, after discarding only the envelope

**Decision.** Two fingerprints per item, no similarity scoring, no thresholds.

1. **Exact fingerprint** — SHA-256 over the stored representations exactly, in a
   fixed order, including each format id. Identical parcel, identical bytes.
2. **Content fingerprint** — SHA-256 over the same representations after
   removing things that are *not part of what the user copied*:
   - **HTML:** drop the `CF_HTML` header block entirely (version line, byte
     offsets, `SourceURL`), keep only the bytes between `StartFragment` and
     `EndFragment`, remove HTML comments, and collapse whitespace *between* tags.
     Tags, attributes, `href` targets, inline styles and text are kept verbatim.
   - **Plain text:** CRLF and lone CR become LF; trailing spaces and tabs at line
     ends are trimmed. Leading indentation is kept.
   - **RTF:** compared exactly. A difference there is usually a real font or
     style difference, not an envelope.
   - **Image bytes:** compared exactly. An image has no envelope.
   - **The set of formats present** is part of the fingerprint, so `{text, html,
     rtf}` and `{text}` can never collide.

3. If the content fingerprint matches an existing item, the copy is a duplicate:
   its timestamp and source application are updated and **no new row is added**.
   The bytes already stored are never replaced, so what was pasted back stays
   byte-exact with what was originally captured.
4. Otherwise it is a new item.
5. If an HTML payload is malformed (missing or inconsistent offsets) the
   comparison for that representation falls back to exact bytes. The failure
   direction is always *toward keeping both*, never toward merging.
6. Fuzzy matching is rejected outright.

**Why the envelope has to be ignored.** Copying the same paragraph twice from a
web page can produce different bytes, because the publisher regenerated the
header: the `SourceURL` gains an anchor or changes with in-page navigation, and
because the URL changed length, every byte offset in the header changes with it.
The words the user copied are identical. Without rule 2 the history fills with
twins that look identical and paste identically — the visible symptom that made
the owner ask for this to be designed rather than improvised.

**Why the alternative is worse.** Deduping on plain text alone would merge
`Read more` pointing at two different links, or the same sentence with and
without bold. The merge is silent: the second copy disappears and a later paste
inserts the wrong thing. Under-merging costs clutter and is visible;
over-merging costs data and is not. Every percentage-similarity scheme
eventually over-merges on real material, which is why none is used.

**Owner's approval, in their words:** copying "the same thing twice" should give
one entry, and the behaviour should be describable in one sentence.

**How T3 settles the details.** Per source, copy the same content three times in
a row and again after a context change (tab switch, page reload, changed
selection anchor), logging whether exact and content fingerprints agree. Then
copy near-pairs — same words with different hyperlink target, bold versus plain,
the same table with rows reordered — and require the content fingerprints to
**differ**. If some source turns out to vary beyond the envelope (for example a
per-copy GUID inside the fragment), raw-only comparison is used for that source
and the report says so.

---

## D29 — The old bitmap handle is accepted only when nothing else is offered, converted once

**Decision.** `CF_BITMAP` (an `HBITMAP`, the "claim ticket" form) is used **only
when the source publishes no PNG and no flat pixel format**. In that case the
pixels are extracted **once, at capture**, and stored. The stored item then
pastes normally, forever, with no conversion on the paste path.

When a PNG or `CF_DIBV5` is available, the handle is ignored even if present.

**Why the rule needs an exception at all.** The handle is not bytes; it is a
reference to an image Windows holds in memory. It cannot be stored, cannot be
hashed, and carries **no alpha channel** — a transparent logo would come back on
a solid black or white box. Refusing it outright would be the purist choice, but
then a copy made in an older or simpler program would never appear in the
history at all, and to the user that looks like the clipboard app is broken.

The owner's decision: accept it, convert once. The conversion happens on the way
**in**, so the paste path stays a plain restore of stored bytes. That keeps the
promise that matters — what you paste is what was stored, byte for byte — while
admitting that for this one source there was no file to preserve in the first
place.

**What is recorded about such an item.** The stored representation is marked as
converted, with the source format it came from. That is honest bookkeeping, not
a user-facing warning: nothing was lost that the source had, since the source
had no transparency to lose.

**What T4 must check.** That a handle-only push is captured, stored, and pasted
back with the same pixels, and that the log says a conversion happened. The
synthetic emitter can produce a handle-only clipboard state deliberately, so this
is testable without depending on any particular old application.

---

## D30 — The history has a 2 GB soft limit with a notification, and cleanup is offered two ways

**Decision.**

1. There is **no hard ceiling** that silently refuses copies. The owner's
   framing: the disk will not fill from clipboard history alone.
2. When stored history passes **2 GB**, the application shows a **warning
   notification** and offers cleanup.
3. Cleanup is offered in **two forms, both available as options**:
   - **manual**, through the application's own window, where the user decides
     what to remove;
   - **automatic**, removing the oldest items first.
4. The cleanup window is **a normal application window, not the Win+V picker
   overlay**. The overlay closes when the user clicks outside it, which would
   make a cleanup dialog unusable; a separate window stays open while the user
   works.
5. Nothing is deleted without either the user's action or the automatic rule
   having been enabled.

**Why a soft limit with a warning, not a hard cap.** A hard cap has to decide
what to destroy at the exact moment the user is copying something, which is the
worst possible time to make that decision silently. A 2 GB threshold gives
plenty of room, and the warning turns deletion into a choice. Automatic
oldest-first remains the safety net for a user who ignores the warning.

**Why the cleanup window is separate from the picker.** This is a measured
constraint, not a preference: T7 established that the picker is an overlay whose
whole interaction model is "choose quickly or dismiss", and the standard
behaviour of such a window is to close on an outside click. A window that closes
the moment the user clicks a file manager to compare what to delete is not a
cleanup tool.

**Consequence for the design.** The application therefore has **two** windows
with different lifecycles: the fast overlay opened by the hotkey, and a normal
window for management. Retaining both is a real cost — two window paths, two
focus behaviours — and it is accepted because the alternative is deleting the
user's history through an interface that disappears.

**What T9 must measure.** Disk growth per item type, so the 2 GB figure can be
translated into "roughly how many copies is that" for text, tables and images.
The threshold itself is the owner's, not a measurement result.

---

## D31 - Styling is discarded on paste; tables and lists are kept

**The owner's requirement, in their words.** No clickable links, no bold, no
colour - but tables must arrive as tables, and bulleted and numbered lists must
keep their bullets and numbers. A link's address appears in brackets after its
words.

**Decision.** Every copied item that carries HTML is converted, once, into a
stored form containing only structure:

1. **Kept:** the words, line breaks, tables (rows, cells, merged cells),
   bulleted lists, numbered lists with their starting number, preformatted blocks
   with their indentation.
2. **Discarded:** bold, italic, colour, fonts, sizes, classes, identifiers,
   images, and all script, style, iframe and comment content.
3. **Links:** the words remain and the resolved address follows in brackets. An
   address that is code (`javascript:`, `vbscript:`, `data:`) is refused, because
   it is not an address. When the words already are the address, it is not
   printed twice.
4. **Relative addresses** are completed against the source page address at copy
   time, so the stored item is self-contained.
5. **Two forms, one pass.** The rich and plain versions are produced together, so
   a target that cannot hold a table still receives a sensible tab-separated
   fallback rather than something different.

**No Windows HTML component is used anywhere in this path.** This is a safety
decision backed by measurement: Windows' HTML parser executes scripts found in
the content it is given, and a script calling `alert()` froze the process in
every configuration tried, including the editor mode documented as the defence.
A clipboard manager that freezes on a hostile copy is worse than one that does
not sanitise at all. The markup is therefore read as text by our own code.

**Duplicates are compared on the converted form.** Because the conversion
discards the browser's HTML envelope, the envelope variation that D28 was written
to tolerate cannot occur in the stored form. One consequence is worth stating
plainly: two copies with identical words and different styling become **one**
item, which matches the owner's position that styling should not create
duplicates. If their structure differs, they stay two items.

**The original HTML is kept on disk for now.** The converter is new and has been
used only on synthetic material. Keeping the source makes it possible to correct
a conversion mistake without asking the user to copy anything again. Dropping it
is a later decision, taken after the converter has run on real copies.

**What is not proven.** The acceptance test ran in a Chromium browser, the only
formatting-aware target installed here. No desktop word processor exists on this
machine, so "a table arrives as a table in Word" remains an expectation, not a
measurement. It is recorded as such rather than claimed.

---

## D32 - Two HTML representations exist; store the Windows one, never both

**The finding.** Chromium publishes HTML one way. Waterfox (Firefox-lineage)
publishes it **twice in the same copy**, measured on a real copy:

| Format | Bytes | Encoding | What it holds |
|---|---|---|---|
| `HTML Format` | 1097 | UTF-8 | the Windows standard, a header stating the fragment's start and end offsets, then the fragment |
| `text/html` | 1712 | UTF-16 | the fragment alone, no header |

Both decode to the same 855 characters of markup.

**Why this matters.** D26 says "keep every text-shaped format". Applied literally
here it would store the same paragraph twice, doubling disk cost and producing
two history entries that look identical to the user. The wording was wrong.

**Decision.**

1. When `HTML Format` is present, it is the one that is kept. It is the format
   every Windows application understands, and it states its own fragment
   boundaries instead of requiring them to be inferred.
2. `text/html` is used **only** when `HTML Format` is absent. It is a genuine
   fallback, not a second copy.
3. The two are never both stored for one item.
4. Browser-private formats are ignored, on the same rule already applied to
   Chromium's: `DataObject`, `text/_moz_htmlcontext`, `text/_moz_htmlinfo`,
   `text/x-moz-url-priv` and `Ole Private Data` are internal machinery, not
   content, and cannot be restored meaningfully.

**Correction to D26's wording.** "Keep every text-shaped format" means every
format that carries content the user could reasonably want back. A format that
carries the same content as another is not kept twice; a format that carries
internal state is not kept at all.

**Evidence for the byte-stability rule, now from two engines.** Three Waterfox
copies, the third after a page reload, produced identical bytes: same text hash,
same HTML hash, same 1097-byte size, same fragment hash. The wrapper variation
D28 was written to tolerate has now failed to appear in Chromium and in
Firefox-lineage both.

---

## D33 - A relative link is resolved from the page address, and a browser's own answer is trusted

**The requirement.** A stored item must be self-contained: pasting it later must
not depend on the page still existing at the same address, and a relative link
must point where it pointed when copied.

**Decision.** At copy time a relative `href` is completed against the page
address. If the browser has already produced an absolute address, that address is
trusted and left alone.

**Why trust the browser's answer.** Measured: Waterfox, copying from a local file
page, rewrote `/relative/page` into `file:///relative/page`, losing the drive and
folder. That is wrong for a local file, but it is what the browser would have done
had the user clicked the link, so it is what the paste must reproduce. Second-
guessing it would mean inventing an address the browser never intended. On a real
web page the same link resolves correctly against the site.

**The consequence, stated plainly.** If a browser produces a wrong absolute
address, we store it wrong. This is a limitation accepted rather than a defect
that can be fixed on our side.

**Where it is still open.** Not yet tested against a real web page in Waterfox,
only a local file, so the normal case is inferred rather than measured.

---

## D34 - Corrected: whitespace between tags is not content

Found while converting real Waterfox markup, after the converter had already
passed every synthetic test.

Browsers write markup with newlines and indentation between tags. Treating that
whitespace as text put stray spaces inside lists and table cells:

    <ul><li>first bullet</li> <li>second bullet</li> </ul>

**Rule.** A run of whitespace that sits between two tags is discarded. A run that
sits between two pieces of text, or between inline elements, is kept as a single
space, because `<b>bold</b> <i>italic</i>` genuinely needs that space to render as
two words.

A related correction: a table caption now ends a line of its own in the plain
version, instead of running into the first row.

---

## D35 - Decision A: No converter (parked)

**Date:** 2026-11-19 (Part 2)

The HTML converter is parked. Do not extend or benchmark it.

**Evidence:**
- 100 KB input: 249 ms to convert
- 400 KB input: 3.0 s
- 1.2 MB Wikipedia article: did not finish in 4 minutes before two fixes; still
  seconds after them

**Resolution:** Tables store a verbatim CF_HTML blob (up to 2 MB) for faithful paste
instead of parsed HTML. Converter archived in `parked/`. Briefing section 4.7
moved to "out of scope".

---

## D36 - Decision B: 100 KB search prefix

**Date:** 2026-11-19 (Part 2)

The search prefix is **100 KB** - per owner instruction, chat, 2026-11-20, 100 KB. Earlier 4/8 KB was a deviation from the spec. (Owner correction: not 'per spec' - the spec file is not on this machine. The 100 KB value is the owner's instruction.)
Those results are kept only as comparison.

**Evidence:**
- 4 KB cut-off: distinctive phrase at char 6144 found 0 of 5000
- 8 KB cut-off: same phrase found 5000 of 5000
- 100 KB: entire item indexed, no content missed

**Resolution:** Index first 100 KB of each item. T5 rerun will measure disk/index
cost at 5k/20k/50k rows.

---

## D37 - Decision C: Delete runs inline

**Date:** 2026-11-19 (Part 2)

Secure delete runs inline on every delete. A rare 17 ms pause is accepted.

**Evidence:**
- Delete + checkpoint (privacy settings on): 7.13 ms median, 16.58 ms worst
- Checkpoint with empty log: 0.126-0.132 ms median
- Only secure_delete + FTS5 secure-delete + checkpoint leaves nothing behind

**Resolution:** secure_delete=ON + FTS5 secure-delete=1 + wal_checkpoint(TRUNCATE) on
every delete. Background delete rejected because text would stay on disk after
user believes it is gone.

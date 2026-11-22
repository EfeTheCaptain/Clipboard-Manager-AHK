# Clipboard Manager - Roadmap and Current State

Written 20 November 2026. This file exists so a person can hand the project to
another AI model and get an accurate review instead of a review of a summary.

Everything here is either a measurement with the file that holds it, or is
labelled as an estimate or an assumption. Nothing is rounded up in our favour.

---

## 0. Read this first: which numbers are trustworthy

Two rounds of measurements exist and they disagree. Using the wrong one is the
most likely way a reviewer reaches a wrong conclusion.

**FINAL - use these.** The T5 storage and search numbers from
`stage0_t5_words_report.txt`, produced by `stage0_t5_words.ahk` on text built
from an English word pool. Databases `stage0_db/t5w_5000.db`,
`t5w_20000.db`, `t5w_50000.db`.

**SUPERSEDED - do not use.** An earlier T5 round used random hex text. The
tokenizer read each row as very nearly one token, so the index was tiny and the
search figures measured lookups that could not match real words. That round is
recorded as fault F55 in `docs/FIXES.md`. Two documents still contain those
numbers as of this writing (`docs/STATUS.md` table rows for database size and
rebuild time, and `docs/STAGE0_BRIEFING.md` section 4.3). They are being
corrected; if you read them, treat those specific cells as wrong.

**STALE - never use.** `stage0_report.txt` in the repository root. It says
SQLite integration was "BLOCKED" and recommends Rust or Go. That was true on
day one and is false now; the database has been used for every measurement
since. It is queued for a rewrite.

Citation rule used throughout: a claim marked "per spec" names a section and
quotes the line. The spec is `docs/SPEC_v1.txt`; `docs/SPEC_v1_addendum.txt`
overrides it wherever they disagree.

---

## 1. The product in one paragraph

A small portable Windows tool that records everything copied, keeps one item per
unique content, and brings the history back with Win+V. Local only, no cloud, no
account, no history limit, no cleanup. AutoHotkey v2, one folder holding the
script, the database, `sqlite3.dll` and the settings file. Spec section 1, line
12: "It records everything you copy. It keeps one item for each unique content".
The reason for building it, spec section 10 line 134: existing tools do not
remove duplicates across the whole history and count them.

What Stage 0 must answer, spec section 6 line 16: "Built in AutoHotkey v2, if
the speed test passes (Section 6). If one part fails, only that part moves to
Rust." That sentence is the entire purpose of the work described below.

---

## 1.1 Why this exists

The purpose, in the owner's words from spec section 1 line 12: "A small,
portable Windows tool. It records everything you copy. It keeps one item for
each unique content, so copying the same thing again moves the old item to the
top. Win+V brings the history back. No AI model. Local only. No cloud, no
account."

The user this is for, spec section 10 line 132: "a power user who copies a lot:
links, text, lists, long text, code (up to 2,500 lines), tables and images. He
wants every copy saved once and found fast with Win+V."

The pain, spec section 10 line 133: "The problem: duplicates pile up, and the
tools he tried fail. Windows Win+V keeps 25 items and clears them at reboot.
Ditto was rejected. Ortu (Rust, Tauri, SQLite) stopped at 100 items in his use."

It is a reflex tool, not an archive. The measure of success is that pressing
Win+V and typing two words finds the thing in well under a tenth of a second,
months later, when the history holds tens of thousands of items.

Deliberate owner decisions, not oversights, spec line 9: "all copies are stored
in plain form, there is no history limit, and there is no cleanup". Also no
secret filtering, spec line 26: "Everything is saved, including passwords."

Non-goals: no cloud, no sync, no account, no AI model, no editing items, no
tags, no Linux version in v1 (spec section 8 lines 119-126).

## 1.2 Why not an existing tool

This section is the honest version. It contains a correction to the premise the
project was started on.

| Tool | What it is | What it does about duplicates |
|---|---|---|
| Windows Win+V | Built in | Keeps 25 items, clears at reboot. Spec line 133 |
| Ditto | Mature, popular, open source, stores in SQLite | Has a global duplicate check. See below - this is the correction |
| Ortu | Rust, Tauri, SQLite - the same architecture family | Unknown; by the owner's experience it "stopped at 100 items in his use", spec line 133. Cause never established |
| CopyQ | Feature-rich, per-tab limits, scripting | Not established. A documentation search on 20 November 2026 did not settle it |

**The correction.** Spec section 10 line 134 states the reason to build: "I
found no statement that any of them removes duplicates across the whole history
and counts them. This gap is the reason to build. It is not verified."

On 20 November 2026, Ditto's own configuration help was read. It says, of the
setting called Allow Duplicates: "If this is checked it does not check previous
entries to see if it was already added to the database. If it is not checked
ditto searches previous entries: if the exact same data is found, the copy date
is updated so it will show up first in the list."

That is global duplicate removal across the whole history, with the item moved
to the top on repeat. The first half of the claim - that no tool does it - is
therefore **false** for Ditto. It is on by default, since the setting is phrased
as the opt-out.

The second half - "and counts them" - still stands as far as the documentation
read shows: Ditto updates the copy date but the help text says nothing about
displaying how many times an item was copied. The spec's card carries that
count, section 4 line 70: "Trace: first copied, last copied, how many times".
This was not verified by running Ditto; only its documentation was read.

**What still differs, and how strong each difference is.**

| Difference | Strength |
|---|---|
| A visible count per item ("x3"), not just a newer date | Design difference, unverified against Ditto |
| No history limit and no cleanup rules (spec line 28) | Real. Ditto is built around keeping a bounded set and offers cleanup settings; the exact default maximum was not verified |
| A table pasted back as a real table: the original HTML bytes are stored and replayed | Real, and measured in this repository: byte-exact round trip, cells split when pasted into Google Sheets. Not tested against Ditto |
| Search covers the first 100 KB of every item, so long code stays findable | Real, and measured: a phrase at character 6 144 was lost with a 4 KB prefix and found 5 000 of 5 000 times with 8 KB |
| Everything in one folder, nothing in AppData or the registry, by policy | Policy difference. Ditto offers a portable mode, so this is weaker than it sounds |
| Written in a language the owner can read and change | Real, and it is the owner's own stated reason in spec line 136 |
| Instant search over tens of thousands of items | Measured here at 0.58 ms for two words across 50 000. Ditto's practical limit and speed were not measured |

**What this means.** The reason to build is narrower than the spec claims. It is
no longer "no tool removes duplicates across the history". It is "no tool
removes duplicates while also having no limit, keeping tables intact, and
showing how often each item was used". That is a smaller claim, and it has not
been verified against CopyQ at all.

This must be settled before more code is written, because it decides whether
the project has a reason to exist. It costs a few hours with Ditto and CopyQ
installed, not a rewrite.
## 2. Document precedence

1. `docs/SPEC_v1_addendum.txt` - newest owner decisions, wins over the spec.
   Covers: no HTML converter (Decision A), a 100 KB search prefix (Decision B),
   delete runs inline card-first-then-file (Decision C), a replacement
   formatting-copy rule under "SECTION 4", and an unresolved image rule under
   "SECTION 2".
2. `docs/SPEC_v1.txt` - the working spec, 17 November 2026.
3. `docs/DECISIONS.md` - decisions with the evidence behind each one.
4. `docs/STATUS.md` - what has been measured, task by task.
5. `docs/FIXES.md` - 56 numbered faults, each with symptom, cause and fix.
6. `docs/METHODOLOGY.md` - how timing was done and what invalidates it.

---

## 3. What Stage 0 is

A measurement harness, not the product. Spec section 7 line 113 describes it as
"About 60 lines. Prints the clipboard formats and a hash for each copy, saves a
test row in SQLite, and times the targets above." In practice it became twelve
tests, T1 to T12, because each target needed its own controlled experiment.

The stages after it, spec section 7 lines 114-117:

- Stage 1 - capture, dedupe and storage (spec sections 3 and 4, no window).
- Stage 2 - the window and recall (section 5).
- Stage 3 - images and large text (inbox, PNG saving, sweep, self-repair).
- Stage 4 - polish (tray menu, settings file, start with Windows, pins).

---

## 4. Stage 0 status

| Task | Subject | State | Evidence file |
|---|---|---|---|
| T1 | Capture speed, event count, source attribution, 6 apps | COMPLETE | `stage0_t1_findings.txt` |
| T2 | Missed copies at short intervals | COMPLETE | `stage0_t2_findings.txt` |
| T3 | Clipboard format survey | PARTIAL - Chromium and Firefox-lineage done; Photoshop skipped by owner; Excel not installed; Explorer/Notepad3/MS Paint/image copy not done | `stage0_waterfox_realpage_findings.txt` |
| T4 | Image alpha round-trip and byte fidelity | COMPLETE, 9 of 9 | `stage0_t4.ahk` |
| T4b | HTML blob capture, table detection, paste | COMPLETE in script, 3 of 3; plus manual pastes into Google Sheets and Docs | `stage0_t4b.ahk` |
| T5 | SQLite storage and search | COMPLETE on word text; one design consequence open (see section 6) | `stage0_t5_words_report.txt` |
| T6 | Hashing speed and choice | COMPLETE | `stage0_t6_findings.txt` |
| T7 | Hotkey, window visibility, delete cost, DPI, capture hiding | COMPLETE | `stage0_t7_findings.txt` |
| T8 | Pick and paste verification | COMPLETE, one branch untested (elevated target) | `stage0_t8_findings.txt` |
| T9 | Memory, freezes, 4K image, 50 MB text | **NOT RUN** | - |
| T10 | Watchdog: does OnError catch a thrown error | COMPLETE, corrected 20 Nov | `stage0_t10_out_onerror.txt`, `t10_out_control.txt` |
| T11 | Crash safety and Windows Error Reporting | **NOT RUN** | - |
| T12 | Single instance via named mutex | COMPLETE, 4 of 4 | `stage0_t12.ahk` |
| - | Delete behaviour | COMPLETE, 3 of 3, card first | `stage0_delete.ahk` |
| - | Report | **STALE, must be rewritten** | `stage0_report.txt` |

Roughly 80 percent of Stage 0 is done. What remains is T9, T11, the report, and
folding the corrected T5 and T10 numbers into the documents.

---

## 5. Final measurements

Environment: AutoHotkey 2.0.26, `sqlite3.dll` 3.50.4 x64, Windows 11 24H2 build
26100, SSD, clipboard history disabled in the registry, 2 monitors, 96 DPI.
Timing via `QueryPerformanceCounter`, resolution 10 MHz = 100 ns. A budget of
15 ms is used for the capture path - this is the owner's internal figure and is
stricter than the spec; spec section 6 line 105 says "the tool finishes in under
50 ms".

### 5.1 Capture

| Measurement | Result |
|---|---|
| Notification handler cost | 36-59 us median |
| Reading clipboard content | 214 us to 6.6 ms depending on formats |
| One copy produced one event | 127 hand-made copies across 6 applications, no duplicates and no misses |
| Copies lost when 10 ms apart | 8 of 250 (3.2 percent) |
| Copies lost at 20 ms and above | 0 |
| Explorer file copy | 11-13 formats, `CF_HDROP` in 22 of 22; file bytes must come from the path |

### 5.2 Storage and search (FINAL, English word text)

Data: 60 percent about 200 bytes, 25 percent 2-10 KB, 10 percent 20-100 KB,
5 percent link-shaped. 191-word pool. Mean row 4 649 bytes at 50 000 rows.

| Measurement | 5 000 | 20 000 | 50 000 |
|---|---|---|---|
| Text stored | 24.4 MB | 91.6 MB | 221.7 MB |
| Database, main + WAL | 70.2 MB | 242.9 MB | 563.1 MB |
| Bulk load, one transaction | 751 ms | 2 984 ms | 7 441 ms |
| FTS5 rebuild | 234 ms | 1 127 ms | 2 978 ms |
| Tokens per row (average) | 1 265 | 1 054 | 959 |
| Distinct indexed terms | 192 | 192 | 192 |
| Single 84 KB insert, index trigger on: median | 2 155 us | 1 984 us | 2 022 us |
| same: worst of 100 | 31.1 ms | 34.9 ms | 23.1 ms |
| same: over the 15 ms budget | 1 of 100 | 4 of 100 | 5 of 100 |
| Two-word AND: median | 545 us | 587 us | 579 us |
| same: rows matched | 2 338 | 9 058 | 22 902 |
| One-character prefix: median | 12.4 ms | 43.1 ms | 67.5 ms |
| same: rows matched | 4 970 | 19 498 | 46 816 |
| same: over the 15 ms budget | 0 of 20 | 20 of 20 | 20 of 20 |

Comparison that makes the index worthwhile: the same search by brute force
(LIKE over 50 000 rows) took 287-474 ms.

Framing correction: the one-character search is 67.5 ms median at 50 000 rows and
20 of 20 samples exceed 15 ms. 15 ms is the capture budget for a copy; it is not a
search budget. Spec section 6 line 107 requires "Search result after you stop
typing: under 100 ms", and 67.5 ms with a 68.9 ms maximum meets it. Recorded
because an earlier reading of the table treated a keystroke as a capture.

### 5.3 Hashing

| Measurement | Result |
|---|---|
| Windows BCrypt, 1 KB | 4.7 us |
| Hand-written SHA-256 in AutoHotkey, 1 KB | 3.95 ms - 841 times slower |
| 50 MB | 23.34 ms, so large content cannot hash inside the 15 ms budget |

### 5.4 Window, hotkey, paste, delete

| Measurement | Result | Spec target |
|---|---|---|
| Delete one row plus checkpoint, privacy settings | 7.13 ms median, 16.58 ms worst | not specified |
| Checkpoint with an empty log | 0.126-0.132 ms | - |
| Win+V registration | registers, error 0 | - |
| Key press to a visible window, 40 presses | 18.2-18.9 ms median, 36 ms worst | 200 ms, spec line 106 |
| Full path: hotkey, Enter, paste verified in the target document | 10 of 10, 23.3 ms median | 100 ms, spec line 108 |
| 20 individual pastes verified in Notepad3 | 20 of 20 | - |

The 18.2-18.9 ms figure is the hotkey path to a visible window. It is **not** a
measurement of the real window, which must draw 100 rows and a preview. That has
never been measured - see section 11.

### 5.5 Watchdog (T10), as corrected

| Run | Result |
|---|---|
| `OnError(MyHandler)` registered, then top-level `throw Error("test")` | handler receives it, message "test", mode Exit; process survives; a timer armed before the throw runs 800 ms later; exit 0 |
| Same throw with no handler | handler never runs; a statement placed after the throw never executes |

Correction worth keeping: returning true from `OnError` does **not** resume the
statement after the throw on AutoHotkey 2.0.26. The thread ends. Recovery means
"handler ran and the process is alive", not "execution continued". An earlier
version of our notes claimed resumption; that was wrong and is corrected here.

---

## 6. Findings that change the design

1. **Indexing a large item does not fit the capture budget.** A real 84 KB item
   takes about 2 ms to store, but 1 to 5 in 100 exceed 15 ms because the text
   index is written on the same step. Consequence: save the item at once,
   index it a moment later. This is a design decision still open.
2. **Space is fine, search is not free.** 50 000 items need 563 MB with the
   search index, against 222 MB of stored text; the rest is index and page
   overhead. The split was measured only for the superseded hex data, so treat
   the proportion as indicative. Two-word search stays under a millisecond. A
   one-character search costs 67 ms at 50 000, inside the 100 ms target but with
   little margin.
3. **Deleting securely costs 7 ms, with a 16.6 ms tail.** Deletion therefore
   must not be assumed safe on the UI thread.
4. **`secure_delete=ON` alone does not remove text from the search index.**
   FTS5 needs its own option; with it, the deleted token was found 0 times in
   the raw bytes, without it 2 times. Search correctness is unaffected, contrary
   to an earlier belief recorded as F56.
5. **A 100 KB search prefix is a correctness requirement, not tuning.** With a
   4 KB prefix a test phrase at character 6 144 was found 0 times in 5 000
   items; with 8 KB, 5 000 of 5 000. Addendum Decision B sets 100 KB.
6. **Turkish dotless i cannot be folded by a diacritic rule alone.** Folding on
   both insert and query reached 18 of 18 cells; insert-only reached 17.
7. **The HTML converter was removed from scope.** 100 KB took 249 ms and a
   1.2 MB page did not finish in 4 minutes. Addendum Decision A. Tables store
   the raw HTML clipboard bytes instead.

---

## 7. Claims that are NOT verified

Do not treat these as facts when reviewing:

- Memory use of the finished product. Spec line 148 assumes 10-20 MB from one
  project's claim. Nothing has been measured. T9 exists for this.
- The real window: opening, drawing 100 rows, preview pane, search box latency.
- Behaviour under a live clipboard listener while the window is open.
- Crash recovery and half-written items. T11 exists for this.
- Pasting into an elevated application. The decision rule is tested; the
  operating system's refusal is not.
- Screen-capture hiding against a real recorder. The API call was accepted only.
- Photoshop's clipboard behaviour. The owner asked that it not be launched.
- Multi-monitor DPI scaling. The per-monitor DPI request was refused by Windows.
- Anything about Excel: it is not installed on the machine.

---

## 8. What remains in Stage 0

| Item | Why it matters |
|---|---|
| T9 memory and freezes | The only check on the 30 MB target, spec line 109, and on "a very large image: the window may freeze under 1 second", line 110 |
| T11 crash safety | Whether a crash mid-write leaves a half card, and whether the HTML blob survives |
| `stage0_report.txt` rewrite | The current file is wrong and must never be sent |
| Fold corrected numbers into `STATUS.md` and `STAGE0_BRIEFING.md` | Those two files still carry superseded T5 cells |
| Self-test fourth check | Must prove deleted text is gone from the file bytes, not merely hidden from search |
| Move the parked converter out of the working folder | It is out of scope and clutters the tree |

---

## 9. Remaining stages, and what each must deliver

**Stage 1 - capture, dedupe, storage.** The clipboard listener loop wired to
SQLite, the tidying rules of spec section 3 lines 43-50, kind detection
section 3a lines 51-59, the duplicate lookup, the skip list. No UI. Roughly
1 400 lines of library code already exists for this, but only the database and
hash libraries have ever been executed; the capture, database and paste modules
have never been run and are expected to need repair.

**Stage 2 - the window and recall.** Spec section 5: a list of the newest 100
rows, tabs, a search box, a 30-line preview, the keys of lines 94-102. This is
the highest-risk stage and nothing about it has been measured.

**Stage 3 - images and large text.** Spec section 4 lines 73-85: PNG saved to
an inbox before the card, sweep at startup, self-repair, 10 MB image note,
50 KB text to a file, 100 KB kept in the database for search.

**Stage 4 - polish.** Tray menu, `settings.ini` with the keys of section 12,
start with Windows via a Startup shortcut, pins, the capture-hiding toggle, the
2 GB soft-limit notice.

---

## 10. Decisions that block work

1. **Image rule, addendum "SECTION 2".** The spec's rule is "Image: a picture is
   on the clipboard and there is no text" (section 3a line 53). A browser page
   copy with an image and a table puts both on the clipboard, so the image is
   never stored. The addendum offers two options and says "Decision due before
   Stage 1 starts." Owner decision needed.
2. **Where indexing happens.** Save-then-index-later, or accept 1 to 5 percent of
   large copies missing the 15 ms budget. Section 6, finding 1.
3. **Search prefix at 100 KB** costs index size on long content. Decided by the
   addendum; flagged only because it is the reason disk use is high.

---

## 11. The largest open risk

The window. Spec section 5 line 91 asks each row to show "the first 2 lines, then
'... +N lines, size'". A standard Windows list control draws one line per row, so
the spec as written cannot be built with the simple control; it needs either two
columns, a custom-drawn list, or a wording change. The cost of drawing 100 such
rows, of refreshing them per keystroke, and of the preview pane, is unknown.

If AutoHotkey fails anywhere, it will fail here. A one-day experiment would
settle it: a throwaway window over a 20 000-item database, measuring
open-to-visible, keystroke-to-results, pick-to-clipboard, and working set at
idle. Spec targets: 200 ms, 100 ms, 100 ms and 30 MB (lines 106-109).

---

## 12. Constraints any worker must respect

- Installed AutoHotkey only, at `C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe`.
  Never download a runtime. Record `A_AhkVersion` and the DLL version in output.
- Portable: everything inside the tool folder. Nothing in AppData, nothing in
  the registry, except reading Windows settings to check preconditions.
- Clipboard content must never be written to a log or a report. Formats, sizes,
  timings, application names and hashes only.
- Never read the clipboard with `ClipboardAll()` in the capture path; it breaks
  copying in Excel (fault F13). Read named formats.
- Timings come from `QueryPerformanceCounter`. `SetTimer` is unreliable below
  about 15 ms (fault F7).
- Do not report a paste as successful from `SendInput`'s return value. Read the
  target application's own text.
- Do not declare a task blocked without pasting the failing line, the exact
  error, what was tried, and the smallest working example.
- Third-party code is limited to two vetted libraries with licences and pinned
  commits: a SQLite wrapper (MIT) and ImagePut (MIT, commit
  `3dbdab519fbefc29dec0d4a974e781223d8a10dd`, 2026-10-21).
- Never claim completion without a measurement. This rule is the reason two
  measurement rounds were thrown away.

---

## 13. Which documents to give a reviewer

Share, in this order:

1. `docs/ROADMAP.md` - this file. Start here; it states what is final.
2. `docs/SPEC_v1.txt` - the requirements.
3. `docs/SPEC_v1_addendum.txt` - the overrides. Without it a reviewer will
   critique requirements that were already replaced.
4. `docs/STATUS.md` - per-task detail. Note the two superseded cells named in
   section 0.
5. `docs/FIXES.md` - only if the review is about implementation traps; it is
   long and mostly about AutoHotkey.
6. `docs/DECISIONS.md` - only if the review challenges a choice already made;
   it holds the evidence for each.

Do not share `stage0_report.txt` until it is rewritten. It contradicts the
measurements.

---

## 14. Estimate, and how much to trust it

Stage 0 is about 80 percent complete. As built product code, v1 is roughly
5 to 10 percent complete: about 1 400 lines of library exist, most never
executed, and there is no main entry script, no window, no tray, no settings.

Rough remaining effort, assuming the window experiment passes: Stage 1 about
3 days, Stage 2 about 4 days, Stage 3 about 2 days, Stage 4 about 2 days, plus
the rest of Stage 0 at about 1 day. Confidence is low on Stage 2 and moderate
elsewhere, because a UI estimate is the least reliable kind and nothing about
the window has been measured.

If the window experiment fails, the change is narrow rather than fatal: spec
line 16 already allows one part to move to another language.

---

## 15. The language question, stated fairly

The owner is choosing between AutoHotkey, rewriting in Rust, and abandoning the
project. These are not equally good questions, and they come in a fixed order.

**Question one: does the tool have a reason to exist?** This is settled by
section 1.2, not by a language choice. As of 20 November 2026 the reason is
narrower than the spec claims, because Ditto already removes duplicates
globally. If the remaining reasons - no limit, tables kept intact, a visible
count, an owner-readable script - are worth two weeks of work to one user, then
the project continues. If they are not, the language is irrelevant and the
correct answer is to stop. This costs a few hours to answer and should be
answered first.

**Question two: if it continues, does the language fit the part that is left?**
Here is what is already known, and one thing that is easy to get wrong.

The part that is easy to get wrong: changing language does not make storage or
search faster. The full-text index is C code inside `sqlite3.dll`. Rust, Go,
Python and AutoHotkey all call the same library, so the measured figures -
0.58 ms for two words across 50 000 items, 67 ms for a one-character prefix -
would be the same in Rust. A Rust rewrite would not change one search number.
This project is not storage-bound. Do not rewrite in the hope that it is.

What the language does change is the window: drawing 100 rows, refreshing them
per keystroke, a 30-line preview, and the 30 MB memory target. That has never
been measured in any language.

| Option | For | Against |
|---|---|---|
| Stay with AutoHotkey | Storage and search already measured inside target; hash and utility libraries tested and correct; hotkey, clipboard listener, window, tray, single instance all built in; hotkey to visible window already measured at 18.2-18.9 ms median; the owner can read and change it, which spec line 136 gives as a reason for the choice; nothing to install | The window is unmeasured and is the only real risk; 30 MB memory is unmeasured; one-character search at 50 000 items is 67 ms, inside the 100 ms target with little margin; the single-threaded model means a slow index write can stall capture |
| Rewrite in Rust | Better control over the UI and memory; no AutoHotkey-specific traps | Every measured storage result would have to be reproduced to be trusted; the 1 400 lines of working library code transfer as ideas, not as code; Tauri pulls in a WebView2 runtime with its own memory cost, which works against a 30 MB target; the owner could no longer read the source, removing one of the stated reasons for the project; Ortu is already Rust plus Tauri plus SQLite and reportedly "stopped at 100 items in his use" (spec line 133), so the language did not save that project - the cause was never established |
| Stop | Honest if the gap in section 1.2 is not worth two weeks; the owner already has Ditto, and Ditto is mature and maintained | Loses the no-limit and table-intact behaviour if Ditto does not provide it; leaves the measurement work unused except as notes |

**The one experiment that decides it.** A throwaway window over a 20 000-item
database, measuring four numbers against spec lines 106-109: open to visible
under 200 ms, keystroke to results under 100 ms, pick to clipboard under 100 ms,
working set under 30 MB. One day. If AutoHotkey meets all four, the remaining
stages are ordinary work and AutoHotkey stays. If it misses on the window only,
spec line 16 already permits a narrow move: "If one part fails, only that part
moves to Rust" - keep AutoHotkey for capture and storage and put the window
elsewhere. If it misses badly on all four, Rust becomes the reasonable answer
with evidence behind it.

**What is not a good reason to rewrite.** AutoHotkey traps that are already
recorded. 56 faults are written down in `docs/FIXES.md`; the same faults are not
repeated once known, and most of them are one-time learning, not a tax on the
finished product.

---

## 16. Revised requirements, 20 November 2026

This section supersedes the conclusion in section 1.2. The earlier finding was
that Ditto already removes duplicates, so the project's reason had shrunk. The
owner's description of how he actually fails with Ortu and Ditto restores a
reason that is larger than the original one, and it is not about duplicates.

### 16.1 What the owner reported

- Ortu's Win+V panel shows about 100 items, grouped, with no count on the
  groups. There is no way to see that the rest of the history exists.
- To find anything older, he must already remember its words, because that is
  the only way to reach past the first hundred.
- Ortu's panel is small. He wants a large window, so a recent item can be
  recognised and chosen in about one second.
- He cannot scroll 20 000 items, but he can scroll a few hundred within a group.
  That is the purpose of grouping: it narrows the scroll, not the choice.
- He wants to search by description, in the form "there was this one peculiar
  thing...", rather than by an exact keyword.
- A memory budget of 150 to 200 MB is acceptable if the result is a good tool.

### 16.2 Requirements

| No. | Requirement | Why |
|---|---|---|
| R1 | Memory budget is 150-200 MB, not 30 MB | A resident model plus a rich window cannot fit in 30 MB in any language |
| R2 | A large window, not a small popup | Recognise and choose in about a second |
| R3 | A visible count on every group and every tab | He must be able to see the shape of the history: how much is there, and where |
| R4 | Narrowing by kind and by time must bring any group to a few hundred rows | Because a few hundred is scrollable and 20 000 is not |
| R5 | Search by description, for vague recall. Text-like kinds only: links, text, code, tables, web. Images are excluded by D47 | Exact keywords fail when the words are forgotten, which is the normal case for an old item |
| R6 | No cap, no automatic cleanup | Unchanged from spec line 28 |
| R7 | Rows recognisable at a glance | An image must look like an image, a link must show its domain, code must show its shape |

R5 is the only requirement that needs a model. R2, R3, R4 and R7 are user
interface work and are the reason the window, not the database, is the product.

### 16.3 Effect on the spec

These clauses no longer hold and need an owner decision:

- Spec line 109, "Memory: under 30 MB", is replaced by R1's 150-200 MB.
- Spec section 5 line 91, rows of two text lines, is replaced by R7's
  per-kind rows.
- Spec section 8 line 121 lists "Search by meaning with a small local model" as
  parked. R5 moves it into v1.
- Spec section 5 line 92, "The list loads the newest 100 and loads more on
  scroll", stays, but the window must also show the total and per-group counts.

### 16.4 How retrieval works, in three layers

Layered, because each layer answers a different question:

1. Narrow. Tabs by kind, then time buckets (spec line 28 already names "Today /
   This week / Older"). Every tab and bucket shows a count, so the owner can see
   the size of what is there before opening it. This alone turns 20 000 rows
   into a few hundred.
2. Keyword. Recent items, which carry the strict 15 ms budget, answer in 0.58 ms
   at 50 000 items from the measured full-text index. This stays exactly as it
   is; nothing about semantic search replaces it.
3. Describe. The owner types a vague sentence. The app embeds it, compares it
   with the stored vectors of the items, and returns the nearest few hundred,
   which then sit inside the same kind and time narrowing. This is the only part
   that needs a model, and it is a reranking of layer 1, not a replacement.

### 16.5 Architecture that follows

- Vector storage in the same SQLite file. A vector of 384 dimensions at 2 bytes
  each is 768 bytes per item; 20 000 items is about 15 MB, 50 000 about 38 MB.
  Both fit inside R1.
- Nearest-neighbour search through sqlite-vec, a loadable SQLite extension, if
  it loads in the vendored `sqlite3.dll`. It must be verified; if it does not
  load, a brute-force cosine over 20 000 vectors is still only a few
  milliseconds and can live in the sidecar.
- Embedding happens in the background, after the item is saved, never inside
  the 15 ms capture path. A 200-byte item is roughly 50 tokens; at the published
  400-4 000 tokens per second that is 12 to 125 ms, which cannot go on the
  capture thread.
- The window is the problem, and the 150-200 MB budget changes which answers are
  available. A native Windows list control draws one line per row and cannot
  show thumbnails, so it cannot satisfy R7. Three candidates, in order of
  likely suitability: an embedded WebView2 rendering an HTML grid; a custom
  drawn window; a Rust window in a separate process. The first keeps
  AutoHotkey for capture and storage and makes R2, R3, R4 and R7 ordinary web
  layout work. It needs a spike, not an assumption.

### 16.6 Model choice, stated honestly

Needle 3 is a tool-calling and extraction model. Embedding is a tertiary
output of it. It may be good enough, but it was not built for this, and its
embedding quality for vague recall is unproven.

The more likely-correct choice for embeddings alone is a purpose-built small
embedding model run through ONNX Runtime, which ships as a real Windows DLL and
can therefore be called directly by AutoHotkey without a wrapper. This should be
compared against Needle with the same test set before either is committed.

The test set must come from the owner's own history: twenty real items he
remembers, plus the vague sentence he would type to find each one. A model is
only accepted if it puts the right item in the first few hundred for most of
those twenty. This is the honest way to choose, and it is cheap.

### 16.7 Risks, worst first

1. Semantic recall may be weak. A 29M model's vectors may not separate
   "that peculiar thing" from thousands of neighbours. Everything else in this
   plan is ordinary work; this is the one that could fail.
2. The window. Embedding a browser engine to get R7 while staying inside R1 is
   unmeasured.
3. Embedding throughput on the owner's machine. Unmeasured.
4. Storage growth. Roughly 768 bytes per item on top of the text and its index.
   Acceptable, but it should be counted rather than assumed.

### 16.8 Order of work, as revised on 20 November 2026

Superseded detail lives in sections 17 and 18. The order now is:

1. Free evidence, no code: measure Ortu's WebView2 process tree and window open
   time on this machine, since Ortu is already installed (17.4).
2. Capture source app, window title and domain from the start (D42). Model-free,
   cheap, and it changes what Gate B can test.
3. Gate B, rebuilt per D40: fifty items, blind queries, FTS baseline, recall at
   10, 20 and 50, hard negatives, code and bare URLs and any Turkish content,
   long items chunked rather than truncated (D45), images excluded (D47).
4. Gate C, rebuilt per D43: total process-tree working set, idle, after scrolling
   to 20 000, and after an hour. Compare a web view against a native list and
   decide on measured cost, not on confident claims.
5. Language and fork decision on that evidence, then schema: versioned embedding
   table (D39), capture events separated from item identity, backup and
   maintenance.

The schema moves after the gates rather than before, which reverses an earlier
instruction. It is correct to reverse it: the schema depends on whether images and
context fields are in scope, and both of those were settled after the earlier list
was written.
## 17. Five outside reviews, 20 November 2026

Five independent reviews were obtained on the plan packet in section 18. This
section records what they agreed on, what they corrected, where they disagreed,
and what was adopted. It is written so the plan does not have to be sent out again
to be understood.

### 17.1 What all five agreed on

| Finding | Adopted |
|---|---|
| A nullable vector column on the items table is wrong; use a versioned embedding table | Yes - D39 |
| The Gate B acceptance test as written is too weak to mean anything | Yes - D40 |
| Long items exceed the model's token limit and are silently truncated | Yes - D45 |
| sqlite-vec is an avoidable pre-v1 dependency | Yes - D41 |
| The window is the second-largest risk and is unmeasured | Yes |
| Secrets and sensitive apps must be handled in the data model | Yes, noting the conflict in 17.6 |

### 17.2 Corrections to my own plan

Four claims in the plan packet were wrong. They are recorded rather than quietly
edited, because two of them had been steering the architecture.

1. "Storing the model name and dimension per vector is sufficient." False.
   Dimensions do not identify an embedding space. Two models can both emit 384
   numbers, and comparing them produces a ranking that is noise wearing the shape
   of a result. Resolved as D39.

2. "The right item landing in the first few hundred is an acceptable pass mark."
   False. At 20 000 items, rank 250 is a 1.25 percent hit rate, barely above
   chance. Resolved as D40.

3. "A native Windows list control cannot draw thumbnails." Overstated. A
   virtual-mode ListView with an ImageList draws 32-pixel thumbnails correctly.
   What it cannot do is per-kind row layouts and monospace code rows. The corrected
   claim narrows the argument for an embedded web view; it does not remove it.

4. "Forking Ortu means maintaining three languages, whereas this plan is one."
   Dishonest. This plan is also three: AutoHotkey, HTML and JavaScript inside the
   window, and the ONNX sidecar. That argument is withdrawn and must not be reused.

### 17.3 The memory sum that was never done

The plan budgeted the window and the model separately and never added a process
tree. The arithmetic:

| Component | Working set |
|---|---|
| AutoHotkey runtime | about 15 MB |
| SQLite page cache and FTS | tens of MB |
| Warm hidden WebView2 process tree | 270-500 MB in published third-party measurements: 330 MB for six msedgewebview2.exe processes with one window; 504 MB for a hidden tray-resident app |
| Resident ONNX Runtime with bge-small loaded | well above the 33 MB file, since the loaded graph, tokenizer and runtime all count |

Total: 400-650 MB. Against a 150-200 MB budget, a warm hidden web view and a
resident model cannot both exist. This is arithmetic, not opinion, and it is the
single largest correction to the plan.

Consequence: Gate C must not ask whether the window can draw the rows. It must
ask what the window costs at rest, measured across every process, at idle, after
scrolling to 20 000, and after one hour. Resolved as D43.

### 17.4 The free measurement available today

Ortu is installed, and Ortu is Tauri, which on Windows means WebView2. Its
process tree and its window open time can therefore be measured on this machine
before any code is written. This is the cheapest evidence in the project and it
precedes Gate C rather than belonging to it.

To be measured: total working set of every msedgewebview2.exe process with
Ortu's window open and idle; the same after Ortu has been running for an hour;
and Ortu's window open-to-visible time.

### 17.5 Gate B, rebuilt

Three reviews independently proposed the same repairs, which is why they are
adopted without further debate.

- Fifty items minimum, not twenty, with several per kind.
- Queries written blind, before the results are visible, and repeated a week
  later. A query written while looking at the item leaks the item's own words and
  measures keyword overlap instead of description.
- Run FTS5 against the same queries as a baseline. Semantic search must beat
  keyword search, not merely return something.
- Score recall at 10, 20 and 50. Rank 250 counts as a miss.
- Include hard negatives, queries whose answer is not in the history, so returning
  something plausible is scored as a failure.
- Include code, bare URLs, long items and any Turkish content, because the English
  candidate models were not trained for those and a bare URL has too little prose
  to embed well.
- Decide before running whether images are in scope. A text embedding model cannot
  find an image from a description, so either R5 is declared text-only or images
  need OCR or captioning as a second pipeline.

One review proposed running Gate B through a cloud embedding model as a stand-in
for the local sidecar. This is rejected: it measures whether a frontier model can
retrieve vague descriptions, which nobody doubts, while the open question is
whether a 33 MB local model can. It would return green and prove nothing, and it
breaks the local-only premise the project rests on.

### 17.6 The best idea in the batch

Three reviews independently noted that the plan indexes what was copied but not
where. A person remembering "that peculiar thing" usually remembers the page, the
application or the moment, not the words.

Source application, window title and page domain are cheap to capture in
AutoHotkey at the moment of copy, and they beat any embedding for recall because
they are exact. Two model-free features follow from the same data: burst
grouping, where items copied within a few minutes form a session that can be
walked backwards from something already recognised; and embedding the context
alongside the content instead of the content alone.

This also softens R4's known weakness. When ten thousand code snippets arrive in
one week, kind plus time fails, but kind plus time plus source does not. Resolved
as D42.

It conflicts with spec line 26, "Everything is saved, including passwords."
Storing the window title of a password manager weakens the plaintext promise in a
new way: the title alone can identify a site. That is a spec decision for the
owner, not an implementation detail.

### 17.7 Where the reviews disagreed, and how it was settled

| Question | Positions | Settled as |
|---|---|---|
| Window technology | Review 1: start with WebView2. Review 4: WinUI 3, WebView2 will fail the budget. Reviews 2 and 3: measure both, choose on total cost | Measure both against a native list, decide on measured total working set. Neither confident claim is accepted without a number from this machine |
| Describe-search interaction | Reviews 1, 3, 4, 6: never switch silently, show which layer produced the list. Review 7: automatic fallback on zero keyword hits, with a banner | Keyword results instantly, semantic results in a separate labelled section or behind an explicit state banner. Resolved as D44 |
| Forking Ortu | Review 4: reject, its architecture is built around a small popup. Review 2: more serious than the plan allows; if the window fails, a fork beats an AutoHotkey core with a bolted-on Rust window. Review 5: the question is mis-framed, since a fork answers neither Gate B nor the window | Review 5's framing is adopted, and review 2's point stands: the hybrid of an AutoHotkey core plus a separate Rust window is the worst option if the window fails, because it means two processes, IPC and two toolkits |

### 17.8 One review not adopted

Review 7 arrived with a full design attached: an exact colour palette, two named
fonts, a 1200 to 1440 pixel baseline, number-key tab shortcuts, an inspector pane
and a cloud embedding stand-in. Some of those may be good ideas later. None of
them are owner requirements, and adopting a design nobody asked for would be
exactly the failure this document exists to prevent. Only its memory accounting
and its per-kind row thinking were taken.

---

## 18. Image handling, 20 November 2026

Owner decision: an image row shows a tiny preview, with an option to review it at
full size. Full size is never rendered inside the app's window; it opens in the
operating system's image viewer.

### 18.1 Why this is right

Image rendering is where a rich window loses its memory budget. A decoded
1920x1080 screenshot is about 8 MB in memory; a 64-pixel thumbnail is about
12 KB. Holding only thumbnails keeps the image case at a few hundred kilobytes at
rest instead of thousands of megabytes while scrolling. It also delivers zoom and
pan for free, which are expensive to implement and were never in the requirements.

### 18.2 Correction: the picture is a file, not a database row

An earlier version of this section said the original bytes must still be stored in
the database. That was wrong, and the specification already says otherwise, at
lines 74 to 80: "Each image is saved at once as a PNG in the Inbox folder, before
the card is written" and "File name: date, time, source app and 4 characters of
the fingerprint".

So the picture is a file outside the database and always was. The card holds the
path. Nothing about this decision changes that, and it means "full size never
inside the app" was never a change of storage at all, only of rendering.

The bytes must still be stored as a file, because pressing Enter on an image has to
put the real image back on the clipboard, and that path was measured working: 20 of
20 and 10 of 10 verified pastes. The rule is "never decoded in the window", not
"never kept".

### 18.2a Which images are stored: copied ones only

Owner instruction, 20 November 2026: "I don't copy whole pages along with their
images. I copy whole pages mostly for their text. If I need images I copy them
separately."

This settles the addendum's open Section 2 in favour of the rule that was already
in the spec, and it turns what looked like a limitation into intended behaviour:

- An image is stored only when the picture is the whole copy.
- A page copy carrying both text and a picture stores the text and discards the
  picture.
- The Images tab therefore holds deliberate copies only: screenshots and pictures
  copied on their own. A few hundred is the expected size, which is why browsing
  by hand is the right interaction rather than searching.
- Images are not given to the AI layer and are never retrieved by meaning. They
  remain findable by keyword through source app and window title, spec line 93.

Consequence for the requirement list: R5 covers links, text, code, tables and web
pages only. R7 still covers images, by way of the preview.

Two specification clauses are changed by this, both owner clauses. Spec line 91
says "Rows have no thumbnails", and spec line 125 parks "image thumbnails" as out
of scope. Thumbnails are now in v1, and the "no thumbnails" sentence no longer
holds.

The decision must also be stated in the application's own description near the
top, so the tool cannot advertise a capability it does not have. That is done in
README.md, section "Images are deliberately different, and this is not a bug".

### 18.3 Costs this decision accepts

| Cost | Detail |
|---|---|
| Looking at full size is not a one-second action | An OS viewer is a process launch, typically 200-800 ms cold, and it takes focus. Acceptable for rare use; the round trip should be timed rather than assumed |
| Temporary copies leave the folder | Windows viewers commonly write a temp copy before display, which breaks the everything-in-one-folder policy for that image. To be acknowledged; not necessarily blocked |
| Thumbnail generation is capture-path work | Decoding a 0.5-2 MB image takes roughly 10-50 ms, so thumbnails must be generated in the background queue, never on the capture thread |

### 18.4 The risk this decision does not remove

Thumbnail size is the remaining question, and it is not answered by choosing an
external viewer. At 32 pixels a chart is a coloured smudge, and R7 fails for
exactly the material that is hardest to identify by text. Images probably need
rows around 96 to 128 pixels, or a gallery layout of their own, which contradicts
a two-line row for every kind.

This is now a Gate C question with a measurement attached: at what thumbnail size
can an image be recognised in about one second, and what does a 20 000-item
history of that size cost in layout and memory.

### 18.5 The Images tab is a grid (21 November 2026)

Owner instruction: the Images tab is a grid of previews rather than rows of text.

This is the first place where the product departs from a uniform row shape, and it
is the stronger form of R7. A text row can describe a picture but cannot let anyone
recognise it in a second; a grid lets the eye do the work. Keyboard behaviour stays
identical to every other tab, so the difference is layout only.

The preview pane keeps showing the selected picture, per spec line 90, as a fitted
preview rather than the original at full resolution. D46 still holds: full size
opens outside the window.

One point is still open and is recorded as such in D48: the rule for whether images
also appear in the All tab. It is a one-line filter and does not block anything.

---

## 19. Ortu measured on this machine, 21 November 2026

Section 17.4 promised this as "the cheapest evidence in the project". This is the
measurement. It was taken while Ortu was in daily use, with its window open in the
background and the user working in a browser, on a machine with 63.9 GB of RAM and
48 GB free.

Installed version: 2.1.0. Section 1.2 records 2.0.0 dated 2026-06-24; the installed
build is newer, so the earlier note was drifting.

### 19.1 Memory, in three measures, because they differ by 100 MB

Ortu is 8 processes: Ortu.exe plus 7 msedgewebview2.exe children.

| Measure | Whole tree | Ortu.exe alone |
|---|---|---|
| Private working set (Task Manager "Memory" column) | 207.7 MB | 8.8 MB |
| Private commit (private bytes) | 310.3 MB | 10.6 MB |
| Working set (includes engine code shared with other apps) | 543.2 MB | 41.5 MB |

Per process, private working set, measured 21 November 2026:

| Process | Role | Private WS |
|---|---|---|
| msedgewebview2 12480 | renderer, active | 70.4 MB |
| msedgewebview2 15884 | renderer, idle | 52.4 MB |
| msedgewebview2 11536 | browser | 47.6 MB |
| msedgewebview2 12220 | network utility | 12.2 MB |
| msedgewebview2 12236 | gpu process (software) | 11.4 MB |
| Ortu.exe 12248 | native shell | 8.8 MB |
| msedgewebview2 12192 | storage utility | 3.2 MB |
| msedgewebview2 10800 | crashpad handler | 1.7 MB |
| **tree** | | **207.7 MB** |

**Which measure to use, and a correction.** Private working set is the honest figure
for a budget that a user can verify, because it is what Task Manager displays and
what the user will compare against. Working set double-counts pages shared between
processes and overstates. Private commit counts pages that are paged out and may
never be resident.

An earlier version of this section claimed that Ortu "exceeds the entire budget by
more than half again", using private commit, 310.6 MB. On private working set the
figure is 207.7 MB. Against a 150 to 200 MB budget that is 4 percent over the top of
the range, not 50 percent over. The direction of the conclusion is unchanged; its
size was overstated, and the units were not ones the owner could check against Task
Manager. Corrected rather than annotated away.

**What this means for R1.** The budget still fails, but for a different reason than
first written. 207.7 MB is a warm web view with a small popup, no AI model, and a
28 MB database. Adding an int8 embedding model of about 64 MB, its ONNX runtime, and
a deliberately large window does not fit in 200 MB. So the failure belongs to the
model plus the large window, not to a 310 MB baseline.

R1 must also name its measure, because the three spread by 335 MB across the tree.
Proposed wording: private working set of the whole process tree, window hidden. This
paragraph is the reason the measure is stated rather than assumed.

Three other applications on this machine also run WebView2 and shared 13 further
processes at the time of measurement (Portmaster 6, handy.exe 7). Any memory figure
quoted for a WebView2 application must be attributed by parent process, or it will
be wrong. A naive total of all msedgewebview2.exe processes on this machine was
1 088 MB, which would have been a false result.

**A measurement trap, recorded because it produced a wrong number here.** The
performance counter `\Process(*)\Working Set - Private` returns seven instances all
named `msedgewebview2` with no `#N` suffix. A lookup keyed on instance name silently
keeps one and discards six, which produced a tree total of 121 MB in an intermediate
run. Any per-process counter read must be joined on process ID, not instance name.
The 207.7 MB above was read by ID from `Win32_PerfRawData_PerfProc_Process`.

### 19.2 CPU while hidden: the state that matters, measured three times

The first three attempts at this measurement are void. They watched
`Process.MainWindowHandle`, which for a Tauri application returns a 16 by 16 message
window that reports itself visible forever, so every run was labelled "window
visible" when both real windows were in fact hidden. Fault recorded as F57 in
`docs/FIXES.md`.

After the fix, Ortu's real windows were enumerated by class name and their visibility
tested directly. The table below contains only runs where every Ortu UI window was
confirmed invisible on every sample.

| Run | Duration | Samples with a visible window | CPU used | Percent of one core |
|---|---|---|---|---|
| Coarse sampler | 5 min | 0 | 11.9 s | 6.61 |
| Hidden-state test | 2 min | 0 of 231 | 8.52 s | 7.10 |
| Per-process attribution | 1 min | 0 | 3.56 s | 5.94 |

Spread: min 5.94, median 6.61, max 7.10 percent of one core. This agrees with the
independent cumulative figure: 2 238 CPU seconds over 8.8 hours of uptime is 7.06
percent of one core. Four measurements, two methods, one answer.

**Where the cost sits.**

| Process | Share of one core, hidden | Consistency |
|---|---|---|
| GPU process | 3.85 to 4.69 | Present in every run, continuous |
| Renderer | 0.00 to 3.44 | Intermittent; zero in one run, active in others |
| Browser process | 0.03 | Negligible |
| storage, network utilities | 0.00 | None |
| crashpad handler | 0.00 | None |

The GPU process is the constant. It consumes 3.9 to 4.7 percent of a core with
nothing on screen, in every run. The renderer's variability is consistent with timers
that fire, do work and go quiet again, which is why a single sample caught 28 percent
and another caught zero.

**What this means.** Hiding the window does not make a WebView2 application quiet. The
engine continues to composite and run work with no interface on screen. Whether it is
an animation, a timer, or the compositor repainting an off-screen surface is not
proven; what is proven is that the cost survives being hidden.

**The scale, honestly stated.** 6.6 percent of one core, sustained, is about 95
minutes of one core per day. On this machine, with 64 GB of RAM and a desktop power
profile, that is invisible. On a laptop it is heat, fan noise and battery. Neither
figure is alarming on its own; what is alarming is that the user has no way to turn it
off, and that the application never feels slow enough to prompt an investigation.

### 19.2a The GPU process is not using the GPU

Found while answering the owner's question "what is msedgewebview2 doing, just a
pretty window?". It changes how the CPU figures above should be read.

The GPU process belonging to Ortu is started with `--use-angle=d3d11-warp-webgl`, and
its browser process with `--disable-gpu`, and both renderers with
`--disable-gpu-compositing`. WARP is Windows' software rasteriser: it performs
Direct3D work on the CPU. So the process called "GPU process" is doing the rasterising
itself, on the processor.

Cross-checked against real GPU utilisation, sampled from `\GPU Engine(*)\Utilization
Percentage`:

| Process | CPU consumed | Real GPU engine utilisation |
|---|---|---|
| Ortu gpu-process 12236 | 4.10 percent of one core | 0.43 percent |
| Portmaster gpu-process 9436 | not measured | on the main adapter, not WARP |
| handy.exe gpu-process 1332 | not measured | on the main adapter, not WARP |

The GPU engine counters also separate the adapters by LUID. The machine's real GPU is
`0x0000bce3`, carrying 338 counter instances. Ortu's gpu-process sits on
`0x0000e485`, a second adapter present in the counter list with 65 instances, which is
where software adapters appear. Every other WebView2 application on this machine is on
the hardware adapter and started with `--use-angle=default`.

This machine is not the cause. It is a console session, not remote desktop, with an
AMD Radeon RX 9060 XT and working driver. Software rasterisation here is Ortu's own
configuration choice, most likely to avoid GPU driver incompatibility on other
machines, which is a common and defensible reason.

**Why this matters for our decision.**

1. It identifies what the idle CPU is actually spent on. Not animation frames being
   composited by a graphics card, but a compositor painting an off-screen surface with
   general-purpose CPU instructions, continuously, for a window nobody can see.
2. It makes the 6.6 percent a worst case rather than a typical one. A WebView2
   application that uses the hardware adapter would very likely idle cheaper, and the
   GPU process might idle near zero. This has not been measured and is stated as
   expectation, not result.
3. It does not excuse the default. Turning the GPU off is a choice that costs the
   user a measurable share of a core forever, and nothing in the interface tells them.

For Gate C this adds a fourth question, and it is cheap: measure our own window with
hardware acceleration on and with it off, so that the cost of the fallback is known
before anyone ships it as a compatibility measure.

### 19.3 Consequences for the requirements

R8 stands, and it is now stronger than a reporting obligation because the hidden state
has been measured and fails a reasonable standard:

R8. With every application window hidden or minimised, the process tree must use
effectively no CPU. Measured, not asserted, with the windows confirmed invisible by
enumeration.

Ortu fails R8 as written: 5.94 to 7.10 percent of one core while fully hidden.

**What this does and does not prove about our own design.**

It does not prove that a web view is unusable. WebView2 supports explicit suspension
and memory/resource target levels, and a window that is destroyed rather than hidden
does not consume a renderer at all. What it proves is the default behaviour, and the
default is not acceptable for a tool that runs from login to shutdown.

It does prove that "we will hide the window" is not a sufficient design. Spec line 88,
"It stays loaded and hidden between uses", must therefore be paired with a measured
idle requirement in Gate C, using the same enumeration technique that exposed this.

That gives Gate C four questions of equal weight rather than one:

1. Memory for the whole process tree, hidden and visible, stated as private working
   set.
2. Idle CPU for the whole process tree, hidden and visible.
3. Open-to-visible time, which has still never been measured because every attempt so
   far failed on the visibility test.
4. Idle CPU with hardware acceleration on and off, so the cost of the software
   fallback is a known number rather than an inherited default (19.2a).

### 19.4 What is still to be measured

- Open-to-visible time. Never measured. Three attempts failed on the window probe
  (F57), and a fourth, corrected attempt ran for ten minutes and recorded no
  transition because the key the owner thinks of as Win+V does not reach Ortu
  (D50). This number is now lower value than it was: Gate C will measure our own
  window, and Ortu's figure would only have been a proxy for it.
- Whether a WebView2 window that is destroyed rather than hidden behaves differently
  from one that is hidden. This is the mitigation that could rescue a web view, and it
  is untested.
- Whether Ortu's settings offer a suspension or throttling option. Not examined.
- What a WebView2 window costs with hardware acceleration on, rather than on the
  software adapter Ortu selects (19.2a). Expected to be materially cheaper; unmeasured.
- Whether registering Win+V ourselves coexists with Windows' own clipboard history,
  which responds to that key at system level without registering it. Cheap to test;
  recorded as an open question in D50.
- Whether memory grows over days. Working set was flat at about 527 MB across every
  run, and 8.8 hours of uptime produced no evidence of a leak, but the longest
  continuous observation was five minutes.
- What the CPU bursts actually are. The rhythm and the cost are measured; the cause is
  not. Establishing it would mean reading Ortu's frontend source, which is out of
  scope for this project.

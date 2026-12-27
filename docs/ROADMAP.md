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

---

## 20. Capture & Paste-Back — Next Increment (CAPTURE_PLAN.md)

Three tracks, two autonomous, one gated by owner consent. See `docs/CAPTURE_PLAN.md` for full detail.

### 20.1 Track A — Synthetic-Only Increment (Autonomous, No Approval Needed)

**Goal:** Exercise the capture pipeline end-to-end with synthetic payloads, disposable DB, zero clipboard touch. Split into **pre-FTS-fix** (punctuation-free, runs today) and **post-FTS-fix** (punctuation-inclusive, requires M-B1).

| Task | File | Verification Gate (single command) | Status | Runs |
|------|------|------------------------------------|--------|------|
| A1-pre | `gate_c_proxy/synthetic_capture/capture_pipeline_pre.ahk` | Run → `capture_pipeline_pre_results.txt` contains `ALL_ASSERTIONS_PASS` | TODO | Today |
| A2 | `gate_c_proxy/synthetic_capture/clipboard_notification_probe.ahk` | Run → `notification_probe_results.txt` contains `ALL_ASSERTIONS_PASS` | TODO | Today |
| A3 | `gate_c_proxy/synthetic_capture/paste_payload_builder.ahk` | Run → `paste_payload_results.txt` contains `ALL_ASSERTIONS_PASS` | TODO | Today |
| A4-pre | `gate_c_proxy/synthetic_capture/full_roundtrip_pre.ahk` | Run → `full_roundtrip_pre_results.txt` contains `ALL_ASSERTIONS_PASS` | TODO | Today |
| A1-post | `gate_c_proxy/synthetic_capture/capture_pipeline_post.ahk` | Run → `capture_pipeline_post_results.txt` contains `ALL_ASSERTIONS_PASS` | TODO | After M-B1 |
| A4-post | `gate_c_proxy/synthetic_capture/full_roundtrip_post.ahk` | Run → `full_roundtrip_post_results.txt` contains `ALL_ASSERTIONS_PASS` | TODO | After M-B1 |

**Milestone M-A1-pre: Synthetic capture pipeline green (punctuation-free)**
- `capture_pipeline_pre.ahk` prints `ALL_ASSERTIONS_PASS`
- `clipboard_notification_probe.ahk` prints `ALL_ASSERTIONS_PASS`
- `paste_payload_builder.ahk` prints `ALL_ASSERTIONS_PASS`
- `full_roundtrip_pre.ahk` prints `ALL_ASSERTIONS_PASS`
- All four outputs committed under `gate_c_proxy/synthetic_capture/` with timestamps

**Milestone M-A1-post: Synthetic capture pipeline green (punctuation-inclusive)** — **Requires M-B1 first**
- `capture_pipeline_post.ahk` prints `ALL_ASSERTIONS_PASS`
- `full_roundtrip_post.ahk` prints `ALL_ASSERTIONS_PASS`
- All outputs committed under `gate_c_proxy/synthetic_capture/` with timestamps

**What M-A1-pre proves:** Storage layer duplicate detection via `DuplicateLookup`, UNIQUE constraint enforcement on `fingerprint` (current behaviour throws), FTS+LIKE search (alphanum tokens), fetch, paste-payload byte-equality, notification plumbing — all headless, zero clipboard. No `count`/`last_copied`/`source_app` columns exist in current schema.
**What M-A1-pre does NOT prove:** Punctuation-heavy FTS queries, real clipboard formats, locking/retries, delayed rendering, auto-paste, window drawing.
**What M-A1-post adds:** Punctuation-inclusive FTS queries (hyphens, colons, parens, quotes, prefixes, paths, mixed-script) with `SanitizeFTS5` + `LikeScan` fallback.

### 20.2 Track B — FTS Error/Punctuation Fix (Implemented)

**Problem (was):** `FTSSearch` swallowed genuine SQLite errors (e.g., bare hyphen → `SQLITE_ERROR "no such column"`) and returned 0 rows → user saw "no results" for valid punctuation queries.

**What shipped** (`modules/database.ahk`, commit `769a3f1` "fix(database): surface Query errors and sanitize FTS5 input"):
1. `Query` (lines 144–147): after the `sqlite3_step` loop, if `rc != 101 (SQLITE_DONE)`, throws `Error("query failed (" rc "): " msg)` via `sqlite3_errmsg`. Genuine errors now surface instead of silently yielding 0 rows.
2. `SanitizeFTS5` (lines 349–360): trims and collapses whitespace, maps empty input to `""`, and per-token double-quotes with internal `"` doubled.
3. `FTSSearch` (lines 362–370): tries raw `MATCH` first; on error retries once with `SanitizeFTS5(query)`. If the retry fails, the error propagates to the caller. Sanitisation is retry-on-error, not pre-query. No `LikeScan` fallback and no logging inside `FTSSearch`.
4. No schema change, no other module edited.

**Evidence:** punctuation FTS cases in `tests/t_cards.ahk:190-211`; `gate_c_proxy/synthetic_capture/fts_search_test.ahk` reports `ALL_ASSERTIONS_PASS` (gitignored evidence).

**Milestone M-B1: FTS error surfacing + punctuation rule implemented** — **DONE**
- `Query` throws on any `sqlite3_step` rc other than `SQLITE_DONE`; error text includes rc and `sqlite3_errmsg`.
- `SanitizeFTS5` handles empty input, whitespace collapse, and inner-quote doubling; `FTSSearch` retries with it and propagates failure.
- Diff limited to `Query` step-error throw, `SanitizeFTS5` helper, and `FTSSearch` wiring; no schema change, no other module edited.
- Punctuation queries covered by `tests/t_cards.ahk:190-211` and pass in the synthetic capture harness.

**Not implemented (originally planned, dropped):** the `gate_c_proxy/fts_fix/run_matrix.ahk` 12-case B1–B12 matrix (file does not exist); the `LikeScan` pre-query/fallback design inside `FTSSearch`; pre-query sanitisation (only retry-on-error sanitisation shipped).

### 20.3 Track C — Real-Clipboard Spike (Disclosure Only — DO NOT RUN)

**Single smallest test:** `gate_c_proxy/real_clipboard_spike/one_copy_roundtrip.ahk` (not written).

**Owner must explicitly confirm before any run:**
1. **Bytes READ:** All formats at copy moment (`CF_UNICODETEXT`, `CF_HTML`, `CF_HDROP`, `CF_PNG`), ≤100 KB text / ≤10 MB image. No `ClipboardAll`.
2. **Bytes WRITTEN:** Disposable `gate_c_proxy/real_clipboard_spike/spike.db` (+ WAL/SHM). Not production `history.db`.
3. **Lifetime:** < 30 seconds. Row deleted, DB files deleted, clipboard cleared before script exit.
4. **Ditto/clipboard_tts/keyboard_remap/volume-control WILL capture:** original copy, our programmatic write, the paste — as new history entries. Cannot suppress.
5. **PIN encryption: NOT IMPLEMENTED.** Data is plaintext. No protection.
6. Owner chooses copy content and target app. Script runs from owner's interactive desktop.

**Milestone M-C1: Real-clipboard spike executed with owner consent** — **NEEDS-USER-APPROVAL**
- Spike prints `SPIKE_COMPLETE` with: bytes read, formats, DB path, delete confirmation, paste verified
- Owner confirms no unexpected side effects
- No commit — spike code and DB remain in `gate_c_proxy/real_clipboard_spike/` only

### 20.4 Dependency Order (Corrected)

```
Track A-pre (A1-pre, A2, A3, A4-pre) ──► Can start TODAY (current module, punctuation-free only)
       │
       │ needs SanitizeFTS5 + Query error throw for punctuation correctness
       ▼
Track B (M-B1) ───────────────────────► Plan ready; implement after owner approval
       │
       │ enables punctuation-inclusive synthetic tests
       ▼
Track A-post (A1-post, A4-post) ─────► Runs AFTER M-B1 (fixed module)
       │
       │ enables real-clipboard search to not silently fail
       ▼
Track C (M-C1) ──────────────────────► Disclosure only; runs only after A-post+B green + explicit owner consent
```

---

## 21. Bekko Meaning-Search — Synthetic Stage (2026-12-16)

Spec: `docs/SPEC.md`. Scope is an optional fourth picker mode, off by default, injected only in synthetic/disposable encrypted-store harnesses. No production wiring, no real history, no downloads, no D40 completion, no real-clipboard test, no focus-stealing window suite. Assumptions A1–A12 in SPEC §0 must be accepted or rejected before implementation.

Single gate command for this section: `powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_meaning_gate.ps1`. It must never fetch files; missing pinned runtime/model reports `ENV_MISSING`.

### M1 — Protocol, sidecar and nonblocking transport (HIGHEST RISK; all later work waits)

Files: `modules/meaning_proto.ahk`, `modules/meaning_sidecar.py`, `tests/t_meaning_sidecar.py`, `modules/meaning_runtime.ahk`, `tests/t_meaning_runtime.ahk`.

**Done when:**
- AHK/Python frame fixtures agree byte-for-byte; malformed/oversized/unknown frames fail with fixed codes and no text in logs.
- Sidecar accepts only the pinned model/tokenizer SHA-256 and pinned package versions, returns dims 256 normalized vectors, chunks long items without truncation, and fails missing env with no download/network attempt.
- Runtime completes real HELLO/EMBED/CACHE/RANK/SHUTDOWN over the current-user-only overlapped pipe while a timer observes progress; no synchronous pipe call occurs in timer/test callback.
- Killing/malformed/exiting sidecar yields unavailable state, cancels callbacks, and leaves no child process; repeated clean runs leak no process/temp file.

**Stop condition:** if M1 cannot demonstrate reliable nonblocking transport, do not start M2–M4; report the failed experiment and revisit the runtime assumption.

### M2 — Sealed vector storage and resumable indexer

Files: `modules/meaning_store.ahk`, `tests/t_meaning_store.ahk`, `modules/meaning.ahk`, `tests/t_meaning_indexer.ahk`.

**Done when:**
- Schema/triggers/transactions pass disposable CVLT store tests: all chunks commit atomically, only one generation activates, relevant input changes invalidate, irrelevant pin/time changes do not, delete removes vectors under `secure_delete`.
- Wrong PIN/tamper are refused; scanning every test artifact finds no plaintext synthetic marker, vector pattern, standalone SQLite/vector/cache file, or content in logs.
- 1,000-item stop/reopen resumes from ready count without duplicate work; partial chunks never rank; post-activation additions show pending and disappear from candidates until ready.
- Real small multilingual integration returns the expected semantic target; failure clears meaning results, enters fixed unavailable code and retries cleanly without keyword fallback.
- Synthetic capture-queue interleaving during indexing loses no jobs, keeps handler duration under target, drains worker, and touches no clipboard API.

### M3 — Picker mode integration (headless hidden only)

Files: `modules/picker.ahk`, `tests/t_picker_meaning.ahk`.

**Done when:**
- Without injected provider no fourth control/existing behavior changes; with provider `Meaning search (beta)` exists unchecked each start, and checking it unchecks both keyword toggles (and vice versa).
- Hidden `_Build` test never calls `Show/Open`: blank, building, searching, results, incremental pending, unavailable and query-too-long statuses match SPEC §5 wording.
- Debounce/stale token/mode-switch/close races never let an old callback paint; page append and tab/time filters pass; delete/pin refresh correctly.
- Existence and behavior of exact, any-word and typo/suffix APIs/results remain unchanged on the same disposable DB.

### M4 — Gate-grade 20,000-item measurement and final gate

Files: `tests/t_meaning_measure.ahk`, `tests/meaning_measure.ps1`, `tests/run_meaning_gate.ps1`.

**Done when:**
- Gate runs base headless suite plus all new headless tests with no window suite/clipboard/hotkey/paste; only measurement shows a synthetic `NoActivate` window and aborts on foreground change.
- Measurement builds 20,000 synthetic items into a disposable encrypted store (or reports `SCALE_NOT_PRACTICAL` with exact failure/largest N), indexes/resumes, and records raw cold/warm query timings including debounce and paint completion.
- Recursive PID-tree sampler (all descendants, exact root PID, 100 ms) retains raw per-process samples; independent recomputation matches reported peak/percentiles and labels peak as observed lower bound.
- Report lists pinned hashes/config, cold/process-cold caveat, warm/cold p95/max, peak MiB, raw path, `PERF_PASS/FAIL` against A9, synthetic/D40/cross-language limitations.
- `MEANING_GATE_PASS` appears only when every correctness/artifact/raw/performance check passes; otherwise nonzero exit with named failure.

### M5 — Factual integration record

File: `docs/BEKKO_INTEGRATION.md`.

**Done when:**
- Document records only measurements produced by M4, with gitignored raw paths and configuration/hash provenance; no prefilled numbers.
- It states this is synthetic harness-only, does not complete D40, does not approve real history or real clipboard, and warns cross-language synthetic hit@10 is 0.55 (weak).
- Acquisition/setup is documented as an explicit owner action outside runtime; no auto-download/fallback path exists.

**Dependency order:** M1 → M2 → M3 → M4 → M5. M2 and M3 files are disjoint but M3 uses M2's provider contract; do not parallelise M2/M3 until the contract is frozen after M1.

### §21 Addendum — owner review changes (2026-12-16)

**Status: no implementation approved yet.** The owner asked to see complete revised assumptions A1–A12 and implications before implementation. `docs/SPEC.md` §0 carries the revised assumptions; this addendum records the scope/measurement corrections without rewriting the section above.

**Superseding corrections:**
- **M3 control is harness-only:** `Meaning search (beta)` exists only in the synthetic harness, off every launch, never in the product picker; `clipboard.ahk` stays unchanged. Existing exact, any-word, typo/suffix search, kind/time filters and app/title metadata search (including images) remain untouched.
- **M2 chunking/clarity:** 126 content tokens is a chunk size, never a history or item-size cap. Long items are chunked and mapped to parent; empty/whitespace items, items over the separate 4 MiB UTF-8 guard, over-long queries and temporarily pending incremental items are explicitly unsearchable/refused and reported, never silently truncated.
- **M2 incomplete/model/restart behaviour:** new model/tokenizer/config or input version builds a full generation before atomic activation; old active generation serves meanwhile, then retired vectors delete securely. Ready rows survive sealed-store restart, pending resumes, errors remain visible until retry, and partial items never rank.
- **M1/M2 pass/backlog proof:** enqueue timing alone is insufficient. Active-indexing tests measure synthetic handler duration against 2 ms, queue depth/age/drain and capture-to-durable-sealed-save latency (including flush), reporting all failures/backlogs; this is still not a real clipboard test.
- **M4 measurement scope:** remove `NoActivate` and any claim hidden timing proves visible painted results. Initial measurement is fully hidden `_Build`; it records full query-to-list-update stage times (debounce, IPC, embed, rank, row hydration) as an approximation, compares with the rough one-second goal, and marks visible timing `PENDING_OWNER_WINDOW_TEST` for a later attended window test when the owner is available.
- **M4 memory/sampling:** include app, sidecar/model and loaded synthetic index in recursive whole-tree samples; start at 100 ms and sample finer if practical, retain raw per-process samples and actual interval, report exact bytes plus MB and MiB without equating 200 MB and 200 MiB, and call the reported peak the highest observed value/lower bound. Prior ~116 MiB at 320 items does not cover finished integration.
- **M4 targets/budget:** 500 ms warm p95 is a stretch target, not a hard requirement; memory is reported against the unchanged roughly 150–200 MB budget. The 20-minute window is only initial measurement budget and never skips correctness checks; stretch/budget misses are reported separately and do not alter correctness verdicts.
- **M1/M5 pinned artifacts:** model, tokenizer, configuration, package versions and SHA-256 hashes are pinned in SPEC §2; no cloud, automatic download, fallback or real clipboard/history access.

**Reconciliation done when:**
- Owner sees complete A1–A12 with implications and gives explicit implementation approval; until then no source/test implementation starts.
- All later M1–M4 work and gate output follow the superseding corrections above, with correctness evidence independent of measurement budget and visible timing left explicitly pending.
- `docs/BEKKO_INTEGRATION.md` reports units, sampling interval/raw paths, highest-observed peak and pending visible test honestly; no hidden approximation is labelled visible proof or D40 evidence.

### §21 Approval confirmation — 2026-12-16

**Status: A1–A12 approved with four changes; synthetic harness-only prototype implementation authorized after SPEC revision.** This confirmation supersedes the earlier addendum's 4 MiB cap, full-build activation and secure-deletion wording; it does not approve real clipboard/history or product-picker activation.
- **A4:** No 4 MiB/item-length exclusion; preserve full storage and searchability using bounded-memory streaming/chunking, refuse over-long queries clearly without truncation, and escalate any unavoidable searchable-content limit.
- **A5:** Unthresholded results are labelled potentially unrelated; include hard-negative queries and preserve all keyword modes, filters and image app/title metadata search.
- **A6:** Fixed-snapshot generation activation has a bounded deadline that arrivals cannot extend; retirement removes derived rows only, never original history, with no physical-erasure claim.
- **A8:** Full residency is allowed only for initial fit-based measurement; bounded-cache or encrypted-store streaming supports growth. All other approved constraints remain, including 500 ms stretch, hidden timing not visible proof, 20-minute measurement budget, pinned artifacts, encryption and no skipped correctness checks.

---

## 22. Picker visual redesign + image thumbnails (2026-12-19)

Spec: `docs/SPEC.md` §11 (assumptions A1–A11 there are the decision record). UI-only slice on `modules/picker.ahk` plus a new `modules/thumbs.ahk`. No capture/storage/paste changes; image bytes never altered, never written to disk by the preview path. HEAD at start: 303a159; docs/* and tests/run_tests.ps1 deliberately uncommitted and left so.

Prior-slice limitation lifted for this slice, by owner request: "documented native control options only, no custom draw" (commit 00fb76f) had left Tab3 and the StatusBar native light. Chosen approach (SPEC A2): substitute dark-capable **native** controls — a Text-control tab strip and a bottom Text status line — rather than custom painting. Still no owner-draw.

### M-UI1 — Thumbnail engine standalone

Files: `modules/thumbs.ahk`, `tests/t_thumbs.ahk`.

Done when:
- `Thumb.Fit` returns aspect-preserving fits for landscape/portrait/square inputs and a `{ok:false}` for zero-size dimensions; pure, no GDI calls.
- `Thumb.Letterbox` decodes a synthetic PNG to a 40×40 letterboxed HBITMAP and returns `{ok:false, reason}` (never throws) for junk, truncated and empty bytes.
- Cache bound holds: inserting 100 entries leaves at most 64 live (placeholder aside) and evicted entries' handles are destroyed (GDI object count stable across churn).
- A before/after scan of the repo and the temp dir shows no new `.png`/`.bmp`/`.tmp` file was created anywhere by the test.

### M-UI2 — Theme, columns, typography, responsive layout (picker, no images yet)

Files: `modules/picker.ahk`, `tests/t_picker_ui.ahk`. Depends on M-UI1 (ImageList seam), not on M-UI3.

Done when:
- Hidden `_Build` on a disposable test DB shows exactly three columns — Kind, Item, Age — and no row text contains the old Details content (app name, `x2`, size suffix, pin star).
- Every control reports the dark palette (window/controls `#2E2E2E`/`#323232`, text `#D8D8D8`); tab strip is Text controls whose labels carry `(count)`; status line is a Text control showing the unchanged `Picker.StatusText` wording.
- Font is s11 and rows are ~40 px tall; window defaults `w1060 h620`, `+MinSize760x440`.
- `_OnSize` invoked directly at minimum size: no control overlaps, the right checkbox is inside the client rect (fixing the existing x=730 overflow), and the sum of column widths is within the list width (no horizontal scrollbar).
- The existing suite `tests\run_tests.ps1` still ends `SUITE_VERDICT=ALL_PASS` (18 files, counts pasted to the report); `t_picker_vague`/`t_picker_similar`/`t_format` untouched and green.

### M-UI3 — Image thumbnails and preview pane

Files: `modules/picker.ahk` (same file as M-UI2 — serialized after it), `tests/t_picker_images.ahk`.

Done when:
- With a stub loader returning synthetic PNG bytes, an image row carries a non-placeholder thumbnail icon; a text row carries none; a note row (`image_path=""`) gets the placeholder and keeps `[IMAGE NOTE]` preview text.
- Selecting an image row hides the text Edit and shows the Picture control sized to an aspect-preserving fit of the preview pane; selecting a different (text) row restores the wrapped text preview — both driven from the one `_OnFocus` update point.
- A loader refusal or junk bytes produce the placeholder icon plus the preview fallback line `[Image preview unavailable: <reason>]`, with no dialog, no crash, no window-suite run.
- Resizing re-fits the current image preview; `Picker.Close` releases every cached HBITMAP and the ImageList (GDI count returns to baseline).
- The disk scan again shows zero new image/temp files; more than 64 image rows on screen keeps the thumbnail cache at its bound.
- With no loader attached, opening and browsing image rows still works (placeholder + text preview), proving the picker has no hard dependency on the product's store.

### M-UI4 — Product wiring and local commit

Files: `clipboard.ahk` (one line), commits.

Done when:
- `ShowWindow` passes `Store_LoadPicture` to `Picker.AttachImageLoader` beside the existing `Picker.deletePayload` wiring; `clipboard.ahk` diff is that one line.
- Full regression: `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` with the 18 pass counts pasted, plus the three new tests run directly with their pass counts pasted; `t_store_picker.ahk` NOT run (focus-stealing; owner's call).
- All new/changed source and tests committed locally (no push; docs/* and tests/run_tests.ps1 untouched by the commit); the owner restarts the app to judge the appearance.

Dependency order: M-UI1 → M-UI2 → M-UI3 → M-UI4. M-UI2's test (t_picker_ui.ahk) and M-UI3's test (t_picker_images.ahk) may be written in parallel once picker.ahk's M-UI3 pass is done, but both touch only their own files.

---

## 23. HTML categorization + picker search UX (2026-12-20)

Spec: `docs/SPEC.md` §11.5 (HTML categorization) and §11.6 (picker search box). Two
parallel workstreams, disjoint files. **File-overlap note:** workstream 2's two tasks both
touch `modules/picker.ahk`, so they are serialised; workstream 2's tasks also both touch
`tests\t_picker_ui.ahk`, likewise serialised. No file is touched by both workstreams, so
the two workstreams may run concurrently.

Constraints carried from the owner: synthetic data only, never the live history DB or
live clipboard; no `CF_HTML` blob storage or rich-format replay; picker behaviour only
while the picker is visible; no migration rewrites existing rows.

### Workstream 1 — markup categorization and identity round-trip

**M-HT1 — byte-identical pipeline trace (evidence first).**
Files: `tests\t_html_trace.ahk` (new only).
Done when:
- Feeding a synthetic single-line `<div class="x">Hello</div>` and a multi-line synthetic
  document through `Product.IntakeText(...)` on a disposable DB yields
  `Cards.Full(id)["text_content"]` byte-identical to the input (both samples), and
  `Fmt.Preview(full, full["text_content"], 30)` differs from the input only by the
  documented `\r\n`→`\n` normalisation and the `... +N more lines` suffix.
- The paste path `Recall.Decide(full)` → `PlaceText(s)` → `A_Clipboard` returns the
  identical bytes for both samples, asserted by reading `A_Clipboard` back inside the test
  (synthetic clipboard write only, restored at the end; no live copy is read).
- The report states explicitly for the single-line sample whether any stage changed the
  bytes, and if so names it; a clean run is the proof the one-line appearance came from
  the browser, not the pipeline.
- `kind` recorded for the single-line sample is reported as observed before M-HT2 (expected
  `text`), then asserted `code` after M-HT2 lands.

**M-HT2 — markup detection rule.**
Files: `modules\kinds.ahk`. Depends on nothing; independent of M-HT1's result.
Done when:
- `Kinds._LooksLikeMarkup` implements §11.5.3 verbatim, and `Kinds.Detect` returns `code`
  for: single-line `<div class="x">Hello</div>`; a multi-line HTML document; single-line
  `<p>a</p>`; `</div>`-led closing fragment is **not** required to be markup (documented).
- `Kinds.Detect` still returns `text` for `"a < b"`, `I paid 5 < 10 for it`, `"<3"`, `"< "`,
  and for a 200-char prose paragraph containing a stray `<` mid-sentence.
- `Kinds.Detect` still returns `table` for the existing tab-aligned fixture and for
  `<table>…</table>` with `hasHtml=true`; `web` still returned for `"Hello world"` with
  `hasHtml=true` and no markup at position 0.
- `Kinds.Tidy`/`FingerprintText` for kind `code` leave tags intact (no stripping) and the
  single-line markup sample fingerprints identically before and after trailing whitespace.
- `tests\t_kinds.ahk` extended with all the cases above; the file's existing assertions,
  including "code before web" (`:78`), stay green; `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS`.

Out of scope for workstream 1: editing `modules\capture.ahk` unless M-HT1 proves a real
alteration (the trace shows capture stores `CF_UNICODETEXT` via `StrGet`, `capture.ahk:354`
— presumed lossless). If M-HT1 refutes that, M-HT3 is opened for `modules\capture.ahk`
only, and it blocks M-HT2's completion. **No `html_blob` write is added.**

### Workstream 2 — picker search box

**M-PH1 — placeholder root cause and fix.**
Files: `modules\picker.ahk`, `tests\t_picker_ui.ahk`. Must run before M-PH2/M-PH3 (same files).
Done when:
- The test asserts rendered state, not `.Value`: after `Picker._Build()` + `Show` + a
  forced `UpdateWindow`, `Picker.searchHint` reports `IsWindowVisible` true while
  `Picker.search.Value = ""` and focus is not in the box; and false after focusing the box
  or setting a non-empty value.
- The root cause is named in the test file's header comment as one of: z-order over the
  Edit, hint hidden before the first paint, `_UpdateSearchHint` reading focus too early, or
  `Visible:=false` initial state never re-evaluated — whichever the evidence shows.
- Regression: `t_picker_ui.ahk:230` (`Value = "Search…"`) still passes and the suite is green.

**M-PH2 — X clear button.**
Files: `modules\picker.ahk` (serialised after M-PH1), `tests\t_picker_ui.ahk`.
Done when:
- With a non-empty query the X control is visible and sits inside the search row without
  overlapping the Edit's text area; with an empty query it is not visible.
- Clicking X sets `Picker.search.Value=""`, cancels the pending `_ApplySearch` timer,
  refreshes immediately, and leaves the hint visible (empty + box not focused, or focused —
  the documented rule of §11.6.2 item 1 decides).
- Clicking X never changes the selected row beyond what the refresh does, and never fires
  `Picker._DeleteSelected`.

**M-PH3 — type-anywhere to search.**
Files: `modules\picker.ahk` (serialised after M-PH2), `tests\t_picker_ui.ahk`.
Done when:
- With the picker visible and the box unfocused, sending a printable key (`a`, `7`, `-`)
  focuses the box, appends that character, and arms the debounce; results reflect the new
  query after the timer fires.
- Every key in §11.6.2 item 4 leaves `Picker.search.Value` unchanged and `_FocusIsSearch()`
  false; each is asserted individually, including VK_DOWN/UP/HOME/END/NEXT/PRIOR/TAB/
  RETURN/DELETE/ESCAPE/F1/F12 and Ctrl+any-letter.
- With the picker hidden, sending a printable key changes nothing and no hotkey is
  registered or fired (assertion: `Hotkey` never called by the new code path — verified by
  no new `Hotkey(` occurrence in `picker.ahk`).

### Order and parallelism

| Task | Files | Depends |
|---|---|---|
| M-HT1 | `tests\t_html_trace.ahk` | none |
| M-HT2 | `modules\kinds.ahk`, `tests\t_kinds.ahk` | none (independent) |
| M-PH1 | `modules\picker.ahk`, `tests\t_picker_ui.ahk` | none |
| M-PH2 | `modules\picker.ahk`, `tests\t_picker_ui.ahk` | M-PH1 |
| M-PH3 | `modules\picker.ahk`, `tests\t_picker_ui.ahk` | M-PH2 |

Workstream 1 and workstream 2 run in parallel. Within workstream 2 the three tasks are
strictly serial because of file overlap. M-HT1 and M-HT2 are independent and may run in
parallel; M-HT1's trace result is required before the slice is declared complete.

Done when (slice): `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS`, the three picker
tasks' rendered-state assertions pass in a hidden window run, and no source file outside
`modules\kinds.ahk`, `modules\picker.ahk` and the two named test files is modified.

---

## 24. Picker freeze evidence + search reset (2026-12-20)

Spec: `docs/SPEC.md` §11.8 (freeze investigation protocol) and §11.9 (search reset).
Evidence report location: `docs\LOG.md`, section "## 2026-12-20 (orchestrator) - M-FR1 freeze evidence pass: verdict FREEZE_CAUSE=NONE_CONFIRMED" (replaces the planned `docs\FREEZE_EVIDENCE.md`).
Diagnostic artefacts actually built: `tests\t_freeze_probe.ahk` + `tools\run_freeze_probe.ps1` (planned names were `tests\t_picker_freeze.ahk`). Probe 12/12 PASS; full suite 22/22 ALL_PASS.
Priority order from the owner: **freeze and search first**, horizontal scrollbar stays open.

**Still-open item, not fixed in this slice:** the horizontal scrollbar is still visible in
the screenshot. `M-SV1` reports it with a measured column-width sum; fixing it waits for a
separate slice.

Also still open from `M-UI2`: the picker draws `#32770`-owned dialogs only through
`ShowWindow`/`AskPin`; no change here.

### M-FR1 — Freeze evidence pass (no fix, evidence only) — **COMPLETE**

Status: **COMPLETE**. Evidence report lives in `docs\LOG.md` ("M-FR1 freeze evidence pass",
ending `FREEZE_CAUSE=NONE_CONFIRMED`). Artefacts as built: `tests\t_freeze_probe.ahk` +
`tools\run_freeze_probe.ps1` (planned names below were `t_picker_freeze.ahk` /
`docs\FREEZE_EVIDENCE.md`). Probe: 12/12 PASS; full suite 22/22 ALL_PASS.
Mechanism verdicts recorded in that LOG section:
- stuck `refreshing` flag: REPRODUCED-shape / trigger-UNPROVEN;
- `OnMessage` stacking: REFUTED; timer starvation: REFUTED; sqlite blocking: REFUTED (WAL +
  `busy_timeout=3000`); `FileDelete` crash: REFUTED (all 6 sites `FileExist`-guarded);
- `#32770` from unguarded dismissal: REFUTED (real watcher tick is self-guarded; any throw
  would log+exit via `OnError(Fatal)`, not freeze);
- stray debounce: REPRODUCED and FIXED in M-SR1.

Post-sweep freeze note (M-SV1 follow-up): the authorized live sweep ran the owner
repro-shape sequence (tab cycles + image preview) without pausing or reproducing the
freeze — the trigger remains UNPROVEN, freeze stays OPEN.

Owner repro shape (verbatim, `docs\INTERVIEW.md` A2): ordinary use — opened the manager,
switched tabs, viewed image and web entries, clicked images to check previews, switched tabs
again — then frozen: completely unresponsive, window still dismissable. Note: not search
typing, not idle. Orchestrator analysis: dismissable-while-controls-dead matches probe P1's
stuck-`refreshing` no-op shape; trigger still UNPROVEN. Suspicion class narrows to the
image/thumbnail render + tab-switch path (e.g. `_Refresh`/`_MoveSelection` per-row preview
load on tab change) — the next probe should target that path specifically (timer/flag
lifetime across image-row preview click + rapid tab switches), still evidence-first.

Historical plan text (kept, not re-executed):

Files: `docs\FREEZE_EVIDENCE.md` (new), `tests\t_picker_freeze.ahk` (new). **No source file
is edited in this milestone.** Reads `docs\logs\startup_error.txt` if present.

Done when:
- `docs\FREEZE_EVIDENCE.md` reads `logs\startup_error.txt` (contents or "absent") and states
  whether the process died by `OnError(Fatal)`/`ExitApp` or survived with the window dead;
  a surviving process with an error line logged is reported as a contradiction, not resolved
  by prose.
- Each SPEC §11.8.2 mechanism (6 of them) is marked CONFIRMED or REFUTED with the artefact
  that decided it: for the headless ones, the test's printed measurement; for the dialog and
  LIVE ones, the enumeration/log excerpt or the explicit line "not reachable headless —
  requires LIVE".
- `tests\t_picker_freeze.ahk` proves headless: (a) 200 `_OnSearchChanged` bursts including
  0 ms and 250 ms gaps leave `Picker.refreshing = false` and `Picker.refreshPending = 0` at
  the end of every burst and `_Refresh` ran at least once per burst; (b) 20 `Open`/`_Dismiss`
  cycles leave no callback firing while hidden after the first `_CheckFocusLost`
  self-cancel — asserted by a counter that must stop growing; (c) a stray `WM_KEYDOWN` and
  `WM_MOUSEWHEEL` posted to the destroyed window after `Close` throws nothing and logs
  nothing; (d) after `Close` and a second `Open`, each `WM_KEYDOWN` increments the handler
  counter exactly once (bound-once assertion).
- `tests\t_picker_freeze.ahk` includes a timing section on 500 synthetic image rows that
  prints `refresh_ms_total`, `refresh_ms_max_row`, `loader_ms_max`, and passes at
  `refresh_ms_total <= 250` with every individual row `<= 50 ms`; the numbers are pasted
  into the report verbatim. If the ceiling fails, the milestone still passes **as
  evidence** — the failure is recorded as CONFIRMING mechanism 1 and M-FR2 becomes
  mandatory.
- The report ends with one line: `FREEZE_CAUSE=<mechanism id | NONE_CONFIRMED>` and, when
  it is `NONE_CONFIRMED`, requests exactly one LIVE session: open/close the picker 10 times,
  type and dismiss each way, then paste the log.

### M-FR2 — Confirmed-cause fix — **SKIPPED** (not failed; no cause confirmed)

Status: **SKIPPED**. `M-FR1` returned `FREEZE_CAUSE=NONE_CONFIRMED`, so nothing here was
executed; the freeze stays **OPEN** with `tests\t_freeze_probe.ahk` as the standing gate.
Owner repro shape now on record (`docs\INTERVIEW.md` A2, summarised in M-FR1) narrows the
suspicion class to the image-preview / tab-switch path, but that is a lead, **not** evidence
naming a cause — so this milestone remains SKIPPED until a probe confirms a mechanism. Naming
the trigger still needs a confirmed probe cause; the M-SV1 live sweep is COMPLETE and did not reproduce the freeze.

Historical plan text (retained, not re-executed):

Files: `modules\picker.ahk`, `tests\t_picker_freeze.ahk`. **Blocked unless `M-FR1` names a
cause.** Depends on M-FR1.

Done when:
- The fix names, in a comment above it, the mechanism id from SPEC §11.8.2 and the artefact
  from `docs\FREEZE_EVIDENCE.md` that proved it; the diff touches only the confirmed path.
- The regression test added in this milestone fails on the pre-fix file (stated with the
  failing assertion quoted) and passes after it — a fix without a failing-first assertion is
  not accepted.
- `Picker.Close` unregisters both `OnMessage` handlers registered in `_Build` and clears
  `refreshing`/`refreshPending` (SPEC §11.8.3 item 4), asserted by a `WM_KEYDOWN` after
  `Close` having no effect and by the flags reading `false`/`0`.
- `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` and the new test's counts are pasted;
  `Picker.Open`/`Close`/`_Dismiss`/`_OnPick` signatures are byte-identical in the diff.
- If `M-FR1` reported `NONE_CONFIRMED`, this milestone is **skipped, not failed**, and the
  freeze stays open with the inert diagnostics in `t_picker_freeze.ahk` as the standing gate.

### M-SR1 — Search reset on every dismissal path — **COMPLETE** (commit `7592b66`, parent `78f2dd6`)

Status: **COMPLETE**, committed locally as `7592b66` (parent `78f2dd6`). Net slice decision:
M-FR1 COMPLETE, M-FR2 SKIPPED (not failed), M-SR1 COMPLETE, M-SV1 COMPLETE (live sweep 31/31).
Delivered as planned, spec-letter aligned:
`Picker._ResetSearchState()` added (single reset point: query/hint/X only, filters untouched);
new `Picker.Hide()` wired through `Open`/`Close`/`_OnPick`/`_Dismiss`, with `LockNow`
delegating to `Hide()`; `clipboard.ahk` `ShowWindow` hide path now calls `Picker.Hide()`
(the sanctioned one-line diff); `_OnPick` reset runs strictly AFTER `onPick.Call` per SPEC
A11.9-2 item 5. Tests: `tests\t_picker_ui.ahk` section 10, 165/165; suite ALL_PASS 22/22.

Files: `modules\picker.ahk`, `tests\t_picker_ui.ahk`. Independent of M-FR1; do **not** run
concurrently with M-FR2 on the same file.

Done when:
- `Picker._ResetSearchState()` exists as the single reset point and is called from
  `_Dismiss`, `LockNow`, `_OnPick`, `Close`, and the `ShowWindow` hide path
  (`clipboard.ahk:299` — the one-line `Picker.gui.Hide()` becomes a call that also resets;
  if that needs a new picker method, `Picker.Hide()` is added and `ShowWindow` calls it, and
  the `clipboard.ahk` diff is that one line).
- Headless, for each of the six SPEC §11.9.2 item 1 paths: with `search.Value = "abc"`
  and a pending debounce, the path leaves `search.Value = ""`, `searchHint.Visible = true`,
  `clearBtn.Visible = false`, and no queued `_ApplySearch` fires afterwards (assert by
  sleeping past 180 ms and asserting the refresh counter did not change).
- The reset preserves filters: after `SelectTab(4)`, time combo `3`, `vagueCtl` checked,
  a dismissal + reset + `Open` still reports `kind` unchanged, `sinceUs` unchanged,
  `vague = true`.
- `_OnPick` order is asserted with a stub `onPick` that records the id, the current
  `search.Value` **at call time**, and the picker's visibility: the callback sees the id it
  was given and the window already hidden; the query is cleared afterwards.
- Clicking a result with a query typed pastes correctly: the stub's recorded id matches the
  selected row and `Picker.rows`/selection are unchanged by the reset.

### M-SV1 — Verification sweep: X button, placeholder, type-anywhere, no-overlap — **COMPLETE** (live sweep 31/31)

Status: **COMPLETE**. Owner-authorized live sweep ran clean: verdict
`LIVE_SWEEP :: PASS :: PASS_COUNT=31 FAIL_COUNT=0 | ALL_ASSERTIONS_PASS`, exit=0
(full report: `docs\LOG.md` "M-SV1 live sweep"). All live items live-verified:
placeholder render proof (hint hidden while focused, visible + non-zero after focus
leaves an empty box); X button lifecycle; real-keystroke typing into the search box;
REAL Escape dismissal with focus restore + query reset; owner repro-shape sequence
(Images tab → image-row select + preview → Web → Links → All) with the picker holding
foreground and the refresh flag clear afterwards; programmatic pick (hide + focus
restore + reset); re-show works; zero `#32770` dialogs from the sweep process.
Harness `tools\live_sweep.ahk` (disposable window, synthetic DB, no history recorded)
is gitignored. Per owner instruction A1: the sweep did NOT reproduce the freeze and
promises nothing about it — the cause stays open.

Files: `tests\t_picker_ui.ahk` only. Verification of already-shipped §11.6 behaviour; **no
source change expected**. If an assertion fails, the failing state is reported and a fix is
queued as a new milestone rather than patched here.

Done when:
- Placeholder: `_Build` + `Show` + forced `UpdateWindow` shows `searchHint` visible with
  `search.Value = ""` and focus outside the box, and hidden after a click into the box —
  asserted on rendered state (`IsWindowVisible`), not on `.Value`.
- X: visible exactly when `search.Value != ""`; clicking it empties the box, cancels the
  debounce, refreshes immediately, leaves the hint per §11.6.2 item 1, and never calls
  `Picker._DeleteSelected` (asserted with a counter).
- Type-anywhere: with the box unfocused, `a`, `7`, `-` each focus the box, append the
  character and arm the debounce; every exclusion key of §11.6.2 item 4 leaves
  `search.Value` unchanged and `_FocusIsSearch()` false, asserted individually; with the
  picker hidden nothing changes and no `Hotkey(` call is added to `picker.ahk`.
- No-overlap: `_OnSize` driven directly at 760×440 and at 1060×620 reports no overlapping
  control rectangles for the search row (Edit, X, combo, both checkboxes) and at least one
  test that would fail if `clearBtn` were moved back to the fixed `x416`.
- Horizontal scrollbar: the test prints the column-width sum against the list client width
  and `SM_CXVSCROLL`; the result is recorded in the report as still-open evidence, and this
  milestone does not assert its absence (that belongs to the deferred fix).
- `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` with the touched file's counts pasted.

### Order and parallelism

| Task | Files | Depends | Headless? |
|---|---|---|---|
| M-FR1 | `tests\t_freeze_probe.ahk` (+ `tools\run_freeze_probe.ps1`), report in `docs\LOG.md` | none | partly — LIVE items labelled |
| M-FR2 | `modules\picker.ahk`, `tests\t_freeze_probe.ahk` | M-FR1 only if confirmed — **SKIPPED** | headless |
| M-SR1 | `modules\picker.ahk`, `clipboard.ahk` (1 line), `tests\t_picker_ui.ahk` | none — **COMPLETE** `7592b66` | headless |
| M-SV1 | `tests\t_picker_ui.ahk` (LIVE harness `tools\live_sweep.ahk`, gitignored) | M-SR1 (same file, serialised) — **CLOSED: COMPLETE, live sweep 31/31** | headless + LIVE |

Actual execution: M-FR1 ran first; M-SR1 landed on top of it (commits `7592b66` and
`b589076`). M-FR2 was skipped because no cause was confirmed; the freeze stays OPEN, its
repro shape recorded from `docs\INTERVIEW.md` A2, and the live sweep neither reproduced nor
explained it. M-SV1 live sweep passed clean (31/31, exit=0) and is CLOSED; report in
`docs\LOG.md` "M-SV1 live sweep".

M-FR1 runs first and alone (its result decides whether M-FR2 exists at all). M-SR1 may run
in parallel with M-FR1 because they share no file. `M-FR2` and `M-SV1` must not overlap
`M-SR1` on `modules\picker.ahk` / `tests\t_picker_ui.ahk`. LIVE-labelled checks: the
`#32770` dialog enumeration, and one manual session reproducing the original dismissal
sequence.

Done when (slice) — current reality: `M-FR1`'s `FREEZE_CAUSE=` verdict line exists in the
`docs\LOG.md` M-FR1 section; `M-SR1` assertions pass and are committed (`7592b66`,
`b589076`); `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` (22/22); `M-SV1` is
**COMPLETE** — live sweep 31/31 clean (report in `docs\LOG.md` "M-SV1 live sweep"),
report-exactly-what-passed, no claim that it reproduces or explains the freeze. The
freeze stays OPEN with the probe as the standing gate; the horizontal scrollbar remains an
open item.

## Slice: M-PV-MONO - preview pane monospace, no wrap (owner diagram report 2026-12-21)
- Files: modules\picker.ahk (preview Edit options + font, comment), tests\t_picker_ui.ahk (source assertions + live font-advance check).
- Done when: preview Edit created with "ReadOnly -Wrap +HScroll vscroll" and font Consolas s10; a headless check on the live control proves the preview font's glyph advance for space equals its advance for U+2500 / U+2502 (a diagram stays column-aligned); t_picker_ui passes; tests\run_tests.ps1 -> SUITE_VERDICT=ALL_PASS; product commit touches modules\picker.ahk only. Paste path untouched (already byte-exact, proven by the owner's saved file). Commit f92ef0c. Superseded for wrap policy by §12.3.2 (prose wraps again); the advance-equality rule survives.

## 25. Diagram-safe paste + percentage window + no scrollbars + settings gear (2026-12-22)

Spec: `docs/SPEC.md` §12 (decisions D-paste/sizing/bars/preview/settings there). HEAD
at start: current tip of the M-PV-MONO line (commits `b365423`, `f92ef0c` stay closed).
Constraints: synthetic data and fake writers only — **no test ever touches the real
clipboard, `clipboard_vault.db`, or the running app** (it live-reloads scripts on
save); no `Gui.Show` in probes; `docs/*` and `tests/run_tests.ps1` stay uncommitted.

Owner answers (verbatim): "Formatted + plain" (CF_HTML `<pre>` next to untouched plain
text, **no backticks**); "Use margin and percentages screen… We can get rid [manual
size] behavior. Maybe add gear icon options (shouldn't dismissed clicking outside
window)"; "Hide all bars… Make sure it's not needed non wrapping diagrams and table
content"; gear scope = full settings window. Wrapping: prose wraps, **only tables and
diagrams** stay no-wrap (corrects M-PV-MONO's all-kinds no-wrap).

### M-RT1 — Rich paste engine (modules/richpaste.ahk + modules/recall.ahk + tests/t_richpaste.ahk)

Files: `modules/richpaste.ahk` (NEW), `modules/recall.ahk`, `tests/t_richpaste.ahk`
(NEW). `clipboard.ahk` is NOT touched here (belongs to M-RT4).

Done when:
- `RichPaste.Build` produces a blob whose parsed `StartHTML/EndHTML/StartFragment/
  EndFragment` (t4b parser semantics, byte offsets) satisfy all ordering invariants,
  the `<!--StartFragment--><!--EndFragment-->` markers sit OUTSIDE the fragment
   range (`StartFragment` = first byte after `<!--StartFragment-->`, `EndFragment`
   = first byte of `<!--EndFragment-->`; standard CF_HTML convention),
  and the `<pre>` content is escaped only for `& < >`.
- Byte round trip: decoding the `<pre>` block and unescaping yields bytes identical to
  the input for: the owner-shaped 77-char/37-line diagram, text with CRLF, tabs,
  Turkish characters, box-drawing glyphs, and a 1 MB synthetic text (no cap).
- `Recall.Payload` carries `kind`; `Recall.Arm(writer)` alone behaves byte-for-byte as
  today (existing t_recall cases stay green); with `Arm(writer, richWriter)`,
  kind `code`/`table` calls `richWriter.Call(text)` and never the plain writer, any
  other kind calls the plain writer only, and both writers' received arguments are
  asserted exactly (fake writers).
- `RichPaste.PlaceBoth` is never called by the test (product-only real-clipboard
  function; the test asserts the builder + gating layer only).
- `tools\run_one_test.ps1 t_richpaste` prints `ALL_PASS`; no clipboard API call exists
  in the test file.

### M-RT2 — Picker layout: percentage size, hidden bars, per-kind preview, 52-px rows (modules/picker.ahk + tests/t_picker_size.ahk + tests/t_picker_bars.ahk + tests/t_picker_ui.ahk)

Files: `modules/picker.ahk` (sole owner this slice), `tests/t_picker_size.ahk` (NEW),
`tests/t_picker_bars.ahk` (NEW), `tests/t_picker_ui.ahk` (MODIFIED). Depends on
nothing; independent of M-RT1/M-RT3.

Done when:
- `Picker._SizeForWork(ww, wh, wpct, hpct)` is pure and: 1920×1040@85/80 → 1632×832
  centred; a 800×600 work area clamps to the minimum then to the work area; pct
  bounds 30–100 enforced; `ConfigureSize` stores the values `_SizeForWork` uses.
- The built (hidden) Gui has no resize style bits (`+Resize`/`+MinSize` removed);
  `Open` applies `_SizeForWork` every time — reopening after any size change yields
  the percentage size again (the "snaps back" behaviour is gone).
- All four scrollbars absent: style-bit assertions for the ListView and both preview
  Edits; wheel/keyboard scrolling proven alive (list pagination past page one;
  preview scroll moves the first visible line, including via the `_OnWheel` preview
  branch); column widths re-fit with no overflow at minimum and percentage sizes
  (closes the §24 open item).
- Prose kinds preview wrapped Segoe UI s13; kind `code`/`table` preview no-wrap
  Consolas with auto-fit from [12,11,10,9] using the live advance-equality rule
  (space == U+2500 == U+2502, measured with GetTextExtentPoint32W on the control's
  font — no `Gui.Show`); at the percentage size on a 1920×1040 work area the
  synthetic 77-char line renders within the pane inner width with zero horizontal
  overflow; the M-PV-MONO advance-equality check still passes at the chosen size.
- ImageList cell and placeholder are 52×52; `Thumb.Letterbox` callers pass 52
  (`t_thumbs.ahk`'s own letterbox cases stay green, unchanged); `t_picker_ui.ahk`
  updated for the new row height, preview Edits and gear row without overlap.
- Gear button exists in the top row, placed by `_OnSize` inside the client rect at
  minimum and percentage sizes; clicking it calls the attached opener and sets
  `Picker.settingsOpen`; `_CheckFocusLost` returns early while the flag is true;
  every hide path (`_Dismiss`, `Hide`, `_OnPick`, `LockNow`, `Close`) clears it.
- `tools\run_one_test.ps1 t_picker_size` / `t_picker_bars` print `ALL_PASS`;
  `t_picker_ui` stays green after its updates.

### M-RT3 — Settings keys + settings window (modules/settings.ahk + modules/settingsui.ahk + tests/t_settings_ui.ahk)

Files: `modules/settings.ahk`, `modules/settingsui.ahk` (NEW),
`tests/t_settings_ui.ahk` (NEW). Independent of M-RT1/M-RT2 files.

Done when:
- `Settings.defaults` gains `picker_width_pct=85`, `picker_height_pct=80`; values
  outside 30–100 produce a problem line and fall back to the default (the
  `lock_minutes` pattern); the round trip through `Save`/`Load` preserves unknown
  keys as today.
- `SettingsUi` (built hidden in tests, never shown) renders one control per key of
  §12.5.1, opens owned by the picker hwnd, and closes only via its Save/Close/Esc
  handlers.
- Save: invalid input (wrong type, out-of-range pct, non-choice lock value) refuses
  the write and shows the problem inline (no MsgBox); a valid save writes
  `Settings.Save`, round-trips through `Settings.Load` on a temp ini, and updates the
  handed-in values Map in place.
- The apply-time hint lists the §12.5.5 live/next-launch split; `vault_file` is a
  plain editable path; no PIN or secret appears in any control or output.
- `tools\run_one_test.ps1 t_settings_ui` prints `ALL_PASS`.

### M-RT4 — Product wiring, regression, commit (clipboard.ahk only)

Files: `clipboard.ahk` (the only clipboard.ahk edits this slice). Depends on
M-RT1, M-RT2, M-RT3.

Done when:
- `ShowWindow` reads `picker_width_pct`/`picker_height_pct` from `load.values` and
  calls `Picker.ConfigureSize` before `Open`; `Recall.Arm(PlaceText, PlaceRich)`
  with `PlaceRich(s) := RichPaste.PlaceBoth(s)`; gear wired through
  `Picker.AttachSettingsOpener(...)` with an `onClosed` callback clearing
  `Picker.settingsOpen`; plain-only kinds keep `A_Clipboard := s` byte-for-byte.
- Manual verification handed to the owner (not automated): paste the diagram into
  Google Docs and one AI chatbox — diagram intact; paste the same into Notepad —
  identical plain bytes; window sized ~85%×80% centred with no scrollbars; gear
  opens settings, outside clicks dismiss nothing, save round-trips.
- `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` (counts pasted; the three new
  tests run individually too); `t_store_picker.ahk` still NOT run without owner go.
- All changed source and tests committed locally (no push; docs/* and
  tests/run_tests.ps1 untouched by the commit); the owner restarts the app.

### Order and parallelism

| Task | Files | Depends | Lane |
|---|---|---|---|
| M-RT1 | richpaste.ahk (NEW), recall.ahk, t_richpaste.ahk (NEW) | none | A |
| M-RT2 | picker.ahk, t_picker_size.ahk (NEW), t_picker_bars.ahk (NEW), t_picker_ui.ahk | none | B |
| M-RT3 | settings.ahk, settingsui.ahk (NEW), t_settings_ui.ahk (NEW) | none | C |
| M-RT4 | clipboard.ahk | M-RT1 + M-RT2 + M-RT3 | last |

M-RT1/2/3 share no file and may run as three parallel lanes; each lane's tests are
its own files. The only cross-lane contract is §12.1.3 (recall routing seam) and
§12.5.7 (settings opener seam), both fixed in SPEC §12 before any lane starts.

Done when (slice): every M-RT milestone's checklist passes; full suite
`SUITE_VERDICT=ALL_PASS`; plain-text bytes unchanged everywhere; no test touched the
real clipboard, the vault, or the running app; owner live-verifies the Google Docs /
AI-chatbox paste after restart.

## 26. Settings readability + picker wheel + preview font size (2026-12-22, post-8e45765 owner feedback)

Spec: `docs/SPEC.md` §13 (labels/hover table §13.4, wheel design §13.2, font key
§13.3). HEAD at start: `8e45765`. Same constraints as §25: synthetic data, fake
writers, no `Gui.Show` in tests, no real clipboard / vault / running app;
`docs/*` and `tests/run_tests.ps1` stay uncommitted; per-test runner
`powershell -NoProfile -File tools\run_one_test.ps1 <test>`, full suite
`powershell -NoProfile -File tests\run_tests.ps1`.
Lanes are file-disjoint: **W1** (settings) and **W2** (picker) run in parallel,
**W3** (clipboard.ahk wiring) runs last, after W1+W2 are green. No file is
touched by two lanes.

### W1 — Settings key + settings window redesign + tests (Lane W1: modules/settings.ahk → modules/settingsui.ahk → tests/t_settings_ui.ahk)

Files: `modules/settings.ahk` (add `preview_font_size`, default 14, range 10–28,
refusal = pct pattern), `modules/settingsui.ahk` (sole owner of the redesign),
`tests/t_settings_ui.ahk` (MODIFY: keep every existing green assertion). Order
inside the lane: settings.ahk first, settingsui.ahk after it, test file last.

Done when:
- `Settings.Load` on a temp ini returns `preview_font_size=14` when absent;
  `preview_font_size = 200` and `= abc` each produce a problem line and the
  default value; unknown keys still round-trip (existing cases stay green).
- Built hidden: every one of the 18 rows carries the §13.4 plain-English label
  (no underscore, no parenthetical text in any visible label); every control's
  options (`_CtlOpts`) include `cD8D8D8` (the two checkbox rows included); no
  control rect intersects another and every rect is inside the client rect; the
  Save and Close button rects are side by side with ≥12 px gap, both inside;
  there is no top-hint control (apply timing lives in hover info).
- `SettingsUi.Info(key)` for all 18 keys contains the technical key name and
  plain-English text; `SettingsUi._HoverTextFor(cx, cy)` maps a point inside
  each row's control rect to that key's info and returns "" for points outside
  every row; the WM_MOUSEMOVE handler is registered on build and inert after
  `CloseOpen`/destroy (registered-state testable via a static seam).
- Save path: `preview_font_size` outside 10–28 refuses the write with a status
  line starting "Preview Font Size (preview_font_size):"; valid save round-trips
  a temp ini and updates the values Map in place (existing assertions stay
  green); no MsgBox anywhere in the file.
- Gate (one line): `powershell -NoProfile -File tools\run_one_test.ps1 t_settings_ui`
  → `ALL_PASS`.

### W2 — Picker wheel + bar guarantee + preview font application + tests (Lane W2: modules/picker.ahk → tests/t_picker_wheel.ahk NEW + t_picker_bars.ahk + t_picker_ui.ahk MODIFY)

Files: `modules/picker.ahk` (sole owner: `_WheelList`, `_EnsureBarsStripped`
choke point replacing the two ad-hoc re-strip sites, probe + recorded fallback,
`ConfigurePreviewFont`, `_Build` prose font, mono candidate cap),
`tests/t_picker_wheel.ahk` (NEW), `tests/t_picker_bars.ahk` (MODIFY),
`tests/t_picker_ui.ahk` (MODIFY, existing assertions kept; only the two
preview-font assumptions updated). Order: picker.ahk first, then the three
test files (any order).

Done when:
- Probe recorded in `docs/CHANGES.md`: hidden list with style bits stripped —
  either `LVM_SCROLL` moves `LVM_GETTOPINDEX` both directions (variant A) or
  the selection-based fallback is the recorded variant (variant B); whichever
  ships, the assertions below run against it.
- Wheel over list, hidden build driven via `Picker._WheelList`: one down notch
  scrolls 3 rows (top index +3), one up notch scrolls −3; down notch at the
  last loaded row with `total > loaded` loads the next page (`_Refresh(false)`
  seam) exactly once; wheel-up at top index 0 is a no-op; preview branch still
  scrolls (existing `t_picker_ui` regression).
- Bar guarantee after each step of {arrow-down to last row, wheel-down to
  pagination, wheel to end, wheel-up to top, `_Refresh(true)`, `_OnSize`}:
  ListView style AND EX bits `& 0x00300000 == 0` — checked after every step,
  which is exactly the regression that made a scrollbar appear in the owner's
  video.
- `ConfigurePreviewFont(14)` default: `_Build` sets the prose preview font to
  Segoe UI s14 (was s13); `ConfigurePreviewFont(10)` caps the mono auto-fit
  candidate list to [10, 9]; `ConfigurePreviewFont(28)`/default leaves
  [12, 11, 10, 9]; the advance-equality (space == U+2500 == U+2502) and
  pane-fit checks stay green at the chosen size.
- Gates (one line each):
  `powershell -NoProfile -File tools\run_one_test.ps1 t_picker_wheel` → `ALL_PASS`;
  `powershell -NoProfile -File tools\run_one_test.ps1 t_picker_bars` → `ALL_PASS`;
  `powershell -NoProfile -File tools\run_one_test.ps1 t_picker_ui` → `ALL_PASS`.

### W3 — Product wiring, regression, commit (Lane W3: clipboard.ahk only; depends on W1 + W2)

Files: `clipboard.ahk` (the only clipboard.ahk edit this slice). Depends: W1,
W2 (both lanes green).

Done when:
- `ShowWindow` reads `preview_font_size` from `load.values` and calls
  `Picker.ConfigurePreviewFont(...)` before `Picker.Open`, next to the existing
  `ConfigureSize` call; no other behaviour change in clipboard.ahk.
- Full suite `powershell -NoProfile -File tests\run_tests.ps1` →
  `SUITE_VERDICT=ALL_PASS`; `t_store_picker.ahk` still NOT run without owner go.
- Manual verification handed to the owner (not automated): settings window —
  plain-English labels, light-on-dark checkbox rows, no overlaps, Save/Close
  side by side, hover boxes show per-key info incl. key name; picker — wheel
  scrolls both directions over the list, next page loads at the end, no
  scrollbar appears after arrow navigation; preview text visibly larger at
  default 14.
- Changed source and tests committed locally (no push; `docs/*` and
  `tests/run_tests.ps1` untouched by the commit); owner restarts the app.

Done when (slice): W1, W2, W3 checklists all pass; full suite ALL_PASS; no test
touched the real clipboard, the vault, or the running app; owner live-verifies
settings readability, list wheel, and preview size after restart.

## 27. List mangle fix + dark scroll bars + universal mono preview + Del proof + import/export (2026-12-22, post-746f2d0 owner feedback)

Spec: `docs/SPEC.md` §14 (assumptions A14-1…A14-8 there; A14-1 is the top
rejectable item). HEAD at start: `746f2d0` (slice 13 shipped). Same constraints as
§26: synthetic data, disposable temp DBs, fake writers/dialogs, no `Gui.Show` in
tests, no real clipboard / vault / running app / real `history.db`; `docs/*` and
`tests/run_tests.ps1` stay uncommitted; per-test runner
`powershell -NoProfile -File tools\run_one_test.ps1 <test>`, full suite
`powershell -NoProfile -File tests\run_tests.ps1`.

**Supersession note:** this slice **supersedes §13.2's strip-the-bars approach**
(owner: "Just make dark. Flickering annoys me more."); **§13.2.4's fallback is
dead**. Also dead: §12.3.1's all-bars-hidden guarantee (vertical bar stays, themed
dark), §12.3.3 / §13.3.3 mono auto-fit (`_MonoFit`/`_ApplyMonoFit` deleted) and
§12.3.6's clipped-overflow consequence. The bar assertions in `t_picker_bars.ahk`
and the wheel assertions in `t_picker_wheel.ahk` are inverted/repointed by this
slice; the §12.3.5 column-fit guarantee stays.

Lanes are file-disjoint: **A** (picker) runs first with a probe gate, **B**
(transfer) and **C** (settingsui) run in parallel with A (C depends only on the
§14.4 seam contract, not on B's code), **D** (clipboard.ahk wiring) runs last after
A+B+C. No file is touched by two lanes.

### Lane A — Picker: dark bars, whole-row wheel, universal mono preview, delete status (probe gate first)

Files: `modules/picker.ahk` (sole owner this slice), `tests/t_picker_wheel.ahk`
(MOD), `tests/t_picker_bars.ahk` (MOD), `tests/t_picker_ui.ahk` (MOD),
`tests/t_picker_delete.ahk` (NEW). Order: probe → picker.ahk → the four test files.

Done when:
- Probe recorded in `docs/CHANGES.md`: hidden list with dark theming applied, wheel
  `dy = 3 × LVM_GETITEMSPACING` pitch moves `LVM_GETTOPINDEX` (0x1027) exactly +3
  per down notch and −3 per up notch (exact-multiple proxy for the half-glyph
  mangle); if exact-multiple scrolling is unachievable with `LVM_SCROLL`, the
  selection-based variant is the recorded shipping variant and the same top-index
  assertions run against it.
- Source scan: `picker.ahk` contains no `_StripScrollbars` / `_EnsureBarsStripped`
  and no `SetWindowPos` bar-churn call; `t_picker_bars.ahk` asserts after every step
  of the former §13.2.5 sequence (arrow-down to last row, wheel pagination, wheel to
  end, wheel-up to top, `_Refresh(true)`, `_OnSize`) that `style & 0x00200000 != 0`
  (vertical bar present), the strip churn is gone, and the §12.3.5 column re-fit
  still yields no horizontal overflow at minimum and percentage sizes.
- Dark theming applied to the ListView and both preview Edits at `_Build` via
  documented system theming; any refused call is recorded in `docs/CHANGES.md`,
  never thrown.
- Wheel: 3 rows per notch both directions via the exact pitch; pagination load at
  the last row, wheel-up at top as a no-op, and the preview wheel branch unchanged
  (existing regressions stay green).
- Preview: both Edits Consolas s<preview_font_size> in `_Build` (default 14 flows
  through the unchanged `preview_font_size` path); `_MonoFit`/`_ApplyMonoFit` gone;
  prose wraps, code/table stay no-wrap; `t_picker_ui.ahk` font assertions updated,
  all other green assertions untouched.
- Delete: after `_DeleteSelected` on a disposable DB the status line shows
  "Item deleted permanently."; `t_picker_delete.ahk` proves list row + `items` row +
  payload file gone (real `DeletePayload` semantics on temp paths; a `vault:`-shaped
  payload delegated through `Picker.deletePayload` with the call recorded) and that
  Del with focus in the search box is still swallowed.
- Gates: `run_one_test.ps1 t_picker_wheel` / `t_picker_bars` / `t_picker_ui` /
  `t_picker_delete` → `ALL_PASS`.

### Lane B — Transfer module (export/import engine)

Files: `modules/transfer.ahk` (NEW), `tests/t_transfer.ahk` (NEW). Order:
transfer.ahk → t_transfer.ahk. Parallel with lanes A and C; lane D waits on it.

Done when:
- Export: `Transfer.Export` on a temp DB writes a file that opens via `ATTACH` in
  the test and whose `items` rows equal the source rows exactly; an unwritable path
  returns `{ok:false, reason}` — inline-refusal contract, never a throw.
- Import: on a temp DB with pre-existing rows, overlapping fingerprints are skipped
  and new rows inserted; no existing row is modified or deleted (row-by-row
  before/after assert); imported/skipped counts exact; a schema mismatch refuses
  with nothing written; an empty source (0 items) imports 0/0 cleanly.
- Vault shape: the same operations work on an in-memory DB
  (`SQLiteTest.InitMemory`); the returned contract lets the caller mark the store
  dirty (asserted via a recorded stub).
- Tests touch only temp files — never `history.db`, the vault, or the real
  clipboard; gate: `run_one_test.ps1 t_transfer` → `ALL_PASS`.

### Lane C — Settings window: Export…/Import… buttons + seams

Files: `modules/settingsui.ahk`, `tests/t_settings_ui.ahk` (MOD). Parallel with A
and B (depends only on the frozen §14.4 seam contract).

Done when:
- New "Export…" / "Import…" button row placed without overlap (existing no-overlap
  assertions extended) inside the client rect; hover info present, including the
  unencrypted-export warning and the new preview_font_size text: "Text size of both
  preview panes (monospace, 10–28). `Key: preview_font_size.` Applies at the next
  open."
- File selection goes through the injected `SettingsUi.AttachFilePicker(fn)` seam —
  no `FileSelect` call reachable in tests; results and refusals land in the inline
  status line ("Exported N items to <file>.", "Imported N, skipped M.",
  "File is not a compatible clipboard history export.", "No open history."); no
  MsgBox.
- `SettingsUi.AttachTransfer(exportFn, importFn)`: settingsui passes only the chosen
  path to the injected closures; store-dirty marking is the closure's job (asserted
  with stubs); all previously green t_settings_ui assertions stay green.
- Gate: `run_one_test.ps1 t_settings_ui` → `ALL_PASS`.

### Lane D — Product wiring (clipboard.ahk only; last)

Done when:
- `clipboard.ahk` wires `SettingsUi.AttachTransfer`/`AttachFilePicker` to closures
  that call `Transfer.Export`/`Transfer.Import` on the live handle and mark the
  store dirty after import; guard: refuse inline when no store is open. No other
  clipboard.ahk change.
- Full suite `powershell -NoProfile -File tests\run_tests.ps1` →
  `SUITE_VERDICT=ALL_PASS` (counts pasted); `t_store_picker.ahk` still NOT run
  without owner go.
- Changed source/tests committed locally (no push; `docs/*` and
  `tests/run_tests.ps1` untouched).

Done when (slice 27 overall): all four lane checklists pass; suite `ALL_PASS`;
no test touched the real clipboard, vault, running app, or real `history.db`; owner
restarts the app and live-verifies: (1) dark vertical bar visible, no flicker while
scrolling, (2) no mangled/half-glyph rows after scrolling down, (3) both preview
panes in the same monospace family and size, (4) Del deletes permanently with the
status message, (5) export → import round trip via a scratch file, then restart
shows the imported items.

---

## 28. Slice 15 — Settings wiring, search depth, big text, startup, row gap (2026-12-22)

Spec: `docs/SPEC.md` §15.

| Lane | Task | Files | Depends |
|---|---|---|---|
| A | Database search depth: prefix = SubStr(text,1,searchPrefixChars); ConfigureSearchPrefix; FTS triggers index prefix and are dropped+recreated in CreateSchema; SyncSearchPrefixes replaces EnsureSchema rebuild; LikeScan on prefix; _SimilarRanked folds prefix | modules/database.ahk, modules/cards.ahk | - |
| B | Capture/product/store wiring: big text to file via Product.IntakeText optional bigTextKb+saveTextFn (non-vault only, duplicate deletes the new file, failed write falls back to DB), Cards.ItemText + Cards.Full selects path, Recall uses ItemText; ignore_apps parser+check before storing; duplicate guard statics + helpers in ProcessJob | modules/capture.ahk, modules/product.ahk, modules/store_wiring.ahk, modules/recall.ahk | - |
| C | New Startup class (registry Run value, CommandLine, IsEnabled, Apply) | modules/startup.ahk (NEW) | - |
| D | Picker: ConfigurePageSize/ConfigurePreviewLines/ConfigureRowGap/ConfigureHideFromCapture, row gap ImageList rebuild, preview uses Picker.previewLines, thumbs Letterbox cellH | modules/picker.ahk, modules/thumbs.ahk | A |
| E | Settings: remove row_lines, add row_gap, renames, range checks, new Info texts, hover full-row rects + _hoverKey/_hoverShows, tooltip screen coords | modules/settings.ahk, modules/settingsui.ahk | - |
| F | Export inlines text files (ATTACH part as xfer_dst, drop triggers, UPDATE text_content + path='', DETACH); Import runs SyncSearchPrefixes | modules/transfer.ahk | A |
| G | clipboard.ahk: include startup.ahk, ApplySettingsToRuntime diff-apply at startup before DB open and from ClearSettingsFlag | clipboard.ahk | A,B,C,D,E |
| T | Tests: update t_settings_ui/t_settings; add t_wire_picker/t_wire_search/t_wire_capture/t_wire_startup | tests\*.ahk | A-G |

Done when (slice 15 gates): `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` + new tests individually via `tools\run_one_test.ps1 <name>`; Reviewer audit; commit product files only (`docs/*` and `tests/run_tests.ps1` untouched).

## 29. Slice 16 — images in every tab, no in-row thumbnails, hover panel + negative row gap conformance (2026-12-23)

Spec: `docs/SPEC.md` §16 (supersession ledger §16.0). Hover wrapped panel and
`row_gap` `-30..40` / 52 base / 22 floor are **already shipped**; their lanes below
are verification + test alignment only. Same constraints as §27/§28: synthetic data,
disposable DBs, no `Gui.Show` in tests, no real clipboard / vault / running app.

Lanes A (cards) and B (picker) are file-disjoint and run in parallel; every test
file task runs after its module lane is green (dependency only, not file overlap).

### Lane A — image rows in All / vague / similar (`modules/cards.ahk`)

Done when:
- `Cards._Where` with kind `"all"`/`""` returns image rows: on a mixed disposable DB
  (text + code + image rows), paging over "all" returns the image ids, and the
  `kind != 'image'` predicate is gone from the source.
- `PageVague`/`SearchCountVague` and `PageSimilar`/`SearchCountSimilar` candidate
  sets include image rows (vague allowlist no longer drops images); each count
  equals its page sibling's row count on the same DB.
- Per-kind tabs unchanged (Images = image only; text tabs hold no images) and
  meaning search still excludes images — asserted by one existing case each.
- Gates: `run_one_test.ps1 t_cards` / `t_picker_vague` / `t_picker_similar` /
  `t_search_vague` / `t_search_similar` → `ALL_PASS` after the rule-reversal edits
  (`t_cards.ahk` :148,150,176; `t_picker_similar.ahk` :123; `t_picker_vague.ahk`
  :100; `t_search_similar.ahk` :135; `t_search_vague.ahk` :85,107,125).

### Lane B — remove in-row mini previews, empty row-height ImageList, All count = total (`modules/picker.ahk`)

Done when:
- Source scan: `picker.ahk` contains no `Thumb.`/`ThumbCache`/placeholder/slot
  call; the attached ImageList is created empty — width 1, zero images, cell
  height `Max(22, 52 + row_gap)` — and every `lv.Add` row is icon-less.
- `Picker._SetTabTitles` computes the All count as the plain total (no image
  subtraction); with 4 text + 2 image rows the All tab reads `6`.
- Big preview pane unchanged: image row selected → fitted picture fills the pane;
  corrupt blob → `"[Image preview unavailable: …]"`; no loader → text preview; pane
  cache bound and `Picker.Close` GDI release still hold.
- Gates: `run_one_test.ps1 t_picker_images` / `t_picker_bars` / `t_wire_picker` /
  `t_picker_ui` → `ALL_PASS` after the reversal edits
  (`t_picker_images.ahk` thumbnail/slot/cache block rewritten to icon-less + pane
  assertions; `t_picker_bars.ahk` :260,265 placeholder assertions updated;
  `t_wire_picker.ahk` :181-222 row-gap block asserts the empty list — height 22 at
  gap −30, 52 at 0, 62 at +10; `t_picker_ui.ahk` :141-143 allCount = plain total).

### Lane S — settings verification (already shipped: hover panel, negative row gap)

Done when:
- `t_settings.ahk` asserts `row_gap` range `-30..40` (−31 and 41 refused with the
  problem-line pattern, default 0 preserved); no `0–40`-era assertion remains.
- `t_settings_ui.ahk` asserts the hover box seam against the wrapped panel (hit-test
  `_HoverTextFor`, one panel at a time, inert after close) and no single-line
  ToolTip expectation remains in the file.
- `t_thumbs.ahk` untouched and green (generic class stays, unused by the picker).

### Slice 16 done when

- `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` (counts pasted); `t_thumbs.ahk`
  untouched; no test touched the real clipboard, the vault, or the running app.
- Owner live-verifies after restart: images listed in the All tab (and other tabs'
  paths), no mini preview boxes in any row, no empty rectangle in rows, hover info
  wraps in a panel beside the settings row, negative row gap visibly tightens rows.
- Product commit touches only `modules/cards.ahk`, `modules/picker.ahk` and the
  named test files (`docs/*` and `tests/run_tests.ps1` untouched by the commit).

Test files updated for the reversed rules (full list): `t_cards.ahk`,
`t_picker_vague.ahk`, `t_picker_similar.ahk`, `t_search_vague.ahk`,
`t_search_similar.ahk`, `t_picker_ui.ahk`, `t_picker_images.ahk`,
`t_picker_bars.ahk`, `t_wire_picker.ahk`, `t_settings.ahk`, `t_settings_ui.ahk`.
Unchanged: `t_thumbs.ahk`.

## 30. Slice 17 — whole-word search default, Any-word checkbox only, typo mode removed (2026-12-27)

Spec: `docs/SPEC.md` §17 (supersedes §1 item 2, §11.1 "Preserved exactly", §15.5 trigram
note). Source: owner bug report, `docs/CHANGES.md` 2026-12-27. Decisions and the
assumptions A17-1..6 are in SPEC §17.0 (reject there first).

Lane A — cards (`modules/cards.ahk`), first:
- A1. `_Where` metadata branch: replace `LIKE '%w%'` on source_app/source_title with the
  padded whole-token test of SPEC §17.2 (shared separator constant). FTS branch unchanged.
- A2. `_WhereVague` metadata branch: same whole-token test. Score/ordering unchanged.
- A3. Delete `PageSimilar`, `SearchCountSimilar`, `_SimilarPool`, `_SimilarRanked` and
  trigram/IDF helpers. Read bounds first; nothing else in the file may change.
- Depends: none. Seam: `Cards.Page/SearchCount(needle, kind, offset, limit, sinceUs)` and
  `PageVague/SearchCountVague` signatures unchanged.

Lane B — picker (`modules/picker.ahk`), after Lane A:
- B1. Delete `static similar`, the `similar` branch in `_RefreshInner` (lines ~819-823,
  ~834-838) and `Picker.similar := !Picker.vague` in `_OnVagueChanged` (~726-728).
- B2. Checkbox text `Any-word search` (~328), default unchecked, comment ~326 updated;
  delete any second mode control. Status text: no typo wording (grep "typo" = 0 in file).
- Depends: A3 (no caller of deleted API).

Lane C — tests, after their module lane:
- C1. `tests/t_picker_similar.ahk`: rewrite (keep filename). Assert: `Picker.similar` no
  longer exists; default search is whole-word; Any-word checkbox returns any-word rows.
- C2. `tests/t_picker_vague.ahk` :81,108,109: replace `SearchCountSimilar` with
  `Cards.SearchCount`; drop "tolerant default" assertions (:108 `Picker.similar`).
- C3. `tests/t_first_run.ahk` :100: `SearchCountSimilar` → `Cards.SearchCount`.
- C4. `tests/t_search_similar.ahk` and `tests/t_measure_similar.ahk`: delete. Check
  `tests\run_tests.ps1` for references first; if it names them, stop and ask the
  orchestrator (runner is owner-untouched, A10).
- C5. `tests/t_search_vague.ahk`: add whole-word cases (below) if not already present.
- C6. `tests/t_cards.ahk`: add the burn cases; keep 204-211 unchanged.
- Depends: A1-A3, B1-B2 respectively.

Docs (after C1-C6 green):
- D1. `docs/SPEC.md`: §17 already written; add one-line pointer in §0 if owner wants.
  Do not edit other sections.
- D2. `docs/CHANGES.md`: log the slice and gate counts (orchestrator).

Done when:
- A seeded disposable DB with rows "-burn", "burn*", "-*burn!", "burn..", "burn-",
  "b u r n", "-urn", "burning", and app "Turnip": picker default search "burn" returns
  exactly {"-burn","burn*","-*burn!","burn..","burn-"}; "b u r n", "-urn", "burning" and
  "Turnip" never match.
- "burn report" (default) returns only rows containing both whole words; with Any-word
  checked it returns rows with either, ranked by matched-word count descending.
- Picker has one checkbox "Any-word search", unchecked on launch; no `Picker.similar`,
  no `Cards.*Similar`, no trigram code in `modules/` (grep = 0), no "typo" in picker UI text.
- `t_cards` 204-211 (bug-report, bug-report:, src/app.ahk, a-b_c@example.com, phrase,
  operator-only) pass unchanged; `t_picker_vague`, `t_picker_similar`, `t_first_run`,
  `t_search_vague` each run directly as `AutoHotkey64.exe /ErrorStdOut tests\t_*.ahk`
  → pass counts pasted (A10).
- `t_store_picker.ahk` word-search asserts (:101-105) pass once run; that is the window
  suite and runs only with owner go (SPEC §17.4; owner must confirm before the run).
- Full suite `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS`; app starts unarmed
  (no hotkey armed, no real clipboard read) in the smoke check.

## 31. Slice 18 — partial and plural word search, one search mode (2026-12-27)

Spec: `docs/SPEC.md` §18 (supersedes §17.1 rules 1, 3, 4 and the Any-word parts of §17).
Assumptions A18-1..8 in §18.0 (reject there first). Matching rule §18.1, ordering §18.2.
Escalation: not large. One caller of the removed API; no stored-data change.

Lane A — cards (`modules/cards.ahk`), first:
- A1. Rewrite `_Where(needle, kind, sinceUs)` per SPEC §18.1: per distinct word, WHERE uses
  `prefix(w)`; score expression uses `exact(w)`; return `{sql, params, scoreSql, scoreParams}`.
  Add helper `Cards._Stem(nw)` -> base (A18-2). Metadata padded string via `_MetaExprSql`
  unchanged. Pure string logic, no SQL change beyond the cards builder.
- A2. `Page`: `ORDER BY match_score DESC, pinned DESC, timestamp DESC, id DESC`; param order
  scoreParams, then where params, then limit/offset. `SearchCount` unchanged in shape.
- A3. Delete `SearchCountVague`, `PageVague`, `_WhereVague`; drop `vague` from `_Filters`.
  Read exact bounds first. Nothing else in cards.ahk changes.
- Depends: none. Seam: `Page/SearchCount(needle, kind, ...)` signatures unchanged.

Lane B — picker (`modules/picker.ahk`), after A3 (no caller of deleted API):
- B1. Delete `vagueCtl`, `vague`, checkbox creation + OnEvent, `_OnVagueChanged`, vague
  branches in `_RefreshInner`. One `SearchCount` + one `Page` call remain.
- B2. Gear button moves to x600 y12 w34 h26; `_OnResize` drops `vagueW`; search and time
  keep widths. Grep `modules/` for vague/similar/Any-word/typo = 0.
- Depends: A3.

Lane C — tests, after their module lane:
- C1. `tests/t_cards.ahk`: 222, 223 expected 3 -> 4; insert SPEC §18.6 block after line 239;
  204-211 unchanged.
- C2. `tests/t_picker_similar.ahk`: rewrite (keep filename) per SPEC §18.5.
- C3. `tests/t_first_run.ahk` 97-110, `tests/t_picker_ui.ahk` 529-551,
  `tests/t_picker_images.ahk` 202: remove checkbox steps.
- C4. Delete `tests/t_search_vague.ahk`, `tests/t_picker_vague.ahk`. Edit `tests\run_tests.ps1`
  line 26 only after orchestrator approval (A10).
- Depends: A1-A3 for C1; B1-B2 for C2-C3.

Docs:
- D1. SPEC §18 written (done by planner). Orchestrator logs CHANGES.md with gate counts.

Done when:
- t_cards §18.6 seed "heretic" + "heretics": SearchCount "heret", "heretic", "heretics", "he",
  "her", "here", "hereti" each = 2.
- SearchCount "heretik", "h", "itr", "i t r", "hitr" each = 0 for the seeded rows.
- Page order: "heretic" -> [H1, H2]; "heretics" -> [H2, H1]; "heret" -> [H2, H1]; with H1
  pinned: "heretics" -> [H2, H1] and "heret" -> [H1, H2].
- t_cards 204-211 pass unchanged; 222 and 223 read 4; 224, 225, 228, 229, 231, 232 pass.
- `t_picker_similar`, `t_first_run`, `t_picker_ui`, `t_picker_images` each run directly as
  `AutoHotkey64.exe /ErrorStdOut tests\t_*.ahk`; pass counts pasted. `Picker.HasProp("vagueCtl")`
  and `Picker.HasProp("vague")` are false.
- `tests\run_tests.ps1` -> `SUITE_VERDICT=ALL_PASS` after the runner edit; `t_store_picker`
  101-105 run only with owner go (SPEC §17.4 / §18.5).


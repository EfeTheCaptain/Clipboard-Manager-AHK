# Clipboard Manager — Stage 0 Briefing

**Date:** 19 November 2026

**Written for:** a reader who has not seen this project before, technical or not.
**Length:** about four pages. Every technical term is explained the first time it
appears.

**What I want from you:** an opinion on the three open decisions in section 9,
and a sanity check on whether anything in section 10 (what is not measured yet)
looks like an unacceptable risk from where you sit. I am not asking for approval
to continue — I am asking whether the reasoning holds up.

---

## 1. The product, in one paragraph

A clipboard manager for Windows: every time you copy something, the program
keeps a copy so you can paste it again later. It is meant to keep rich content
intact — a table copied from a web page should paste back as a real table, a
list should keep its bullets and numbering, an image with transparency should
still have transparency. It is stored on your own machine, searchable, with no
account and no cloud. Two hard rules shape everything: the program must never
noticeably slow down the act of copying, and copied content must never be left
lying on disk after you delete it.

---

## 2. What Stage 0 is — and is not

Stage 0 is a measurement pass. There is no product yet: no settings window, no
tray icon, no history list. Instead there are individual test programs that
answer questions of the form "can this machine actually do X in the time we
need, and if not, why not".

The reason for doing this first: the whole design rests on a few numbers that
are not guessable. How fast can Windows tell us the clipboard changed? How long
does a database write take? Can a search answer in under a tenth of a second
over 50 000 stored items? If a number turns out badly, the design changes — and
it is much cheaper to change it now than after building a user interface.

Everything in this document is a measurement from this machine. Where something
was assumed rather than measured, it says so.

**Units used below.** 1 ms (millisecond) = one thousandth of a second. 1 µs
(microsecond) = one thousandth of a millisecond. A human blink is about 100 ms.
The budget for the capture path (read + scan + hash) is 15 ms — chosen so that
copying never feels different. The worker (including database commit) has a
separate 50 ms budget.

---

## 3. Where we are

The plan has twelve tasks. Six are measured and complete, one is mostly
measured, five are not started.

| Task | What it answers | State |
|---|---|---|
| T1 | Does the program see every copy? | **Done** |
| T2 | At what copy speed does it start missing things? | **Done** |
| T3 | What does each kind of application actually put on the clipboard? | **Mostly done** |
| T4 | Do transparent images survive the round trip? | **Not started** |
| T5 | Can SQLite hold and search the history fast enough? | **Done** (rerun pending with 100 KB items) |
| T6 | How fast can we fingerprint content? | **Done** |
| T7 | Window, hotkey, and the cost of deleting an item | **Done** |
| T8 | Does a paste actually arrive in the target application? | **Done** |
| T9 | Memory use and freezes | **Not started** |
| T10 | Does the program recover if it gets stuck? | **Not started** |
| T11 | Crash safety | **Not started** |
| T12 | Only one copy of the program runs at a time | **Not started** |

**Out of scope for Stage 0:** The HTML converter (formerly section 4.7). It was
measured at 249 ms for 100 KB and did not finish a 1.2 MB page in 4 minutes.
Those numbers are the reason the spec does not parse HTML in Stage 0. The
converter is archived in `parked/`.

---

## 4. What has been proven — with the numbers

### 4.1 Every copy is seen, at human speed

Across six applications (a text editor, a browser, a chat application, File
Explorer, PowerShell and a web spreadsheet), 127 copies were made by hand. Each
produced **exactly one** event. No copy was missed, and the program correctly
identified which application did the copying every time except once, where Windows
reported no owner at all.

The change reaches the program in 36–59 µs. Reading the content takes 214 µs to
6.6 ms depending on the application, well inside the 15 ms capture budget. One
reading took 31.6 ms, once, in File Explorer; a repeat of 27 identical copies
did not reproduce it. It is recorded as unexplained, not explained away.

**So what:** the capture path is fast enough and reliable at human speed. This
was the biggest risk and it is now a settled fact.

### 4.2 The limit is around 20 ms between copies

A second program copied 50 times in a row at fixed intervals, five runs per
interval:

| Gap between copies | Copies | Lost |
|---|---|---|
| 10 ms | 250 | 8 (3.2%), never more than 2 in a 50-copy run |
| 20 ms and above | 1 250 | 0 |

Critically, Windows **did** deliver a notification for every copy, even at 10 ms.
Nothing was dropped by the operating system and nothing was ignored by the
program. What happens at 10 ms is that the clipboard changes again before the
previous content has been read, so that content is already gone.

**So what:** the safe rule is not "copies must be slower than X" but "content
must be read before the next copy replaces it". 20 ms is comfortable. This matters
because a program that copies a file list, then immediately copies something else,
is doing something 10 ms apart without meaning to.

A separate one-off burst of 100 back-to-back copies captured 89 of 100. Windows
reduced 100 updates to 50 notifications under that load. This is the operating
system coalescing, not a fault in the reader — and it is why the program re-reads
immediately on every notification instead of trusting one notification per copy.

### 4.3 The database is fast enough

SQLite is a small, self-contained database that lives in one file — no server, no
install, no account. The plan is to store every item there so it can be searched.

Numbers below are from the final English word corpus (191 distinct words, 959
tokens per row at 50 000 items). The earlier hex-fragment corpus and the
one-token-per-row run before it are both superseded; see STATUS.md, T5.

| Question | Answer |
|---|---|
| Disk for 50 000 items | 563.1 MB in total: 221.7 MB of text, the rest index and page overhead |
| The same corpus at 5 000 / 20 000 items | 70.2 MB / 242.9 MB |
| Rebuilding the search index from scratch | 234 ms / 1 127 ms / 2 978 ms at 5 000 / 20 000 / 50 000 items |
| An 84 KB item, saved and indexed | 2.0 ms median, worst of 100 about 23-35 ms; 1 to 5 of 100 over the 15 ms capture budget |
| A typical small item (about 200 bytes), saved and guaranteed on disk | 0.79-1.04 ms, worst 12.7 ms - measured on the previous corpus, not re-run on this one |
| Finding a duplicate | 2.5-2.9 us |
| Searching two words across 50 000 items | 0.58 ms, 22 902 matching items |
| Searching the first letter of a word | 12.4 ms at 5 000 items, 67.5 ms at 50 000, worst 68.9 ms - inside the 100 ms search target in section 6, line 107. This is a search, not a capture, so the 15 ms capture budget does not apply to it |
| The same search done by brute force, for comparison | 287-474 ms - unusable |

**So what:** an ordinary copy costs about a millisecond, and a two-word search
stays in single milliseconds with 50 000 items. Two things do not fit the 15 ms
capture budget: a one-character search, and the tail of a very large item's index
write. Neither is a storage limit. Search has its own line in the specification -
"under 100 ms" (section 6, line 107) - and 67.5 ms at 50 000 items meets it; the
15 ms figure applies to a copy being captured, not to a keystroke. The index tail
is a scheduling problem: a large item can be saved at once and indexed a moment
later. At about 11.3 KB of disk per item in this corpus, 2 GB holds roughly
180 000 items (arithmetic on the measured total, not a measured fill run);
ordinary copied text is smaller per item than this test's mix.

### 4.4 Deleting an item really deletes it — and what that costs

This is the most sensitive finding of the pass, because it contradicts the
obvious assumption that "delete" means "gone".

SQLite keeps a temporary log of recent changes (the write-ahead log). Copying
that log into the main database file is called a **checkpoint**. Measured
directly by searching the raw bytes of the database and its log for text that had
just been deleted:

- Before a checkpoint, the deleted text is **always** still in the log — in every
  configuration, including with SQLite's own secure-delete switched on.
- SQLite's secure-delete alone is not enough: the search index keeps a copy of
  the word.
- The search index has its own privacy switch, which on this version does nothing
  unless it is set explicitly at runtime.
- Only secure-delete **plus** that index switch **plus** a checkpoint leaves
  nothing behind.

The cost of doing all three on every delete:

| | Median | Worst |
|---|---|---|
| Delete + checkpoint, privacy settings on | 7.13 ms | 16.58 ms |

**So what:** "delete means gone from disk" is achievable immediately, without
batching, and costs about 7 ms of a user's time. But the worst case exceeds the
15 ms capture budget, so this must not be assumed to always fit inside a single
instantaneous action.

### 4.5 Fingerprinting content is essentially free

To recognise a duplicate, the program needs a fingerprint of each item — a short
code derived from the content, so that identical content gives an identical code.
Windows provides a hardware-accelerated way to compute one.

For 1 KB of text: **4.7 µs**. For 1 MB: 460 µs. I also wrote one by hand in the
scripting language for comparison: at 1 KB it takes 3.95 ms — 841 times slower —
and at 4 KB it exceeds the entire 15 ms capture budget. That comparison is what
settled the choice.

One real limit: fingerprinting 50 MB takes about 23 ms even in the fast path, so
very large content cannot be fingerprinted inside the capture budget. Either it
is capped near 30 MB or that work moves off the capture path.

### 4.6 A paste is verified, not assumed

The program must not claim success because it sent the keystrokes. A paste counts
as successful only when the target application's own document contains the exact
text that was sent, read back from that application.

20 out of 20 pastes into a real text editor were verified that way. Median time
from keypress to text present: 2.5 ms, worst 14.1 ms (the first paste in a run).
The hotkey that opens the history window shows it in 18.2–18.9 ms median, 36 ms
worst, against a target of 200 ms.

**So what:** the "this actually arrives" claim is measured, and the way of
measuring it does not depend on trusting the sending function.

---

## 5. Built but not yet proven

- **Images.** T4 has not started. The fixtures (nine transparent images supplied
  by the owner) are ready. The rule is decided — store the image exactly as
  copied, never re-encode, and let transparency survive — but survival itself is
  unmeasured.
- **File copies from Explorer.** The formats are known (a file copy publishes the
  file path, and file bytes must be read through it), but the reading path is not
  built or tested.
- **Pasting a stored tab-separated table into Google Sheets.** One check: confirm
  the cells split correctly. (Replaces the dropped word-processor test.)

---

## 6. What went wrong, briefly

Listed because a reviewer who does not see these will trust the rest too much.
All three were found by measurement, and all three would have shipped as product
defects rather than test defects.

1. **A crash on large pages.** A shared helper wrote one byte past the end of a
   memory block every time it fingerprinted text. Small text landed in harmless
   padding, so hundreds of earlier tests passed. A multi-megabyte web page
   corrupted the process heap and the program died instantly with no message.
   Fixed, with the before and after both measured.
2. **A converter that got dramatically slower with size.** Appending to a
   growing string re-copies everything written so far; the converter did that on
   every write. Fixed by collecting pieces and joining once.
3. **A converter that examined markup one character at a time.** Each such call
   costs about 6 µs, so a page full of short tags spent seconds before any real
   work. Fixed by matching a whole tag at once.

Two mistakes were mine in the *measuring* rather than the code: one early size
test was timing its own test-data construction, and one earlier web-page run
copied while the page was still loading, which produced a "the page keeps
changing" result that turned out to be an artifact. Both are recorded as
measurement errors, not as findings.

---

## 7. Part 2 Owner Decisions (recorded for the report)

1. **Converter parked.** Do not extend or benchmark. Move to `parked/`. Keep
   the 249 ms / 4-minute numbers as the reason the spec does not parse HTML.
2. **Tables store verbatim CF_HTML blob (up to 2 MB).** Web copies are plain
   text (CF_UNICODETEXT). Tables are detected by spreadsheet format presence
   or `<table`/`<tr`/`<td` in the fragment. The whole CF_HTML blob is stored
   verbatim for faithful paste. No HTML parsing in Stage 0.
3. **Delete is permanent.** No Recycle Bin. Order: erase the card first (with
   all three secure-delete steps), then delete the file with DeleteFile. An orphan
   file after a crash is harmless and sweepable. A card pointing at a missing file
   is a broken card. If the file cannot be deleted, keep the card and report the
   error. If the file is already gone, just erase the card. Wording: "removed, and
   not recoverable by ordinary means."
4. **This ran on the owner's PC. The numbers are his.**
5. **Word-processor paste test dropped.** Replaced with one check: paste a
   stored tab-separated table into Google Sheets and confirm cells split.

**T3 rows:**
- Photoshop: "Installed at F:\Adobe\Adobe Photoshop 2026. Not launched at the
  owner's request because of network and Creative Cloud side effects. T3 not run
  for Photoshop." (Detection: Get-ItemProperty on Uninstall keys found
  "Adobe Photoshop 2026 v27.8.0.13"; Get-ChildItem F:\Adobe found
  "Adobe Photoshop 2026" folder.)
- Premiere: "Installed at F:\Adobe\Adobe Premiere Pro 2026. Not launched at the
  owner's request because of network and Creative Cloud side effects. T3 not run
  for Premiere." (Detection: Get-ItemProperty on Uninstall keys found
  "Adobe Premiere Pro 2026 v26.3"; Get-ChildItem F:\Adobe found
  "Adobe Premiere Pro 2026" folder.)
- Excel: "Not installed." (Detection: Get-ItemProperty on Uninstall keys -- no
  Excel entry found. Get-ChildItem F:\Adobe -- no Excel folder found.)

**Correction (search prefix):** An earlier version of this briefing cited "spec line 315" as saying "Index only first search_prefix_kb (4KB and 8KB, NOT 100KB)". The spec file (stage0_plan.md) has 219 lines and contains no such text. The claim was incorrect and has been removed. The 100 KB search prefix is per spec Section 12 (settings), line 174: 'search_prefix_kb = 100'. Confirmed by addendum, 20 November 2026. Earlier 4/8 KB was a deviation from the spec, not a change to it.

**ImagePut (downloaded):** MIT license, github.com/iseahound/ImagePut.
Commit: 3dbdab519fbefc29dec0d4a974e781223d8a10dd (2026-10-21).
Downloaded: 2026-11-20. Saved as `stage0_lib/imageput.ahk` + `stage0_lib/LICENSE-ImagePut.txt`.

---

## 8. Remaining work (in this order)

a. **T5 rerun** at 5 000 rows first, then 20 000 and 50 000. 100 KB search prefix. Report disk size, index size, insert time, search time. Bulk load via SQLite recursive CTE + randomblob, not AHK. FTS5 rebuild after load. 100 additional 100-KB rows inserted one at a time with triggers active (per-row min/median/max).
b. **T4b (HTML blob for tables)**. Scripted tests (1, 6, 7) first, then ask for manual pastes (4, 5). No library needed.
c. **T4 images** with ImagePut. Nine fixtures. Registered PNG -> CF_DIBV5 -> CF_DIB with alpha guard. Save PNG. Restore as PNG plus CF_DIBV5.
d. **Delete implementation** (card first with 3 secure-delete steps, then file via DeleteFile). Then T11 crash safety (200 kills per phase, including Delete and html_blob).
e. **T12 single instance** (named mutex) and **T10 watchdog** (throw Error test).
f. **T9 memory and freezes.**

---

## 9. Open decisions — where your opinion is wanted

### Decision A: No converter (RESOLVED)

The HTML converter is parked. Do not extend or benchmark it. The 249 ms (100 KB) and
4-minute (1.2 MB) numbers are the reason the spec does not parse HTML in Stage 0.
Tables store a verbatim CF_HTML blob (up to 2 MB) for faithful paste instead.
### Decision B: 100 KB search prefix (RESOLVED)

The search prefix is **100 KB**. The earlier 4 KB / 8 KB results are kept only as
comparison. With a 4 KB cut-off, a distinctive phrase at character 6 144 was found
0 times out of 5 000; with 8 KB it was found 5 000 of 5 000. At 100 KB the entire
item is indexed, so no content is missed.
### Decision C: Delete runs inline (RESOLVED)

Secure delete runs inline on every delete (secure_delete=ON + FTS5 secure-delete=1 +
wal_checkpoint(TRUNCATE)). Cost: 7.13 ms median, 16.58 ms worst. A rare 17 ms pause
is accepted because a background delete leaves a window where text is still on disk
after the user believes it is gone.


---

## 10. Not measured — honest list of remaining risk

| Risk | Why it matters |
|---|---|
| Images with transparency (T4) | A stated requirement is that transparency must survive. It is entirely unmeasured |
| Memory use and freezes (T9) | A 4K screenshot plus 50 MB of text could make the program freeze. Unknown |
| Watchdog recovery (T10) | If the program gets stuck, does it recover? Unknown |
| Crash safety (T11) | What happens if the machine loses power mid-write? Unknown |
| Single instance (T12) | Two copies running at once could corrupt the history. Unknown |
| Google Sheets table paste | The one remaining paste check is unproven |
| Screen recorders, high-DPI monitors, elevated apps | Tested only partially; a 150% scaling monitor is not available here |
| Turkish text search | Measured: folding two special characters on both the store and the query side reaches 18 of 18 cases. Decided, but unusual enough to be worth a second opinion |

---

## 11. Known limitations (L1–L5, added verbatim to the spec)

- **L1.** "Tables with remote `` references may cause Word or Docs to fetch
  those images over the network on paste. The call comes from the receiving
  app, not from the clipboard manager."
- **L2.** "Two copies of the same table from different sources (Excel vs. Chrome)
  have different HTML and appear as two items with identical text. No UI
  distinguishes them." — the row still shows the source app, which is the only
  cue.
- **L3.** "Tables copied as HTML from Word or Excel paste with partial fidelity
  because RTF is not captured; number formats and some fonts may change."
- **L4.** "A copy whose CF_HTML block exceeds 2 MB is stored as text only; its
  table formatting is lost."
- **L5.** "Deleting an item overwrites the row, but without FTS5 `secure-delete`
  the text remains recoverable in the search index."
- **L6.** "A copy that carries both text and a picture stores the text and drops
  the picture."

---

## 12. Limits of this evidence

- **One machine.** Windows 11 on one SSD, one CPU, 96 DPI, no other load. Numbers
  on slower hardware, an older Windows, or a mechanical disk will differ.
- **One scripting runtime.** AutoHotkey 2.0.26. Some limits found here are its
  limits, not Windows'.
- **Human-speed copies.** T1's 127 copies were made by hand; the machine-speed
  boundary is T2's separate test.
- **No screen capture was used to decide anything.** Every result comes from
  reading data — the clipboard, a window title, a file — never from looking at
  pixels, so a result cannot be a misread screenshot.
- **The test programs are throwaway.** They are not versioned, and no number here
  should be treated as reproducible without the machine state recorded alongside
  it.

---

## 13. Questions for you

1. Decision A: is the 15 ms / 50 ms split the right one, or should the capture
   path budget be different?
2. Decision B: is a fully searchable long item worth roughly 6% more disk?
3. Decision C: is a rare 17 ms pause acceptable in exchange for text being
   provably gone from disk the moment the user deletes it?
4. Does any item in section 10 look like something that should stop the project,
   rather than just be measured next?
5. Is there a measurement missing that you would want before trusting the rest —
   something whose absence would make you discount these numbers?

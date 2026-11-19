# Clipboard Manager — Stage 0 Briefing

**Date:** 19 November 2026
**Written for:** a reader who has not seen this project before, technical or not.
**Length:** about four pages. Every technical term is explained the first time it
appears.

**What I want from you:** an opinion on the three open decisions in section 7,
and a sanity check on whether anything in section 8 (what is not measured yet)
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
The budget for the whole capture step is 15 ms — chosen so that copying never
feels different.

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
| T5 | Can SQLite hold and search the history fast enough? | **Done** |
| T6 | How fast can we fingerprint content? | **Done** |
| T7 | Window, hotkey, and the cost of deleting an item | **Done** |
| T8 | Does a paste actually arrive in the target application? | **Done** |
| T9 | Memory use and freezes | **Not started** |
| T10 | Does the program recover if it gets stuck? | **Not started** |
| T11 | Crash safety | **Not started** |
| T12 | Only one copy of the program runs at a time | **Not started** |

One item has been built and tested beyond the plan: the piece that converts
copied web content into the form we store and paste back (section 4.7). It
turned out to be the source of the most interesting finding in this pass.

---

## 4. What has been proven — with the numbers

### 4.1 Every copy is seen, at human speed

Across six applications (a text editor, a browser, a chat application, File
Explorer, PowerShell and a web spreadsheet), 127 copies were made by hand. Each
produced **exactly one** event. No copy was missed, and the program correctly
identified which application did the copying every time except once, where Windows
reported no owner at all.

The change reaches the program in 36–59 µs. Reading the content takes 214 µs to
6.6 ms depending on the application, well inside the 15 ms budget. One reading
took 31.6 ms, once, in File Explorer; a repeat of 27 identical copies did not
reproduce it. It is recorded as unexplained, not explained away.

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

| Question | Answer |
|---|---|
| One item saved and guaranteed on disk (survives power loss) | 0.95–1.04 ms median, 3.3 ms worst, and it does not get slower as the history grows from 5 000 to 50 000 items |
| Finding a duplicate | 2.5–2.9 µs |
| Searching two words across 50 000 items | 1.46 ms |
| Searching the first letter of a word | 55.6 µs with an index |
| The same search done by brute force, for comparison | 287–474 ms — unusable |
| Disk used by 50 000 items | 417 MB |

**So what:** the storage design works. The 2 GB soft limit discussed for very
large histories therefore holds roughly a quarter of a million items of average
size.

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
15 ms budget, so this must not be assumed to always fit inside a single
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

### 4.7 Rich content converts correctly — and is slow on big pages

The converter takes what a browser puts on the clipboard and produces the stored
form: words, line breaks, tables, lists, and link addresses written out in
brackets. Styling — bold, colour, fonts — is deliberately discarded, because the
requirement is that pasted text should not carry the source page's look.

Verified so far:

- 12 of 12 synthetic cases pass.
- A real paste into a browser arrives with 1 table, 3 rows, 8 cells, both list
  kinds, and no styling or clickable links.
- Copy → store → paste → copy again returns byte-identical content, so repeated
  use does not degrade the stored form.

Speed, however, is a problem, and it is the main open decision:

| Input size | Time to convert |
|---|---|
| 6 KB | 7 ms |
| 25 KB | 32 ms |
| 100 KB | 249 ms |
| 400 KB | 3.0 s |
| 1.2 MB (a real Wikipedia article) | did not finish in 4 minutes before two fixes; still seconds after them |

Two genuine defects were found and fixed to get there — the converter was
rebuilding its entire output on every write, and was examining each character of
markup individually. What is left is the cost of processing thousands of markup
tokens in an interpreted language.

---

## 5. Built but not yet proven

- **Pasting into a word processor.** The claim "a table arrives as a table" has
  been proven in a browser. There is no Word, Excel, LibreOffice or WordPad on
  this machine, so the actual word-processor case is untested. It needs a person
  to paste once into Google Docs or Sheets and report what appears.
- **Images.** T4 has not started. The fixtures (nine transparent images supplied
  by the owner) are ready. The rule is decided — store the image exactly as
  copied, never re-encode, and let transparency survive — but survival itself is
  unmeasured.
- **File copies from Explorer.** The formats are known (a file copy publishes the
  file path, and file bytes must be read through it), but the reading path is not
  built or tested.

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

## 7. Open decisions — where your opinion is wanted

### Decision A: when does the conversion happen? (the important one)

Converting 100 KB of web content takes 249 ms. The capture budget is 15 ms.
These cannot both be true, so conversion cannot happen while the user is copying.
Three shapes are possible:

| Option | What the user experiences | Cost |
|---|---|---|
| **A1. Convert on paste** | Copying stays instant. The item appears immediately in the history, but its rich form is produced the first time it is pasted | First paste of a big item is slower; the item must be stored raw until then |
| **A2. Convert in the background** | Copying stays instant. Big items become fully usable a moment after copying | Needs a worker and a "still processing" state; small risk of pasting before it is ready |
| **A3. Large items become plain text** | Everything is instant and simple | A big page loses its tables and lists — the feature the product is supposed to have |

My preference is **A1**: the cost lands only on the items a user actually uses,
copying is never touched, and the stored form is produced from the same raw bytes
that were captured rather than from something already converted once. I would
like to know whether you think the first-paste delay is acceptable, or whether
A2's "briefly not ready" state is the lesser evil.

### Decision B: 4 KB or 8 KB of each item is searchable

Search indexing stores the beginning of each item. With a 4 KB cut-off, a
distinctive phrase at character 6 144 was found **0 times out of 5 000**; with
8 KB it was found **5 000 of 5 000**. So 4 KB is not a tuning choice, it is a
correctness limit — long items become partly unsearchable.

8 KB costs +6.1% disk and +20.6% index-write time on dense long items. My
preference is 8 KB, or no limit at all if the disk cost is acceptable to you.
The question is really "how much disk is a fully searchable history worth".

### Decision C: the deletion tail

Secure delete costs 7.13 ms median but 16.58 ms worst case, which exceeds the
15 ms budget. The median is fine; the tail is not. Either the delete runs in the
background (slightly more machinery, text stays on disk a moment longer), or it
runs inline and occasionally costs a user 17 ms (imperceptible in practice, but
it breaks the stated guarantee).

My preference is to run it inline and accept a rare 17 ms, because a background
delete leaves a window where the text is still on disk after the user believes
it is gone — which contradicts a hard requirement.

---

## 8. Not measured — honest list of remaining risk

| Risk | Why it matters |
|---|---|
| Images with transparency (T4) | A stated requirement is that transparency must survive. It is entirely unmeasured |
| Memory use and freezes (T9) | A 4K screenshot plus 50 MB of text could make the program freeze. Unknown |
| Watchdog recovery (T10) | If the program gets stuck, does it recover? Unknown |
| Crash safety (T11) | What happens if the machine loses power mid-write? Unknown |
| Single instance (T12) | Two copies running at once could corrupt the history. Unknown |
| Pasting into word processors | The main feature claim is unproven outside a browser |
| Screen recorders, high-DPI monitors, elevated apps | Tested only partially; a 150% scaling monitor is not available here |
| Turkish text search | Measured: folding two special characters on both the store and the query side reaches 18 of 18 cases. Decided, but unusual enough to be worth a second opinion |

## 9. Limits of this evidence

- **One machine.** Windows 11 on one SSD, one CPU, 96 DPI, no other load. Numbers
  on slower hardware, an older Windows, or a mechanical disk will differ.
- **One scripting runtime.** AutoHotkey 2.0.26. Some limits found here are its
  limits, not Windows'.
- **Human-speed copies.** T1's 81 copies were made by hand; the machine-speed
  boundary is T2's separate test.
- **No screen capture was used to decide anything.** Every result comes from
  reading data — the clipboard, a window title, a file — never from looking at
  pixels, so a result cannot be a misread screenshot.
- **The test programs are throwaway.** They are not versioned, and no number here
  should be treated as reproducible without the machine state recorded alongside
  it.

---

## 10. Questions for you

1. Decision A: is an occasional slower first paste (A1) better than an item that
   is briefly not fully ready (A2), or should big items simply lose their tables
   (A3)?
2. Decision B: is a fully searchable long item worth roughly 6% more disk?
3. Decision C: is a rare 17 ms pause acceptable in exchange for text being
   provably gone from disk the moment the user deletes it?
4. Does any item in section 8 look like something that should stop the project,
   rather than just be measured next?
5. Is there a measurement missing that you would want before trusting the rest —
   something whose absence would make you discount these numbers?

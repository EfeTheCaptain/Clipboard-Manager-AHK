# Faults and fixes

Every fault hit while building this harness, with the symptom that exposed it,
the actual cause, and the fix. Read this first when something breaks — most of
these look like Windows misbehaving and are not.

Each entry says whether the fix was **verified** or only applied.

---

## A. AutoHotkey v2 language traps

These cost the most time, because they fail in ways that look like something
else.

### F1 — `DllCall(...) := DllCall(...)` is a parse error

**Symptom.** The script refused to load at all, with a syntax error pointing
at a line inside the SQLite wrapper's `Load()` method.

**Cause.** An assignment target cannot be a `DllCall` result. The line had
been written as though the function pointer could be assigned in one
expression.

**Fix.** Assign the `DllCall` result to a variable first, then assign that
variable into the map.

**Lesson.** A parse error is not a runtime failure. When a script will not
start, read the first error only — later ones are cascades.

### F2 — Arrays are 1-indexed

**Symptom.** Off-by-one behaviour, and reads of the wrong element.

**Cause.** Habit from 0-indexed languages.

**Fix.** Loop from 1 to `.Length`. Conversion loops now read
`while i < arr.Length` with `arr[i + 1]`.

### F3 — `catch e as err` throws, `catch as err` works

**Symptom.** The catch block itself failed, hiding the original error.

**Fix.** `catch as err`.

### F4 — `for a, b in <array>` yields index and value, not key and value

**Symptom.** A benchmark ran and printed nothing at all, with no error. The
loop drew its "name" from the index, so every label was a number and no
matching branch was ever taken.

**Fix.** Use the loop correctly, or use `.Length` and explicit indexing.

**Lesson.** A silent no-op loop is worse than a crash. If a script produces
output that is missing, suspect the loop before the API.

### F5 — `#NoWinActivateWarning` is not a directive

**Symptom.** Script would not start.

**Fix.** Removed. It does not exist in v2; the warning it was trying to
suppress comes from somewhere else.

### F6 — `GetWindow(NULL, GW_HWNDNEXT)` returned NULL where `WinGetList()` worked

**Symptom.** Window enumeration produced an empty list.

**Fix.** Use `WinGetList()`.

**Lesson.** When a documented Win32 pattern returns nothing on a modern
Windows build, test the native alternative before assuming the pattern is
correct.

---

### F53 - A warning stops the script before line 1, and looks exactly like a hang

**Symptom.** `stage0_t10.ahk` produced no output file, no stdout, no stderr and
no window, and the process stayed alive. Four rewrites of the same test failed
the same way.

**Cause.** The script had an assignment on the line after `throw` inside a
function. That line can never run, so AutoHotkey v2 raises a warning. Warnings
are shown as a modal dialog before the script starts executing. `/ErrorStdOut`
redirects syntax errors only, not warnings, so nothing was written anywhere. The
dialog was not enumerable as a window of the script's process either, which is
why it looked like a silent hang rather than a prompt.

Proved with two scripts differing only in that line: without `#Warn All, Off`
the process never reached its first statement; with it, the script ran and
exited 0.

**Fix.** Remove the unreachable statement rather than hide the warning. The T10
test now asserts that the script survived the throw by checking from a later
timer, which needs no code after `throw`. `#Warn All, Off` is kept in that one
automated test file, with a comment saying why a warning would be
indistinguishable from a hang.

### F54 - `SetTimer` naming a function that does not exist blocks startup, even in dead code

**Symptom.** A six-line script that never executes its `SetTimer` line does not
start: no output, no error, no window, process alive.

**Cause.** `if false { SetTimer(UndefinedName, -50) }` - the target name must
resolve, and it does not. With the function defined anywhere in the file the
same script runs normally. AutoHotkey does not execute the dead branch, but the
reference is enough to stop startup silently.

**Fix.** Every function named by `SetTimer` must exist in the file on every code
path. Verified with the two variants above.

## B. Time and sleeping

### F7 — `Sleep()` is quantised to ~15.6 ms, and `timeBeginPeriod(1)` does not fix it

**Symptom.** `Sleep(10)` was measured taking 15 030–18 185 µs.

**Cause.** The scheduler tick. The expected fix is `timeBeginPeriod(1)`, and
it was tried and measured:

| | `Sleep(1)` median | `Sleep(10)` median |
|---|---|---|
| default resolution | 14 927 µs | 15 161 µs |
| `timeBeginPeriod(1)` | 15 304 µs | 15 357 µs |

**Conclusion.** `timeBeginPeriod(1)` has **no effect** on this build. The call
was removed from the code rather than left in as a load-bearing-looking no-op.

**Fix.** Do not sleep in any latency-sensitive path. See F8.

**Verified.** Yes, by direct measurement.

### F8 — A retry loop using `Sleep` blows the 15 ms budget

**Symptom.** Three Notepad3 rows at 15 030–18 185 µs, all with `retries=1`,
while every `retries=0` row was 338–1 256 µs.

**Cause.** One retry cost one full 15.6 ms timer quantum.

**Fix.** Yield instead of sleeping: `Sleep 0` costs about 4 µs and
`SwitchToThread` about 0.9 µs. The backoff now yields for the first 10 000
attempts, then falls back to `Sleep 1` so a long contention window does not
burn a CPU core.

**Evidence.** Controlled contention, old versus new: 30 ms hold → 30 152 µs
versus 16 099 µs; 60 ms → 61 465 versus 44 578; 120 ms → 124 554 versus
109 676. On real data, a 4-retry read now costs 2 023 µs.

**Honest limit.** For long contention both versions wait roughly as long as
the holder holds. The gain is only on brief contention.

**Verified.** Yes, in isolation and on real application data.

### F9 — `A_TickCount` is too coarse for deadlines finer than ~16 ms

**Symptom.** A "50 ms fast phase" computed from `A_TickCount` could not
distinguish 40 ms from 56 ms.

**Fix.** Use QPC for anything precise; use `A_TickCount` only for coarse
deadlines such as a 3-second give-up, or count iterations instead.

---

## C. Harness faults that corrupted measurements

These are the dangerous ones: they produced plausible numbers that were wrong.

### F10 — The worker was re-entrant, duplicating rows

**Symptom.** 367 log rows for 100 writes. Fifty rows shared one identical
`fire_us` but carried progressively newer clipboard content, and the
`attempt` column stayed at 1.

**Cause.** The worker's retry loop calls `Sleep 0`, which makes the AHK thread
interruptible. `SetTimer(WorkerTick, 5)` could therefore start a second drain
while the first was still running, re-reading the same queue.

**Fix.** A `workerBusy` flag around the drain, plus removing each job from the
queue before it is processed, with the flag cleared in a `finally` block.

**Verified.** Yes. After the fix, the same workload showed `attempt` values of
1 through 8 (genuine re-reads) and no duplicated rows, and all 20 spaced runs
had exactly 50 rows.

**Lesson.** Any thread that calls `Sleep 0` is interruptible. Guard every
timer-driven worker that can be re-entered.

### F11 — The T2 emitter starved the watcher and invented clipboard loss

**Symptom.** The first 50 ms smoke run reported 2 of 10 copies lost.

**Cause.** The emitter waited with a full `Sleep 0` spin for the entire gap,
pinning one CPU core for the whole run. The watcher process was starved and
missed notifications.

**Fix.** The wait is now a high resolution waitable timer
(`CreateWaitableTimerExW` with `CREATE_WAITABLE_TIMER_HIGH_RESOLUTION`),
spinning only for the last ~300 µs before each deadline. Measured cost: 1.3%
of one core at a 10 ms gap, previously about a full core.

**Verified.** Yes. The same 50 ms case then gave 10 of 10 with 50.006 ms gaps,
and 200 of 200 writes at 10.00–10.26 ms gaps.

**Second occurrence, same fault one level down.** The "fixed" version slept
coarsely and spun for the last 25 ms — which for any gap at or below 30 ms
means spinning for the *whole* gap. The 10/20/30 ms boundary test would have
measured the harness again. Caught before running by reading the code path for
the new parameter range, which is the only reason it is not a published false
result.

**Lesson.** A "loss" that disappears when the test process uses less CPU was
never clipboard loss. Check the instrument's own CPU use before reporting a
negative result — and re-check it for every new parameter range, not just the
one that failed last time.

### F12 — The final read was counted as if it were a notification

**Symptom.** The end-of-burst read appeared in the log with `fire_us = 0`,
which at first looked like a broken timestamp.

**Cause.** Deliberate: `fire_us = 0` marks the diagnostic end-of-burst read,
which is not owned by any notification.

**Fix.** Not a bug, but it must stay documented, because it is the difference
between `seen-only-by-final-read` (a diagnostic) and a genuine recovery.

---

## D. Windows clipboard facts learned the hard way

### F13 — `ClipboardAll()` breaks copying in Excel

**Symptom.** The Excel "no printers" failure.

**Fix.** Never call `ClipboardAll()`. Read named formats individually with
`GetClipboardData`.

**Consequence.** This is a product constraint, not just a test constraint.

### F14 — `GlobalSize` reports allocated size, not used size

**Symptom.** Payload sizes were consistently overstated.

**Fix.** Record `GlobalSize` only as an upper bound, labelled `:<=N`. Where the
real length is derivable — text, uncompressed DIB headers — compute it and
label it `:N`.

### F15 — `GetClipboardOwner()` can legitimately return NULL

**Symptom.** One Google Sheets row with empty owner and class,
`flags=owner_missing`, foreground `peekr.exe`.

**Fix.** Fall back to foreground, then focused window. Record all three and
flag the fallback.

**Consequence.** The product cannot assume an owner exists.

### F16 — Explorer advertises `FileContents` without a handle

**Symptom.** `FileContents(nohandle)` in 20 of 22 Explorer rows.

**Cause.** Explorer declares the format but does not populate it.

**Consequence.** File bytes must be read from the path in `CF_HDROP`, never
from the clipboard. `CF_HDROP` was present in 22/22 file copies and its size
scales with the number of paths selected.

### F17 — `WM_CLIPBOARDUPDATE` is posted on release, not while held

**Symptom.** A helper that held the clipboard open produced `retries=0`
every time; the notification arrived after the helper had already closed it.

**Consequence.** Contention cannot be faked through the notification path. It
must be measured by a process that tries to open the clipboard while another
process actually holds it.

### F18 — `OpenClipboard(hwnd=0)` does not enforce exclusion against another process

**Symptom.** Even while a helper reported holding the clipboard, the tester
opened it immediately (`retries=0`, 5–125 µs).

**Cause.** With no owner window, exclusion was not enforced.

**Fix.** The helper creates a real window and passes its handle to
`OpenClipboard`. Contention then reproduces reliably, and the cost of a retry
becomes measurable.

**Lesson.** If a lock "does not lock", check whether the lock was ever really
taken.

---

## E. Library faults (SQLite wrapper)

All three of these initially looked like "SQLite is unreliable" and all three
were in our own code. See `DECISIONS.md` D21.

### F19 — `sqlite3_open_v2` hangs until `sqlite3_initialize()` is called

**Symptom.** Open appeared to hang with no error.

**Cause.** This SQLite build requires explicit initialisation; without it the
API waits.

**Fix.** Call `sqlite3_initialize()` first and check the status
(`initStatus: 0` on success).

**Verified.** Yes.

### F20 — `Row.headers := this.parent.headers` in an initialiser reads the wrong thing

**Symptom.** Row headers were wrong.

**Cause.** In v2, assigning to a property in a class body interacts with the
getter; the initialiser did not do what it looked like it did.

**Fix.** Initialise in the constructor.

### F21 — `__Get` used a lowercase `key` parameter

**Symptom.** Row lookups failed.

**Cause.** The magic method's parameter name is case-sensitive for how the
value is passed.

**Fix.** Use `Key`.

**Verification that all three fixes hold.** A full round trip: open 0,
CREATE 0, INSERT 0, SELECT returning 1 row and 2 headers, read-back of `1` and
`hello`, `ROUND-TRIP: PASS`, close 0.

---

## F. Cryptography and capacity

### F22 — A hash implementation must be checked against a known answer

**Symptom.** None — which is the point. A wrong hash produces plausible
hexadecimal.

**Fix.** Compute SHA-256("abc") and compare to the published value
`ba7816bf…20015ad`. The BCrypt one-call path passes.

**Lesson.** Never accept a cryptographic result that has not been checked
against a known-answer vector.

**Timings** (`stage0_bcrypt.ahk`, best/median/worst in µs): 1 KB 3.20/3.30/
23.20; 100 KB 47.20/47.40/107.30; 1 MB 459.20/462.60/478.40; 10 MB
4565.20/4576.00/4604.60; 50 MB 22907.30/23198.90/24209.70.

### F23 — Hashing 50 MB cannot fit in the 15 ms budget

**Symptom.** 50 MB of SHA-256 takes about 23 ms on its own.

**Consequence.** Hashing must be capped at roughly 30 MB per item, or moved
off the capture path entirely. This is a hard constraint on the product
design, not something to optimise later.

---

## G. Environment and detection mistakes

### F24 — Photoshop is not where it was assumed to be

**Symptom.** A search of `C:\Program Files\Adobe` found no Photoshop, which
looked like "not installed".

**Cause.** It is installed on another drive.

**Fix.** Recurse the filesystem and check the Uninstall registry. Both agree:
`F:\Adobe\Adobe Photoshop 2026\Photoshop.exe`, v27.8.0.13.

**Lesson.** "Not found where I looked" is not "not installed". Always confirm
both on disk and in the registry before writing "not installed".

### F25 — An empty input file is a silent trap

**Symptom.** `FirstPrompt.txt` is 0 bytes, so the original prompt could not be
recovered from it.

**Consequence.** The plan document, not that file, is the source of truth.
Check file sizes before trusting a file's existence.

---

## Checklist when something looks broken

1. Is it a parse error at load time? Read only the first error.
2. Is output missing rather than wrong? Suspect a loop, especially
   `for a, b in array`.
3. Is a duration suspiciously close to 15.6 ms? It is a sleep, or contention.
4. Is a count higher than expected? Suspect a re-entrant timer.
5. Is a negative result surprising? Check what the test process was doing to
   the CPU at the time.
6. Is a library blamed? Re-read our own wrapper first.
7. Before writing "not installed" or "not supported", check the other
   plausible location and the registry.
8. Are numbers subtly wrong rather than obviously wrong? Suspect number
   formatting and locale (F27) before suspecting the measurement.

---

## H. Tooling traps outside AutoHotkey

### F26 — `powershell -File` passes `10,20,30` as one string, and casting it to `[int[]]` silently merges it

**Symptom.** A boundary run that should have taken two minutes hung for 15
minutes and produced write intervals of 102 030 ms.

**Cause.** With `-File`, every argument arrives as text. `-Gaps 10,20,30`
arrives as the single string `"10,20,30"`. Casting that to `[int[]]` does not
split it: PowerShell's numeric conversion treats the commas as thousands
separators and produces the single integer `102030`.

**Fix.** Accept the list as a string and split it explicitly; reject any value
outside a sane range so a bad argument fails immediately instead of hanging.

**Lesson.** A "hang" in a parameterised harness is usually a bad parameter
that made a wait enormous. Print the effective parameters at start-up, and
guard them.

### F27 — Export-Csv wrote decimal commas into a comma separated file

**Symptom.** A summary table showed a latency median of `38533` µs and a gap
of `1001` ms where the console had printed `3853.3` and `10.01`.

**Cause.** On this machine the culture uses a comma as the decimal separator.
`Export-Csv` formatted the doubles with that culture, so `10.02` became
`10,02` — which is two fields in a comma separated file. Every column after
the first decimal number was shifted.

**Fix.** Format every number with `InvariantCulture` and write the CSV
explicitly. Better still, do the analysis in its own script that recomputes
everything from the raw logs, which is now `stage0_t2_analyze.ps1`.

**Lesson.** A locale-dependent decimal separator silently corrupts any CSV
that also uses commas as delimiters. Never trust a generated summary that was
not re-derived from raw data.

---

## I. Defects found in the SQLite wrapper (T5)

### F28 — The wrapper's `Exec` backtracks catastrophically on large SQL literals

**Symptom.** A bulk insert of clipboard-sized rows never finished. The
process sat inside the first insert with no error and no output.

**Measurement.** An insert through `Exec` carrying text of a given size:

| Text in the statement | `Exec` time |
|---|---|
| 200 B | 3.2 ms |
| 2 KB | 3.6 ms |
| 10 KB | **did not return within 170 s** |

At 200 B the cost alone already exceeds a 15 ms per-copy budget, on an
operation that should take microseconds.

**Cause.** `SQLite.Exec` calls `CreatesTable(sql)`, which runs a pattern match
over the **whole** statement text on every call to decide whether the statement
returns rows. With a long literal the alternation in that pattern backtracks
combinatorially. The engine was never involved.

**Fix.** `stage0_lib/prepared.ahk` adds a small prepared-statement class
against the same `sqlite3.dll`, using the exported C API the wrapper does not
wrap: prepare, bind text/int, step, reset, clear bindings, read columns.
Measured after the change: a 100 KB insert takes 1.27 ms and round-trips at
exact length.

**Verified.** Yes. `stage0_t5_probe3.ahk` inserts 200 B / 2 KB / 10 KB /
100 KB and reads every length back exactly.

**Lesson.** A library that is "verified by a round trip" is verified only for
the statement sizes used in that round trip. The T5 smoke insert used a short
literal and passed; the same call with real content was unusable.

### F29 — In AutoHotkey v2, a semicolon preceded by a space ends a string

**Symptom.** `Missing "` ("unterminated string") on a line that plainly had
balanced quotes:

```
msg := "mode change: after PRAGMA auto_vacuum=INCREMENTAL -> " x " ; after VACUUM -> " y
```

**Cause.** A semicolon that is preceded by whitespace starts a comment, and
this applies **inside a quoted string** as well. Isolated with minimal probes:

| Statement | Result |
|---|---|
| `msg := "abc; def"` | OK — `abc; def` |
| `msg := "abc ;def"` | parse error |
| `msg := "abc ; def"` | parse error |
| `msg := "a" x "; b"` | OK |

The rule is about the character before the semicolon, not about being outside
quotes.

**Fix.** Do not put ` ; ` in a string. Writing `and` instead of `;` in report
labels removed the problem. All scripts were then scanned for the pattern.

**Lesson.** An unterminated-string error can point at a line whose quotes are
balanced; the parser stopped early. Read the message as "something before this
point ended the string", not "this line has an odd number of quotes".

### F30 — An unhandled AutoHotkey error looks exactly like an infinite hang

**Symptom.** A script was killed after 5 minutes with no output at all, twice,
and the first conclusion was "SQLite hangs on this schema". The file sizes on
disk showed only the first few pages written, which looked like a database
deadlock.

**Cause.** The script had thrown. AutoHotkey displays an error dialog and waits
for a human, and a process started with `Start-Process` or `&` from PowerShell
shows nothing on the console. The "hang" was a modal window.

**Fix.** Run with `/ErrorStdOut`, and when a measurement script is expected to
finish in seconds, start it with a bounded `WaitForExit` and report "still
running after N s" rather than waiting forever. The actual defect then appeared
immediately: `SQLITE_ERROR (1)` from an invalid `CREATE VIRTUAL TABLE` option.

**Lesson.** Rule out a dialog before concluding that a library is hanging.
"Nothing happened for five minutes" and "a window is waiting for a click" look
identical from a terminal.

## J. Measurement defects found in my own T5 benchmark

These are recorded because each one would have produced a publishable number
that was wrong.

### F31 — Every variant received different data

**Symptom.** The four `auto_vacuum`/`secure_delete` variants produced different
matching row counts (4224, 4259, 4298, 4234) on what was supposed to be the
same corpus.

**Cause.** The pseudo-random generator's state carried over from one variant to
the next, so each variant was filled with different rows. Timing and file size
then compared nothing.

**Fix.** Reset the seed before each variant, and use identical-file-size as the
check: `av_none` and `sd_off` now both produce 877 000 640 bytes at 50k rows.
Identical size is strong evidence of identical content.

**Lesson.** When comparing configurations, prove the input was identical before
comparing the output. A different result is worthless until the input is
proven the same.

### F32 — Fixture generation was being reported as insert cost

**Symptom.** Bulk fill appeared to cost 270 µs per row, which is 60× the cost
of a durable single insert.

**Cause.** The timer wrapped the whole loop, including generating up to 100 KB
of fake text per row.

**Fix.** Time the bind+step+reset separately and report both, labelled. Insert
cost is 45–54 µs; the rest was the fixture.

**Lesson.** In a benchmark that must create its own data, the data creation is
part of the measurement unless it is explicitly excluded and reported.

### F33 — The LIKE comparison query did not mean what the FTS query meant

**Symptom.** The one-character prefix comparison returned 435 rows for FTS5 and
38 for LIKE, and the timings were compared anyway.

**Cause.** `MATCH 'w*'` matches any token beginning with `w`. `LIKE 'w%'`
matches only text that begins with `w`. Two different questions.

**Fix.** Use `text_content LIKE 'w%' OR text_content LIKE '% w%'`, which
brings both to 435 rows, so the remaining difference is engine behaviour
rather than a different query.

**Lesson.** Before reporting that engine A beats engine B, confirm both
returned the same rows. A row-count column in the results makes this visible.

### F34 — `WinExist("ahk_exe Notepad3.exe")` returns a call-tip window that cannot take focus

**Symptom.** After activating the "target window", typing went nowhere and the
document stayed empty, so paste verification failed every time.

**Cause.** Notepad3, like every Scintilla application, owns a second top-level
window: class `CallTip`, title `ACallTip`. It belongs to the same process, so
`ahk_exe` matches it, and it comes first in Z-order. `WinActivate` on a
call-tip window does nothing, so the following keystrokes went to whatever else
had focus.

**Fix.** Find the frame window by class: iterate `WinGetList("ahk_exe X")` and
accept the one whose `WinGetClass` is the frame class (`Notepad3`,
`ConsoleWindowClass`, and so on). Verified: 20 of 20 pastes then landed.

**Lesson.** "The window of process P" is not a well-defined thing. Identify a
window by the property that makes it the window you mean.

### F35 — `ControlGetText` has no timeout and blocked the harness for three minutes

**Symptom.** The T8 script produced no output and did not exit; the process had
to be killed twice. The last line written was the one just before reading the
target's text.

**Cause.** `ControlGetText` sends `WM_GETTEXT` and waits indefinitely. If the
target is busy or does not answer, the test hangs, and a hung test looks
identical to a hung product.

**Fix.** `SendMessageTimeoutW(WM_GETTEXT, ..., 200 ms)` on the editor handle,
treating a timeout as "did not answer" rather than as an empty document.
Verified: the same read returns immediately in 20 of 20 iterations.

**Lesson.** Every cross-process read in a test harness needs a timeout. A test
that can hang is worse than a test that fails, because it produces no evidence.

### F36 — A hotkey callback with no parameters fails as `Invalid callback function`

**Symptom.** The hotkey appeared to install, but 0 of 20 injected presses
reached the handler.

**Cause.** `Hotkey("#v", ShowAndMeasure)` with `ShowAndMeasure()` declared
without parameters throws "Invalid callback function". The throw happened at the
top level without a `try`, so AutoHotkey showed a modal dialog — which, from the
outside, looked exactly like another hang (see F30).

**Fix.** Declare the callback `ShowAndMeasure(*)`. Verified: 20 of 20 presses
then reached the handler.

**Lesson.** AutoHotkey v2 passes the hotkey name to the callback. A callback
that accepts nothing is rejected, and the rejection may surface as a dialog
rather than as an error on stderr.

### F37 — A variable named `gui` collides with the `Gui` class

**Symptom.** Parse error: `This Class cannot be used as an output variable.
Specifically: Gui`.

**Cause.** AutoHotkey v2 resolves `gui := Gui(...)` ambiguously: `gui` and `Gui`
are the same identifier case-insensitively, so the assignment targets the class
name.

**Fix.** Name the variable `myGui`. Verified by the script loading and running.

### F38 — `GetLastError` is stale on success and was logged as if it meant something

**Symptom.** `SetWindowDisplayAffinity` returned 1 (accepted) while the log said
`GetLastError=183`, a number belonging to no relevant call.

**Cause.** Windows does not reset the last-error value on success. Reading it
after a successful call reports whatever an earlier call left behind.

**Fix.** Call `SetLastError(0)` immediately before any call whose error is
logged, and state in the report that the return value is what indicates
success. Verified: after clearing, the accepted affinity call reports 0, and the
refused DPI call reports 5, which is the real `ERROR_ACCESS_DENIED`.

**Lesson.** An error code is only meaningful next to the call that produced it.
Without clearing first it is a random number that looks like evidence.

### F39 - `stage0_lib/hash.ahk` could not hash anything, and did not run at all

Four separate defects in one file, none of which had ever been executed because
T6 called BCrypt directly instead of going through the library.

**Symptom 1 — the file did not load.** Including `hash.ahk` in a fresh script
produced no output, no stderr, and a process that never exited. With
`/ErrorStdOut` present, a parse error would have printed. Nothing printed.

**Cause 1.** A `#Warn` dialog. `Hash.Benchmark()` used `QPC.Now()` from
`utils.ahk` without including it, so the warning *"This local variable appears
to never be assigned a value. Specifically: QPC"* opened a modal dialog **before
line 1 ran**. A modal dialog looks exactly like a hang, and `/ErrorStdOut` does
not cover warnings.

**Fix 1.** `Benchmark()` removed. It duplicated `stage0_t6_compare.ahk`, which is
where timing belongs, and deleting it removed the undeclared dependency
entirely. The verification script carries the dialog-reading code that found
this: enumerate the process's top-level windows, find the one whose title is the
script name, then read its `Document` element through UI Automation.

**Symptom 2 — `Hash.Normalize` threw on every input.**
`This value of type "String" has no method named "Split"`.

**Cause 2.** It called `String.Split` and `Array.Join`. Neither exists in
AutoHotkey v2.

**Fix 2.** `StrSplit` plus a manual join. Verified: CRLF, LF and lone CR all
normalize to the same text, trailing spaces and tabs are trimmed, and **leading
indentation survives** (indentation is content).

**Symptom 3 — `Hash.SHA256` could never have produced a digest.** It passed the
algorithm provider handle where a hash handle belongs, gave `BCryptHashData`
seven arguments it does not take, and supplied no output buffer.

**Fix 3.** Replaced with the one-call `BCryptHash` path that T6 verified against
a hand-written implementation. Re-checked against the published values:
SHA-256("abc") and SHA-256("") both PASS.

**Symptom 4 — `Hash.ToHex` threw on every digest.**
`This value of type "Buffer" has no property named "__Item"`.

**Cause 4.** It read bytes as `buf[A_Index - 1]`. `Buffer` is not indexable in
AutoHotkey v2.

**Fix 4.** `NumGet(buf, A_Index - 1, "UChar")`.

**Why this matters beyond the three bugs.** Duplicate detection depends on
`Fingerprint`, and `Fingerprint` depended on all four broken pieces. The
function would have thrown on the first copy of the first item in the product —
found here, before it could become a "dedupe silently does not work" mystery.
The new verification script is `stage0_probe_normalize2.ahk`, whose output is
`stage0_probe_normalize2.txt`.

**Lesson.** A library that is never called is not tested, and "it is only a
helper" is how four defects in twenty lines survived. Every file in
`stage0_lib` needs at least one script that actually executes each function.

### F40 - `utils.ahk` could not be loaded at all: three faults, all from never being executed

**Symptom.** `#Include stage0_lib\utils.ahk` failed with
`Missing "propertyname:" in object literal`, then after that was fixed, with
`Property is read-only. Specifically: count`, then with
`Syntax error. Specifically: ?? ""`.

**Cause 1.** `EnvInfo.Collect` used an arrow function whose body was a block:

```
EnumDisplayMonitors(0, 0, (hm, hdc, rect, lparam) => {
    count++
    ...
})
```

An arrow function's body must be a single expression. A `{ ... }` there is
parsed as an object literal, and `count++` is not a property name. The helper is
now a named function, `MonitorEnumProc`, and the callback address is created
explicitly with `CallbackCreate`.

**Cause 2.** A class field named `count` next to a method named `Count()`.
AutoHotkey compares identifiers case-insensitively, so the class body declares
the same name twice and fails with "Property is read-only". The field is now
`filled`.

**Cause 3.** `Array.Join` does not exist in AutoHotkey v2 — the same mistake as
F39's `String.Split`. `EnvInfo.WriteReport` called `lines.Join("`n")`. Replaced
with a small `JoinLines()` helper.

The reported `?? ""` syntax error was in `A_Args[i+1] ?? ""`. Whatever the
parser's objection, the expression is unclear even when accepted, because it
silently returns an empty string for a missing argument. It is now an explicit
bounds check.

**Why all three survived.** `utils.ahk` was included by `capture.ahk`,
`database.ahk` and `window.ahk`, none of which any test ran. The file had never
been loaded by the runtime, so a parse error could sit there indefinitely. A
smoke test (`stage0_probe_utils.ahk`) now executes every public function in the
file and writes the result to `stage0_probe_utils.txt`.

### F41 - Six `utils.ahk` functions threw or returned wrong values when finally run

None of these are style issues; each one made a documented capability fail.

1. **`ClipFmt.GetName` never returned a name.** It tested `names.Count()`, but
   `Map.Count` is a property, not a method — *"This value of type Map has no
   method named Count"*. Now `names.Count`, and `_Init` also resets the map so a
   second call cannot see stale contents. Verified: 13 → `CF_UNICODETEXT`,
   17 → `CF_DIBV5`, 15 → `CF_HDROP`.
2. **The monitor list was always `"?"`.** `DescribeMonitors` threw, `EnvInfo`
   caught it, and the environment report quietly lost the monitor block. Two
   causes: the callback problem above, and `NumPut(40, mi, 0, "UInt")`, which is
   the v1 argument order. v2 is `NumPut(type, value, target, offset)`. Verified
   against this machine's real layout: `Monitor 1: -1920,0 1920x1200` and
   `Monitor 2: 0,0 2560x1440`.
3. **`ProcInfo.GetName` always returned `pid:NNNN`.** It asked for
   `SplitPath(path).Name`, which does not exist; `SplitPath` returns an array.
   Verified: returns `AutoHotkey64.exe`.
4. **`Heartbeat.Start` threw "Invalid callback function".** `Heartbeat._Tick`
   used as a value is not a callable object; `ObjBindMethod` is. `Stop` now
   passes the *same* bound object back to `SetTimer`, because a fresh
   `ObjBindMethod` is a different object and would leave the timer running.
5. **`RingBuffer` threw "Invalid index" on the first push.** AutoHotkey v2
   arrays cannot be extended by index assignment — `a := [], a[1] := "x"` is
   rejected; only `Push` grows an array. Separately, `Class.field[i] := x` is
   rejected even when the index exists, because the field resolves as a
   property; assignment has to go through a local reference to the array.
   Verified: four pushes into a three-slot buffer keep `b, c, d` and drop `a`.
6. **`QPC` is fine.** Recorded here so the measurement is not misread: `Sleep 10`
   measured between 3 ms and 19 ms across runs. That is `Sleep`'s granularity,
   not the timer's; `QPC.ResolutionUs()` reports 0.100 µs. Nothing in the tests
   uses `Sleep` for timing.

**Lesson, stated as a rule for the rest of Stage 0.** A `try { } catch { ... }`
that substitutes `"?"` hides exactly this class of fault. The smoke test writes
both the value and the exception message, so a suspicious `"?"` is visible
instead of plausible.

---

## K. Defects found while building the stored-form converter (Tidy)

### F42 - The Windows HTML parser executes scripts, and a dialog freezes the process

Measured, not suspected. Handing `<div><script>alert(1)</script></div>` to the
Windows HTML document component froze the process with no output in both
configurations tried: with an editor-mode flag set first, and without it. Plain
HTML with no script parsed in 1.85 ms, so the parser itself works; the freeze is
caused by the content being executed. `alert()` waits for a click, and in a
clipboard manager nobody is there to click.

Windows' XML parser does not run anything, and rejects real HTML: unclosed `<p>`
and `<br>` fail with *"End tag 'div' does not match the start tag 'br'"*, and
`<!DOCTYPE html>` fails with *"DTD is prohibited"*.

**Consequence for the design:** the converter reads markup as text and never
hands it to a Windows component. The requirement to strip script is therefore
met before any parsing happens, and no copied content can run inside the app.

### F43 - `LCase` is not an AutoHotkey v2 function

Writing `StrLower` is correct; `LCase` does not exist. The failure arrived as a
warning dialog that blocked the script *before its first line*, so the log was
empty and stderr was empty - indistinguishable from a hang. Same family as the
`#Warn` trap already recorded. Read out through UI Automation, it said
*"Warning: This local variable appears to never be assigned a value.
Specifically: LCase"*. A `#Warn` check must therefore be part of any new script's
first run, not something discovered later.

### F44 - `this.base := x` is not a field assignment

Every AutoHotkey object already has a `base`. Assigning to it calls `ObjSetBase`,
which expects an object and throws *"Expected an Object but got an empty string"*
(or "... got a String"). The stack named the line precisely. Renamed to
`sourceUrl`. The same trap applies to any field named `base`, `class` or another
built-in property.

### F45 - A function cannot be the replacement in a regular-expression replace

`RegExReplace(s, pattern, SomeFunction)` is rejected: *"Parameter #3 of
RegExReplace requires a String, but received a Func"*. Numbered character codes
(`&#65;`, `&#x42;`) are now decoded by a small loop that stitches the pieces
together, rather than by a callback.

### F46 - A literal bullet character arrived corrupted

The source file contained `E2 80 A2` (the UTF-8 form of a bullet) but the text
was decoded with a single-byte code page on the way in, so the file held three
wrong characters. The stored text then carried that garbage. Fixed by building
the character from its number: `Chr(0x2022)`. Any non-ASCII character that
matters to output is now written this way, so file encoding cannot corrupt it.

**How this was found:** the test log showed the bullet as `?` characters, which
looked like a console limitation. Checking the file's actual bytes showed the
corruption was real, in the source, not in the display.

### F47 - Mixing implicit string joining with the `.` operator is rejected

An expression such as `"a: " Func(x) . " b: " Func(y)` is rejected with a
parse error about a missing closing bracket, and the message prints the whole
script. Both forms work separately; one expression must use one or the other.
Reformatted to `Format()` with placeholders, which also made the output easier to
read.

### F48 - Stray whitespace between tags produced broken list and table markup

The converter passed twelve synthetic documents and a browser paste test, then
produced wrong output on the first real Firefox-lineage copy. Browsers write
markup with newlines and indentation between tags; the converter treated that
whitespace as text and emitted it:

    <ul><li>first bullet</li> <li>second bullet</li> </ul>
    <td>alpha</td><td> 1</td>

**Why the synthetic tests missed it.** Every test string was written by hand as
one continuous run of markup with no whitespace between tags. The tests were
cleaner than real input, which is exactly the gap a second source exposes.

**Fix.** Whitespace between two tags is discarded; whitespace between two words
or two inline elements is kept as one space, because `<b>bold</b> <i>italic</i>`
needs it. A table caption also now ends its own line in the plain version.

**Related, and not a defect:** a comparison printed `ol=0`, which looked like
numbered lists being lost. The count searched for the exact string `<ol>`, and
the browser writes `<ol start="7">`. The measuring code was wrong, not the
converter. Recorded because a wrong result that looks like a real fault costs
time if it is not labelled.

### F49 - Screen capture by window coordinates recorded the wrong window

Used to check whether a test page had loaded. The image came back showing an
unrelated application, because capturing a screen region records whatever is on
top at those coordinates, not the window whose handle was used to get them.

**Rule for the rest of Stage 0: no screen capture.** A test decides success by
reading data - the clipboard, a window title, a file - never by looking at pixels.
This is also the safer default: a desktop capture can record anything that
happens to be open.

**What replaced it.** The driver copies once, then reads the clipboard back and
checks for a phrase that exists only in the fixture page. Only when that phrase
appears are the measured copies taken. That proves the page loaded using the same
mechanism the test is about.



### F50 - Hashing any string wrote one byte past the end of a heap block

The T3 logger died on the first real web page with no output and no exception:
Windows Error Reporting recorded 0xC0000374 (heap corruption) in ntdll.dll
at 11:24:16, about 95 seconds into the run. AutoHotkey cannot catch that with
try/catch, so the script simply vanished.

**Cause, measured rather than guessed.** StrPut with no Length writes the
string's terminating null as well as its characters. The shared hash helper
allocated exactly the payload size:

    size := StrPut(str, "UTF-8") - 1
    buf  := Buffer(size, 0)
    StrPut(str, buf.Ptr, "UTF-8")      ; writes size + 1 bytes

One byte landed outside the block on every hash of every string. Small strings
usually fell into heap rounding slack, which is why months of earlier tests
never noticed; a multi-megabyte page put the stray byte into the next block's
header and the heap was corrupted outright.

**Proof.** A scratch check wrote 61 62 63 00 into a 64-byte block for the
three-character string "abc" - the null is real. It then hashed 4 KB strings
through the helper and the process died with exactly 0xC0000374, before
iteration 200.

**Fix.** The string now goes into a block with room for the null, and an
exact-size copy is taken for hashing. After the change the same check completes
2 000 x 4 KB and 100 x 1 MB hashes with exit code 0.

**Re-verified end to end:** the logger read a synthetic 4 MB page (6 formats,
20.9 MB upper bound) and a 16 MB page (6 formats, 83.9 MB upper bound) and
stopped cleanly, with fragment and canonical hashes recorded for both.

**Why it matters beyond the test harness.** This helper is in the shared
library, so the same crash would have hit the product the first time a user
copied a large page. It was not a logger bug.

### F51 - Conversion appended to two growing strings, so it got slower the bigger the page

Measuring conversion against input size showed the cost climbing steeply:
6 KB in 7 ms, 25 KB in 32 ms, 403 KB in 3 s, and a real 1.2 MB article did not
finish in four minutes.

**Two genuine causes were found and fixed.**

1. Every write did output .= piece. Appending to a string copies everything
   already written, so the work was proportional to the square of the output.
   Output is now collected as pieces and joined once, with a single allocation
   (`JoinPieces`). A link's words are read back from the pieces written since
   the link opened, instead of copying the whole text so far per link.
2. A measuring error, worth recording because it nearly hid the above: the first
   version of the size check built its own test input with `doc .= paragraph`
   and so timed its own string building. After the converter was fixed the
   numbers did not move at all, which exposed the mistake. Only the conversion is
   timed now.

### F52 - Finding each tag's end cost one function call per character

The converter located the end of a tag by walking the string one character at a
time with `SubStr(src, k, 1)`. In AutoHotkey each such call costs roughly 6 us,
so a page full of short tags cost seconds before any real work happened.
Measured on markup that is nothing but tags: 100 KB took 1.4 s, 400 KB took 12 s,
and a variant with a space inside each tag took 160 s.

**Fix.** The whole tag is matched in one step, including any `>` inside a quoted
attribute value. All twelve synthetic tests, the browser paste check, the
Waterfox conversion and the round trip still pass unchanged.

**What remains, measured after both fixes:** 6 KB in 7 ms, 25 KB in 32 ms,
100 KB in 249 ms, 403 KB in 3.0 s. Cost per tag rises from about 39 us at 100 KB
to about 118 us at 400 KB, so the curve is still worse than linear. What is left
is the price of one interpreted function call per markup token, not another
single defect; removing it would mean converting differently, not fixing a bug.
The consequence for the design is in the report and in the open questions: a
conversion of this size cannot happen inside a 15 ms capture, so when it happens
has to move.

### F55 - T5 measured one token per row for four runs and the numbers never moved

**Symptom.** Three "corrected" runs produced the same numbers as the rejected
one: FTS5 rebuild 0.1-0.2 ms, one-char prefix query 161-470 us, 120 MB at 5 000
rows, and a two-word query that was reported as a latency but matched zero rows.

**Cause.** Two separate mistakes.

1. `hex(randomblob(N))` is one unbroken hex string. The tokenizer sees a single
   token of 2N characters, so the index for 5 000 rows held 5 000 tokens, not
   hundreds of thousands. Every search figure was the cost of a lookup that
   cannot match.
2. The first repair used `replace(hex(randomblob(N)), 'a', 'a ')`. `hex()`
   returns upper case, so the lower-case pattern matched nothing and the data
   was unchanged. The run after it was identical because the SQL was
   identical in effect.

**Fix.** `replace(hex(randomblob(N)), 'A', 'A ')`. Verified by the four signals
that must move together: rebuild 0.1 ms -> 1 304 ms at 5 000 rows and 16 932 ms
at 50 000; one-char prefix query 161 us -> 663 us at 5 000 and 2 449 us at
50 000; database 120.5 MB -> 93.4 MB at 5 000 rows; two-word query changed from
a zero-row lookup to a genuine two-token AND over 1 700 rows (5 000) and 16 266
rows (50 000). Row text now averages 5 715 bytes, so a short row is about 30
tokens and a large one thousands.

**Still imperfect, stated on purpose.** The tokens are random hex fragments, not
English words. Token counts per row are realistic, the vocabulary is not: the
term distribution is flat instead of following natural language. Search timings
are therefore conservative for a common-word query and say nothing about rare
words.

---

## L. Claims that were checked and turned out to be wrong

### F56 - "FTS5 `secure-delete=1` breaks MATCH" is false on SQLite 3.50.4

**The claim.** Recorded during the T5 work and repeated since: turning on FTS5's
`secure-delete` option makes `MATCH` stop working, so privacy and search were
assumed to be in conflict.

**What was actually run.** Two databases, identical except for one line:

```
CREATE TABLE items (id INTEGER PRIMARY KEY, body TEXT NOT NULL)
CREATE VIRTUAL TABLE items_fts USING fts5(body, content='items',
    content_rowid='id', tokenize='unicode61 remove_diacritics 2')
CREATE TRIGGER items_ai AFTER INSERT ON items BEGIN
    INSERT INTO items_fts(rowid, body) VALUES (new.id, new.body); END
CREATE TRIGGER items_ad AFTER DELETE ON items BEGIN
    INSERT INTO items_fts(items_fts, rowid, body)
    VALUES ('delete', old.id, old.body); END
INSERT INTO items (id, body) VALUES
    (1,'alpha secret one'), (2,'bravo public two'), (3,'charlie secret three')
DELETE FROM items WHERE id = 1
-- then, in the second database only:
INSERT INTO items_fts(items_fts, rank) VALUES('secure-delete', 1)
DELETE FROM items WHERE id = 3
```

**Result.**

| Query | secure-delete off | secure-delete on |
|---|---|---|
| `MATCH 'alpha'` after deleting row 1 | 0 rows (correct) | - |
| `MATCH 'secret'` | 1 row (row 3) | 0 rows (correct after row 3 deleted) |
| `MATCH 'bravo'` (live row) | 1 row | 1 row |
| `MATCH 'charlie'` | - | 0 rows (correct) |

No error was raised and no query returned a wrong answer. `MATCH` is not
affected. `CREATE VIRTUAL TABLE ... fts5(body, secure-delete=1)` is also
accepted on this build, although the documentation only shows the runtime
`INSERT INTO t(t, rank) VALUES('secure-delete',1)` form.

**What is true.** On a separate 24 KB probe database holding
`zqxjvbnm12345 keepthis` in a deleted row, the token was found **twice** in the
raw file bytes with the option off, and **zero** times with it on. So the
option is needed for the privacy goal, and it costs nothing in search
correctness.

**Consequence for the self-test.** A negative control that expects `MATCH` to
find deleted text is wrong twice over: the tokenizer splits a phrase into
separate terms, and FTS5 delete-keys already suppress deleted terms in `MATCH`
whether or not the option is set. The control has to be a raw byte scan of the
file for one single rare token.

## F57 - measuring a hidden window: MainWindowHandle was not the window

**Symptom.** Three watchers were meant to time Ortu's window opening and closing.
All three reported `events=0` and `state=visible` for their whole run, including runs
where the user was working in another application and Ortu's interface was not on
screen. The CPU figures collected during those runs were then labelled "window
visible", which was wrong.

**Cause.** The scripts watched `Process.MainWindowHandle`. For Ortu that returns
handle `0x104E6`, whose class is `Tao Thread Event Target` and whose rectangle is
16 by 16 pixels at the origin. It is a message-only window used by the windowing
library, it is present for the life of the process, and `IsWindowVisible` on it
returns true forever. Ortu's actual interface is two separate `Tauri Window` class
handles, `Ortu` and `Ortu Quick Access`, and both were hidden at the time.

**Proof.**

| Handle | Class | Title | IsWindowVisible | Rect |
|---|---|---|---|---|
| 0x104E6 | Tao Thread Event Target | (none) | True | 16x16 at 0,0 |
| 0x104EC | Tauri Window | Ortu | False | - |
| 0x2108F4 | Tauri Window | Ortu Quick Access | False | - |

**Fix.** Enumerate the process's top-level windows with `EnumWindows`, filter by
class name `Tauri Window`, and test visibility on those handles. Do not use
`MainWindowHandle` to decide whether a Tauri application is on screen.

**Consequence for the numbers already reported.** Every CPU measurement recorded
before this fault was fixed was taken with Ortu's interface hidden, not visible. The
label was wrong; the arithmetic was not. Whether hiding stops the work therefore
cannot be answered by comparing those runs, and a dedicated hidden-state run is
required.

**General rule.** Before timing any window visibility, enumerate the target
process's real top-level windows and record their class names. A structural window
that always reports visible will silently defeat every visibility test.

## F58 - two measurement faults that made correct data look wrong

Both were found when the owner checked Task Manager, saw 8 MB of memory and 0-1 percent
CPU for Ortu, and asked whether the measured figures were invented. They were not, but
nothing in the reports let him confirm that.

### F58a - percent of one core was reported as if it were percent of the machine

**Symptom.** Reports said Ortu used 5.94 to 7.10 percent CPU while hidden. Task Manager
showed 0 to 1 percent for the same process tree at the same time.

**Cause.** `Get-Process` returns cumulative CPU seconds, which divides naturally into
percent of one logical processor. Task Manager divides by all logical processors. This
machine has 12, so 6.61 percent of one core is 0.55 percent of total CPU, which Task
Manager rounds to "1%".

**Both numbers were right.** The report was wrong for omitting the conversion, because
the only figure the reader could verify was the one not given.

**Fix.** State both. Percent of one core for engineering comparison; percent of total
CPU for anything a user will check against Task Manager.

### F58b - performance-counter instance names collide and silently drop processes

**Symptom.** A tree total of 121 MB private working set for a tree that really held
about 208 MB, produced in an intermediate run and nearly reported.

**Cause.** `\Process(*)\Working Set - Private` returns seven instances all named
`msedgewebview2`, with no `#N` disambiguation suffix, because the counter's instance
naming does not de-duplicate. Building a hashtable keyed on instance name kept only one
entry per name, so six processes vanished. The total was that of a single process plus
the uniquely named `ortu` instance.

**Detection.** The per-process rows summed to 8.8 MB while `Get-Process` reported a
545 MB tree, an inconsistency large enough to be obvious only if the two are compared.
They must be compared.

**Fix.** Join counters to processes on ID, not name. `\Process(*)\ID Process` exists for
exactly this purpose, and `Win32_PerfRawData_PerfProc_Process` exposes `IDProcess`
directly alongside `WorkingSetPrivate`.

**General rule.** Any per-process counter read must be keyed by process ID. A name-keyed
lookup is silently wrong for any application with a multi-process architecture, which is
every browser-based application and therefore the exact case being measured here.

## F59 - four facts that cost two timeouts and one false pass

All four were found while building the Stage 0 gate and the crash harness, and all four
were measured on this machine rather than recalled from documentation.

### F59a - a doubled quote is not an escape

**Symptom.** `stage0_t11.ahk` would not load: `(195) : ==> Missing space or operator
before this. Specifically: "A_ScriptDir\T11ChildName"" " PWerArgs`.

**Cause.** Unlike SQL, AutoHotkey v2 has no doubled-quote escape. `v := "a""b"` is a parse
error: the string ends at the second quote character.

**Proof.** Two probes on 2.0.26. `v := "a""b"` failed with `Missing space or operator
before this. Specifically: "b"`. `q := Chr(34)` followed by `v := "x" . q . "y"` exited 0
and produced `x"y`, three characters.

**Fix.** Build every quoted command line and CSV cell from `Chr(34)`, through one named
helper, so each line that needs a quote character is visible in review.

### F59b - a failed file read was reported as zero occurrences

**Symptom.** The secure-delete case printed `wal=0` on three consecutive runs, and one run
printed PASS on a scan that had thrown on every attempt, alongside `wal scan retried 5
times before giving up`.

**Cause.** `count := 0` was assigned before the `try`. When the read threw, the assignment
inside the `try` never happened, the `catch` left the 0 in place, and the caller's
`count >= 0` test read it as a completed scan that found nothing. For a privacy assertion
that is the worst possible output: a broken read looked like a clean disk.

**Fix.** Initialise to -1 and require a value to be returned. -1 means "attempted and
failed", 0 means "scanned, found nothing", and an explicit absent marker means "not
scanned because the file did not exist". A -1 in any leg fails the case and carries the
error text.

**General rule.** Never initialise a variable to a value that will be read as a result.

### F59c - SQLite's terminal step code is 101, not 0

**Symptom.** Every query in the crash harness "failed": `FAIL step=open detail=
sqlite_master unreadable, rc 101`.

**Cause.** `sqlite3_step` returns SQLITE_ROW (100) while rows remain and SQLITE_DONE (101)
when the statement completes. Only `sqlite3_exec` uses SQLITE_OK (0) as its success code.
A helper that returns the terminal step code therefore reports success as 101, and every
`rc != 0` test rejects it.

**Fix.** One shared predicate accepting 100, 101 and 0 for query results only. An Exec
status stays a zero test, and a prepared INSERT still requires exactly 101.

### F59d - an uncaught error is a modal dialog, and a modal dialog is a hang

**Symptom.** The crash harness stopped at point 1 with no output and no exit code. Two
full runs were killed after 600 seconds. The process was alive, its window was titled
with the script name, and UI Automation read the dialog body: `Error: Invalid index.
Specifically: 0` at `T11CrcTable[(t11Crc ^ NumGet(t11Buf, t11I, "UChar")) & 0xFF]`.

**Cause, two layers.** The `Push`-built CRC table is a 1-based Array, so index 0 is
invalid. And an uncaught error in AutoHotkey v2 raises a message box and waits for a
human, so an unattended run blocks forever instead of failing.

**Fix.** Index the table 1-based, `T11CrcTable[idx + 1]`, checked against the standard
CRC-32 of the ASCII bytes `123456789`, which is 0xCBF43926. Register `OnError` in every
script that can run unattended: write the error text, file, line, point and mode to that
script's own trace, then `ExitApp` with a code the parent already treats as a failure.
Never return 0 or 1 from an error handler: 0 hides the error and 1 brings the dialog back.

**General rule.** A headless harness must be able to fail. Any process that can show a
dialog is not headless.

### F59e - a local variable shadows a function of the same name

**Symptom.** The storage harness died before its first report line: `FATAL: This local
variable has not been assigned a value.` with `A global declaration inside the function may
be required.` pointing at `stage0_t9.ahk` line 87, a call to the report function
`R("=== T9: ... ===")`. Nothing was wrong with that call. The same shape had already stopped
the crash harness, where a local named `t11Digest` shadowed `class T11Digest`.

**Cause.** AutoHotkey v2 identifiers are case-insensitive across kinds of name, so `r` and
`R` are the same name. A local declared anywhere in a function body shadows a same-named
function for the whole body, in any letter case, and regardless of where or whether the
local is assigned. Every bare `R(...)` call in that body then resolves to the local variable,
and reading it before assignment throws. This is not positional in the way it first appears:
a local assigned near the end of the body still breaks a call near the top.

**Proof.** Two probes on 2.0.26. A function with no local named `r` called `R()` successfully.
A function containing `for r in rows` failed at its `R()` line with the message above. A
function containing `for r in []`, a loop that never assigns, failed identically. Renaming the
four loop variables cleared the loop case but the harness still failed at the same line,
because two later `r := db.Exec(...)` assignments in the same function shadowed `R` just as
effectively. Only renaming those as well fixed it.

**Fix.** Rename the variable, never the function: `R()` is called from roughly two hundred
places and the collision would reappear under a new name. Then scan the whole file, per
function scope, for every identifier that is assigned, is a loop variable, or is a parameter,
compared case-insensitively against every function and class name. A name that matches a
function the same body never calls is inert and should be left alone rather than churned.

**General rule.** In AutoHotkey v2 no local variable, loop variable or parameter may share a
name with a function or class, in any letter case, anywhere in the body that calls it.

### F59f - a global declared only inside a function is still unset

**Symptom.** With the shadowing defect above cleared, the crash harness moved one failure
deeper and stopped at `stage0_t11_lib.ahk:581`: `This global variable has not been assigned a
value.` The line was `if (T11QpcFreq) {`, the guard written to test whether the value had been
initialised yet.

**Cause.** A `global X` statement inside a function does not create or default the variable; it
only says "resolve this name at global scope". If nothing at module scope ever assigned `X`, the
global holds nothing and the guard throws instead of returning false. `T11CrcTable` in the same
file works only because line 188 assigns it at module scope before any function reads it.

**Fix.** Assign every lazily initialised global at module scope with a sentinel (`T11QpcFreq :=
0`, `T11CrcTable := 0`) so the first read is a defined value and the sentinel, not an
exception, drives the lazy-init branch. A function that only reads such a global takes it from
the initialiser's return value instead of declaring it `global` a second time.

**General rule.** A `global` declaration in a function is not an initialisation. Module scope
must assign the name first.

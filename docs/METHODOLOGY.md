# Methodology

How a measurement is taken here, what the numbers mean, and what makes a
result invalid. If a number ever looks surprising, the answer is almost
always one of the rules in the last section.

---

## 1. The shape of every test

Every test follows the same three-part shape:

1. **A collector** writes a CSV row per event, immediately, as it happens.
   It never accumulates results in memory and writes them at the end, because
   a crash then loses the evidence.
2. **A separate analysis step** reads the CSV and computes statistics. The
   collector does not compute summaries from its own in-memory state.
3. **A stop flag file** ends a run cleanly. The collector polls for a file
   named `stage0_stop_<runid>.flag`. When it appears, the collector finishes
   any queued work, performs one final read if the test calls for it, writes
   a summary, and exits.

Why a flag file rather than a hotkey: a hotkey needs the process to own focus
or a registered hotkey, and simulated key presses inside a timing test
pollute the measurement. A polled file is inert — it costs one filesystem
stat every 100–250 ms and cannot steal focus or input.

Why separate collection and analysis: it makes every published number
recomputable from the raw log. If a number in the report cannot be reproduced
from a CSV, it does not belong in the report.

---

## 2. Timing

- `QueryPerformanceFrequency` and `QueryPerformanceCounter` are used for every
  duration. Frequency on this machine is 10 000 000 Hz, so one tick is 100 ns.
- The counter is system-wide, so timestamps from two different processes are
  directly comparable. Both processes report their own frequency, and a run
  is only valid if they match.
- Sub-millisecond results are reported in microseconds with one decimal place.
- `A_TickCount` is never used for a measurement. It advances in 15.6 ms steps
  here and is useless for a 15 ms budget. It is used only for coarse
  deadlines, where a 15.6 ms error does not matter.
- `Sleep()` is quantised to about 15.6 ms on this machine, and
  `timeBeginPeriod(1)` **does not change it** (measured, see F12). No code
  path that must finish quickly may sleep.

**Reporting rule.** For every timing figure, report min, median and max, plus
the number of samples. A median alone hides the tail, and the tail is what
users notice.

---

## 3. T1 — capture and sequence analysis

**What it measures.** Whether one clipboard copy produces one detectable
event, how many sequence numbers a copy consumes, how fast the handler and
the worker are, and which formats each application publishes.

**How to run it.**
1. Start the watcher with a run id: `stage0_t1.ahk --run-id=NAME`.
2. In the application under test, make at least 20 distinct copies, about
   half a second apart.
3. Stay in that application the whole time. Switching windows mid-run
   attributes later copies to the wrong process.
4. Write anything into `stage0_stop_<runid>.flag`.
5. Check the log: **every row must show `owner_proc` equal to the application
   under test**. If rows from other processes appear, exclude them and say so.

**Definitions.**
- *Handler duration* — time inside the clipboard change callback, from entry
  to the moment the job is queued.
- *Worker duration* — time to open the clipboard, enumerate formats, hash
  each format and close, including any open retries.
- *seq advance* — the difference in `GetClipboardSequenceNumber` between
  consecutive copies. This is a property of the source application: 5 for
  Notepad3, 8 for Brave, 7–8 for OpenCode, 9 for Sheets, 12–18 for Explorer,
  9–12 for PowerShell. **A fixed expected value would be a bug.**

**Known limitation, stated in the summary file itself.** In this
implementation one `OnClipboardChange` callback *is* one handler entry, so
those two counters are equal by construction. They are reported side by side
but are not independent evidence, and the summary says so.

---

## 4. T2 — missed-copy test

**What it measures.** Whether a copy is ever missed, when copies arrive
faster than a human can make them.

**How to run it.** Two processes, both started by the driver script:
- `stage0_emitter.ahk` puts `T2-<tag>-<nnn>` on the clipboard at a fixed gap
  and logs the send time of each write.
- `stage0_t2_watch.ahk` records every notification and attempts to read.

Then the driver compares the two logs by identifier. Analysis is a separate
script, `stage0_t2_analyze.ps1`, which recomputes every figure from the raw
logs with an invariant decimal separator.

**Settings.** 50 writes per run, five runs at each of 10 / 20 / 30 / 50 /
100 / 200 / 500 ms. One additional run with 100 writes back to back as a
coalescing diagnostic.

**Validity rules for T2.**
- The emitter must not peg a CPU core. An early version spun for the whole
  gap and starved the watcher, producing a false 2-of-10 loss. It now waits on
  a high resolution waitable timer and spins only for the last ~300 µs. The
  emitter's CPU use must be checked for every new parameter range, because the
  same fault reappeared when short gaps were introduced.
- The watcher's worker must not be re-entrant. Its retry loop calls `Sleep 0`,
  which makes the thread interruptible, so a timer tick could otherwise
  re-read the queue and emit duplicate rows. A busy flag plus
  dequeue-before-read prevents it.
- Both processes must report the same QPC frequency.
- The number of read rows may legitimately exceed the number of writes,
  because one notification can trigger several immediate re-reads. The
  `attempt` column distinguishes them: `attempt=1` is the notification's own
  read, higher attempts are re-reads. **Notifications are counted as
  `attempt=1` rows**, never as total rows.
- Any gap outside 1..2000 ms is refused. A mis-parsed argument once produced
  a 102 second gap.

**Classification.** Four buckets, defined in `DECISIONS.md` D15. Never report
a single loss percentage.

**Latency definition.** Emitter write start → watcher handler entry. This
measures one notification round trip. It is *expected* to be flat across gap
settings, because it does not depend on the interval between writes. A latency
that changes with the gap (it does at 10 ms) is itself a finding: it means the
handler is queueing behind the reader.

**Interpreting a negative result.** Separate two different failures:
- **Notification loss** — Windows never told us. Count notifications against
  writes. If they match, there was no notification loss.
- **Content expiry** — the notification arrived, but by the time the read
  happened the clipboard had already moved on, and the intermediate content
  was never observed by any read.

They have different fixes, so they must never be reported as one "loss rate".

---

## 5. Reporting rules

- **State what was not tested.** A case that was not exercised is reported as
  "not exercised", never as a pass.
- **Name substitutions.** Google Sheets is labelled a Chromium path, not
  Excel. Photoshop is labelled "skipped by owner request", not "not
  installed".
- **Separate measured from inferred.** "Median 2 078 µs" is measured. "Likely
  delayed rendering" is a hypothesis and is labelled as one.
- **Keep the outliers and explain what is known about them.** The Explorer
  run contains one 31 557 µs row that did not recur in 27 attempts at the
  same workload. It is reported as an unexplained 1-in-40 excursion, not
  quietly averaged away and not claimed as fixed.
- **Report the fault as well as the fix.** Every timing figure that was
  affected by a harness bug now carries a note saying it was.

---

## 6. How to invalidate a run

Any of these makes a run unusable, and the run is repeated rather than
explained away:

| Symptom | Why it invalidates the run |
|---|---|
| Rows whose `owner_proc` is not the application under test | Focus was lost; copies came from the wrong source. |
| Two processes reporting different QPC frequencies | Timestamps are not comparable. |
| Emitter confirmed fewer writes than requested | The sequence number did not move, so the copy never happened. |
| Duplicate rows sharing one fire time but newer content | The worker was re-entered; counts are inflated. |
| Retries present in a run that should have no contention | Something else was holding the clipboard. |
| A "loss" that disappears when the test process uses less CPU | The loss was self-inflicted, not observed. |

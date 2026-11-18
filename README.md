# Stage 0 — clipboard manager measurement harness

This repository holds the **knowledge** produced while building a Stage 0
test harness for a Windows clipboard manager. It does not hold the harness
code or its output yet; see `docs/STATUS.md` for why.

Start here:

| Document | What it answers |
|---|---|
| `docs/DECISIONS.md` | What we decided, when, and why. Includes the decisions that were reversed and what forced the reversal. |
| `docs/METHODOLOGY.md` | How each measurement is taken, what the numbers mean, and what would make a result invalid. |
| `docs/FIXES.md` | Symptom → cause → fix, for every fault hit so far. This is the document to read when something breaks. |
| `docs/STATUS.md` | What is measured, what is not, and what remains. |

## The one-paragraph version

We are measuring one thing: **can this machine capture clipboard copies
reliably and fast enough, using AutoHotkey v2 and SQLite, before any
product code is written?** Every claim in these documents is backed by a
logged measurement. Where a measurement failed or a result is unexplained,
that is written down as well, rather than smoothed over.

## Ground rules that shaped everything

- Timing targets are 15 ms. Everything is timed with the Windows
  performance counter, not wall-clock time.
- Clipboard content is never written to any log. Only formats, sizes,
  timings and application names.
- Nothing is installed into AppData or the registry. The application folder
  is self-contained.
- A task is not "blocked" unless the exact failing line, the exact error,
  what was tried, and a smallest working example are all recorded.

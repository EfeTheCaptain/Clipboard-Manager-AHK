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

## What the tool is

This is the intended product, written down so it can be judged before it is
built. No product code exists yet; what exists is measurement, decisions and these
documents. See docs/STATUS.md for what is real.

A clipboard history for one power user on Windows. It records everything copied,
keeps one item per unique content, and when something is copied again it moves the
old item to the top instead of adding a duplicate. There is no history limit and no
automatic cleanup. Nothing leaves the machine, and nothing is installed outside the
application folder.

Finding things is the point. The window is large rather than a popup, because the
job is to recognise an item in about a second. Every kind tab and every time bucket
carries a visible count, so the shape of the history is visible before anything is
opened. Search works two ways: by keyword, which is exact and fast, and by
description, which is how you find something whose words you have forgotten.

## Images are deliberately different, and this is not a bug

Read this before expecting anything else from the Images tab.

- An image is saved only when the picture is the whole copy. Copying a web page
  that contains pictures stores that page's text, not its pictures. If a picture is
  wanted, it is copied on its own. This is the owner's own working habit, not a
  limitation discovered later.
- Pictures are stored as PNG files in a folder, never inside the database. The
  history row is a card that points at the file.
- An image row shows a small preview. Full size is never drawn inside the
  application window; it opens in the system image viewer.
- The Images tab is a fixed tab, always present, meant for browsing by hand.
  There are expected to be only a few hundred images, so a person scans them
  rather than searching them.
- Images are not searched by meaning. They are not given to the AI layer at all.
  An image is still findable by keyword through its source application and window
  title, which is what the specification already provides.

## Ground rules that shaped everything

- Timing targets are 15 ms. Everything is timed with the Windows
  performance counter, not wall-clock time.
- Clipboard content is never written to any log. Only formats, sizes,
  timings and application names.
- Nothing is installed into AppData or the registry. The application folder
  is self-contained.
- A task is not "blocked" unless the exact failing line, the exact error,
  what was tried, and a smallest working example are all recorded.

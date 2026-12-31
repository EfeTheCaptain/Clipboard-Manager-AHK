# Clipboard History Manager

A clipboard history for one power user on Windows. It records everything you
copy, keeps **one item per unique content**, and when you copy something again it
moves the old item to the top instead of adding a duplicate. There is no history
limit and no automatic cleanup. Nothing leaves the machine, and nothing is
installed outside the application folder.

Win+V opens it. Type two words and the thing you want is at the top in well
under a millisecond, even 50 000 items later.

## Why use it

The problem it was built for, in the owner's words: *"duplicates pile up, and
the tools I tried fail."*

- **Windows Win+V** keeps 25 items and clears them at reboot.
- **Ditto** does dedupe across the whole history by default (this project's own
  first claim that "no tool does" was wrong, and is corrected in
  `docs/ROADMAP.md` §1.2). What it still does not show, as far as its help text
  says, is how many times an item was copied.
- **Ortu** (Rust, Tauri, SQLite — the same architecture family) stopped at 100
  items in the owner's use. The cause was never established.
- **CopyQ** is feature-rich; whether it dedupes globally was not settled by a
  documentation search.

The reason to build is therefore narrower than "no tool dedupes": it is
*"dedupe plus a visible copy count, no limit, no cleanup, and instant search
over tens of thousands of items, in a folder I can read and change."*

## What it does differently

| Difference | Strength |
|---|---|
| A visible count per item ("x3"), not just a newer date | Design difference; not verified against Ditto |
| No history limit and no cleanup rules | Real. Ditto is built around a bounded set with cleanup settings |
| A table pasted back as a real table: original HTML bytes stored and replayed | Real, measured here: byte-exact round trip, cells split when pasted into Google Sheets |
| Search covers the first 100 KB of every item, so long code stays findable | Real, measured: a phrase at character 6 144 was lost with a 4 KB prefix and found 5 000 of 5 000 times with 8 KB |
| Everything in one folder, nothing in AppData or the registry, by policy | Policy difference. Ditto offers a portable mode, so this is weaker than it sounds |
| Written in a language the owner can read and change | Real, and the owner's own stated reason |
| Instant search over tens of thousands of items | Measured here at 0.58 ms for two words across 50 000 |

## Measured performance

Every number below is from `QueryPerformanceCounter` (10 MHz, 100 ns resolution)
on Windows 11 24H2, AutoHotkey 2.0.26, SQLite 3.50.4 x64, SSD, 96 DPI. Full
tables in `docs/STATUS.md` and `docs/ROADMAP.md`.

**Capture**

| Measurement | Result |
|---|---|
| Notification handler cost | 36–59 µs median (across Notepad3, Brave, OpenCode, Explorer, PowerShell, Google Sheets) |
| Reading clipboard content | 214 µs to 6.6 ms depending on formats |
| One copy produced one event | 127 hand-made copies across 6 applications: no duplicates, no misses |
| Copies lost when 10 ms apart | 8 of 250 (3.2 %) |
| Copies lost at 20 ms and above | 0 |
| Explorer file copy | 11–13 formats, `CF_HDROP` in 22 of 22 |

**Search (English word text, FTS5)**

| Measurement | 5 000 rows | 20 000 rows | 50 000 rows |
|---|---|---|---|
| Database, main + WAL | 70.2 MB | 242.9 MB | 563.1 MB |
| Two-word AND, median (rows matched) | 545 µs (2 338) | 587 µs (9 058) | 579 µs (22 902) |
| Same search by brute force (LIKE) | — | — | 287–474 ms |
| One-character prefix, median (rows matched) | 12.4 ms (4 970) | 43.1 ms (19 498) | 67.5 ms (46 816) |
| One-character prefix over the 15 ms capture budget | 0 of 20 | 20 of 20 | 20 of 20 |

The one-character search is 67.5 ms at 50 000 rows with a 68.9 ms maximum. The
spec target is "search result after you stop typing: under 100 ms", and 67.5 ms
meets it. (15 ms is the capture budget for a copy; it is not a search budget.)

**Window, hotkey, paste**

| Measurement | Result |
|---|---|
| Key press to a visible window, 40 presses | 18.2–18.9 ms median, 36 ms worst (spec target 200 ms) |
| Full path: hotkey → Enter → paste verified in the target document | 10 of 10, 23.3 ms median (spec target 100 ms) |
| 20 pastes verified in Notepad3 | 20 of 20 |
| Picker open (5 000 synthetic items) | 85.49 ms, peak tree private working set 6.9 MB |
| Delete one row + checkpoint (privacy settings, 50 000 rows) | 7.13 ms median, 16.58 ms worst |
| Vault KDF | PBKDF2-HMAC-SHA256, 200 000 iterations, AES-256-GCM |

**Hashing**

| Measurement | Result |
|---|---|
| Windows BCrypt, 1 KB | 4.7 µs |
| Hand-written SHA-256 in AutoHotkey, 1 KB | 3.95 ms (841× slower) |
| 50 MB | 23.34 ms, so large content cannot hash inside the 15 ms budget |

## The window

Tabs: **All, Text, Links, Code, Tables, Web, Images**. Each tab shows its count.
Newest 100 rows first, more when you scroll; pinned items first. Every typed word
must appear (in any order, case ignored); the source application and window
title count as part of the item, so an image is findable by where it came from.
The preview shows the first 30 lines, or the picture.

Keys: Up/Down move, Ctrl+Left / Ctrl+Right and Tab change tab, Enter picks,
Del deletes, Ctrl+P pins, Esc closes. Wheel scrolls the list and asks for more
rows only when needed.

## App sections

- **All** — every item, every kind, with counts on each tab.
- **Text / Links / Code / Tables / Web** — filtered by detected kind. Kind is
  decided at capture time: code (3+ non-empty lines with indentation or `{ } ; =>`),
  table (2+ lines, same tab count, at least one tab), link (single line, a scheme,
  no spaces), web (HTML present or markup), list, text.
- **Images** — a fixed tab, always present, meant for browsing by hand. Pictures
  are stored as PNG files in a folder, never inside the database; the row is a
  card pointing at the file. An image is saved only when the picture is the whole
  copy. Images are not searched by meaning; they are still findable by keyword
  through their source application and window title.
- **Search** — keyword (exact, fast) plus prefix matching and plural stems.
- **Preview** — first 30 lines, or the picture; full size opens in the system
  image viewer.
- **Settings** — 18 keys: hotkey, folders, duplicate guard, rows shown first,
  hide from capture, big text threshold, search depth, image note size, preview
  font and lines, row gap, window size, auto-lock, start with Windows, vault file,
  export/import. Saved to `settings.ini` beside the script; values apply without
  a restart.
- **Vault** (optional) — the whole database sealed in a CVLT container
  (PBKDF2-HMAC-SHA256, 200 000 iterations, AES-256-GCM); the database runs in
  memory and saves write a `.tmp` then replace the vault atomically. A 4-digit
  PIN is asked at launch and never stored.

## Screenshots

All screenshots below were taken against a synthetic demo database, so no
personal data is shown.

<p align="center">
  <img src="docs/screenshots/all-tabs.png" alt="All tab: 9 items, counts Text 3 / Links 1 / Code 1 / Tables 1 / Web 1 / Images 2, with an invoice text preview" width="720">
  <br><em>All tab — every kind in one list, with a text preview.</em>
</p>

<p align="center">
  <img src="docs/screenshots/links-tab.png" alt="Links tab with a link text preview" width="720">
  <br><em>Links tab — filtered by detected kind.</em>
</p>

<p align="center">
  <img src="docs/screenshots/images-tab.png" alt="Images tab: 2 items with a 640x400 bar chart preview" width="720">
  <br><em>Images tab — pictures stored as files, previewed inline.</em>
</p>

<p align="center">
  <img src="docs/screenshots/settings.png" alt="Settings window: 18 keys including hotkey, folders, duplicate guard, rows shown first, hide from capture, auto-lock, window size, preview, search depth" width="420">
  <br><em>Settings window — every key is editable, values apply without a restart.</em>
</p>

## Honest limits

- **Windows only**, AutoHotkey v2. No Linux version in v1.
- **No installer, no code signature, no updater.** `start_with_windows` defaults
  to 0 and the app removes any HKCU Run value unless that setting is 1.
- **Images are never content-searched.** They are findable by source application
  and window title only.
- **The PIN is 4 digits and weak by design.** The vault is encrypted, but a short
  PIN is not a strong secret.
- **Memory use is not yet measured.** The spec target is 30 MB; the only measured
  figure is the picker's 6.9 MB peak tree private working set at 5 000 items.
  Open-to-visible time was measured at 85.49 ms; the 200 ms spec target is met.
- **563 MB at 50 000 rows** (main + WAL), most of it the search index. Two-word
  search stays under a millisecond; a one-character search is 67.5 ms.
- **Ditto already dedupes globally** (corrected claim; see §"Why use it"). The
  difference here is the visible copy count, no limit, no cleanup, and the
  measured search speed.
- **One armed copy per Windows session** (mutex `Global\ClipboardManager_Stage0`).
- **Vault mode disables big-text splitting**, so big text stays inside the vault.
- **Per-monitor DPI request was refused by Windows** (system-aware DPI only).
- **Screen-capture hiding is accepted by the API but not proven against a real
  recorder.**
- **Pasting into an elevated application was not tested** (the harness itself was
  elevated).
- **Excel is not installed** on the test machine; Explorer and Google Sheets in
  Chromium were used as substitutes.

## Install and run (portable)

Nothing is installed. The whole tool lives in one folder.

1. Download `ClipboardManager-portable-2026-12-31.zip` and extract it.
2. Double-click `Clipboard.cmd`, or run `AutoHotkey64.exe clipboard.ahk`.
3. First run is unarmed: with no `settings.ini` and no `armed.flag` the app
   reports "nothing is armed", writes the same text to `logs\startup.txt`, and
   exits. No database, no listener, no hotkey, no startup entry.

To arm it, create a file named `armed.flag` next to `clipboard.ahk`, one line:

```
history
```

Add `capture` and `paste` to the same line if you want them:

```
history capture paste
```

Defaults until `settings.ini` exists: `start_with_windows = 0`,
`vault_file = ""` (plaintext `history.db`), `images_folder = ClipboardImages`,
`text_folder = ClipboardText`, `hotkey = #v`. The settings window saves
`settings.ini`.

Print what a run would do, without touching anything or showing a window:

```
AutoHotkey64.exe clipboard.ahk --report
```

## Moving an existing vault

A vault travels as two pieces that must stay together, same base name:

- `clipboard_vault.db` — the CVLT container file
- `clipboard_vault.db.files\` — sealed payload records

Add `settings.ini` with `vault_file = clipboard_vault.db` if you want settings.
The PIN is never stored in the folder; you need it to open the vault. The vault
is not bound to this PC or Windows account. See `docs/PORTABLE_RELEASE.md` for
the full safe-move procedure before moving any vault.

## License and third-party

- Application code: see the repository license.
- `AutoHotkey64.exe` is GPL v2; the license text is included.
- `stage0_lib\imageput.ahk` is ImagePut 1.12 (MIT).
- `sqlite3.dll` is SQLite 3.50.4 x64 (public domain).

Source: https://github.com/EfeTheCaptain/Clipboard-Manager-AHK

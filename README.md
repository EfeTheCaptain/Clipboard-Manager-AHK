# Clipboard History Manager

A clipboard history for one power user on Windows. It keeps **one item per
unique content** — copy the same thing again and the old item moves to the top
instead of adding a duplicate. No history limit, no automatic cleanup. Nothing
leaves the machine; nothing is installed outside the app folder.

Press **Win+V**, type two words, and the item you want is at the top in well
under a millisecond — even with 50,000 items saved.

## Why use it

The pain it was built for: *"duplicates pile up, and the tools I tried fail."*

- **Windows Win+V** keeps 25 items and clears them at reboot.
- **Ditto** already dedupes across the whole history (an earlier claim that "no
  tool does" was wrong and is corrected in `docs/ROADMAP.md`). What it still
  does not show, as far as its help text says, is how many times an item was
  copied.
- **Ortu** (Rust/Tauri/SQLite) stopped at 100 items in the owner's use.
- **CopyQ** is feature-rich; whether it dedupes globally was never settled.

So the honest reason to use this one: dedupe plus a visible copy count ("x3"),
no limit, no cleanup, instant search over tens of thousands, and a folder you
can read and change yourself.

## What it does differently

- **A visible count per item** ("x3"), not just a newer date.
- **No history limit and no cleanup rules.** Ditto is built around a bounded set.
- **Tables paste back as real tables** — original HTML bytes stored and replayed.
- **Search covers the first 100 KB** of every item, so long code stays findable.
- **Everything in one folder**, nothing in AppData or the registry.
- **Written in AutoHotkey v2**, a language the owner can read and change.

## Measured speed

Every number comes from `QueryPerformanceCounter` on Windows 11 24H2. Full
tables: `docs/STATUS.md`.

| What | Result |
|---|---|
| Copy → saved (handler cost) | 36–59 µs median |
| Two-word search, 50,000 items | 0.58 ms (vs 287–474 ms brute force) |
| One-character search, 50,000 items | 67.5 ms (target: under 100 ms) |
| Win+V → window visible | 18.2–18.9 ms (target: 200 ms) |
| Full path (hotkey → Enter → paste verified) | 23.3 ms (target: 100 ms) |
| Window open, 5,000 items | 85.49 ms, 6.9 MB peak memory |
| Database size at 50,000 items | 563 MB (main + search index) |

## Screenshots

Taken against a synthetic demo database, so no personal data is shown.

<p align="center">
  <img src="docs/screenshots/all-tabs.png" alt="All tab with 9 items and a text preview" width="640"><br>
  <em>All tab — every kind in one list, with a text preview.</em>
</p>

<p align="center">
  <img src="docs/screenshots/links-tab.png" alt="Links tab" width="640"><br>
  <em>Links tab — filtered by detected kind.</em>
</p>

<p align="center">
  <img src="docs/screenshots/images-tab.png" alt="Images tab with a chart preview" width="640"><br>
  <em>Images tab — pictures stored as files, previewed inline.</em>
</p>

<p align="center">
  <img src="docs/screenshots/settings.png" alt="Settings window" width="360"><br>
  <em>Settings window — 18 keys, values apply without a restart.</em>
</p>

## The window

Tabs: **All, Text, Links, Code, Tables, Web, Images** (each shows its count).
Newest 100 rows first, more when you scroll; pinned items first. Every typed
word must appear (any order, case ignored); the source app and window title
count as part of the item, so an image is findable by where it came from. The
preview shows the first 30 lines, or the picture.

Keys: Up/Down move, Ctrl+Left/Ctrl+Right and Tab change tab, Enter picks,
Del deletes, Ctrl+P pins, Esc closes.

## App sections

- **All / Text / Links / Code / Tables / Web** — filtered by detected kind.
  Kind is decided at capture: code (3+ lines with indentation or `{ } ; =>`),
  table (2+ lines, same tab count), link (one line, a scheme, no spaces), web
  (HTML or markup), list, text.
- **Images** — a fixed tab for browsing by hand. Pictures are PNG files in a
  folder, never inside the database. Findable by source app/title, not by
  content.
- **Search** — keyword (exact, fast) plus prefix matching and plural stems.
- **Preview** — first 30 lines, or the picture; full size opens in your viewer.
- **Settings** — 18 keys (hotkey, folders, duplicate guard, rows shown first,
  hide from capture, big-text threshold, search depth, image note size, preview
  font/lines, row gap, window size, auto-lock, start with Windows, vault file,
  export/import). Saved to `settings.ini`; values apply without a restart.
- **Vault (optional)** — the whole database sealed in a CVLT container
  (PBKDF2-HMAC-SHA256, 200,000 iterations, AES-256-GCM). Database runs in
  memory; saves write a `.tmp` then replace the vault atomically. A 4-digit PIN
  is asked at launch and never stored.

## Install and run (portable)

Nothing is installed. The whole tool lives in one folder.

1. Download `ClipboardManager-portable-2026-12-31.zip` and extract it.
2. Double-click `Clipboard.cmd` (or run `AutoHotkey64.exe clipboard.ahk`).
3. First run is unarmed: with no `settings.ini` and no `armed.flag` the app
   says "nothing is armed", writes the same text to `logs\startup.txt`, and
   exits. No database, no listener, no hotkey, no startup entry.

To arm it, create `armed.flag` next to `clipboard.ahk`, one line:

```
history
```

Add `capture` and `paste` to that line if you want them. Defaults until
`settings.ini` exists: `start_with_windows = 0`, `vault_file = ""`
(plaintext `history.db`), `images_folder = ClipboardImages`,
`text_folder = ClipboardText`, `hotkey = #v`.

Print what a run would do, without touching anything:

```
AutoHotkey64.exe clipboard.ahk --report
```

## Moving an existing vault

A vault travels as two pieces that must stay together, same base name:
`clipboard_vault.db` and `clipboard_vault.db.files\`. Add `settings.ini` with
`vault_file = clipboard_vault.db`. The PIN is never stored in the folder. The
vault is not bound to this PC or Windows account. See
`docs/PORTABLE_RELEASE.md` for the full safe-move procedure.

## Honest limits

- **Windows only**, AutoHotkey v2. No Linux version in v1.
- **No installer, no code signature, no updater.**
- **Images are not content-searched** — findable by source app/title only.
- **The PIN is 4 digits and weak by design.**
- **Memory use is not fully measured.** Only figure: 6.9 MB peak for the picker
  at 5,000 items. Open-to-visible: 85.49 ms (target 200 ms).
- **563 MB at 50,000 rows**, mostly the search index.
- **Ditto already dedupes globally** (corrected claim). The difference here is
  the visible copy count, no limit, no cleanup, and measured search speed.
- **One armed copy per Windows session** (mutex `Global\ClipboardManager_Stage0`).
- **Vault mode disables big-text splitting**, so big text stays in the vault.
- **Per-monitor DPI refused by Windows** (system-aware DPI only).
- **Screen-capture hiding accepted by the API but not proven against a recorder.**
- **Pasting into an elevated app was not tested.**
- **Excel not installed** on the test machine; Explorer and Google Sheets used.

## License

MIT — see `LICENSE`. Third-party: `AutoHotkey64.exe` (GPL v2), `imageput.ahk`
(MIT), `sqlite3.dll` (public domain).

Source: https://github.com/EfeTheCaptain/Clipboard-Manager-AHK

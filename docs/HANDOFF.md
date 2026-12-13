# Handoff — Clipboard

Last updated: 2026-12-14. HEAD after this session: `900e7e8`.

## What this is

A local clipboard manager: AutoHotkey v2 + SQLite, a native window, uncapped
history, and a PIN-protected encrypted store for portable use. Not a rewrite —
the capture and storage path is plain AHK reading SQLite.

## State right now

Both suites green:

- headless: 10 tests, 519 checks, `SUITE_VERDICT=ALL_PASS`
- window: 3 tests (picker 69, flow 21, store-picker 27), `ALL_PASS` on three
  consecutive runs

The window suite opens a real window and takes focus, so run it only when the
desktop is free.

## What works

- **Capture** (only when `capture` is in `armed.flag`): text and pictures, with
  duplicate folding, kind classification, and counts. `Capture.Init` is the only
  place `OnClipboardChange` is registered, so loading a module starts nothing.
- **Window**: hotkey (default `#v`, configurable), kind tabs with counts, search
  that survives punctuation, time narrowing, preview, delete.
- **Paste-back**: picking puts the payload on the clipboard; `Deliver` decides
  whether to send Ctrl+V after a foreground and integrity check. `sent` and
  `confirmed` are separate fields; read-back verification is off by default.
- **Pictures**: stored as one canonical PNG (plaintext file, or a sealed sidecar
  in vault mode) and placed back on the clipboard through GDI+.
- **Vault**: whole database serialized from `:memory:`, sealed with PBKDF2 +
  AES-256-GCM, only ciphertext on disk. No plaintext WAL or temp files. Wrong PIN
  and a changed byte both report `unlock_failed`; structural damage reports
  `damaged_store`.
- **Auto-lock**: system-wide idle lock at 1 / 2.5 / 4 / 6 / 12 hours, default 1.
  Capture keeps running while locked; showing the window asks for the PIN again.

## How to launch safely

Nothing is armed by default — a launch touches no database, clipboard or keyboard.

1. `AutoHotkey64.exe clipboard.ahk --report` — prints what it would do and exits.
2. To enable history only, create `armed.flag` containing the single line
   `history`. Add `capture` and `paste` on that line when you want them.
3. `--show` opens the window immediately instead of waiting for the hotkey.

Plaintext `history.db` unless `vault_file` is set in `settings.ini`; setting it
switches to the encrypted store and the PIN is asked once at launch.

## Not verified, and what it needs

- **A real paste into a real application.** Would need a clean `.txt` source and
  your approval, because it touches the real clipboard and types into a window.
- **Real capture.** Registers the real clipboard listener; needs approval.
- **The hotkey and window coming up on a real, armed launch.** The window is
  exercised by tests and the decision path by `--report`, but no armed launch has
  been performed on your desktop.
- No measurements of open memory or idle cost have been taken on this build.

## Known limits, stated honestly

- A short PIN is brute-forceable by anyone who copies the store file. The crypto
  is standard; the entropy is whatever the PIN has.
- The derived key stays in memory while running, because capture must work while
  the UI is locked. The idle lock hides the window; it is not a memory wipe.
- Anything that reads the clipboard (Ditto, other clipboard tools) sees copied
  text before this program does. Encryption at rest does not change that.
- "sent" means the keystroke was queued, not that the target accepted it.

## Decisions an owner may want to make

1. **`docs/ROADMAP.md` §20.2 (M-B1) is stale.** It describes the FTS step-error
   throw and `SanitizeFTS5` as still to be written, and gates them behind
   approval. Both already exist (`modules/database.ahk:144` throws on
   `rc != 101`; `FTSSearch` falls back through `SanitizeFTS5`), and punctuated
   queries return their rows today — now pinned by a regression test. That file
   is your uncommitted work, so it was left untouched.
2. **Read-back verification.** Off by default. Turning it on for a chosen control
   class would upgrade "sent" to "confirmed" where it can actually be read.
3. **Deduplication policy.** Duplicate folding is current behaviour; whether a
   re-copy should move a row to the top instead is a product choice, not a bug.

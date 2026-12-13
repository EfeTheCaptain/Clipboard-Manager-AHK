# modules/

Reusable AutoHotkey v2 modules for the Clipboard Stage 0 test harness.

Files are **copied** (not moved) from `stage0_lib/` so that `stage0_lib`
remains usable by the test harness. Each module lists its own dependencies.

## Files

| Module | Source | Contents |
|--------|--------|----------|
| `utils.ahk` | `stage0_lib/utils.ahk` | QPC timing, Log/EmitterLog/PickLog, Heartbeat, ProcInfo, ClipFmt, RingBuffer, SingleInstance, EnvInfo, plus `GetArg`/`HasArg`/`JoinLines` and monitor-enumeration helpers. No external dependencies. |
| `hash.ahk` | `stage0_lib/hash.ahk` | SHA-256 via Windows BCrypt (`Hash` class: `SHA256`, `SHA256_UTF8`, `Normalize`, `Fingerprint`, `FingerprintBytes`, `ToHex`; plus `Utf8Buffer`). Self-contained; only `bcrypt.dll` and `kernel32.dll`. |
| `database.ahk` | `stage0_lib/database.ahk` | SQLite test operations (`SQLiteTest` class: `Init`, `Exec`, `Query`, `InsertText`, `DuplicateLookup`, `FTSSearch`, `LikeScan`, `Checkpoint`, etc.) plus `Benchmark`. Depends on `utils.ahk` (`QPC.Now`) and `sqlite3.dll` (`#DllLoad`). |
| `capture.ahk` | `stage0_lib/capture.ahk` | Clipboard capture logic: `Critical` change handler (`_OnChange`) + worker (`_Worker`) with bounded clipboard open retries, format enumeration, text/image read, and source-app identification. Depends on `utils.ahk` (`QPC`, `Log`, `RingBuffer`, `ClipFmt`, `ProcInfo`). |
| `paste.ahk` | `stage0_t8_paste.ahk` | Verified-paste decision & verification exposed as the `Paste` class: `DecideSend`, `SelfRid`, `RestoreFocus`, `SendPasteKeys`, `FindMainWindow`, `EditorHwnd`, `ReadEditorText` (WM_GETTEXT via `SendMessageTimeoutW`, 200 ms), `ClearTarget` (WM_SETTEXT), `VerifyPaste`, `ProcessRid`. Self-contained microsecond timing (`InitQPC`/`Now`; `Now()` returns microseconds); only `user32.dll`, `kernel32.dll`, `advapi32.dll`. |
| `README.md` | (this file) | Documentation and measured numbers. |

## Measured numbers

These are the measured figures recorded during the Stage 0 validation runs.
They are reference values, not guarantees on every machine.

### utils.ahk — QPC
- QPC resolution: **100 ns (10 MHz)** — `QPC.ResolutionUs()` returns `~0.1 µs`.

### hash.ahk — SHA-256 via BCrypt
Measured with the one-call `BCryptHash` path (verified against known-answer
vectors in T6):
- **4.7 µs** at 1 KB
- **460 µs** at 1 MB
- **23 ms** at 50 MB

### database.ahk — SQLite
Durable inserts (`journal_mode=WAL`, `synchronous=FULL`):
- Insert median: **0.95–1.04 ms**
- Insert worst: **3.3 ms**
- Duplicate lookup (`fingerprint = ? LIMIT 1`): **2.5–2.9 µs**
- FTS5 search: **1.46 ms** at 50k rows
- 50k rows = **417 MB** on disk

Secure delete (delete row + `wal_checkpoint(TRUNCATE)`):
- **7.13 ms** median
- **16.58 ms** worst

### capture.ahk — clipboard reader
- Change handler: **36–59 µs** (must stay < 2 ms; runs `Critical`)
- Full read (open clipboard → enumerate formats → read text/image → close):
  **214 µs – 6.6 ms**

### paste.ahk — verified paste
- Hotkey → target window: **18.2–18.9 ms** median
- Verified paste (SendInput ^v → document read back equals token):
  - **2.5 ms** median
  - **14.1 ms** worst

## Dependency notes

- `hash.ahk` and `paste.ahk` are self-contained (they pull only Win32 APIs).
- `database.ahk` and `capture.ahk` require `utils.ahk` to be loaded first
  (`QPC`, `Log`, `RingBuffer`, `ClipFmt`, `ProcInfo`).
- `database.ahk` additionally loads `sqlite3.dll` from the script directory
  via `#DllLoad`.

## paste.ahk API (class `Paste`)

Call these as `Paste.<Method>(...)` after `#Include "modules/paste.ahk"`.
`Paste.InitQPC()` runs automatically on load so the QPC helpers work without
`modules/utils.ahk`.

| Method | Description |
|--------|-------------|
| `Paste.DecideSend(hwnd, focusRestored, targetRid, selfRid)` | `"sent"` / `"refused_focus"` / `"refused_elevated"` / `"refused_no_target"` |
| `Paste.RestoreFocus(hwnd, timeoutMs)` | `SetForegroundWindow` + poll; returns `{ok, ticks}` (ticks in microseconds). |
| `Paste.SendPasteKeys()` | Counted `SendInput("^v")` |
| `Paste.FindMainWindow(exeName, frameClass)` | Returns frame hwnd by class (avoids the `CallTip` trap) |
| `Paste.EditorHwnd(frameHwnd)` | `ControlGetHwnd("Scintilla1", ...)` |
| `Paste.ReadEditorText(editorHwnd)` | `WM_GETTEXT` via `SendMessageTimeoutW`, 200 ms budget |
| `Paste.ClearTarget(frameHwnd)` | `WM_SETTEXT` to empty; returns true/false |
| `Paste.VerifyPaste(frameHwnd, tok, timeoutMs)` | Polls until text equals `tok`; returns `{verified, ticks, gotLength}` (ticks in microseconds). |
| `Paste.SelfRid()` | Self integrity RID: `GetCurrentProcess()` → `OpenProcessToken` → mandatory-label RID. |
| `Paste.ProcessRid(hwnd)` | Opens the process, opens its token (`OpenProcessToken`), then queries the mandatory-label RID. |

Timing convention: `Now()` returns microseconds, so the focus deadline is
`t0 + timeoutMs * 1000` and `focusMs` is reported as `focus.ticks / 1000`.

## Why verification matters

`SendInput` returns the number of events it queued, not the number delivered
to the intended window. It returns a number even when the target lost focus, so
a paste "verified" by that return value is not verified at all. This module
verifies by reading the target back (`ReadEditorText` / `VerifyPaste`) and by
requiring focus to be restored (`RestoreFocus`) and integrity to allow input
(`DecideSend` UIPI check) before anything is sent.

## Product modules added after Stage 0
These are new code, not copies from `stage0_lib/`. Each one is committed with a
synthetic test under `tests/` that touches no clipboard and no real history.
| Module | Contents |
|--------|----------|
| `kinds.ahk` | Kind detection (spec section 3a), the tidy rules used only for comparison, and link normalising. No I/O. |
| `cards.ahk` | Product card layer over `database.ahk`: `EnsureSchema`, `Add`, `Counts`, `Page`, `SearchCount`, `Full`, `TogglePin`, `Delete`. Adds columns to an existing database and never rewrites one. Plaintext; callers pass text in. An image must arrive with `opts.fp` (the picture's own fingerprint), because an image has no text to hash. |
| `format.ahk` | Row label, title, detail and preview text for the window. Pure functions of a row. |
| `picker.ahk` | The history window: tabs with counts, search, one page of rows, preview, time filter, paging, auto-lock. Never touches the clipboard; picking calls back with a card id. |
| `recall.ahk` | Card id to clipboard payload: `Payload`, `Place`, `Arm`, `ArmImages`, `MarkUsed`. Placing is impossible until a writer is armed, so loading this file cannot overwrite the owner's clipboard. A picture is placed only through an armed loader+writer pair; without them it is refused by name (`image_not_armed`), never faked from a path. |
| `settings.ahk` | `settings.ini` load/save with per-key defaults, plus `IdleTracker` (system idle time) for auto-lock. |
| `vault.ahk` | Portable PIN vault: PBKDF2-HMAC-SHA256 then AES-256-GCM via `bcrypt.dll`. A canary record distinguishes a wrong PIN from a damaged file. Tested but NOT wired into the product path: `history.db` is still plaintext. |

## imageput.ahk

ImagePut by iseahound (MIT). Clipboard image capture, PNG save/restore,
CF_DIBV5/CF_DIB/PNG format handling.
- Commit: 3dbdab519fbefc29dec0d4a974e781223d8a10dd (2026-10-21)
- Downloaded: 2026-11-20
- License: stage0_lib/LICENSE-ImagePut.txt

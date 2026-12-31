# Portable release (2026-12-23)

## What was built

A self-contained folder and ZIP outside the development repository:

- Folder: `G:\PortableAI\Releases\Clipboard\ClipboardManager\` — 31 files, 3,544,707 bytes (3.38 MB)
- ZIP: `G:\PortableAI\Releases\Clipboard\ClipboardManager-portable-2026-12-23.zip` — 1,668,477 bytes (1.59 MB), SHA-256 `C9F73ED9D63365E4D8207DA50203418D90E19C6F697B0037814026A789018E75`

Each file is a byte-identical copy of the repo file (SHA-256 checked, 0 mismatches):

- `clipboard.ahk` (entry script)
- `modules\` — 22 runtime modules: utils, settings, product, picture, capture, picker, recall, richpaste, settingsui, transfer, deliver, store, store_wiring, startup, cards, database, hash, kinds, format, thumbs, paste, vault
- `stage0_lib\imageput.ahk` (ImagePut 1.12, MIT)
- `sqlite3.dll` (SQLite 3.50.4 x64, public domain)
- `AutoHotkey64.exe` (AutoHotkey v2.0.26, unmodified, copied from `C:\Program Files\AutoHotkey\v2\`)
- `LICENSE-AutoHotkey-GPLv2.txt`, `LICENSE-ImagePut-MIT.txt`, `THIRD-PARTY-NOTICES.txt`
- `README.txt`, `Clipboard.cmd`

Excluded on purpose: vault files and their `.files\` sidecars, PIN (never stored), `settings.ini`, `logs\`, `armed.flag`, backups, history databases, tests, tools, experiments, and `modules\meaning_*.py/.ahk` (Python sidecar prototype, not used by the app).

Rebuild: copy those files from `G:\PortableAI\Apps\Clipboard` into the release folder, compare every SHA-256 against the repo copy, then run `Compress-Archive -Path G:\PortableAI\Releases\Clipboard\ClipboardManager -DestinationPath G:\PortableAI\Releases\Clipboard\ClipboardManager-portable-2026-12-23.zip -CompressionLevel Optimal`. Refresh README.txt and THIRD-PARTY-NOTICES.txt if versions or hashes change.

Also beside them, a source snapshot of the development repository (not a release — for keeping the full source and git history without opening the vault):

- `G:\PortableAI\Releases\Clipboard\Clipboard-source-2026-12-23.zip` — 16,109,862 bytes (15.36 MB), SHA-256 `0677D5DF7C073F2264BEDC9374E24359696FCF8326EF76DF3B2C4802150B24F9`, 2,544 entries under `Clipboard\`
- Holds the whole working tree including `.git\`, `docs\`, `tests\`, `tools\`, `modules\`, `stage0_lib\`, `experiments\`, `gate_*` evidence and the root scratch scripts
- Excludes the vault, `clipboard_vault.db.files\`, `backups\`, `logs\`, `settings.ini`, `armed.flag`, `keys\`, every `*.db*`, `*.cbin`, `*.cvlt`, `*.log`, `*.csv`, `.env*` and `service.json` (0 forbidden entries checked)

## Verified from the extracted ZIP

The ZIP was extracted to a throwaway folder and everything ran on the bundled `AutoHotkey64.exe` only (the installed AutoHotkey was never used):

- All 31 ZIP entries matched the release folder byte for byte; the package holds no settings.ini, armed.flag, database, `.cbin` or `.cvlt` file.
- Unarmed run (`clipboard.ahk`, no arguments): exit 0; stdout reports history, capture, paste and vault off and "Nothing is armed, so nothing was opened or read."; the only new file was `logs\startup.txt`. No database, no settings.ini, no armed.flag, no hotkey, no listener, no startup entry.
- `--report`: exit 0, same "Nothing is armed" text on stdout, nothing written.
- Synthetic suite, 15 test scripts copied into the extracted tree and run with the bundled exe — all pass, 0 failures: t_kinds 66, t_cards 85, t_format 31, t_vault 37, t_settings 132, t_store 53, t_picture 36, t_deliver 28, t_recall 63, t_product 99, t_store_product 57, t_search_vague 21, t_picker_vague 25, t_search_similar 16, t_picker_similar 16.
- No windowed, clipboard or focus-stealing test was run, because that would take over the desktop; picker and window tests stay in the dev repo.
- The running dev copy (PID 5628) stayed untouched, and the throwaway extraction folder was deleted afterwards.

## Safe move of an existing vault to the portable copy

1. Close the armed app that currently uses the vault.
2. Copy — do not move yet — the two pieces together, same base name: `clipboard_vault.db` and the folder `clipboard_vault.db.files\`. The folder holds the sealed payload records (`<sha256>.cbin`); without it big items cannot be read. Neither piece contains plaintext.
3. In the portable folder create `settings.ini` (or start the settings window once and save) with `vault_file = clipboard_vault.db`.
4. Beside `clipboard.ahk` create `armed.flag` whose first line lists the words you want, e.g. `history capture paste`.
5. Start the portable copy and type your PIN. The vault is not bound to this PC or Windows account.
6. Open the copied history and confirm your items are there; only then retire the old copy.

The vault file is a CVLT container (PBKDF2-HMAC-SHA256, 200,000 iterations, AES-256-GCM); the database runs in memory, and saves write a `.tmp` file then replace the vault atomically.

## Limits

- Windows only. The folder must be writable: logs, database, image and text folders and the `.files\` folder are written beside the script.
- One armed copy per Windows session: the app takes the session-wide mutex `Global\ClipboardManager_Stage0` and refuses a second armed copy with "Clipboard is already running." The unarmed and `--report` paths exit before the lock.
- No installer, no code signature, no updater. `start_with_windows` defaults to 0 and the app removes any HKCU Run value unless that setting is 1.
- In vault mode big-text splitting is disabled, so big text stays inside the vault.
- `AutoHotkey64.exe` is GPL v2; the license text is included. Copyright year of the RaptorX wrapper was never recorded, but that wrapper is not shipped.

## Update 2026-12-31 - refreshed to slice 18

- Copied the 22 runtime modules + `clipboard.ahk` from the repo into `ClipboardManager\`; 25/25 SHA-256 identical to the repo copies (0 mismatches). Changed modules: cards, database, picker, product, settings (slices 17-18 search).
- `README.txt` build-date line bumped to 2026-12-31; no version/hash changes, so THIRD-PARTY-NOTICES.txt untouched.
- `modules\README.md` is documentation, not a runtime module - stays out of the package (22 modules per the list above).
- New packages (runtime `logs\` excluded from both):
  - `ClipboardManager-portable-2026-12-31.zip` - 1,666,427 bytes, 31 entries under `ClipboardManager\`, SHA-256 `6F99EDA6761156A7B0243F394B4CD1A9717ECAAAC534DEF640329B171D3DD80A`.
  - `Clipboard-source-2026-12-31.zip` - 17,705,934 bytes, 2,615 entries under `Clipboard\` (includes `.git`, 912 git entries), SHA-256 `D2E4853CECFFF1ACE764AE98E329883130789D676EA60918A84F0B10B7BCC09F`. Built with `[IO.Compression.ZipFile]::CreateFromDirectory` because `Compress-Archive` skips hidden files and dropped the whole `.git` tree on the first attempt.
- Superseded and deleted: `ClipboardManager-portable-2026-12-23.zip`, `Clipboard-source-2026-12-23.zip`.
- Note: the live app runs from the dev repo (`G:\PortableAI\Apps\Clipboard\clipboard.ahk`); the release copy stays unarmed.

- Post-push note (2026-12-31): `Clipboard-source-*.zip` deleted - GitHub (EfeTheCaptain/Clipboard-Manager-AHK) now hosts the full source and history, and auto-generates a source archive per release. The portable zip stays: it is the downloadable, runnable artifact.

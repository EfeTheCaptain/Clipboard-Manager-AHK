# Capture & Paste-Back Plan — Smallest Next Increment

**Status:** Draft for review. No source edits yet.  
**Author:** planner (subagent)  
**Date:** 2026-12-05  
**Ground-truth docs:** `docs/ROADMAP.md`, `docs/SPEC_v1.txt`, `docs/LOG.md`, `modules/database.ahk` (commit 4df7af6, read-only)

---

## 0. Summary of the Three Tracks

| Track | Scope | Approval needed? | Runs by |
|-------|-------|------------------|---------|
| **A — Synthetic increment** | Capture pipeline (storage layer) fed synthetic payloads; clipboard-change notification registered but no data read; paste-back payload constructed in-process; full round-trip store→search→fetch→build-payload→assert byte-equality — all headless, disposable DB under `gate_c_proxy/` | **No** — autonomous, no clipboard touch, no production module edits | Coder agents (lane 1–3) |
| **B — FTS error/punctuation fix** | `modules/database.ahk`: make `FTSSearch`/`Query` surface genuine SQLite errors instead of returning empty rows; add a precise, documented user-input→FTS5 quoting/escaping rule; synthetic test matrix in `gate_c_proxy/` that must pass before the module is touched | **Yes** — edits `modules/database.ahk` (committed, read-only until owner approves) | Planner proposes; coder implements after owner sign-off |
| **C — Real-clipboard spike (disclosure only)** | Single smallest real-clipboard test: exactly what bytes are READ, where WRITTEN/stored, for how long, when/how deleted, what Ditto/clipboard_tts additionally capture, and that PIN encryption is NOT implemented so nothing is protected | **Yes — explicit consent required before any run** | Not planned to run; this track is a disclosure document awaiting owner consent |

---

## 1. Track A — Synthetic-Only Increment (Autonomous)

### 1.1 What this proves and what it does NOT prove

| Proves (synthetic) | Does NOT prove (requires real clipboard) |
|--------------------|------------------------------------------|
| Storage layer accepts synthetic payloads, deduplicates by fingerprint, updates count/last-copied/source-app correctly | Clipboard **format enumeration** works (CF_TEXT, CF_UNICODETEXT, CF_HTML, CF_HDROP, PNG, etc.) |
| FTS index (with quoting fix from Track B) returns correct rowids for punctuation-heavy content | Clipboard **locking/retries** (spec §13 line 184: 3 retries at 20/50/150 ms) behave under contention |
| `LikeScan` fallback finds rows FTS misses | **Delayed rendering** (owner app supplies data on demand) is handled |
| Paste-back **payload assembly** (text + HTML + file list + image) produces byte-exact round-trip when fed back into storage layer | **Auto-paste** (`SendInput Ctrl+V`) lands in the target app; elevated-target fallback works |
| Capture **dedupe logic** (tidy rules §3 lines 43–50) merges/splits correctly for synthetic variants | **Clipboard-change notification** (`WM_CLIPBOARDUPDATE` via `AddClipboardFormatListener`) fires reliably in the real message loop |
| Window **population query** (newest 100, pinned first) returns right rows | **Window drawing/preview/scroll** performance (Gate C scope) |

### 1.2 File-Level Tasks (each task = one file, one verification gate)

All tasks write under `gate_c_proxy/synthetic_capture/` (new folder). Each task has a `Done when:` line — the orchestrator runs that one command and checks the output.

#### Task A1-pre — `gate_c_proxy/synthetic_capture/capture_pipeline_pre.ahk`
**Purpose:** Feed the storage layer (`modules/database.ahk`) synthetic items directly, bypassing the clipboard entirely. Exercise: insert → **duplicate detection via `DuplicateLookup`** (current schema has no `count`/`last_copied`/`source_app` columns; `fingerprint` is `UNIQUE` so re-insert throws constraint error) → search (FTS + LIKE) → fetch full content → build paste payload → assert byte-equality. **Uses ONLY punctuation-free tokens** so it passes on the CURRENT (unfixed) module.

**Seam:** Uses only `SQLiteTest.Init`, `CreateSchema`, `InsertText`, `InsertTextWithStmt`, `FTSSearch`, `LikeScan`, `Query`, `GetRowCount`. No `Clipboard*`, no `OnClipboardChange`, no GUI.

**Acceptance criteria (single command):**
```ahk
; Run: AutoHotkey64.exe gate_c_proxy/synthetic_capture/capture_pipeline_pre.ahk
; Output file: gate_c_proxy/synthetic_capture/capture_pipeline_pre_results.txt
; Must contain exactly these lines (order free):
PASS: Insert 100 synthetic items, all unique fingerprints (tokens: alphanum/underscore only)
PASS: DuplicateLookup(existing_fingerprint) returns row — proves duplicate detection works
PASS: Insert same fingerprint again → throws UNIQUE constraint error (current module behaviour)
PASS: FTSSearch('plain_token_no_punctuation') returns rowid of item containing it
PASS: LikeScan('partial') returns superset of FTSSearch rows
PASS: Fetch full text_content for rowid X → byte-equals original inserted body
PASS: BuildPastePayload(rowid X) → {text:..., html:..., files:..., image:...} round-trips byte-exact
PASS: Zero clipboard API calls (assert no `Clipboard` variable read/write, no `OpenClipboard`)
ALL_ASSERTIONS_PASS
```

**Out of scope:** Clipboard format detection, tidy rules (tested separately in Stage 0), real notification handler, punctuation-heavy queries.

**Dependencies:** None (starts fresh disposable DB). **Can run TODAY.**

---

#### Task A1-post — `gate_c_proxy/synthetic_capture/capture_pipeline_post.ahk`
**Purpose:** Same as A1-pre but **includes punctuation-heavy queries** (hyphens, colons, parens, quotes, prefixes, mixed-script). **Requires Track B (M-B1) fix** — cannot pass on current module.

**Seam:** Identical to A1-pre.

**Acceptance criteria (single command):**
```ahk
; Run: AutoHotkey64.exe gate_c_proxy/synthetic_capture/capture_pipeline_post.ahk
; Output file: gate_c_proxy/synthetic_capture/capture_pipeline_post_results.txt
; Must contain exactly these lines (order free):
PASS: Insert 50 synthetic items with punctuation-heavy content (hyphens, colons, parens, quotes, paths)
PASS: FTSSearch('exact phrase with "quotes" and -hyphens') returns rowid of item containing it
PASS: FTSSearch('foo:bar') returns rowid
PASS: FTSSearch('foo (bar)') returns rowid
PASS: FTSSearch('prefix*') returns rowid (prefix search via quoted token)
PASS: FTSSearch('中文-test') returns rowid
PASS: FTSSearch('C:\\path\\to\\file') returns rowid
PASS: LikeScan fallback works when FTS query would error (empty input, malformed)
PASS: All punctuation queries byte-equals original on fetch + BuildPastePayload round-trip
ALL_ASSERTIONS_PASS
```

**Out of scope:** Real clipboard, real notification, real paste, window.

**Dependencies:** **Track B (M-B1) MUST be implemented first.** Runs after `modules/database.ahk` has `Query` step-error throw + `SanitizeFTS5`.

---

#### Task A2 — `gate_c_proxy/synthetic_capture/clipboard_notification_probe.ahk`
**Purpose:** Register `AddClipboardFormatListener` and assert the notification fires, **with zero clipboard data reads AND zero clipboard writes**. Proves the message-loop plumbing works without touching the real clipboard.

**Seam:** `OnClipboardChange(callback)` wrapper that calls `DllCall("AddClipboardFormatListener")`, creates a hidden GUI window, then **posts a synthetic `WM_CLIPBOARDUPDATE` to its own window** via `PostMessage`. No `SetClipboardData`, no helper process, no real clipboard change. The callback increments a counter; test asserts counter > 0.

**Acceptance criteria (single command):**
```ahk
; Run: AutoHotkey64.exe gate_c_proxy/synthetic_capture/clipboard_notification_probe.ahk
; Output: gate_c_proxy/synthetic_capture/notification_probe_results.txt
PASS: AddClipboardFormatListener returns success
PASS: Hidden GUI created for message loop
PASS: Callback invoked N times (N ≥ 1) via PostMessage(WM_CLIPBOARDUPDATE) to own window
PASS: Callback body reads ZERO clipboard data (no `Clipboard`, `ClipboardAll`, `GetClipboardData`)
PASS: RemoveClipboardFormatListener returns success
PASS: Zero clipboard API writes (no `SetClipboardData`, `OpenClipboard`, `EmptyClipboard`)
ALL_ASSERTIONS_PASS
```

**Out of scope:** Real clipboard content, format enumeration, retry logic, delayed rendering.

**Dependencies:** None. **Can run TODAY.**

---

#### Task A3 — `gate_c_proxy/synthetic_capture/paste_payload_builder.ahk`
**Purpose:** Given a stored row (text, HTML, file list, image path), construct the exact payload the product would place on the clipboard (`ClipboardAll`-style multi-format), **without ever calling the clipboard API**. Assert the builder is deterministic and reversible.

**Seam:** Pure function `BuildPastePayload(row) → {cf_text, cf_unicodetext, cf_html, cf_hdrop, cf_png}`. Uses only in-memory `Buffer`/`StrPut`. No `OpenClipboard`, `SetClipboardData`, `CloseClipboard`.

**Acceptance criteria (single command):**
```ahk
; Run: AutoHotkey64.exe gate_c_proxy/synthetic_capture/paste_payload_builder.ahk
; Output: gate_c_proxy/synthetic_capture/paste_payload_results.txt
PASS: Text-only row → payload has CF_UNICODETEXT + CF_TEXT, byte-exact match
PASS: Table row (HTML blob) → payload has CF_HTML with correct header offsets, byte-exact match
PASS: File-copy row (CF_HDROP paths) → payload has CF_HDROP with double-null-terminated list, byte-exact match
PASS: Image row (PNG path) → payload has CF_PNG (or CF_DIBV5) bytes matching file, byte-exact match
PASS: Mixed row (text + HTML + files) → all formats present, each byte-exact
ALL_ASSERTIONS_PASS
```

**Out of scope:** Actually placing payload on clipboard, `SendInput` paste verification, elevated-target fallback.

**Dependencies:** Task A1-pre (needs row schema).

---

#### Task A4-pre — `gate_c_proxy/synthetic_capture/full_roundtrip_pre.ahk`
**Purpose:** End-to-end synthetic round-trip with **punctuation-free tokens only**. This is the **single synthetic gate** for Track A (pre-FTS-fix).

**Seam:** Composes Tasks A1-pre + A3. Runs against disposable DB. No clipboard, no GUI.

**Acceptance criteria (single command):**
```ahk
; Run: AutoHotkey64.exe gate_c_proxy/synthetic_capture/full_roundtrip_pre.ahk
; Output: gate_c_proxy/synthetic_capture/full_roundtrip_pre_results.txt
PASS: 50 items inserted (10 text, 10 code, 10 tables w/ HTML, 5 file lists, 5 images w/ PNG paths, 10 mixed) — all tokens alphanum/underscore
PASS: For each item: FTSSearch(unique_token) → rowid; LikeScan(partial) → includes rowid
PASS: For each item: Fetch full text_content → byte-equals insert body
PASS: For each item: BuildPastePayload(rowid) → payload; ParsePayload(payload) → byte-equals original
PASS: DuplicateLookup(item3_fingerprint) returns row — proves duplicate detection works
PASS: Insert same fingerprint again → throws UNIQUE constraint error (current module behaviour)
PASS: Zero clipboard API calls, zero GUI calls
ALL_ASSERTIONS_PASS
```

**Out of scope:** Real clipboard, real notification, real paste, window, punctuation queries.

**Dependencies:** Tasks A1-pre, A3 (can be developed in parallel, integrated here). **Can run TODAY.**

---

#### Task A4-post — `gate_c_proxy/synthetic_capture/full_roundtrip_post.ahk`
**Purpose:** End-to-end synthetic round-trip **including punctuation-heavy queries**. Requires Track B (M-B1).

**Seam:** Composes Tasks A1-post + A3. Runs against disposable DB. No clipboard, no GUI.

**Acceptance criteria (single command):**
```ahk
; Run: AutoHotkey64.exe gate_c_proxy/synthetic_capture/full_roundtrip_post.ahk
; Output: gate_c_proxy/synthetic_capture/full_roundtrip_post_results.txt
PASS: 50 items inserted with punctuation-heavy content (hyphens, colons, parens, quotes, paths, mixed-script)
PASS: For each item: FTSSearch(punctuation_token) → rowid (via SanitizeFTS5); LikeScan(partial) → includes rowid
PASS: For each item: Fetch full text_content → byte-equals insert body
PASS: For each item: BuildPastePayload(rowid) → payload; ParsePayload(payload) → byte-equals original
PASS: DuplicateLookup(item3_fingerprint) returns row — proves duplicate detection works
PASS: Insert same fingerprint again → throws UNIQUE constraint error (current module behaviour)
PASS: FTSSearch error on malformed input → caught, logged, falls back to LikeScan → still finds row
PASS: Zero clipboard API calls, zero GUI calls
ALL_ASSERTIONS_PASS
```

**Out of scope:** Real clipboard, real notification, real paste, window.

**Dependencies:** Tasks A1-post, A3, **Track B (M-B1) MUST be implemented first.**

---

### 1.3 Track A Milestones (added to ROADMAP)

| Milestone | Done when (testable lines) |
|-----------|----------------------------|
| **M-A1-pre: Synthetic capture pipeline green (punctuation-free)** | `capture_pipeline_pre.ahk` prints `ALL_ASSERTIONS_PASS`<br>`clipboard_notification_probe.ahk` prints `ALL_ASSERTIONS_PASS`<br>`paste_payload_builder.ahk` prints `ALL_ASSERTIONS_PASS`<br>`full_roundtrip_pre.ahk` prints `ALL_ASSERTIONS_PASS`<br>All four outputs committed under `gate_c_proxy/synthetic_capture/` with timestamps |
| **M-A1-post: Synthetic capture pipeline green (punctuation-inclusive)** | `capture_pipeline_post.ahk` prints `ALL_ASSERTIONS_PASS`<br>`full_roundtrip_post.ahk` prints `ALL_ASSERTIONS_PASS`<br>All outputs committed under `gate_c_proxy/synthetic_capture/` with timestamps<br>**Requires M-B1 first** |

---

## 2. Track B — FTS Error/Punctuation Fix (Plan Now, Implement After Approval)

### 2.1 Problem Statement (from `docs/LOG.md` and `fts_deep_probe_results.txt`)

- `FTSSearch('ZQ-DEEPROOT-0001')` (bare hyphenated token) → SQLite `step_rc = 1 (SQLITE_ERROR)`, `errmsg = "no such column: DEEPROOT"`, but wrapper returns `row_count: 0` with **no exception**.
- `FTSSearch('"ZQ-DEEPROOT-0001"')` (quoted phrase) → works, returns row.
- `LikeScan` finds the row regardless (substring path unaffected).
- **Impact:** A user query containing punctuation (hyphen, colon, parens, etc.) can silently read as "nothing found" — a genuine SQLite error is reported as "no results".

### 2.2 Required Changes to `modules/database.ahk` (Smallest Diff)

#### 2.2.1 `Query` method (lines 102–135) — surface step errors

**Current:** `while DllCall("sqlite3_step") = 100 { ... }` — loop exits on any non-100 (including `SQLITE_ERROR=1`, `SQLITE_MISUSE=21`, etc.), then returns `rows` (possibly empty). No error check.

**Fix:** After the loop, capture `step_rc`. If `step_rc != 101 (SQLITE_DONE)`, throw with `sqlite3_errmsg`. Reset statement before throwing.

```ahk
static Query(sql, params*) {
    stmt := SQLiteTest._Prepare(sql)
    for i, param in params
        SQLiteTest._Bind(stmt, i, param)
    rows := []
    step_rc := 0
    while (step_rc := DllCall("sqlite3.dll\sqlite3_step", "Ptr", stmt)) = 100 {
        ; ... existing row build ...
    }
    ; NEW: check step result
    if (step_rc != 101) {  ; not SQLITE_DONE
        errPtr := DllCall("sqlite3.dll\sqlite3_errmsg", "Ptr", SQLiteTest.db, "Ptr")
        errMsg := StrGet(errPtr, "UTF-8")
        DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
        throw "sqlite3_step failed (" step_rc "): " errMsg " | SQL: " sql
    }
    DllCall("sqlite3.dll\sqlite3_reset", "Ptr", stmt)
    return rows
}
```

**Effect on callers:** Existing callers (`FTSSearch`, `LikeScan`, `DuplicateLookup`, `GetRowCount`, integration tests) already run inside `try/catch` or are top-level scripts that log errors. No caller change needed — they will now see a thrown `Error` instead of an empty array.

#### 2.2.2 `FTSSearch` (line 264–266) — add input quoting/escaping **before** the query

**Current:** `return SQLiteTest.Query("SELECT rowid FROM items_fts WHERE text_content MATCH ? LIMIT 100", query)`

**Fix:** Transform `query` → `SanitizeFTS5(query)` (new helper), then call `Query`.

#### 2.2.3 New helper: `SanitizeFTS5(userInput)` — precise, documented rule

**Location:** `modules/database.ahk`, new static method in `SQLiteTest` class.

**Rule (FTS5 unicode61 tokenizer + MATCH syntax):**

| User input | Transformation | Rationale |
|------------|----------------|-----------|
| Empty / whitespace only | Return `""` (empty string) → `Query` returns all rows (LIKE fallback handles) | Empty MATCH is a syntax error in FTS5 |
| Contains unbalanced `"` | Escape each `"` as `""` (SQLite string literal), then wrap tokens | Prevents injection / parse error |
| Token contains any of `- : ( ) [ ] { } ^ * + ~ < > @` | Wrap **each token** in double quotes: `token` → `"token"` | These are FTS5 operators; bare hyphen parses as minus (column ref) |
| Token is pure alphanumeric/underscore (no special chars) | Leave as-is | Safe for MATCH |
| Prefix `*` on a token (e.g., `pref*`) | Allow **only as suffix on a quoted token**: `"pref*"` | FTS5 supports prefix search only inside quotes |
| Mixed script (Latin + CJK + Arabic, etc.) | Tokenize on whitespace, apply per-token rules above | unicode61 handles scripts; operators are ASCII-only |
| Input already has quoted phrases (e.g., `"exact phrase"`) | Preserve quotes, escape internal `"` as `""`, do not double-wrap | User intent: phrase search |

**Algorithm (pseudocode):**
```
SanitizeFTS5(input):
    if input.Trim() == "": return ""
    tokens := SplitOnWhitespace(input)  ; preserves quoted phrases as single tokens
    out := []
    for each token in tokens:
        if token.StartsWith('"') && token.EndsWith('"'):
            inner := token[1:-1].Replace('"', '""')
            out.Push('"' inner '"')
        else if token.ContainsAny('-:()[]{} ^*+~<>@'):
            escaped := token.Replace('"', '""')
            out.Push('"' escaped '"')
        else if token.EndsWith('*'):
            escaped := token.Replace('"', '""')
            out.Push('"' escaped '"')   ; prefix only allowed quoted
        else:
            out.Push(token.Replace('"', '""'))  ; escape any stray quotes
    return out.Join(' ')
```

**Fallback to LIKE:** If `SanitizeFTS5` returns `""` (empty input) OR `FTSSearch` throws (genuine error after fix), caller falls back to `LikeScan("%" raw_input "%")`. **Never** fall back silently on error — log the error, then try LIKE.

### 2.3 Synthetic Test Matrix (Must Pass BEFORE Touching `modules/database.ahk`)

All tests under `gate_c_proxy/fts_fix/` (new folder). Each test: disposable DB, synthetic data, runs `FTSSearch` and `LikeScan` via the **current** (buggy) module, records expected PASS/FAIL. After the fix, the same tests must flip to all PASS.

| Test ID | Query (raw user input) | Stored content contains | Current `FTSSearch` | Expected after fix | `LikeScan` (control) |
|---------|------------------------|-------------------------|---------------------|--------------------|----------------------|
| B1 | `ZQ-DEEPROOT-0001` | `ZQ-DEEPROOT-0001` | **FAIL** (0 rows, error swallowed) | PASS (1 row) | PASS |
| B2 | `"ZQ-DEEPROOT-0001"` | `ZQ-DEEPROOT-0001` | PASS | PASS | PASS |
| B3 | `deeproot` | `ZQ-DEEPROOT-0001` | PASS (tokenized) | PASS | PASS |
| B4 | `foo:bar` | `foo:bar` | **FAIL** (colon = operator) | PASS | PASS |
| B5 | `foo (bar)` | `foo (bar)` | **FAIL** (parens = grouping) | PASS | PASS |
| B6 | `prefix*` | `prefix123` | **FAIL** (bare prefix) | PASS (as `"prefix*"`) | PASS |
| B7 | `"prefix*"` | `prefix123` | PASS | PASS | PASS |
| B8 | `unbalanced " quote` | `unbalanced " quote` | **FAIL** (parse error) | PASS (escaped) | PASS |
| B9 | `""` (empty) | anything | **FAIL** (syntax error) | PASS (returns all / fallback) | PASS |
| B10 | `中文-test` | `中文-test` | **FAIL** (hyphen) | PASS | PASS |
| B11 | `C:\path\to\file` | `C:\path\to\file` | **FAIL** (colons, backslashes) | PASS | PASS |
| B12 | `SELECT * FROM users` | `SELECT * FROM users` | **FAIL** (SQL keywords as operators) | PASS | PASS |

**Test harness:** `gate_c_proxy/fts_fix/run_matrix.ahk` — inserts 20 rows covering all tokens, runs each query through current `FTSSearch` + `LikeScan`, writes `fts_matrix_results.txt` with PASS/FAIL per row. **Gate:** After fix, same script must print `ALL_MATRIX_TESTS_PASS`.

### 2.4 Track B Milestone (added to ROADMAP — **NEEDS-USER-APPROVAL**)

| Milestone | Done when (testable lines) |
|-----------|----------------------------|
| **M-B1: FTS error surfacing + punctuation rule implemented** | `gate_c_proxy/fts_fix/run_matrix.ahk` prints `ALL_MATRIX_TESTS_PASS` (against **fixed** `modules/database.ahk`)<br>`modules/database.ahk` diff shows only: `Query` step-error throw, `SanitizeFTS5` helper, `FTSSearch` calls it<br>No schema change, no other module edited<br>Existing integration test (`gate_c_proxy/integration_test/integration.ahk`) still passes (7/8, FAIL 5 only for deep hyphenated token — now a **query-time** fix, not data loss) |

---

## 3. Track C — Real-Clipboard Spike (Disclosure Only — Do Not Run)

**This track is a disclosure document. It will not be executed without explicit owner consent.**

### 3.1 The Single Smallest Real-Clipboard Test

**Name:** `gate_c_proxy/real_clipboard_spike/one_copy_roundtrip.ahk` (not written yet)

**What it does:**
1. Registers `AddClipboardFormatListener` (real notification).
2. Waits for **one** external copy (user presses Ctrl+C in any app).
3. Reads clipboard **once** via named formats (`CF_UNICODETEXT`, `CF_HTML`, `CF_HDROP`, `CF_PNG` — no `ClipboardAll`).
4. Inserts into disposable DB (`gate_c_proxy/real_clipboard_spike/spike.db`).
5. Searches it back (FTS + LIKE).
6. Builds paste payload, writes to clipboard (**one** `SetClipboardData` per format).
7. Sends `Ctrl+V` to the **same** app (focus tracked).
8. Verifies paste by reading target app's text (not `SendInput` return value).
9. Deletes the DB row, deletes the DB file, clears clipboard.

### 3.2 Exact Disclosure (Owner Must Approve Each Line)

| # | Question | Answer |
|---|----------|--------|
| 1 | **What bytes are READ?** | All formats present at the moment of copy: `CF_UNICODETEXT` (UTF-16), `CF_HTML` (UTF-8 with header), `CF_HDROP` (double-null-terminated UTF-16 path list), `CF_PNG` (raw PNG bytes). **No `ClipboardAll`**. Size capped at 100 KB text / 10 MB image per spec §4 lines 80, 85. |
| 2 | **Where are they WRITTEN/stored?** | Disposable SQLite file: `gate_c_proxy/real_clipboard_spike/spike.db` (+ WAL/SHM). **Same folder as synthetic tests, not the production `history.db`**. Row inserted with fingerprint, full text_content, prefix (4 KB), format tag, size, timestamp, path (for images/files). |
| 3 | **For how long?** | DB file exists from insert until **end of script** (step 9). Row deleted before script exits. DB file + WAL + SHM deleted before script exits. **Lifetime: < 30 seconds typical.** |
| 4 | **When and how are they deleted?** | `DELETE FROM items WHERE id = ?` → `PRAGMA wal_checkpoint(TRUNCATE)` → `FileDelete(spike.db)`, `FileDelete(spike.db-wal)`, `FileDelete(spike.db-shm)`. Clipboard cleared via `Clipboard := ""` after paste verification. |
| 5 | **What do Ditto / clipboard_tts / keyboard_remap / volume-control additionally capture?** | **All four** are running (per user). They will see: <br>• The **original copy** (user's Ctrl+C) — they already capture this. <br>• The **programmatic paste** (our `SetClipboardData` + `SendInput Ctrl+V`) — they will capture the pasted content as a **new clipboard event**. <br>• Our script's clipboard **write** (step 6) — they will capture the payload we place. <br>**No way to suppress this.** Owner must accept that these tools log the spike's data. |
| 6 | **Is PIN encryption implemented?** | **NO.** Spec §12 lines 168–181 lists `settings.ini` keys; no PIN/encryption key exists. Data in `spike.db` is **plaintext**. Windows Search / Everything / backups / crash dumps can index it. Spec §13 line 192: "Log never holds clipboard content" — but the **database does**. |
| 7 | **What is the fallback if paste fails (elevated target)?** | Spec §5 line 99: "If the paste fails, the item is already on the clipboard. Press Ctrl+V." The spike will **not** test elevated targets — only same-app paste. |

### 3.3 Owner Consent Required (Explicit Checklist)

Before this spike runs, owner must confirm **all**:

- [ ] I accept that Ditto, clipboard_tts, keyboard_remap, volume-control will capture the spike's clipboard write and paste as new history entries.
- [ ] I accept that the spike reads my **actual clipboard content** (one copy of my choosing) and stores it in a disposable plaintext SQLite file for < 30 seconds.
- [ ] I understand PIN encryption is **not implemented**; nothing is protected.
- [ ] I will choose the copy content (text / link / code / table / image / file) and the target app for paste.
- [ ] I will run the script **from my interactive desktop** (agent-spawned AHK cannot create ListView; spike has no GUI but needs clipboard access).

### 3.4 Track C Milestone (ROADMAP — **NEEDS-USER-APPROVAL**)

| Milestone | Done when (testable lines) |
|-----------|----------------------------|
| **M-C1: Real-clipboard spike executed with owner consent** | Spike script runs, prints `SPIKE_COMPLETE` with: bytes read, formats seen, DB path, delete confirmation, paste verified<br>Owner confirms no unexpected side effects (Ditto/clipboard_tts entries acceptable)<br>**No commit** — spike code and DB remain in `gate_c_proxy/real_clipboard_spike/` only |

---

## 4. Cross-Track Dependencies (Corrected)

```
Track A-pre (A1-pre, A2, A3, A4-pre) ──► Can start TODAY (uses current module, punctuation-free only)
       │
       │ needs SanitizeFTS5 + Query error throw for punctuation correctness
       ▼
Track B (M-B1) ───────────────────────► Plan written; implements after owner approval
       │
       │ enables punctuation-inclusive synthetic tests
       ▼
Track A-post (A1-post, A4-post) ─────► Runs AFTER M-B1 (same module, now fixed)
       │
       │ enables real-clipboard search to not silently fail
       ▼
Track C (M-C1) ──────────────────────► Disclosure only; runs only after A-post+B green + explicit owner consent
```

- **Track A-pre tasks (A1-pre, A2, A3, A4-pre)** can start **today** — they use the **current** `modules/database.ahk` with punctuation-free tokens only. No FTS errors triggered.
- **Track B (M-B1)** must be implemented (owner approval → coder edits `modules/database.ahk`) before any punctuation-heavy test can pass.
- **Track A-post tasks (A1-post, A4-post)** run **after M-B1** on the fixed module.
- **Track C** is **not planned to run**. It exists only as a disclosure document awaiting explicit owner consent.

---

## 5. What Is NOT In This Plan (Explicit Exclusions)

| Excluded | Reason |
|----------|--------|
| Editing `modules/database.ahk` before owner approval | Committed read-only (4df7af6); user said "don't modify production modules without asking" |
| Schema changes (embedding table, versioned vectors) | Post-Gate B/C decision (ROADMAP §16.8) |
| PIN encryption, auto-lock | Not implemented; explicitly excluded from spike disclosure |
| Window drawing, preview, scroll, 100-row rendering | Gate C scope (separate, already measured 7/8) |
| Image capture (PNG save, Inbox, sweep) | Stage 3 |
| Tray menu, settings.ini, Start-with-Windows | Stage 4 |
| Semantic search / embedding model | R5, post-Gate B |
| Source-app/window-title/ domain capture (D42) | Post-Gate B, model-free but schema-dependent |

---

## 6. Assumptions (Marked `[assumed]`)

1. `[assumed]` The paste payload builder (Task A3) can construct `CF_HTML` with correct header offsets (`StartHTML`, `EndHTML`, `StartFragment`, `EndFragment`) using the raw HTML blob stored in `formatting_copy` column — **untested, no Stage 0 coverage for HTML round-trip via clipboard API**.
2. `[assumed]` `CF_HDROP` paths are stored as absolute paths in `path` column; builder converts to double-null-terminated UTF-16 — **untested**.
3. `[assumed]` Image rows store relative PNG path in `path` column; builder reads file and emits `CF_PNG` — **untested** (Stage 0 T4b tested image save/restore via `ImagePut`, not clipboard formats).
4. `[assumed]` The `SanitizeFTS5` rule covers all FTS5 operators for `unicode61 remove_diacritics 2` tokenizer — **needs verification against SQLite FTS5 docs**.
5. `[assumed]` Fallback to `LikeScan` on empty input or FTS error is acceptable UX — **product decision, not technical**.

---

## 7. Files to Create (Summary)

```
gate_c_proxy/
  synthetic_capture/
    capture_pipeline.ahk
    clipboard_notification_probe.ahk
    paste_payload_builder.ahk
    full_roundtrip.ahk
  fts_fix/
    run_matrix.ahk
    (test data inserted by script)
  real_clipboard_spike/
    one_copy_roundtrip.ahk   (NOT written — disclosure only)
docs/CAPTURE_PLAN.md         (this file)
docs/ROADMAP.md              (updated with M-A1, M-B1, M-C1 milestones)
```

---

**End of CAPTURE_PLAN.md**
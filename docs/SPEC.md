# SPEC — Bekko meaning-search, synthetic stage (2026-12-16)

Source request: `docs/CHANGES.md`, 2026-12-15 entry (verbatim owner wording).
This spec does **not** supersede `docs/SPEC_v1.txt`; it adds one optional,
off-by-default picker mode and this stage's measurement/security rules.

## 0. Assumptions (reject these first)

- **[assumed A1] Runtime.** A persistent local Python 3.11.3 sidecar uses pinned onnxruntime 1.31.0, numpy 2.4.6 and tokenizers 0.23.3 on one CPU thread, with versioned binary RPC over a current-user-only overlapped named pipe; there is no native DLL binding, cloud service or automatic download.
  **Implications:** The owner accepts a local Python runtime and a new IPC/process lifecycle as prototype dependencies, with M1 required to prove nonblocking transport before downstream work.
- **[assumed A2] Harness-only scope.** The fourth control exists only in the synthetic test harness and is **not in the product picker**; `clipboard.ahk` is unchanged, and `Meaning.Configure` refuses anything except an open encrypted `SecureStore` under `tests\_meaning*`.
  **Implications:** The owner accepts a test-only prototype rather than a product-visible feature, with production wiring requiring separate approval.
- **[assumed A3] Test-only control and defaults.** The harness checkbox is labelled `Meaning search (beta)` and is unchecked on every launch; no setting persists, and the product picker has no meaning control or changed status text.
  **Implications:** The owner accepts that meaning search is always opt-in per harness session and that this step delivers no product-picker UI.
- **[assumed A4] Input, streaming chunking and exclusions.** Document input is exactly `text_content + "\nSource app: " + source_app + "\nSource title: " + source_title` (null metadata empty), hashed as streaming UTF-8 without normalisation and tokenized incrementally without truncation into 126-content-token chunks with `[CLS]`/`[SEP]`; maximum chunk cosine maps to the parent, so 126 tokens is a chunk size, not a history-size or item-size cap. Full original item storage is unchanged and no item is excluded solely for exceeding 4 MiB or any length: indexing streams content/metadata in bounded frames with a bounded chunk/vector working set and preserves token boundaries across frames. Only empty/whitespace documents (`empty_input`), temporarily pending/new/changed items, and failed items are non-searchable; trimmed queries over 512 UTF-8 bytes or 126 content tokens are refused with clear `query_too_long` message, never silently truncated. If a searchable-content limit proves unavoidable during bounded-memory implementation, stop and bring the trade-off to the owner; never silently adopt a cap.
  **Implications:** The owner accepts streaming implementation complexity and explicit refusal only for over-long queries or empty inputs, plus temporary indexing gaps; any unavoidable searchable-content limit is escalated rather than silently adopted.
- **[assumed A5] Ranking, labels and existing search.** Meaning ranks only active ready text/link/code/table/web/list candidates by brute-force cosine with no relevance cutoff, so results are explicitly labelled `potentially unrelated`, with ties in pinned/time/id order and kind/time filters applied before ranking; hard-negative queries are included in the experiment. Excluding images from the model pool does not change exact, any-word or typo/suffix search or their `source_app`/`source_title` matching: all three keyword modes, kind/time filters and app/title metadata search (including images) remain available and untouched.
  **Implications:** The owner accepts that unthresholded meaning results may be irrelevant and carry a visible warning, while keyword modes, filters and image metadata search stay available as explicit alternatives.
- **[assumed A6] Incomplete indexing, generations and restarts.** A model/tokenizer/configuration or input-version change creates a new `building` generation over a fixed snapshot of eligible item IDs present when it starts; the old active generation serves until a bounded activation deadline (default 120 s, harness-configurable), and only ready vectors of the single active generation rank, so models never mix. On the deadline the ready snapshot is activated if at least one item is ready, with unfinished/error snapshot items left pending/error and reported; otherwise `activation_deadline_no_ready` is reported, and new/changed items are incremental work after activation so arrivals cannot postpone switching forever. Ready rows survive sealed-store restart and pending work resumes; partial items never rank, and failed items stay visible errors until retry. Retiring a generation deletes only its derived vectors/rows, never original `items` history, via normal SQLite removal and checkpoint, without claiming physical secure erasure.
  **Implications:** The owner accepts old-generation results during migration, partial snapshot activation or explicit no-ready reporting at the deadline, retryable errors and honest logical removal of derived data; original history is never deleted and no physical erasure is promised.
- **[assumed A7] Hidden test and later visible test.** Correctness and initial measurement stay hidden with `Picker._Build`; hidden query-to-list-update timing is only an approximation and is never reported as proof of visible painted results. Actual cold/warm query-to-visible-results timing requires a later window test when the owner is available, and no existing focus-stealing suite, clipboard, hotkey or paste is run.
  **Implications:** The owner accepts that the initial prototype cannot close the visible-latency requirement and that a later explicitly attended window test remains necessary.
- **[assumed A8] Cold, warm and cache growth.** Cold means fresh AutoHotkey and sidecar processes, an empty sidecar cache, model/tokenizer verification and load, sealed-store reopen and cache hydration; the OS file cache is not flushed, so this is process-cold, not machine-cold. Warm means the sidecar and model are resident and required vectors are available through the active cache path; initial measurement may load all vectors into memory if they fit, but full residency is not a permanent requirement. As history grows, use a bounded-memory sidecar cache with encrypted-store-backed misses or streaming vectors from the sealed, decrypted in-memory store through the sidecar without plaintext spill; existing SecureStore image memory is reported separately and not claimed bounded.
  **Implications:** The owner accepts full residency for the initial fit-based measurement only, followed by bounded-memory cache or streaming design work as history grows; process-cold is not cold-boot evidence.
- **[assumed A9] Measurement budget and targets.** The 20-minute budget applies to the initial prototype measurement and is never a reason to skip correctness checks; at 20,000 items if practical, exact bytes and both MB (1,000,000 bytes) and MiB (1,048,576 bytes) are reported against the unchanged roughly 150–200 MB budget, without treating 200 MB as 200 MiB. A 500 ms warm p95 is a stretch target, not a hard requirement; the report covers the full query-to-results path and compares it with the owner's roughly one-second goal.
  **Implications:** The owner accepts measured stretch/budget misses being reported rather than failing or shortening correctness work, with visible-latency completion still dependent on A7.
- **[assumed A10] Capture and durable-save evidence.** Enqueueing alone is not proof of nonblocking capture: while indexing is active, synthetic tests measure handler time against the existing 2 ms target, queue depth/age/drain, and capture-to-durable-save latency including the sealed-store flush, recording every failure and backlog. No embedding, model call, pipe wait or file I/O occurs in `Capture._OnChange`; indexing uses bounded timer slices, and real clipboard capture remains untested.
  **Implications:** The owner accepts synthetic-only evidence with reported latency/backlog limits, not a claim that real Windows clipboard capture has been proven nonblocking.
- **[assumed A11] Memory sampling and peak meaning.** Sampling starts at 100 ms and uses a finer interval if practical, recursively covering every descendant PID and retaining raw per-process samples for the whole tree with the app, sidecar-resident model and loaded synthetic index. Every reported peak is the highest observed value and therefore a lower bound, because sampling can miss short peaks or short-lived processes.
  **Implications:** The owner accepts that no sampled peak is an absolute maximum and that raw samples plus the actual interval are required to interpret it.
- **[assumed A12] Pinned artifacts, configuration and data.** Only the pinned Bekko model, tokenizer and inference/chunking configuration are accepted, identified by the revision, fixed model/input versions and verified package versions, file sizes and SHA-256 hashes in §2; there is no fallback, updater or automatic download. All indexed and queried content is synthetic, and real clipboard data or history is never accessed.
  **Implications:** The owner accepts manual provisioning and that any model, tokenizer, runtime or configuration change requires a new reviewed generation rather than silent substitution.

## 1. Required behaviour

1. **[decided]** Bekko is a fourth optional picker mode, off by default, injected only in synthetic harnesses (A2).
2. **[decided 2026-12-27, §17]** Picker keyword search is whole-word search by default and Any-word search (`vague`) behind its one checkbox. Typo/suffix-tolerant search (`similar`) is removed. Turning meaning off restores whichever keyword mode the user explicitly selects; there is no silent fallback.
3. **[decided]** Only synthetic items are indexed, only into a disposable CVLT `SecureStore` opened on `:memory:` and saved as a sealed image under `tests\_meaning*`; the owner's history and plaintext production DB are never opened, read, or changed.
4. **[decided]** Content-derived vectors live in the same sealed SQLite image as history. No plaintext vector file, sidecar DB, cache spill, temp vector dump, or log containing query/item text is permitted.
5. **[decided]** Model and tokenizer files are verified by SHA-256 before loading. Missing/mismatched runtime or model files produce a visible fixed error; neither the app nor the gate downloads anything.
6. **[decided]** Indexing is resumable across stop/crash, streams long items without a length cap, and runs in bounded asynchronous slices. Capture enqueue is not itself proof: synthetic tests measure handler, queue and capture-to-durable-save behavior and report failures/backlog.
7. **[decided]** Picker shows an explicit labelled meaning state: starting, building progress, indexing progress, results, empty query, or unavailable/error. Unthresholded results are labelled potentially unrelated; it never shows exact results under a meaning label or meaning results under an exact label.
8. **[decided]** Measurement records the full query-to-results path, with hidden query-to-list-update time explicitly an initial approximation and actual last-input-to-visible-results time measured only in a later owner-attended window test, plus recursively sampled whole-tree private working set at 20,000 items when practical and retained raw samples for independent peak recomputation.
9. **[decided]** Cross-language weakness is stated: prior synthetic slice hit@10 is only 0.55 (hit@5 0.40, hit@20 0.75, median best rank 9), versus English-synonym 1.00 and Turkish-morphology 1.00. No claim beyond the 320-item synthetic experiment is made.
10. **[decided]** This work does not complete D40, does not approve indexing real history, does not approve a real-clipboard test, and does not run the focus-stealing window suite.

Evidence status: hashes were **[verified]** locally with `certutil`; prior latency/memory/quality figures are **[verified]** only as the recorded 320-item spike in `experiments/embedding_spike/BEKKO.md`, not as integration results. Existing picker/cards/store/capture seams were **[verified]** by reading the named modules. The owner approved A1–A12 with the 2026-12-16 A4/A5/A6/A8 changes, authorizing the synthetic harness-only prototype after revision. New implementation choices in §§2–10 remain untested design consequences until the tests run.

## 2. Runtime and process seam

- **Process:** `python.exe` from the configured local 3.11.3 runtime, no console window, no shell. The sidecar script is tracked (`modules/meaning_sidecar.py`); model/tokenizer and third-party binaries stay local and ignored. Paths come only from explicit harness configuration/environment; missing files fail, never fetch.
- **Accepted model:** repo `hotchpotch/bekko-static-embedding-v1`, revision `c18167b8f244c1bc6de21ce9b710bac8a29c4615`; `model_int8_dim256.onnx` 52,000,965 bytes, SHA-256 `b79091ffcc23d499ea0dcc52d6d08e4aecccd1ca8b866d5c02e1f5c082d23158`; tokenizer 5,104,874 bytes, SHA-256 `308823060352e35bf9fff6b42ef343f31cc68fa800e284568cc44e9cc0f70a73`; dims 256; float32 L2-normalized vectors; MIT licence. Fixed IDs are `model_id="bekko-static-embedding-v1@c18167b8f244c1bc6de21ce9b710bac8a29c4615:int8-d256"` and `input_version="bekko-doc-v2:utf8-sha256:text+source-app+source-title:wp126+cls-sep:f32le-l2"` (the earlier `bekko-doc-v1` identity is superseded by §2.2 delegated tokenization); query normalisation is the same trimmed uncased WordPiece path. The pinned configuration identified by that input version is: canonical document/query text in A4, tokenizer truncation and automatic padding disabled, streamed tokenization yielding the same token IDs as full canonical WordPiece, 126 content tokens plus explicit `[CLS]`/`[SEP]`, `[PAD]=1` masked out, ONNX mean pooling, float32 L2 normalisation, maximum chunk score per item, lean one-thread CPU session settings, and the query guard only; no item-length guard exists. Streaming must preserve token/grapheme boundaries and never silently emit different subwords; changing any listed setting requires a new input version and generation.
- **Runtime identity:** Python 3.11.3, onnxruntime 1.31.0, numpy 2.4.6, tokenizers 0.23.3. Any variation is `runtime_version_mismatch`; no dynamic install attempt.
- **Transport:** one duplex overlapped named pipe created by AHK, random per launch, rejecting remote clients and granting only the current user; no plaintext IPC temp files. Pipe name and non-secret paths may appear on the command line. The child connects as client. AHK performs no synchronous pipe read/write in timers or capture paths.
- **Model identity handshake:** sidecar hashes files in streaming chunks, checks exact expected hashes, imports only local pinned packages, loads the session with lean options (`mem_pattern=false`, sequential, intra/inter threads 1, arena `kSameAsRequested`), warms it, then answers `HELLO` with model id/revision/hashes/dims/package versions. It never logs text or vectors. Failure closes the pipe with a fixed code. Model and tokenizer are provenance inputs, not content-derived secrets; they stay readable files.

### 2.1 Binary protocol (`modules/meaning_proto.ahk` and `modules/meaning_sidecar.py`)

Little-endian throughout. Frame = `u32 length` (bytes after this field), `u32 request_id`, `u8 opcode`, `u8 status` (0 ok, 1 error), `u16 reserved=0`, then payload. Max protocol frame 64 MiB (a frame transport bound, not an item cap); zero/short/oversized/malformed frames close the runtime with `protocol_error`. One request outstanding on the AHK side; responses match `request_id`; stale IDs are discarded. Strings are `u32 byte_length + UTF-8 bytes`; item IDs and request/rank keys are signed 64-bit; vectors are raw float32 little-endian without base64.

Payloads:

- `HELLO=1`: empty request → `str model_id`, `str revision`, `str model_sha256`, `str tokenizer_sha256`, `str runtime_versions`, `u32 dims`.
- `EMBED_OPEN=2`: `str model_id`, `str input_version`, `i64 item_id` → empty ACK or fixed error. This opens one streaming item; no full document-sized string is sent.
- `EMBED_CHUNK=9`: `i64 item_id`, `u8 final`, `u32 byte_length`, raw UTF-8 bytes → `u32 emitted_start`, `u32 emitted_count`, then `emitted_count * dims` float32. Frames use bounded source chunks (target ≤ 4 KiB) and may split UTF-8 sequences: the sidecar incrementally decodes, tokenizes and embeds complete 126-token chunks across boundaries, returns only newly completed vectors, and incrementally hashes the exact canonical bytes. A final empty frame is allowed. AHK persists each returned derived vector batch as `indexing` staging inside the encrypted DB; it is never visible to queries. Embedding adds only a bounded chunk/vector working set beyond the existing decrypted in-memory SecureStore item; durable derived rows grow only inside the sealed image.
- `EMBED_FINISH=10`: `i64 item_id`, `str expected_input_hash` → `i64 item_id`, `u8 result` (0 ok, 1 item error), `str error_code`, `str actual_input_hash`, `u32 chunk_count`. The coordinator independently computes the expected streaming SHA-256 over outbound canonical frames; mismatch discards that item's staged derived rows. Success atomically promotes staged vectors to `ready`; empty/whitespace input is `empty_input`, never a zero vector, and no length-only item refusal exists.
- `CACHE_RESET=3`: `str model_id`, `str input_version` → `u32 cleared_items` (also invalidates cached ranking); only derived sidecar cache state is cleared.
- `CACHE_ADD=4`: `str model_id`, `str input_version`, `u32 item_count`; each `i64 item_id`, `u32 chunk_count`, raw vectors → `u32 accepted_items`. One item replaces its cache rows atomically. Full residency is allowed for the initial fit-based measurement; otherwise the configured byte-bounded LRU evicts derived cache entries only and the DB remains authoritative.
- `CACHE_REMOVE=5`: `str model_id`, `str input_version`, `u32 item_count`, item IDs → `u32 removed_items` (invalidates cached ranking); this does not delete original history or durable vectors.
- `RANK=6`: `u64 rank_key`, `str query`, `u32 offset`, `u32 limit`, `u32 candidate_count`, candidate IDs `i64` in pinned/time/id order → `u32 total`, `u32 result_count`, then `(i64 item_id, f32 score)`. This full-cache path may be used when all candidates fit and are resident; same `rank_key` pages the same complete snapshot. Any miss under bounded caching returns `cache_incomplete`, never a shorter total, and the coordinator falls back to streaming rank.
- `CACHE_POLICY=11`: `str model_id`, `str input_version`, `u8 mode` (0 full initial measurement, 1 bounded LRU), `u64 max_vector_bytes` → accepted policy. Switching policy clears only derived cache/ranking state; full mode is never the permanent default for growing history.
- `RANK_BEGIN=12`: `u64 rank_key`, `str query`, `u32 offset`, `u32 limit`, `u32 candidate_count` → empty ACK. The query is embedded once and only a bounded best-`(offset+limit)` heap is retained; no all-candidate vector/ranking array is required. A query over 512 UTF-8 bytes or 126 content tokens returns `query_too_long` from `RANK`/`RANK_BEGIN` before embedding; truncation and automatic padding are disabled, and the picker shows a clear message.
- `RANK_VECTORS=13`: `u64 rank_key`, `u32 entry_count`; entries `i64 item_id`, `u32 chunk_index`, raw one-vector float32 → empty ACK. Entries stream from authoritative `meaning_vectors` in candidate pinned/time/id and chunk order; sidecar keeps only current-item maximum score and bounded heap, never plaintext disk spill.
- `RANK_FINISH=14`: `u64 rank_key` → `u32 total`, `u32 result_count`, then `(i64 item_id, f32 score)`. Candidate count mismatch/missing chunks is `stream_incomplete`; streaming pages rerun deterministically rather than claiming a cached full ranking. Cache and streaming paths must produce identical rankings on the same vectors.
- `STATUS=7`: empty → cache item/chunk counts, cache mode/bytes, last error code; no content.
- `SHUTDOWN=8`: empty → empty, then sidecar exits cleanly. ACK is optional; AHK waits asynchronously with a short deadline, then terminates only its own child tree.

Error payload for status=1 is `str code`, `str message`; both fixed/sanitized ASCII identifiers, never item/query text or stack trace content. Unknown opcode/version is `protocol_error`/`protocol_version`.

### 2.2 Tokenization authority, bounded streaming, and input-version meaning

1. **Tokenization is performed only by the pinned tokenizer library.** The sidecar loads the pinned `tokenizer.json` (SHA-256 `308823060352e35bf9fff6b42ef343f31cc68fa800e284568cc44e9cc0f70a73`, verified per §2 before load) and every token id it emits — document or query, streamed or whole — comes from that library. The sidecar MUST NOT re-implement normalization (`BertNormalizer`: clean_text, handle_chinese_chars, strip_accents, lowercase), pre-tokenization (`BertPreTokenizer`) or WordPiece matching. Only the library defines whether the input stream and the canonical input produce the same ids; a hand-written mirror of these rules has already been measured to diverge on real text (punctuation and ASCII symbol word-breaking such as `a|b`, `a+b`, `a=b`; NFKD versus NFD-plus-strip-marks; tab/newline/CR not treated as boundaries; one `[UNK]` per character instead of one per failed word; euro-sign-style symbols changing whether a following digit continues a subword). Because the library is the only tokenizer, "streamed tokenization yields the same token IDs as full canonical WordPiece" in §2 is a construction property of this design, not a re-derivation to be re-tested per rule.
2. **Bounded-memory streaming contract.** The sidecar may cut the input stream only at word boundaries: Unicode general category `Z*`, tab, newline and CR (the tokenizer produces no token for those). All other control characters and all format characters are deleted by the library and are never cut points. The sidecar holds at most one whitespace-aligned batch of 8,192 characters plus one in-progress word at a time, and passes both to the library for tokenization. A word whose length after the library's own normalization exceeds the pinned `max_input_chars_per_word` (100) becomes exactly one `[UNK]`. No item is refused or truncated for its length: the 126-token chunk size in A4/§2.1 remains a chunking parameter and is never an item cap.
3. **`input_version` is the tokenization/vectorization definition identity, not a schema version**, and it appears in two coupled representations that MUST always name the same definition: the pinned identity string in §2, and the integer column carried by `meaning_models`, `meaning_items` and `meaning_vectors`. Because tokenization authority moved to the pinned library, the §2 identity string is superseded: its `bekko-doc-v1` component becomes `bekko-doc-v2`; the remaining components (`utf8-sha256`, `text+source-app+source-title`, `wp126+cls-sep`, `f32le-l2`) are unchanged, since the 126-token chunk size, the `[CLS]`/`[SEP]` layout and the float32 L2 little-endian encoding are unaffected by that change. The single canonical value to implement is therefore the superseded string `bekko-doc-v1:utf8-sha256:text+source-app+source-title:wp126+cls-sep:f32le-l2` replaced by `bekko-doc-v2:utf8-sha256:text+source-app+source-title:wp126+cls-sep:f32le-l2`, with the integer column `2` for every row written from now on. Rows carrying integer `1` belong to the superseded hand-rolled tokenization definition and MUST never be read into ranking. No vectors have been persisted to date (the sidecar still has no AHK coordinator and meaning search ships disabled), so this bump costs nothing now — which is exactly why it must land in the coordinator milestone together with the first write path, not be deferred.

## 3. Storage, schema, and lifecycle (`modules/meaning_store.ahk`)

All tables are created on demand in the open encrypted `SecureStore` SQLite image; nothing is written when no provider is configured. Vectors are exact float32 LE BLOBs (`dims*4` bytes) in `meaning_vectors`, which is inside the serialized/sealed `:database` record. No blobs are stored separately; existing sidecar picture blobs are untouched.

Logical schema:

- `meaning_models(model_id PK, revision, dims, quant_format, model_sha256, tokenizer_sha256, input_version, status, snapshot_max_item_id, snapshot_started_at, activation_deadline_at, activated_at, activation_error)`; status `building|active|retired|failed`; partial unique index allows at most one `active`. The fixed snapshot is eligible item IDs present at registration; later arrivals wait for incremental reconciliation after activation, and a persisted deadline is not extended by arrivals or restart.
- `meaning_items(item_id, model_id, input_version, input_hash, chunk_count, staged_chunks, status, attempts, error_code, embedded_at, is_snapshot, PK(item_id,model_id,input_version))`; status `pending|indexing|ready|error`. `input_hash` is streaming SHA-256 UTF-8 hex of the exact canonical full document. Only `ready` rows join query candidates; `indexing` rows may have staged chunks but never rank.
- `meaning_vectors(item_id, model_id, input_version, chunk_index, dims, quant_format, vector BLOB, PK(item_id,model_id,input_version,chunk_index))`. Staged chunks are durable derived rows only inside this sealed image, allowing bounded-memory processing without a plaintext spill file.
- Triggers on `items`: after an explicit item delete, remove only dependent derived meaning rows/vectors; when `text_content`, `source_app`, `source_title`, or `kind` actually changes, delete that item's derived vectors and mark dependent meaning items `pending` with cleared chunk/stage counts. Pin/count/time-only updates do not invalidate. These triggers never run for generation retirement, and retirement never deletes or updates original `items`.
- Activation transaction: activate early when the fixed snapshot has `pending/indexing=0` and at least one ready item; otherwise at `activation_deadline_at`, activate if at least one snapshot item is ready even when others remain pending/error. With no ready snapshot item, mark the new generation `failed` with `activation_deadline_no_ready`, retain the old generation (or no generation for a first build), and require explicit retry; arrivals never extend the deadline. The transaction changes exactly one active pointer and queries filter to that one model/input generation, so no ranking mixes models. After successful activation, unfinished snapshot items and later arrivals continue as bounded incremental work and remain excluded until ready.
- Item staging/commit: each bounded `EMBED_CHUNK` response persists its derived vector batch with status `indexing`; `EMBED_FINISH` verifies independently streamed hash and chunk count, records `input_hash`, and one transaction sets `ready`. A crash leaves partial staged rows invisible and resumes pending work by discarding/retrying that item's incomplete derived chunks; ready rows remain ready. Error rows remain visible errors until `RetryErrors()` or input change. Every stage/commit uses `SecureStore.MarkDirty` and the normal sealed save; loss since the last successful save is re-indexed, never assumed complete.
- Retirement: after the atomic active-generation switch, normal SQLite `DELETE` removes only retired derived `meaning_items`/`meaning_vectors` rows with `secure_delete=ON`, then checkpoints and seals normally. This is logical derived-row removal and best-effort current-image hygiene, not a claim of physical secure erasure from old ciphertext, free pages, swap, SSD wear-levelled blocks or backups; original history is untouched.
- Errors: each item gets at most 3 automatic attempts, then `error` with fixed code. `RetryErrors()` resets them; new `NotifyItemsChanged` clears old error when input changes. Any inability to stream a long item within bounded process memory without losing searchability stops the affected work and escalates the trade-off to the owner instead of creating a length cap.

`MeaningStore` owns DB only, with no runtime dependency. It exposes: `EnsureSchema()`, `RegisterModel(identity, deadlineAt)` (transactionally fixes the eligible snapshot), `Reconcile(limit)`, `TakePending(limit)` returning IDs only, `OpenCanonical(id)`/`ReadCanonical(handle, maxBytes)`/`CloseCanonical(handle)` for exact bounded UTF-8 frames, `CommitStaged(...)`, `CommitItem(...)`, `MarkItemError(...)`, `ActivateIfDue(now)`, `Candidates(kind, sinceUs)` (active ready IDs in pinned/time/id order), `ReadVectorBatch(cursor, byteBudget)` for sealed-store-backed streaming rank, `HydratePage(ids)`, `Progress()`, and `RetryErrors()`. Eligible kinds are `text,link,code,table,web,list`; images are never eligible. No method returns or logs a whole-item copy solely for embedding.

## 4. Coordinator, indexing, resume, capture safety (`modules/meaning.ahk`, `modules/meaning_runtime.ahk`)

- **Configure guard:** calls fail unless `SecureStore` is open, `SQLiteTest.db` is the live memory DB, and normalized `SecureStore.path` is under the repository's `tests\_meaning*` tree. It registers the HELLO model as `building`, creates/migrates schema, and starts nothing else. A refused configuration leaves DB/files untouched.
- **Lazy start:** selecting meaning sets explicit state `starting`; a timer-advanced state machine verifies/starts the sidecar, checks model identity, then selects `CACHE_POLICY`. Initial fit-based measurement may hydrate all active ready vectors; otherwise bounded `CACHE_ADD` batches stop at the configured byte budget and ranking uses streaming misses. Full residency is not the growing-history default, and no UI thread waits.
- **Index schedule:** one pending item is opened and its canonical input is read in bounded frames; each timer slice sends at most one bounded `EMBED_CHUNK` when no search request is outstanding, independently hashes those bytes, persists returned staging vectors, and finalizes with `EMBED_FINISH`. After each staging/commit transaction call `SecureStore.MarkDirty`; no capture callback does indexing, and no whole-item embedding buffer or length cap is introduced.
- **Search priority:** a requested search preempts the next index frame. An in-flight bounded frame/embed response is not killed: the search queues behind its completion. Responses carry tokens; only the newest picker token may update rows. `CACHE_RESET` happens before querying a new generation. Full-cache `RANK` is used only with complete residency; any bounded-cache miss falls back to `RANK_BEGIN`/`RANK_VECTORS`/`RANK_FINISH` over authoritative sealed-store vectors, with cache/streaming parity required. A failed cache add never marks durable DB vectors incomplete.
- **Delete/update:** picker deletion notifies cache remove after DB commit; triggers already removed durable derived rows. A short page from vanished rows triggers one fresh token/query. Any item input change makes it temporarily non-candidate until re-embedded, with visible pending progress; pin/time changes preserve vectors but invalidate candidate order.
- **Failure:** sidecar exit, protocol error, hash/version failure, or timeout sets `unavailable` with a fixed reason code, clears displayed result rows only, cancels matching callbacks, and leaves original history and durable derived ready rows intact. Retry is explicit (reselect/Retry), while exact/any-word/typo remain available. Closing the harness stops timers, sends SHUTDOWN asynchronously with deadline, then terminates only the spawned PID tree; it never kills processes by image name.
- **Capture boundary:** `Capture._OnChange`/`Enqueue` are not edited and never call meaning code. All DB/model/pipe work is timer-driven and yields after each bounded slice. A synthetic interleaving test records enqueue and handler time, queue depth/age/drain and the timestamp of each item's successful sealed-store flush while indexing is active; it reports capture-to-durable-save latency, every error and any backlog rather than treating enqueue as completion. It also asserts no dropped sequence and no clipboard API use. This is synthetic queue/durability evidence, not real Windows clipboard delivery proof.

## 5. Picker integration (`modules/picker.ahk`)

- `Picker.AttachMeaningProvider(provider)` is called only by the synthetic harness before `_Build` and accepts a duck-typed provider (`Configured()`, `BeginSearch(request, callback)`, `Status()`, optional `Cancel(token)`). The product picker never calls it, so no fourth control exists and every existing path and status is byte-for-byte unchanged.
- In the harness only, `_Build` adds checkbox `Meaning search (beta)` (the hidden test and synthetic measurement never call `Show`). Checking meaning unchecks and disables the other two mode states; checking either keyword mode turns meaning off and cancels its pending token. All three default off. No setting persisted.
- Meaning refresh never calls `Cards.SearchCount*`/`Page*` for results. On debounce (`_ApplySearch`, 180 ms) it clears the list and calls `BeginSearch` with `{token, query, kind, sinceUs, offset, limit, page}`. Callback is asynchronous and accepted only when its token is current and meaning is still checked. Callback supplies `{ok, reason, total, rows, status}`; picker appends formatted rows through one shared row-formatting helper so columns match existing modes.
- States/wording: no query → `Meaning search — type a query`; first building generation → `Meaning index building (ready/total); not searchable yet`; migration with an old active generation → `Meaning index building (ready/total); previous generation results`; activation with no ready item → `Meaning index activation failed: activation_deadline_no_ready`; incremental indexing → `Meaning results — beta; potentially unrelated; cross-language weak — N results; M items pending`; starting/query → `Searching meaning…`; over-long query → `Meaning query too long; shorten it or use a keyword mode`; unavailable → `Meaning search unavailable: <code>; untick to use exact search`; ok → layer label including `potentially unrelated; cross-language weak` plus `shown/total`. Exact/any/typo status text is unchanged.
- With kind=`image`, meaning mode shows an explicit no-meaning-candidates state rather than hiding the restriction; the user can select any unchanged keyword mode and still find images by app/title metadata. All other kind/time filters apply before ranking.
- No automatically chosen fallback list. Deleting/pinning while meaning is active clears results and reissues/refreshes explicitly; stale callbacks cannot paint after mode change, close, or newer query. Tab/time filters apply to candidate SQL; images in an image tab produce zero meaning results with the labelled state.

## 6. Privacy and integrity invariants

- Raw synthetic history, vectors, input hashes, cache, ranking, and queries exist only in process memory and inside authenticated AES-256-GCM CVLT records. No vector table is ever written to a standalone SQLite file; `:memory:`, `journal_mode=MEMORY`, `temp_store=MEMORY` remain unchanged. Sealed temp replacement files are ciphertext only.
- No log/stdout/stderr/report includes clipboard item text, query text, vector values, or input hashes. Logs may include fixed codes, counts, timings, PIDs, and synthetic run ids. Raw memory samples contain only numeric process/timestamp/byte fields.
- Wrong PIN, tampered store, tampered sidecar blob, and missing vector rows keep existing refusal semantics. Explicit item deletion removes that original item and its derived rows; generation retirement removes derived rows only and must leave original item bytes/metadata untouched. Both use normal SQLite deletion with `secure_delete=ON`, with no physical-erasure claim; tests verify history survives retirement and scan every disposable-directory file after save/delete/retire/close for positive-control text and known synthetic vector byte patterns (exact artifact list and marker absence exclude random ciphertext collisions).
- Integrity failure (model hash, runtime version, frame malformed, hash mismatch, vector dims/quant mismatch) refuses the operation before storing/using the vector. Model files/runtime are installed only by an explicit out-of-band owner action; the code contains no network client/download path.

## 7. Logic simulation (realistic sequence)

1. Harness opens a new disposable CVLT store under `tests\_meaning_<run>` with a synthetic PIN; `Cards.EnsureSchema`, `Meaning.Configure`. Guard sees encrypted memory DB under tests, registers Bekko `building`; no sidecar yet.
2. Indexer reconciles 20,000 synthetic rows, including an item over 4 MiB, and streams exact canonical frames with staged vector commits; no item-length refusal or silent truncation occurs. Capture jobs interleave while handler/queue/durable-save evidence is recorded. At 1,000 ready with another item partially staged, normal close/reopen leaves 1,000 ready, discards the invisible partial stage, and resumes 19,000 pending rather than starting over.
3. Initial snapshot pending/indexing reaches zero; activation flips the single active generation. Full-cache measurement is optional if it fits; bounded-cache queries stream misses from authoritative sealed vectors and must match full-cache rank order. A later arrival is pending and omitted until ready, with progress shown.
4. Harness selects meaning (exact/typo unchecked). Blank query shows the prompt; typing starts 180 ms debounce and invalidates old tokens. Results hydrate into the hidden ListView with `potentially unrelated; cross-language weak`; a hard-negative query also returns unthresholded candidates under that warning and is reported, not presented as relevant. Typo remains the untouched `PageSimilar` path and image app/title search remains available.
5. A test-only input-version change starts a fixed-snapshot generation while synthetic arrivals continue. The old generation alone serves until early completion or the persisted deadline; at the deadline a nonempty ready subset activates atomically and unfinished items continue incrementally, so arrivals cannot postpone switching. Retiring old derived rows leaves every original `items` row unchanged. A forced zero-ready run instead marks `activation_deadline_no_ready`, retains the old generation (or no first generation), and stops for explicit retry rather than waiting forever or mixing models.
6. While a warm query is pending the sidecar dies. Callback/state becomes unavailable, displayed rows clear, stored history/derived ready rows remain, and exact stays off until selected; no keyword rows appear under the meaning label. Retry starts a fresh process, re-verifies hashes and selects the configured cache policy.
7. Explicitly deleting a result deletes that original item and its derived rows, removes its cache entry, invalidates the token and queries again. This is distinct from generation retirement, which never deletes original history.

Contradiction found and resolved by assumptions A7/A8: a hidden window cannot prove visible painted results, while the existing focus-stealing suite remains forbidden. Every correctness test and this prototype measurement stays hidden and reports query-to-list-update only; actual cold/warm query-to-visible-results timing waits for a separate owner-attended window test, which is pending rather than silently replaced by a `NoActivate` approximation.

## 8. Measurement plan (gate-grade)

**Gate command:** `powershell -NoProfile -ExecutionPolicy Bypass -File tests\run_meaning_gate.ps1` from repo root. It first checks explicit local runtime/model paths and hashes without downloading, then runs the existing headless `tests\run_tests.ps1` (regression), then all new headless tests, then the synthetic scale measurement. It never invokes the existing window suite, clipboard, hotkey, or paste. Nonzero exit covers correctness, artifact integrity, raw-sample validity and measurement completion failures; stretch/budget comparisons and the pending visible test are named separately. `MEANING_GATE_PASS` means the synthetic prototype gate only, never that visible timing, real-history approval, D40 or real capture has passed.

**Corpus/run:** deterministic synthetic generator creates 20,000 encrypted-store items from existing EN/TR topic templates plus varied lengths, labels, source metadata, code/URL-like rows, long >126-token rows and at least one item over 4 MiB that must stream without refusal; no owner data. Include fixed rare synthetic markers, fixed query set (existing 80 queries + hard negatives), expected item IDs established from generation, and a test-only input-version change scenario verifying original `items` history survives derived-vector retirement. Report templated/synthetic limitations, unthresholded potentially-unrelated labels, hard-negative results and that D40 is untouched. Raw synthetic artifacts/store are deleted after close except samples/report; a disposable encrypted copy may remain only under ignored `tests\_meaning_runs` for audit, never production.

**Timing:** the driver uses real hidden `Picker._Build` (never `Open` or `Show`), attaches the real provider and sets a query through the real Change path so the 180 ms debounce is included. `t0` is immediately before the query change; the full path records debounce, queue wait, IPC, query embedding, cache lookup or bounded streaming fallback, ranking, row hydration and ListView update, ending when rows exist and `UpdateWindow` returns on the hidden control; separate provider-request-to-callback and stage times are recorded. This is `query_to_list_update_ms`, explicitly an approximation not visible paint timing; the report compares its cold/warm distribution with the owner's roughly one-second goal and marks visible timing `PENDING_OWNER_WINDOW_TEST`. Cold: three fresh driver/sidecar processes with empty cache, store reopen and model hash/load included. Warm: sidecar and model resident; initial measurement may load all vectors only if they fit, but bounded-cache/streaming misses are timed through the same query path and full residency is not permanent; fixed query order for 80 queries plus hard negatives × 3, no same-query rank cache reuse. Record every sample, not only aggregates.

**Memory:** external PowerShell sampler starts before AHK, identifies the exact root PID, recursively discovers all descendants by parent PID at each tick, reads `WorkingSetPrivate` by PID from PerfProc counters, records raw per-process rows plus sample id/phase/actual interval/time, sums unique PIDs, and computes peak. Sampling starts at 100 ms and uses a finer interval if practical, with the chosen interval and any missed ticks recorded; the tree includes the app, sidecar with loaded model, and loaded synthetic index, with the cache policy/byte budget recorded. Phases include baseline, starting/load, cache hydrated idle, indexing peak including a streamed >4 MiB item, cold query, warm-cache query, bounded-cache streaming query, and encoded idle. Raw samples are retained under `tests\_meaning_runs/<run>/memory_samples.csv` (already ignored by existing `/tests/_*`); `docs/BEKKO_INTEGRATION.md` gets the summary, run id, raw path, configuration/hashes, sample counts, actual interval, cache policy, recomputed peak as exact bytes plus MB and MiB, and explicit highest-observed lower-bound caveat. Existing sampler limitation (only direct children, root selected by command line) is not reused.

**Verdicts:** correctness tests must print `ALL_ASSERTIONS_PASS` and assert streaming of an item over 4 MiB to searchable chunks, clear `query_too_long` refusal, identical full-cache and bounded-stream rankings on the same vectors, generation activation bounded despite arrivals, retirement preserving original history, potentially-unrelated labels, hard-negative reporting and unchanged keyword/filter/image app/title metadata search; measurement prints `MEASUREMENT_COMPLETE`, `SCALE_ITEMS=20000` (or `SCALE_NOT_PRACTICAL` with exact failure/largest N), recomputable `PEAK_TREE_PRIVATE_WS_BYTES` with MB/MiB, cold/warm-cache/streaming percentiles and max, `WARM_P95_STRETCH_MET` or `WARM_P95_STRETCH_MISSED`, `ONE_SECOND_GOAL_COMPARISON`, `MEMORY_BUDGET_COMPARISON` against 150–200 MB with units explicit, and `VISIBLE_TIMING_PENDING_OWNER_WINDOW_TEST`. Neither stretch nor budget comparison changes a correctness verdict, and the 20-minute budget never skips correctness checks. Missing model/runtime yields `ENV_MISSING` and nonzero exit, never download.

## 9. Decomposition (one owner per file)

1. **`modules/meaning_proto.ahk`** — AHK encode/decode primitives and version/opcode constants for §2.1. Acceptance: known-byte fixtures match Python exactly, bounds/length/UTF-8 errors fixed-code, malformed frames rejected. Out of scope: I/O/process. Depends none.
2. **`modules/meaning_sidecar.py`** — Python server for §2.1 streaming tokenizer/chunk/embed, bounded cache and streaming rank. Acceptance: pinned hashes/versions, 256 dims, boundary-preserving streaming equal to canonical WordPiece, chunk count via `EMBED_CHUNK`/`EMBED_FINISH` without full-item residency or length-cap rejection, deterministic cache/streaming rank parity and `query_too_long` refusal. Out of scope: encryption/storage/UI. Depends (1).
3. **`tests/t_meaning_sidecar.py`** — subprocess tests for bad hash, env fail-fast, Unicode/Turkish, split UTF-8 frames, over-4-MiB streamed input, cache/rank policy paging, hard-negative queries, long-query clear error, bad frames, no download. Depends 2.
4. **`modules/meaning_runtime.ahk`** — overlapped named-pipe lifecycle, config/launch, async frames, streaming frame scheduler, timers/poll, timeout/clean child-tree stop, callbacks/error state. Acceptance: bounded timer work, one outstanding request, no capture I/O, own tree only. Out of scope: model/index policy/UI. Depends 1,2.
5. **`tests/t_meaning_runtime.ahk`** — real handshake/streamed embed/cache/streaming rank, timer progress, malformed/exit/timeout recovery, no orphan, no content log; streaming memory bounded beyond store item. Depends 3,4.
6. **`modules/meaning_store.ahk`** — §3 schema/triggers/transactions/snapshot activation/bounded canonical-frame handles/staged vectors/bounded vector read/candidates/hydrate API. Acceptance: atomic item ready/failed activation, fixed snapshot with persisted deadline, triggers update only relevant rows, explicit deletion removes original and derived while retirement removes only derived rows, no secure-erasure claim, works only on live in-memory DB. Out of scope: runtime/IPC/UI. Depends existing store/cards; none new.
7. **`tests/t_meaning_store.ahk`** — disposable encrypted-store tests: reopen persistence, atomic staged failure, single active generation, early/deadline/zero-ready activation despite arrivals, update invalidation, retirement preserves original history, delete/pin order, wrong PIN/tamper, artifact scan, path guard. Depends 6.
8. **`modules/meaning.ahk`** — Configure guard, lazy cache-policy start, bounded-frame index scheduler with independent hash/`MarkDirty`, priority/token lifecycle, bounded cache fallback, activation/deadline handling, delete/Notify/Retry/Status/Shutdown. Acceptance: §4 transitions, no wrong-layer results, no blocking waits, fixed errors, no whole-item embedding copy or content cap. Out of scope: protocol/storage/UI. Depends 4,6.
9. **`tests/t_meaning_indexer.ahk`** — sidecar/encrypted-store integration on synthetic multilingual corpus including >4 MiB item and split frames: configure refusal, stop/reopen/resume, deadline activation, bounded cache/stream parity, semantic query, update/delete cache consistency, failure/retry, and active-indexing synthetic handler time/queue/durable-save latency plus failures/backlog; no clipboard calls. Depends 8.
10. **`modules/picker.ahk`** — harness-only injected control, tokenized callbacks, mode mutual exclusion, potentially-unrelated beta status, filter/image-mode message, row formatting/paging/delete/pin; exact/vague/similar untouched and product no-provider behavior identical. Acceptance: §5; stale callbacks ignored. Depends 8 contract.
11. **`tests/t_picker_meaning.ahk`** — hidden `_Build` with controllable provider/disposable rows: harness-only label default off, mutual exclusion, races, paging/failure/retry, unthresholded warning, long-query message, image kind notice, delete/pin refresh, keyword app/title regression; no Show. Depends 10.
12. **`tests/t_meaning_measure.ahk`** — deterministic 20k generator with >4 MiB item, encrypted store/index/resume and generation-retirement scenario, hidden correctness and cold/warm-cache/bounded-stream hidden `_Build` timing driver with provider and stage timings; labels `query_to_list_update_ms` approximate and leaves visible paint pending; never calls Show. Depends 8,9,10.
13. **`tests/meaning_measure.ps1`** — recursive PID-tree sampler from 100 ms (finer if practical), whole tree including app/model/synthetic index/cache policy, raw timings/interval tallies, exact bytes plus MB/MiB, correctness-independent stretch/budget reports and highest-observed caveat; timeout kills own tree. Depends 12.
14. **`tests/run_meaning_gate.ps1`** — preflight no downloads, base suite, all new correctness tests (including streaming/cache parity/retirement/label/hard-negative/unchanged keyword/image metadata), measurement and raw validation, final synthetic verdict/nonzero exit. Depends 3,5,7,9,11,13.
15. **`docs/BEKKO_INTEGRATION.md`** — post-run factual limits/config/hashes, timing/memory summary with raw links, streaming/cache findings, potentially-unrelated/hard-negative and cross-language warnings, visible timing pending and D40/non-goal. Depends 14.

No task edits `clipboard.ahk`, `capture.ahk`, `cards.ahk`, `store.ahk`, `store_wiring.ahk`, `settings.ahk`, `database.ahk`, `tests/run_tests.ps1`, or model/runtime binaries.

## 10. Risks and non-goals (Bekko stage — see §11 for the UI slice)

- **Highest risk:** AHK overlapped named-pipe transport plus Python model lifecycle. If M1 cannot prove nonblocking protocol reliability, do not build storage/UI on it; stop and report a runtime redesign. Native DLL binding is not an acceptable silent substitute.
- **Streaming risk:** streamed WordPiece must match canonical chunk boundaries and hashes while adding only bounded memory beyond the still-decrypted in-memory SecureStore item; a >4 MiB item is a required test. If any searchable-content limit seems unavoidable, stop and return the trade-off to the owner rather than adopting a cap. Bounded-cache LRU and streaming rank add parity, paging and ordering risk over the simpler full-resident path, and initial full residency is never the growing-history default.
- **Generation/retirement risk:** a fixed snapshot with persisted deadline prevents arrivals blocking activation forever, but partial activation can leave unfinished/error items temporarily unsearchable; zero-ready reaches explicit `activation_deadline_no_ready`. Retirement removes derived rows only; original history survives, and normal SQLite/`secure_delete=ON` deletion is not physical secure erasure of old ciphertext/free pages/backups.
- **Memory at 20k:** the prior ~115–121 MiB included-app spike covered only 320 items and does not cover finished integration; 20k float32 vectors alone add ~20.5 MiB plus Python/cache/SQLite overhead. Measure the whole tree with exact bytes/MB/MiB against the unchanged 150–200 MB budget before any production proposal, including the bounded-cache path and streamed item.
- **Cold and visible time:** fresh Python/model load was already ~1.4 s before store hydration; process-cold complete time may be several seconds and hidden query-to-list timing is not proof of visible paint; visible timing remains unmeasured until the owner-attended window test.
- **Quality:** cross-language synthetic hit@10 0.55 is weak; hard negatives score up to ~0.389 cosine, so no threshold is invented and every result is labelled potentially unrelated. Hard-negative queries are part of the experiment, and keyword modes plus image app/title metadata search remain available. D40 owner-item gate remains required before any real-history claim; templated 20k data is not D40 evidence.
- **Non-goals:** indexing real history; product picker activation/settings/autostart; model acquisition UI; cloud APIs; image embedding; ANN/sqlite-vec; claiming a hidden query-to-list-update time proves visible painted results; real clipboard capture/paste test; focus-stealing window suite; changing exact/any-word/typo search, kind/time filters or image app/title metadata search; silent truncation or silently adopted searchable-content limits; deleting original history on derived-vector retirement; claiming physical secure erasure; completing D40.

---

# §11. Picker visual redesign + image thumbnails/preview slice (2026-12-19)

Owner request (session 2026-12-19): cohesive dark-gray/light-gray theme across the whole picker; remove the Details column; larger font and taller rows; responsive layout with no horizontal scrolling; small image thumbnails in the list and a larger aspect-preserving image preview in the preview pane; clear fallback on decode failure; text preview stays wrapped and updates on selection change. Existing behavior preserved exactly: tab counts, filters, search modes, borderless window, click-outside/Escape dismissal, idle/vault lock flow, paste, delete. UI-only: no change to capture, storage, or paste paths. Image bytes are never altered and never written to disk by the preview path.

**Reversal note (2026-12-23, §16):** the in-row thumbnail requirements of this section — A5, A7(a), A8, the "Thumbnails" paragraph in §11.1, `_RefreshInner` step 2 in §11.2, the §11.2 simulation, and §12.3.4's 52×52 thumbnail cell — are **reversed by the owner**: in-row thumbnails never rendered for him ("mini preview box doesn't even work on images tab… Remove those mini preview boxes"), so list rows carry no image and no placeholder icon, and the right-hand preview pane is the only picture display. The accent preview frame is also gone (the Picture fills the pane directly). §16 holds the current rules; the superseded text below is kept as the decision record.

## 11.0 Assumptions (reject in one pass if wrong)

- **[assumed] A1 — Details column is removed entirely**, including the pin star `*`, `x3` copy count, source app and size text it carried. Rows become Kind | Item | Age. Pinning still reorders rows (existing sort) and still toggles with Ctrl+P; only its on-row indicator disappears. `Fmt.Detail()` stays in `modules/format.ahk` (still tested by `t_format.ahk`), the picker just stops calling it.
- **[assumed] A2 — Tab strip and status bar are replaced with dark-capable native controls, not repainted.** `Tab3` and `StatusBar` are native-themed light controls with no documented dark option. Chosen approach: the tab strip becomes a row of `Text` controls (one per tab, dark background, light-gray text; selected tab gets the subtle accent background); the status bar becomes a bottom `Text` control. No owner-draw, no custom WM_PAINT — the prior "documented native control options only, no custom draw" rule is honored in spirit by control substitution, which the owner's new request justifies. `Picker.SelectTab(idx)` keeps its signature and state semantics (TCM message code is deleted; selection is picker state + label restyle). `Picker.StatusText()` wording is unchanged.
- **[assumed] A3 — ListView selected-row highlight remains the system theme one** (AHK v2 ListView has no documented per-row/selection color). The "subtle selection color" requirement is met by the selected-tab accent, the search box/control theme, and an accent border around the image preview. If the owner wants a custom list selection color, that requires custom draw and is out of this slice.
- **[assumed] A4 — Typography:** window font goes `s10` → `s11` Segoe UI; list rows become ~40 px tall, achieved by attaching a small ImageList (the list control sizes rows from the image list's cell height — per §16 that list is empty and its cell height is `Max(22, 52 + row_gap)`). Default window size grows `w980 h560` → `w1060 h620`; `+MinSize` rises `720x420` → `760x440` so the larger font never clips.
- **[assumed] A5 — Thumbnail size 40×40 letterboxed** (aspect preserved, centered, letterbox bars in the window background color). Owner may want bigger later; 40 is chosen so row height stays comfortable and 100 thumbnails cost < 1 MB. **(Dead per §16: no in-row thumbnails at all.)**
- **[assumed] A6 — Image byte source is the existing loader seam.** New `Picker.AttachImageLoader(fn)` where `fn(ref)` → `{ok, png(Buffer), len}` — the same contract `Recall.ArmImages` already uses. The product passes `Store_LoadPicture` (`modules/store_wiring.ahk`), which resolves both plaintext file paths and `vault:<id>` sealed records, so thumbnails/previews work in vault mode with decrypted bytes in memory only. With no loader attached (tests, minimal callers) image rows show the existing text preview only — never a crash. **(§16 amendment: no placeholder icon; rows are text-only. The loader→preview-pane seam part of this assumption stands.)**
- **[assumed] A7 — Bounded in-memory caches, stated bound and eviction:** (a) thumbnail ImageList: fixed 64 slots + 1 shared generic placeholder slot, round-robin overwrite; evicted entry's HBITMAP is `DeleteObject`-ed and its cache association cleared — **(a) is dead per §16: the picker keeps no in-row thumbnail cache or slots; the `ThumbCache` class survives only as the generic tested utility in `modules/thumbs.ahk` with no picker caller.)**. (b) preview cache: at most 8 fitted HBITMAPs, keyed by card id and pane size, cleared wholesale on window resize and on `Picker.Close` — **(b) stands for the preview pane.)** Nothing is ever written to disk by this path (no temp .png/.bmp/.tmp anywhere).
- **[assumed] A8 — Image notes** (kind=image, `image_path=""`) keep the existing `[IMAGE NOTE]` text preview; no decode is attempted. **(§16: no placeholder icon.)**
- **[assumed] A9 — Image preview pane replaces the text Edit only while an image renders.** On success the text Edit is hidden and a `Picture` control shows the fitted bitmap (aspect-preserving fit computed for the current pane rect, centered). On decode/load failure the Picture hides and the Edit shows `"[Image preview unavailable: <reason>]"` (distinct from `"(item vanished)"`, which stays). Text rows always use the wrapped Edit (`+Wrap`, unchanged). Dimensions/size info from the old `Fmt.Preview` image header line is dropped from the success state (owner said information should not take up space).
- **[assumed] A10 — Runner untouched:** `tests/run_tests.ps1` is uncommitted and stays exactly as-is; new tests are run directly via `AutoHotkey64.exe /ErrorStdOut tests\t_*.ahk` and pass counts are pasted into the report. The window suite `t_store_picker.ahk` is NOT run without the owner's explicit go (focus-stealing), as instructed.
- **[assumed] A11 — Existing conflicts acknowledged:** `docs/SPEC_v1.txt` line 91 "Rows have no thumbnails" and the parked "image thumbnails" clause were already superseded by owner decision D48-era (ROADMAP §18.2a); this slice implements them for the picker list/preview. ROADMAP §18/§18.5's "fitted preview in the pane, full size opens outside" stands: the new preview is a scaled fit, never full-resolution decode of the original beyond what fitting requires, and opening the OS viewer stays as the full-size route.

## 11.1 Required behavior (all testable; Done when items live in ROADMAP §22)

**[decided] Theme.** Window, search Edit, time ComboBox, the Any-word checkbox (§17), tab Text strip, ListView, preview area and status Text share one palette: dark-gray backgrounds (`#2E2E2E` window, `#323232` control field), light-gray text (`#D8D8D8`), subtle accent for the selected tab (`#465A7E`-family; exact values are constants in one `Picker.theme` Map so they can be tuned in one place). No control remains native-light except the ListView selection highlight (A3) and the ComboBox drop-down (system-drawn; background of the closed control is dark).

**[decided] Details column gone.** List columns: Kind, Item, Age. Item column takes all remaining width. On no resize does any column push a horizontal scrollbar into existence.

**[decided] Readability.** Font `s11`, row height set by the attached ImageList's cell height (per §16: the empty row-height list, `Max(22, 52 + row_gap)`), preview Edit same font.

**[decided] Responsive layout.** `_OnSize` repositions every control from the client rect: top row (search flexes, combo fixed 140, one checkbox fixed, right-anchored, §17), tab strip full width, list 65% / preview 35% split (existing ratio), status line at bottom, ListView columns re-fit. At `MinSize` 760×440 nothing overlaps and no horizontal scrollbar appears (currently the right checkbox at fixed x=730 falls off a 720-wide window — an existing defect this slice fixes).

**[decided 2026-12-19 — REVERSED by owner 2026-12-23, see §16] Thumbnails.** No in-row thumbnails and no placeholder icons: every list row is text-only (kind label + metadata), and the right-hand preview pane is the only picture display in the picker. The original requirement — 40×40 letterboxed in-row thumbnails with a bounded cache and a fallback icon, generated only from the loader's in-memory PNG bytes — is dead; it never rendered for the owner, and the never-filled placeholder slot is what produced the "empty rectangle" he pointed at in the main window.

**[decided] Image preview.** Selecting an image row shows the picture scaled to fit the preview pane, aspect ratio preserved, centered, filling the pane directly (the accent frame `picFrame` is removed — §16; the Picture control covers the pane rect). Selecting a different item updates the preview (same `_OnFocus` path the text preview uses — one preview update point, so text and image can never disagree with the selection). Failure → clear fallback text (A9). Window resize → the current preview is re-fitted (re-decoded from the loader; preview cache cleared).

**[decided] Text preview.** Wrapped (`+Wrap`, byte-untouched text), first-30-line behavior, updates on selection change — all unchanged from commit 941334e, re-verified by tests.

**[decided] Preserved exactly.** Tab counts in tab labels; kind/time filters; whole-word search and the Any-word checkbox (§17; typo mode removed); borderless window, click-outside dismissal, Escape dismissal, idle auto-lock and vault lock flow; Enter picks and paste decision flow; Del deletes card+payload; Ctrl+P pins; keyboard Up/Down/Page/Home/End/Ctrl+arrows/Tab navigation; wheel pagination. `Picker.Open` return shape `{openMs, rows, total}` unchanged. `Picker.StatusText`, `Picker.CanRestoreFocus`, `_ShouldLockNow` untouched.

**[decided] Data safety invariants.** This slice never writes image bytes anywhere: no files at all in the thumbnail/preview path (scan test). It never modifies stored or pasted bytes: decode is read-only; the paste path (`Recall._PlaceImage` → `Store_LoadPicture` → `PutPicture`) is not edited. All new GDI+/GDI work is via `DllCall` on `gdiplus.dll`/`gdi32.dll`/`comctl32.dll` (Windows components, not new dependencies) plus the already-vendored ImagePut (`stage0_lib/imageput.ahk`, MIT, pinned — already included by `modules/picture.ahk`) used only for decoding PNG bytes to a GDI+ bitmap, as `t_picture.ahk` already does.

## 11.2 Logic (state model)

1. Build (`_Build`): create palette, controls (Text tab strip replaces Tab3; Picture preview control added hidden; status Text replaces StatusBar; ImageList created 65 slots, slot 1 = placeholder icon), attach `Picker.lv.SetImageList`.
2. Refresh (`_RefreshInner`): unchanged SQL/paging. **(Superseded by §16: no per-row icon work exists; every row is added icon-less and list contents never depend on a picture. The 2026-12-19 text — loader → `Thumb.Letterbox` → `ImageList_Replace` → `lv.Add("Icon" …)` with placeholder fallback — is dead.)**
3. Selection (`_OnFocus`, already the single update point, called by ItemFocus event and `_SelectRow`): id → `Cards.Full(id)`; kind=image with path → hide Edit, loader → decode → fit → move/size Picture → show; failure → hide Picture, Edit := fallback text; note row → text preview; text row → wrapped text preview (unchanged).
4. Resize (`_OnSize`): recompute all rects; re-fit the current image preview by re-requesting from the loader (preview cache cleared first).
5. Close (`Close`): destroy all cached HBITMAPs and the ImageList; drop caches; existing destroy path.
6. Conflict rule: a decode failure anywhere wins over showing nothing — fallback text/placeholder, list row intact; the UI thread never throws from an image problem (all Thumb/loader calls wrapped, errors returned as values, matching the project's `{ok, reason}` convention).

**(Historical 2026-12-19 simulation; the in-row thumbnail steps are dead per §16 — the row itself is icon-less, the preview-pane steps survive.)** Simulation: vault mode, image copied from a screenshot; card image_path=`vault:abc`. Open window → Images tab → refresh adds row (text-only, no icon), loader pulls sealed bytes → click row → preview decodes full bytes → fitted 300×420 pane shows aspect-fit image filling the pane; resize window → refit; click a text row → Picture hides, wrapped text shows; delete the image row → existing `DeletePayload` removes the sealed blob. Corrupt blob → loader `{ok:false}` → preview fallback `"[Image preview unavailable: …]"`. No file ever appears on disk (test scans). Contradiction found during design: the current top-row layout overflows at the minimum window width (fixed checkbox at x=730 vs MinSize 720) — absorbed by the responsive-layout requirement rather than smoothed over.

## 11.3 Decomposition (one file per task; tasks on the same file serialized)

1. `modules/thumbs.ahk` (NEW) — `Thumb.Fit(boxW,boxH,imgW,imgH)` pure geometry; `Thumb.Letterbox(png,len,cell,themeBg)` → `{ok, hbm, reason}` (GDI+ decode via ImagePutBuffer + GdipGetImageThumbnail + GdipCreateHBITMAPFromBitmap, all failures returned not thrown); `ThumbCache` (Map id→{slot,hbm}, bound 64, round-robin, `DeleteObject` on evict) and `ThumbPreviewCache` (Map id→hbm, bound 8, clear-on-resize). Seam: HBITMAP owned by the cache; consumer must not free. Depends: none.
2. `tests/t_thumbs.ahk` (NEW) — synthetic DIB→PNG (t_picture's `MakeDib32` pattern), Fit geometry cases (landscape/portrait/square, degenerate 0-dims), Letterbox decode ok/refusal for junk bytes, cache bound/evict/reuse, GDI object count stable across churn, and a disk scan proving no image file was created. Depends: 1.
3. `modules/picker.ahk` — the whole redesign: palette, s11, ImageList+row height, column removal, Text tab strip (+ SelectTab rework, `_SetTabTitles` → label update), status Text, responsive `_OnSize`, thumbnail wiring in `_RefreshInner`, `AttachImageLoader`, preview Picture + `_OnFocus` extension, refit-on-resize, cache teardown in Close. Depends: 1. **Sole owner of the file; nothing else may touch it.**
4. `tests/t_picker_ui.ahk` (NEW) — hidden `_Build` over a disposable in-memory/plain test DB (t_picker_vague pattern; never `Show`): 3 columns with expected names, no Details text anywhere in rows, tab strip labels carry `(n)` counts, `SelectTab` filters and keeps kind, status text identical to `StatusText`, `_OnSize` invoked directly repositions controls and column widths sum ≤ list width, text preview updates on programmatic selection change. Depends: 3.
5. `tests/t_picker_images.ahk` (NEW) — same harness plus synthetic image cards (`Cards.AddImage` with stub ref) and a stub loader returning synthetic PNG bytes / junk / `{ok:false}`: image row gets non-placeholder icon; corrupt ref → placeholder icon and preview fallback text; note row → placeholder + `[IMAGE NOTE]` text; selection change text↔image rows toggles Edit/Picture; >64 image rows → cache ≤ bound; disk scan for leaked files; no loader attached → no crash. Depends: 3 (parallelizable with 4).
6. `clipboard.ahk` — one line in `ShowWindow` next to `Picker.deletePayload := DeletePayload`: `Picker.AttachImageLoader(Store_LoadPicture)`. Depends: 3.
7. Local commits (code + new tests only; docs/* and tests/run_tests.ps1 stay uncommitted) after full regression: existing suite `tests\run_tests.ps1` (18 files, counts pasted) + the three new tests run directly. Depends: 1–6.

## 11.4 Out of scope

Custom-drawn list selection colors; per-kind row layouts; changing search/filter/paste/capture/storage code; writing any preview/thumbnail file; running the window suite or any focus-stealing test; editing `tests/run_tests.ps1`, `modules/format.ahk`, `modules/store_wiring.ahk` (loader already fits the seam), `modules/product.ahk`, `modules/recall.ahk`; OS-viewer full-size flow; the Bekko meaning work (§1–10).

---

## 11.5 Raw-HTML categorization (2026-12-20)

Owner problem: an element's `outerHTML` copied from a browser landed on one line, was
categorised **Text**, while a different multi-line HTML snippet stayed formatted and was
categorised **Code**. Two separate questions: did the pipeline collapse it, and why is
single-line markup not Code.

### A11.5-1 Assumptions (reject in any pass)
1. `[assumed]` The one-line appearance is what the browser put on `CF_UNICODETEXT`
   (`outerHTML` of a small element has no source newlines); not a pipeline defect. The
   trace in ROADMAP §23 M-HT1 confirms or refutes this with bytes, not inspection.
2. `[assumed]` "Copy as raw HTML" that the owner wants kept raw arrives as *text* markup
   (`<div ...>`), not as a rendered `HTML Format` page copy. Rendered page copies keep
   kind `web` when nothing above matches — unchanged.
3. `[assumed]` No re-categorisation of stored rows: history already in the DB keeps its
   recorded kind. New captures only.
4. `[assumed]` Detection stays a pure function of `(text, isImage, hasHtml, hasSpreadsheet)`;
   no clipboard, DB, or preview access is added to `kinds.ahk`.

### A11.5-2 Required behaviour
1. `[decided]` A markup-only string is kind **code** whether it is one line or many.
   "Markup-only" = after trimming, the string starts with `<` and ends with `>` and
   contains tag syntax (see the exact heuristic in §11.5.3). Single-line
   `<div class="x">…</div>` → `code`; a multi-line HTML document → `code`.
2. `[decided]` Tags are never stripped. Stored bytes remain the copied bytes; the
   fingerprint already tidies only line breaks/trailing whitespace for kind `code`.
3. `[decided]` Markup is never routed to `web` by this rule alone; `web` still means
   "rendered page copy" (`hasHtml` true, nothing above matched).
4. `[decided]` Ordinary prose keeps `text`/`list`: a stray `<` (e.g. "a < b", "5 < 10 items")
   must not become code, because the string does not start with `<` or has no tag.
5. `[decided]` Genuine table-like content stays `table`: the table rule runs before the new
   markup rule, and `_LooksLikeTable` is extended so a tab-aligned (or markup) table still
   wins, including for single-line markup containing `<table`.
6. `[decided]` No `CF_HTML` blob storage and no rich-format replay is added by this change;
   `html_blob` stays empty on this path.
7. `[decided]` The trace must show capture → store → preview → paste is byte-identical for
   both a single-line and a multi-line markup sample, or the exact altering step is named
   and fixed in the same slice.

### A11.5-3 Markup-detection heuristic (exact; implement verbatim)
`_LooksLikeMarkup(text)` returns true iff all hold on `trimmed := Trim(text)`:
1. `StrLen(trimmed) >= 3`, first char `<`, last char `>`.
2. The first tag: `SubStr(trimmed, 1, InStr(trimmed, ">"))` matches
   `i)^<\s*/?\s*[A-Za-z][A-Za-z0-9:-]*` — i.e. an ASCII tag name immediately after `<` or
   `</` (allowing whitespace). `<` followed by a digit, space-then-non-letter, `!`, `?`
   or `=` fails.
3. No line of `trimmed` is longer than 4096 chars *only when* the string contains no `>`
   in its first 4096 chars — i.e. a single unbroken `<` with no closing angle bracket is
   not markup (prevents a giant prose blob starting with `<` from becoming code).

Order in `Kinds.Detect`, after `code` (rule 4) and before `web` (rule 5):
`if Kinds._LooksLikeMarkup(text) → return "code"`. The multi-line code rule (≥3 lines plus
indent/symbols) is unchanged and still fires first; this rule adds the single-line and
plain-markup cases. Existing test at `tests\t_kinds.ahk:78` ("code before web") must stay
green unchanged.

**Worked sequence (contradiction check).** Owner copies `<div class="card">Hello</div>`
(single line) from DevTools: `hasHtml=false`, 1 line → today `text`. After the change:
rule 4 code fails (1 line) → new markup rule matches (`<` + `div` tag + ends `>`) → `code`.
Owner copies a page region with a table (`hasHtml=true`, text contains `<table`): rule 2
table still fires first → `table`, unchanged. Owner copies the sentence `I paid 5 < 10 for
it`: does not start with `<` → stays `text`. No rule conflict exists; conflicts that could
arise (markup that is also a link or list) are already resolved by the existing order.

## 11.6 Picker search box UX (2026-12-20)

Scope: `modules/picker.ahk` only, active only while the picker window is visible. Nothing
here may change behaviour when the window is hidden, nor any global hotkey.

### A11.6-1 Assumptions
1. `[assumed]` The missing placeholder is a render/timing problem, not a missing string:
   the control and text exist (`picker.ahk:212`) and `t_picker_ui.ahk:230` passes. That
   test reads `.Value`, so it cannot detect invisibility. Root cause is fixed by making
   the hint's visibility a rendered, verified state (M-PH1 below), not by adding the label.
2. `[assumed]` Nothing in the current open path focuses the search box (`Open` at :83–102
   has no `search.Focus()`), so a "hint hidden because focused" cause is *not* the
   explanation; the fix must still be correct if focus behaviour changes later.
   `[corrected live 2026-12-20: assumption refuted — Edit auto-focuses when shown
   (live: Open has no search.Focus() call, yet GetFocus == search.Hwnd on show);
   placeholder-hidden-at-open is correct per A11.6-2 item 1 state model; see
   docs\LOG.md M-SV1 sweep]`
3. `[assumed]` The owner's "X" belongs inside the search row and is only a query clear, not
   a history delete.

### A11.6-2 Required behaviour
1. `[decided]` Placeholder `Search…` is visible whenever the box is empty AND unfocused,
   including the first frame after open; hidden as soon as a character exists or the box
   has focus. Verified by a rendered-state assertion, not by reading `.Value`.
2. `[decided]` An `X` button sits inside the search row, at the right edge of the Edit
   (`x10 y8 w430 h30`), visible **only** when the query is non-empty; clicking it clears
   the query, cancels a pending debounce, re-runs the search, and makes the hint visible.
   It must not remove the hint or steal focus from the Edit.
3. `[decided]` Typing a printable character while the picker is visible and the search box
   is unfocused focuses the box, inserts that character, and starts the debounce — the
   same result as typing one char into a focused box. Selection in the list is untouched
   until results refresh.
4. `[decided]` Exclusion list (must behave exactly as today, no focus change, no search
   change): VK_DOWN/UP, VK_NEXT/PRIOR, VK_HOME/END, VK_TAB (and Shift+Tab), VK_RETURN,
   VK_DELETE, VK_ESCAPE, VK_LEFT/RIGHT and any key while Ctrl is down, VK_F1–VK_F24,
   VK_SHIFT/CONTROL/MENU/LWIN/RWIN, VK_CAPITAL, VK_NUMLOCK, Shift/Ctrl/Alt+`<any>`, and
   any key whose `GetKeyName` is not a single printable character.
5. `[decided]` While the window is hidden, `_OnKeyDown` returns immediately (already
   true, `:827`); the new branch must keep that guard first and add no `Hotkey()` call,
   no keyboard hook, and no `InputHook`.

### A11.6-3 Logic (state model)
State: `hintVisible = (query == "" && !focusInSearch)`; `xVisible = (query != "")`;
`pendingDebounce` (timer). Triggers: open → recompute; edit change → recompute; focus →
`hintVisible=false`, X unchanged; lose focus → `xVisible` unchanged, hint recomputed;
clear via X → `query=""`, kill debounce timer, recompute, refresh immediately; printable
char while unfocused → focus box, prepend/insert char via the Edit's own text insertion,
recompute, arm debounce. Conflict rule: an X click that also lands on the Edit never
happens because X is a separate control placed over the Edit's right padding; if both
could fire, the X path wins and does not double-refresh.

## 11.7 Out of scope for this slice
Re-categorising existing rows; `CF_HTML` blob storage; rich paste replay; any change to
capture, storage, paste or the test runner; keyboard hooks; the Bekko meaning work.

---

## 11.8 Picker freeze investigation (2026-12-20)

Owner symptom, verbatim facts only: the picker was once **dismissed** (window hid), but its
**tab labels and other controls stopped responding**; **Windows stayed responsive** (other
applications kept working); **restarting the script fixed it**. Occurred once. No repro
steps, no log, no memory figure.

Rules for this slice (the part that is non-negotiable):
1. `[decided]` **No fix ships on an unproven cause.** Before any code change in
   `modules\picker.ahk`, the slice must produce an artifact in `docs\FREEZE_EVIDENCE.md`
   that names one mechanism as CONFIRMED or all of them as REFUTED, with the probe output
   or the exact code path that decides it. "Looks plausible" is not evidence, and the
   one-shot nature of the report is not permission to guess.
2. `[decided]` `docs\logs\startup_error.txt` must be read first. `clipboard.ahk:59`
   registers `OnError(Fatal)` and `Fatal` appends message/line/stack then `ExitApp(1)`.
   If the file contains a post-startup timestamp, the freeze was a thrown error that
   killed the process — but the owner says Windows stayed responsive and the *window*
   stopped responding while the script kept running until restarted, so a clean
   `ExitApp` is only consistent if the window was already gone. Record which it is.
3. `[assumed]` "Restarting the script fixed it" means the AutoHotkey process was still
   alive and a relaunch restored behaviour, so a hard process crash with no restart
   prompt is *not* the primary hypothesis.

### A11.8-1 Assumptions (reject in any pass)

1. `[assumed]` The freeze is an AutoHotkey **thread/timer-state** defect in the picker
   window's own path, not an OS-level hang: the process survived and only the picker's
   controls were dead. Candidate mechanisms are enumerated in A11.8-2 with a probe each;
   none is treated as the cause until its probe says so.
2. `[assumed]` Evidence gathering may be **destructive-free but instrumented**: new
   headless tests, `OutputDebug`/log lines in a temporary branch, and reads of existing
   logs are allowed. Adding a permanent counter/diagnostic to `picker.ahk` is allowed only
   as part of A11.8-2 M-FR1 and must be inert when the picker is closed.
3. `[assumed]` The owner will run at most one supervised LIVE session (open/close the
   picker repeatedly, including the exact dismissal sequence that preceded the freeze)
   and will paste the resulting log. Everything else must be provable headless.
4. `[assumed]` The horizontal scrollbar seen in the screenshot is **not** part of this
   slice; it stays an open ROADMAP item (§24, `M-SV1` reports it, does not fix it) unless
   the freeze evidence implicates the column-fit code.
5. `[assumed]` No UI redesign, no change to `Picker.Open`/`Close`/`_Dismiss` signatures,
   no new dependency, no thread/hook addition (a keyboard hook is explicitly forbidden by
   §11.6.2 item 5 and stays forbidden here).

### A11.8-2 Candidate mechanisms, each with the probe that decides it

Ordered by "can invalidate the rest first". Each entry states the mechanism, the code
path in the repo that would carry it, the probe, and the signature that CONFIRMS it.

1. **Auto-execute/UI thread parked in a blocking loop while the window is visible.**
   Path: `Picker._RestoreFocus` (`picker.ahk:981`) contains a `while QPC.Now() < deadline`
   loop with `Sleep(1)`, bounded by `timeoutMs` (120 ms default) — **bounded, cannot
   park**. `Picker._Refresh`/`_RefreshInner` (`:450`, `:472`) run synchronously inside the
   UI thread and call `Cards.SearchCount*`/`Page*`, `Picker.imageLoader` (product:
   `Store_LoadPicture`, vault decrypt) and `Thumb.Letterbox`/`ImagePutBuffer`. Probe:
   wrap a synthetic 100-row refresh with `QPC` timing per row and per image decode and
   assert the whole `_Refresh` stays under a stated ceiling (proposed 250 ms) on 500
   synthetic image rows; log any row over 50 ms. CONFIRM signature: a single
   `_RefreshInner` exceeding the ceiling, or a loader call that never returns.
2. **One-shot (`-period`) timers never re-armed, so search-driven repaint stops.**
   Path: `_OnSearchChanged` arms `SetTimer(ObjBindMethod(Picker, "_ApplySearch"), -180)`
   (`:414`); `_OnClearClick` and `Close` cancel with period `0` (`:433`, `:171`);
   `_Refresh` has a `refreshing`/`refreshPending` guard (`:455`–`:469`). Probe: headless
   harness that calls `_OnSearchChanged` N=200 times with random inter-key gaps including
   0 ms and >180 ms, and asserts after each burst that `_Refresh` ran at least once and
   `refreshing` is `false` on exit. CONFIRM signature: `refreshing` left `true` after a
   throw inside `_RefreshInner` — note the `try/finally` at `:460`–`:464` already resets
   it, so a stuck `true` is only reachable if the throw happens *before* the assignment,
   which the probe must target. Also CONFIRM: `refreshPending` set but no follow-up run.
3. **Run-time error dialog (#32770) parked invisibly while the window is visible.**
   Path: `clipboard.ahk:59` `OnError(Fatal)` writes `logs\startup_error.txt` and exits, so
   a *thrown* error is not a dialog. A dialog is still possible from a path that does not
   go through `OnError`: `DllCall` failure inside a `Critical` section, an `InputBox`
   (`AskPin`), or a `MsgBox` in `ShowWindow` (`:288`, `:308`). Probe: read
   `logs\startup_error.txt`; and in the LIVE session, record `GetLastActivePopup` /
   enumeration of the process's top-level windows on each open. CONFIRM signature: a
   `#32770` owned by the picker exists while the picker is visible **and** is not the
   `_CheckFocusLost` modal-guard case at `:800`.
4. **Timer callback throw kills the timer chain silently.** In AutoHotkey a throw inside a
   timer callback ends that thread; if the only repainting path was that timer, the
   window goes visually stale while `IsWindowVisible` stays true — which matches "controls
   stopped responding" better than a real hang. Probe: install a temporary `try/catch`
   around `_CheckFocusLost` (`:775`), `_CheckIdle` (`:121`) and `_ApplySearch` (`:417`)
   that appends `{name, message, line}` to `logs\picker_freeze.txt`; run the headless
   suite and the LIVE session. CONFIRM signature: any line in that file whose timestamp
   precedes a frozen open.
5. **`OnMessage` handler cost or handler removal.** `_OnWheel`/`_OnKeyDown` are registered
   once in `_Build` (`:322`–`:323`) and never removed; `Picker.Close` does **not**
   unregister them. Probe: assert after `Close` that a stray `WM_KEYDOWN` to a destroyed
   hwnd does not throw, and after a second `Open` that the handler is bound exactly once
   (count invocations per event). CONFIRM signature: handler invoked twice per event,
   or a throw from `Picker.gui` being `0` inside the handler.
6. **Hotkey/thread saturation.** `_StartFocusWatch` arms a 200 ms timer (`:768`) even when
   the window is hidden for a while; `_CheckIdle` (2 s) is armed from `Open` (`:106`).
   Neither is re-armed after `Close` unless `Open` runs again. Probe: count live timers
   across 20 open/close cycles via a counter incremented in each callback and assert zero
   callbacks arrive while hidden beyond `_CheckFocusLost`'s first self-cancel. CONFIRM
   signature: a callback firing after `Close` (touching destroyed controls is the classic
   silent-death path).

**Conflict rule:** if more than one mechanism confirms, the one that can produce a
*non-crashing* dead window (mechanisms 2 and 4) outranks 1, 3, 5 and 6, because the owner
explicitly reported the process alive and Windows responsive. If none confirms, the
deliverable is the evidence document plus the inert diagnostics, and **no fix is written**
— the item stays open and the LIVE session is requested again with the diagnostics in
place.

### A11.8-3 Required behaviour (once, and only if, a cause confirms)

1. `[decided]` Each CONFIRMED mechanism gets a `[decided]` fix requirement and a
   regression Done-when in ROADMAP §24 (`M-FR2`), written before the code.
2. `[decided]` The fix must not add a global keyboard hook, must not change
   `Picker.Open`/`Close`/`_Dismiss`/`_OnPick` signatures, and must not move DB, vault or
   image work onto the UI thread.
3. `[decided]` The temporary diagnostics from A11.8-2 item 4 may stay only if they are
   bounded (a rotating single file, no item text, no query text — §6 privacy invariants
   apply) and are off by default behind one constant.
4. `[decided]` Whether or not a cause confirms, `Picker.Close` must unregister the two
   `OnMessage` handlers registered in `_Build` and clear `refreshPending`/`refreshing`;
   this is a correctness tidy-up of a real asymmetry (register in `_Build`, never
   unregister), not a claimed fix.

## 11.9 Picker search reset on dismissal (2026-12-20)

Owner instruction: "When I dismiss picker, clear search so next time I open it, I start
empty query. This should work regardless how picker dismissed."

### A11.9-1 Assumptions (reject in any pass)

1. `[assumed]` Only the **query text** is cleared. Tab selection (`Picker.tabIdx`/`kind`),
   the time filter (`sinceUs`, ComboBox index) and the two mode checkboxes
   (`vague`, `similar`) are **not** reset — they are session state the owner sets
   deliberately, and clearing them would silently drop a filter mid-work.
2. `[assumed]` The paste target is unaffected: `Picker.prevHwnd` is read before `Show`, and
   clearing a string cannot touch `decide.paste`, `Recall` or `Deliver`.
3. `[assumed]` Clearing happens when the picker **leaves the screen**, not on
   `Picker.Close` only: `Close` destroys the window at shutdown, but the owner's normal
   path is Hide (click-outside / Escape / pick / lock). `clipboard.ahk:299` already calls
   `Picker.gui.Hide()` at the top of `ShowWindow`, which is a re-open path that **must**
   also start empty.
4. `[assumed]` Resetting the hint and the X button visibility is part of the same rule,
   because §11.6.2 items 1–2 define them from the query text; leaving them stale after a
   reset is the same defect.
5. `[assumed]` No stored state, no setting, no cross-session persistence: the empty query
   after open is process state, not a saved preference.

### A11.9-2 Required behaviour

1. `[decided]` Every path that hides, closes or locks the picker leaves
   `Picker.search.Value = ""`. Enumerated paths, all of which must be covered:
   (a) click outside → `_Dismiss(false)`; (b) Escape and the window `Close` event →
   `_OnClose` → `_Dismiss(true)`; (c) picking an item → `_OnPick` (which hides before the
   callback); (d) idle auto-lock → `LockNow()`; (e) `Picker.Close()` (shutdown);
   (f) re-open while the old window still exists → `clipboard.ahk:299` `Hide()` before
   `Picker.Open`. Path (c) hands the id to `onPick` **before** any reset can interfere, so
   the reset must not touch `Picker.rows`, the selection, or `Cards`.
2. `[decided]` The reset also cancels a pending `_ApplySearch` one-shot, sets the hint
   per §11.6.2 item 1 (`query == "" && !focusInSearch`; after a hide the box is never
   focused, so the hint is visible) and hides the X button per §11.6.2 item 2.
3. `[decided]` The next `Open` therefore starts with an empty query, a visible
   `Search…` placeholder, no X, the same tab, the same time filter and the same mode
   checkboxes, and a list reflecting those unchanged filters with an empty query.
4. `[decided]` The reset is one function with one name so it cannot drift: a
   `Picker._ResetSearchState()` called from `_Dismiss`, `LockNow`, `_OnPick`, `Close` and
   the `ShowWindow` hide path. The conflict rule: if a path both resets and refreshes, the
   reset happens first and the refresh reads the cleared value — a refresh that runs
   before the reset would re-query the old string and paint stale rows.
5. `[decided]` `_OnPick` order is fixed and must not change: read the id → stop focus
   watch → `Hide()` → `_RestoreFocus()` → `onPick.Call(id, focus)` → reset. Resetting
   before the callback is allowed only if it cannot alter the id or the payload; the
   conservative order above is the requirement.
6. `[decided]` §11.6/§11.7 behaviour already specified (placeholder visible when empty and
   unfocused, X only when non-empty, type-anywhere starts search without breaking the
   exclusion keys) is **verified, not redesigned**. The verification criteria for those
   live in ROADMAP §24 `M-SV1`; this section adds no new requirement for them beyond
   stating that the reset must leave all three in the correct state.
7. `[decided]` No behavioural change while the window is hidden and no change to capture,
   storage, paste or the global hotkey.

### A11.9-3 Logic (state model)

State: `query` (= `Picker.search.Value`), `hintVisible`, `xVisible`, `pendingDebounce`,
`focusInSearch`, plus the untouched `tabIdx/kind/sinceUs/vague/similar`.
Transitions:
- open (`_Build`→`Show`) → `query=""`, hint recomputed, X hidden, list from filters.
- edit change → hint and X recomputed, debounce armed (−180 ms).
- X click → `query=""`, debounce cancelled, hint/X recomputed, immediate refresh.
- any dismissal path → **reset**: `query=""`, debounce cancelled, hint/X recomputed,
  filters untouched, rows/selection untouched until the next refresh.
- next open → starts from the reset state.

Simulation (realistic sequence): owner opens the picker (empty query, `Search…` visible),
types `invoice`, X appears, results filter, they click a result → `_OnPick` reads the id,
hides, restores focus, calls `onPick`, then resets to `""`; the paste lands in the previous
window. Hotkey again → `Picker._Build` is skipped (`gui` exists) but `Open` runs `_Refresh`
and `Show`; the box is empty, the hint is visible, X is hidden, and the tab is still the
one used last time. Owner then dismisses by clicking outside twice in a row with a query
typed → both `_Dismiss(false)` calls reset, so no stale query survives. **Contradiction
found and stated plainly:** `clipboard.ahk:299` hides the existing window *before*
`Picker.Open`, and `Open` does not clear `search.Value`; without the `_ResetSearchState`
call in both places the "regardless how dismissed" requirement is false for that path.
The spec resolves it by naming both call sites explicitly rather than relying on `Close`.

# §12. Diagram-safe paste (CF_HTML) + percentage-sized barless picker + settings window (2026-12-22)

Owner problem: pasting a box-drawing diagram (kind `code`) or a table into Google Docs
and AI chatboxes mangles it — the target receives the plain text and re-flows it. Owner
questions answered this round (verbatim record):
- Paste mechanism: **"Formatted + plain"** — write a CF_HTML `<pre>` fragment *next to*
  the untouched plain text. **No backticks are ever added** and the plain bytes are
  never rewritten.
- Window size: **"Use margin and percentages screen. Manual window size manipulation
  fragile and inconsistent. Also doesn't survive reopen. We can get rid behavior.
  Maybe add gear icon options (shouldn't dismissed clicking outside window)"**.
- Scroll bars: **"Hide all bars. We're making window bigger anyways horizontal scroll
  shouldn't needed. Make sure it's not needed non wrapping diagrams and table content"**.
- Gear scope: **full settings window** (all settings.ini keys).
- Screenshot annotations: window "can be this big"; "increase line gap" (list rows);
  "increase font size" (preview); wrapping "doesn't wrap itself around accepted but
  only tables and diagrams".

## 12.0 Assumptions (reject in one pass if wrong)

1. `[assumed]` Manual drag-resize of the picker is **removed**: the window is
   non-resizable and is sized from percentages on every open. If the owner wants
   drag-resize back alongside percentages, this assumption is wrong and must be said.
2. `[assumed]` CF_HTML `<pre>` is sufficient for Google Docs and typical ProseMirror
   AI chatboxes. This cannot be machine-verified here; the owner glance-verifies after
   release. Synthetic tests cover the blob builder, kind gating and placement-call
   arguments with a **fake writer — the real clipboard is never touched by any test**.
3. `[assumed]` No size cap on the CF_HTML payload; full text is embedded. If a real
   target is found to refuse multi-MB CF_HTML, that is a new owner decision, not a
   silent cap.
4. `[assumed]` `vault_file` is shown in the settings window as an ordinary path text
   field. It holds no secret (the PIN is never in settings.ini), so showing it exposes
   nothing. The PIN is not displayed anywhere.
5. `[assumed]` `vault_file` is editable like any other key; it takes effect next
   launch (§12.3 live/restart table). Changing it does not migrate or re-open the
   current store.
6. `[assumed]` The preview/list split changes from 65/35 to **55/45** (list/preview).
   This is the maths consequence of "77-char diagram line must fit without horizontal
   overflow" + "bigger preview font" + "bigger window" (§12.4). Owner may tune the
   split later; it is a named constant, not a setting.
7. `[assumed]` Two new settings keys (`picker_width_pct`, `picker_height_pct`) are
   enough for "margin and percentages"; no margin key — the margin *is* 100% minus the
   percentages, applied by centring in the work area.

## 12.1 Required behaviour — paste (rich text for code/table)

1. `[decided]` When a picked card's kind is `code` or `table`, the clipboard write
   places **both** formats in one clipboard session: `CF_UNICODETEXT` holding the
   exact plain text bytes unchanged, and the registered `"HTML Format"` (CF_HTML)
   payload whose fragment is `<pre>` wrapping the HTML-escaped text. Other kinds keep
   plain-only paste exactly as today. No characters are added to the plain text.
2. `[decided]` CF_HTML construction (builder is pure; no clipboard access):
   header exactly as `stage0_t4b.ahk` `CfHtml.BuildBlob` builds it (fixed-point
   header-size iteration, `Version:0.9`, nine-digit zero-padded offsets, `StartHTML =
   EndHTML = StartFragment = EndFragment` fields, LF line ends — the pattern proven
   against Google Sheets/Docs in T4b), followed by
   `<html><body><!--StartFragment--><pre>…</pre><!--EndFragment--></body></html>`.
   Escaping is `&`→`&amp;`, `<`→`&lt;`, `>`→`&gt;` only; all whitespace, tabs, CR/LF
   and box-drawing characters pass through byte-identical inside `<pre>`. Per the
   standard CF_HTML convention (Microsoft's HTML Clipboard Format, Chromium/Qt
   writers), `StartFragment` is the byte offset of the first byte AFTER
   `<!--StartFragment-->` and `EndFragment` is the byte offset of the first byte OF
   `<!--EndFragment-->` — the marker text itself sits OUTSIDE the
   `[StartFragment, EndFragment]` range. Offsets are absolute from blob start,
   in **bytes** (UTF-8), and must satisfy `StartHTML ≤ StartFragment < EndFragment ≤
   EndHTML`.
3. `[decided]` Kind gating seam: `Recall.Payload(id)` gains a `kind` field (read from
   `Cards.Full`); `Recall.Arm(writer, richWriter := 0)` arms an optional rich writer;
   `Recall.Place` routes kind `code`/`table` to `richWriter.Call(payload.text)` when
   armed, and to the plain writer otherwise (including when `richWriter` is absent —
   tests and minimal callers degrade to today's behaviour). The plain writer
   signature and every existing call site are unchanged.
4. `[decided]` Product wiring (clipboard.ahk only): `Recall.Arm(PlaceText, PlaceRich)`
   where `PlaceRich(s)` calls `RichPaste.PlaceBoth(s)`. `PlaceBoth` opens the
   clipboard once, `EmptyClipboard` once, `SetClipboardData(CF_UNICODETEXT)` with the
   exact text (UTF-16, NUL-terminated, `GMEM_MOVEABLE|GMEM_ZEROINIT`), then
   `SetClipboardData("HTML Format")` with the blob, then `CloseClipboard` — the
   t4b `HtmlClipboard.Write` pattern extended to two formats. It never uses
   `A_Clipboard :=` on this path (that would open/empty twice and drop the second
   format). Failure returns a named `{placed:false, reason}` refusal, never a throw
   into the pick path.
5. `[decided]` Existing bytes invariant: for plain-only kinds the write is literally
   `A_Clipboard := s` (unchanged); for code/table the `CF_UNICODETEXT` bytes equal
   `StrPut` of the same string — the test asserts byte equality, not re-typing.

## 12.2 Required behaviour — window sizing

1. `[decided]` On every open the window is sized from the cursor monitor's **work
   area** (taskbar excluded): `w = round(ww · picker_width_pct/100)`,
   `h = round(wh · picker_height_pct/100)`, defaults 85 and 80. Then clamped:
   `w` to `[760, ww]`, `h` to `[440, wh]`; if the work area is smaller than the
   minimum the window takes the whole work area. Centred in the work area (existing
   `_PlaceOnCursorMonitor` centring, called after the size is applied).
2. `[decided]` `+Resize` and `+MinSize760x440` are removed — the window is fixed-size
   and the "snaps back on reopen" behaviour is gone. `_OnSize` stays as the single
   layout point (it runs on the programmatic size change during open) and must handle
   the full range `[760, workW] × [440, workH]` without overlap.
3. `[decided]` Percentages are settings (`picker_width_pct`, `picker_height_pct`,
   integers 30–100; out-of-range → problem line + default, following the
   `lock_minutes` pattern). They are read from `load.values` at each `ShowWindow` and
   handed to `Picker.ConfigureSize(wpct, hpct)`, so a saved change applies on the next
   open without restart.
4. `[decided]` The size computation is a pure function `Picker._SizeForWork(ww, wh,
   wpct, hpct)` returning `{w, h, x, y}` in the same coordinate space the existing
   `Move` uses (no manual DPI scaling — same convention as `_PlaceOnCursorMonitor`;
   per-monitor DPI remains the documented project-wide limitation, ROADMAP §7).

## 12.3 Required behaviour — scroll bars, list, preview

1. `[decided]` All four scrollbars are hidden: the ListView's `WS_HSCROLL|WS_VSCROLL`
   style bits and both preview Edits' are stripped after creation. Wheel and keyboard
   scrolling must keep working (list: existing `_OnWheel` pagination + page keys;
   preview: `_OnWheel` extended — when the cursor is over the preview pane it scrolls
   the focused/active preview Edit via `EM_LINESCROLL`/`WM_VSCROLL` regardless of the
   control's own wheel handling).
   *Cross-reference:* the list-wheel clause is superseded and repaired by §13.2
   (wheel scrolls the loaded page in both directions; pagination only at the end;
   the bits are never re-asserted, including after arrow-navigation "Vis"); §13.3
   replaces the hard-coded prose s13 and caps the §12.3.3 mono candidate list at
   `preview_font_size`.
2. `[decided]` Preview wrap policy per kind — prose (`text`, `list`, `web`, `link`,
   `image` notes) previews **wrapped** (an Edit with `+Wrap`, font Segoe UI s13);
   kind `code` and `table` preview **no-wrap monospace**. Two Edit controls are
   created at build (`previewProse`, `previewMono`); `_OnFocus` shows exactly one;
   `_HidePicture` re-shows the active one. Text is never rewritten (existing
   `Fmt.Preview(full, text, 30)` on both paths).
3. `[decided]` Mono auto-fit: for the no-wrap preview, the chosen Consolas size is
   the **largest size in [12, 11, 10, 9] whose rendering of the preview text's longest
   line fits the pane's inner width, and whose space, U+2500 and U+2502 glyph
   advances are all equal** (the M-PV-MONO alignment rule, measured live — see
   §12.4). If no size satisfies both, s9 is used (documented overflow consequence
   below). The fit is recomputed on selection change and on pane resize.
4. `[decided → superseded by §16]` List row height: the 52×52 thumbnail cell is
    dead — the attached ImageList is **empty** (width 1, no images, no placeholder)
    and its cell height `Max(22, 52 + row_gap)` sizes the rows. The rest of the
    original text below is superseded:
   `Thumb.Letterbox` has no picker caller (§16); no placeholder bitmap exists. The
   row-height ImageList is an empty device; nothing about cache bounds changes.
5. `[decided]` The §24 horizontal-scrollbar open item is **closed by this slice**:
   column widths are re-fit to the (wider) list client width in `_OnSize`, reserving
   `SM_CXVSCROLL` only if a vertical bar were possible — with the vertical style
   stripped nothing reserves it; the column-sum test asserts no overflow at minimum
   and percentage sizes.
6. `[documented consequence]` At the default percentage size on the owner's monitor
   (1920×1040 work area → 1632×832) a 77-character line fits at s11 (probe: 693 px ≤
   ~713 px inner). Lines longer than ~102 chars (s9 floor, 7 px/char) can still
   overflow; with all bars hidden the overflow is clipped at the pane edge, never
   re-wrapped. The owner chose no bars over a scrollbar; widening (85%+ default)
   covers realistic diagrams. Stated, not smoothed over.

## 12.4 Measurement evidence (probes run this round, [verified])

- Owner's diagram file `S:\Downloads(Win10)\gemini-code-1797842011597.txt`:
  **max line = 77 UTF-16 code units** (77 chars, widest line `Ethernet cable …`),
  37 lines. Measured with a PowerShell/`String.Length` probe, not byte-length
  (byte-length overcounts 3-byte box glyphs).
- Consolas advance probe (`GetTextExtentPoint32W`, 77-char runs, probe at
  `Temp\opencode\probe_font2.ahk`, output kept): width of 77 'A's / 77 U+2500:
  s9 → 539/539 px, s10 → 693/693, s11 → 693/693, s12 → 847/847, s13 → 847/924,
  s14 → 1001/1001. Monospace equality (A vs U+2500) holds at s9, s10, s11, s12, s14;
  **s13 showed a 1-px box-glyph difference in the raw probe** — this is exactly why
  rule §12.3.3 makes the equality check part of size selection instead of assuming a
  size. The M-PV-MONO live control check (space == U+2500 advance) stays in the suite
  and is re-run at the chosen size.
- Pane maths at defaults: work 1920×1040 → window 1632×832 → margins 30 (10 left +
  10 gap + 10 right) → list
  881 px, preview 721 px (inner ≈ 713): s11's 693 px fits; s12's 847 px does not.

## 12.5 Required behaviour — gear + settings window

1. `[decided]` A gear button sits in the picker's top row (after the any-word
   checkbox; `_OnSize` places it responsively). It opens the full settings window
   over **every** `Settings.defaults` key: `hotkey, images_folder, text_folder,
   hide_from_capture, big_text_kb, search_prefix_kb, image_note_mb,
   duplicate_guard_seconds, first_rows, row_lines, preview_lines, ignore_apps,
   start_with_windows, lock_minutes, vault_file, picker_width_pct,
   picker_height_pct`. Control type follows the default's type (text Edit for
   strings, Checkbox for 0/1, ComboBox for `lock_minutes` choices).
   *Cross-reference:* §13 adds the 18th key `preview_font_size` to this list and
   re-presents every row (plain-English labels, hover info boxes, larger fonts,
   no overlaps) — the per-key wording table lives in §13.4.
2. `[decided]` The settings window is a separate owned GUI (`+Owner` picker hwnd),
   fixed size, centred on the picker's monitor. **It must not be dismissed by
   clicking outside**; it closes only through its own Save, Close button or Esc.
3. `[decided]` While the settings window is open the picker's focus-loss watcher is
   suppressed (`Picker.settingsOpen` flag; `_CheckFocusLost` returns early while
   true) — clicking anywhere with settings open must not dismiss the picker. The
   flag is cleared by every settings exit point (Save+close, Close, Esc, owner
   close) and defensively by every picker hide path (`_Dismiss`, `Hide`, `_OnPick`,
   `LockNow`, `Close`); `LockNow` while settings is open also closes the settings
   window. A stuck flag would permanently disable click-outside dismissal — that is
   the named risk; the flag lives in one place and every picker hide path clears it.
   Every picker exit path — `Hide`, click-outside/Esc dismissal, pick, `Close`, and
   lock — clears `settingsOpen` AND releases the owned settings window, so the next
   gear press reopens it. While the settings window is open (or the keyboard/wheel
   message's target window is not the picker), the picker's process-global
   keyboard and wheel handlers ignore the message.
4. `[decided]` Save validates every control through the existing `Settings._Parse`
   semantics (type + `lock_minutes` choice set + the new pct range), refuses the save
   on any problem with the problem text shown inline in the window (no MsgBox),
   writes with `Settings.Save` (unknown keys preserved), and updates the caller's
   values Map **in place** so live keys take effect without restart.
5. `[decided]` Apply-time table (shown as a hint line in the window):
   *(§15 supersedes this list's rows: `row_lines` removed, `row_gap` added,
   labels/Info refreshed — see §15.1/§15.5.)*
   **live** — `picker_width_pct`, `picker_height_pct` (next open), `lock_minutes`
   (next `ShowWindow`), `images_folder`, `image_note_mb` (next capture event, read
   via `load.values` in `store_wiring.ahk`);
   **next launch** — `hotkey` (registered once at startup),
   `start_with_windows`; everything else takes effect at its next natural read.
6. `[decided]` `vault_file` is displayed and editable; no secret (PIN) is ever shown
   or stored by this window. The window reads only the values Map handed to it.
7. `[decided]` Picker↔settings seam: `Picker.AttachSettingsOpener(fn)` (picker never
   includes settingsui.ahk); product wires the gear to a closure that opens
   `SettingsUi` with the live `load.values`, settings path, and an `onClosed` callback
   that clears `Picker.settingsOpen`.

## 12.6 Logic (state model, conflicts, simulation)

State: `Picker.sizeW/H` (applied each open), `Picker.settingsOpen` (bool),
`Picker.previewProse/previewMono` (visibility pair), mono font size cache per
(text, paneW). Transitions: open → `_SizeForWork` → `Show(w h)` → centred → layout;
selection change → `_OnFocus` → kind picks prose/mono Edit → mono recomputes font fit
→ shows one Edit; gear click → `settingsOpen=true` → opener; settings close → flag
false; save → validate → write → values updated in place → flag false.
Conflict rules: (a) paste routing — code/table with no rich writer armed degrades to
plain paste, never refuses (a refused paste would break existing plain-target use);
(b) mono fit — equality rule beats size preference: an unequal-advance size is
skipped even if it fits; (c) suppression — the settings flag outranks the
click-outside dismissal; (d) scrollbar hiding — no code path may re-add the style
bits (`_OnSize` refits columns instead).

Simulation (realistic sequence): owner copies a diagram (kind `code`), presses Win+V
→ window opens 1632×832 centred, no scrollbars anywhere, 52-px rows; selects the row
→ mono preview picks s11 (77×9=693 ≤ 713, advances equal), diagram column-aligned,
nothing clipped; Enter → `Recall.Place` routes to `PlaceRich` → one clipboard session
sets CF_UNICODETEXT (exact bytes) + "HTML Format" `<pre>` payload → Ctrl+V into an AI
chatbox → ProseMirror takes the HTML branch, diagram pastes inside a code block
intact; into Notepad the plain branch gives the identical bytes. Owner clicks the
gear → settings opens; clicking outside both windows dismisses nothing; Save with a
bad `picker_width_pct` shows the problem inline and writes nothing; fixing and
saving updates `load.values`, next open is 90% wide. Escape in settings closes only
settings; Escape in picker dismisses as today. No sequence above touches the real
clipboard in tests; all placement arguments are asserted through fakes.

## 12.7 Decomposition (one owner per file; disjoint files for parallel lanes)

1. `modules/richpaste.ahk` (NEW) — `RichPaste.Escape(text)`, `RichPaste.Build(text)`
   → `{ok, blob, reason}` pure (t4b fixed-point header + markers + `<pre>`),
   `RichPaste.PlaceBoth(text)` → `{placed, reason}` (real clipboard, product only).
   Out of scope: kind gating, recall, picker. Depends: none.
2. `modules/recall.ahk` — `Payload` gains `kind`; `Arm(writer, richWriter := 0)`;
   `Place` routing. Out of scope: clipboard.ahk, richpaste internals. Depends: none
   (contract fixed here).
3. `modules/picker.ahk` — §12.2 sizing (ConfigureSize/_SizeForWork, +Resize removal),
   §12.3 bars (style stripping, two Edits, `_OnWheel` preview scroll, 52×52 cells,
   column re-fit), mono auto-fit + equality rule, gear button,
   `AttachSettingsOpener`, `settingsOpen` suppression in `_CheckFocusLost`.
   **Sole owner of the file this slice.** Depends: none.
4. `modules/settings.ahk` — add `picker_width_pct=85`, `picker_height_pct=80`
   defaults + 30–100 validation (lock_minutes pattern). Depends: none.
5. `modules/settingsui.ahk` (NEW) — owned settings GUI per §12.5, validation, save,
   live/restart hint, no MsgBox. Depends: 4 (key semantics).
6. `clipboard.ahk` — the only wiring file this slice: `Recall.Arm(PlaceText,
   PlaceRich)` + `PlaceRich(s)`, `Picker.ConfigureSize(...)` from `load.values` in
   `ShowWindow`, `Picker.AttachSettingsOpener(...)` closure. **All clipboard.ahk
   edits are this one task.** Depends: 1, 2, 3, 5.
7. `tests/t_richpaste.ahk` (NEW) — builder: offsets valid (validator re-derived from
   t4b's parser), markers in range, escaping, byte round trip (decode `<pre>` →
   unescape → equal, incl. CRLF/tabs/Turkish/box chars/77-char line), 1 MB text no
   cap; gating: fake plain/rich writers record calls — code/table routes to rich
   with exact text, other kinds and no-rich-armed route to plain, `Payload.kind`
   correct. **Never touches the real clipboard.** Depends: 1, 2.
8. `tests/t_picker_size.ahk` (NEW) — `_SizeForWork` cases: 1920×1040@85/80 →
   1632×832 centred; small work area clamps to min then to work area; pct 30/100
   bounds; window style has no `WS_THICKFRAME`-driven resize (+Resize gone) — read
   from the built-but-hidden Gui style bits; `ConfigureSize` stored and used by
   `_SizeForWork`. Depends: 3.
9. `tests/t_picker_bars.ahk` (NEW) — hidden `_Build`: both preview Edits and the
   ListView lack `WS_HSCROLL|WS_VSCROLL` style bits; scrolling still works
   (`LVM_ENSUREVISIBLE` past page one moves the first-visible row; preview
   `EM_LINESCROLL` and the `_OnWheel` preview branch change the Edit's first visible
   line); prose edit wraps (`+Wrap`), mono edit does not; live font check on the
   mono control: space == U+2500 == U+2502 advance at the chosen size, and the
   77-char synthetic line's measured width ≤ pane inner width at the percentage
   size (GetTextExtentPoint32W on the control's font — no `Gui.Show`, no real
   clipboard); auto-fit returns 12/11/10/9 selection correctly for synthetic pane
   widths; empty §16 row-height ImageList (placeholder cell is dead). Depends: 3.
10. `tests/t_settings_ui.ahk` (NEW) — validation refusals (bad type, out-of-range
    pct, lock_minutes non-choice) write nothing; save round-trips through
    `Settings.Load` on a temp ini; values Map updated in place; restart/live hint
    lists the §12.5 table; no secret exposure (PIN absent; vault_file a plain path);
    `settingsOpen` cleared by every exit path (assert via fake opener + direct
    handler calls). Window built hidden; never shown. Depends: 3, 4, 5.
11. `tests/t_picker_ui.ahk` (MODIFY) — update assumptions this slice changes: row
    height 40→52, window default fixed size from `_SizeForWork`, preview font
    assertions (two Edits, s13 prose), `_OnSize` layout incl. the gear button.
    Depends: 3.
12. Full regression + local commit: `tools\run_one_test.ps1 <name>` per new test;
    `tests\run_tests.ps1` → `SUITE_VERDICT=ALL_PASS` (counts pasted; window suite
    `t_store_picker.ahk` still NOT run without owner go). Commits touch source+tests
    only; docs/* and tests/run_tests.ps1 stay uncommitted. Depends: 1–11.

Parallel lanes: A = 1→7(after 2), B = 3→8,9,11, C = 4→5→10; 6 last (wires
everything). No file is touched by two tasks.

## 12.8 Out of scope

Re-categorising stored rows; markdown/backtick fencing anywhere; rich paste for
kinds other than code/table; reading or writing the real clipboard in any test;
editing `capture.ahk`, `store_wiring.ahk`, `cards.ahk`, `format.ahk`,
`tests/run_tests.ps1`; drag-resize of any window; per-monitor DPI fixes; the
Bekko meaning work (§1–10); the freeze investigation (§11.8, stays OPEN); changing
`Picker.Open`/`Close`/`_Dismiss`/`_OnPick` signatures (new members only).

---

# 13. Settings readability + picker wheel + preview font size (2026-12-22, owner feedback at commit 8e45765)

Source: `docs/CHANGES.md` tail, "2026-12-22 owner feedback after M-RT checkpoint"
(verbatim there). This slice fixes the three live findings: overlapping
Save/Close, unreadable/too-small settings text with raw key names, the picker
list wheel defect (wheel dead until arrow navigation makes a scrollbar pop up),
and a user-selectable preview font size. It **supersedes** §12.3.1's list-wheel
clause ("list: existing `_OnWheel` pagination") and extends the §12.5.1 key list
with one new key; everything else in §12 stands.

## 13.0 Assumptions (reject in one pass; owner granted layout/wording autonomy)

1. `[assumed → superseded by §16, 2026-12-23]` The built-in AHK `ToolTip` command
   (shown while the pointer rests over a settings row) is **no longer** the hover
   box: the owner reported it as a "single infinitely expanding line", and the
   shipped replacement is a **wrapped borderless Gui panel beside the row** —
   fixed wrap width `_HoverW := 420`, built on first hover, placed beside the
   pointer, flipped left/up and clamped to the monitor work area, height measured
   by DrawTextW `DT_WORDBREAK|DT_CALCRECT`. Never a single-line ToolTip.
2. `[assumed]` Wheel = 120 delta per notch, **3 rows per notch** on the list
   (matching the preview's 3 lines per notch) and 3 lines per notch on previews.
3. `[assumed]` `preview_font_size` default **14** (one step above today's
   hard-coded prose s13, which the owner called too small), integer range
   **10–28**, refused outside the range with a problem line + default (the
   `lock_minutes` pattern). Label, range and default are owner-tunable later.

## 13.1 Required behaviour — settings window readability (`modules/settingsui.ahk`)

1. `[decided]` **Buttons.** Save and Close sit **side by side with a gap of at
   least 12 px** (currently they overlap: Save x420 w110 vs Close x460 w84 in a
   560-px window), both fully inside the client rect, both reachable; button
   height ≥ 30 px.
2. `[decided]` **Text colour.** Every control in the window draws explicit light
   text `cD8D8D8` on `Background2E2E2E` — checkbox captions included (today the
   two checkbox rows render default black text on the dark background). Colour
   options come from one testable seam `SettingsUi._CtlOpts(key)` so no row can
   regress silently.
3. `[decided]` **Size.** Base window font is **s11** (today s10 with an s8 hint);
   the top hint paragraph (s8, tiny, and the parenthetical clutter the owner
   flagged) is **removed**. Apply-time information ("applies now / next
   launch / next read") moves into each key's hover box (§13.1.5). The inline
   save-problem Text stays at the bottom, now phrased "Plain Label (key):
   problem".
4. `[decided]` **No overlap, ever.** The window is fixed-size (grows to hold 18
   rows at ≥ 34 px row pitch plus status and buttons; exact pixels are the
   coder's call) and no two control rects intersect and every rect is inside
   the client rect at the fixed size — asserted by test, not by eye.
5. `[decided]` **Plain-English labels.** Every visible label is the Title Case
   wording of the table in §13.4 (`SettingsUi.Label(key)`); **no raw key name
   (underscore form) appears as a visible label anywhere**. Checkbox captions
   use the same wording. `lock_minutes` shows as "Auto-Lock" with the existing
   human choice labels ("1 h", …, "never"). Problem lines may quote the key in
   parentheses after the plain label.
6. `[decided]` **Hover info box.** Each key carries `SettingsUi.Info(key)` — a
   short plain-English sentence ending with "`Key: <underscore_key>.`" and its
   apply timing. A window-level `WM_MOUSEMOVE` handler (registered when the
   settings Gui is built, removed when it closes) hit-tests the stored control
   rects via the pure seam `SettingsUi._HoverTextFor(clientX, clientY)`
   (returns the info text or `""`), shows the §16 wrapped hover panel while the pointer is
   over a row control and hides it when it leaves. No panel while the
   window is hidden/closed; only one panel at a time; the handler is inert
   when the message's hwnd is not the open settings window. **(Superseded by §16 on
    presentation only: the hit-test seam `_HoverTextFor`, one-box-at-a-time and
    inert-when-hidden rules stand; the box is the wrapped panel, not a ToolTip.)**
7. `[decided]` Existing semantics that do NOT change: `+Owner`, fixed size,
   centred on the picker's monitor, close only via Save/Close/Esc/owner-close,
   validation via `_Validate` + inline status text, `Settings.Save` round trip,
   in-place values-Map update, `onClosed` on every exit path, no MsgBox, no
   secret. New problem checks appear in plain-English form: percent keys
   "must be between 30 and 100", `preview_font_size` "must be between 10 and
   28", numbers "must be a whole number" — each prefixed by the plain label.

## 13.2 Required behaviour — picker list wheel, both directions, no bar ever (`modules/picker.ahk`)

**Chosen approach `[decided]`: keep the §12.3.1 guarantee absolute (WS_VSCROLL/
WS_HSCROLL style bits stay stripped; they are never re-added, hidden or not),
and implement wheel scrolling ourselves** (option (i) of the design note). The
observed defect: `_OnWheel`'s list branch only paginates when the focused row
is the last loaded row (wheel-down only, no scrolling); meanwhile arrow
navigation calls `lv.Modify(n, "Vis")`, the common control re-asserts
WS_VSCROLL, the bar pops up, and from then on the control scrolls natively —
exactly what the owner filmed.

1. `[decided]` `_OnWheel` keeps its guards (window visible, `settingsOpen`
   false, `_BelongsToPicker`) and its preview branch (EM_LINESCROLL) unchanged,
   but its list branch delegates to a new **`Picker._WheelList(delta)`**
   (`delta` in notches, negative = down) so tests can drive the core without a
   visible window.
2. `[decided]` `_WheelList`: wheel-down scrolls the loaded page **3 rows per
   notch** via `LVM_SCROLL` (msg `0x1014`, dy = 3 × 52 px, positive); wheel-up
   scrolls −3 rows per notch via the same message with negative dy. When the
   last loaded row is reached (top index + visible rows ≥ `Picker.loaded`)
   and `Picker.total > Picker.loaded`, one wheel-down notch loads the next
   page (`Picker._Refresh(false)`, the existing pagination seam); wheel-up at
   the top does nothing.
3. `[decided]` **One idempotent choke point** `Picker._EnsureBarsStripped()`
   (checks-and-clears WS_VSCROLL|WS_HSCROLL plus the EX bits, the existing
   `_StripScrollbars` body) is called after every mutation that can re-assert
   the bits: `lv.Modify(… "Vis")` in `_MoveSelection`, list
   populate/`_Refresh`, column re-fit in `_OnSize`, and both wheel directions
   in `_WheelList`. It replaces the two ad-hoc re-strip call sites.
4. `[decided]` **Probe gate, first task of the lane:** on a hidden built list
   with bits stripped, assert `LVM_SCROLL` moves `LVM_GETTOPINDEX` (msg
   `0x1027`) both directions. If — and only if — the probe shows `LVM_SCROLL`
   is a no-op with the bits stripped, fall back **within the same approach**
   to selection-based scrolling (`_MoveSelection(±3)`, whose "Vis" keeps the
   selection on screen) followed by `_EnsureBarsStripped()`; whichever variant
   ships is recorded in `docs/CHANGES.md` and is asserted through the same
   top-index checks, so the seam is identical either way.
5. `[decided]` **Bar guarantee (live check):** after each step of the sequence
   {arrow-down to the last row, wheel-down until the next page loads, wheel
   to the end, wheel-up to the top, `_Refresh(true)`, `_OnSize`} the ListView
   style bits satisfy `style & 0x00300000 == 0` (and the EX bits likewise) —
   asserted by the new wheel test after every step, which is exactly the
   regression that produced the owner's green-arrow screenshot.

## 13.3 Required behaviour — preview font size (`modules/settings.ahk`, `modules/picker.ahk`, `clipboard.ahk`)

1. `[decided]` New key `preview_font_size`, default 14, integer, range 10–28;
   out-of-range or non-integer → problem line + default (the `lock_minutes` /
   pct pattern, same code path in `Settings.Load` and `SettingsUi._Validate`).
2. `[decided]` `Picker.ConfigurePreviewFont(size)` stores the value (default
   14); `_Build` (which runs on every `Open`) sets the prose preview
   `previewProse` to Segoe UI `s<size>` instead of the hard-coded s13. The
   prose prose-wrap behaviour and text formatting (`Fmt.Preview`) are
   unchanged.
3. `[decided]` **Mono relation:** the §12.3.3 auto-fit rule is unchanged in
   mechanism (largest of the candidate list whose longest line fits the pane
   inner width AND whose space/U+2500/U+2502 advances are equal), but the
   candidate list is now capped by the user's size: candidates are
   `[12, 11, 10, 9]` filtered to those **≤ preview_font_size** (with the
   setting's 10–28 range, a user at 14+ gets today's full list; a user at 10
   gets [10, 9]; the list never exceeds 12, so the diagram-fit guarantee is
   never weakened). If the filtered list is empty, s9 is used (documented
   overflow consequence, §12.3.6).
4. `[decided]` **Apply timing:** next picker open — same semantics as
   `picker_width_pct` (the Gui is rebuilt per `Open`), read from
   `load.values` in `ShowWindow` before `Picker.Open`. No mid-session
   re-fonting while the picker is visible.
5. `[decided]` Settings row: plain label "Preview Font Size", Edit, 10–28
   validation; hover info names the prose scope, the code/table auto-fit
   exception and the next-open timing (§13.4 table, verbatim).

## 13.4 Human labels and hover texts (copy verbatim; one per key, 17 old + 1 new)

Label seam: `SettingsUi.Label(key)` / info seam: `SettingsUi.Info(key)`.
*(§15 supersedes the rows table: `row_lines` row removed, `row_gap` row added,
`search_prefix_kb`/`image_note_mb` labels changed, Info refreshed — see §15.1.)*

| Key | Visible label | Hover info (sentence + `Key:` line + timing) |
|---|---|---|
| hotkey | Hotkey | Keyboard shortcut that opens the picker. `Key: hotkey.` Applies next launch (registered once at startup). |
| images_folder | Images Folder | Folder where copied images are saved as files. `Key: images_folder.` Applies at the next capture. |
| text_folder | Text Folder | Folder where very large text items are saved as files. `Key: text_folder.` Applies at its next read. |
| hide_from_capture | Hide From Capture | Keep the picker window out of screenshots and screen recordings. `Key: hide_from_capture.` Applies at its next read. |
| big_text_kb | Big Text Size | Items larger than this many kilobytes are saved to the Text Folder instead of the database. `Key: big_text_kb.` Applies at its next read. |
| search_prefix_kb | Search Depth | How many kilobytes of each item are searchable. `Key: search_prefix_kb.` Applies at its next read. |
| image_note_mb | Image Note Size | Image copies bigger than this many megabytes are stored as a note instead of a full image. `Key: image_note_mb.` Applies at the next capture. |
| duplicate_guard_seconds | Duplicate Guard | Treat repeated copies within this many seconds as the same item. `Key: duplicate_guard_seconds.` Applies at its next read. |
| first_rows | Rows Shown First | How many rows the list loads before it needs to page. `Key: first_rows.` Applies at its next read. |
| row_lines | Lines Per Row | Text lines shown in each list row. `Key: row_lines.` Applies at its next read. |
| preview_lines | Preview Lines | How many lines the preview pane prepares for long items. `Key: preview_lines.` Applies at its next read. |
| ignore_apps | Ignore Apps | Comma-separated program names whose copies are never captured. `Key: ignore_apps.` Applies at its next read. |
| start_with_windows | Start With Windows | Run the tool automatically when you sign in. `Key: start_with_windows.` Applies next launch. |
| lock_minutes | Auto-Lock | Lock the window after this idle time. `Key: lock_minutes.` Applies at the next open. |
| vault_file | Vault File | Path of the encrypted export file. A path, never a secret; the PIN is not stored here. `Key: vault_file.` Applies next launch. |
| picker_width_pct | Window Width | Picker width as a percent of the screen (30–100). `Key: picker_width_pct.` Applies at the next open. |
| picker_height_pct | Window Height | Picker height as a percent of the screen (30–100). `Key: picker_height_pct.` Applies at the next open. |
| preview_font_size | Preview Font Size | Text size of the reading preview (10–28). Code and table previews auto-fit to the pane width instead. `Key: preview_font_size.` Applies at the next open. |

## 13.5 Logic (state model, conflicts, simulation)

State: `Picker.previewFontSize` (int, default 14, set by `ConfigurePreviewFont`),
`SettingsUi._openGui` + stored per-row rects (rebuilt per open),
`Picker.settingsOpen` (unchanged §12.5). Transitions: open settings → build →
hover → tooltip; save → validate → write → round-trip → Map updated in place →
closed (tooltip cleared, handler inert); picker open → `_Build` uses
`previewFontSize` for prose and as the mono candidate cap → wheel over list →
`_WheelList` scroll or paginate → `_EnsureBarsStripped` after each mutation.

Conflict rules: (a) §12.3.1's bar guarantee **outranks** the wheel fix — if
`LVM_SCROLL` and bits-stripped cannot coexist, the fallback (13.2.4) ships,
never a restored style bit; (b) the mono fit rule outranks the font preference —
a size whose line does not fit the pane or whose advances are unequal is never
used; (c) hover tooltips exist only inside the settings window and are inert
everywhere else (the picker's `OnMessage` handlers are untouched by this
slice's settings work); (d) `preview_font_size` is applied only at `_Build` —
a mid-session settings save never re-fonts a visible picker.

Simulation: owner opens settings → every label is plain English, no overlaps,
Save and Close side by side, both checkbox rows light on dark; hovering a row
shows its info box with the key name at the end; the old tiny top hint is gone.
He sets Preview Font Size to 16, saves → file round-trips, Map updated, window
closes, tooltip cleared. Reopens the picker → prose preview is Segoe UI s16;
selects a code item → mono auto-fit considers [12, 11, 10, 9] capped at 16, i.e.
unchanged list, picks s11 for the 77-char line at the default window size. He
wheels down over the list → 3 rows per notch; at the last row the next page
loads; wheel-up scrolls back; arrow-down to the last row then wheel no longer
produces a scrollbar at any point — style bits are checked 0 after every step.
No contradiction found: the only prior conflict (§12.3.1's "pagination-only"
wheel wording) is superseded by §13.2 explicitly.

## 13.6 Decomposition (one owner per file; three disjoint lanes)

1. **`modules/settings.ahk`** (Lane W1) — add `preview_font_size=14` default,
   10–28 range refusal in `Load` (pct pattern). Seam: `Settings.defaults` entry
   only; `Save` untouched. Acceptance: bad values produce a problem line and
   the default; unknown keys still preserved. Out of scope: UI, picker.
   Depends: none.
2. **`modules/settingsui.ahk`** (Lane W1, sole owner) — §13.1: `_CtlOpts`,
   `Label`/`Info` maps (§13.4 verbatim), 18 rows ≥34 px pitch, no top hint,
   Save/Close ≥12 px apart inside the client rect, status line at bottom,
   `_HoverTextFor` + WM_MOUSEMOVE tooltip handler registered/cleared with the
   window lifetime, plain-English problem lines. Acceptance: §13.1 items 1–7
   all testable headless. Out of scope: picker. Depends: 1 (key semantics).
3. **`tests/t_settings_ui.ahk`** (MODIFY, Lane W1) — keep every existing green
   assertion; add: label map covers all 18 defaults and contains no
   underscore/no "(…)" text; `_HoverTextFor` maps every row rect to its info
   text and returns "" outside; `_CtlOpts` carries `cD8D8D8` for every key
   including flags; no two control rects intersect and all are inside the
   client rect; Save/Close rects are adjacent with ≥12 px gap and inside;
   `preview_font_size` validates 10–28 both directions; problem lines start
   with the plain label; round-trip on a temp ini. Depends: 1, 2.
4. **`modules/picker.ahk`** (Lane W2, sole owner) — §13.2: `_WheelList`,
   `_EnsureBarsStripped` choke point replacing the two re-strip sites, probe
   + recorded fallback; §13.3: `ConfigurePreviewFont`, `_Build` prose font
   from it, mono candidate cap. Acceptance: wheel works both directions on a
   hidden build; bits 0 after every mutation step. Out of scope: settingsui,
   settings.ahk. Depends: none (key default 14 is independent).
5. **`tests/t_picker_wheel.ahk`** (NEW, Lane W2) — hidden `_Build`: probe
   (LVM_SCROLL moves GETTOPINDEX, or fallback variant recorded); ±3 rows per
   notch; pagination on wheel-down at the end only; wheel-up at top a no-op;
   style bits + EX bits `& 0x00300000 == 0` after each step of the §13.2.5
   sequence; preview wheel branch still scrolls (regression). Depends: 4.
6. **`tests/t_picker_bars.ahk` + `tests/t_picker_ui.ahk`** (MODIFY, Lane W2) —
   bars: mono auto-fit now caps candidates at `ConfigurePreviewFont` (10
   → [10, 9]; 14+ → full list), equality rule intact; preview prose font is
   the configured size (default 14) in `_Build`. ui: keep every existing
   assertion; update the two preview-font assumptions. Depends: 4.
7. **`clipboard.ahk`** (Lane W3, only clipboard.ahk edit this slice) —
   `ShowWindow` reads `preview_font_size` from `load.values` and calls
   `Picker.ConfigurePreviewFont` before `Open` (next to the existing
   `ConfigureSize` call). Acceptance: full regression green. Depends: 1–6.

Lanes: **W1 = 1→2→3** (`settings.ahk`, `settingsui.ahk`, `t_settings_ui.ahk`),
**W2 = 4→5,6** (`picker.ahk`, `t_picker_wheel.ahk`, `t_picker_bars.ahk`,
`t_picker_ui.ahk`), **W3 = 7 last** (`clipboard.ahk`). W1 and W2 share no file
and run in parallel; W3 runs only after both. No file is touched by two lanes.

## 13.7 Out of scope (this slice)

Custom tooltip controls or any new dependency; re-adding/keeping ListView
scrollbar styles (any variant of approach (ii) is rejected); changing
`Picker.Open`/`Close`/`_Dismiss` signatures; mid-session preview re-fonting;
per-key font settings beyond `preview_font_size`; reordering or re-grouping the
18 rows; touching `capture.ahk`, `store_wiring.ahk`, `recall.ahk`,
`richpaste.ahk`, `format.ahk`, `tests/run_tests.ps1`; reading/writing the real
clipboard or the live store in any test; per-monitor DPI; the Bekko work
(§1–10); the freeze investigation (§11.8, stays OPEN).

---

# 14. Owner feedback slice: list mangle + dark scroll bars + universal monospace preview + Del delete proof + history import/export (2026-12-22, owner feedback at commit 746f2d0)

Source: `docs/CHANGES.md` tail, owner feedback verbatim after slice 13 (§13) shipped:

> "Some improvement and More problems:
> [clipboard.png] This mangled text is not apparent on the top of the page but as I scroll down it is mangled and it stays that way.
> scroll bars not truly hidden so you implemented them in way quickly hide. If truly hidden scroll bars not possible. Just make dark. Flickering annoys me more.
> Preview font size increased but rich text font size not. Or it looks way because use different family fonts. Let's use monospace font universally so works best both. Settings look better too, nice.
> Let's add "del" key deleting item on clipboard window (should delete permanently database well if possible. )
> Let's also introduce import export feature database clipboard history."

**Supersession record (owner decision, verbatim above):** this section **supersedes
§13.2's strip-the-bars approach entirely.** The owner's verdict is "If truly hidden
scroll bars not possible. Just make dark. Flickering annoys me more." Scrollbars
therefore stay visible and are themed dark; the strip/restore churn §13.2 built is
removed, and **§13.2.4's `LVM_SCROLL`-vs-selection fallback is dead** (both variants
served the strip approach). Also superseded: §12.3.1's "all four scrollbars are
hidden" guarantee (the vertical bar now stays), §12.3.3 and §13.3.3's mono auto-fit
(a universal fixed monospace size replaces fitting), and §12.3.6's clipped-overflow
consequence (overflow is now scrollable via the dark bar). The §12.3.5 column-fit
guarantee — no horizontal scrollbar ever *needed* — stays.

**Verified facts (readers this round; quoted, not re-derived):**

- List: `modules\picker.ahk:313` `ImageList_Create(..., 52, 52, ...)` sizes every row
  52 px; `:314` `lv := g.Add("ListView", "x10 y80 w660 h420 -Multi -Hdr Background323232 cD8D8D8", ["Item","Age"])`; `:315` SetImageList. Rows are single-line
  (`:878` `lv.Add(iconOpt, Fmt.Title(row, now), Fmt.Ago(row["timestamp"], now))`);
  no owner-draw, no `LVN_GETDISPINFO`, no `LVM_SETITEMHEIGHT`. The list font is
  inherited from `:268` `g.SetFont("s13 cD8D8D8", "Segoe UI")` — no `SetFont` on the
  ListView itself.
- Wheel: `:459-490` `_WheelList` uses `LVM_GETTOPINDEX` 0x1027,
  `LVM_GETCOUNTPERPAGE` 0x1028, `LVM_SCROLL` 0x1014 with `dy = 3 * _ListRowHeight()`,
  then calls `_EnsureBarsStripped()`. Pixel-granular `LVM_SCROLL` in report view is
  the prime suspect for the half-glyph rows the owner screenshotted.
- Bars: `:418-426` `_StripScrollbars` removes `WS_HSCROLL|WS_VSCROLL` style and
  ex-style then `SetWindowPos` `SWP_FRAMECHANGED` 0x0027; `:428-430`
  `_EnsureBarsStripped` calls it on the list; called at `:358`, `:884`, `:489`,
  `:1659`. The owner sees bars "quickly hide" and flicker: the ListView re-adds the
  bits on every scroll, so strip/restore churn is the flicker source. No
  `SetWindowTheme` / `DwmSetWindowAttribute` / `ShowScrollBar` anywhere in the repo.
- Preview: `:351-353` `previewProse := g.Add("Edit", "... ReadOnly +Wrap Background323232 cD8D8D8")` then `SetFont("s" Picker.previewFontSize " cD8D8D8", "Segoe UI")`;
  `:354-355` `previewMono := g.Add("Edit", "... ReadOnly -Wrap ...")` then
  `SetFont("s10 cD8D8D8", "Consolas")`; `:561-569` `_ApplyMonoFit` sets a Consolas
  fitted size 9..previewFontSize for kind "code"/"table"; `:512-559` `_MonoFit`
  picks a size whose advance widths are equal and whose longest line fits. There is
  **no RichEdit/RTF/HTML path**: previews are plain-text Edits; the "rich text" the
  owner sees is the Segoe UI prose pane.
- `preview_font_size` (default 14, range 10–28) already flows: settings.ahk default
  + range, settingsui row, `clipboard.ahk:330-331` `Picker.ConfigurePreviewFont`
  before `Open`, `picker.ahk:432-443` clamp.
- Delete is **already implemented and permanent**: `:1396` `_OnKeyDown`; `:1434-1436`
  case 0x2E (VK_DELETE) `if !inSearch` → `Picker._DeleteSelected()`; `:1480-1482`
  swallows it in search; `:1314-1333` `_DeleteSelected` → `Cards.Delete(id)` →
  payload via `Picker.deletePayload` → `onDelete` → `_Refresh(true)`.
  `modules\cards.ahk:421-430` `Cards.Delete`: `PRAGMA secure_delete = ON`,
  `DELETE FROM items WHERE id = ?`, `sqlite3_changes`, Checkpoint, returns
  `{deleted, payload}`. `modules\store_wiring.ahk:44-53` `DeletePayload` deletes the
  vault blob or file; `clipboard.ahk:277-282` `OnDelete` saves the vault deletion. No
  confirmation dialog exists.
- Import/export: nothing exists for history export. `modules\vault.ahk:281`
  `Vault.Export` and `:304` `Vault.Import` exist but operate on vault records, not
  the `items` table. No `FileSelect`/FileDialog call anywhere yet; no JSON library.
  Plaintext DB path `clipboard.ahk:87` `dbPath := A_ScriptDir . "\history.db"`; schema
  `modules\database.ahk:197` `CREATE TABLE items (id INTEGER PRIMARY KEY, fingerprint
  TEXT NOT NULL UNIQUE, text_content TEXT, prefix TEXT, format TEXT, size INTEGER,
  timestamp INTEGER, path TEXT)` (quoted column subset); `database.ahk:16` handle
  `SQLiteTest.db`; vault mode uses an in-memory DB (`store.ahk:64`
  `SQLiteTest.InitMemory`) sealed into the vault.

## 14.0 Assumptions (reject in one pass; first is the top rejectable item)

- **A14-1 [assumed]** "Let's use monospace font universally" applies to the **two
  preview panes** ("so works best both" = both panes); the list rows stay Segoe UI
  s13 and the settings window stays as-is (the owner called it "nice"). If the owner
  meant the list and every window too, that is a follow-up slice; it is not blocked
  by anything here.
- **A14-2 [assumed]** Dark scrollbars are achieved with documented Windows dark
  theming (`SetWindowTheme` `"DarkMode_Explorer"`/`"DarkMode_Cf"` plus
  `DwmSetWindowAttribute` `DWMWA_USE_IMMERSIVE_DARK_MODE` as applicable per control
  class) on the owner's Windows 11 24H2 build 26100. These are system DLLs — no new
  dependency. If a call is refused on a control, that control keeps its default light
  bar and the refusal is recorded, never thrown.
- **A14-3 [assumed]** The mangle cause is the pixel-granular `LVM_SCROLL` with an
  assumed 52 px pitch (fact above; 52 is the ImageList cell, not proven to be the
  actual row pitch). The fix is decided regardless; the probe confirms the cause.
- **A14-4 [assumed]** Del while focus is in the search box stays swallowed —
  search-text editing outranks deletion. Owner asked for "del key deleting item"; the
  existing exclusion is kept unless the owner says otherwise.
- **A14-5 [assumed]** Post-action status-line messages ("Item deleted permanently.",
  export/import results) are transient text replacing the counts line until the next
  refresh; the `StatusText()` function's wording stays untouched per §11.
- **A14-6 [assumed]** The export file is an **unencrypted** copy of the whole
  history (consistent with the plaintext policy, spec line 26 "Everything is saved,
  including passwords"); a caution line is shown with the buttons.
- **A14-7 [assumed]** Export = `VACUUM INTO` full snapshot; import = `ATTACH` +
  `INSERT OR IGNORE` on `fingerprint`. Both need only the in-use `sqlite3.dll`.
- **A14-8 [assumed]** Import into vault mode (in-memory DB) is allowed and behaves
  like any write; the caller marks the store dirty so the normal save path seals it.

## 14.1 List rows: dark bars, no strip churn, whole-row wheel (§13.2 superseded)

1. [decided] **Scrollbars visible and dark, never stripped.** `_StripScrollbars`
   (`:418-426`) and `_EnsureBarsStripped` (`:428-430`) are deleted together with all
   four call sites (`:358`, `:884`, `:489`, `:1659`). No `SetWindowPos`
   bar-churn call remains — this is the flicker fix. The vertical scrollbar returns
   permanently on the ListView. Regression asserts invert: after every wheel /
   refresh / resize step the ListView style keeps `WS_VSCROLL`
   (`style & 0x00200000 != 0`).
2. [decided] **Dark theming.** At `_Build`, apply A14-2's documented dark theming to
   the ListView and both preview Edits. No new dependency, no owner-draw. A refused
   call is recorded in `docs/CHANGES.md` and left light; the owner live-verifies
   darkness.
3. [decided] **Horizontal bar.** Still never needed: the §12.3.5 column re-fit stays
   and is asserted at minimum and percentage sizes; only the strip enforcement is
   gone.
4. [decided] **Whole-row wheel.** `_WheelList`'s `dy` becomes
   `3 × item pitch` where the pitch is read from the control via `LVM_GETITEMSPACING`
   (0x1011) — never an assumed constant. Probe gate first (ROADMAP §27.A): hidden
   list, dark theme applied, assert `LVM_GETTOPINDEX` (0x1027) moves exactly +3 per
   down notch and −3 per up notch — the exact-multiple property is the headless proxy
   for the half-glyph mangle (drifting pitch leaves a partially clipped top row; an
   exact multiple cannot). If the property is unachievable with `LVM_SCROLL`, variant
   B (selection-based scrolling) is recorded in `docs/CHANGES.md` and ships; the same
   top-index assertions run against whichever variant is recorded.
5. [decided] Everything else from §13.2 that did not serve stripping — 3 rows per
   notch, pagination load at the last row, wheel-up at top index 0 as a no-op, the
   preview-pane wheel branch — is unchanged.

## 14.2 Universal monospace preview (§12.3.3 / §13.3.3 superseded)

1. [decided] **Both preview Edits use Consolas at the same size.** The prose Edit
   (`:351-353`, Segoe UI) and the mono Edit (`:354-355`, Consolas s10) both get
   `Consolas s<preview_font_size>` (default 14, range 10–28; the existing flow
   settings.ahk → settingsui → `clipboard.ahk:330-331` → `picker.ahk:432-443` clamp
   is unchanged). Segoe UI leaves the preview panes entirely; the size difference the
   owner saw ("rich text font size not" increased) disappears because there is one
   family and one size.
2. [decided] **No more auto-fit.** `_MonoFit` (`:512-559`) and `_ApplyMonoFit`
   (`:561-569`) are deleted; no candidate list, no advance-equality rule (the
   M-PV-MONO advance rule survives only as the t_picker_ui check it already is, if
   kept there). Wrap policy is unchanged: prose kinds wrap (`+Wrap`), code and table
   stay no-wrap (`−Wrap`); no-wrap overflow is scrollable via the now-visible dark
   scrollbar — §12.3.6's clipped-overflow consequence is replaced by this.
3. [decided] `SettingsUi.Info("preview_font_size")` hover text changes to:
   "Text size of both preview panes (monospace, 10–28). `Key: preview_font_size.`
   Applies at the next open." (replaces the §13.4 row).
4. [assumed per A14-1] List rows and the settings window keep their fonts.

## 14.3 Del deletes permanently — proof and discoverability only

1. [decided] **No reimplementation.** Del already removes the row permanently
   (`secure_delete = ON`, payload deleted, facts above). This slice adds proof and a
   status message only. No confirmation dialog (owner asked permanent; immediate
   stands).
2. [decided] **Discoverability.** After a successful `_DeleteSelected`, the status
   line shows "Item deleted permanently." until the next refresh repaints the counts
   line (A14-5).
3. [decided] **Search-box case (A14-4).** Del with focus in the search box remains
   swallowed (`:1434-1436` `!inSearch`); consistent with §11.6.2 item 4 (VK_DELETE is
   never a type-anywhere key). Del-anywhere-in-search would be a new owner decision.
4. [decided] **Headless proof.** A new test builds the hidden picker on a disposable
   temp DB with synthetic rows (one with a temp payload file), calls `_DeleteSelected`
   through the real path, and asserts: the list row is gone, the `items` row returns
   nothing on SELECT, the payload file is deleted (real `DeletePayload` semantics on
   temp paths), a `vault:`-shaped payload is delegated through `Picker.deletePayload`
   with the call recorded, and the status line is set. Real DB, vault and clipboard
   are never touched.

## 14.4 History import/export

1. [decided] **Home: the settings window** (`modules/settingsui.ahk`) gains an
   "Export…" / "Import…" button row (native `FileSelect` dialogs; export defaults to
   `clipboard-history-YYYYMMDD.db`, import filtered to `*.db`). No MsgBox — results
   and problems go to the existing inline status line.
2. [decided] **Format: plain SQLite, no new dependency**, built on the in-use
   `sqlite3.dll`:
   - **Export = `VACUUM INTO '<file>'`** on the live DB handle — an exact, atomic
     full snapshot (schema, items, FTS, everything), valid identically in plaintext
     mode (`history.db`) and vault mode (in-memory DB, fact `store.ahk:64`).
   - **Import = `ATTACH '<file>' AS xfer_src` + schema check +
     `INSERT OR IGNORE INTO items(<explicit columns>) SELECT <cols> FROM
     xfer_src.items` + `DETACH`.** Merge-only: existing rows are never deleted,
     updated or overwritten; the `fingerprint` UNIQUE constraint (`database.ahk:197`)
     silently dedupes. Counts: imported = `sqlite3_changes` delta, skipped =
     source rows − imported; shown inline as "Imported N, skipped M."
3. [decided] **Schema guard.** Before inserting, `PRAGMA xfer_src.table_info(items)`
   must match the live items column set; mismatch refuses with the inline line
   "File is not a compatible clipboard history export." and writes nothing.
4. [decided] **Post-import sealing.** The caller marks the store dirty (existing
   seam) after a successful import so vault-mode rows are sealed on the normal save;
   plaintext mode needs nothing extra.
5. [decided] **Seams (frozen before any lane starts).**
   `SettingsUi.AttachFilePicker(fn)` — the dialog is injectable, so no headless test
   can open one; `SettingsUi.AttachTransfer(exportFn, importFn)` — settingsui never
   touches SQLite, it only passes the chosen path to the injected closures; the
   product closure (clipboard.ahk) calls the new module and marks dirty.
6. [decided] **New module `modules/transfer.ahk`** with
   `Transfer.Export(handle, file)` → `{ok, count, reason}` and
   `Transfer.Import(handle, file)` → `{ok, imported, skipped, reason}`. It uses the
   existing SQLite wrapper's Exec/Query seam only; no second connection to the live
   DB; the live file may be attached read-only as the import source. Tests use only
   disposable temp DBs.
7. [decided] **Privacy note.** The buttons' hover info states that the export file is
   an unencrypted copy of the whole history (A14-6). `VACUUM INTO` copies the whole
   live DB image, meaning-derived tables included; they are not separated out.
8. [decided] Guard: if no store is open when a button is clicked, refuse inline
   ("No open history.") — never a crash.

## 14.5 Logic, conflicts, and a simulated pass

State model: the picker's scroll state is a whole-row offset (top index × exact
pitch); the preview has one font state (`preview_font_size`) for both panes; delete
is a one-way permanent transition with no confirm state; transfer is a modal-free
dialog → SQL → inline-status sequence with no partial import (single INSERT
statement in one transaction).

Conflict rules (what wins):
1. Bars: visible + dark outranks every prior hiding rule; no code path may strip
   (source-scan assertion). The §12.3.5 column re-fit stays as the only horizontal-
   bar guarantee.
2. Wheel: the control's own pitch outranks any assumed constant; if exact-multiple
   scrolling is impossible, the recorded variant (A: `LVM_SCROLL`, B: selection)
   ships and the same top-index assertions apply.
3. Preview: one family + one size outranks auto-fit; code/table stay no-wrap even
   when overflowing (the dark scrollbar handles overflow).
4. Delete: search-box focus outranks deletion; permanence outranks confirmation.
5. Import: merge-only outranks everything — `INSERT OR IGNORE` never `UPDATE`s or
   `DELETE`s; a schema mismatch refuses the whole file rather than partially
   importing.
6. Status line: a transient post-action message outranks the counts line until the
   next `_Refresh`.

Simulated sequence: owner opens the picker, wheels down — the dark vertical bar is
visible, the top index moves exactly 3 rows per notch, no half-glyph rows remain
after scrolling stops; selecting a code item shows the same Consolas s14 in both
panes; Del removes the row permanently and the status line reads "Item deleted
permanently."; the owner opens settings, clicks Export…, chooses a scratch file —
status shows "Exported N items to <file>."; later on the same machine they click
Import…, pick that file — overlapping fingerprints are skipped, new rows appear,
status shows "Imported X, skipped Y."; restart shows the imported items. If the
owner wheels over the list and any bar flashes or disappears, that is a regression
against rule 1 and the slice fails.

## 14.6 Decomposition (one owner per file)

| # | Lane | File | Owner scope | Depends |
|---|---|---|---|---|
| 1 | A | `modules/picker.ahk` | dark theming, delete `_StripScrollbars`/`_EnsureBarsStripped` + call sites, wheel pitch via `LVM_GETITEMSPACING` (variant A/B per probe), both preview Edits Consolas s<preview_font_size>, delete `_MonoFit`/`_ApplyMonoFit`, post-delete status line. Probe gate runs first. | none |
| 2 | A | `tests/t_picker_wheel.ahk` (MOD) | exact +3/−3 top-index per notch via recorded variant; pagination/no-op/preview regressions kept | 1 |
| 3 | A | `tests/t_picker_bars.ahk` (MOD) | inverted assertions: `WS_VSCROLL` present after every step; no strip churn (source scan); column re-fit still no H-overflow | 1 |
| 4 | A | `tests/t_picker_ui.ahk` (MOD) | preview font assertions → both panes Consolas s<preview_font_size>; existing green assertions kept | 1 |
| 5 | A | `tests/t_picker_delete.ahk` (NEW) | §14.3 item 4 proof on a temp DB | 1 |
| 6 | B | `modules/transfer.ahk` (NEW) | `Transfer.Export` / `Transfer.Import` per §14.4 item 6, schema guard, temp files only | none |
| 7 | B | `tests/t_transfer.ahk` (NEW) | §27.B checklist | 6 |
| 8 | C | `modules/settingsui.ahk` | Export/Import buttons + hover info (incl. unencrypted warning + new `preview_font_size` text), `AttachFilePicker`/`AttachTransfer` seams, inline status results | §14.4 contract (not lane B's code) |
| 9 | C | `tests/t_settings_ui.ahk` (MOD) | §27.C checklist; existing green assertions kept | 8 |
| 10 | D | `clipboard.ahk` | wire `AttachTransfer`/`AttachFilePicker` closures → Transfer + store-dirty marking; "No open history." guard; nothing else | 1 + 6 + 8 |
| 11 | D | regression + commit | full suite `ALL_PASS`, local commit, owner restart | 10 |

Lanes A, B, C share no file and run in parallel once the §14.4 seam (item 5) is
accepted; lane D runs last.

## 14.7 Out of scope (this slice)

- Changing list row fonts, heights or layout (52-px single-line rows stay per
  §13.1); any owner-draw or custom-drawn rows.
- A RichEdit/RTF/HTML preview path (none exists; previews stay plain-text Edits).
- JSON/CSV export, selective export (chosen rows/kinds), scheduled or automatic
  backups, exporting meaning vectors separately.
- A confirmation dialog for Del; Del-anywhere-while-searching; any change to
  `cards.ahk`, `database.ahk`, `store_wiring.ahk`, `capture.ahk`, `recall.ahk`,
  `richpaste.ahk`, `format.ahk`, `settings.ahk` (preview_font_size already exists),
  or `tests/run_tests.ps1`.
- New dependencies of any kind (dark theming uses system DLLs; transfer uses the
  in-use `sqlite3.dll`).
- Tests touching the real clipboard, the real vault, `history.db`, or the running
  app; the freeze investigation (§11.8, stays OPEN); per-monitor DPI.

## 15. Settings work (supersedes 13.4 rows keys)

*(This section records the owner's slice-15 settings decisions verbatim. The
subsections listed below were received in full; any subsection absent here is
still pending and must NOT be invented — see the blocked-verdict report.)*

### 15.1 Settings window rows, labels, info, hover (modules/settings.ahk, modules/settingsui.ahk)
- `[decided, amended by §16]` Settings.defaults: REMOVE `row_lines`; ADD `row_gap`, 0
  (range `-30..40`, §15.4), same position in the map (still 18 keys).
- `[decided]` Label changes: `search_prefix_kb` → "Search Depth (KB)";
  `image_note_mb` → "Image Note Size (MB)". New key `row_gap` labelled "Row Gap".
- `[decided]` Labels/Info/hover refreshed to match; all other keys unchanged
  (§15.5/§15.7/§15.8 add the technical context for the affected keys' Info text).

### 15.5 Search Depth real searchable depth (modules/database.ahk, modules/cards.ahk)
- `[decided]` First N KB (N = value × 1024 chars, default 100 KB) of an item is
  searchable; `items.prefix` holds that slice.
- `[decided]` `SQLiteTest.searchPrefixChars := 102400`; `ConfigureSearchPrefix(kb)`
  sets `Max(1024, kb*1024)`; `CreateSchema(searchPrefixKb := 0)` configures only
  when the arg > 0.
- `[decided]` `InsertText`/`InsertTextWithStmt` compute
  `prefix := SubStr(text, 1, SQLiteTest.searchPrefixChars)`.
- `[decided]` FTS triggers index `prefix` instead of `text_content` (items_ai
  inserts `new.prefix`; items_ad deletes `old.prefix`; items_au deletes
  `old.prefix` then inserts `new.prefix`).
- `[decided]` `CreateSchema` drops + recreates the 3 triggers on every call, so
  existing DBs migrate (table/FTS shape unchanged).
- `[decided]` `EnsureSchema`'s unconditional
  `INSERT INTO items_fts(items_fts) VALUES('rebuild')` is REPLACED by new
  `SQLiteTest.SyncSearchPrefixes()`: extend `items.prefix =
  substr(text_content,1,N)` where text_content non-empty and prefix shorter than
  `min(length(text_content),N)`; truncate `prefix = substr(prefix,1,N)` where
  longer; for rows changed, rebuild the index from prefix:
  `INSERT INTO items_fts(items_fts) VALUES('delete-all')` then
  `INSERT INTO items_fts(rowid, text_content) SELECT id, IFNULL(prefix,'') FROM items`.
- `[decided]` `LikeScan` matches `prefix`; `SearchForString` keeps `text_content`
  (retention) plus the FTS check.
- `[superseded 2026-12-27, §17: `_SimilarRanked` is removed]` Trigram similarity ranking (`Cards._SimilarRanked`) folds
  `row["prefix"]` instead of `row["text_content"]`.
- `[decided]` `Transfer.Import` runs `SyncSearchPrefixes` on success (changed 0).
- `[decided]` Changing `search_prefix_kb` in settings → `ConfigureSearchPrefix` +
  `SyncSearchPrefixes`.
- `[decided]` Big-text file rows: prefix was computed at save time (text_content
  empty) — i.e. file-backed rows keep their computed prefix so they stay
  searchable from the stored slice.

### 15.6 Big Text Size + Text Folder (modules/product.ahk, modules/store_wiring.ahk, modules/cards.ahk, modules/recall.ahk, modules/picker.ahk, modules/transfer.ahk)
- `[decided]` Capture-time, plaintext (non-vault) mode only, when `big_text_kb`
  > 0 and `StrLen(text)` > `big_text_kb*1024`: detect kind, compute fingerprint,
  write the text file into `text_folder` (relative paths resolve from
  `A_ScriptDir`; `DirCreate` as needed; name `<yyyyMMdd_HHmmss>_<pid>.txt`,
  UTF-8 no BOM), then `Cards.Add(..., {fp, asFile:true, path:file})`.
- `[decided]` `InsertText` asFile stores `text_content` and prefix
  `SubStr(text,1,searchPrefixChars)` and `path = file`.
- `[decided]` If `Cards.Add` status != "inserted" (duplicate), the just-written
  file is deleted.
- `[decided]` If the file write fails, the text is stored in the DB normally
  (capture is never lost).
- `[decided]` Vault mode: splitting disabled — big text never goes to plaintext
  beside the vault.
- `[decided]` `big_text_kb = 0` is off.
- `[decided]` Reading: `Cards.Full` adds `path` to its SELECT; new
  `Cards.ItemText(row)` returns the file content (`FileRead` UTF-8 when path
  non-empty and `FileExist`) else `text_content`; `Recall.Decide`/`Payload` and
  `Picker._OnFocus` preview and richpaste/copy paths use `Cards.ItemText`.
- `[decided]` Meaning indexer keeps reading `text_content` (file rows are not
  meaning-indexed — stated as an honest limit, not hidden).
- `[decided]` Delete leaves the file on disk (same rule as images).
- `[decided]` Export: after the VACUUM INTO part, `ATTACH` the part as
  `xfer_dst`, `DROP TRIGGER IF EXISTS xfer_dst.items_ai/items_ad/items_au`,
  for rows with `path != ''` and `kind != 'image'` where `FileExist(path)`:
  read UTF-8 and `UPDATE xfer_dst.items SET text_content = ?, path = '' WHERE
  id = ?`; `DETACH`. Any failure deletes the part file and returns the existing
  "Export failed..." `{ok:false}`.
- `[decided]` Import unchanged (rows arrive inline); imported big text stays in
  the DB (not re-filed). Transfer schema/column list unchanged.

### 15.7 Duplicate Guard (modules/capture.ahk)
- `[decided]` Statics `guardSeconds := 0`, `lastText := ""`, `lastQpc := 0`;
  `Capture.ConfigureGuard(seconds)`.
- `[decided]` Pure, testable pair: `Capture._GuardSkips(text, qpcUs)` (true when
  `guardSeconds > 0 && text = lastText && lastQpc != 0 && (qpcUs - lastQpc) <
  guardSeconds*1000000`) and `Capture._GuardRemember(text, qpcUs)`.
- `[decided]` `ProcessJob` text branch: before `StoreCapturedText`, if
  `_GuardSkips(textContent, job.qpc)` then
  `flags.Push("capture_skipped_duplicate_guard")` and skip storing; else store,
  then `_GuardRemember`.
- `[decided]` Text events only (images unaffected).
- `[decided]` Default exported settings value 1 s; tests call
  `ConfigureGuard` explicitly.

### 15.8 Ignore Apps (modules/capture.ahk)
- `[decided]` Static ignore list; `Capture.ConfigureIgnoreApps(spec)` splits on
  commas, semicolons, pipes and whitespace (trim, drop empty, lowercase).
- `[decided]` Pure `Capture.IsIgnoredApp(procName)`: compare normalized —
  `n := lower(proc)` matches entry `e` when `n = e`, or `n = e . ".exe"`, or
  strip(".exe") equal.
- `[decided]` `ProcessJob`: move the clipboard-owner / foreground process-name
  lookups BEFORE storing (values still used in the log row); if owner or
  foreground matches the ignore list, skip text AND image storing and
  `flags.Push("capture_skipped_ignored_app")`, but still log. Empty or failed
  names are never ignored.
- `[decided]` Applied at startup and on settings save (default "Photoshop.exe").

### 15.9 Hide From Capture (modules/picker.ahk)
- `[decided]` Static `hideFromCapture := false`;
  `Picker.ConfigureHideFromCapture(flag)`.
- `[decided]` In `Open`, after the window exists/showed, call
  `DllCall("user32\SetWindowDisplayAffinity", "Ptr", Picker.gui.Hwnd, "UInt",
  flag ? 0x11 : 0)` (WDA_EXCLUDEFROMCAPTURE / WDA_NONE).
- `[decided]` Helper `Picker._ApplyCaptureAffinity(hwnd)` returns the DllCall
  result.
- `[decided]` The settings window itself is unaffected; the flag applies at the
  picker's next open.

### 15.2 Rows Shown First -> picker page size (modules/picker.ahk)
- `[decided]` Static `ConfigurePageSize(n)` clamps `1..2000` and sets `Picker.pageSize` (was hardcoded 100).
- `[decided]` Changing it refreshes the list when the window is visible; status `"N of M shown"` then reflects the live page size; scrolling still loads the next page.

### 15.3 Preview Lines -> preview limit (modules/picker.ahk)
- `[decided]` Static `previewLines := 30` + `ConfigurePreviewLines(n)` clamps `5..500`.
- `[decided]` `_OnFocus` calls `Fmt.Preview(full, text, Picker.previewLines)` instead of literal `30`; next selection reflects it.

### 15.4 Row Gap + row_lines removal (modules/picker.ahk, modules/thumbs.ahk)
- `[decided]` `row_lines` is REMOVED from `Settings.defaults`, `Label` and `Info` (an existing `row_lines = 2` line in `settings.ini` stays as an unknown key and is preserved by `Save`; no dead label).
- `[decided, amended by §16]` New `row_gap` px **`-30..40`** default `0` (owner 2026-12-23: "Keep 52 px base, allow negative"): picker static `rowGap := 0`, `ConfigureRowGap(px)` clamps to `-30..40`; row height = `Max(22, 52 + row_gap)` — 52 px base, 22 px comctl32 ImageList minimum floor (the range floor and the floor coincide: gap −30 → 22 px).
- `[decided, amended by §16]` Row height is driven by an **empty** row-height ImageList: destroy the old list, create `ImageList(1, Max(22, 52+gap), 0x20, 0, 0)` — width 1, **no images, no placeholder slot**, no `thumbCache`/`slotOwner`/`thumbSlot` state — `SetImageList`, then `Picker._Refresh(true)` when the GUI exists. List rows carry no image and no placeholder icon.
- `[decided]` `Thumb.Letterbox` keeps optional 5th param `cellH := 0` (default `= cell`): bitmap `cell x cellH`, background fill rect `cell x cellH`, image centred vertically `oy := (cellH - fit.h)//2`. **(No picker caller after §16; the seam stays for `tests/t_thumbs.ahk` and any future caller.)**
- `[decided, amended by §16]` Literal `"ImageList_Create"` must remain in `picker.ahk` source (the `"52"` literal requirement is superseded by `Max(22, 52 + row_gap)`). Live apply on settings save when the picker window exists.

### 15.10 Start With Windows (NEW modules/startup.ahk, class Startup; included by clipboard.ahk and tests; no top-level effects)
- `[decided]` Statics `RunKey := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"`, `ValueName := "ClipboardHistory"`.
- `[decided]` `CommandLine()` = quoted `'"' A_AhkPath '" "' A_ScriptFullPath '"'` (or just quoted `A_ScriptFullPath` when `A_AhkPath` empty).
- `[decided]` `IsEnabled(key := "", name := "")` via `RegRead` in `try/catch`.
- `[decided]` `Apply(enabled, key := "", name := "")`: enabled writes `REG_SZ` only when the stored value differs from `CommandLine`; disabled deletes only when present; both catch and return success bool.
- `[decided]` `clipboard.ahk` calls `Startup.Apply(flag)` at startup and on settings save (idempotent). Tests use a throwaway HKCU subkey, never `RunKey`.

### 15.11 Wiring hub (clipboard.ahk)
- `[decided]` New closure `ApplySettingsToRuntime()` with a `lastApplied := Map()` diff cache over `load.values`; call after `load := Settings.Load(settingsPath)` (before DB open so `SQLiteTest.ConfigureSearchPrefix(search_prefix_kb)` precedes `Cards.EnsureSchema`) and again from `ClearSettingsFlag()` (settings window closed: save or cancel).
- `[decided]` Applies changed keys: `SQLiteTest.ConfigureSearchPrefix(search_prefix_kb)` [+ `SQLiteTest.SyncSearchPrefixes()` when changed and DB open]; `Picker.ConfigurePageSize(first_rows)`; `Picker.ConfigurePreviewLines(preview_lines)`; `Picker.ConfigureRowGap(row_gap)`; `Picker.ConfigureHideFromCapture(hide_from_capture)`; `Capture.ConfigureGuard(duplicate_guard_seconds)`; `Capture.ConfigureIgnoreApps(ignore_apps)`; `Startup.Apply(start_with_windows)`.
- `[decided]` If picker GUI exists and is visible after a change to `first_rows`/`preview_lines` -> `Picker._Refresh(true)` (`row_gap` rebuild refreshes itself).

### 15.12 Honest limits
- `[decided]` `row_lines` removed (multi-line rows would need an owner-drawn ListView, not built).
- `[decided]` Meaning/embedding index does not read file-stored big text (`text_content` is empty there).
- `[decided]` Big-text and image files stay on disk after Delete.
- `[decided]` Exported big text is inlined and imported inline rows stay in the DB, not re-filed.
- `[decided]` Duplicate guard covers text events only.
- `[decided]` Search depth for file-stored big text stays at the depth saved.
- `[decided]` Ignore check uses clipboard owner or foreground process name.

### 15.13 Test plan
- `[decided]` Update `tests/t_settings_ui.ahk`: label list/renames `Image Note Size (MB)`, `Search Depth (KB)`, `Row Gap` replaces `Lines Per Row`; row count stays `18`; no overlapping rects; hover at label area maps to row info; repeated move within same row keeps `_tooltipShown` true and `_hoverShows` unchanged; moving to another row increments `_hoverShows`; moving off clears.
- `[decided, amended by §16]` Update `tests/t_settings.ahk`: new range validations (`row_gap` `-30..40`, refusals at −31/41), `row_gap` default `0`, `row_lines` unknown key preserved.
- `[decided]` NEW tests: `t_wire_picker.ahk` (`pageSize` from `first_rows`, `preview_lines` marker `"... +N more lines"`, `row_gap` item-rect heights `52` (gap 0) / `62` (gap +10) / `22` (gap −30, floor),
    range clamps `row_gap` −30..40, `hide_from_capture` affinity); `t_wire_search.ahk` (depth found/not-found beyond limit, extend after increase, truncate after decrease, big-text save/read/duplicate-no-orphan/save-failure falls back to DB/export-inline -> import roundtrip text intact); `t_wire_capture.ahk` (ignore-apps separators + `.exe`-optional matching + empty ignored never, guard skip/remember/expire/off); `t_wire_startup.ahk` (temp HKCU subkey `Apply`/`IsEnabled`/`CommandLine` + cleanup).
- `[decided]` Gates: `tests\run_tests.ps1` stays `ALL_PASS`; new tests via `tools\run_one_test.ps1 <name>`.

---

# 16. Slice 16 — images in every tab, no in-row thumbnails, wrapped hover panel, negative row gap (2026-12-23)

Owner quotes (verbatim, 2026-12-23):
- "info popup box not aligned and it's single infinitely expanding line I assume. empty rectangle shape I point left arrow on main window, what that ? 0 value line/row gap too wide."
- "Images not shown in "all" tab or any other tab other than Images tab… Also mini preview box doesn't even work on images tab… Big Preview pane on right stays. Remove those mini preview boxes in my opinion"
- Row Gap → "Keep 52 px base, allow negative"; Hover box → "Wrapped box beside row".

## 16.0 Supersession ledger

| Superseded text | Replaced by |
|---|---|
| §11 A5, A7(a), A8, "Thumbnails" paragraph, `_RefreshInner` step 2, §11.2 simulation | Rule 16.1-4: rows are text-only, preview pane is the only picture display |
| §11.1 accent preview frame (`picFrame`) | Picture fills the pane directly (already removed in code) |
| §12.3.4 52×52 thumbnail cell + placeholder | Empty row-height ImageList (16.1-3) |
| §13.0.1 / §13.1-6 single-line `ToolTip` hover | Wrapped borderless panel beside the row (16.1-1, already shipped) |
| §15.4 `row_gap` 0–40, placeholder-slot rebuild | `row_gap` `-30..40`, empty-list rebuild (16.1-2, already shipped) |
| §0 A5 meaning pool excludes images | **Unchanged** — meaning search stays text-only; only keyword/browse paths change |

## 16.1 Decided rules

1. **[decided] Settings hover info = wrapped panel beside row.** A borderless Gui
   built on first hover: fixed wrap width `_HoverW := 420`, placed beside the pointer,
   flipped left/up and clamped to the monitor work area, height measured by DrawTextW
   `DT_WORDBREAK|DT_CALCRECT`. Never a single-line ToolTip. (Shipped in
   `modules/settingsui.ahk`; the spec records it because the owner's misalignment
   complaint was against the earlier single-line box this replaces.)
2. **[decided] Row gap.** `row_gap` is an integer in **`-30..40`**, default `0`
   (owner: "Keep 52 px base, allow negative"). Row height = **`Max(22, 52 + row_gap)`**:
   52 px base, 22 px is comctl32's own minimum ImageList cell height floor. The range
   floor and the mechanism floor coincide at gap −30 → 22 px. Validation refuses
   outside the range with a problem line and keeps the default.
3. **[decided] Empty row-height ImageList.** The picker attaches an ImageList created
   with width 1 and height `Max(22, 52 + row_gap)`, holding **no images**: no
   thumbnails, no placeholder bitmap, no slot state (`thumbCache`/`slotOwner`/
   `thumbSlot` removed). Its only job is to size ListView rows. **List rows carry no
   image and no placeholder icon** — the "empty rectangle" the owner pointed at was
   the never-rendered placeholder/thumbnail slot, and it is gone.
4. **[decided] No in-row mini previews.** The right-hand big preview pane is the only
   picture display in the picker; §11.1's preview-pane rules (aspect-fit fill, corrupt
   → `"[Image preview unavailable: <reason>]"`, no loader → text preview, pane cache
   bounds) stand unchanged. `ThumbCache`/`Thumb.Letterbox` remain in
   `modules/thumbs.ahk` as generic tested utilities (`tests/t_thumbs.ahk` stays
   unchanged) with no picker caller.
5. **[decided] Image rows appear in the All tab and in every keyword path.** Per path:
   - `_Where` kind `"all"` / `""` (exact search and default browse): **must include**
     image rows — drop `kind != 'image'`.
   - Vague (`PageVague` / `SearchCountVague`): **must include** image rows in the
     candidate set — drop the `kind IN ('text','link','code','table','web','list')`
     restriction for images (an image row simply has no text to match; it is never
     force-ranked in).
   - Similar (`PageSimilar` / `SearchCountSimilar`): **must include** image rows,
     same reasoning.
   - Per-kind tabs are unchanged: Images = image kind only; text-kind tabs never
     show images.
   - **All tab count = plain total** item count including images — `Picker._SetTabTitles`
     computes All as `total`, no image subtraction; every `SearchCount*` path must
     agree with its `Page*` sibling or the tab count lies.
   - Meaning search is unchanged: images are never meaning candidates (§0 A5,
     D47); the kind=image meaning notice stays.
6. **[decided] What an image row shows.** Kind label + the existing metadata text
   (source/size), exactly like today; only the icon and the tab membership change.

## 16.2 Conflict rules and simulation

- Where §11/§12/§15 text above disagrees with §16, **§16 wins**.
- The `Max(22, …)` floor outranks the setting: any `row_gap` value below −30 is
  refused by validation, and even a forced value can never render rows below 22 px.
- Simulation (mixed DB: 3 text, 1 code, 2 image rows): All tab shows **6** rows and
  the count `6` (today: 4). Images tab shows `2`. Typing an exact query that matches
  a text row returns it and can also return image rows when their source app/title
  matches; an image row with no matching metadata simply does not match — identical
  to a non-matching text row. Hovering a settings row shows a wrapped 420-px panel
  beside the pointer, clamped on screen. `row_gap = -10` yields 42-px rows; `-30`
  yields 22 px. Selecting an image row shows the fitted picture in the big preview
  pane; the row itself is text-only. No path writes any image to disk.

## 16.3 Decomposition (one owner per file; slice plan in docs/ROADMAP.md §29)

1. `modules/cards.ahk` — remove image exclusions from `_Where` all/"" and from the
   vague/similar allowlists; keep per-kind tabs and meaning exclusion unchanged.
2. `modules/picker.ahk` — remove all in-row thumbnail wiring; empty row-height
   ImageList; All tab count = plain total in `_SetTabTitles`.
3. Test files (each its own task, depends on 1 or 2): `t_cards`, `t_picker_vague`,
   `t_picker_similar`, `t_search_vague`, `t_search_similar`, `t_picker_ui`,
   `t_picker_images`, `t_picker_bars`, `t_wire_picker`, `t_settings`,
   `t_settings_ui`. `t_thumbs` stays untouched.

## 16.4 Out of scope (this slice)

Meaning-search image policy; text-kind tabs gaining images; preview-pane changes
beyond the already-removed frame; the OS-viewer full-size flow; capture, storage and
paste paths.

## 17. Word search default (2026-12-27, user bug report)

Source: owner, verbatim: "Search function searches letters not words. I search word
"burn". Result show where "-urn" found. I want *burn*. So -burn, burn-, burn*, burn!
burn.., -*burn!; should be accepted but not things like b, u, r, n or combination of
those letters. Search not practical currently." Owner chose the option "every typed
word must appear as a whole word". Supersedes §1 item 2, §11.1 "Preserved exactly",
§15.5 trigram note, §16.1-5 Similar bullet, §5 status text for typo mode, §7 step 4
"Typo remains" sentence. Where this section and those disagree, this section wins.

### 17.0 Assumptions (reject in one pass if wrong)

- **[assumed A17-1] Metadata is also whole-word.** `source_app`/`source_title` are
  matched by whole token, not substring: "urn" must not match app "Turnip"; "burn"
  matches app "Burn Notes" but not "Burnt". Same rule in default and Any-word modes.
- **[assumed A17-2] Metadata case folding is ASCII only** (SQLite `lower()`). Text
  content keeps full Unicode folding via FTS unicode61. Non-ASCII app titles may differ
  in case-insensitive matching; the owner is told this, not silently accepted.
- **[assumed A17-3] No stemming.** "burn" does not match "burning", "burnt", "burns".
- **[assumed A17-4] Token boundary = any non-alphanumeric character** (FTS unicode61
  rule). `_` counts as a separator: "burn_out" contains whole words burn and out.
- **[assumed A17-5] Whole-phrase `_Where` is NOT used for multi-word.** Words match in
  any order and need not be adjacent. Quoting punctuation inside one typed token
  (e.g. "bug-report", "src/app.ahk") keeps today's adjacency for that token (t_cards
  204-211 stay green).
- **[assumed A17-6] Empty query lists everything; a punctuation-only query matches
  nothing** (unchanged, t_cards 211).
- **[decided] Typo/trigram mode is removed, not parked.** No "similar" code, flag, or
  test remains.

### 17.1 Rules

1. Picker has exactly ONE search checkbox: `Any-word search`, unchecked on every
   launch, no persisted setting. No other mode control exists.
2. Default (unchecked): split the trimmed query on whitespace. An item matches iff
   EVERY typed word occurs as a whole token in `text_content` (FTS) OR, per word, in
   the metadata token set of `source_app`+`source_title` (A17-1). Order is free.
3. Any-word (checked): an item matches iff ANY typed word matches as a whole token
   (same per-word test as rule 2). Rank by number of distinct matched words, descending,
   then the existing pinned/time/id order (`_WhereVague` score already does this).
4. Forbidden in every picker keyword path: substring, infix, subsequence, and trigram
   matching. A row containing only "-urn", "b u r n" or scattered letters never matches
   "burn".
5. Prefix truncation unchanged: only the first `search_prefix_kb` KB of text is
   FTS-searchable; metadata is always searchable.
6. Images: §16.1-5 holds (images in All; matched only through metadata). Meaning
   search unchanged (§0 A5).
7. Status text: no typo wording remains. Exact/any-word labels otherwise unchanged.

### 17.2 Implementation decisions (recommended, decided here)

- **Default path = existing exact `Cards._Where` / `Cards.Page` / `Cards.SearchCount`.**
  Correction to the 2026-12-27 brief: `SanitizeFTS5` (database.ahk:387-398) does NOT
  quote the whole needle as one phrase. It quotes each whitespace token separately, so
  the FTS part is already an AND of every word, any order. The only defect in
  `_Where` is the metadata branch: `LIKE '%word%'` is substring, which violates rule 4.
  Fixing that one branch (A17-1) is cheaper and leaner than a new per-word SQL builder.
- **Any-word path = existing `Cards._WhereVague` / `PageVague` / `SearchCountVague`**,
  with the same metadata fix.
- **Remove the similar API:** delete `Cards.PageSimilar`, `Cards.SearchCountSimilar`,
  `Cards._SimilarPool`, `Cards._SimilarRanked` and their trigram/IDF helpers
  (cards.ahk ~205-374; confirm exact bounds by reading before cutting). Picker is the
  only production caller (verified: picker.ahk:820, :835). Keeping them as dead API
  would keep the exact code that produced the "-urn" hit one edit away from being
  re-wired.
- **Metadata whole-token test (A17-1):** build one padded normalised string in SQL,
  `' ' || lower(IFNULL(source_app,'') || ' ' || IFNULL(source_title,'')) || ' '`, with
  every separator in the constant set below replaced by a space (nested `replace()`).
  Each typed word is normalised with the same set in AHK and tested with
  `instr(padded, ' ' || word || ' ') > 0`. Separator set (one constant, shared by SQL
  builder and tests): space, tab, `- _ . , : ; ! ? * ( ) [ ] { } " ' / \ @ # & + = | < > ~`.
  Characters outside the set that are not letters/digits are not covered by this list;
  the coder must test each set member once.
- **Test files:** `t_search_similar.ahk` and `t_measure_similar.ahk` are deleted.
  `t_picker_similar.ahk` keeps its filename (roadmap and runner reference it) and is
  rewritten to test the whole-word default and the Any-word checkbox. `t_first_run.ahk:100`
  and `t_picker_vague.ahk:81,108,109` switch from `SearchCountSimilar` to
  `Cards.SearchCount`. Runner (`tests\run_tests.ps1`) is edited only if it names a deleted
  file; that edit needs orchestrator approval first (A10 keeps the runner untouched).

### 17.3 Logic simulation (realistic sequence)

Disposable DB: A text "-burn"; B text "b u r n"; C text "-urn"; D text "burning";
E text "x" with source_app "Turnip"; F text "burn* report!".

1. Open picker, box empty, checkbox unchecked (default). Type "burn": FTS hits A, F;
   B, C, D, E do not match. Result {A, F}. Count = page length.
2. Type "burn report": default requires both words. F matches (both whole tokens);
   A does not. Result {F}.
3. Tick Any-word: "burn report" matches A, F (burn) and any row with "report"; ranked
   F first (2 words), then A (1 word).
4. Type "urn" with checkbox unchecked: C matches (whole token "urn"); E does not, since
   "Turnip" is not token "urn" (A17-1).
5. Clear query: all rows listed (A17-6).

Contradiction found: §1 item 2 and §5/§11.1 said typo search keeps "current ranking",
which is the cause of step 1's bug under the old default. Resolved by this section,
which supersedes them. The brief's claim that SanitizeFTS5 makes one phrase was
checked against the code and is false (see 17.2); it changes the fix to a single branch.

### 17.4 Out of scope

Stemming or fuzzy matching of any kind; meaning search changes; kind/time filters;
capture, storage, paste paths; FTS prefix length; the window suite (`t_store_picker`)
is not run without owner go.

## 18. Partial and plural word search; one search mode (2026-12-27, owner)

Source: owner, verbatim: "time plurals doesn't work. "heretic" no results but "heretics"
multiple... just one example probably partial words superseded others won't show in results.
For "heretics" he, her, here, heret, hereti, heretic, heretics; should show results. I don't
want randomized though. Such search involving letters i,t,r should NOT just show heretics
result. "Any-word search" toggle do in app? Why do we options?" Owner chose (question tool):
one search, partial words, no checkbox.

Supersedes: §17.0 A17-3 (no stemming); §17.1 rules 1, 3, 4 (checkbox, Any-word, substring
ban for words); §17.2 "Any-word path" and "Test files" bullets; §17.3 step 1 (`burn` now also
matches "burning") and steps 3-4; the "Any-word search" mentions in §1 item 2, the theme
paragraph and the "Preserved exactly" paragraph. Where §18 and those disagree, §18 wins.

### 18.0 Assumptions (reject in one pass if wrong)

- **[assumed A18-1] Minimum partial length 2.** A typed word of 1 character matches whole
  tokens only ("h" matches a token "h", never "heretic"). A typed word of 2+ characters
  also matches any token that starts with it ("he" matches "heretic").
- **[assumed A18-2] Plural stem = drop one final "s".** Applied to the normalised typed word
  `nw` when: last char is "s", length(nw) >= 4, and nw does not end "ss", "us" or "is".
  Result is `base`. "heretics" -> "heretic"; unchanged: "bus", "this", "glass", "status",
  "analysis", "is".
- **[assumed A18-3] Partial = prefix only.** A token matches a typed word when the token
  starts with `base` (or equals `nw`). Never substring, never mid-token, never subsequence,
  never fuzzy/trigram. "urn" does not match "Turnip"; "itr" does not match "heretics".
- **[assumed A18-4] Multi-token words.** Punctuation inside one typed word splits it into
  tokens that must be adjacent (as today, A17-5). Separate typed words are AND-ed, any order,
  not adjacent (§17.1 rule 2 kept).
- **[assumed A18-5] Punctuation-only typed word** (e.g. "-", "()", ":") matches nothing
  (t_cards 211 kept).
- **[assumed A18-6] Metadata** (`source_app`, `source_title`) uses the same rule: exact token
  or token prefix, same length and plural rules. ASCII-only case folding (A17-2).
- **[decided] One search.** Any-word mode, its checkbox, `Picker.vague` and the OR API
  (`SearchCountVague`, `PageVague`, `_WhereVague`) are deleted. No replacement mode.
- **[assumed A18-7] Ties:** newest first, then id, as today. Pinned sorts after the exact
  count (18.2), so a pinned partial row is below an unpinned exact row.
- **[assumed A18-8] No schema change.** FTS5 prefix queries (`"base"*`) work on the existing
  `items_fts` table without a prefix index. `search_prefix_kb` truncation unchanged.
- Out of scope: highlighting, stemming beyond the one-"s" rule, synonyms, typo tolerance,
  relevance scoring beyond exact count, FTS schema or tokenizer change, window suite run.

### 18.1 Matching rule (per typed word w)

1. Normalise: `nw` = lowercase(w) with every §17.2 separator replaced by a space, runs of
   spaces collapsed, trimmed. If nw = "": the word matches nothing.
2. `base` = plural stem per A18-2, else nw. `partial` allowed iff length(base) >= 2.
3. Per item, with `P` = the padded metadata string of §17.2 (`' ' || normalised || ' '`):
   - `exact(w)`  = FTS MATCH `"nw"` on text_content  OR  `instr(P, ' ' || nw || ' ') > 0`
   - `prefix(w)` = if partial: FTS MATCH `"base"*` on text_content  OR  `instr(P, ' ' || base) > 0`;
     else prefix(w) = exact(w).
4. An item matches iff `prefix(w)` is true for EVERY distinct typed word. `exact(w)` is used
   for ranking only. exact(w) implies prefix(w) (nw starts with base).
5. Checks: "heret" -> prefix of heretic/heretics; "heretics" -> exact heretics, prefix
   (stem) heretic; "itr" and "i t r" -> no token starts with "itr"/"i"+"t"+"r" as one word,
   so nothing; "urn" -> "-urn" yes (exact token), "Turnip" no.
6. FTS note: `"base"*` with a multi-token base prefixes only its last token; adjacency of the
   earlier tokens is kept (same as today's phrase handling).

### 18.2 Ordering (deterministic, no scoring beyond exact count)

- `score(item)` = number of distinct typed words w with exact(w) true. Empty query: score 0 for all.
- Page: `ORDER BY score DESC, pinned DESC, timestamp DESC, id DESC`.
- Consequence: whole-word rows come before partial rows of the same query; newest first
  inside each group. Pinned matters only inside a score group.
- Simulation (seeded H1 "heretic" at t=1, H2 "heretics" at t=2, pinned=0 both):
  - "heret": both partial, score 0 -> [H2, H1].
  - "heretic": H1 exact (1), H2 partial (0) -> [H1, H2]. Newest-first alone would give
    [H2, H1]; the exact rule wins, as the owner asked.
  - "heretics": H2 exact -> [H2, H1].
  - Pin H1, query "heretics": -> [H2, H1] (exact beats pin). Query "heret": -> [H1, H2].
  - "itr", "i t r", "hitr", "h": [] . No contradiction found in the logic.

### 18.3 Deleted and kept API

- Delete `Cards.SearchCountVague`, `Cards.PageVague`, `Cards._WhereVague` (cards.ahk
  ~189-209 and ~333-384; read exact bounds first). Drop the `vague` parameter of `_Filters`.
- Keep `Cards.Page`, `Cards.SearchCount` signatures unchanged. `Cards._Where(needle, kind,
  sinceUs)` keeps its signature; its return becomes
  `{sql, params, scoreSql, scoreParams}` (score used by ORDER BY only).
- Keep `SQLiteTest.SanitizeFTS5` and `FTSSearch` unchanged (other callers). The cards
  builder no longer calls `SanitizeFTS5`; it builds `"nw"` / `"base"*` from normalised text
  (no `"` can survive normalisation, since `"` is a separator).
- Verified callers: picker.ahk:815-830 only (production). Test callers listed in 18.5.

### 18.4 Picker

- Remove: `Picker.vagueCtl` (static ~47), `Picker.vague` (~74), checkbox creation and
  its `OnEvent` (~325-331), `_OnVagueChanged` (~722-727), the vague branches in
  `_RefreshInner` (~814-817, ~828-830): one `SearchCount` and one `Page` call remain.
- The gear button takes the checkbox slot (x600, y12, w34, h26). The search Edit and the
  time combo keep their widths; `_OnResize` (~1571-1581) drops `vagueW`.
- After the change, `modules/` contains no `vague`, `Vague`, `Similar`, `similar`,
  `Any-word`, `typo` (case-insensitive grep = 0, comments included).

### 18.5 Test impact

- `t_cards.ahk` 204-211: unchanged, must pass.
- `t_cards.ahk` 222, 223: expected 3 -> 4 (seeded "burning" now matches "burn"; intended).
  224, 225, 226, 227, 228, 229, 231, 232: unchanged expectations; coder confirms by run.
- `t_cards.ahk`: new block 18.6 inserted after line 239, before the time-narrowing block.
- `t_search_vague.ahk`: DELETE (tests the removed OR API). Its exact-mode lines are covered
  by t_cards and 18.6.
- `t_picker_vague.ahk`: DELETE (tests the removed checkbox).
- `t_picker_similar.ahk`: REWRITE, keep filename (runner line 26). Assert: no `vagueCtl`,
  no `vague`, no `similar`; `Cards.HasProp("SearchCountVague")` false; picker total for
  "heret" equals `Cards.SearchCount("heret")`.
- `t_first_run.ahk` 97-110: drop the checkbox toggles; keep the default count at :100.
- `t_picker_ui.ahk` 529-551: drop `vagueCtl` steps; the M-SR1 dismissal check runs on the
  search text only.
- `t_picker_images.ahk` 202: drop `vagueCtl.Value := 0`.
- `tests\run_tests.ps1` line 26: remove `t_search_vague.ahk` and `t_picker_vague.ahk`.
  Runner edit needs orchestrator approval (A10).
- `t_store_picker.ahk` 101-105 (and 120): "quarterly" 1, "ComputeTotal" code 1, "marker" web 1,
  "quarterly" code 0, "zzyzxq" 0. Under the new rule these still pass unless the seeded
  fixture holds a token starting with "quarterly", "marker" or "ComputeTotal" that the
  count did not expect. [assumed] Pass; the coder reads the full fixture (lines 60-80) before
  the window run. The window suite runs only with owner go.

### 18.6 New test block (t_cards.ahk, after line 239)

Seed H1 "heretic" (text, first), H2 "heretics" (text, second). Assertions (expected):
- SearchCount: "heret" 2; "heretic" 2; "heretics" 2; "he" 2; "her" 2; "here" 2; "hereti" 2.
- SearchCount: "heretik" 0; "h" 0; "itr" 0; "i t r" 0; "hitr" 0.
- Page order: "heretic" -> [H1, H2]; "heretics" -> [H2, H1]; "heret" -> [H2, H1].
- Pin H1: "heretics" -> [H2, H1]; "heret" -> [H1, H2]. Then unpin.
- For "heret", "heretic", "heretics": SearchCount equals Page length.
- Delete H1 and H2 at the end of the block.

### 18.7 Out-of-scope confirmations

No stemming beyond the one-"s" rule; no highlighting; no change to kind/time filters,
capture, storage, paste or meaning search. The window suite (`t_store_picker`) is not run
without owner go.


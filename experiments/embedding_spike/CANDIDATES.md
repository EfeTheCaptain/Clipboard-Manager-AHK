# Lower-memory meaning-search candidates — measured 2026-12-15

## Methods

Synthetic templated corpus identical to RESULTS.md (320 items: 20 topics × 8 EN + 8 TR; 80 queries, n=20 per slice en_exact/en_syn/tr_morph/cross + 8 hard negatives; hit@k any-relevant-in-topk; baselines exact/vague/trigram in RESULTS.md). Directional only; owner remembered-items D40 gate NOT run. Whole-tree private WS WorkingSetPrivate summed by PID over python root + its 1 child (Win32_PerfFormattedData_PerfProc_Process), marker phases (sleeps baseline 10s / loaded 15s / query-loop 20s / encoded 10s; 3 samples idle phases, ~1s samples loop). Lean session run_candidate.py --session-mode lean (1 intra/inter thread, ORT_SEQUENTIAL, enable_mem_pattern=False, arena kSameAsRequested). App idle measured separately: AHK process all clipboard.ahk modules loaded, hidden, never armed, no clipboard access: 6,213,632 B (5.93 MiB) private (working set 21,143,552 B). Totals below tree + 5.93 MiB app. Memory target UNCHANGED ~150-200 MB whole-tree incl app; nothing authorizes raising it. Shipped trigram search typo/suffix-tolerant only, NOT meaning search, and unchanged.

## Candidate A — paraphrase-multilingual-MiniLM-L12-v2 dynamic quint8

models/minilm/model_quint8_avx2.onnx 118,453,870 B; lean. baseline 9,875,456 B (9.42 MiB) -> loaded idle 427,917,312 (408.09) -> during-query max 427.75 MiB (14 samples, median ~409) -> encoded idle 448,532,480 (427.75). Incl app: 414.02 loaded / 433.68 peak. Lean vs prior default session (409.67 loaded / 440.04 encoded, RESULTS.md): no material change — arena/threads not cause; weights resident ~fp32-expanded (96M-param 250k-vocab embedding matrix dominates; inferred, not measured). Timing: session_create 0.374s, first_encode 0.0039s, warm single-query median 4.404ms, corpus encode 2.669s (1 thread); cold spawn-per-query approx: ~1s interpreter start + 1.10s imports/tokenizer/session (marker delta minus sleep) ≈ 2.1s ready. Quality hit@10: en_exact 1.00, en_syn 0.90, tr_morph 1.00, cross 0.90 (hit@5 0.80).

## Candidate B — same model, Xenova static-int8 QDQ

models/minilm_int8/model_int8.onnx 118,054,609 B, tokenizer.json 17,082,913 B; lean. baseline 9,592,832 (9.15) -> loaded 425,512,960 (405.80) -> during-query max 433.64 (median 406.77, 14 samples) -> encoded 454,705,152 (433.64). Incl app: 411.73 / 439.57. Same resident class despite static quantization. Timing: session_create 0.177s, first_encode 0.0056s, warm median 3.422ms, corpus 2.487s. Quality hit@10: en_exact 1.00, en_syn 0.95, tr_morph 1.00, cross 0.90 (hit@5 0.85).

## Candidate C — all-MiniLM-L6-v2 Xenova int8, ENGLISH ONLY

models/minilm_l6_en/model_int8.onnx 22,972,370 B, tokenizer 711,661 B, vocab 30,522; lean. baseline 9,867,264 (9.41) -> loaded idle 72,044,544 (68.71) -> during-query median 68.83 / max 155.62 MiB (16 samples) -> encoded idle 162,467,840 (154.94; resident grows use and stays). Incl app: 74.64 loaded / ~161 peak-after-use. Timing: session_create 0.089s, first_encode 0.018s, warm single median 17.170ms, corpus 6.100s (1 thread QDQ); cold: launch->BASELINE_READY 1.01s + 0.34s imports/tokenizer/session ≈ 1.4s ready. Quality hit@10: en_exact 1.00, en_syn 1.00, tr_morph 0.70 (hit@5 0.55, hit@20 0.90), cross 0.05 (hit@5 0.00, hit@20 0.15). Hard-negative cosines range 0.910-0.950 (all ~0.91-0.95), indicating poor separation.

## Trade-off summary (present, do not decide)

- Load-on-demand (no sidecar while hidden): idle = app only 5.93 MiB candidate; cost cold spawn ~1.4-2.1s per burst and FULL peak queries.
- A and B (true multilingual meaning search on synthetic data: synonyms + cross-lingual both ~0.90) exceed unchanged ~150-200 MB budget by >2x in EVERY loaded/peak phase (411-440 MiB incl app). Loading only when needed not per-query peak.
- C fits budget incl app (~161 MiB after-use peak) and perfect on English synonyms here, but not multilingual meaning search: cross-lingual fails (0.05) and Turkish morphology (0.70) only matches current any-word search, while shipped typo/suffix trigram already scores 1.00 on slice.
- Not pursued / dead ends: published q4/bnb4 ONNX models are 397-399 MB (embeddings stay fp32) and MatMulNBits-oriented; GGUF route dead (llama.cpp has no BERT/MiniLM encoder; no multilingual-e5 GGUF found); no published layer-truncated multilingual MiniLM; no multilingual model below ~118M params found (250k vocab floor). Unexplored idea: custom ONNX graph surgery keeping 96M embedding matrix int8-resident row-wise dequantize on Gather — optimistic floor roughly 96 MB embeddings + dense weights + Python/tokenizer ≈ 225 MB, still likely over budget, unmeasured.
- No candidate shipped or integrated. No production files touched. Models/pylibs/results_* stay local/gitignored.

## Reproduce

python311 run_candidate.py --model <abs> --tokenizer <abs> --session-mode lean --baseline-sleep 10 --loaded-sleep 15 --query-loop-seconds 20 --encoded-sleep 10 --out-dir results_lean_<tag> (tags dyn/int8/l6en; run experiments/embedding_spike).

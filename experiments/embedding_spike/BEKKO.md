# Bekko static embedding INT8 dim256 - measured local experiment (2026-12-15)

## Model identity (verified by orchestrator)

- Repo `hotchpotch/bekko-static-embedding-v1`, revision pinned `c18167b8f244c1bc6de21ce9b710bac8a29c4615`; every download used the revision-pinned URL.
- Files used: `onnx/model_int8_dim256.onnx` 52,000,965 B; `tokenizer.json` 5,104,874 B.
- `config_sentence_transformers.json` and `modules.json` read as data: StaticEmbedding module, query and document prompts both empty, cosine similarity.
- MIT licence; `en` and `tr` are among the 40 listed languages.
- NO repository code downloaded or executed (`bekko_static_backend.py` and `training_scripts` were never fetched or run). Inference is plain onnxruntime 1.31.0 CPU plus tokenizers 0.23.3 from the local `pylibs`, driven by `run_bekko.py`. All local; no cloud endpoints used.

## Architecture / pooling / tokenizer (verified)

- StaticEmbedding: each token maps to a fixed vector and the sentence vector is the mean of those vectors. No Transformer layer (README plus `modules.json`).
- ONNX session probe: inputs are `input_ids` and `attention_mask` (no `token_type_ids`); output is `sentence_embedding` [batch,256] float32, already pooled inside the graph. The script L2-normalizes it.
- Tokenizer: custom uncased WordPiece, vocab size 200,000, specials [PAD]=1 [UNK]=0 [CLS]=2 [SEP]=3; Turkish subword splits observed in the probe.

## Methods

- Same synthetic corpus and queries as RESULTS.md and CANDIDATES.md: 320 items (20 topics x 8 EN + 8 TR), 80 queries, n=20 per slice, plus 8 hard negatives. Baselines for exact, vague and trigram search are taken from RESULTS.md.
- Directional only. Owner D40 gate NOT run.
- Whole-tree private WS is WorkingSetPrivate summed by PID over the python root and its 1 child. App idle was measured separately at 6,213,632 B (5.93 MiB) and added into the incl-app totals.
- Lean session (run_candidate settings). Sleeps 10 / 15 / query-loop 20 / encoded 10 seconds.

## Memory (tree; incl-app = tree + 5.93 MiB app)

| Phase | Tree bytes | Tree MiB | Incl app MiB |
|---|---|---|---|
| Baseline | 9,883,648 | 9.43 | - |
| Loaded idle | 115,220,480 | 109.88 | 115.81 |
| During query loop (max) | not retained | 110.17 | 116.10 |
| Encoded idle | 120,320,000 | 114.75 | 120.67 |

- During query loop: max 110.17 MiB, median 110.05 MiB, n=12 samples.
- Loaded delta over baseline is about 100.45 MiB for a 52,000,965 B file. File size is not RAM: the runtime, the 200k-vocabulary tokenizer and the ORT workspace all count (mechanism detail inferred, not measured).

## Timing (lean, 1 thread)

- Launch to BASELINE_READY about 1.05 s (launch epoch int 1797320433, marker .055).
- Imports, tokenizer, session and warm encode take 0.348 s (marker delta 10.348 s minus the 10 s sleep), so cold spawn-to-ready is about 1.4 s.
- session_create 0.032528 s; first_encode 0.002672 s; warm single-query median 0.089 ms; corpus encode of 320 items 0.006270 s; query batch 0.001196 s.

## Quality (hit@10, n=20 per slice)

- en_exact 1.00; en_syn 1.00 (hit@5 1.00); tr_morph 1.00 (hit@5 1.00); cross 0.55 (hit@5 0.40, hit@20 0.75, median best rank 9).
- Hard negatives: top-1 cosine range 0.14 to 0.39 (max 0.388911, vintage motorcycle -> bicycle).
- Baselines on the same slices: en_syn trigram 0.65, vague 0.40, exact 0; tr_morph trigram 1.00; cross trigram 0.15, others 0 (RESULTS.md).

## Comparison vs prior candidates (hit@10 en_syn / tr / cross; peak incl app)

- Bekko 1.00 / 1.00 / 0.55 at about 121 MiB after-encode peak. Fits the unchanged ~150-200 MB budget at every phase (incl app), about 29 MB under the lower bound.
- MiniLM A/B 0.90-0.95 / 1.00 / 0.90 at 434-440 MiB peak. Over budget.
- English-only L6 1.00 / 0.70 / 0.05 at about 161 MiB.
- Shipped typo/suffix trigram (NOT meaning search) 0.65 / 1.00 / 0.15 at a few MiB.

## Status

- Experiment only. NOT shipped; no production changes. Production approval is withheld pending the owner's decision, and any use must still pass the D40 owner-items quality gate.
- Publisher README benchmark claims (for example MMTEB) are publisher-stated, not verified here beyond the slices above.

## Reproduce

From `experiments/embedding_spike`:

`python311 run_bekko.py --model <abs models/bekko/model_int8_dim256.onnx> --tokenizer <abs models/bekko/tokenizer.json> --session-mode lean --baseline-sleep 10 --loaded-sleep 15 --query-loop-seconds 20 --encoded-sleep 10 --out-dir results_bekko256`

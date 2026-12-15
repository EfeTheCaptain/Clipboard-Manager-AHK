#!/usr/bin/env python3
"""Measure baseline, model-load, encoding, and retrieval latency for an ONNX model."""

import argparse
import json
import math
import re
import sys
import time
from collections import Counter
from pathlib import Path


TOPICS = [
    (
        "coffee",
        "I drank cup coffee kitchen table this morning.",
        "Fresh coffee smells wonderful in morning kitchen.",
        "Sabah mutfakta bir fincan kahve içtim.",
        "Taze kahvenin kokusu sabah mutfağı doldurdu.",
        "morning espresso before breakfast",
        "kahveden sabah",
    ),
    (
        "bicycle",
        "I rode my bicycle park along river path.",
        "The bicycle tire needs air after long ride.",
        "Parka bisikletle gittim nehir yolundan.",
        "Uzun sürüşten sonra bisiklet lastiğine hava lazım.",
        "cycling trip green park",
        "bisikletimle parka gidiş",
    ),
    (
        "carrepair",
        "The mechanic repaired my car in garage.",
        "My car needs new battery and brake pads.",
        "Tamirci arabamı garajda onardı.",
        "Arabamın aküsü ve fren balataları değişecek.",
        "automobile repair workshop",
        "arabamı tamir ettirdim",
    ),
    (
        "meeting",
        "Our team held meeting discuss project plan.",
        "The manager scheduled call with clients on Monday.",
        "Ekibimiz proje planını konuşmak için toplantı yaptı.",
        "Müdür pazartesi müşterilerle bir görüşme ayarladı.",
        "group discussion about work plan",
        "toplantıda projeyi konuştuk",
    ),
    (
        "backup",
        "I backed up my computer files to external disk.",
        "Please save copy documents before update.",
        "Bilgisayar dosyalarımı harici diske kopyaladım.",
        "Güncellemeden önce belgelerin kopyasını kaydet.",
        "duplicate data onto another drive",
        "yedekleme yaptım dosyalarıma",
    ),
    (
        "rain",
        "I took an umbrella because heavy rain was falling.",
        "Wet streets after storm slowed traffic.",
        "Şiddetli yağmur yağdığı için şemsiye aldım.",
        "Fırtınadan sonra ıslak sokaklar trafiği yavaşladı.",
        "rainstorm protection for wet walk",
        "şemsiyemi aldım yağmurda",
    ),
    (
        "recipe",
        "The recipe needs flour, eggs and sugar cake.",
        "She cooked a vegetable soup for dinner in kitchen.",
        "Kek için un, yumurta ve şeker gerekiyor tarife göre.",
        "Akşam yemeği için mutfakta sebze çorbası pişirdi.",
        "baking ingredients for sweet dessert",
        "yemekte sebze çorbası pişirdim",
    ),
    (
        "train",
        "We bought train tickets journey to city.",
        "The station was crowded during holiday trip.",
        "Şehre yolculuk için tren bileti aldık.",
        "Tatil gezisinde istasyon çok kalabalıkdı.",
        "railway voyage capital",
        "tren biletlerimizi aldık",
    ),
    (
        "garden",
        "Water tomato plants in garden every evening.",
        "We planted roses near wooden fence last spring.",
        "Bahçedeki domates fidelerini her akşam sula.",
        "Geçen bahar ahşap çitin yanına güller diktik.",
        "irrigate vegetable seedlings outdoors",
        "bahçede domatesleri suladım",
    ),
    (
        "notebook",
        "I wrote my ideas in notebook during lesson.",
        "Please write homework in your exercise book.",
        "Ders sırasında fikirlerimi deftere yazdım.",
        "Ödevini çalışma defterine yaz lütfen.",
        "jot down thoughts in a pad",
        "defterime yazdım fikirlerimi",
    ),
    (
        "market",
        "We bought milk, bread and cheese at market.",
        "The grocery list includes rice, pasta and fruit.",
        "Markette süt, ekmek ve peynir aldık.",
        "Alışveriş listesinde pirinç, makarna ve meyve var.",
        "supermarket purchases weekly groceries",
        "marketten süt aldık",
    ),
    (
        "phone",
        "My phone battery empty, I need charger.",
        "The mobile device shows low charge warning.",
        "Telefonumun şarjı bitti, şarj cihazına ihtiyacım var.",
        "Mobil cihaz düşük şarj uyarısı gösteriyor.",
        "handset power is running low",
        "şarjım bitti telefonun",
    ),
    (
        "winter",
        "Wear a warm coat winter wind cold.",
        "She bought gloves and thick scarf January.",
        "Kış rüzgarı soğuk olduğu için kalın bir mont giy.",
        "Ocak ayı için eldiven ve kalın bir atkı aldı.",
        "heavy jacket for freezing weather",
        "montumu giydim kışın",
    ),
    (
        "birthday",
        "We baked a birthday cake candles for her.",
        "Children sang a happy song at party.",
        "Onun için mumlu bir doğum günü pastası yaptık.",
        "Çocuklar partide mutlu bir şarkı söyledi.",
        "celebration dessert candles",
        "doğum gününde pasta yedik",
    ),
    (
        "mountain",
        "We climbed mountain trail with heavy backpack.",
        "The hikers reached summit before sunset.",
        "Ağır sırt çantasıyla dağ patikasına tırmandık.",
        "Yürüyüşçüler gün batımından önce zirveye ulaştı.",
        "trekking ascent peak",
        "dağda yürüyüş yaptık zirveye",
    ),
    (
        "beach",
        "Children played on sandy beach by sea.",
        "Waves rolled onto shore all afternoon.",
        "Çocuklar denizin kenarındaki kum sahilde oynadı.",
        "Dalgalar bütün öğleden sonra kıyıya vurdu.",
        "seaside sand and rolling waves",
        "sahilde denize girdik",
    ),
    (
        "music",
        "He practiced guitar chords every evening after dinner.",
        "The concert pianist played quiet melody.",
        "Her akşam yemekten sonra gitar akorları çalıştı.",
        "Konser piyanisti sakin bir melodi çaldı.",
        "strumming strings in evening recital",
        "gitarda akor çalıştım",
    ),
    (
        "clock",
        "Set alarm clock six in morning.",
        "The old watch stopped during night.",
        "Sabah altı için çalar saati kur.",
        "Eski saat gece boyunca durdu.",
        "wake-up timer dawn",
        "saatimi kurdum sabaha",
    ),
    (
        "library",
        "I borrowed novel from library last week.",
        "The book on history is on top shelf.",
        "Geçen hafta kütüphaneden bir roman ödünç aldım.",
        "Tarih kitabı en üst rafta duruyor.",
        "reading story volume stacks",
        "kitapta tarih okudum",
    ),
    (
        "medicine",
        "The doctor prescribed medicine persistent cough.",
        "Buy vitamins pharmacy on corner.",
        "Doktor inatçı öksürüğüm için ilaç yazdı.",
        "Köşedeki eczaneden vitamin al.",
        "remedy lingering cough drugstore",
        "ilacımı aldım eczaneden",
    ),
]


HARD_NEGATIVES = [
    "submarine volcano expedition",
    "quantum particle accelerator laboratory",
    "tax audit paperwork forms",
    "permanent moon colony supplies",
    "vintage motorcycle racing tires",
    "airport passport renewal queue",
    "glacier drilling research station",
    "antique violin auction bidding",
]

TURKISH_FOLD = str.maketrans(
    {
        "İ": "i",
        "I": "i",
        "ı": "i",
        "Ş": "s",
        "ş": "s",
        "Ğ": "g",
        "ğ": "g",
        "Ç": "c",
        "ç": "c",
        "Ö": "o",
        "ö": "o",
        "Ü": "u",
        "ü": "u",
    }
)


def fold(text):
    """Lowercase text and normalize the requested Turkish letters."""
    return text.translate(TURKISH_FOLD).lower()


def tokens(text):
    return set(re.findall(r"[a-z0-9]+", fold(text)))


def make_items():
    en_suffixes = ["", " (entry {n})", " recorded on Tuesday", " reminder tomorrow"]
    tr_suffixes = ["", " (kayıt {n})", " salı günü not edildi", " yarın için hatırlatma"]
    items = []
    for topic_idx, topic in enumerate(TOPICS):
        key, en1, en2, tr1, tr2, _, _ = topic
        for lang, cores, suffixes in (
            ("en", (en1, en2), en_suffixes),
            ("tr", (tr1, tr2), tr_suffixes),
        ):
            item_idx = 0
            for core in cores:
                for suffix_idx, suffix in enumerate(suffixes):
                    number = 100 + topic_idx * 10 + suffix_idx
                    text = core + suffix.format(n=number)
                    items.append(
                        {
                            "id": f"{key}-{lang}-{item_idx}",
                            "lang": lang,
                            "topic": key,
                            "text": text,
                        }
                    )
                    item_idx += 1
    return items


def make_queries():
    queries = []
    for topic_idx, topic in enumerate(TOPICS):
        key, en1, _, _, _, en_syn_query, tr_morph_query = topic
        en_ids = {f"{key}-en-{i}" for i in range(8)}
        tr_ids = {f"{key}-tr-{i}" for i in range(8)}
        queries.extend(
            [
                {"id": f"{key}-en_exact", "slice": "en_exact", "text": en1, "relevant": en_ids},
                {"id": f"{key}-en_syn", "slice": "en_syn", "text": en_syn_query, "relevant": en_ids},
                {"id": f"{key}-tr_morph", "slice": "tr_morph", "text": tr_morph_query, "relevant": tr_ids},
                {
                    "id": f"{key}-cross",
                    "slice": "cross",
                    "text": en_syn_query if topic_idx % 2 == 0 else tr_morph_query,
                    "relevant": tr_ids if topic_idx % 2 == 0 else en_ids,
                },
            ]
        )
    return queries


def parse_args():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--model",
        default="experiments/embedding_spike/models/bekko/model_int8_dim256.onnx",
    )
    parser.add_argument(
        "--tokenizer",
        default="experiments/embedding_spike/models/bekko/tokenizer.json",
    )
    parser.add_argument("--baseline-sleep", type=int, default=15)
    parser.add_argument("--loaded-sleep", type=int, default=30)
    parser.add_argument("--encoded-sleep", type=int, default=20)
    parser.add_argument("--max-len", type=int, default=128)
    parser.add_argument("--batch", type=int, default=32)
    parser.add_argument("--session-mode", choices=["default", "lean"], default="lean")
    parser.add_argument("--query-loop-seconds", type=float, default=15.0)
    parser.add_argument("--out-dir", default="results_bekko256")
    return parser.parse_args()


def resolve_path(value, script_dir):
    path = Path(value)
    candidates = [path]
    if not path.is_absolute():
        candidates.extend(
            [
                Path.cwd() / path,
                script_dir / path,
                script_dir.parent.parent / path,
            ]
        )
    for candidate in candidates:
        if candidate.exists():
            return candidate
    tried = ", ".join(str(candidate) for candidate in candidates)
    raise FileNotFoundError(f"File not found: {value}; tried: {tried}")


def char_trigrams(text):
    padded = " " + fold(text) + " "
    return {padded[i : i + 3] for i in range(max(0, len(padded) - 2))}


def trigram_vectors(items):
    document_sets = [char_trigrams(item["text"]) for item in items]
    document_frequency = Counter()
    for grams in document_sets:
        document_frequency.update(grams)
    count = len(document_sets)
    idf = {
        gram: math.log((count + 1.0) / (document_frequency[gram] + 1.0)) + 1.0
        for gram in document_frequency
    }
    return document_sets, idf


def weighted_trigram_vector(grams, idf):
    return {gram: idf.get(gram, 1.0) for gram in grams}


def cosine_sparse(left, right):
    if len(left) > len(right):
        left, right = right, left
    dot = sum(weight * right.get(gram, 0.0) for gram, weight in left.items())
    left_norm = math.sqrt(sum(weight * weight for weight in left.values()))
    right_norm = math.sqrt(sum(weight * weight for weight in right.values()))
    if left_norm == 0.0 or right_norm == 0.0:
        return 0.0
    return dot / (left_norm * right_norm)


def median(values):
    ordered = sorted(values)
    middle = len(ordered) // 2
    if not ordered:
        return None
    if len(ordered) % 2:
        return ordered[middle]
    result = (ordered[middle - 1] + ordered[middle]) / 2.0
    return int(result) if result.is_integer() else result


def rank_embedding(scores):
    return sorted(range(len(scores)), key=lambda item_idx: (-scores[item_idx], item_idx))


def rank_exact_and(query_tokens, item_token_sets):
    return [
        item_idx
        for item_idx, item_tokens in enumerate(item_token_sets)
        if query_tokens.issubset(item_tokens)
    ]


def rank_vague_or(query_tokens, item_token_sets):
    overlaps = [len(query_tokens & item_tokens) for item_tokens in item_token_sets]
    return sorted(
        (item_idx for item_idx, overlap in enumerate(overlaps) if overlap > 0),
        key=lambda item_idx: (-overlaps[item_idx], item_idx),
    )


def rank_trigram(query_grams, items, document_sets, idf):
    query_vector = weighted_trigram_vector(query_grams, idf)
    scores = [
        cosine_sparse(query_vector, weighted_trigram_vector(grams, idf))
        for grams in document_sets
    ]
    return sorted(range(len(scores)), key=lambda item_idx: (-scores[item_idx], item_idx))


def evaluate_all(items, queries, embedding_ranks, item_token_sets, document_sets, idf):
    metrics = {}
    for slice_name in ("en_exact", "en_syn", "tr_morph", "cross"):
        slice_queries = [query for query in queries if query["slice"] == slice_name]
        rankings = {"embedding": {}}
        for query in slice_queries:
            rankings["embedding"][query["id"]] = embedding_ranks[query["id"]]
        for method in ("exact_and", "vague_or", "trigram"):
            rankings[method] = {}
            for query in slice_queries:
                query_tokens = tokens(query["text"])
                if method == "exact_and":
                    ranking = rank_exact_and(query_tokens, item_token_sets)
                elif method == "vague_or":
                    ranking = rank_vague_or(query_tokens, item_token_sets)
                else:
                    ranking = rank_trigram(
                        char_trigrams(query["text"]), items, document_sets, idf
                    )
                rankings[method][query["id"]] = ranking

        metrics[slice_name] = {}
        for method in ("embedding", "exact_and", "vague_or", "trigram"):
            hit_counts = {5: 0, 10: 0, 20: 0}
            hit_flags = {5: [], 10: [], 20: []}
            best_ranks = []
            for query in slice_queries:
                ranking = rankings[method][query["id"]]
                relevant = query["relevant"]
                for cutoff in (5, 10, 20):
                    hit = any(items[item_idx]["id"] in relevant for item_idx in ranking[:cutoff])
                    hit_counts[cutoff] += int(hit)
                    hit_flags[cutoff].append(hit)
                best_rank = None
                for rank, item_idx in enumerate(ranking, start=1):
                    if items[item_idx]["id"] in relevant:
                        best_rank = rank
                        break
                best_ranks.append(best_rank)

            count = len(slice_queries)
            method_metrics = {
                "hit@5": hit_counts[5] / count if count else 0.0,
                "hit@10": hit_counts[10] / count if count else 0.0,
                "hit@20": hit_counts[20] / count if count else 0.0,
                "best_rank_median": median(
                    [rank for rank in best_ranks if rank is not None]
                ),
                "n_queries": count,
            }
            for cutoff in (5, 10, 20):
                method_metrics[f"hits@{cutoff}"] = hit_counts[cutoff]
                method_metrics[f"hit_flags@{cutoff}"] = hit_flags[cutoff]
            method_metrics["best_ranks"] = best_ranks
            metrics[slice_name][method] = method_metrics
    return metrics


def main():
    args = parse_args()
    script_dir = Path(__file__).resolve().parent
    marker_path = script_dir / "spike_markers.txt"
    marker_path.write_text("", encoding="utf-8")

    def marker(name):
        print(name, flush=True)
        with marker_path.open("a", encoding="utf-8") as marker_file:
            marker_file.write(f"{name} {time.time():.6f}\n")

    model_path = resolve_path(args.model, script_dir)
    tokenizer_path = resolve_path(args.tokenizer, script_dir)
    if not model_path.exists():
        raise FileNotFoundError(f"Model not found: {model_path}")
    if not tokenizer_path.exists():
        raise FileNotFoundError(f"Tokenizer not found: {tokenizer_path}")

    marker("BASELINE_READY")
    time.sleep(args.baseline_sleep)

    _spike_dir = Path(__file__).resolve().parent
    _pylibs = _spike_dir / "pylibs"
    if _pylibs.is_dir():
        sys.path.insert(0, str(_pylibs))
    import numpy as np
    from onnxruntime import InferenceSession
    from tokenizers import Tokenizer

    tokenizer = Tokenizer.from_file(str(tokenizer_path))
    import onnxruntime as ort

    session_create_started = time.perf_counter()
    if args.session_mode == "lean":
        opts = ort.SessionOptions()
        opts.enable_mem_pattern = False
        opts.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        opts.intra_op_num_threads = 1
        opts.inter_op_num_threads = 1
        opts.add_session_config_entry("session.arena_extend_strategy", "kSameAsRequested")
        session = InferenceSession(
            str(model_path), sess_options=opts, providers=["CPUExecutionProvider"]
        )
    else:
        session = InferenceSession(str(model_path), providers=["CPUExecutionProvider"])
    session_create_seconds = time.perf_counter() - session_create_started
    session_input_names = [value.name for value in session.get_inputs()]
    pad_id = tokenizer.token_to_id("[PAD]")
    if pad_id is None:
        pad_id = 0

    def encode(texts):
        encoded = tokenizer.encode_batch(texts)
        vectors = []
        for start in range(0, len(encoded), args.batch):
            batch_encoded = encoded[start : start + args.batch]
            rows = []
            masks = []
            for encoding in batch_encoded:
                ids = list(encoding.ids[: args.max_len])
                mask = [1] * len(ids)
                rows.append(ids)
                masks.append(mask)
            width = max((len(ids) for ids in rows), default=0)
            if width == 0:
                width = 1
            input_ids = np.full((len(rows), width), pad_id, dtype=np.int64)
            attention_mask = np.zeros((len(rows), width), dtype=np.int64)
            for row_idx, (ids, mask) in enumerate(zip(rows, masks)):
                if ids:
                    input_ids[row_idx, : len(ids)] = np.asarray(ids, dtype=np.int64)
                    attention_mask[row_idx, : len(mask)] = np.asarray(mask, dtype=np.int64)

            feed = {}
            if "input_ids" in session_input_names:
                feed["input_ids"] = input_ids
            if "attention_mask" in session_input_names:
                feed["attention_mask"] = attention_mask
            if "token_type_ids" in session_input_names:
                feed["token_type_ids"] = np.zeros_like(input_ids, dtype=np.int64)
            output = np.asarray(session.run(None, feed)[0], dtype=np.float32)
            if output.ndim == 3:
                pooled = np.sum(output * attention_mask[:, :, None], axis=1)
                denominators = np.maximum(
                    np.sum(attention_mask, axis=1, keepdims=True).astype(np.float32), 1.0
                )
                pooled = pooled / denominators
            elif output.ndim == 2:
                pooled = output
            else:
                raise ValueError(f"Unexpected embedding output shape: {output.shape}")
            norms = np.linalg.norm(pooled, axis=1, keepdims=True)
            pooled = pooled / np.maximum(norms, np.finfo(np.float32).eps)
            vectors.append(pooled.astype(np.float32, copy=False))
        if not vectors:
            dimension = int(session.get_outputs()[0].shape[-1]) if session.get_outputs() else 0
            return np.empty((0, dimension), dtype=np.float32)
        return np.concatenate(vectors, axis=0)

    first_encode_started = time.perf_counter()
    warm_vectors = encode(["warm up sentence"])
    first_encode_seconds = time.perf_counter() - first_encode_started
    session_inputs = [
        {"name": value.name, "shape": value.shape, "type": value.type}
        for value in session.get_inputs()
    ]
    session_outputs = [
        {"name": value.name, "shape": value.shape, "type": value.type}
        for value in session.get_outputs()
    ]
    embed_dim = int(warm_vectors.shape[1]) if warm_vectors.ndim == 2 else 0
    marker("LOADED_IDLE")
    time.sleep(args.loaded_sleep)

    queries = make_queries()
    marker("QUERYING")
    query_loop_deadline = time.perf_counter() + args.query_loop_seconds
    query_index = 0
    while time.perf_counter() < query_loop_deadline:
        encode([queries[query_index % len(queries)]["text"]])
        query_index += 1

    items = make_items()
    corpus_started = time.perf_counter()
    corpus_vectors = encode([item["text"] for item in items])
    encode_corpus_seconds = time.perf_counter() - corpus_started

    query_started = time.perf_counter()
    query_vectors = encode([query["text"] for query in queries])
    encode_queries_seconds = time.perf_counter() - query_started

    single_query_times = []
    for query in queries[:20]:
        started = time.perf_counter()
        encode([query["text"]])
        single_query_times.append((time.perf_counter() - started) * 1000.0)
    single_query_median_ms = median(single_query_times)

    marker("ENCODED_IDLE")
    time.sleep(args.encoded_sleep)

    embedding_ranks = {}
    embedding_scores = {}
    for query, query_vector in zip(queries, query_vectors):
        scores = corpus_vectors @ query_vector
        embedding_scores[query["id"]] = scores
        embedding_ranks[query["id"]] = rank_embedding(scores.tolist())

    item_token_sets = [tokens(item["text"]) for item in items]
    document_sets, idf = trigram_vectors(items)
    metrics = evaluate_all(
        items, queries, embedding_ranks, item_token_sets, document_sets, idf
    )

    hard_negative_results = []
    for query_text in HARD_NEGATIVES:
        query_vector = encode([query_text])[0]
        scores = corpus_vectors @ query_vector
        ranking = rank_embedding(scores.tolist())
        top_idx = ranking[0] if ranking else None
        hard_negative_results.append(
            {
                "query": query_text,
                "top1_id": items[top_idx]["id"] if top_idx is not None else None,
                "top1_text": items[top_idx]["text"] if top_idx is not None else None,
                "top1_cosine": float(scores[top_idx]) if top_idx is not None else None,
                "max_cosine": float(np.max(scores)) if scores.size else None,
            }
        )

    try:
        tokenizer_vocab_size = int(tokenizer.get_vocab_size(True))
    except TypeError:
        try:
            tokenizer_vocab_size = int(tokenizer.get_vocab_size())
        except Exception:
            tokenizer_vocab_size = len(tokenizer.get_vocab())
    except Exception:
        tokenizer_vocab_size = len(tokenizer.get_vocab())

    result = {
        "model_path": str(model_path),
        "tokenizer_path": str(tokenizer_path),
        "model_file_size_bytes": model_path.stat().st_size,
        "tokenizer_vocab_size": tokenizer_vocab_size,
        "session_input_names": session_input_names,
        "session_output_names": [value["name"] for value in session_outputs],
        "session_inputs": session_inputs,
        "session_outputs": session_outputs,
        "warm_input_shape": [1, args.max_len],
        "warm_output_shape": list(warm_vectors.shape),
        "encode_corpus_seconds": encode_corpus_seconds,
        "encode_queries_seconds": encode_queries_seconds,
        "single_query_median_ms": single_query_median_ms,
        "embed_dim": embed_dim,
        "metrics": metrics,
        "hard_negatives": hard_negative_results,
    }

    results_dir = script_dir / args.out_dir
    results_dir.mkdir(parents=True, exist_ok=True)
    with (results_dir / "results.json").open("w", encoding="utf-8") as result_file:
        json.dump(result, result_file, ensure_ascii=False, indent=2)
        result_file.write("\n")

    summary_lines = [
        f"session_create_s={session_create_seconds:.6f}",
        f"first_encode_s={first_encode_seconds:.6f}",
        f"model={model_path}",
        f"model_file_size_bytes={result['model_file_size_bytes']}",
        f"tokenizer_vocab_size={tokenizer_vocab_size}",
        f"embed_dim={embed_dim}",
        f"session_inputs={[value['name'] for value in session_inputs]}",
        f"session_outputs={[value['name'] for value in session_outputs]}",
        f"encode_corpus_seconds={encode_corpus_seconds:.6f}",
        f"encode_queries_seconds={encode_queries_seconds:.6f}",
        f"single_query_median_ms={single_query_median_ms:.3f}",
    ]
    for slice_name in ("en_exact", "en_syn", "tr_morph", "cross"):
        for method in ("embedding", "exact_and", "vague_or", "trigram"):
            values = metrics[slice_name][method]
            summary_lines.append(
                f"{slice_name}/{method} hit@5={values['hit@5']:.3f} "
                f"hit@10={values['hit@10']:.3f} hit@20={values['hit@20']:.3f} "
                f"best_rank_median={values['best_rank_median']} n={values['n_queries']}"
            )
    for hard in hard_negative_results:
        summary_lines.append(
            f"hard_negative={hard['query']} top1={hard['top1_id']} "
            f"cosine={hard['top1_cosine']:.6f} max={hard['max_cosine']:.6f}"
        )
    summary_text = "\n".join(summary_lines) + "\n"
    (results_dir / "summary.txt").write_text(summary_text, encoding="utf-8")
    for line in summary_lines:
        print(f"SUMMARY {line}", flush=True)
    marker("ALL_DONE")


if __name__ == "__main__":
    main()

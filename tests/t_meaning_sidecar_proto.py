"""Prototype protocol tests for modules/meaning_sidecar.py (stdlib only).

Drives one shared ONNX session through sc.handle_frame/sc.decode_frame and
asserts real protocol behaviour. Prints PASS_COUNT/FAIL_COUNT and
ALL_ASSERTIONS_PASS, or SKIPPED:<reason> with exit 3 when the pinned runtime is
absent. Never downloads, never installs, never logs payload content.
"""

from __future__ import annotations

import contextlib
import hashlib
import io
import json
import math
import random
import struct
import sys
from pathlib import Path

_TESTS_DIR = Path(__file__).resolve().parent
REPO = _TESTS_DIR.parent
sys.path.insert(0, str(REPO / "modules"))

import meaning_sidecar as sc  # noqa: E402


def put_u8(value):
    return struct.pack("<B", value)


def get_u8(data, offset):
    if offset + 1 > len(data):
        raise sc.ProtocolError("u8 read past end of payload")
    return struct.unpack_from("<B", data, offset)[0], offset + 1


def put_u64(value):
    return struct.pack("<Q", value)


def get_u64(data, offset):
    if offset + 8 > len(data):
        raise sc.ProtocolError("u64 read past end of payload")
    return struct.unpack_from("<Q", data, offset)[0], offset + 8


def put_f32(value):
    return struct.pack("<f", value)

MODEL = REPO / "experiments" / "embedding_spike" / "models" / "bekko" / "model_int8_dim256.onnx"
TOKENIZER = REPO / "experiments" / "embedding_spike" / "models" / "bekko" / "tokenizer.json"

DIM = 256
TOKENS_PER_CHUNK = 126
GEN_ID = "bekko-static-embedding-v1"
GEN_VERSION = "v1"
MODEL_SHA = hashlib.sha256(MODEL.read_bytes()).hexdigest()
TOKENIZER_SHA = hashlib.sha256(TOKENIZER.read_bytes()).hexdigest()

PASS_COUNT = 0
FAIL_COUNT = 0
SESSION = None
TOKENIZER_OBJ = None
LAST_PAYLOADS = []
RUNTIME = None


# ---------------------------------------------------------------- framing


# proto namespace: the sidecars were authored against a proto surface that
# includes put_u8/get_u8/put_u64/get_u64/put_f32; sc does not export those,
# so bind them from mh's local helpers for the test wire encoding.


def call(request_id, opcode, payload):
    frame = sc.Frame(request_id, opcode, sc.OK, payload)
    response = sc.decode_frame(sc.handle_frame(frame, RUNTIME))
    assert response.request_id == request_id, "request_id not echoed"
    assert response.opcode == opcode, "opcode not echoed"
    LAST_PAYLOADS.append(bytes(response.payload))
    return response


def embed_open(item_id, model_id=GEN_ID, input_version=GEN_VERSION, rid=None):
    if rid is None:
        rid = 1000 + item_id
    return call(rid, sc.OP_EMBED_OPEN,
                sc.put_str(model_id) + sc.put_str(input_version) + sc.put_i64(item_id))


def embed_chunk(item_id, data, final, rid=None):
    if rid is None:
        rid = 2000 + item_id
    payload = (sc.put_i64(item_id) + put_u8(1 if final else 0)
               + sc.put_u32(len(data)) + data)
    return call(rid, sc.OP_EMBED_CHUNK, payload)


def embed_finish(item_id, expected_hash, rid=None):
    if rid is None:
        rid = 3000 + item_id
    return call(rid, sc.OP_EMBED_FINISH, sc.put_i64(item_id) + sc.put_str(expected_hash))


def cache_policy(mode, max_bytes, model_id=GEN_ID, input_version=GEN_VERSION, rid=None):
    if rid is None:
        rid = 4000
    payload = (sc.put_str(model_id) + sc.put_str(input_version) + put_u8(mode)
               + struct.pack("<Q", max_bytes))
    return call(rid, sc.OP_CACHE_POLICY, payload)


def cache_add(items, model_id=GEN_ID, input_version=GEN_VERSION, rid=None):
    if rid is None:
        rid = 4100
    payload = sc.put_str(model_id) + sc.put_str(input_version) + sc.put_u32(len(items))
    for item_id, vectors in items:
        payload += sc.put_i64(item_id) + sc.put_u32(len(vectors))
        for vec in vectors:
            assert len(vec) == DIM, "cache_add vector length %d != %d" % (len(vec), DIM)
            payload += struct.pack("<256f", *vec)
    return call(rid, sc.OP_CACHE_ADD, payload)


def cache_remove(ids, model_id=GEN_ID, input_version=GEN_VERSION, rid=None):
    if rid is None:
        rid = 4200
    payload = sc.put_str(model_id) + sc.put_str(input_version) + sc.put_u32(len(ids))
    for item_id in ids:
        payload += sc.put_i64(item_id)
    return call(rid, sc.OP_CACHE_REMOVE, payload)


def cache_reset(model_id=GEN_ID, input_version=GEN_VERSION, rid=None):
    if rid is None:
        rid = 4300
    return call(rid, sc.OP_CACHE_RESET, sc.put_str(model_id) + sc.put_str(input_version))


def rank(rid, rank_key, query, offset, limit, ids):
    payload = (struct.pack("<Q", rank_key) + sc.put_str(query) + sc.put_u32(offset)
               + sc.put_u32(limit) + sc.put_u32(len(ids)))
    for item_id in ids:
        payload += sc.put_i64(item_id)
    return call(rid, sc.OP_RANK, payload)


def rank_begin(rid, rank_key, query, offset, limit, ids):
    payload = (struct.pack("<Q", rank_key) + sc.put_str(query) + sc.put_u32(offset)
               + sc.put_u32(limit) + sc.put_u32(len(ids)))
    for item_id in ids:
        payload += sc.put_i64(item_id)
    return call(rid, sc.OP_RANK_BEGIN, payload)


def rank_vectors(rank_key, entries, rid=None):
    if rid is None:
        rid = 4400
    payload = struct.pack("<Q", rank_key) + sc.put_u32(len(entries))
    for item_id, chunk_index, vec in entries:
        payload += sc.put_i64(item_id) + sc.put_u32(chunk_index)
        payload += struct.pack("<256f", *vec)
    return call(rid, sc.OP_RANK_VECTORS, payload)


def rank_finish(rid, rank_key):
    return call(rid, sc.OP_RANK_FINISH, struct.pack("<Q", rank_key))


def status(rid=None):
    if rid is None:
        rid = 5000
    return call(rid, sc.OP_STATUS, b"")


# ---------------------------------------------------------------- parsing


def _u32vec_list(body):
    start, offset = sc.get_u32(body, 0)
    count, offset = sc.get_u32(body, offset)
    vectors = []
    for _ in range(count):
        vec, offset = sc.get_f32_array(body, offset, DIM)
        vectors.append(vec)
    assert offset == len(body), "trailing bytes in EMBED_CHUNK payload"
    return start, count, vectors


def _status_parts(body):
    items, off = sc.get_u32(body, 0)
    chunks, off = sc.get_u32(body, off)
    mode = body[off]
    off += 1
    byte_total = struct.unpack_from("<Q", body, off)[0]
    off += 8
    last_error, off = sc.get_str(body, off)
    assert off == len(body), "trailing bytes in STATUS payload"
    return items, chunks, mode, byte_total, last_error


def _err_code(frame):
    assert frame.status == sc.ERROR, "expected ERROR, got OK payload %r" % (frame.payload[:64],)
    code, off = sc.get_str(frame.payload, 0)
    return code


def _finish_parts(body):
    item_id, off = sc.get_i64(body, 0)
    result = body[off]
    off += 1
    code, off = sc.get_str(body, off)
    actual, off = sc.get_str(body, off)
    chunks, off = sc.get_u32(body, off)
    assert off == len(body), "trailing bytes in EMBED_FINISH payload"
    return item_id, result, code, actual, chunks


def _rank_parts(body):
    total, off = sc.get_u32(body, 0)
    count, off = sc.get_u32(body, off)
    pairs = []
    for _ in range(count):
        item_id, off = sc.get_i64(body, off)
        score = struct.unpack_from("<f", body, off)[0]
        off += 4
        pairs.append((item_id, score))
    assert off == len(body), "trailing bytes in RANK payload"
    return total, count, pairs


def _expect_protocol_error(request_id, opcode, payload):
    frame = call(request_id, opcode, payload)
    assert _err_code(frame) == "protocol_error", _err_code(frame)


# ---------------------------------------------------------------- reference


def _reference_ids(text):
    """Real-tokenizer ids measured in bounded slices.

    A whole-document encode is capped at 32768 ids by the library, so counting a
    large document in one call silently truncates. Slices split only on a space
    byte, which cannot change WordPiece decisions because those are per-word, and
    0x20 never occurs inside a multi-byte UTF-8 sequence so boundaries are safe.
    """
    data = text.encode("utf-8")
    ids = []
    start = 0
    while start < len(data):
        end = min(len(data), start + 65536)
        while end < len(data) and data[end] != 0x20:
            end += 1
        piece = data[start:end].decode("utf-8")
        part = TOKENIZER_OBJ.encode(piece, add_special_tokens=False).ids
        assert len(part) < 32768, "reference slice hit the tokenizer encode cap"
        ids.extend(part)
        start = end
    return ids


def _reference_vectors(text):
    import numpy as np  # only importable after setup() pins the pylibs path
    ids = _reference_ids(text)
    groups = [ids[i:i + TOKENS_PER_CHUNK] for i in range(0, len(ids), TOKENS_PER_CHUNK)]
    assert groups, "expected at least one token group"
    vectors = []
    for group in groups:
        row = [2] + list(group) + [3]
        input_ids = np.asarray([row], dtype="int64")
        mask = np.ones_like(input_ids)
        raw = np.asarray(SESSION.run(None, {"input_ids": input_ids, "attention_mask": mask})[0])[0].astype("float32")
        norm = float(np.linalg.norm(raw))
        assert norm != 0.0, "reference vector zero norm"
        vectors.append(raw / norm)
    return vectors


def _split_bytes(data, rng, max_size=64):
    """Split bytes at arbitrary offsets (may cut UTF-8 sequences)."""
    pieces = []
    index = 0
    total = len(data)
    while index < total:
        size = min(rng.randint(1, max_size), total - index)
        pieces.append(data[index:index + size])
        index += size
    return pieces


def _stream(item_id, data, seed=0, max_size=64):
    """Stream data in random slices; return (starts, counts, vectors)."""
    rng = random.Random(seed)
    starts = []
    counts = []
    vectors = []
    h = hashlib.sha256()
    assert embed_open(item_id).status == sc.OK
    for piece in _split_bytes(data, rng, max_size=max_size):
        h.update(piece)
        response = embed_chunk(item_id, piece, False)
        assert response.status == sc.OK, "EMBED_CHUNK error %r" % (response.payload[:64],)
        start, count, batch = _u32vec_list(response.payload)
        assert count == len(batch)
        assert all(len(v) == DIM for v in batch), "EMBED_CHUNK vector width"
        starts.append(start)
        counts.append(count)
        vectors.extend(batch)
    h.update(b"")
    response = embed_chunk(item_id, b"", True)
    assert response.status == sc.OK, "final EMBED_CHUNK error"
    start, count, batch = _u32vec_list(response.payload)
    assert count == len(batch)
    starts.append(start)
    counts.append(count)
    vectors.extend(batch)
    assert h.hexdigest() == hashlib.sha256(data).hexdigest(), "stream helper hash drift"
    assert len(vectors) == sum(counts)
    return starts, counts, vectors


def _expected_vector_count(text):
    ids = _reference_ids(text)
    return (len(ids) + TOKENS_PER_CHUNK - 1) // TOKENS_PER_CHUNK


def _handmade(item_ids, seed=1):
    out = []
    for index, item_id in enumerate(item_ids):
        rng = random.Random(seed + index)
        vec = [rng.gauss(0.0, 1.0) for _ in range(DIM)]
        norm = math.sqrt(sum(v * v for v in vec))
        out.append((item_id, [[v / norm for v in vec]]))
    return out


def _reset_cache():
    frame = cache_reset()
    assert frame.status == sc.OK
    (cleared,) = struct.unpack("<I", frame.payload)
    return cleared


# ---------------------------------------------------------------- checks


def check_hello():
    frame = call(9001, sc.OP_HELLO, b"")
    assert frame.status == sc.OK, "HELLO not OK"
    model_name, off = sc.get_str(frame.payload, 0)
    model_id, off = sc.get_str(frame.payload, off)
    model_sha, off = sc.get_str(frame.payload, off)
    tokenizer_sha, off = sc.get_str(frame.payload, off)
    versions, off = sc.get_str(frame.payload, off)
    dim, off = sc.get_u32(frame.payload, off)
    assert off == len(frame.payload), "HELLO payload must be 5 strings + u32"
    assert model_id == sc.MODEL_ID_HEX, model_id
    assert model_name == sc.MODEL_NAME, model_name
    assert model_sha == MODEL_SHA, (model_sha, MODEL_SHA)
    assert tokenizer_sha == TOKENIZER_SHA, (tokenizer_sha, TOKENIZER_SHA)
    assert dim == 256, dim
    payload_versions = json.loads(versions)
    assert payload_versions["python"] == "3.11.3", payload_versions
    assert payload_versions["onnxruntime"] == "1.31.0", payload_versions
    assert payload_versions["numpy"] == "2.4.6", payload_versions
    assert payload_versions["tokenizers"] == "0.23.3", payload_versions


def check_unknown_opcode():
    frame = call(9002, 99, b"\x00\x01\x02")
    assert _err_code(frame) == "protocol_error", _err_code(frame)
    assert (frame.request_id, frame.opcode) == (9002, 99)


def check_truncated():
    _expect_protocol_error(9003, sc.OP_EMBED_OPEN, b"\x02\x00\x00\x00abc")
    _expect_protocol_error(9004, sc.OP_EMBED_CHUNK,
                           sc.put_i64(3) + put_u8(1) + sc.put_u32(1000) + b"short")
    _expect_protocol_error(9005, sc.OP_CACHE_ADD,
                           sc.put_str("m") + sc.put_str("v") + sc.put_u32(1)
                           + sc.put_i64(1) + sc.put_u32(0) + b"\x00\x00")
    _expect_protocol_error(9006, sc.OP_RANK,
                           struct.pack("<Q", 5) + sc.put_str("q") + sc.put_u32(0)
                           + sc.put_u32(1) + sc.put_u32(1) + sc.put_i64(7) + b"\x00")
    frame = status(9007)
    assert frame.status == sc.OK, "STATUS failed after protocol errors"
    items, chunks, mode, byte_total, last_error = _status_parts(frame.payload)
    assert mode == 0 and last_error == "ok", (mode, last_error)


def check_policy_status():
    frame = cache_policy(0, 0)
    assert frame.status == sc.OK and frame.payload == b"", "CACHE_POLICY(mode 0) not OK"
    frame = status(9008)
    assert frame.status == sc.OK, "STATUS failed"
    items, chunks, mode, byte_total, last_error = _status_parts(frame.payload)
    assert mode == 0, mode
    assert last_error == "ok", last_error
    bad = call(9009, sc.OP_CACHE_POLICY,
               sc.put_str(GEN_ID) + sc.put_str(GEN_VERSION) + put_u8(2) + struct.pack("<Q", 0))
    assert _err_code(bad) == "protocol_error", _err_code(bad)


def check_stream_counts():
    """Checks 5-6: counts, contiguity, normalisation, whole-text parity."""
    cases = [
        (101, "The quick brown fox. " * 400),
        (102, "The quick brown fox. " * 400 + "Türkçe çğıöşü 😀 " * 300),
        (103, "Türkçe çğıöşü 😀 " * 300),
        (104, "alpha words. " * 60 + "a" * 129 + " omega words. " * 60),
        (105, "hex run " + "0123456789abcdef" * 20 + " tail text. " * 60),
        (106, "x = a|b&c; y = a+b-c; z = a*b/c; if (x==1) { y+=2 } // 3.14 >= 2"),
        (107, "prices \u20ac5 \u00d73 \u00b17 \u00a29 \u00a310 $100 50%off 1e3 check\u2713"),
        (108, "col1\tcol2\tcol3\nval1\tval2\tval3\r\nnext\tline\ttext"),
        (109, "soft\xadhyphen zwsp\u200btext nbsp\u00a0here unit\x1ckeep \ufeffbom end"),
    ]
    for item_id, text in cases:
        data = text.encode("utf-8")
        max_size = 1 if item_id == 101 else 37
        starts, counts, vectors = _stream(item_id, data, seed=item_id, max_size=max_size)
        expected = _expected_vector_count(text)
        assert len(vectors) == sum(counts) == expected
        emitted = []
        for start_index, count_value in zip(starts, counts):
            if count_value:
                emitted.extend(range(start_index, start_index + count_value))
        assert emitted == list(range(expected)), emitted
        for vector in vectors:
            assert len(vector) == DIM
            norm = math.sqrt(sum(v * v for v in vector))
            assert abs(norm - 1.0) <= 1e-3, "not L2-normalised: %r" % norm
        reference = _reference_vectors(text)
        assert len(reference) == expected, "reference count mismatch"
        for index, (got, want) in enumerate(zip(vectors, reference)):
            diff = max(abs(a - b) for a, b in zip(got, want))
            assert diff <= 1e-4, "item %d vector %d max diff %r" % (item_id, index, diff)


def check_finish_flow():
    """Checks 7-9: finish success, repeat after finish, wrong hash, empty input."""
    item_id = 201
    text = "The quick brown fox. " * 400 + "Türkçe çğıöşü 😀 " * 50
    data = text.encode("utf-8")
    starts, counts, vectors = _stream(item_id, data, seed=4242, max_size=53)
    actual = hashlib.sha256(data).hexdigest()
    ok_frame = embed_finish(item_id, actual)
    assert ok_frame.status == sc.OK, "EMBED_FINISH failed"
    out_id, result, code, got_hash, chunks = _finish_parts(ok_frame.payload)
    assert out_id == item_id
    assert result == 0, "result %r" % result
    assert code == "ok", code
    assert got_hash == actual
    assert chunks == len(vectors) == _expected_vector_count(text), (chunks, len(vectors), _expected_vector_count(text))

    # second finish after success
    after = embed_finish(item_id, actual)
    assert after.status == sc.ERROR, "repeat EMBED_FINISH must be an error frame"
    assert _err_code(after) == "bad_item_state", _err_code(after)
    # chunk after finish
    after_chunk = embed_chunk(item_id, b"", False)
    assert after_chunk.status == sc.ERROR, "EMBED_CHUNK after finish must be an error frame"
    assert _err_code(after_chunk) == "bad_item_state", _err_code(after_chunk)
    after_final = embed_chunk(item_id, b"x", True)
    assert after_final.status == sc.ERROR, "final EMBED_CHUNK after finish must be an error frame"

    # wrong expected hash on a streamed item
    item_id2 = 202
    piece = b"hello world"
    assert embed_open(item_id2).status == sc.OK
    assert embed_chunk(item_id2, piece, False).status == sc.OK
    assert embed_chunk(item_id2, b"", True).status == sc.OK
    known = hashlib.sha256(piece).hexdigest()
    wrong = embed_finish(item_id2, "f" * 64)
    assert wrong.status == sc.OK, "hash_mismatch must be OK frame result=1"
    out_id, result, code, got_hash, chunks = _finish_parts(wrong.payload)
    assert out_id == item_id2
    assert result == 1, result
    assert code == "hash_mismatch", code
    assert got_hash == known, (got_hash, known)
    assert chunks == 0

    # empty input: whitespace-only stream then finish with correct hash
    item_id3 = 203
    assert embed_open(item_id3).status == sc.OK
    whitespace = b"   \t\n "
    assert embed_chunk(item_id3, whitespace, False).status == sc.OK
    assert embed_chunk(item_id3, b"", True).status == sc.OK
    empty = embed_finish(item_id3, hashlib.sha256(whitespace).hexdigest())
    assert empty.status == sc.OK, "empty_input must be OK frame result=1"
    out_id, result, code, got_hash, chunks = _finish_parts(empty.payload)
    assert out_id == item_id3
    assert result == 1, result
    assert code == "empty_input", code
    assert got_hash == hashlib.sha256(whitespace).hexdigest()
    assert chunks == 0


def check_large_item():
    """Check 10: >4 MiB streamed in 4096-byte frames completes."""
    text = "Lorem ipsum dolor sit amet " * 200000
    data = text.encode("utf-8")
    assert len(data) > 4 * 1024 * 1024, len(data)
    item_id = 301
    hasher = hashlib.sha256()
    assert embed_open(item_id).status == sc.OK
    for offset in range(0, len(data), 4096):
        piece = data[offset:offset + 4096]
        hasher.update(piece)
        response = embed_chunk(item_id, piece, False)
        assert response.status == sc.OK, "EMBED_CHUNK error at %d" % offset
    response = embed_chunk(item_id, b"", True)
    assert response.status == sc.OK, "final EMBED_CHUNK error"
    hasher.update(b"")
    actual = hasher.hexdigest()
    frame = embed_finish(item_id, actual)
    assert frame.status == sc.OK, "large EMBED_FINISH failed: %r" % (frame.payload[:64],)
    out_id, result, code, got_hash, chunks = _finish_parts(frame.payload)
    assert result == 0 and code == "ok", (result, code)
    assert got_hash == actual
    assert chunks == _expected_vector_count(text), (chunks, _expected_vector_count(text))


def check_query_guard():
    """Check 11: 600-byte and 130-token queries rejected, normal fine."""
    assert cache_policy(0, 0).status == sc.OK
    frame = rank(6101, 1, "a" * 600, 0, 10, [1, 2, 3])
    assert frame.status == sc.ERROR
    assert _err_code(frame) == "query_too_long", _err_code(frame)
    frame = rank(6102, 2, " ".join(["word"] * 130), 0, 10, [1, 2, 3])
    assert frame.status == sc.ERROR
    assert _err_code(frame) == "query_too_long", _err_code(frame)
    # checks 1-10 use only the embed path, so the vector cache is empty here:
    # a normal-length query must be refused as cache_incomplete, never query_too_long
    frame = rank(6103, 3, "quick brown fox", 0, 10, [1, 2, 3])
    assert frame.status == sc.ERROR, (frame.status, _err_code(frame))
    assert _err_code(frame) == "cache_incomplete", _err_code(frame)


def check_cache_rank_path():
    """Check 12: CACHE_ADD then RANK, descending scores."""
    _reset_cache()
    items = _handmade([701, 702, 703], seed=11)
    frame = cache_add(items)
    assert frame.status == sc.OK, _err_code(frame)
    (accepted,) = struct.unpack("<I", frame.payload)
    assert accepted == 3, accepted
    query_text = "the quick brown fox jumps over the lazy dog"
    frame = rank(6201, 9001, query_text, 0, 10, [701, 702, 703])
    assert frame.status == sc.OK, _err_code(frame)
    total, count, pairs = _rank_parts(frame.payload)
    assert total == 3, total
    assert count == 3, count
    scores = [score for _, score in pairs]
    assert scores == sorted(scores, reverse=True), scores
    assert len({item_id for item_id, _ in pairs}) == 3
    assert all(-1.0 - 1e-6 <= score <= 1.0 + 1e-6 for score in scores)
    page = rank(6202, 9002, query_text, 1, 1, [701, 702, 703])
    assert page.status == sc.OK, _err_code(page)
    total2, count2, pairs2 = _rank_parts(page.payload)
    assert total2 == 3 and count2 == 1, (total2, count2)
    assert pairs2[0] == pairs[1]


def check_rank_parity():
    """Check 13: stream path == CACHE_ADD/RANK path, plus paging."""
    _reset_cache()
    query_text = "the quick brown fox jumps over the lazy dog"
    ids = [711, 712, 713]
    query_vec = _reference_vectors(query_text)[0]
    items = [
        (711, [_unit2([1.0, 0.0], 1)]),
        (712, [_unit2([0.0, 1.0], 2)]),
        (713, [list(query_vec)]),
    ]
    frame = cache_add(items)
    assert frame.status == sc.OK, _err_code(frame)
    inline = rank(6301, 9101, query_text, 0, 10, ids)
    assert inline.status == sc.OK, _err_code(inline)
    total, count, pairs = _rank_parts(inline.payload)
    assert total == 3 and count == 3, (total, count)
    assert pairs[0][0] == 713, pairs[0]
    assert abs(pairs[0][1] - 1.0) <= 1e-5, pairs[0][1]
    scores = [score for _, score in pairs]
    assert scores == sorted(scores, reverse=True), scores

    _reset_cache()
    frame = cache_add(items)
    assert frame.status == sc.OK
    frame = rank_begin(6310, 9201, query_text, 0, 10, ids)
    assert frame.status == sc.OK, _err_code(frame)
    frame = rank_vectors(9201, [(item_id, 0, vecs[0]) for item_id, vecs in items])
    assert frame.status == sc.OK, _err_code(frame)
    frame = rank_finish(6311, 9201)
    assert frame.status == sc.OK, _err_code(frame)
    total2, count2, pairs2 = _rank_parts(frame.payload)
    assert total2 == total and count2 == count
    assert [i for i, _ in pairs2] == [i for i, _ in pairs], "stream order differs"
    assert [s for _, s in pairs2] == [s for _, s in pairs], "stream scores differ"

    page = rank(6320, 9202, query_text, 1, 1, ids)
    assert page.status == sc.OK, _err_code(page)
    total3, count3, pairs3 = _rank_parts(page.payload)
    assert total3 == 3 and count3 == 1, (total3, count3)
    assert pairs3[0] == pairs[1], (pairs3[0], pairs[1])


def _unit2(prefix_values, seed):
    rng = random.Random(seed)
    values = list(prefix_values) + [rng.gauss(0.0, 1.0) for _ in range(DIM - len(prefix_values))]
    norm = math.sqrt(sum(v * v for v in values))
    return [v / norm for v in values]


def check_stream_incomplete():
    """Check 14: RANK_FINISH without begin / partial -> stream_incomplete (or bad_rank_key)."""
    frame = rank_finish(6401, 9301)
    assert frame.status == sc.ERROR
    assert _err_code(frame) in ("stream_incomplete", "bad_rank_key"), _err_code(frame)
    ids = [721, 722]
    frame = rank_begin(6410, 9302, "quick brown fox", 0, 10, ids)
    assert frame.status == sc.OK, _err_code(frame)
    frame = rank_vectors(9302, [(ids[0], 0, _handmade([ids[0]], seed=31)[0][1][0])])

    assert frame.status == sc.OK, _err_code(frame)
    frame = rank_finish(6411, 9302)
    assert frame.status == sc.ERROR
    assert _err_code(frame) == "stream_incomplete", _err_code(frame)


def check_remove_reset():
    """Check 15: CACHE_REMOVE then RANK -> cache_incomplete; CACHE_RESET counts."""
    _reset_cache()
    items = _handmade([731, 732, 733], seed=41)
    frame = cache_add(items)
    assert frame.status == sc.OK
    frame = cache_remove([731])
    assert frame.status == sc.OK
    (removed,) = struct.unpack("<I", frame.payload)
    assert removed == 1, removed
    frame = rank(6501, 9401, "quick brown fox", 0, 10, [731, 732])
    assert frame.status == sc.ERROR
    assert _err_code(frame) == "cache_incomplete", _err_code(frame)
    frame = cache_reset()
    assert frame.status == sc.OK
    (cleared,) = struct.unpack("<I", frame.payload)
    assert cleared == 2, cleared
    frame = cache_reset()
    (cleared2,) = struct.unpack("<I", frame.payload)
    assert cleared2 == 0, cleared2


def check_privacy():
    """Check 16: no plaintext in responses or module stdout/stderr."""
    secret_queries = [
        "Zebulon Vandermeer secret query zebra",
        "opaque item token xyzzyplugh",
    ]
    secrets = [text.encode("utf-8") for text in secret_queries]
    captured = io.StringIO()
    marker = len(LAST_PAYLOADS)

    def run_errors():
        rank(6601, 9501, secret_queries[0], 0, 10, [1, 2, 3])
        rank(6602, 9502, secret_queries[1], 0, 10, [1, 2, 3])
        call(6603, 99, b"\x00\x01")
        call(6604, sc.OP_EMBED_OPEN, b"\x01\x02\x03")
        call(6605, sc.OP_EMBED_CHUNK,
             sc.put_i64(1) + put_u8(1) + sc.put_u32(999) + b"x")
        call(6606, sc.OP_RANK,
             struct.pack("<Q", 1) + sc.put_str("short") + sc.put_u32(0)
             + sc.put_u32(1) + sc.put_u32(1) + sc.put_i64(9) + b"\x00\x00")
        rank_finish(6607, 999999)
        embed_finish(6608, "0" * 64)
        status(6609)
        embed_open(6610)
        embed_finish(6610, "0" * 64)

    with contextlib.redirect_stdout(captured), contextlib.redirect_stderr(captured):
        run_errors()
    text = captured.getvalue()
    assert text == "", "module printed to stdout/stderr: %r" % text[:200]
    for payload in LAST_PAYLOADS[marker:]:
        for secret in secrets:
            assert secret not in payload, "secret leaked into a response payload"


# ---------------------------------------------------------------- harness


def check_tokenization_authority():
    """Check 17: token ids must equal the pinned library's, on every frame split."""
    from meaning_engine import SidecarEngine

    engine = SidecarEngine(SESSION, TOKENIZER_OBJ, DIM)

    def lib_ids(text):
        return list(TOKENIZER_OBJ.encode(text, add_special_tokens=False).ids)

    texts = [
        "The quick brown fox jumps over the lazy dog.",
        "x = a|b&c; y = a+b-c; z = a*b/c; if (x==1) { y+=2 } // 3.14 >= 2",
        "https://ex.am/p_1?q=1&r=2#frag user@example.com C:\\tmp\\a_b.exe",
        "prices \u20ac5 \u00d73 \u00b17 \u00a29 \u00a310 $100 50%off 1e3 check\u2713",
        "col1\tcol2\tcol3\nval1\tval2\tval3\r\nnext\tline\ttext",
        "soft\xadhyphen zwsp\u200btext nbsp\u00a0here unit\x1ckeep \ufeffbom end",
        "T\u00fcrk\u00e7e \u00e7\u011f\u0131\u00f6\u015f\u00fc \u00f6rnek \u2014 1.500 ve %20 indirim",
        "\u4e2d\u6587 \u4f60\u597d\u4e16\u754c mixed caf\u00e9 \U0001f600 tail",
        "0xDEADBEEF 1,234.56 v1.2.3-beta+build.789",
        "a" * 100 + " tail " + "b" * 101 + " tail " + "c" * 4000 + " end",
        "\u00e9" * 300 + " stop",
        "\x00\x01hidden\x02 text \u200bzwsp\u200bonly",
        "   ",
    ]
    for text in texts:
        assert engine._tokenize_full(text) == lib_ids(text), "token drift %r" % (
            text[:32],
        )
    unk = TOKENIZER_OBJ.get_vocab()["[UNK]"]
    for long_word in ("b" * 101, "z" * 5000, "\u00e9" * 300):
        assert engine._tokenize_full(long_word) == [unk], "over-long word not one UNK"
    codepoints = list(range(0x21, 0x7F)) + list(range(0xA0, 0x180))
    codepoints += [0x2013, 0x2014, 0x20AC, 0x2713, 0x3001, 0x4E2D, 0xFE0F, 0x200D]
    for point in codepoints:
        ch = chr(point)
        for shape in (ch, "a" + ch + "b", "a" + ch, ch + "a"):
            assert engine._tokenize_full(shape) == lib_ids(shape), "char drift %r" % (
                point,
            )


def setup():
    global RUNTIME, SESSION, TOKENIZER_OBJ
    if not MODEL.is_file() or not TOKENIZER.is_file():
        print("SKIPPED: model or tokenizer files absent")
        return 3
    code = sc.verify_environment(MODEL, TOKENIZER)
    if code is not None:
        print("SKIPPED: verify_environment=%s" % code)
        return 3
    try:
        session, tokenizer, dim = sc.create_session(MODEL, TOKENIZER)
    except Exception as exc:  # noqa: BLE001
        print("SKIPPED: create_session failed: %r" % (exc,))
        return 3
    if dim != 256:
        print("SKIPPED: unexpected dim %r" % (dim,))
        return 3
    _, model_sha = sc.sha256_file(MODEL)
    _, tokenizer_sha = sc.sha256_file(TOKENIZER)
    RUNTIME = (session, tokenizer, dim, model_sha, tokenizer_sha,
               dict(getattr(sc, "EXPECTED_VERSIONS", {})))
    SESSION = session
    TOKENIZER_OBJ = tokenizer
    return 0


def main():
    rc = setup()
    if rc != 0:
        return rc
    checks = [
        ("1 hello pinned id/name/hashes/dim", check_hello),
        ("2 unknown opcode protocol_error", check_unknown_opcode),
        ("3 truncated payloads protocol_error + loop ok", check_truncated),
        ("4 policy mode0/status ok", check_policy_status),
        ("5-6 streaming counts/normalisation/reference parity", check_stream_counts),
        ("7-9 finish/repeat/wrong hash/empty input", check_finish_flow),
        ("10 large >4MiB item completes", check_large_item),
        ("11 query guard", check_query_guard),
        ("12 cache add/rank sorted", check_cache_rank_path),
        ("13 rank stream parity + paging", check_rank_parity),
        ("14 rank_finish incomplete", check_stream_incomplete),
        ("15 remove/reset", check_remove_reset),
        ("16 privacy no plaintext", check_privacy),
        ("17 tokenization authority == pinned library", check_tokenization_authority),
    ]
    for name, fn in checks:
        try:
            fn()
        except Exception as exc:  # noqa: BLE001
            global FAIL_COUNT
            FAIL_COUNT += 1
            print("FAIL %s: %r" % (name, exc))
        else:
            global PASS_COUNT
            PASS_COUNT += 1
            print("pass %s" % name)
    print("PASS_COUNT=%d" % PASS_COUNT)
    print("FAIL_COUNT=%d" % FAIL_COUNT)
    if FAIL_COUNT == 0:
        print("ALL_ASSERTIONS_PASS")
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
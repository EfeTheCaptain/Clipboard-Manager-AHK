"""Meaning sidecar opcode handlers for SPEC §2.1.

build(proto) returns a {opcode: handler} table for every opcode except
HELLO (1) and SHUTDOWN (8), which the runtime owns. All handlers share one
lazily created SidecarEngine built from the runtime tuple. No logging, no
network; error payloads are fixed ASCII codes only and never contain item or
query text. Any malformed protocol input yields a protocol_error frame and
never crashes the main loop.
"""

from __future__ import annotations

import json
import struct

try:  # direct execution: python modules/meaning_sidecar.py
    from meaning_engine import SidecarEngine
except ImportError:  # package execution
    from .meaning_engine import SidecarEngine

U64_MAX = 0xFFFFFFFFFFFFFFFF
_CODE_PROTOCOL = "protocol_error"
_CODE_OK = "ok"
_CODE_CACHE_INCOMPLETE = "cache_incomplete"
_CODE_QUERY_TOO_LONG = "query_too_long"
_CODE_HASH_MISMATCH = "hash_mismatch"
_CODE_EMPTY_INPUT = "empty_input"
_CODE_STREAM_INCOMPLETE = "stream_incomplete"

_engine = None
_engine_session = None
_gen = None

# Proto sidecar primitives, bound by build().
_p = None


# ----------------------------------------------------------------------
# local little-endian helpers (proto supplies str/u32/i64 only)
# ----------------------------------------------------------------------

def _check_buf(data):
    if not isinstance(data, (bytes, bytearray, memoryview)):
        raise _ProtocolError("buffer must be bytes")
    return bytes(data)


def _check_offset(offset, size):
    if isinstance(offset, bool) or not isinstance(offset, int):
        raise _ProtocolError("offset must be int")
    if offset < 0 or offset > size:
        raise _ProtocolError("offset out of range")
    return offset


def put_u64(value):
    if isinstance(value, bool) or not isinstance(value, int):
        raise _ProtocolError("u64 must be int")
    if value < 0 or value > U64_MAX:
        raise _ProtocolError("u64 out of range")
    return struct.pack("<Q", value)


def get_u64(data, offset):
    data = _check_buf(data)
    offset = _check_offset(offset, len(data))
    if offset + 8 > len(data):
        raise _ProtocolError("u64 truncated")
    return struct.unpack_from("<Q", data, offset)[0], offset + 8


def put_f32(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise _ProtocolError("f32 value expected")
    return struct.pack("<f", float(value))


def read_raw(data, offset, count):
    data = _check_buf(data)
    offset = _check_offset(offset, len(data))
    if isinstance(count, bool) or not isinstance(count, int) or count < 0:
        raise _ProtocolError("raw count invalid")
    if offset + count > len(data):
        raise _ProtocolError("raw bytes truncated")
    return data[offset : offset + count], offset + count


def _put_u8(value):
    if isinstance(value, bool) or not isinstance(value, int):
        raise _ProtocolError("u8 must be int")
    if value < 0 or value > 0xFF:
        raise _ProtocolError("u8 out of range")
    return struct.pack("<B", value)


def _get_u8(data, offset):
    data = _check_buf(data)
    offset = _check_offset(offset, len(data))
    if offset + 1 > len(data):
        raise _ProtocolError("u8 truncated")
    return data[offset], offset + 1


def _require_full(payload, offset):
    if offset != len(payload):
        raise _ProtocolError("trailing payload bytes")


class _ProtocolError(Exception):
    """Malformed protocol input; always answered with protocol_error."""


# ----------------------------------------------------------------------
# frame response helpers
# ----------------------------------------------------------------------

def _err(frame, code, message):
    payload = _p.put_str(code) + _p.put_str(message)
    return _p.encode_frame(frame.request_id, frame.opcode, payload, _p.ERROR)


def _ack(frame):
    return _p.encode_frame(frame.request_id, frame.opcode, b"", _p.OK)


def _engine_error(frame, code):
    if not isinstance(code, str) or not code or code == _CODE_OK:
        code = _CODE_PROTOCOL
    return _err(frame, code, code)


# ----------------------------------------------------------------------
# shared engine (one instance, created lazily from the runtime tuple)
# ----------------------------------------------------------------------

def _get_engine(runtime):
    global _engine, _engine_session
    session = runtime[0]
    if _engine is None or _engine_session is not session:
        _engine = SidecarEngine(session, runtime[1], runtime[2])
        _engine_session = session
    return _engine


def _rank_gen():
    global _gen
    return _gen


# ----------------------------------------------------------------------
# parsing helpers
# ----------------------------------------------------------------------

def _parse_two_strs(payload):
    model_id, off = _p.get_str(payload, 0)
    input_version, off = _p.get_str(payload, off)
    return model_id, input_version, off


def _parse_rank_head(payload):
    rank_key, off = get_u64(payload, 0)
    query, off = _p.get_str(payload, off)
    offset, off = _p.get_u32(payload, off)
    limit, off = _p.get_u32(payload, off)
    candidate_count, off = _p.get_u32(payload, off)
    return rank_key, query, offset, limit, candidate_count, off


def _parse_candidate_ids(payload, off, candidate_count):
    ids = []
    for _ in range(candidate_count):
        item_id, off = _p.get_i64(payload, off)
        ids.append(item_id)
    return ids, off


# ----------------------------------------------------------------------
# embedding lifecycle handlers
# ----------------------------------------------------------------------

def _embed_open(frame, runtime):
    payload = frame.payload
    _model_id, _input_version, off = _parse_two_strs(payload)
    item_id, off = _p.get_i64(payload, off)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    if not engine.embed_open(item_id):
        return _engine_error(frame, engine.last_error)
    return _ack(frame)


def _embed_chunk(frame, runtime):
    payload = frame.payload
    item_id, off = _p.get_i64(payload, 0)
    final, off = _get_u8(payload, off)
    byte_length, off = _p.get_u32(payload, off)
    raw, off = read_raw(payload, off, byte_length)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    start, count, vectors = engine.embed_chunk(item_id, bool(final != 0), raw)
    if engine.last_error != _CODE_OK:
        return _engine_error(frame, engine.last_error)
    if count == 0:
        start = 0
    body = _p.put_u32(start) + _p.put_u32(count)
    for vec in vectors:
        body += vec
    return _p.encode_frame(frame.request_id, frame.opcode, body, _p.OK)


def _embed_finish(frame, runtime):
    payload = frame.payload
    item_id, off = _p.get_i64(payload, 0)
    expected_hash, off = _p.get_str(payload, off)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    ok, code, actual, chunks = engine.embed_finish(item_id, expected_hash)
    if ok:
        body = (
            _p.put_i64(item_id)
            + _put_u8(0)
            + _p.put_str(_CODE_OK)
            + _p.put_str(actual)
            + _p.put_u32(chunks)
        )
        return _p.encode_frame(frame.request_id, frame.opcode, body, _p.OK)
    if code in (_CODE_HASH_MISMATCH, _CODE_EMPTY_INPUT, _CODE_STREAM_INCOMPLETE):
        body = (
            _p.put_i64(item_id)
            + _put_u8(1)
            + _p.put_str(code)
            + _p.put_str(actual)
            + _p.put_u32(chunks)
        )
        return _p.encode_frame(frame.request_id, frame.opcode, body, _p.OK)
    return _err(frame, code, code)


# ----------------------------------------------------------------------
# cache handlers
# ----------------------------------------------------------------------

def _cache_policy(frame, runtime):
    payload = frame.payload
    model_id, input_version, off = _parse_two_strs(payload)
    mode, off = _get_u8(payload, off)
    max_bytes, off = get_u64(payload, off)
    _require_full(payload, off)
    if mode not in (0, 1):
        return _err(frame, _CODE_PROTOCOL, _CODE_PROTOCOL)
    engine = _get_engine(runtime)
    if not engine.set_policy(model_id, input_version, mode, max_bytes):
        return _err(frame, _CODE_PROTOCOL, _CODE_PROTOCOL)
    global _gen
    _gen = (model_id, input_version)
    return _ack(frame)


def _cache_add(frame, runtime):
    payload = frame.payload
    model_id, input_version, off = _parse_two_strs(payload)
    count, off = _p.get_u32(payload, off)
    vec_bytes = int(runtime[2]) * 4
    entries = []
    for _ in range(count):
        item_id, off = _p.get_i64(payload, off)
        chunk_count, off = _p.get_u32(payload, off)
        vecs = []
        for _ in range(chunk_count):
            vec, off = read_raw(payload, off, vec_bytes)
            vecs.append(vec)
        entries.append((item_id, vecs))
    _require_full(payload, off)
    engine = _get_engine(runtime)
    accepted = engine.cache_add(model_id, input_version, entries)
    return _p.encode_frame(frame.request_id, frame.opcode, _p.put_u32(accepted), _p.OK)


def _cache_remove(frame, runtime):
    payload = frame.payload
    model_id, input_version, off = _parse_two_strs(payload)
    count, off = _p.get_u32(payload, off)
    item_ids = []
    for _ in range(count):
        item_id, off = _p.get_i64(payload, off)
        item_ids.append(item_id)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    removed = engine.cache_remove(model_id, input_version, item_ids)
    return _p.encode_frame(frame.request_id, frame.opcode, _p.put_u32(removed), _p.OK)


def _cache_reset(frame, runtime):
    payload = frame.payload
    model_id, input_version, off = _parse_two_strs(payload)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    cleared = engine.reset_cache(model_id, input_version)
    return _p.encode_frame(frame.request_id, frame.opcode, _p.put_u32(cleared), _p.OK)


# ----------------------------------------------------------------------
# ranking handlers
# ----------------------------------------------------------------------

def _encode_rank_result(frame, total, page):
    body = _p.put_u32(total) + _p.put_u32(len(page))
    for item_id, score in page:
        body += _p.put_i64(item_id) + put_f32(score)
    return _p.encode_frame(frame.request_id, frame.opcode, body, _p.OK)


def _rank(frame, runtime):
    payload = frame.payload
    rank_key, query, offset, limit, candidate_count, off = _parse_rank_head(payload)
    ids, off = _parse_candidate_ids(payload, off, candidate_count)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    if not engine.query_guard(query):
        return _err(frame, _CODE_QUERY_TOO_LONG, _CODE_QUERY_TOO_LONG)
    _gen = _rank_gen()
    if _gen is None:
        return _err(frame, _CODE_CACHE_INCOMPLETE, _CODE_CACHE_INCOMPLETE)
    model_id, input_version = _gen
    ok, total, page = engine.rank(
        model_id, input_version, str(rank_key), query, offset, limit, ids
    )
    if not ok:
        return _engine_error(frame, engine.last_error)
    return _encode_rank_result(frame, total, page)


def _rank_begin(frame, runtime):
    payload = frame.payload
    rank_key, query, offset, limit, candidate_count, off = _parse_rank_head(payload)
    ids, off = _parse_candidate_ids(payload, off, candidate_count)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    if not engine.query_guard(query):
        return _err(frame, _CODE_QUERY_TOO_LONG, _CODE_QUERY_TOO_LONG)
    _gen = _rank_gen()
    if _gen is None:
        return _err(frame, _CODE_CACHE_INCOMPLETE, _CODE_CACHE_INCOMPLETE)
    model_id, input_version = _gen
    if not engine.rank_begin(
        model_id, input_version, str(rank_key), query, offset, limit, ids
    ):
        return _engine_error(frame, engine.last_error)
    return _ack(frame)


def _rank_vectors(frame, runtime):
    payload = frame.payload
    rank_key, off = get_u64(payload, 0)
    entry_count, off = _p.get_u32(payload, off)
    engine = _get_engine(runtime)
    vec_bytes = int(runtime[2]) * 4
    key = str(rank_key)
    if entry_count * (8 + 4 + vec_bytes) > len(payload) - off:
        return _err(frame, _CODE_PROTOCOL, _CODE_PROTOCOL)
    entries = []
    for _ in range(entry_count):
        item_id, off = _p.get_i64(payload, off)
        chunk_index, off = _p.get_u32(payload, off)
        vec, off = read_raw(payload, off, vec_bytes)
        entries.append((item_id, chunk_index, vec))
    _require_full(payload, off)
    for item_id, chunk_index, vec in entries:
        if not engine.rank_vectors(key, item_id, chunk_index, vec):
            return _engine_error(frame, engine.last_error)
    return _ack(frame)


def _rank_finish(frame, runtime):
    payload = frame.payload
    rank_key, off = get_u64(payload, 0)
    _require_full(payload, off)
    engine = _get_engine(runtime)
    ok, total, page = engine.rank_finish(str(rank_key))
    if not ok:
        return _engine_error(frame, engine.last_error)
    return _encode_rank_result(frame, total, page)


# ----------------------------------------------------------------------
# status handler
# ----------------------------------------------------------------------

def _status(frame, runtime):
    payload = frame.payload
    if len(payload) != 0:
        raise _ProtocolError("status payload must be empty")
    engine = _get_engine(runtime)
    items, chunks, mode, byte_total, last_error = engine.status()
    body = (
        _p.put_u32(items)
        + _p.put_u32(chunks)
        + _put_u8(mode)
        + put_u64(byte_total)
        + _p.put_str(last_error)
    )
    return _p.encode_frame(frame.request_id, frame.opcode, body, _p.OK)


# ----------------------------------------------------------------------
# dispatch wrapper and table builder
# ----------------------------------------------------------------------

def _wrap(handler):
    def inner(frame, runtime):
        try:
            return handler(frame, runtime)
        except Exception:
            return _err(frame, _CODE_PROTOCOL, _CODE_PROTOCOL)

    return inner


def build(proto):
    """Bind the proto sidecar namespace; return {opcode: handler} table.

    Registers every opcode except HELLO and SHUTDOWN.
    """
    global _p
    _p = proto
    return {
        proto.OP_EMBED_OPEN: _wrap(_embed_open),
        proto.OP_CACHE_RESET: _wrap(_cache_reset),
        proto.OP_CACHE_ADD: _wrap(_cache_add),
        proto.OP_CACHE_REMOVE: _wrap(_cache_remove),
        proto.OP_RANK: _wrap(_rank),
        proto.OP_STATUS: _wrap(_status),
        proto.OP_EMBED_CHUNK: _wrap(_embed_chunk),
        proto.OP_EMBED_FINISH: _wrap(_embed_finish),
        proto.OP_CACHE_POLICY: _wrap(_cache_policy),
        proto.OP_RANK_BEGIN: _wrap(_rank_begin),
        proto.OP_RANK_VECTORS: _wrap(_rank_vectors),
        proto.OP_RANK_FINISH: _wrap(_rank_finish),
    }

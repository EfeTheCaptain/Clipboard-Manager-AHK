"""Meaning sidecar frame codec, environment verifier, and runtime main loop.

Pure frame encoding/decoding plus lazy runtime session helpers. onnxruntime,
numpy and tokenizers are imported inside create_session only, so the codec and
environment checks run without the runtime installed. Little-endian throughout.
No I/O at module import time; main() owns the pipe loop and never logs content.
"""

import argparse
import hashlib
import json
import struct
import sys
from importlib.metadata import version as metadata_version
from pathlib import Path

_LOCAL_DIR = Path(__file__).resolve().parent
if str(_LOCAL_DIR) not in sys.path:
    sys.path.insert(0, str(_LOCAL_DIR))
from meaning_handlers import build as _build_handlers

MAX_FRAME_BYTES = 67108864
FRAME_HEADER = 12  # u32 length + u32 request_id + u8 opcode + u8 status + u16 reserved
BODY_MIN = 8  # request_id + opcode + status + reserved

OP_HELLO = 1
OP_EMBED_OPEN = 2
OP_CACHE_RESET = 3
OP_CACHE_ADD = 4
OP_CACHE_REMOVE = 5
OP_RANK = 6
OP_STATUS = 7
OP_SHUTDOWN = 8
OP_EMBED_CHUNK = 9
OP_EMBED_FINISH = 10
OP_CACHE_POLICY = 11
OP_RANK_BEGIN = 12
OP_RANK_VECTORS = 13
OP_RANK_FINISH = 14

OK = 0
ERROR = 1

MODEL_ID_HEX = "c18167b8f244c1bc6de21ce9b710bac8a29c4615"
MODEL_NAME = "bekko-static-embedding-v1@" + MODEL_ID_HEX + ":int8-d256"
MODEL_EXPECTED = (52000965, "b79091ffcc23d499ea0dcc52d6d08e4aecccd1ca8b866d5c02e1f5c082d23158")
TOKENIZER_EXPECTED = (5104874, "308823060352e35bf9fff6b42ef343f31cc68fa800e284568cc44e9cc0f70a73")

EXPECTED_VERSIONS = {
    "python": "3.11.3",
    "onnxruntime": "1.31.0",
    "numpy": "2.4.6",
    "tokenizers": "0.23.3",
}

_ENV_MISSING = "env_missing"
_MODEL_HASH_MISMATCH = "model_hash_mismatch"
_TOKENIZER_HASH_MISMATCH = "tokenizer_hash_mismatch"
_RUNTIME_VERSION_MISMATCH = "runtime_version_mismatch"


class ProtocolError(Exception):
    """Raised when a frame or payload violates the protocol."""

    def __init__(self, what):
        message = str(what)
        if not message.startswith("protocol_error"):
            message = "protocol_error: " + message
        super().__init__(message)


class _Shutdown(Exception):
    """Internal signal raised by handle_frame on OP_SHUTDOWN."""


class Frame:
    __slots__ = ("request_id", "opcode", "status", "payload")

    def __init__(self, request_id, opcode, status, payload):
        self.request_id = request_id
        self.opcode = opcode
        self.status = status
        self.payload = payload

    def __eq__(self, other):
        return (
            isinstance(other, Frame)
            and self.request_id == other.request_id
            and self.opcode == other.opcode
            and self.status == other.status
            and self.payload == other.payload
        )

    def __repr__(self):
        return "Frame(request_id=%r, opcode=%r, status=%r, payload=%r)" % (
            self.request_id,
            self.opcode,
            self.status,
            self.payload,
        )


def _require_int(value, what, minimum, maximum):
    if isinstance(value, bool) or not isinstance(value, int):
        raise ProtocolError(what + " must be int")
    if value < minimum or value > maximum:
        raise ProtocolError(what + " out of range")
    return value


def _require_bytes(payload, what="payload"):
    if not isinstance(payload, (bytes, bytearray, memoryview)):
        raise ProtocolError(what + " must be bytes")
    return bytes(payload)


def encode_frame(request_id, opcode, payload=b"", status=0):
    """Encode one little-endian frame and return its bytes."""
    request_id = _require_int(request_id, "request_id", 0, 0xFFFFFFFF)
    opcode = _require_int(opcode, "opcode", 0, 0xFF)
    status = _require_int(status, "status", 0, 1)
    payload = _require_bytes(payload, "payload")
    if status > 1:
        raise ProtocolError("status out of range")
    length = BODY_MIN + len(payload)
    if length > MAX_FRAME_BYTES:
        raise ProtocolError("frame too large")
    header = struct.pack("<IIBBH", length, request_id, opcode, status, 0)
    return header + payload


def decode_frame(data):
    """Decode one little-endian frame and return a Frame object."""
    if not isinstance(data, (bytes, bytearray, memoryview)):
        raise ProtocolError("frame must be bytes")
    data = bytes(data)
    if len(data) < FRAME_HEADER:
        raise ProtocolError("frame too short")
    (length,) = struct.unpack_from("<I", data, 0)
    if length < BODY_MIN:
        raise ProtocolError("frame length too short")
    if length > MAX_FRAME_BYTES:
        raise ProtocolError("frame too large")
    if length + 4 != len(data):
        raise ProtocolError("frame size mismatch")
    request_id = struct.unpack_from("<I", data, 4)[0]
    opcode = data[8]
    status = data[9]
    if status not in (OK, ERROR):
        raise ProtocolError("invalid status")
    reserved = struct.unpack_from("<H", data, 10)[0]
    if reserved != 0:
        raise ProtocolError("non-zero reserved")
    payload = data[FRAME_HEADER : 4 + length]
    return Frame(request_id, opcode, status, payload)


def put_str(value):
    """Encode a str as u32 UTF-8 byte length + UTF-8 bytes."""
    if not isinstance(value, str):
        raise ProtocolError("str expected")
    try:
        encoded = value.encode("utf-8")
    except UnicodeEncodeError as exc:
        raise ProtocolError("invalid utf-8") from exc
    if len(encoded) > 0xFFFFFFFF:
        raise ProtocolError("string too large")
    return struct.pack("<I", len(encoded)) + encoded


def get_str(data, offset):
    """Decode a str from data at offset; return (value, next_offset)."""
    if not isinstance(data, (bytes, bytearray, memoryview)):
        raise ProtocolError("buffer must be bytes")
    data = bytes(data)
    offset = _require_int(offset, "offset", 0, len(data))
    if offset + 4 > len(data):
        raise ProtocolError("string length truncated")
    (count,) = struct.unpack_from("<I", data, offset)
    start = offset + 4
    if count > len(data) - start:
        raise ProtocolError("string length claim exceeding buffer")
    raw = data[start : start + count]
    try:
        value = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ProtocolError("invalid utf-8") from exc
    return value, start + count


def put_u32(value):
    value = _require_int(value, "u32", 0, 0xFFFFFFFF)
    return struct.pack("<I", value)


def get_u32(data, offset):
    if not isinstance(data, (bytes, bytearray, memoryview)):
        raise ProtocolError("buffer must be bytes")
    data = bytes(data)
    offset = _require_int(offset, "offset", 0, len(data))
    if offset + 4 > len(data):
        raise ProtocolError("u32 truncated")
    return struct.unpack_from("<I", data, offset)[0], offset + 4


def put_i64(value):
    value = _require_int(value, "i64", -2**63, 2**63 - 1)
    return struct.pack("<q", value)


def get_i64(data, offset):
    if not isinstance(data, (bytes, bytearray, memoryview)):
        raise ProtocolError("buffer must be bytes")
    data = bytes(data)
    offset = _require_int(offset, "offset", 0, len(data))
    if offset + 8 > len(data):
        raise ProtocolError("i64 truncated")
    return struct.unpack_from("<q", data, offset)[0], offset + 8


def put_f32_array(values):
    if not isinstance(values, (list, tuple)):
        raise ProtocolError("f32 array expected")
    for item in values:
        if isinstance(item, bool) or not isinstance(item, (int, float)):
            raise ProtocolError("f32 value expected")
    count = len(values)
    if count > 0xFFFFFFFF:
        raise ProtocolError("f32 array too large")
    return struct.pack("<" + "f" * count, *[float(v) for v in values])


def get_f32_array(data, offset, count):
    if not isinstance(data, (bytes, bytearray, memoryview)):
        raise ProtocolError("buffer must be bytes")
    data = bytes(data)
    offset = _require_int(offset, "offset", 0, len(data))
    count = _require_int(count, "count", 0, len(data))
    if offset + count * 4 > len(data):
        raise ProtocolError("f32 truncated")
    values = list(struct.unpack_from("<" + "f" * count, data, offset))
    return values, offset + count * 4


def sha256_file(path):
    digest = hashlib.sha256()
    size = 0
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
            size += len(chunk)
    return size, digest.hexdigest()


def verify_environment(model_path, tokenizer_path):
    """Check model/tokenizer existence, exact size+sha256, and runtime versions.

    Returns None on success, or one of env_missing / model_hash_mismatch /
    tokenizer_hash_mismatch / runtime_version_mismatch on failure. No install,
    no network, no user-data discovery.
    """
    model_path = Path(model_path)
    tokenizer_path = Path(tokenizer_path)

    if not model_path.is_file():
        return _ENV_MISSING
    size, digest = sha256_file(model_path)
    if (size, digest) != MODEL_EXPECTED:
        return _MODEL_HASH_MISMATCH

    if not tokenizer_path.is_file():
        return _ENV_MISSING
    size, digest = sha256_file(tokenizer_path)
    if (size, digest) != TOKENIZER_EXPECTED:
        return _TOKENIZER_HASH_MISMATCH

    expected_python = tuple(int(part) for part in EXPECTED_VERSIONS["python"].split("."))
    if tuple(sys.version_info[:3]) != expected_python:
        return _RUNTIME_VERSION_MISMATCH

    for name in ("onnxruntime", "numpy"):
        try:
            actual = metadata_version(name)
        except Exception:
            return _RUNTIME_VERSION_MISMATCH
        if actual != EXPECTED_VERSIONS[name]:
            return _RUNTIME_VERSION_MISMATCH

    try:
        actual = metadata_version("tokenizers")
    except Exception:
        actual = None
    if actual is not None and actual != EXPECTED_VERSIONS["tokenizers"]:
        return _RUNTIME_VERSION_MISMATCH

    return None


def _repo_root():
    return Path(__file__).resolve().parent.parent


def create_session(model_path, tokenizer_path):
    """Lazily import the runtime and build an ONNX inference session.

    Returns (session, tokenizer, dim) with dim asserted to 256.
    """
    pylibs = _repo_root() / "experiments" / "embedding_spike" / "pylibs"
    if pylibs.is_dir() and str(pylibs) not in sys.path:
        sys.path.insert(0, str(pylibs))

    import onnxruntime as ort
    from tokenizers import Tokenizer
    import numpy as np  # noqa: F401  (runtime dependency, kept for parity)

    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    options.inter_op_num_threads = 1
    options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
    options.enable_mem_pattern = False
    options.add_session_config_entry("session.arena_extend_strategy", "kSameAsRequested")

    session = ort.InferenceSession(
        str(model_path), sess_options=options, providers=["CPUExecutionProvider"]
    )
    tokenizer = Tokenizer.from_file(str(tokenizer_path))
    outputs = session.get_outputs()
    if not outputs:
        raise ProtocolError("model has no outputs")
    dim = int(outputs[0].shape[-1])
    assert dim == 256, "embedding dim must be 256"
    return session, tokenizer, dim


def _runtime_versions():
    versions = {"python": "%d.%d.%d" % sys.version_info[:3]}
    for name in ("onnxruntime", "numpy", "tokenizers"):
        try:
            versions[name] = metadata_version(name)
        except Exception:
            versions[name] = "missing"
    return versions


def _handle_hello(frame, runtime):
    model_sha = runtime[3] if len(runtime) > 3 else ""
    tokenizer_sha = runtime[4] if len(runtime) > 4 else ""
    versions = runtime[5] if len(runtime) > 5 else {}
    payload = b"".join(
        [
            put_str(MODEL_NAME),
            put_str(MODEL_ID_HEX),
            put_str(model_sha),
            put_str(tokenizer_sha),
            put_str(json.dumps(versions, sort_keys=True)),
            put_u32(256),
        ]
    )
    return encode_frame(frame.request_id, OP_HELLO, payload, OK)


def _handle_shutdown(frame, runtime):
    raise _Shutdown()


_HANDLERS = {
    OP_HELLO: _handle_hello,
    OP_SHUTDOWN: _handle_shutdown,
}
_HANDLERS.update(_build_handlers(sys.modules[__name__]))


def handle_frame(frame, runtime):
    """Dispatch a decoded frame against the opcode table; return response bytes."""
    handler = _HANDLERS.get(frame.opcode)
    if handler is None:
        payload = put_str("protocol_error") + put_str("unknown_opcode")
        return encode_frame(frame.request_id, frame.opcode, payload, ERROR)
    return handler(frame, runtime)


def _read_exact(handle, count):
    chunks = []
    remaining = count
    while remaining > 0:
        chunk = handle.read(remaining)
        if not chunk:
            break
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


def main():
    parser = argparse.ArgumentParser(description="Meaning sidecar main loop")
    parser.add_argument("--model", required=True)
    parser.add_argument("--tokenizer", required=True)
    parser.add_argument("--pipe", required=True)
    args = parser.parse_args()

    code = verify_environment(args.model, args.tokenizer)
    if code is not None:
        return 1

    session, tokenizer, dim = create_session(args.model, args.tokenizer)
    _, model_sha = sha256_file(args.model)
    _, tokenizer_sha = sha256_file(args.tokenizer)
    runtime = (session, tokenizer, dim, model_sha, tokenizer_sha, _runtime_versions())

    with open(args.pipe, "r+b", buffering=0) as pipe:
        while True:
            header = _read_exact(pipe, 4)
            if len(header) < 4:
                break
            (length,) = struct.unpack("<I", header)
            if length > MAX_FRAME_BYTES or length < BODY_MIN:
                break
            body = _read_exact(pipe, length)
            if len(body) < length:
                break
            frame = decode_frame(header + body)
            try:
                response = handle_frame(frame, runtime)
            except _Shutdown:
                break
            pipe.write(response)
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Stdlib-only tests for modules/meaning_sidecar.py (no subprocess, no pipes)."""

import json
import struct
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "modules"))

from meaning_sidecar import (  # noqa: E402
    MAX_FRAME_BYTES,
    OP_HELLO,
    OP_SHUTDOWN,
    ProtocolError,
    decode_frame,
    encode_frame,
    get_f32_array,
    get_i64,
    get_str,
    get_u32,
    put_f32_array,
    put_i64,
    put_str,
    put_u32,
    verify_environment,
)

PASS_COUNT = 0
FAIL_COUNT = 0


def check(name, fn):
    global PASS_COUNT, FAIL_COUNT
    try:
        fn()
    except Exception as exc:  # noqa: BLE001
        FAIL_COUNT += 1
        print("FAIL %s: %r" % (name, exc))
    else:
        PASS_COUNT += 1
        print("pass %s" % name)


def expect_protocol_error(name, fn):
    global PASS_COUNT, FAIL_COUNT
    try:
        fn()
    except ProtocolError:
        PASS_COUNT += 1
        print("pass %s" % name)
    except Exception as exc:  # noqa: BLE001
        FAIL_COUNT += 1
        print("FAIL %s: wrong error %r" % (name, exc))
    else:
        FAIL_COUNT += 1
        print("FAIL %s: no error raised" % name)


def test_hello_frame():
    frame = encode_frame(1, OP_HELLO, b"", 0)
    assert frame == bytes(
        [0x08, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00]
    )


def test_str_ascii_round_trip():
    value = "hello"
    blob = put_str(value)
    out, nxt = get_str(blob, 0)
    assert out == value
    assert nxt == len(blob)


def test_str_turkish_round_trip():
    value = "I\u0130\u015e"
    assert len(value.encode("utf-8")) == 5
    blob = put_str(value)
    out, nxt = get_str(blob, 0)
    assert out == value
    assert nxt == len(blob)


def test_str_empty_round_trip():
    out, nxt = get_str(put_str(""), 0)
    assert out == ""
    assert nxt == 4


def test_i64_round_trips():
    for value in (-1, -9223372036854775808, 9223372036854775807, 0):
        out, nxt = get_i64(put_i64(value), 0)
        assert out == value
        assert nxt == 8


def test_u32_max_round_trip():
    out, nxt = get_u32(put_u32(0xFFFFFFFF), 0)
    assert out == 0xFFFFFFFF
    assert nxt == 4


def test_f32_array_round_trip():
    values = [0.5, -1.25, 0.0]
    blob = put_f32_array(values)
    assert blob == struct.pack("<III", 0x3F000000, 0xBFA00000, 0x00000000)
    out, nxt = get_f32_array(blob, 0, 3)
    assert out == values
    assert nxt == len(blob)


def test_decode_zero_length():
    expect_protocol_error("zero length", lambda: decode_frame(b"\x00" * 12))


def test_decode_oversized_length_claim():
    expect_protocol_error(
        "oversized length claim",
        lambda: decode_frame(b"\xff\xff\xff\xff" + b"\x00" * 8),
    )


def test_decode_reserved_nonzero():
    expect_protocol_error(
        "reserved nonzero",
        lambda: decode_frame(struct.pack("<IIBBH", 8, 1, 1, 0, 1)),
    )


def test_decode_status_two():
    expect_protocol_error(
        "status 2",
        lambda: decode_frame(struct.pack("<IIBBH", 8, 1, 1, 2, 0)),
    )


def test_decode_trailing_extra_byte():
    good = encode_frame(1, OP_HELLO, b"", 0)
    expect_protocol_error(
        "trailing extra byte", lambda: decode_frame(good + b"\x00")
    )


def test_get_str_length_claim_exceeds_buffer():
    expect_protocol_error(
        "string length claim exceeding buffer",
        lambda: get_str(b"\x05\x00\x00\x00\x61", 0),
    )


def test_verify_wrong_size_model():
    with tempfile.TemporaryDirectory() as directory:
        model = Path(directory) / "model.onnx"
        tokenizer = Path(directory) / "tokenizer.json"
        model.write_bytes(b"x" * (MODEL_SIZE + 1))
        tokenizer.write_bytes(b"x" * TOKENIZER_SIZE)
        code = verify_environment(model, tokenizer)
        assert code == "model_hash_mismatch", code


def test_verify_missing_path():
    code = verify_environment(
        Path("/nonexistent/meaning/model.onnx"),
        Path("/nonexistent/meaning/tokenizer.json"),
    )
    assert code == "env_missing", code


MODEL_SIZE = 52000965
TOKENIZER_SIZE = 5104874


def test_real_model_skip():
    repo = Path(__file__).resolve().parent.parent
    model = repo / "experiments" / "embedding_spike" / "models" / "bekko" / "model_int8_dim256.onnx"
    tokenizer = repo / "experiments" / "embedding_spike" / "models" / "bekko" / "tokenizer.json"
    if not (model.exists() and tokenizer.exists()):
        print("SKIP_REAL_MODEL files absent")


def main():
    checks = [
        ("hello frame bytes", test_hello_frame),
        ("str ascii round trip", test_str_ascii_round_trip),
        ("str turkish round trip", test_str_turkish_round_trip),
        ("str empty round trip", test_str_empty_round_trip),
        ("i64 round trips", test_i64_round_trips),
        ("u32 max round trip", test_u32_max_round_trip),
        ("f32 array round trip", test_f32_array_round_trip),
        ("decode zero length", test_decode_zero_length),
        ("decode oversized length claim", test_decode_oversized_length_claim),
        ("decode reserved nonzero", test_decode_reserved_nonzero),
        ("decode status 2", test_decode_status_two),
        ("decode trailing extra byte", test_decode_trailing_extra_byte),
        ("get_str length claim exceeds buffer", test_get_str_length_claim_exceeds_buffer),
        ("verify wrong size model", test_verify_wrong_size_model),
        ("verify missing path", test_verify_missing_path),
    ]
    for name, fn in checks:
        check(name, fn)
    test_real_model_skip()
    print("PASS_COUNT=%d" % PASS_COUNT)
    print("FAIL_COUNT=%d" % FAIL_COUNT)
    if FAIL_COUNT == 0:
        print("ALL_ASSERTIONS_PASS")
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())

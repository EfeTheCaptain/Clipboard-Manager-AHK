"""Sidecar semantic work-state engine.

Self-contained module. numpy is imported lazily inside code paths that need
it. No local imports, no network, no downloads, no logging. Error strings
never contain item or query text; only fixed error codes are surfaced.
"""

from __future__ import annotations

import codecs
import hashlib
import heapq
import unicodedata
from collections import OrderedDict

_CLS_ID = 2
_SEP_ID = 3
_MAX_CONTENT_TOKENS = 126
_MAX_QUERY_BYTES = 512
_MAX_HELD_RUN = 100
_MAX_BATCH_CHARS = 8192
_MAX_CHAR_CACHE = 4096

ERR_OK = "ok"
ERR_QUERY_TOO_LONG = "query_too_long"
ERR_CACHE_INCOMPLETE = "cache_incomplete"
ERR_STREAM_INCOMPLETE = "stream_incomplete"
ERR_HASH_MISMATCH = "hash_mismatch"
ERR_EMPTY_INPUT = "empty_input"
ERR_STREAM_TOKENIZATION_UNSUPPORTED = "stream_tokenization_unsupported"
ERR_VECTOR_LENGTH_MISMATCH = "vector_length_mismatch"
ERR_BAD_ITEM_STATE = "bad_item_state"
ERR_BAD_RANK_KEY = "bad_rank_key"


def _is_ws(ch: str) -> bool:
    """Whitespace the pinned tokenizer always breaks words at, token-free."""
    return unicodedata.category(ch)[0] == "Z" or ch in "\t\n\r"


class _ItemState:
    __slots__ = (
        "hasher",
        "decoder",
        "run",
        "words",
        "batch_len",
        "word_len",
        "word_over",
        "chunk",
        "emitted",
        "vectors",
        "final_seen",
        "finalized",
    )

    def __init__(self) -> None:
        self.hasher = hashlib.sha256()
        self.decoder = codecs.getincrementaldecoder("utf-8")()
        self.words: list = []
        self.batch_len = 0
        self.run: list = []
        self.word_len = 0
        self.word_over = False
        self.chunk: list[int] = []
        self.emitted = 0
        self.vectors: list = []
        self.final_seen = False
        self.finalized = False


class SidecarEngine:
    def __init__(self, session, tokenizer, dim) -> None:
        self._session = session
        self._tokenizer = tokenizer
        self._dim = int(dim)
        self.last_error = ERR_OK
        self._mode = 0
        self._max_bytes = 0
        self._cache: dict = {}
        self._ranks: dict = {}
        self._items: dict = {}
        self._trie = None
        self._unk = None
        self._detach_cache: dict = {}
        self._clen_cache: dict = {}
        self._probe_a = None
        self._probe_b = None

    # ------------------------------------------------------------------
    # internal helpers
    # ------------------------------------------------------------------

    def _set_err(self, code: str) -> None:
        self.last_error = code

    def _build_vocab(self) -> bool:
        try:
            vocab = self._tokenizer.get_vocab()
        except Exception:
            self._trie = None
            self._unk = None
            self._set_err(ERR_STREAM_TOKENIZATION_UNSUPPORTED)
            return False
        trie = {}
        for tok, tid in vocab.items():
            trie[tok] = tid
        self._trie = trie
        unk = getattr(self._tokenizer, "unk_token_id", None)
        if unk is None:
            unk = vocab.get("[UNK]")
        self._unk = unk
        if self._unk is None:
            self._trie = None
            self._set_err(ERR_STREAM_TOKENIZATION_UNSUPPORTED)
            return False
        self._set_err(ERR_OK)
        return True

    def _ensure_vocab(self) -> bool:
        if self._trie is None:
            return self._build_vocab()
        return True

    def _encode_ids(self, text: str):
        try:
            return list(self._tokenizer.encode(text, add_special_tokens=False).ids)
        except Exception:
            self._set_err(ERR_STREAM_TOKENIZATION_UNSUPPORTED)
            return None

    def _detach(self, ch: str) -> bool:
        """True if this character always stands alone as its own word."""
        if not self._ensure_vocab():
            return False
        hit = self._detach_cache.get(ch)
        if hit is not None:
            return hit
        if self._probe_a is None:
            self._probe_a = self._encode_ids("a")
            self._probe_b = self._encode_ids("b")
        only = self._encode_ids(ch)
        hit = False
        if only and self._probe_a and self._probe_b:
            joined = self._encode_ids("a" + ch + "b")
            hit = joined == self._probe_a + only + self._probe_b
        if len(self._detach_cache) < _MAX_CHAR_CACHE:
            self._detach_cache[ch] = bool(hit)
        return bool(hit)

    def _clen(self, ch: str) -> int:
        """Length of this character after the library's own NFD, mark-strip, lower."""
        hit = self._clen_cache.get(ch)
        if hit is None:
            decomposed = unicodedata.normalize("NFD", ch)
            decomposed = "".join(
                x for x in decomposed if unicodedata.category(x) != "Mn"
            ).lower()
            hit = len(decomposed)
            if len(self._clen_cache) < _MAX_CHAR_CACHE:
                self._clen_cache[ch] = hit
        return hit

    def _emit_ids(self, st, ids, out, direct: bool) -> bool:
        if direct:
            out.extend(ids)
            return True
        return self._feed_tokens(st, ids, out)

    def _flush_words(self, st, out, direct: bool = False) -> bool:
        if not st.words:
            return True
        ids = self._encode_ids(" ".join(st.words))
        st.words = []
        st.batch_len = 0
        if ids is None:
            return False
        return self._emit_ids(st, ids, out, direct)

    def _end_word(self, st, out, direct: bool = False) -> bool:
        if st.word_over:
            st.word_over = False
        elif st.run:
            st.words.append("".join(st.run))
            st.batch_len += len(st.run) + 1
            st.run = []
            st.word_len = 0
            if st.batch_len >= _MAX_BATCH_CHARS:
                return self._flush_words(st, out, direct)
        st.run = []
        st.word_len = 0
        return True

    def _push_char(self, st, ch: str, out, direct: bool = False) -> bool:
        if _is_ws(ch):
            return self._end_word(st, out, direct)
        if self._detach(ch):
            if not self._end_word(st, out, direct):
                return False
            st.words.append(ch)
            st.batch_len += 2
            if st.batch_len >= _MAX_BATCH_CHARS:
                return self._flush_words(st, out, direct)
            return True
        if st.word_over:
            return True
        st.run.append(ch)
        st.word_len += self._clen(ch)
        if st.word_len > _MAX_HELD_RUN:
            if not self._flush_words(st, out, direct):
                return False
            if not self._ensure_vocab():
                return False
            if not self._emit_ids(st, [self._unk], out, direct):
                return False
            st.run = []
            st.word_len = 0
            st.word_over = True
        return True

    def _tokenize_full(self, text: str):
        """Canonical tokenization: identical to one whole-document library encode."""
        if not self._ensure_vocab():
            return None
        tokens: list = []
        st = _ItemState()
        for ch in text:
            if not self._push_char(st, ch, tokens, True):
                return None
        if not self._end_word(st, tokens, True):
            return None
        if not self._flush_words(st, tokens, True):
            return None
        return tokens

    def _embed_tokens(self, ids):
        try:
            import numpy as np
        except Exception:
            return None
        arr = np.array([_CLS_ID] + list(ids) + [_SEP_ID], dtype=np.int64)
        arr = arr.reshape(1, -1)
        mask = np.ones_like(arr)
        try:
            out = self._session.run(
                None, {"input_ids": arr, "attention_mask": mask}
            )[0]
        except Exception:
            return None
        vec = out[0]
        if getattr(vec, "shape", ()) != (self._dim,):
            self._set_err(ERR_VECTOR_LENGTH_MISMATCH)
            return None
        norm = float(np.linalg.norm(vec))
        if norm == 0.0:
            self._set_err(ERR_VECTOR_LENGTH_MISMATCH)
            return None
        return (vec / norm).astype(np.float32)

    def query_guard(self, query) -> bool:
        """True query may embedded. Sets query_too_long otherwise."""
        if not isinstance(query, str):
            self._set_err(ERR_QUERY_TOO_LONG)
            return False
        q = query.strip()
        if len(q.encode("utf-8")) > _MAX_QUERY_BYTES:
            self._set_err(ERR_QUERY_TOO_LONG)
            return False
        tokens = self._tokenize_full(q)
        if tokens is None:
            self._set_err(ERR_QUERY_TOO_LONG)
            return False
        if len(tokens) > _MAX_CONTENT_TOKENS:
            self._set_err(ERR_QUERY_TOO_LONG)
            return False
        self._token_cache = getattr(self, "_token_cache", {})
        self._token_cache[id(query)] = tokens
        return True

    def _embed_query(self, query):
        if not isinstance(query, str):
            self._set_err(ERR_QUERY_TOO_LONG)
            return None
        q = query.strip()
        if len(q.encode("utf-8")) > _MAX_QUERY_BYTES:
            self._set_err(ERR_QUERY_TOO_LONG)
            return None
        tokens = self._tokenize_full(q)
        if tokens is None:
            return None
        if len(tokens) > _MAX_CONTENT_TOKENS:
            self._set_err(ERR_QUERY_TOO_LONG)
            return None
        vec = self._embed_tokens(tokens)
        if vec is None and self.last_error == ERR_OK:
            self._set_err(ERR_QUERY_TOO_LONG)
        return vec

    @staticmethod
    def _score(arrs, qvec):
        import numpy as np

        nq = float(np.linalg.norm(qvec))
        if nq == 0.0:
            return 0.0
        best = None
        for arr in arrs:
            nm = float(np.linalg.norm(arr))
            if nm == 0.0:
                continue
            cos = float(np.dot(arr, qvec) / (nm * nq))
            if best is None or cos > best:
                best = cos
        return 0.0 if best is None else best

    @staticmethod
    def _valid_gen(model_id, input_version) -> bool:
        return isinstance(model_id, str) and isinstance(input_version, str)

    @staticmethod
    def _valid_key(key) -> bool:
        return isinstance(key, str) and len(key) > 0

    def _enforce_lru(self, gen) -> None:
        if self._mode != 1:
            return
        store = self._cache.get(gen)
        if store is None:
            return
        total = sum(
            len(arrs) * self._dim * 4 for (_, arrs) in store.values()
        )
        while total > self._max_bytes and len(store) > 1:
            _, (_, arrs) = store.popitem(last=False)
            total -= len(arrs) * self._dim * 4

    # ------------------------------------------------------------------
    # policy / cache
    # ------------------------------------------------------------------

    def set_policy(self, model_id, input_version, mode, max_bytes) -> bool:
        if not self._valid_gen(model_id, input_version):
            return False
        if mode not in (0, 1):
            return False
        if not isinstance(max_bytes, int) or isinstance(max_bytes, bool):
            return False
        if max_bytes < 0:
            return False
        old_mode = self._mode
        self._mode = mode
        self._max_bytes = max_bytes
        if old_mode != mode:
            self._cache.clear()
            self._ranks.clear()
        self._set_err(ERR_OK)
        return True

    def reset_cache(self, model_id, input_version) -> int:
        if not self._valid_gen(model_id, input_version):
            self._set_err(ERR_BAD_RANK_KEY)
            return 0
        gen = (model_id, input_version)
        store = self._cache.pop(gen, None)
        n = len(store) if store is not None else 0
        self._set_err(ERR_OK)
        return n

    def cache_add(self, model_id, input_version, entries) -> int:
        if not self._valid_gen(model_id, input_version):
            self._set_err(ERR_BAD_RANK_KEY)
            return 0
        try:
            import numpy as np
        except Exception:
            return 0
        gen = (model_id, input_version)
        pending = []
        for entry in entries:
            try:
                item_id, vecs = entry
            except Exception:
                self._set_err(ERR_VECTOR_LENGTH_MISMATCH)
                return 0
            arrs = []
            for vb in vecs:
                if not isinstance(vb, (bytes, bytearray)) or len(vb) != self._dim * 4:
                    self._set_err(ERR_VECTOR_LENGTH_MISMATCH)
                    return 0
                arrs.append(np.frombuffer(vb, dtype="<f4").copy())
            pending.append((item_id, arrs))
        store = self._cache.setdefault(gen, OrderedDict())
        for item_id, arrs in pending:
            store[item_id] = (len(arrs), arrs)
            store.move_to_end(item_id)
        self._enforce_lru(gen)
        self._set_err(ERR_OK)
        return len(pending)

    def cache_remove(self, model_id, input_version, item_ids) -> int:
        if not self._valid_gen(model_id, input_version):
            self._set_err(ERR_BAD_RANK_KEY)
            return 0
        gen = (model_id, input_version)
        store = self._cache.get(gen)
        if store is None:
            self._set_err(ERR_OK)
            return 0
        removed = 0
        for item_id in item_ids:
            try:
                if store.pop(item_id, None) is not None:
                    removed += 1
            except TypeError:
                continue
        self._set_err(ERR_OK)
        return removed

    # ------------------------------------------------------------------
    # embedding lifecycle
    # ------------------------------------------------------------------

    def embed_open(self, item_id) -> bool:
        try:
            if item_id in self._items:
                self._set_err(ERR_BAD_ITEM_STATE)
                return False
        except TypeError:
            self._set_err(ERR_BAD_ITEM_STATE)
            return False
        self._items[item_id] = _ItemState()
        self._set_err(ERR_OK)
        return True

    def _feed_tokens(self, st: _ItemState, toks, out) -> bool:
        for t in toks:
            if len(st.chunk) >= _MAX_CONTENT_TOKENS:
                vec = self._embed_tokens(st.chunk)
                if vec is None:
                    return False
                out.append(vec.tobytes())
                st.emitted += 1
                st.chunk = [t]
            else:
                st.chunk.append(t)
        return True

    def embed_chunk(self, item_id, final, raw_bytes) -> tuple:
        st = self._items.get(item_id) if isinstance(item_id, int) else None
        if st is None or st.finalized:
            self._set_err(ERR_BAD_ITEM_STATE)
            return (-1, 0, [])
        if not isinstance(raw_bytes, (bytes, bytearray)):
            self._set_err(ERR_BAD_ITEM_STATE)
            return (-1, 0, [])
        st.hasher.update(raw_bytes)
        text = st.decoder.decode(bytes(raw_bytes), final=bool(final))
        out = []
        for ch in text:
            if not self._push_char(st, ch, out):
                return (-1, 0, [])
        if final:
            if not self._end_word(st, out):
                return (-1, 0, [])
            if not self._flush_words(st, out):
                return (-1, 0, [])
            if st.chunk:
                vec = self._embed_tokens(st.chunk)
                if vec is None:
                    return (-1, 0, [])
                out.append(vec.tobytes())
                st.emitted += 1
                st.chunk = []
            st.final_seen = True
        first = (st.emitted - len(out)) if out else -1
        self._set_err(ERR_OK)
        return (first, len(out), out)

    def embed_finish(self, item_id, expected_hash_hex) -> tuple:
        try:
            st = self._items.get(item_id)
        except TypeError:
            st = None
        if st is None or st.finalized:
            self._set_err(ERR_BAD_ITEM_STATE)
            return (False, ERR_BAD_ITEM_STATE, "", 0)
        actual = st.hasher.hexdigest()
        if (
            not isinstance(expected_hash_hex, str)
            or expected_hash_hex.lower() != actual
        ):
            chunks = 0
            code = ERR_HASH_MISMATCH
        elif not st.final_seen or st.run or st.words or st.chunk:
            chunks = 0
            code = ERR_STREAM_INCOMPLETE
        elif st.emitted == 0:
            chunks = 0
            code = ERR_EMPTY_INPUT
        else:
            chunks = st.emitted
            code = ERR_OK
        st.vectors = []
        st.chunk = []
        st.run = []
        st.words = []
        st.batch_len = 0
        st.word_len = 0
        st.word_over = False
        st.finalized = True
        self._items.pop(item_id, None)
        self._set_err(code)
        return (code == ERR_OK, code, actual, chunks)

    # ------------------------------------------------------------------
    # ranking
    # ------------------------------------------------------------------

    def _rank_page(self, ids, score_of, offset, limit):
        rows = []
        for order, item_id in enumerate(ids):
            rows.append((-score_of(order, item_id), order, item_id))
        rows.sort(key=lambda r: (r[0], r[1]))
        page = [(item_id, -s) for (s, _, item_id) in rows[offset:offset + limit]]
        return len(ids), page

    def rank(self, model_id, input_version, key, query, offset, limit, ids) -> tuple:
        if not self.query_guard(query):
            return (False, ERR_QUERY_TOO_LONG, [])
        if not self._valid_gen(model_id, input_version) or not self._valid_key(key):
            self._set_err(ERR_BAD_RANK_KEY)
            return (False, ERR_BAD_RANK_KEY, [])
        if not isinstance(offset, int) or not isinstance(limit, int):
            self._set_err(ERR_BAD_RANK_KEY)
            return (False, ERR_BAD_RANK_KEY, [])
        if offset < 0 or limit < 0:
            self._set_err(ERR_BAD_RANK_KEY)
            return (False, ERR_BAD_RANK_KEY, [])
        ids = list(ids)
        store = self._cache.get((model_id, input_version))
        if store is None:
            self._set_err(ERR_CACHE_INCOMPLETE)
            return (False, ERR_CACHE_INCOMPLETE, [])
        qvec = self._embed_query(query)
        if qvec is None:
            code = self.last_error
            return (False, code, [])

        def score_of(_order, item_id):
            entry = store.get(item_id)
            if entry is None:
                raise KeyError(item_id)
            return self._score(entry[1], qvec)

        try:
            total, page = self._rank_page(ids, score_of, offset, limit)
        except KeyError:
            self._set_err(ERR_CACHE_INCOMPLETE)
            return (False, ERR_CACHE_INCOMPLETE, [])
        self._set_err(ERR_OK)
        return (True, total, page)

    def rank_begin(self, model_id, input_version, key, query, offset, limit, ids) -> bool:
        if not self.query_guard(query):
            return False
        if not self._valid_gen(model_id, input_version) or not self._valid_key(key):
            self._set_err(ERR_BAD_RANK_KEY)
            return False
        if not isinstance(offset, int) or not isinstance(limit, int):
            self._set_err(ERR_BAD_RANK_KEY)
            return False
        if offset < 0 or limit < 0:
            self._set_err(ERR_BAD_RANK_KEY)
            return False
        qvec = self._embed_query(query)
        if qvec is None:
            return False
        ids = list(ids)
        order = {}
        for idx, item_id in enumerate(ids):
            order[item_id] = idx
        self._ranks[key] = {
            "q": qvec,
            "ids": ids,
            "order": order,
            "best": {},
            "next": {},
            "offset": offset,
            "limit": limit,
        }
        self._set_err(ERR_OK)
        return True

    def rank_vectors(self, key, item_id, chunk_index, vector_bytes) -> bool:
        st = self._ranks.get(key) if self._valid_key(key) else None
        if st is None:
            self._set_err(ERR_BAD_RANK_KEY)
            return False
        if item_id not in st["order"]:
            self._set_err(ERR_BAD_ITEM_STATE)
            return False
        if (
            not isinstance(vector_bytes, (bytes, bytearray))
            or len(vector_bytes) != self._dim * 4
        ):
            self._set_err(ERR_VECTOR_LENGTH_MISMATCH)
            return False
        expected = st["next"].get(item_id, 0)
        if chunk_index != expected:
            self._set_err(ERR_STREAM_INCOMPLETE)
            return False
        st["next"][item_id] = chunk_index + 1
        try:
            import numpy as np

            arr = np.frombuffer(vector_bytes, dtype="<f4").copy()
            nq = float(np.linalg.norm(st["q"]))
            nm = float(np.linalg.norm(arr))
        except Exception:
            self._set_err(ERR_VECTOR_LENGTH_MISMATCH)
            return False
        if nm == 0.0 or nq == 0.0:
            score = 0.0
        else:
            score = float(np.dot(arr, st["q"]) / (nm * nq))
        cur = st["best"].get(item_id)
        if cur is None or score > cur:
            st["best"][item_id] = score
        self._set_err(ERR_OK)
        return True

    def rank_finish(self, key) -> tuple:
        if not self._valid_key(key):
            self._set_err(ERR_BAD_RANK_KEY)
            return (False, ERR_BAD_RANK_KEY, [])
        st = self._ranks.pop(key, None)
        if st is None:
            self._set_err(ERR_BAD_RANK_KEY)
            return (False, ERR_BAD_RANK_KEY, [])
        ids = st["ids"]
        total = len(ids)
        best = st["best"]
        order = st["order"]
        for item_id in ids:
            if item_id not in best:
                self._set_err(ERR_STREAM_INCOMPLETE)
                return (False, ERR_STREAM_INCOMPLETE, [])
        want = st["offset"] + st["limit"]
        ranked = heapq.nlargest(
            want,
            ((best[item_id], -order[item_id], item_id) for item_id in ids),
        )
        page = [
            (item_id, score)
            for score, _neg_order, item_id in ranked[st["offset"]:]
        ]
        self._set_err(ERR_OK)
        return (True, total, page)

    # ------------------------------------------------------------------
    # status
    # ------------------------------------------------------------------

    def status(self) -> tuple:
        items = 0
        chunks = 0
        byte_total = 0
        for store in self._cache.values():
            items += len(store)
            for (_, arrs) in store.values():
                chunks += len(arrs)
                byte_total += len(arrs) * self._dim * 4
        return (items, chunks, self._mode, byte_total, self.last_error)

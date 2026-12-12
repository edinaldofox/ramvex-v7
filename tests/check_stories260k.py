#!/usr/bin/env python3
"""Compara o runtime Assembly com o checkpoint FP32 original de Stories260K."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import ctypes as c
from errno import EBUSY, EINVAL, ENOSPC, EOVERFLOW, ERANGE
import math
import os
from pathlib import Path
from random import Random
import struct
import subprocess
from tempfile import TemporaryDirectory

WIDTH, HIDDEN, LAYERS, HEADS, KV_HEADS, VOCAB, CONTEXT = 64, 172, 5, 8, 4, 512, 128
HEAD = WIDTH // HEADS
KV = HEAD * KV_HEADS
TOLERANCE = 3e-5
WINDOW_AUTO = (1 << 64) - 1
OBJECTS = (
    "stories_mapping.o", "stories_decode.o", "stories_greedy.o", "stories_lookup.o", "sampling.o", "stories_sampling.o",
    "gguf_mapping.o", "gguf_parser.o",
    "arena.o", "kv_cache.o", "attention_f32.o", "matvec_f32.o", "matvec_f32_avx2.o", "cpu_features.o", "transformer_block.o",
)
VULKAN_OBJECTS = ("stories_vulkan_projection.o", "vulkan_matvec.o", "vulkan_transfer.o", "vulkan_device.o")


class Model(c.Structure):
    _fields_ = [
        ("file", c.c_uint64 * 8),
        ("embedding", c.c_void_p),
        ("output_norm", c.c_void_p),
        ("output", c.c_void_p),
        ("epsilon", c.c_float),
        ("output_dtype", c.c_uint32),
        ("layers", c.c_uint64 * (LAYERS * 9)),
    ]


class Session(c.Structure):
    _fields_ = [
        ("cache_base", c.c_void_p),
        ("cache_capacity", c.c_uint64),
        ("cache_cursor", c.c_uint64),
        ("checkpoint", c.c_uint64),
        ("vector_bytes", c.c_uint64),
        ("stride", c.c_uint64),
        ("block_tokens", c.c_uint64),
        ("capacity", c.c_uint64),
        ("tokens", c.c_uint64),
        ("pending", c.c_uint64),
        ("workspace", c.c_uint64 * 4),
        ("model", c.c_void_p),
        ("buffers", c.c_void_p),
        ("next_token", c.c_uint64),
        ("output_projection", c.c_void_p),
        ("cpu_matvec", c.c_void_p),
        ("cpu_q8_matvec", c.c_void_p),
    ]


class Verification(c.Structure):
    _fields_ = [("accepted", c.c_uint64), ("next_token", c.c_uint64)]


class Sampler(c.Structure):
    _fields_ = [("seed", c.c_uint64), ("logits", c.c_float * VOCAB)]


class SampleDecision(c.Structure):
    _fields_ = [("token", c.c_uint64), ("accepted", c.c_uint64)]


# O tamanho do armazenamento opaco é conferido com o objeto NASM antes do uso.
VulkanMatvec = c.c_uint64 * 62


class StoriesVulkan(c.Structure):
    _fields_ = [
        ("routine", c.c_void_p), ("error", c.c_int64), ("completed", c.c_uint64),
        ("matrix_source", c.c_void_p), ("uploads", c.c_uint64),
        ("submissions", c.c_uint64), ("padding", c.c_uint64),
        ("matvec", VulkanMatvec),
    ]


class GenerationStats(c.Structure):
    _fields_ = [(field, c.c_uint64) for field in ("rounds", "proposed", "accepted", "peak", "fallbacks", "skipped")]



def load_original(path):
    raw = path.read_bytes()
    width, hidden, layers, heads, kv_heads, vocab, trained_context = struct.unpack_from("<7i", raw)
    assert (width, hidden, layers, heads, kv_heads, vocab) == (WIDTH, HIDDEN, LAYERS, HEADS, KV_HEADS, VOCAB)
    assert trained_context >= CONTEXT
    cursor = 28

    def take(rows, cols):
        nonlocal cursor
        result = []
        for _ in range(rows):
            result.append(struct.unpack_from(f"<{cols}f", raw, cursor))
            cursor += cols * 4
        return result

    def each(rows, cols):
        return [take(rows, cols) for _ in range(layers)]

    embedding = take(vocab, width)
    layer_arrays = (
        each(1, width), each(width, width), each(KV, width), each(KV, width),
        each(width, width), each(1, width), each(hidden, width),
        each(width, hidden), each(hidden, width),
    )
    final_scale, = take(1, width)
    # O checkpoint legado guarda tabelas RoPE no fim e partilha os embeddings.
    assert cursor + trained_context * HEAD * 4 == len(raw)
    return embedding, list(zip(*layer_arrays)), final_scale


def dot(left, right):
    return math.fsum(a * b for a, b in zip(left, right))


def project(weights, vector):
    return [dot(row, vector) for row in weights]


def normalize(vector, weights):
    scale = math.sqrt(dot(vector, vector) / len(vector) + 1e-5)
    return [value * weight / scale for value, weight in zip(vector, weights)]


def residual(vector, contribution):
    return [a + b for a, b in zip(vector, contribution)]


def rotate(vector, angles):
    result = []
    for pair in range(len(vector) // 2):
        left, right = vector[pair * 2:pair * 2 + 2]
        cos, sin = angles[pair % (HEAD // 2)]
        result.extend((left * cos - right * sin, left * sin + right * cos))
    return result


def reference_step(original, cache, token, position):
    embedding, layers, final_scale = original
    x = embedding[token]
    angles = [
        (math.cos(angle), math.sin(angle))
        for index in range(0, HEAD, 2)
        for angle in [position / 10000 ** (index / HEAD)]
    ]
    for pair_cache, (norm1, wq, wk, wv, wo, norm2, gate, down, up) in zip(cache, layers):
        norm = normalize(x, norm1[0])
        q = rotate(project(wq, norm), angles)
        pair_cache.append((rotate(project(wk, norm), angles), project(wv, norm)))
        attended = []
        for head in range(HEADS):
            query = q[head * HEAD:(head + 1) * HEAD]
            start = head // (HEADS // KV_HEADS) * HEAD
            keys = [k[start:start + HEAD] for k, _ in pair_cache]
            scores = [dot(query, k) / math.sqrt(HEAD) for k in keys]
            peak = max(scores)
            probs = [math.exp(score - peak) for score in scores]
            total = math.fsum(probs)
            for col in range(HEAD):
                attended.append(math.fsum(p * v[start + col] for p, (_, v) in zip(probs, pair_cache)) / total)
        x = residual(x, project(wo, attended))
        norm = normalize(x, norm2[0])
        gated = [
            a * b / (1.0 + math.exp(-a))
            for a, b in zip(project(gate, norm), project(up, norm))
        ]
        x = residual(x, project(down, gated))
    return project(embedding, normalize(x, final_scale))


def compare(lib, model, original, prefix, generate):
    session = Session()
    capacity = len(prefix) + generate - 1
    assert lib.stories_decode_init(c.byref(session), c.byref(model), capacity) == 0
    expected_cache = [[] for _ in range(LAYERS)]
    logits = (c.c_float * VOCAB)()
    peak = 0.0
    generated = []
    token = prefix[0]
    try:
        for position in range(capacity):
            expected = reference_step(original, expected_cache, token, position)
            assert lib.stories_decode_step(c.byref(session), token, logits) == 0
            assert all(math.isfinite(value) for value in logits)
            error = max(abs(got - want) / (1 + abs(want)) for got, want in zip(logits, expected))
            peak = max(peak, error)
            assert error <= TOLERANCE, (position, token, error)
            actual_id = max(range(VOCAB), key=logits.__getitem__)
            assert session.next_token == actual_id
            wanted_id = max(range(VOCAB), key=expected.__getitem__)
            assert actual_id == wanted_id, (position, token, actual_id, wanted_id)
            if position >= len(prefix) - 1:
                generated.append(actual_id)
                token = actual_id
            else:
                token = prefix[position + 1]
        assert session.tokens == capacity and not session.pending
        snapshot = bytes(logits)
        assert lib.stories_decode_step(c.byref(session), 1, logits) == -ENOSPC
        assert bytes(logits) == snapshot
    finally:
        assert lib.stories_decode_destroy(c.byref(session)) == 0
        assert not any(bytes(session))
    return capacity, peak, generated


def check_rollback(lib, model):
    # Injeta erro na normalização final de uma cópia do descritor. Os pesos
    # mapeados ficam intactos e um passo sem projeção continua disponível.
    isolated = Model.from_buffer_copy(bytes(model))
    bad_norm = (c.c_float * WIDTH)(math.nan)
    isolated.output_norm = c.addressof(bad_norm)
    session = Session()
    logits = (c.c_float * VOCAB)(*([-17.0] * VOCAB))
    assert lib.stories_decode_init(c.byref(session), c.byref(isolated), 17) == 0
    try:
        assert lib.stories_decode_init(c.byref(session), c.byref(isolated), 17) == -EBUSY
        for token in range(16):
            assert lib.stories_decode_step(c.byref(session), token, None) == 0
        assert session.tokens == 16 and not session.pending
        cursor = session.cache_cursor
        prefix = c.string_at(session.cache_base, cursor)
        snapshot = bytes(logits)
        assert lib.stories_decode_step(c.byref(session), 1, logits) == -ERANGE
        assert lib.stories_decode_step(c.byref(session), VOCAB, logits) == -EINVAL
        assert lib.stories_decode_step(c.byref(session), 1, isolated.file[0]) == -EINVAL
        assert session.tokens == 16 and not session.pending and session.cache_cursor == cursor
        assert session.checkpoint == 2**64 - 1
        assert c.string_at(session.cache_base, cursor) == prefix
        assert bytes(logits) == snapshot
        assert lib.stories_decode_step(c.byref(session), 1, None) == 0
        assert session.tokens == 17
    finally:
        assert lib.stories_decode_destroy(c.byref(session)) == 0


def replace_invalid_utf8(raw):
    result = bytearray()
    position = 0
    while position < len(raw):
        for end in range(position + 1, min(position + 4, len(raw)) + 1):
            chunk = raw[position:end]
            try:
                chunk.decode("utf-8")
            except UnicodeDecodeError:
                continue
            result.extend(chunk)
            position = end
            break
        else:
            result.extend("�".encode())
            position += 1
    return bytes(result)


def check_text_completion(args):
    executable = args.build / "ramvex"
    cases = [
        ("", 24), ("   ", 24), ("Once upon a time", 12), ("  Once   upon a time  ", 12),
        ("Once upon", 7), ("A little girl", 16), ("Olá 🌟", 8), ("Once", 1), ("", CONTEXT),
        ("Once upon a time. Once upon a time. Once upon", 12),
    ]

    def run(command, *argv):
        return subprocess.check_output([executable, command, args.gguf, *map(str, argv)])

    def compare_case(case):
        prompt, requested = case
        # Os IDs especiais publicados de Stories260K são BOS 1 e EOS 2.
        prefix = [1, *map(int, run("tokenize", prompt).split())]
        limit = min(requested, CONTEXT - len(prefix) + 1)
        generated = list(map(int, run("stories-generate", limit, *prefix).split()))
        if 2 in generated:
            generated = generated[:generated.index(2)]
        decoded_prefix = run("detokenize", *prefix)
        whole = run("detokenize", *prefix, *generated)
        assert whole.startswith(decoded_prefix)
        reference = replace_invalid_utf8(whole[len(decoded_prefix):])
        actual = run("stories-complete", requested, prompt)
        assert actual == reference, (case, actual, reference)
        for window in (1, 8):
            automatic = run("stories-complete", requested, prompt, "--draft-window", window)
            assert automatic == reference, (case, window, automatic, reference)

    with ThreadPoolExecutor(max_workers=4) as workers:
        list(workers.map(compare_case, cases))
    print(f"{len(cases) * 3} continuações convencionais e automáticas conferidas byte a byte")


def confirm_state(session):
    used = session.tokens * 2 * session.stride
    return (
        session.tokens, session.cache_cursor, session.pending, session.checkpoint,
        session.next_token, c.string_at(session.cache_base, used),
    )


def check_speculation(lib, model, args):
    def run(command, *argv):
        return list(map(int, subprocess.check_output(
            [args.build / "ramvex", command, args.gguf, *map(str, argv)]
        ).split()))

    def prefill(session, weights, prefix, logits):
        tokens = (c.c_uint64 * len(prefix))(*prefix)
        assert lib.stories_decode_init(c.byref(session), c.byref(weights), CONTEXT) == 0
        assert lib.stories_decode_prefill(c.byref(session), tokens, len(prefix), logits) == 0

    start = [1]
    boundary = [1, 403, 407, 261, 378, 432, 383, 286, 261, 376, 298, 315, 421, 444, 410]
    context = [1, *[i % VOCAB for i in range(3, CONTEXT + 1)]]
    first = run("stories-generate", 12, *start)
    around = run("stories-generate", 6, *boundary)
    last = run("stories-generate", 2, *context)
    wrong = (around[2] + 1) % VOCAB
    rounds = [
        (start, first[:4], 2, 4, first[4]),
        (boundary, [*around[:2], wrong, *around[3:5]], 2, 2, around[2]),
        (start, [0, *first[1:4]], 2, 0, first[0]),
        (start, [first[0], first[1], 0], first[1], 1, first[1]),
        (start, [0, first[1]], first[0], 0, first[0]),
        (start, [], 2, 0, first[0]),
        (context, last[:1], (last[0] + 1) % VOCAB, 1, last[1]),
        (boundary, [around[0], 0, around[2]], around[1], 1, around[1]),
        (boundary, [*around[:2], wrong, *([0] * 9)], 2, 2, around[2]),
        (start, first[:10], 2, 10, first[10]),
    ]

    def verify_round(case):
        prefix, proposal, eos, accepted, next_id = case
        target, conventional = Session(), Session()
        a, b = (c.c_float * VOCAB)(), (c.c_float * VOCAB)()
        try:
            prefill(target, model, prefix, a)
            prefill(conventional, model, prefix, b)
            assert bytes(a) == bytes(b)
            candidates = (c.c_uint64 * len(proposal))(*proposal)
            result = Verification()
            assert lib.stories_verify_greedy(
                c.byref(target), candidates, len(candidates), eos, c.byref(result)
            ) == 0
            assert (result.accepted, result.next_token) == (accepted, next_id)
            for token in proposal[:accepted]:
                assert conventional.next_token == token
                assert lib.stories_decode_step(c.byref(conventional), token, b) == 0
            assert conventional.next_token == next_id
            assert confirm_state(conventional) == confirm_state(target)
            if next_id != eos and target.tokens < CONTEXT:
                assert lib.stories_decode_step(c.byref(target), next_id, a) == 0
                assert lib.stories_decode_step(c.byref(conventional), next_id, b) == 0
                assert bytes(a) == bytes(b)
                assert confirm_state(conventional) == confirm_state(target)
            if eos == 2:
                assert run("stories-verify", *prefix, "--", *proposal) == [*proposal[:accepted], next_id]
            return len(prefix) + accepted
        finally:
            assert lib.stories_decode_destroy(c.byref(target)) == 0
            assert lib.stories_decode_destroy(c.byref(conventional)) == 0

    with ThreadPoolExecutor(max_workers=4) as workers:
        compared = sum(workers.map(verify_round, rounds))

    isolated = Model.from_buffer_copy(bytes(model))
    bad_norm = (c.c_float * WIDTH)(math.nan)
    session = Session()
    logits = (c.c_float * VOCAB)()
    result = Verification(123, 456)
    candidates = (c.c_uint64 * 3)(around[0], around[1], around[2])
    try:
        prefill(session, isolated, boundary, logits)
        state = confirm_state(session)
        reply_before = bytes(result)
        assert lib.stories_decode_draft_next(c.byref(session), around[0]) == -EINVAL
        assert lib.kv_cache_checkpoint(c.byref(session)) == 0
        assert lib.stories_verify_greedy(c.byref(session), candidates, 3, 2, c.byref(result)) == -EBUSY
        assert lib.kv_cache_rollback(c.byref(session)) == 0
        assert lib.stories_verify_greedy(c.byref(session), candidates, 3, 2, session.cache_base) == -EINVAL
        # A falha ocorre após preencher K/V provisório, durante os logits.
        isolated.output_norm = c.addressof(bad_norm)
        assert lib.stories_verify_greedy(c.byref(session), candidates, 3, 2, c.byref(result)) == -ERANGE
        assert confirm_state(session) == state and bytes(result) == reply_before
        isolated.output_norm = model.output_norm
        assert lib.stories_verify_greedy(c.byref(session), candidates, 3, 2, c.byref(result)) == 0
        assert (result.accepted, result.next_token) == (3, around[3])
    finally:
        assert lib.stories_decode_destroy(c.byref(session)) == 0
    print(f"{len(rounds)} rodadas greedy e {compared} pares K/V comparados byte a byte")
    print("Rollback da rodada e nova tentativa conferidos")


def check_automatic(lib, model):
    sentinel = 0x5A5AA5A5
    known = [1, 403, 407, 261, 378, 426, 403, 407, 261, 378, 426, 403, 407]
    lookup_cases = [
        ([], 8, []),
        ([1, 2, 3, 4], 8, []),
        ([10, 11, 12, 10, 11], 4, [12, 10, 11]),
        ([9, 2, 3, 8, 2, 3, 7, 2, 3], 8, [7, 2, 3]),
        ([1, 8, 9, 44, 9, 55, 8, 9], 3, [44, 9, 55]),
        (known, 8, [261, 378, 426, 403, 407]),
        (known, 0, []),
    ]
    for history, window, expected in lookup_cases:
        tokens = (c.c_uint64 * len(history))(*history)
        draft = (c.c_uint64 * 8)(*([sentinel] * 8))
        count = lib.stories_prompt_lookup(tokens, len(history), draft, window)
        assert count == len(expected)
        assert list(draft) == expected + [sentinel] * (8 - count)

    cases = [
        (known, 40, 2, 8),
        (known, 12, 2, 1),
        (known, 8, 378, 8),
        ([1], CONTEXT, 2, 8),
        ([1], 10, 403, 8),
        ([1] + [403, 407, 261, 378] * 31 + [403, 407], CONTEXT, 2, 8),
        ([1] + [403, 407, 261, 378] * 31 + [403, 407, 261], CONTEXT, 2, 8),
    ]

    def run(prefix, limit, eos, window):
        session = Session()
        history = (c.c_uint64 * (CONTEXT + 2))(*prefix, *([sentinel] * (CONTEXT + 2 - len(prefix))))
        logits = (c.c_float * VOCAB)()
        try:
            assert lib.stories_decode_init(c.byref(session), c.byref(model), CONTEXT) == 0
            assert lib.stories_decode_prefill(c.byref(session), history, len(prefix), logits) == 0
            count = lib.stories_generate_greedy(c.byref(session), history, len(prefix), limit, eos, window)
            assert 0 <= count <= min(limit, CONTEXT + 1 - len(prefix))
            assert session.tokens in (len(prefix) + count, len(prefix) + count - 1)
            assert history[len(prefix) + count] == sentinel
            return list(history[:len(prefix) + count]), confirm_state(session)
        finally:
            assert lib.stories_decode_destroy(c.byref(session)) == 0

    def compare_case(case):
        prefix, limit, eos, window = case
        conventional = run(prefix, limit, eos, 0)
        assert run(prefix, limit, eos, window) == conventional
        assert run(prefix, limit, eos, WINDOW_AUTO) == conventional

    with ThreadPoolExecutor(max_workers=4) as workers:
        list(workers.map(compare_case, cases))
    print(f"{len(lookup_cases)} propostas e {len(cases) * 2} gerações com janela fixa e adaptativa conferidas")


def categorical(weights, uniform):
    threshold = uniform * math.fsum(weights)
    total = 0.0
    for token, weight in enumerate(weights):
        if weight:
            total += weight
            if total > threshold:
                return token
    raise AssertionError("Limiar fora da distribuição")


def splitmix(seed):
    mask = (1 << 64) - 1
    while True:
        seed = (seed + 0x9e3779b97f4a7c15) & mask
        value = ((seed ^ (seed >> 30)) * 0xbf58476d1ce4e5b9) & mask
        value = ((value ^ (value >> 27)) * 0x94d049bb133111eb) & mask
        yield seed, (value ^ (value >> 31)) // 2048 / (1 << 53)


def check_sampling_distribution(lib):
    vector = c.c_double * 3
    decision = SampleDecision()

    def sample(p, q, token, accept, draw):
        assert lib.speculative_sample_f64(p, q, 3, token, c.byref(decision), accept, draw) == 0
        return decision.token, decision.accepted

    p, q = vector(0.25, 0.5, 0.25), vector(1, 0.5, 0.5)
    assert sample(p, q, 0, math.nextafter(0.5, 0.0), 0.0) == (0, 1)
    assert sample(p, q, 0, 0.5, 0.0) == (1, 0)
    assert sample(p, p, 2, math.nextafter(1.0, 0.0), 0.0) == (2, 1)
    assert sample(vector(0, 0.5, 0.5), vector(1, 0, 0), 0, 0.0, 0.5) == (2, 0)
    assert lib.categorical_sample_f64(vector(0, 1, 0), 3, 0.0) == 1
    assert lib.categorical_sample_f64(vector(0, 1, 0), 3, math.nextafter(1.0, 0.0)) == 1
    assert lib.categorical_sample_f64(vector(0, 0, 0), 3, 0.0) == -EINVAL

    snapshot = bytes(decision)
    invalid = [
        (p, vector(0, 0.5, 0.5), 0, 0.0, 0.0),
        (p, vector(0, 0, 0), 0, 0.0, 0.0),
        (vector(math.nan, 0.5, 0.5), q, 0, 0.0, 0.0),
        (vector(math.inf, 0.5, 0.5), q, 0, 0.0, 0.0),
        (p, q, 3, 0.0, 0.0),
        (p, q, 0, math.nan, 0.0),
        (p, q, 0, 0.0, 1.0),
    ]
    for target, draft, token, accept, draw in invalid:
        assert lib.speculative_sample_f64(target, draft, 3, token, c.byref(decision), accept, draw) == -EINVAL
        assert bytes(decision) == snapshot

    logits = (c.c_float * 6)(1000, 999, 993, 980, 500, -1000)
    weights = (c.c_double * len(logits))()
    assert lib.softmax_weights_f32(logits, len(logits), weights) == 0
    assert all(math.isclose(actual, math.exp(logit - 1000), rel_tol=1e-12) for logit, actual in zip(logits, weights))
    before = bytes(weights)
    logits[-1] = math.nan
    assert lib.softmax_weights_f32(logits, len(logits), weights) == -ERANGE
    assert bytes(weights) == before
    seed = c.c_uint64(2**64 - 1)
    rng = splitmix(seed.value)
    for _ in range(16):
        expected_seed, value = next(rng)
        assert lib.sampling_uniform(c.byref(seed)) == value
        assert seed.value == expected_seed

    # Compara as frequências e a taxa de aceitação com suas massas teóricas.
    trials = 80_000
    rng = Random(17)
    max_error = 0.0
    for p, q in [(vector(0.2, 0.3, 0.5), vector(0.6, 0.1, 0.3)), (vector(0.25, 0.5, 0.25), vector(0, 1, 0))]:
        counts = [0, 0, 0]
        accepted = 0
        for _ in range(trials):
            proposal = categorical(q, rng.random())
            token, keep = sample(p, q, proposal, rng.random(), rng.random())
            assert (keep and token == proposal) or (not keep and p[token] > q[token])
            counts[token] += 1
            accepted += keep
        assert abs(accepted / trials - sum(map(min, zip(p, q)))) < 0.007
        max_error = max(max_error, *(abs(count / trials - want) for count, want in zip(counts, p)))
    assert max_error < 0.007
    print(f"{2 * trials} sorteios comparados com p, maior diferença absoluta de frequência {max_error:.6f}")


def check_window_policy(lib):
    fixture = Path(__file__).resolve().parent / "fixtures" / "stories260k.asm"
    include_dir = fixture.parents[2] / "include"
    with TemporaryDirectory(prefix="ramvex-window-test-") as tmp:
        path = Path(tmp) / "loop.gguf"
        subprocess.run([
            "nasm", "-f", "bin", "-I", str(include_dir) + "/", "-DWITH_TOKENIZER=1",
            "-DLOOP_OUTPUT=1", "-DSHARP_OUTPUT=1", "-o", path, fixture,
        ], check=True)
        model = Model()
        with path.open("rb") as handle:
            assert lib.stories_model_map_fd(c.byref(model), handle.fileno()) == 0
        try:
            check_window_session(lib, model, [17] + [5] * 10, [5] * 48, 1, 0)
            check_window_session(lib, model, [17] + [3, 7, 8] * 3 + [3], [5] * 48, 1, 5)
            # Um ciclo de 12 IDs fornece continuações longas após o sufixo.
            cycle = list(range(3, 15))
            embedding, output = (c.c_float * (WIDTH * VOCAB))(), (c.c_float * (WIDTH * VOCAB))()
            for index, token in enumerate(cycle):
                embedding[token * WIDTH + index] = 1.0
                successor = cycle[(index + 1) % len(cycle)]
                output[successor * WIDTH + index] = 16.0
            periodic = Model.from_buffer_copy(bytes(model))
            periodic.embedding, periodic.output = c.addressof(embedding), c.addressof(output)
            check_window_session(lib, periodic, [17] + cycle * 2, cycle * 4, 8, 0)
            prefix = [17] + cycle + [3, 4, 5, 0] + cycle
            check_window_session(lib, periodic, prefix, cycle[:7], 2, 0, rejected=1)
        finally:
            assert lib.stories_model_unmap(c.byref(model)) == 0
    print("Janela cresceu até oito, encolheu após rejeição parcial e fez pausa após a divergência")


def check_window_session(lib, model, prefix, expected, peak, skipped, rejected=0):
    session, profile, sampler = Session(), GenerationStats(), Sampler(17)
    history = (c.c_uint64 * (CONTEXT + 1))(*prefix)
    count = len(expected)
    state = c.byref(session)
    try:
        assert lib.stories_decode_init(state, c.byref(model), CONTEXT) == 0
        assert lib.stories_decode_prefill(state, history, len(prefix), sampler.logits) == 0
        snapshot = bytes(history), confirm_state(session), bytes(sampler), bytes(profile)
        overlap = c.cast(history, c.POINTER(GenerationStats))
        assert lib.stories_generate_profile(
            state, history, len(prefix), count, 29, WINDOW_AUTO, None, overlap
        ) == -EINVAL
        overlap = c.cast(c.byref(sampler), c.POINTER(GenerationStats))
        assert lib.stories_generate_profile(
            state, history, len(prefix), count, 29, WINDOW_AUTO, c.byref(sampler), overlap
        ) == -EINVAL
        assert (bytes(history), confirm_state(session), bytes(sampler), bytes(profile)) == snapshot
        assert lib.stories_generate_profile(
            state, history, len(prefix), count, 29, WINDOW_AUTO, None, c.byref(profile)
        ) == count
        assert list(history[len(prefix):len(prefix) + count]) == expected
        assert (profile.peak, profile.fallbacks, profile.skipped) == (peak, 0, skipped)
        assert profile.rounds > 0 and profile.proposed > 0 and profile.proposed - profile.accepted == rejected
    finally:
        assert lib.stories_decode_destroy(state) == 0


def check_sample_rounds(lib, model):
    prefix = [1, 403, 407, 261, 378]
    tokens = (c.c_uint64 * len(prefix))(*prefix)
    reference = Session()
    logits = (c.c_float * VOCAB)()
    states, rows, proposal = [], [], []

    def prefill(session, weights, output):
        assert lib.stories_decode_init(c.byref(session), c.byref(weights), CONTEXT) == 0
        assert lib.stories_decode_prefill(c.byref(session), tokens, len(prefix), output) == 0

    try:
        prefill(reference, model, logits)
        for _ in range(3):
            states.append(confirm_state(reference))
            rows.append(bytes(logits))
            proposal.append(reference.next_token)
            assert lib.stories_decode_step(c.byref(reference), proposal[-1], logits) == 0
        states.append(confirm_state(reference))
        rows.append(bytes(logits))
    finally:
        assert lib.stories_decode_destroy(c.byref(reference)) == 0

    weights = []
    for row in rows:
        values = (c.c_float * VOCAB).from_buffer_copy(row)
        peak = max(values)
        weights.append([math.exp(value - peak) for value in values])

    def simulate(initial_seed, candidates, eos):
        rng = splitmix(initial_seed)
        for index, token in enumerate(candidates):
            target = weights[index]
            _, accept = next(rng)
            seed, draw = next(rng)
            if accept >= target[token] / math.fsum(target):
                residual = list(target)
                residual[token] = 0
                return seed, index, categorical(residual, draw)
            if token == eos:
                return seed, index, token
        seed, draw = next(rng)
        return seed, len(candidates), categorical(weights[len(candidates)], draw)

    eos = 2
    assert eos not in proposal and proposal[0] != 0
    cases = [
        ([], eos, lambda count, token: count == 0),
        ([0], eos, lambda count, token: count == 0),
        ([0], proposal[0], lambda count, token: count == 0 and token == proposal[0]),
        (proposal, eos, lambda count, token: count == 1),
        (proposal, eos, lambda count, token: count == len(proposal)),
        (proposal, proposal[1], lambda count, token: count == 1 and token == proposal[1]),
        (proposal, proposal[0], lambda count, token: count == 0 and token != proposal[0]),
    ]
    def verify_round(case):
        candidates, stop, matches = case
        for seed in range(4096):
            final_seed, accepted, selected = simulate(seed, candidates, stop)
            if matches(accepted, selected):
                break
        else:
            raise AssertionError((candidates, stop))
        session, sampler, result = Session(), Sampler(seed), Verification()
        draft = (c.c_uint64 * len(candidates))(*candidates)
        try:
            prefill(session, model, sampler.logits)
            assert lib.stories_verify_sample(
                c.byref(session), draft, len(draft), stop, c.byref(sampler), c.byref(result)
            ) == 0
            assert (sampler.seed, result.accepted, result.next_token) == (final_seed, accepted, selected)
            assert bytes(sampler.logits) == rows[accepted] and confirm_state(session) == states[accepted]
        finally:
            assert lib.stories_decode_destroy(c.byref(session)) == 0

    with ThreadPoolExecutor(max_workers=4) as workers:
        list(workers.map(verify_round, cases))

    isolated = Model.from_buffer_copy(bytes(model))
    bad_norm = (c.c_float * WIDTH)(math.nan)
    session, sampler, result = Session(), Sampler(17), Verification(123, 456)
    draft = (c.c_uint64 * len(proposal))(*proposal)
    try:
        prefill(session, isolated, sampler.logits)
        snapshot = bytes(sampler), bytes(result), confirm_state(session)
        state = c.byref(session)
        sampling, reply = c.byref(sampler), c.byref(result)
        verify = lib.stories_verify_sample
        assert verify(state, draft, 9, eos, sampling, reply) == -ENOSPC
        assert verify(state, (c.c_uint64 * 1)(VOCAB), 1, eos, sampling, reply) == -EINVAL
        wrapped = c.cast(2**64 - 8, c.POINTER(c.c_uint64))
        assert verify(state, wrapped, 1, eos, sampling, reply) == -EOVERFLOW
        misaligned = c.cast(c.addressof(sampler) + 1, c.POINTER(Sampler))
        assert verify(state, draft, 1, eos, misaligned, reply) == -EINVAL
        overlap = c.cast(sampling, c.POINTER(Verification))
        assert verify(state, draft, 1, eos, sampling, overlap) == -EINVAL
        assert lib.kv_cache_checkpoint(state) == 0
        assert verify(state, draft, 1, eos, sampling, reply) == -EBUSY
        assert lib.kv_cache_rollback(state) == 0
        assert (bytes(sampler), bytes(result), confirm_state(session)) == snapshot
        isolated.output_norm = c.addressof(bad_norm)
        assert verify(state, draft, len(draft), eos, sampling, reply) == -ERANGE
        assert (bytes(sampler), bytes(result), confirm_state(session)) == snapshot
        isolated.output_norm = model.output_norm
        assert verify(state, draft, len(draft), eos, sampling, reply) == 0
        assert (sampler.seed, result.accepted, result.next_token) == simulate(17, proposal, eos)
    finally:
        assert lib.stories_decode_destroy(c.byref(session)) == 0
    print(f"{len(cases)} rodadas amostradas comparadas com referência, com K/V e logits idênticos ao caminho escalar")
    print("Rollback da amostragem preservou logits, semente, saída e cache confirmado")


def compare_projection_logits(model, cpu, gpu):
    if model.output_dtype == 0:
        assert bytes(cpu) == bytes(gpu)
        return 0.0
    error = max(abs(actual - expected) / (1 + abs(expected))
                for expected, actual in zip(cpu, gpu))
    assert error <= TOLERANCE
    return error


@contextmanager
def paired_projection_sessions(lib, model, prefix, cpu_logits, gpu_logits, isolated=None):
    cpu, gpu, backend = Session(), Session(), StoriesVulkan()
    ids = (c.c_uint64 * len(prefix))(*prefix)
    try:
        assert lib.stories_decode_init(c.byref(cpu), c.byref(model), CONTEXT) == 0
        assert lib.stories_decode_init(c.byref(gpu), c.byref(isolated if isolated is not None else model), CONTEXT) == 0
        assert lib.stories_vulkan_enable(c.byref(backend), c.byref(gpu)) == 0
        assert gpu.output_projection == c.addressof(backend)
        assert lib.stories_vulkan_enable(c.byref(backend), c.byref(gpu)) == -EBUSY
        assert lib.stories_decode_prefill(c.byref(cpu), ids, len(prefix), cpu_logits) == 0
        assert lib.stories_decode_prefill(c.byref(gpu), ids, len(prefix), gpu_logits) == 0
        compare_projection_logits(model, cpu_logits, gpu_logits)
        assert confirm_state(cpu) == confirm_state(gpu)
        assert backend.completed == 1 and backend.error == 0 and backend.uploads == 1
        assert backend.submissions == 1
        yield cpu, gpu, backend
    finally:
        assert lib.stories_decode_destroy(c.byref(cpu)) == 0
        assert lib.stories_decode_destroy(c.byref(gpu)) == 0 and not any(bytes(gpu))
        assert lib.stories_vulkan_destroy(c.byref(backend)) == 0 and not any(bytes(backend))


def check_vulkan_projection(lib, model):
    lib.stories_vulkan_enable.argtypes = (c.POINTER(StoriesVulkan), c.POINTER(Session))
    lib.stories_vulkan_destroy.argtypes = (c.POINTER(StoriesVulkan),)
    lib.stories_vulkan_enable.restype = lib.stories_vulkan_destroy.restype = c.c_long
    cases = [
        ([1], 12),
        ([1, 403, 407, 261, 378], 16),
        ([1] + [403, 407, 261, 378] * 31 + [403, 407], 1),
    ]

    def compare_steps(case):
        prefix, steps = case
        cpu_logits, gpu_logits = (c.c_float * VOCAB)(), (c.c_float * VOCAB)()
        with paired_projection_sessions(lib, model, prefix, cpu_logits, gpu_logits) as (cpu, gpu, backend):
            max_error = compare_projection_logits(model, cpu_logits, gpu_logits)
            for index in range(steps):
                token = cpu.next_token
                assert lib.stories_decode_step(c.byref(cpu), token, cpu_logits) == 0
                assert lib.stories_decode_step(c.byref(gpu), token, gpu_logits) == 0
                max_error = max(max_error, compare_projection_logits(model, cpu_logits, gpu_logits))
                assert confirm_state(cpu) == confirm_state(gpu)
                assert backend.completed == index + 2 and backend.error == 0 and backend.uploads == 1
                assert backend.submissions == backend.completed
        return 1 + steps, max_error

    with ThreadPoolExecutor(max_workers=2) as workers:
        stats = list(workers.map(compare_steps, cases))
    checked = sum(count for count, _ in stats)
    max_error = max(error for _, error in stats)

    draft_ids = [403, 407, 261, 378, 432, 383, 286, 261]
    cpu_logits, gpu_logits = (c.c_float * VOCAB)(), (c.c_float * VOCAB)()
    with paired_projection_sessions(lib, model, [1], cpu_logits, gpu_logits) as (cpu, gpu, backend):
        states = confirm_state(cpu), confirm_state(gpu)
        projected = 1
        for submissions, count in enumerate((2, 4, 8), start=2):
            draft = (c.c_uint64 * count)(*draft_ids[:count])
            rows = (c.c_float * (VOCAB * count))(), (c.c_float * (VOCAB * count))()
            for index, session in enumerate((cpu, gpu)):
                state = c.byref(session)
                assert lib.kv_cache_checkpoint(state) == 0
                assert lib.stories_decode_draft_logits(state, draft, count, rows[index]) == 0
                assert lib.kv_cache_rollback(state) == 0
                assert confirm_state(session) == states[index]
            max_error = max(max_error, compare_projection_logits(model, *rows))
            projected += count
            assert backend.completed == projected and backend.submissions == submissions

        draft = (c.c_uint64 * len(draft_ids))(*draft_ids)
        answers = Verification(), Verification()
        for session, answer in zip((cpu, gpu), answers):
            assert lib.stories_verify_greedy(c.byref(session), draft, len(draft), 2, c.byref(answer)) == 0
        assert bytes(answers[0]) == bytes(answers[1])
        assert answers[1].accepted > 0
        assert confirm_state(cpu) == confirm_state(gpu)
        assert backend.completed == projected + len(draft) and backend.submissions == 5
        assert backend.error == 0 and backend.uploads == 1

    # A amostragem pede as linhas de logits do lote, além da previsão inicial.
    cpu_sampler, gpu_sampler = Sampler(17), Sampler(17)
    draft = (c.c_uint64 * 3)(403, 407, 261)
    results = Verification(), Verification()
    with paired_projection_sessions(
        lib, model, [1], cpu_sampler.logits, gpu_sampler.logits
    ) as (cpu, gpu, backend):
        for session, sampler, result in zip((cpu, gpu), (cpu_sampler, gpu_sampler), results):
            assert lib.stories_verify_sample(
                c.byref(session), draft, len(draft), 2, c.byref(sampler), c.byref(result)
            ) == 0
        assert bytes(results[0]) == bytes(results[1])
        assert cpu_sampler.seed == gpu_sampler.seed
        max_error = max(max_error, compare_projection_logits(model, cpu_sampler.logits, gpu_sampler.logits))
        assert confirm_state(cpu) == confirm_state(gpu)
        assert backend.completed == 1 + len(draft) and backend.error == 0 and backend.uploads == 1
        assert backend.submissions == 2

    isolated = Model.from_buffer_copy(bytes(model))
    if model.output_dtype == 8:
        size = VOCAB * (WIDTH // 32) * 34
        bad_weights = c.create_string_buffer(c.string_at(model.output, size), size)
        struct.pack_into("<H", bad_weights, size - 34, 0x7e00)
    else:
        bad_weights = (c.c_float * (VOCAB * WIDTH))(math.nan)
    cpu_logits, gpu_logits = (c.c_float * VOCAB)(), (c.c_float * VOCAB)()
    with paired_projection_sessions(lib, model, [1], cpu_logits, gpu_logits, isolated) as (cpu, gpu, backend):
        snapshot = confirm_state(gpu), bytes(gpu_logits)
        token = gpu.next_token
        isolated.output = c.addressof(bad_weights)
        assert lib.stories_decode_step(c.byref(gpu), token, gpu_logits) == -ERANGE
        assert (confirm_state(gpu), bytes(gpu_logits)) == snapshot
        assert backend.completed == 1 and backend.error == -ERANGE and backend.uploads == 1
        isolated.output = model.output
        assert lib.stories_decode_step(c.byref(cpu), token, cpu_logits) == 0
        assert lib.stories_decode_step(c.byref(gpu), token, gpu_logits) == 0
        assert bytes(cpu_logits) == bytes(gpu_logits)
        assert confirm_state(cpu) == confirm_state(gpu)
        assert backend.completed == 1 and backend.error == -ERANGE and backend.uploads == 1
    if model.output_dtype == 8:
        print(f"{checked} projeções Vulkan Q8_0, lotes de 2, 4 e 8 e amostragem com IDs e K/V iguais à CPU")
        print(f"Maior erro normalizado nos logits Vulkan Q8_0: {max_error:.6g}")
    else:
        print(f"{checked} projeções Vulkan e uma rodada de amostragem com logits e K/V iguais à CPU")
    print("Lotes de 2, 4 e 8 posições produziram todas as linhas em um despacho por lote")
    print("Falha dupla da projeção preservou cache e logits e permitiu retomar em CPU")


def check_avx2_projection(lib, model):
    cases = [
        ([1], 16),
        ([1, 403, 407, 261, 378], 24),
        ([1] + [403, 407, 261, 378] * 31 + [403, 407], 1),
    ]

    def scaled_error(actual, expected):
        return max(abs(got - want) / (1 + abs(want)) for got, want in zip(actual, expected))

    def compare_case(case):
        prefix, steps = case
        cpu, vector = Session(), Session()
        cpu_logits, vector_logits = (c.c_float * VOCAB)(), (c.c_float * VOCAB)()
        ids = (c.c_uint64 * len(prefix))(*prefix)
        logit_peak = kv_peak = 0.0
        try:
            for session in (cpu, vector):
                assert lib.stories_decode_init(c.byref(session), c.byref(model), CONTEXT) == 0
            assert lib.stories_decode_enable_avx2(c.byref(vector)) == 0
            assert vector.cpu_matvec != cpu.cpu_matvec
            assert lib.stories_decode_prefill(c.byref(cpu), ids, len(prefix), cpu_logits) == 0
            assert lib.stories_decode_prefill(c.byref(vector), ids, len(prefix), vector_logits) == 0
            assert lib.stories_decode_enable_avx2(c.byref(vector)) == -EBUSY
            for position in range(steps + 1):
                cpu_state, vector_state = confirm_state(cpu), confirm_state(vector)
                assert cpu_state[:-1] == vector_state[:-1]
                size = len(cpu_state[-1]) // 4
                cpu_kv = struct.unpack(f"<{size}f", cpu_state[-1])
                vector_kv = struct.unpack(f"<{size}f", vector_state[-1])
                kv_peak = max(kv_peak, scaled_error(vector_kv, cpu_kv))
                logit_peak = max(logit_peak, scaled_error(vector_logits, cpu_logits))
                if position < steps:
                    token = cpu.next_token
                    assert lib.stories_decode_step(c.byref(cpu), token, cpu_logits) == 0
                    assert lib.stories_decode_step(c.byref(vector), token, vector_logits) == 0
            assert logit_peak <= TOLERANCE and kv_peak <= TOLERANCE, (logit_peak, kv_peak)
            return steps + 1, logit_peak, kv_peak
        finally:
            for session in (cpu, vector):
                assert lib.stories_decode_destroy(c.byref(session)) == 0
                assert not any(bytes(session))

    with ThreadPoolExecutor(max_workers=3) as workers:
        results = list(workers.map(compare_case, cases))
    print(f"{sum(count for count, _, _ in results)} posições com AVX2/FMA e IDs iguais à CPU escalar")
    print(f"Maior erro relativo normalizado com AVX2/FMA: logits {max(row[1] for row in results):.6g}, "
          f"cache K/V {max(row[2] for row in results):.6g}")


def pack_q8_output(source, model):
    """Cria uma variante de teste que troca somente o tensor output.weight."""
    gguf = bytearray(source.read_bytes())
    _, _, table, data, count, alignment, _, _ = model.file
    weights = (c.c_float * (VOCAB * WIDTH)).from_address(model.output)
    packed = bytearray()
    for index in range(0, len(weights), 32):
        block = weights[index:index + 32]
        encoded_scale = struct.pack("<e", max(map(abs, block)) / 127)
        scale, = struct.unpack("<e", encoded_scale)
        integers = [max(-127, min(127, round(x / scale))) if scale else 0 for x in block]
        packed += encoded_scale + struct.pack("<32b", *integers)

    removed = (c.sizeof(weights) - len(packed)) // alignment * alignment
    output_offset = model.output - model.file[0] - data
    for _ in range(count):
        name_size, = struct.unpack_from("<Q", gguf, table)
        rank_at = table + 8 + name_size
        rank, = struct.unpack_from("<I", gguf, rank_at)
        type_at = rank_at + 4 + rank * 8
        dtype, offset = struct.unpack_from("<IQ", gguf, type_at)
        if offset == output_offset:
            assert gguf[table + 8:rank_at] == b"output.weight" and dtype == 0
            struct.pack_into("<I", gguf, type_at, 8)
        elif offset > output_offset:
            struct.pack_into("<Q", gguf, type_at + 4, offset - removed)
        table = type_at + 12
    start = data + output_offset
    padding = c.sizeof(weights) - len(packed) - removed
    gguf[start:start + c.sizeof(weights)] = packed + bytes(padding)
    return gguf, packed


def check_q8_projection(lib, fp32, original_path, avx2=False, vulkan=False):
    data, packed = pack_q8_output(original_path, fp32)
    reference = Model.from_buffer_copy(fp32)
    weights = (c.c_float * (VOCAB * WIDTH))(*(
        scale * integer for scale, *integers in struct.iter_unpack("<e32b", packed) for integer in integers
    ))
    reference.output = c.addressof(weights)
    quantized = Model()
    models = (reference, quantized, quantized) if avx2 else (reference, quantized)

    def compare(case):
        prefix, steps = case
        ids = (c.c_uint64 * len(prefix))(*prefix)
        sessions = [Session() for _ in models]
        logits = [(c.c_float * VOCAB)() for _ in models]
        max_error = 0.0

        def compare_logits(rows):
            nonlocal max_error
            assert bytes(rows[0]) == bytes(rows[1])
            if avx2:
                error = max(abs(actual - expected) / (1 + abs(expected))
                            for actual, expected in zip(rows[2], rows[1]))
                assert error <= TOLERANCE
                max_error = max(max_error, error)

        try:
            for index, (session, model, out) in enumerate(zip(sessions, models, logits)):
                assert lib.stories_decode_init(c.byref(session), c.byref(model), CONTEXT) == 0
                if index == 2:
                    assert lib.stories_decode_enable_avx2(c.byref(session)) == 0
                    assert session.cpu_q8_matvec == c.cast(lib.matvec_q8_0_avx2, c.c_void_p).value
                    # Isola o kernel Q8_0 e permite comparar o cache bit a bit.
                    session.cpu_matvec = sessions[1].cpu_matvec
                assert lib.stories_decode_prefill(c.byref(session), ids, len(prefix), out) == 0
            for index in range(steps + 1):
                compare_logits(logits)
                state = confirm_state(sessions[0])
                assert all(confirm_state(session) == state for session in sessions[1:])
                if index < steps:
                    token = sessions[0].next_token
                    for session, out in zip(sessions, logits):
                        assert lib.stories_decode_step(c.byref(session), token, out) == 0

            draft = (c.c_uint64 * 8)(403, 407, 261, 378, 432, 383, 286, 261)
            rows = [(c.c_float * (len(draft) * VOCAB))() for _ in models]
            for session, out in zip(sessions, rows):
                state = c.byref(session)
                before = confirm_state(session)
                assert lib.kv_cache_checkpoint(state) == 0
                assert lib.stories_decode_draft_logits(state, draft, len(draft), out) == 0
                assert lib.kv_cache_rollback(state) == 0
                assert confirm_state(session) == before
            compare_logits(rows)
        finally:
            for session in sessions:
                assert lib.stories_decode_destroy(c.byref(session)) == 0
        return steps + 1 + len(draft), max_error

    with TemporaryDirectory(prefix="ramvex-stories-q8-") as directory:
        path = Path(directory) / "stories-q8.gguf"
        path.write_bytes(data)
        with path.open("rb") as file:
            assert lib.stories_model_map_fd(c.byref(quantized), file.fileno()) == 0
        try:
            assert quantized.output_dtype == 8
            assert c.string_at(quantized.output, len(packed)) == packed
            cases = [([1], 16), ([1, 403, 407, 261, 378], 24), ([1, 432, 383, 286, 261], 16)]
            with ThreadPoolExecutor(max_workers=len(cases)) as workers:
                results = list(workers.map(compare, cases))
            if vulkan:
                check_vulkan_projection(lib, quantized)
        finally:
            assert lib.stories_model_unmap(c.byref(quantized)) == 0
            assert not any(bytes(quantized))
    positions = sum(count for count, _ in results)
    print(f"{positions} posições Q8_0 com logits escalares idênticos aos pesos desquantizados")
    if avx2:
        print(f"{positions} posições Q8_0 com AVX2/FMA, erro normalizado máximo {max(error for _, error in results):.6g}")
    print("IDs, estado confirmado e cache K/V coincidiram nas três sessões e após rollback")


def bind_library(library_path):
    lib = c.CDLL(library_path)
    for name, types in {
        "stories_model_map_fd": (c.POINTER(Model), c.c_int),
        "stories_model_unmap": (c.POINTER(Model),),
        "stories_decode_init": (c.POINTER(Session), c.POINTER(Model), c.c_uint64),
        "stories_decode_prefill": (c.POINTER(Session), c.POINTER(c.c_uint64), c.c_uint64, c.c_void_p),
        "stories_decode_step": (c.POINTER(Session), c.c_uint64, c.c_void_p),
        "stories_decode_destroy": (c.POINTER(Session),),
        "stories_decode_enable_avx2": (c.POINTER(Session),),
        "stories_decode_draft_next": (c.POINTER(Session), c.c_uint64),
        "stories_decode_draft_logits": (c.POINTER(Session), c.POINTER(c.c_uint64), c.c_uint64, c.c_void_p),
        "stories_verify_greedy": (c.POINTER(Session), c.POINTER(c.c_uint64), c.c_uint64, c.c_uint64, c.c_void_p),
        "stories_prompt_lookup": (c.POINTER(c.c_uint64), c.c_uint64, c.POINTER(c.c_uint64), c.c_uint64),
        "stories_generate_greedy": (
            c.POINTER(Session), c.POINTER(c.c_uint64), c.c_uint64, c.c_uint64, c.c_uint64, c.c_uint64
        ),
        "stories_generate_profile": (
            c.POINTER(Session), c.POINTER(c.c_uint64), c.c_uint64, c.c_uint64, c.c_uint64, c.c_uint64,
            c.POINTER(Sampler), c.POINTER(GenerationStats),
        ),
        "softmax_weights_f32": (c.POINTER(c.c_float), c.c_uint64, c.POINTER(c.c_double)),
        "categorical_sample_f64": (c.POINTER(c.c_double), c.c_uint64, c.c_double),
        "speculative_sample_f64": (
            c.POINTER(c.c_double), c.POINTER(c.c_double), c.c_uint64, c.c_uint64,
            c.POINTER(SampleDecision), c.c_double, c.c_double,
        ),
        "stories_verify_sample": (
            c.POINTER(Session), c.POINTER(c.c_uint64), c.c_uint64, c.c_uint64, c.POINTER(Sampler), c.POINTER(Verification)
        ),
        "kv_cache_checkpoint": (c.c_void_p,),
        "kv_cache_rollback": (c.c_void_p,),
    }.items():
        method = getattr(lib, name)
        method.argtypes, method.restype = types, c.c_long
    lib.sampling_uniform.argtypes = (c.POINTER(c.c_uint64),)
    lib.sampling_uniform.restype = c.c_double
    return lib


@contextmanager
def runtime_library(build, vulkan=False):
    if vulkan:
        check_vulkan_storage(build)
    with TemporaryDirectory(prefix="ramvex-stories-ref-") as tmp:
        library_path = Path(tmp) / "stories.so"
        command = [os.environ.get("LD", "ld"), "-shared", "-Bsymbolic", "-z", "noexecstack", "-o", library_path]
        objects = (*OBJECTS, *VULKAN_OBJECTS) if vulkan else OBJECTS
        loader = [os.environ.get("VULKAN_LOADER", "-l:libvulkan.so.1")] if vulkan else []
        subprocess.run([*command, *(build / path for path in objects), *loader], check=True)
        yield bind_library(library_path)


def check_vulkan_storage(build):
    symbols = {"VulkanMatvec_size", "StoriesVulkan_size", "StoriesVulkan.matvec"}
    listing = subprocess.check_output(
        [os.environ.get("NM", "nm"), "-P", "--defined-only", build / "stories_vulkan_projection.o"], text=True
    )
    layout = {}
    for line in listing.splitlines():
        name, _, value, *_ = line.split()
        if name in symbols:
            layout[name] = int(value, 16)
    if (layout.keys() != symbols
            or layout["VulkanMatvec_size"] > c.sizeof(VulkanMatvec)
            or layout["StoriesVulkan_size"] > c.sizeof(StoriesVulkan)
            or layout["StoriesVulkan.matvec"] != StoriesVulkan.matvec.offset):
        raise ValueError(f"Layout Vulkan incompatível com o teste em {build} ({layout})")


def verify(args, lib):
    check_sampling_distribution(lib)
    check_window_policy(lib)

    original = load_original(args.checkpoint)
    model = Model()
    with args.gguf.open("rb") as handle:
        assert lib.stories_model_map_fd(c.byref(model), handle.fileno()) == 0
    rng = Random(13)
    cases = [
        ([1], 24),
        ([1, 403, 407, 261, 378], 12),
        ([1] + [rng.randrange(VOCAB) for _ in range(127)], 1),
        ([1] + [rng.randrange(VOCAB) for _ in range(10)], 9),
    ]

    try:
        with ThreadPoolExecutor(max_workers=4) as workers:
            results = list(workers.map(lambda case: compare(lib, model, original, *case), cases))
        check_rollback(lib, model)
        for (prefix, count), (_, _, ids) in zip(cases, results):
            command = [args.build / "ramvex", "stories-generate", args.gguf, str(count), *map(str, prefix)]
            assert [int(line) for line in subprocess.check_output(command).splitlines()] == ids
        print(f"{sum(item[0] for item in results)} posições com {VOCAB} logits cada em quatro sessões")
        print(f"Maior erro |obtido - referência| / (1 + |referência|) = {max(item[1] for item in results):.6g}")
        print("Geração greedy e rollback na fronteira de bloco KV conferidos")
        check_text_completion(args)
        check_speculation(lib, model, args)
        check_automatic(lib, model)
        check_sample_rounds(lib, model)
        if args.avx2:
            check_avx2_projection(lib, model)
        if args.vulkan:
            check_vulkan_projection(lib, model)
        if args.q8:
            check_q8_projection(lib, model, args.gguf, avx2=args.avx2, vulkan=args.vulkan)
    finally:
        assert lib.stories_model_unmap(c.byref(model)) == 0
        assert not any(bytes(model))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("checkpoint", type=Path)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--vulkan", action="store_true", help="compara a projeção Vulkan com a CPU")
    parser.add_argument("--avx2", action="store_true", help="compara AVX2/FMA com a CPU escalar")
    parser.add_argument("--q8", action="store_true", help="compara logits Q8_0 com pesos desquantizados em FP32")
    args = parser.parse_args()
    with runtime_library(args.build, vulkan=args.vulkan) as lib:
        verify(args, lib)


if __name__ == "__main__":
    main()

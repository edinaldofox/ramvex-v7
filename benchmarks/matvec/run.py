#!/usr/bin/env python3
"""Compara projeções FP32 e Q8_0 de Stories260K em CPU escalar e AVX2/FMA."""

import argparse
from contextlib import contextmanager
import csv
import ctypes as c
import os
from pathlib import Path
from random import Random
import subprocess
import sys
from tempfile import TemporaryDirectory, TemporaryFile
from time import perf_counter_ns

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tests"))
from check_stories260k import (
    HIDDEN, KV, TOLERANCE, VOCAB, WIDTH, GenerationStats, Model, Session, Verification,
    pack_q8_output, runtime_library,
)

PROJECTIONS = 32
PREFIX = (1, 403, 407, 261, 378)
DRAFT = (403, 407, 261, 378, 432, 383, 286, 261)
WARMUP = 3
SEED = 24
Arena = c.c_uint64 * 4


@contextmanager
def batch_library(build):
    with TemporaryDirectory(prefix="ramvex-matvec-bench-") as directory:
        path = Path(directory) / "batch.so"
        subprocess.run(
            [os.environ.get("LD", "ld"), "-shared", "-z", "noexecstack", "-o", path, build / "matvec_bench.o"],
            check=True,
        )
        library = c.CDLL(path)
        batch = library.matvec_bench_batch
        batch.argtypes = (c.c_void_p, c.POINTER(Arena), c.c_void_p, c.c_void_p, c.c_void_p,
                          c.c_uint64, c.c_uint64, c.c_uint64)
        batch.restype = c.c_long
        yield batch


def benchmark_projection(lib, batch, model, writer, repetitions):
    lib.arena_init.argtypes = (c.POINTER(Arena), c.c_uint64)
    lib.arena_destroy.argtypes = (c.POINTER(Arena),)
    lib.arena_init.restype = lib.arena_destroy.restype = c.c_long
    arena = Arena()
    state = c.byref(arena)
    assert lib.arena_init(state, VOCAB * 4 + 16) == 0
    cases = [
        ("chave", KV, WIDTH, model.layers[2]),
        ("consulta", WIDTH, WIDTH, model.layers[1]),
        ("gate", HIDDEN, WIDTH, model.layers[6]),
        ("descida", WIDTH, HIDDEN, model.layers[7]),
        ("logits", VOCAB, WIDTH, model.output),
    ]
    q8 = model.output_dtype == 8
    if q8:
        cases = cases[-1:]
    scalar, avx2 = (lib.matvec_q8_0_scalar, lib.matvec_q8_0_avx2) if q8 else (
        lib.matvec_f32_scalar, lib.matvec_f32_avx2
    )
    selectors = {"escalar": c.cast(scalar, c.c_void_p), "avx2": c.cast(avx2, c.c_void_p)}
    rng = Random(SEED)
    try:
        for name, rows, cols, weights in cases:
            vectors = (c.c_float * (PROJECTIONS * cols))(
                *(rng.uniform(-2.0, 2.0) for _ in range(PROJECTIONS * cols))
            )
            outputs = c.c_float * (PROJECTIONS * rows)
            reference, measured = outputs(), outputs()
            assert batch(selectors["escalar"], state, reference, weights, vectors, rows, cols, PROJECTIONS) == 0
            for repetition in range(1 - WARMUP, repetitions + 1):
                modes = list(selectors)
                rng.shuffle(modes)
                for mode in modes:
                    kernel = selectors[mode]
                    start = perf_counter_ns()
                    status = batch(kernel, state, measured, weights, vectors, rows, cols, PROJECTIONS)
                    duration = perf_counter_ns() - start
                    assert status == 0
                    error = max(abs(got - want) / (1 + abs(want)) for got, want in zip(measured, reference))
                    assert error <= TOLERANCE
                    if repetition > 0:
                        writer.writerow((repetition, name, mode, rows, cols, PROJECTIONS,
                                         duration, "", "", f"{error:.9g}"))
    finally:
        assert lib.arena_destroy(state) == 0


def measure_decode(lib, model, mode, draft=None):
    session, profile = Session(), GenerationStats()
    prefix = PREFIX if draft is None else (1,)
    history = (c.c_uint64 * (len(prefix) + PROJECTIONS))(*prefix)
    logits = (c.c_float * VOCAB)()
    result = Verification()
    state = c.byref(session)
    try:
        assert lib.stories_decode_init(state, c.byref(model), len(history) - 1) == 0
        if mode != "escalar":
            scalar = session.cpu_matvec
            assert lib.stories_decode_enable_avx2(state) == 0
            if mode == "avx2_q8":
                session.cpu_matvec = scalar
        start = perf_counter_ns()
        assert lib.stories_decode_prefill(state, history, len(prefix), logits) == 0
        prefilled = perf_counter_ns()
        if draft is None:
            count = lib.stories_generate_profile(state, history, len(prefix), PROJECTIONS, 2, 0, None, c.byref(profile))
            duration = perf_counter_ns() - prefilled
            assert 0 < count <= PROJECTIONS
            output = tuple(history[len(prefix):len(prefix) + count])
        else:
            count = len(draft)
            status = lib.stories_verify_greedy(state, draft, count, 2, c.byref(result))
            duration = perf_counter_ns() - prefilled
            assert status == 0 and result.accepted == count
            output = result.accepted, result.next_token
        return output, count, prefilled - start, duration
    finally:
        assert lib.stories_decode_destroy(state) == 0


def benchmark_decode(lib, model, writer, repetitions, draft=None):
    reference, _, _, _ = measure_decode(lib, model, "escalar", draft)
    rng = Random(SEED)
    workload = "decode" if draft is None else "verificacao"
    for repetition in range(1 - WARMUP, repetitions + 1):
        modes = ["escalar", "avx2"]
        if model.output_dtype == 8:
            modes.append("avx2_q8")
        rng.shuffle(modes)
        for mode in modes:
            output, count, prefill_ns, decode_ns = measure_decode(lib, model, mode, draft)
            assert output == reference
            if repetition > 0:
                writer.writerow((repetition, workload, mode, "", "", count,
                                 "", prefill_ns, decode_ns, ""))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--repetitions", type=int, default=40)
    parser.add_argument("--q8", action="store_true", help="gera uma variante temporária com output.weight Q8_0")
    args = parser.parse_args()
    if args.repetitions < 10:
        parser.error("use pelo menos 10 repetições")
    with runtime_library(args.build) as lib, batch_library(args.build) as batch:
        lib.matvec_f32_select.argtypes = ()
        lib.matvec_f32_select.restype = c.c_void_p
        assert lib.matvec_f32_select() == c.cast(lib.matvec_f32_avx2, c.c_void_p).value
        model, quantized = Model(), Model()
        with args.gguf.open("rb") as gguf:
            assert lib.stories_model_map_fd(c.byref(model), gguf.fileno()) == 0
        try:
            weights = model
            if args.q8:
                assert model.output_dtype == 0
                data, _ = pack_q8_output(args.gguf, model)
                with TemporaryFile() as temporary:
                    temporary.write(data)
                    temporary.flush()
                    assert lib.stories_model_map_fd(c.byref(quantized), temporary.fileno()) == 0
                weights = quantized
            writer = csv.writer(sys.stdout, lineterminator="\n")
            writer.writerow(("repetition", "workload", "backend", "rows", "cols", "items",
                             "projection_ns", "prefill_ns", "decode_ns", "scaled_error"))
            benchmark_projection(lib, batch, weights, writer, args.repetitions)
            benchmark_decode(lib, weights, writer, args.repetitions)
            if weights.output_dtype == 8:
                benchmark_decode(lib, weights, writer, args.repetitions, (c.c_uint64 * len(DRAFT))(*DRAFT))
        finally:
            assert lib.stories_model_unmap(c.byref(quantized)) == 0
            assert lib.stories_model_unmap(c.byref(model)) == 0


if __name__ == "__main__":
    main()

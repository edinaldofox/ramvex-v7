#!/usr/bin/env python3
"""Compara projeção e verificação Q8_0 nos caminhos de CPU e Vulkan."""

import argparse
import csv
import ctypes as c
from pathlib import Path
from random import Random
import sys
from tempfile import TemporaryFile
from time import perf_counter_ns

from run import (
    Arena, Logits, LOGIT_BYTES, Model, PROJECTIONS, Session, StoriesVulkan,
    VECTOR_BYTES, VOCAB, VulkanMatvec, WAIT_NS, WARMUP, WIDTH, bind, runtime_library,
)
from batch import DRAFT
from check_stories260k import Verification, compare_projection_logits, confirm_state, pack_q8_output

SEED = 24
MATRIX_BYTES = VOCAB * (WIDTH // 32) * 34
CAPACITY = MATRIX_BYTES + len(DRAFT) * VECTOR_BYTES


def bind_q8(lib):
    matrix = c.POINTER(VulkanMatvec)
    for name, types in {
        "matvec_q8_0_scalar": lib.matvec_f32_scalar.argtypes,
        "matvec_q8_0_avx2": lib.matvec_f32_scalar.argtypes,
        "vk_matvec_init_q8_0": (matrix, c.c_uint64),
        "vk_matvec_submit_bound_batch": (matrix, c.c_void_p, c.c_uint64),
        "matvec_f32_select": (),
    }.items():
        method = getattr(lib, name)
        method.argtypes = types
        method.restype = c.c_void_p if name == "matvec_f32_select" else c.c_long
    assert lib.matvec_f32_select() == c.cast(lib.matvec_f32_avx2, c.c_void_p).value


def measure_projection(lib, model, writer, repetitions):
    rng = Random(SEED)
    inputs = (c.c_float * (PROJECTIONS * WIDTH))(
        *(rng.uniform(-2, 2) for _ in range(PROJECTIONS * WIDTH))
    )
    expected = (c.c_float * (PROJECTIONS * VOCAB))()
    arena, context = Arena(), VulkanMatvec()
    scalar, gpu = c.byref(arena), c.byref(context)
    assert lib.arena_init(scalar, LOGIT_BYTES + 16) == 0
    try:
        assert lib.vk_matvec_init_q8_0(gpu, CAPACITY) == 0
        assert lib.vk_matvec_bind_matrix(gpu, model.output, VOCAB, WIDTH) == 0
        for position in range(PROJECTIONS):
            assert lib.matvec_q8_0_scalar(
                scalar, c.byref(expected, position * LOGIT_BYTES), model.output,
                c.byref(inputs, position * VECTOR_BYTES), VOCAB, WIDTH
            ) == 0
        modes = [
            ("cpu_escalar", 1, lib.matvec_q8_0_scalar),
            ("cpu_avx2", 1, lib.matvec_q8_0_avx2),
            ("vulkan", 1, None),
            ("vulkan", len(DRAFT), None),
        ]
        for repetition in range(1 - WARMUP, repetitions + 1):
            rng.shuffle(modes)
            for mode, width, kernel in modes:
                observed = (c.c_float * (PROJECTIONS * VOCAB))()
                total_ns = submit_ns = collect_ns = 0
                for position in range(0, PROJECTIONS, width):
                    vector = c.byref(inputs, position * VECTOR_BYTES)
                    result = c.byref(observed, position * LOGIT_BYTES)
                    start = perf_counter_ns()
                    if kernel is None:
                        status = lib.vk_matvec_submit_bound_batch(gpu, vector, width)
                        submitted = perf_counter_ns()
                        assert status == 0
                        status = lib.vk_matvec_collect(gpu, result, width * LOGIT_BYTES, WAIT_NS)
                        finished = perf_counter_ns()
                        submit_ns += submitted - start
                        collect_ns += finished - submitted
                    else:
                        status = kernel(scalar, result, model.output, vector, VOCAB, WIDTH)
                        finished = perf_counter_ns()
                    total_ns += finished - start
                    assert status == 0
                error = compare_projection_logits(model, expected, observed)
                if repetition > 0:
                    writer.writerow((repetition, "projecao", mode, width, PROJECTIONS,
                                     total_ns, submit_ns, collect_ns, f"{error:.9g}"))
    finally:
        assert lib.vk_matvec_destroy(gpu) == 0
        assert lib.arena_destroy(scalar) == 0


def measure_round(lib, model, mode, prefix, draft):
    session, backend = Session(), StoriesVulkan()
    state = c.byref(session)
    result, logits = Verification(), Logits()
    try:
        assert lib.stories_decode_init(state, c.byref(model), 128) == 0
        if mode == "vulkan":
            assert lib.stories_vulkan_enable(c.byref(backend), state) == 0
        elif mode.startswith("cpu_avx2"):
            scalar = session.cpu_matvec
            assert lib.stories_decode_enable_avx2(state) == 0
            if mode == "cpu_avx2_q8":
                session.cpu_matvec = scalar
        assert lib.stories_decode_prefill(state, prefix, len(prefix), logits) == 0
        start = perf_counter_ns()
        status = lib.stories_verify_greedy(state, draft, len(draft), 2, c.byref(result))
        elapsed = perf_counter_ns() - start
        assert status == 0 and result.accepted == len(draft)
        if mode == "vulkan":
            assert (backend.error, backend.uploads, backend.submissions, backend.completed) == (0, 1, 2, 1 + len(draft))
        return elapsed, bytes(result), confirm_state(session)
    finally:
        assert lib.stories_decode_destroy(state) == 0
        assert lib.stories_vulkan_destroy(c.byref(backend)) == 0


def measure_verification(lib, model, writer, repetitions):
    rng = Random(SEED)
    prefix = (c.c_uint64 * 1)(1)
    draft = (c.c_uint64 * len(DRAFT))(*DRAFT)
    modes = ["cpu_escalar", "cpu_avx2_q8", "cpu_avx2_todas", "vulkan"]
    for repetition in range(1 - WARMUP, repetitions + 1):
        rng.shuffle(modes)
        results = {mode: measure_round(lib, model, mode, prefix, draft) for mode in modes}
        for mode, (elapsed, answer, state) in results.items():
            assert answer == results["cpu_escalar"][1]
            reference = results["cpu_escalar"][2]
            if mode == "cpu_avx2_todas":
                assert state[:-1] == reference[:-1]
            else:
                assert state == reference
            if repetition > 0:
                writer.writerow((repetition, "verificacao", mode, len(draft), len(draft), elapsed, "", "", ""))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path, help="GGUF FP32 de origem")
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--repetitions", type=int, default=40)
    args = parser.parse_args()
    if args.repetitions < 10:
        parser.error("use pelo menos 10 repetições")
    with runtime_library(args.build, vulkan=True) as lib, TemporaryFile() as temporary:
        original, quantized = Model(), Model()
        bind(lib)
        bind_q8(lib)
        with args.gguf.open("rb") as source:
            assert lib.stories_model_map_fd(c.byref(original), source.fileno()) == 0
        try:
            assert original.output_dtype == 0
            data, packed = pack_q8_output(args.gguf, original)
            assert len(packed) == MATRIX_BYTES
            temporary.write(data)
            temporary.flush()
            assert lib.stories_model_map_fd(c.byref(quantized), temporary.fileno()) == 0
            writer = csv.writer(sys.stdout, lineterminator="\n")
            writer.writerow(("repetition", "workload", "backend", "width", "positions",
                             "total_ns", "submit_ns", "collect_ns", "scaled_error"))
            measure_projection(lib, quantized, writer, args.repetitions)
            measure_verification(lib, quantized, writer, args.repetitions)
        finally:
            assert lib.stories_model_unmap(c.byref(quantized)) == 0
            assert lib.stories_model_unmap(c.byref(original)) == 0


if __name__ == "__main__":
    main()

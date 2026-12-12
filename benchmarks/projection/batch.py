#!/usr/bin/env python3
"""Mede projeções individuais e em lote e uma rodada real de verificação."""

import argparse
import csv
import ctypes as c
from pathlib import Path
from random import Random
import sys
from time import perf_counter_ns

from run import (
    Arena, LOGIT_BYTES, Logits, MATRIX_BYTES, Model, PROJECTIONS, SEED, VECTOR_BYTES,
    VOCAB, WAIT_NS, WARMUP, WIDTH, VulkanMatvec, bind, runtime_library,
)
from check_stories260k import Verification, confirm_state, paired_projection_sessions

WINDOWS = (1, 2, 4, 8)
DRAFT = (403, 407, 261, 378, 432, 383, 286, 261)


def timed_projections(lib, model, scalar, gpu, mode, width, vectors, expected, logits):
    scalar_ns = submit_ns = collect_ns = submissions = 0
    step = width if mode == "vulkan_lote" else 1
    for position in range(0, PROJECTIONS, step):
        vector = vectors[position]
        first = position * LOGIT_BYTES
        size = step * LOGIT_BYTES
        if mode == "cpu":
            start = perf_counter_ns()
            status = lib.matvec_f32_scalar(scalar, logits, model.output, vector, VOCAB, WIDTH)
            scalar_ns += perf_counter_ns() - start
        else:
            if mode == "vulkan_lote":
                dispatch, args = lib.vk_matvec_submit_bound_batch, (gpu, vector, step)
            else:
                dispatch, args = lib.vk_matvec_submit_bound, (gpu, vector)
            start = perf_counter_ns()
            status = dispatch(*args)
            submitted = perf_counter_ns()
            assert status == 0
            status = lib.vk_matvec_collect(gpu, logits, size, WAIT_NS)
            finished = perf_counter_ns()
            submit_ns += submitted - start
            collect_ns += finished - submitted
            submissions += 1
        assert status == 0
        assert c.string_at(logits, size) == expected[first:first + size]
    return submissions, scalar_ns, submit_ns, collect_ns


def compare_projection(lib, model, writer, repetitions):
    rng = Random(SEED)
    inputs = (c.c_float * (PROJECTIONS * WIDTH))(
        *(rng.uniform(-2.0, 2.0) for _ in range(PROJECTIONS * WIDTH))
    )
    vectors = [c.byref(inputs, offset * VECTOR_BYTES) for offset in range(PROJECTIONS)]
    arena, context, logits = Arena(), VulkanMatvec(), (c.c_float * (max(WINDOWS) * VOCAB))()
    scalar, gpu = c.byref(arena), c.byref(context)
    assert lib.arena_init(scalar, LOGIT_BYTES + 16) == 0
    try:
        assert lib.vk_matvec_init(gpu, MATRIX_BYTES + max(WINDOWS) * VECTOR_BYTES) == 0
        assert lib.vk_matvec_bind_matrix(gpu, model.output, VOCAB, WIDTH) == 0
        expected = bytearray()
        for vector in vectors:
            assert lib.matvec_f32_scalar(scalar, logits, model.output, vector, VOCAB, WIDTH) == 0
            expected.extend(c.string_at(logits, LOGIT_BYTES))
        for width in WINDOWS:
            for repetition in range(1 - WARMUP, repetitions + 1):
                modes = ["cpu", "vulkan_individual", "vulkan_lote"]
                rng.shuffle(modes)
                for mode in modes:
                    result = timed_projections(lib, model, scalar, gpu, mode, width, vectors, expected, logits)
                    if repetition > 0:
                        writer.writerow((repetition, "projecao", mode, width, PROJECTIONS, *result, ""))
    finally:
        assert lib.vk_matvec_destroy(gpu) == 0
        assert lib.arena_destroy(scalar) == 0


def compare_verification(lib, model, writer, repetitions):
    rng = Random(SEED)
    draft = (c.c_uint64 * len(DRAFT))(*DRAFT)
    for repetition in range(1 - WARMUP, repetitions + 1):
        with paired_projection_sessions(lib, model, [1], Logits(), Logits()) as (cpu, gpu, backend):
            order = [("cpu", cpu), ("vulkan_lote", gpu)]
            rng.shuffle(order)
            outputs, elapsed = {}, {}
            for mode, session in order:
                result = Verification()
                state, reply = c.byref(session), c.byref(result)
                start = perf_counter_ns()
                status = lib.stories_verify_greedy(state, draft, len(draft), 2, reply)
                elapsed[mode] = perf_counter_ns() - start
                assert status == 0 and result.accepted == len(draft)
                outputs[mode] = bytes(result), confirm_state(session)
            assert outputs["cpu"] == outputs["vulkan_lote"]
            assert backend.completed == 1 + len(draft) and backend.submissions == 2
            assert backend.error == 0 and backend.uploads == 1
            if repetition > 0:
                for mode, duration in elapsed.items():
                    writer.writerow(
                        (repetition, "verificacao", mode, len(draft), len(draft),
                         int(mode == "vulkan_lote"), "", "", "", duration)
                    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--repetitions", type=int, default=40)
    args = parser.parse_args()
    if args.repetitions < 10:
        parser.error("use pelo menos 10 repetições")
    with runtime_library(args.build, vulkan=True) as lib, args.gguf.open("rb") as gguf:
        bind(lib)
        lib.vk_matvec_submit_bound_batch.argtypes = (c.POINTER(VulkanMatvec), c.c_void_p, c.c_uint64)
        lib.vk_matvec_submit_bound_batch.restype = c.c_long
        model = Model()
        assert lib.stories_model_map_fd(c.byref(model), gguf.fileno()) == 0
        try:
            writer = csv.writer(sys.stdout, lineterminator="\n")
            writer.writerow((
                "repetition", "workload", "backend", "width", "positions", "submissions",
                "scalar_ns", "submit_ns", "collect_ns", "verify_ns",
            ))
            compare_projection(lib, model, writer, args.repetitions)
            compare_verification(lib, model, writer, args.repetitions)
        finally:
            assert lib.stories_model_unmap(c.byref(model)) == 0


if __name__ == "__main__":
    main()

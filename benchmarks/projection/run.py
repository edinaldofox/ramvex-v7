#!/usr/bin/env python3
"""Mede a projeção de Stories260K com CPU, reenvio Vulkan e reuso de pesos."""

import argparse
import csv
import ctypes as c
from pathlib import Path
from random import Random
import sys
from time import perf_counter_ns

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tests"))
from check_stories260k import (
    VOCAB, WIDTH, GenerationStats, Model, Session, StoriesVulkan, VulkanMatvec, runtime_library,
)

PROJECTIONS = 32
WARMUP = 3
SEED = 21
WAIT_NS = 5_000_000_000
MATRIX_BYTES = VOCAB * WIDTH * 4
VECTOR_BYTES = WIDTH * 4
LOGIT_BYTES = VOCAB * 4
PREFIX = (1, 403, 407, 261, 378)
Arena = c.c_uint64 * 4
Vector = c.c_float * WIDTH
Logits = c.c_float * VOCAB


def bind(lib):
    matvec = c.POINTER(VulkanMatvec)
    arena = c.POINTER(Arena)
    ptr = c.c_void_p
    size = c.c_uint64
    backend = c.POINTER(StoriesVulkan)
    for name, args in {
        "arena_init": (arena, size),
        "arena_destroy": (arena,),
        "matvec_f32_scalar": (arena, ptr, ptr, ptr, size, size),
        "vk_matvec_init": (matvec, size),
        "vk_matvec_destroy": (matvec,),
        "vk_matvec_submit": (matvec, ptr, ptr, size, size),
        "vk_matvec_bind_matrix": (matvec, ptr, size, size),
        "vk_matvec_submit_bound": (matvec, ptr),
        "vk_matvec_collect": (matvec, ptr, size, size),
        "stories_vulkan_enable": (backend, c.POINTER(Session)),
        "stories_vulkan_destroy": (backend,),
    }.items():
        method = getattr(lib, name)
        method.argtypes, method.restype = args, c.c_long


def compare_projection(lib, model, writer, repetitions):
    rng = Random(SEED)
    vectors = [Vector(*(rng.uniform(-2.0, 2.0) for _ in range(WIDTH))) for _ in range(PROJECTIONS)]
    arena, matvec, logits = Arena(), VulkanMatvec(), Logits()
    scalar_context, gpu_context = c.byref(arena), c.byref(matvec)
    assert lib.arena_init(scalar_context, LOGIT_BYTES + 16) == 0
    assert lib.vk_matvec_init(gpu_context, MATRIX_BYTES + VECTOR_BYTES) == 0
    try:
        reference = []
        for vector in vectors:
            assert lib.matvec_f32_scalar(scalar_context, logits, model.output, vector, VOCAB, WIDTH) == 0
            reference.append(bytes(logits))
        for repetition in range(1 - WARMUP, repetitions + 1):
            modes = ["cpu", "vulkan_reenvio", "vulkan_reuso"]
            rng.shuffle(modes)
            for mode in modes:
                matrix_ns = scalar_ns = submit_ns = collect_ns = upload_bytes = 0
                if mode == "vulkan_reuso":
                    start = perf_counter_ns()
                    status = lib.vk_matvec_bind_matrix(gpu_context, model.output, VOCAB, WIDTH)
                    matrix_ns = perf_counter_ns() - start
                    assert status == 0
                    upload_bytes += MATRIX_BYTES
                for vector, expected in zip(vectors, reference):
                    if mode == "cpu":
                        start = perf_counter_ns()
                        status = lib.matvec_f32_scalar(scalar_context, logits, model.output, vector, VOCAB, WIDTH)
                        scalar_ns += perf_counter_ns() - start
                        assert status == 0
                    else:
                        if mode == "vulkan_reenvio":
                            submit = lib.vk_matvec_submit
                            args = (gpu_context, model.output, vector, VOCAB, WIDTH)
                            upload_bytes += MATRIX_BYTES
                        else:
                            submit = lib.vk_matvec_submit_bound
                            args = (gpu_context, vector)
                        start = perf_counter_ns()
                        status = submit(*args)
                        submitted = perf_counter_ns()
                        assert status == 0
                        status = lib.vk_matvec_collect(gpu_context, logits, LOGIT_BYTES, WAIT_NS)
                        collected = perf_counter_ns()
                        assert status == 0
                        submit_ns += submitted - start
                        collect_ns += collected - submitted
                        upload_bytes += VECTOR_BYTES
                    assert bytes(logits) == expected
                if repetition > 0:
                    writer.writerow(
                        (repetition, "projecao", mode, PROJECTIONS, "", upload_bytes, "",
                         matrix_ns, scalar_ns, submit_ns, collect_ns, "", "")
                    )
    finally:
        assert lib.vk_matvec_destroy(gpu_context) == 0
        assert lib.arena_destroy(scalar_context) == 0


def measure_decode(lib, model, mode):
    session, context, logits, counters = Session(), StoriesVulkan(), Logits(), GenerationStats()
    history = (c.c_uint64 * (len(PREFIX) + PROJECTIONS))(*PREFIX)
    state, backend = c.byref(session), c.byref(context)
    try:
        start = perf_counter_ns()
        assert lib.stories_decode_init(state, c.byref(model), len(history) - 1) == 0
        if mode == "vulkan_reuso":
            assert lib.stories_vulkan_enable(backend, state) == 0
        prepared = perf_counter_ns()
        assert lib.stories_decode_prefill(state, history, len(PREFIX), logits) == 0
        prefilled = perf_counter_ns()
        count = lib.stories_generate_profile(state, history, len(PREFIX), PROJECTIONS, 2, 0, None, c.byref(counters))
        decoded = perf_counter_ns()
        assert 0 < count <= PROJECTIONS
        projected = session.tokens - len(PREFIX) + 1
        upload_bytes = 0
        if mode == "vulkan_reuso":
            assert context.completed == projected and context.error == 0 and context.uploads == 1
            upload_bytes = MATRIX_BYTES + projected * VECTOR_BYTES
        metrics = (projected, count, upload_bytes, prepared - start, "", "", "", "",
                   prefilled - prepared, decoded - prefilled)
        return tuple(history[len(PREFIX):len(PREFIX) + count]), metrics
    finally:
        assert lib.stories_decode_destroy(state) == 0
        assert lib.stories_vulkan_destroy(backend) == 0


def run(args, lib, model):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow((
        "repetition", "workload", "backend", "projections", "output_tokens", "upload_bytes", "setup_ns",
        "matrix_upload_ns", "scalar_ns", "submit_ns", "collect_ns", "prefill_ns", "decode_ns",
    ))
    compare_projection(lib, model, writer, args.repetitions)
    reference, _ = measure_decode(lib, model, "cpu")
    rng = Random(SEED)
    for repetition in range(1 - WARMUP, args.repetitions + 1):
        modes = ["cpu", "vulkan_reuso"]
        rng.shuffle(modes)
        for mode in modes:
            tokens, metrics = measure_decode(lib, model, mode)
            assert tokens == reference
            if repetition > 0:
                writer.writerow((repetition, "decode", mode, *metrics))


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
        model = Model()
        assert lib.stories_model_map_fd(c.byref(model), gguf.fileno()) == 0
        try:
            run(args, lib, model)
        finally:
            assert lib.stories_model_unmap(c.byref(model)) == 0


if __name__ == "__main__":
    main()

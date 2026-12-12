#!/usr/bin/env python3
"""Confere a projeção FP32 em lotes de até quatro GPUs Vulkan."""

import argparse
from contextlib import ExitStack
import csv
import ctypes as c
from pathlib import Path
from random import Random
import sys
from time import perf_counter_ns

from run import (
    Arena, LOGIT_BYTES, MATRIX_BYTES, Model, PROJECTIONS, SEED, VECTOR_BYTES,
    VOCAB, WAIT_NS, WARMUP, WIDTH, VulkanMatvec, bind, runtime_library,
)


def gpu_indices(value):
    parts = value.split(",")
    if not 1 <= len(parts) <= 4 or any(not part.isascii() or not part.isdecimal() for part in parts):
        raise argparse.ArgumentTypeError("informe de um a quatro índices separados por vírgula")
    indices = tuple(map(int, parts))
    if len(set(indices)) != len(indices) or any(index >= 32 for index in indices):
        raise argparse.ArgumentTypeError("cada índice deve ser distinto e estar entre 0 e 31")
    return indices


def check(code, operation):
    if code:
        raise RuntimeError(f"{operation} falhou com código {code}")


def measure(lib, jobs, inputs, output, parallel):
    start = perf_counter_ns()
    for first in range(0, len(jobs), parallel):
        wave = jobs[first:first + parallel]
        for gpu, offset, count in wave:
            code = lib.vk_matvec_submit_bound_batch(gpu, c.byref(inputs, offset * VECTOR_BYTES), count)
            check(code, "submissão")
        for gpu, offset, count in wave:
            out = c.byref(output, offset * LOGIT_BYTES)
            code = lib.vk_matvec_collect(gpu, out, count * LOGIT_BYTES, WAIT_NS)
            check(code, "coleta")
    return perf_counter_ns() - start


def experiment(lib, model, indices, batch, repetitions):
    rng = Random(SEED)
    inputs = (c.c_float * (PROJECTIONS * WIDTH))(
        *(rng.uniform(-2.0, 2.0) for _ in range(PROJECTIONS * WIDTH))
    )
    reference = (c.c_float * (PROJECTIONS * VOCAB))()
    output = type(reference)()
    with ExitStack() as cleanup:
        arena = Arena()
        check(lib.arena_init(c.byref(arena), LOGIT_BYTES + 16), "arena escalar")
        cleanup.callback(lambda: check(lib.arena_destroy(c.byref(arena)), "liberação da arena"))
        for offset in range(PROJECTIONS):
            code = lib.matvec_f32_scalar(
                c.byref(arena), c.byref(reference, offset * LOGIT_BYTES), model.output,
                c.byref(inputs, offset * VECTOR_BYTES), VOCAB, WIDTH,
            )
            check(code, "referência escalar")

        contexts = []
        for index in indices:
            context = VulkanMatvec()
            gpu = c.byref(context)
            check(lib.vk_matvec_init_on_device(gpu, MATRIX_BYTES + batch * VECTOR_BYTES, index),
                  f"inicialização da GPU {index}")
            cleanup.callback(lambda ctx=gpu: check(lib.vk_matvec_destroy(ctx), "liberação da GPU"))
            check(lib.vk_matvec_bind_matrix(gpu, model.output, VOCAB, WIDTH), f"pesos da GPU {index}")
            contexts.append(gpu)

        jobs = [(contexts[i % len(contexts)], offset, min(batch, PROJECTIONS - offset))
                for i, offset in enumerate(range(0, PROJECTIONS, batch))]
        expected = bytes(reference)
        writer = csv.writer(sys.stdout, lineterminator="\n")
        writer.writerow(("repeticao", "modo", "gpus", "lote_maximo", "posicoes", "despachos",
                         "entrada_bytes", "saida_bytes", "tempo_ns"))
        for repetition in range(1 - WARMUP, repetitions + 1):
            modes = [("serial", 1), ("concorrente", len(contexts))]
            rng.shuffle(modes)
            for mode, parallel in modes:
                elapsed = measure(lib, jobs, inputs, output, parallel)
                if bytes(output) != expected:
                    raise RuntimeError(f"{mode}: logits divergiram da referência escalar")
                if repetition > 0:
                    writer.writerow((repetition, mode, len(contexts), batch, PROJECTIONS, len(jobs),
                                     PROJECTIONS * VECTOR_BYTES, PROJECTIONS * LOGIT_BYTES, elapsed))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--gpus", type=gpu_indices, default=(0,))
    parser.add_argument("--batch", type=int, choices=range(1, 9), default=8)
    parser.add_argument("--repetitions", type=int, default=40)
    args = parser.parse_args()
    if args.repetitions < 10:
        parser.error("use pelo menos dez repetições")
    with runtime_library(args.build, vulkan=True) as lib, args.gguf.open("rb") as gguf:
        bind(lib)
        lib.vk_matvec_init_on_device.argtypes = (c.POINTER(VulkanMatvec), c.c_uint64, c.c_uint32)
        lib.vk_matvec_init_on_device.restype = c.c_long
        lib.vk_matvec_submit_bound_batch.argtypes = (c.POINTER(VulkanMatvec), c.c_void_p, c.c_uint64)
        lib.vk_matvec_submit_bound_batch.restype = c.c_long
        model = Model()
        check(lib.stories_model_map_fd(c.byref(model), gguf.fileno()), "mapeamento GGUF")
        try:
            experiment(lib, model, args.gpus, args.batch, args.repetitions)
        finally:
            check(lib.stories_model_unmap(c.byref(model)), "liberação GGUF")


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError) as error:
        raise SystemExit(str(error)) from None

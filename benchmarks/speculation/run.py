#!/usr/bin/env python3
"""Mede prefill e geração de Stories260K com janelas fixas e adaptativa."""

import argparse
import csv
import ctypes as c
from pathlib import Path
from random import Random
import subprocess
import sys
from time import perf_counter_ns

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tests"))
from check_stories260k import CONTEXT, WINDOW_AUTO, GenerationStats, Model, Sampler, Session, runtime_library


CASES = (
    ("natural", "A little girl found a small box in the garden."),
    ("repetido", "Once upon a time. Once upon a time. Once upon"),
    ("contexto_longo", "Once upon a time. " * 18 + "Once upon"),
)
WINDOWS = tuple(range(9)) + (WINDOW_AUTO,)
LIMIT = 32
SEED = 17
WARMUP = 3


def measure(lib, weights, prefix, window, sample):
    session, sampler, profile = Session(), Sampler(SEED), GenerationStats()
    history = (c.c_uint64 * (CONTEXT + 1))(*prefix)
    capacity = min(CONTEXT, len(prefix) + LIMIT - 1)
    assert lib.stories_decode_init(c.byref(session), c.byref(weights), capacity) == 0
    try:
        before = perf_counter_ns()
        status = lib.stories_decode_prefill(c.byref(session), history, len(prefix), sampler.logits)
        prefill_ns = perf_counter_ns() - before
        assert status == 0
        state = c.byref(sampler) if sample else None
        before = perf_counter_ns()
        count = lib.stories_generate_profile(
            c.byref(session), history, len(prefix), LIMIT, 2, window, state, c.byref(profile)
        )
        generation_ns = perf_counter_ns() - before
        assert 0 <= count <= min(LIMIT, capacity - len(prefix) + 1)
        assert profile.accepted <= profile.proposed and profile.fallbacks <= profile.rounds
        assert profile.peak <= (8 if window == WINDOW_AUTO else window)
        tokens = tuple(history[len(prefix):len(prefix) + count])
        metrics = (prefill_ns, generation_ns, *(getattr(profile, key) for key, _ in profile._fields_))
        return tokens, metrics
    finally:
        assert lib.stories_decode_destroy(c.byref(session)) == 0


def run(args, lib, model):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow((
        "repetition", "workload", "mode", "window", "seed", "prefix_tokens", "output_tokens",
        "prefill_ns", "generation_ns", *(key for key, _ in GenerationStats._fields_),
    ))
    order = Random(20261212)
    for name, prompt in CASES:
        result = subprocess.check_output([args.build / "ramvex", "tokenize", args.gguf, prompt])
        prefix = [1, *map(int, result.split())]
        for sample in (False, True):
            baseline, _ = measure(lib, model, prefix, 0, sample)
            reference = {}
            for repetition in range(1 - WARMUP, args.repetitions + 1):
                windows = list(WINDOWS)
                order.shuffle(windows)
                for window in windows:
                    tokens, metrics = measure(lib, model, prefix, window, sample)
                    if sample:
                        assert reference.setdefault(window, tokens) == tokens
                    else:
                        assert tokens == baseline
                    if repetition > 0:
                        writer.writerow((
                            repetition, name, "sample" if sample else "greedy",
                            "auto" if window == WINDOW_AUTO else window, SEED if sample else "",
                            len(prefix), len(tokens), *metrics,
                        ))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--repetitions", type=int, default=20)
    args = parser.parse_args()
    if args.repetitions < 10:
        parser.error("use pelo menos 10 repetições")

    with runtime_library(args.build) as lib, args.gguf.open("rb") as gguf:
        model = Model()
        assert lib.stories_model_map_fd(c.byref(model), gguf.fileno()) == 0
        try:
            run(args, lib, model)
        finally:
            assert lib.stories_model_unmap(c.byref(model)) == 0


if __name__ == "__main__":
    main()

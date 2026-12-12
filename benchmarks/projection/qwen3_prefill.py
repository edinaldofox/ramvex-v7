#!/usr/bin/env python3
"""Mede abertura, prefill e tempo de parede até o primeiro ID do Qwen3."""

import argparse
import csv
import os
from pathlib import Path
import subprocess
import sys
from time import perf_counter_ns


PROMPT = (5, 7, 11, 13, 17)
PHASES = ("map_ns", "setup_ns", "prefill_ns")
WARMUP = 4
VULKAN_ONLY_NOTICE = "Qwen3: prefill e decode calculados integralmente via Vulkan."


def measure(command, backend):
    start = perf_counter_ns()
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
        first = process.stdout.readline()
        first_ns = perf_counter_ns() - start
        rest, diagnostic = process.communicate()
    assert process.returncode == 0 and first.strip().isdigit() and not rest, (first, rest, diagnostic)
    return int(first), first_ns, parse_timings(diagnostic, backend)


def parse_timings(diagnostic, backend):
    labels = tuple(f"Qwen3 {phase}=" for phase in PHASES)
    lines, notices = [], []
    for line in diagnostic.decode().splitlines():
        (lines if line.startswith(labels) else notices).append(line)
    if backend == "vulkan-only":
        assert notices == [VULKAN_ONLY_NOTICE], diagnostic
    elif backend == "vulkan":
        assert "Qwen3: logits calculados via Vulkan." in notices, diagnostic
        assert all("calculad" in notice and "Vulkan" in notice for notice in notices), diagnostic
    else:
        assert not notices, diagnostic
    assert len(lines) == len(PHASES), diagnostic
    timings = {}
    for key, line in zip(PHASES, lines):
        label, value = line.split("=", 1)
        assert label == "Qwen3 " + key and int(value) > 0, line
        timings[key] = int(value)
    return timings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--cli", default="build/ramvex")
    parser.add_argument("--cpu", type=int, help="fixa o processo e o runtime em uma CPU lógica")
    parser.add_argument("--backend", choices=("avx2", "cpu", "vulkan"), default="avx2")
    parser.add_argument("--gpu-index", type=int, default=0, help="índice para o modo Vulkan")
    parser.add_argument("--prefix-lengths", type=int, nargs="+", default=(1, 5, 12, 20))
    parser.add_argument("--repetitions", type=int, default=30)
    args = parser.parse_args()
    if args.repetitions < 10 or min(args.prefix_lengths) < 1:
        parser.error("use pelo menos 10 repetições e prefixos positivos")
    if args.cpu is not None:
        os.sched_setaffinity(0, {args.cpu})

    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("sample", "backend", "prefill", "prefix_tokens", *PHASES, "first_token_ns", "first_id"))
    for count in args.prefix_lengths:
        prompt = (PROMPT * ((count + len(PROMPT) - 1) // len(PROMPT)))[:count]
        command = [args.cli, "qwen3-generate", str(args.gguf), "1", *map(str, prompt),
                   "--backend", args.backend, "--timings"]
        if args.backend == "vulkan":
            command.extend(("--gpu-index", str(args.gpu_index)))
        modes = ["serial", "batch"]
        expected = None
        for sample in range(1 - WARMUP, args.repetitions + 1):
            for mode in modes:
                token, first_ns, timings = measure([*command, "--prefill", mode], args.backend)
                if expected is None:
                    expected = token
                assert token == expected, (mode, count, token, expected)
                if sample > 0:
                    writer.writerow((sample, args.backend, mode, count, *(timings[key] for key in PHASES),
                                     first_ns, token))
            modes.reverse()


if __name__ == "__main__":
    main()

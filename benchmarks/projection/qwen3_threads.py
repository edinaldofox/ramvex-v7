#!/usr/bin/env python3
"""Mede prefill e decode do Qwen3 com 1, 2, 4 e 6 threads de CPU."""

import argparse
import csv
from hashlib import sha256
import os
from pathlib import Path
from random import Random
import subprocess
import sys
from time import perf_counter_ns

from qwen3_prefill import PHASES, PROMPT, WARMUP, parse_timings


def measure(command, backend, count):
    assert count >= 2
    start = perf_counter_ns()
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
        first = process.stdout.readline()
        first_at = perf_counter_ns()
        lines = [first, process.stdout.readline()]
        second_at = perf_counter_ns()
        lines.extend(process.stdout.readline() for _ in range(count - 2))
        last_at = perf_counter_ns()
        rest, diagnostic = process.communicate()
    assert process.returncode == 0 and not rest and all(line.strip().isdigit() for line in lines), (
        lines, rest, diagnostic)
    return b"".join(lines), first_at - start, second_at - first_at, last_at - first_at, parse_timings(diagnostic, backend)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--cli", default="build/ramvex")
    parser.add_argument("--backend", choices=("avx2", "cpu"), default="avx2")
    parser.add_argument("--threads", type=int, nargs="+", default=(1, 2, 4, 6))
    parser.add_argument("--cpus", type=int, nargs="+", required=True, help="CPUs lógicas na ordem de uso")
    parser.add_argument("--tokens", type=int, default=12)
    parser.add_argument("--repetitions", type=int, default=30)
    args = parser.parse_args()
    if args.repetitions < 10 or args.tokens < 2:
        parser.error("use pelo menos 10 repetições e 2 IDs de saída")
    if not 1 <= min(args.threads) <= max(args.threads) <= len(args.cpus):
        parser.error("forneça pelo menos uma CPU distinta por thread em cada configuração")
    if len(set(args.cpus)) != len(args.cpus) or not set(args.cpus) <= os.sched_getaffinity(0):
        parser.error("as CPUs precisam ser distintas e permitidas pela afinidade atual")

    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("sample", "backend", "threads", "affinity", "prefix_tokens", "output_tokens",
                     *PHASES, "first_token_ns", "decode_ns", "output_sha256"))
    rng = Random(37)
    command = [args.cli, "qwen3-generate", str(args.gguf), str(args.tokens), *map(str, PROMPT),
               "--backend", args.backend, "--prefill", "batch", "--timings", "--threads"]
    reference = None
    for sample in range(1 - WARMUP, args.repetitions + 1):
        modes = list(args.threads)
        rng.shuffle(modes)
        for threads in modes:
            cpus = args.cpus[:threads]
            os.sched_setaffinity(0, cpus)
            output, first_ns, _, decode_ns, timings = measure([*command, str(threads)], args.backend, args.tokens)
            if reference is None:
                reference = output
            assert output == reference, (threads, output, reference)
            if sample > 0:
                writer.writerow((sample, args.backend, threads, ":".join(map(str, cpus)), len(PROMPT), args.tokens,
                                 *(timings[key] for key in PHASES), first_ns, decode_ns, sha256(output).hexdigest()))


if __name__ == "__main__":
    main()

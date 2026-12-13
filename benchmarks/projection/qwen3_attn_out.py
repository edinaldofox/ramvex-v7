#!/usr/bin/env python3
"""Compara duas versões Vulkan do Qwen3 e mede um controle em CPU."""

import argparse
import csv
from hashlib import sha256
from pathlib import Path
from random import Random
import subprocess
import sys

from qwen3_prefill import PHASES, PROMPT, VULKAN_ONLY_NOTICE, WARMUP
from qwen3_threads import measure


ATTN_NOTICE = "attn_output da última camada calculado via Vulkan.".encode()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gguf", type=Path)
    parser.add_argument("--baseline", required=True)
    parser.add_argument("--candidate", required=True)
    vulkan_modes = ("vulkan", "vulkan-decode", "vulkan-only")
    parser.add_argument("--baseline-backend", choices=vulkan_modes, default="vulkan")
    parser.add_argument("--candidate-backend", choices=vulkan_modes, default="vulkan")
    parser.add_argument("--baseline-local-weights", action="store_true",
                        help="mede a referência com pesos em memória local do dispositivo")
    parser.add_argument("--candidate-local-weights", action="store_true",
                        help="mede o candidato com pesos em memória local do dispositivo")
    parser.add_argument("--include-baseline-auto", action="store_true",
                        help="mede o modo automático do binário de referência")
    parser.add_argument("--include-baseline-avx2", action="store_true",
                        help="mede o modo AVX2 do binário de referência")
    parser.add_argument("--gpu-index", default="0")
    parser.add_argument("--prefix-length", type=int, default=len(PROMPT))
    parser.add_argument("--repetitions", type=int, default=20)
    args = parser.parse_args()
    if args.repetitions < 10 or args.prefix_length < 1:
        parser.error("use pelo menos 10 repetições e um prefixo positivo")
    if args.baseline_local_weights and args.baseline_backend != "vulkan-only":
        parser.error("--baseline-local-weights exige --baseline-backend vulkan-only")
    if args.candidate_local_weights and args.candidate_backend != "vulkan-only":
        parser.error("--candidate-local-weights exige --candidate-backend vulkan-only")

    count = 12
    prompt = (PROMPT * ((args.prefix_length + len(PROMPT) - 1) // len(PROMPT)))[:args.prefix_length]
    common = ["qwen3-generate", str(args.gguf), str(count), *map(str, prompt), "--timings", "--backend"]
    index = ["--gpu-index", args.gpu_index]
    baseline_placement = ["--weights-device-local"] if args.baseline_local_weights else []
    candidate_placement = ["--weights-device-local"] if args.candidate_local_weights else []
    commands = {
        "baseline": ([args.baseline, *common, args.baseline_backend, *index, *baseline_placement],
                     "vulkan-only" if args.baseline_backend == "vulkan-only" else "vulkan"),
        "candidate": ([args.candidate, *common, args.candidate_backend, *index, *candidate_placement],
                      "vulkan-only" if args.candidate_backend == "vulkan-only" else "vulkan"),
        "avx2": ([args.candidate, *common, "avx2"], "avx2"),
    }
    if args.include_baseline_auto:
        commands["baseline_auto"] = ([args.baseline, *common, "auto", *index], "vulkan")
    if args.include_baseline_avx2:
        commands["baseline_avx2"] = ([args.baseline, *common, "avx2"], "avx2")
    control = subprocess.run(commands["candidate"][0], capture_output=True, check=True, timeout=20)
    expected_notice = VULKAN_ONLY_NOTICE.encode() if args.candidate_backend == "vulkan-only" else ATTN_NOTICE
    assert expected_notice in control.stderr, control.stderr
    reference = control.stdout
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("sample", "mode", *PHASES, "first_token_ns", "second_token_gap_ns", "decode_ns", "output_sha256"))
    rng = Random(40)
    for sample in range(1 - WARMUP, args.repetitions + 1):
        modes = list(commands)
        rng.shuffle(modes)
        for mode in modes:
            command, backend = commands[mode]
            output, first_ns, second_gap_ns, decode_ns, times = measure(command, backend, count)
            assert output == reference, (mode, output, reference)
            if sample > 0:
                writer.writerow((sample, mode, *(times[phase] for phase in PHASES), first_ns, second_gap_ns, decode_ns,
                                 sha256(output).hexdigest()))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Compara projeções Q4_K, Q6_K e BF16 em CPU escalar e AVX2."""

import argparse
import csv
import ctypes as c
import errno
import hashlib
import math
import os
from pathlib import Path
from random import Random
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import perf_counter_ns


BLOCK_ELEMENTS = 256
FORMATS = {"Q4_K": (12, 144, (0, 2)), "Q6_K": (14, 210, (208,))}
BF16 = 30
BF16_FINITE_HIGH_BYTES = bytes((value & 0x83) | 0x3c for value in range(256))
WARMUP = 4
SEED = 35
TOLERANCE = 8e-5
SENTINEL = 211.0


class Weight(c.Structure):
    _fields_ = [(name, c.c_uint64) for name in ("data", "pitch", "rows", "cols", "dtype")]


class Projection:
    def __init__(self, name, rows, cols, rng, padding=0, positions=1):
        if name == "BF16":
            dtype, block_bytes, self.scale_offsets = BF16, 2, ()
            blocks = cols
        else:
            dtype, block_bytes, self.scale_offsets = FORMATS[name]
            blocks = cols // BLOCK_ELEMENTS
        pitch = block_bytes * blocks + padding
        self.payload = bytearray(rng.randbytes(1 + rows * pitch))
        for row in range(rows):
            if name == "BF16":
                start = 2 + row * pitch
                end = start + 2 * cols
                self.payload[start:end:2] = self.payload[start:end:2].translate(BF16_FINITE_HIGH_BYTES)
                continue
            for block in range(blocks):
                base = 1 + row * pitch + block * block_bytes
                for offset in self.scale_offsets:
                    scale = rng.uniform(-1, 1) * (2**-12 if name == "Q4_K" else 2**-15)
                    struct.pack_into("<e", self.payload, base + offset, scale)
        self.buffer = (c.c_char * len(self.payload)).from_buffer(self.payload)
        self.weight = Weight(c.addressof(self.buffer) + 1, pitch, rows, cols, dtype)
        num_inputs = positions * cols + 1
        self.inputs = (c.c_float * num_inputs)(*(rng.uniform(-2, 2) for _ in range(num_inputs)))
        self.scratch = (c.c_float * cols)()
        self.reference = (c.c_float * (positions * rows))()
        self.measured = (c.c_float * (positions * rows))()

    def project(self, kernel, output):
        # A referência escalar usa a linha fornecida. Os caminhos AVX2 usam os pesos diretamente.
        start = perf_counter_ns()
        status = kernel(None, output, c.byref(self.weight), c.byref(self.inputs, 4), self.scratch)
        return status, perf_counter_ns() - start

    def checksum(self):
        digest = hashlib.sha256(self.payload[1:])
        digest.update(bytes(self.inputs)[4:])
        return digest.hexdigest()


def check_edges(scalar, avx2):
    for name in FORMATS:
        test = Projection(name, 2, BLOCK_ELEMENTS, Random(SEED), padding=3)
        for row, first in enumerate((0x8001, 0x0002)):
            for i, offset in enumerate(test.scale_offsets):
                struct.pack_into("<H", test.payload, 1 + row * test.weight.pitch + offset,
                                 first if i == 0 else 0x03ff)
        test.inputs[1:] = [1.0] * test.weight.cols
        assert test.project(scalar, test.reference)[0] == 0
        test.scratch[:] = [SENTINEL] * test.weight.cols
        assert test.project(avx2, test.measured)[0] == 0
        assert test.reference[:] == test.measured[:], (name, test.reference[:], test.measured[:])
        assert all(value == SENTINEL for value in test.scratch)

        # Cada escala não finita na segunda linha deve retornar ERANGE.
        for offset in test.scale_offsets:
            location = 1 + test.weight.pitch + offset
            for bits in (0x7c00, 0x7e00):
                struct.pack_into("<H", test.payload, location, bits)
                test.reference[1] = test.measured[1] = SENTINEL
                assert test.project(scalar, test.reference)[0] == -errno.ERANGE
                assert test.project(avx2, test.measured)[0] == -errno.ERANGE
                assert test.reference[:] == test.measured[:] and test.measured[1] == SENTINEL
            struct.pack_into("<H", test.payload, location, 0x03ff)

        # Uma ativação fora do limite deve reproduzir a ordem escalar.
        for value, expected in ((2**25, 0), (math.inf, -errno.ERANGE), (math.nan, -errno.ERANGE)):
            test.inputs[1] = value
            test.reference[:] = test.measured[:] = [SENTINEL] * test.weight.rows
            test.scratch[:] = [SENTINEL] * test.weight.cols
            assert test.project(scalar, test.reference)[0] == expected
            assert test.project(avx2, test.measured)[0] == expected
            assert test.reference[:] == test.measured[:] and test.scratch[0] != SENTINEL

        for offset in test.scale_offsets:
            struct.pack_into("<H", test.payload, 1 + offset, 0x7bff)
        test.inputs[1:] = [3e38] * test.weight.cols
        assert test.project(scalar, test.reference)[0] == -errno.ERANGE
        assert test.project(avx2, test.measured)[0] == -errno.ERANGE
    print("Q4_K e Q6_K: passo com padding, desalinhamento, subnormais, NaN, Inf e overflow conferidos.",
          file=sys.stderr)


def check_pair(scalar_avx2, pair_scalar, pair_avx2):
    for name in FORMATS:
        test = Projection(name, 3, 2 * BLOCK_ELEMENTS, Random(SEED), padding=3)
        cols, rows = test.weight.cols, test.weight.rows
        inputs = (c.c_float * (2 * cols))(*test.inputs[1:], *reversed(test.inputs[1:]))
        output = (c.c_float * (2 * rows))()
        weight = c.byref(test.weight)
        for index in range(2):
            assert scalar_avx2(None, c.byref(output, index * rows * 4), weight,
                               c.byref(inputs, index * cols * 4), test.scratch) == 0
        expected = output[:]
        test.scratch[:] = [SENTINEL] * cols
        assert pair_avx2(None, output, weight, inputs, test.scratch) == 0
        assert output[:] == expected and all(value == SENTINEL for value in test.scratch), name

        # A segunda entrada também participa da verificação de faixa.
        inputs[cols] = 2**25
        assert pair_scalar(None, output, weight, inputs, test.scratch) == 0
        expected = output[:]
        test.scratch[:] = [SENTINEL] * cols
        assert pair_avx2(None, output, weight, inputs, test.scratch) == 0
        assert output[:] == expected and test.scratch[0] != SENTINEL, name
        inputs[cols] = math.nan
        assert pair_avx2(None, output, weight, inputs, test.scratch) == -errno.ERANGE


def benchmark(scalar, avx2, repetitions):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("format", "rows", "cols", "sample", "backend", "duration_ns", "max_abs_error", "sha256"))
    rng = Random(SEED)
    for name in FORMATS:
        for rows, cols in ((3072, 1024), (1024, 3072)):
            test = Projection(name, rows, cols, rng)
            checksum = test.checksum()
            assert test.project(scalar, test.reference)[0] == 0
            modes = [("escalar", scalar), ("avx2", avx2)]
            for sample in range(1 - WARMUP, repetitions + 1):
                for mode, kernel in modes:
                    status, duration = test.project(kernel, test.measured)
                    assert status == 0, (name, rows, cols, mode, status)
                    error = 0.0
                    for actual, expected in zip(test.measured, test.reference):
                        assert math.isclose(actual, expected, rel_tol=TOLERANCE, abs_tol=TOLERANCE), (
                            name, rows, cols, actual, expected)
                        error = max(error, abs(actual - expected))
                    if sample > 0:
                        writer.writerow((name, rows, cols, sample, mode, duration, f"{error:.9g}", checksum))
                modes.reverse()


def check_bf16(kernels):
    def check(case, scalar, avx2, status=0, valid_rows=None):
        case.reference[:] = case.measured[:] = [SENTINEL] * len(case.reference)
        assert case.project(scalar, case.reference)[0] == status
        case.scratch[:] = [SENTINEL] * case.weight.cols
        assert case.project(avx2, case.measured)[0] == status
        assert bytes(case.reference) == bytes(case.measured)
        assert all(value == SENTINEL for value in case.scratch)
        if valid_rows is not None:
            for base in range(0, len(case.measured), case.weight.rows):
                assert all(value == SENTINEL for value in case.measured[base + valid_rows:base + case.weight.rows])

    for positions, scalar, avx2 in kernels:
        for rows, cols in ((1, 1), (8, 3), (8, 4), (9, 7), (13, 9), (17, 17)):
            case = Projection("BF16", rows, cols, Random(SEED), padding=3, positions=positions)
            check(case, scalar, avx2)

        case = Projection("BF16", 17, 7, Random(SEED), padding=3, positions=positions)
        for row, col, bits in ((0, 0, 0x7fc0), (3, 6, 0xff80), (11, 3, 0xffc0), (16, 6, 0x7f80)):
            offset = 1 + row * case.weight.pitch + 2 * col
            original = struct.unpack_from("<H", case.payload, offset)[0]
            struct.pack_into("<H", case.payload, offset, bits)
            check(case, scalar, avx2, -errno.ERANGE, row)
            struct.pack_into("<H", case.payload, offset, original)

        # O produto com o menor subnormal BF16 vira um FP32 normal.
        for row in range(case.weight.rows):
            struct.pack_into("<7H", case.payload, 1 + row * case.weight.pitch, 1, 0x8001, 0, 0, 0, 0, 0)
        for pos in range(positions):
            start = 1 + pos * case.weight.cols
            case.inputs[start:start + 7] = [2**126, 2**125, 0, 0, 0, 0, 0]
        check(case, scalar, avx2)
        assert case.measured[0] == 2**-8

        # A última ativação (do segundo vetor, no par) causa estouro na linha 3.
        struct.pack_into("<H", case.payload, 1 + 3 * case.weight.pitch + 12, 0x7f7f)
        case.inputs[-1] = 2.0
        check(case, scalar, avx2, -errno.ERANGE, 3)
        case.inputs[-1] = math.inf
        check(case, scalar, avx2, -errno.ERANGE, 0)
        # Produtos finitos podem estourar na soma antes de um cancelamento.
        case.inputs[1:] = [0.0] * (positions * case.weight.cols)
        start = 1 + (positions - 1) * case.weight.cols
        case.inputs[start:start + 3] = [1.0, 1.0, 1.0]
        struct.pack_into("<3H", case.payload, 1 + 5 * case.weight.pitch, 0x7f7f, 0x7f7f, 0xff7f)
        check(case, scalar, avx2, -errno.ERANGE, 5)
    print("BF16: resultados bit a bit, caudas, precisão subnormal, NaN, Inf e publicação parcial conferidos.",
          file=sys.stderr)


def benchmark_bf16(kernels, repetitions):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(("format", "rows", "cols", "positions", "sample", "backend", "duration_ns", "sha256"))
    rng = Random(SEED)
    for positions, scalar, avx2 in kernels:
        for rows, cols in ((3072, 1024), (1024, 3072)):
            case = Projection("BF16", rows, cols, rng, positions=positions)
            checksum = case.checksum()
            assert case.project(scalar, case.reference)[0] == 0
            expected = bytes(case.reference)
            modes = [("escalar", scalar), ("avx2", avx2)]
            for sample in range(1 - WARMUP, repetitions + 1):
                for mode, kernel in modes:
                    status, duration = case.project(kernel, case.measured)
                    assert status == 0 and bytes(case.measured) == expected, (rows, cols, positions, mode)
                    if sample > 0:
                        writer.writerow(("BF16", rows, cols, positions, sample, mode, duration, checksum))
                modes.reverse()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, default=Path("build"))
    parser.add_argument("--repetitions", type=int, default=20)
    parser.add_argument("--cpu", type=int, help="fixa o processo em uma CPU lógica")
    parser.add_argument("--check-only", action="store_true", help="executa somente os casos de borda")
    parser.add_argument("--bf16", action="store_true", help="mede BF16 com uma ou duas posições")
    args = parser.parse_args()
    if not args.check_only and args.repetitions < 10:
        parser.error("use pelo menos 10 repetições")
    if args.cpu is not None:
        os.sched_setaffinity(0, {args.cpu})
    with TemporaryDirectory(prefix="ramvex-matvec-k-") as directory:
        path = Path(directory) / "matvec_k.so"
        objects = ("gguf_weights", "matvec_k_avx2", "matvec_f32", "matvec_f32_avx2", "cpu_features", "arena")
        subprocess.run([os.environ.get("LD", "ld"), "-shared", "-Bsymbolic", "-z", "noexecstack", "-o", path,
                        *(args.build / (name + ".o") for name in objects)], check=True)
        lib = c.CDLL(path)
        lib.cpu_detect_features.argtypes = ()
        lib.cpu_detect_features.restype = c.c_uint64
        if lib.cpu_detect_features() & 3 != 3:
            message = "AVX2 indisponível para o processo."
            if args.check_only:
                print(message, file=sys.stderr)
                return
            sys.exit(message)
        scalar, avx2 = lib.gguf_weight_matvec_f32, lib.gguf_weight_matvec_f32_avx2
        pair_avx2 = getattr(lib, "gguf_weight_matvec_pair_f32_avx2", None)
        if args.bf16 and pair_avx2 is None:
            sys.exit("O benchmark BF16 requer um build com projeção AVX2 em pares.")
        kernels = [scalar, avx2]
        if pair_avx2 is not None:
            kernels.extend((lib.gguf_weight_matvec_pair_f32, pair_avx2))
        for kernel in kernels:
            kernel.argtypes = (c.c_void_p, c.c_void_p, c.POINTER(Weight), c.c_void_p, c.c_void_p)
            kernel.restype = c.c_long
        if not args.bf16:
            check_edges(scalar, avx2)
        if pair_avx2 is not None:
            if not args.bf16:
                check_pair(avx2, lib.gguf_weight_matvec_pair_f32, pair_avx2)
            bf16_kernels = ((1, scalar, avx2), (2, lib.gguf_weight_matvec_pair_f32, pair_avx2))
            check_bf16(bf16_kernels)
        if not args.check_only:
            if args.bf16:
                benchmark_bf16(bf16_kernels, args.repetitions)
            else:
                benchmark(scalar, avx2, args.repetitions)


if __name__ == "__main__":
    main()

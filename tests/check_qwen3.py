#!/usr/bin/env python3
"""Gera GGUFs pequenos e compara o runtime com uma referência escalar externa."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
import json
import math
import os
from pathlib import Path
import random
import struct
import subprocess
import tempfile
from types import SimpleNamespace

F32, F16, Q4_0, Q8_0, Q4_K, Q5_K, Q6_K, BF16 = (0, 1, 2, 8, 12, 13, 14, 30)
PREFIX = (5, 7, 11, 13, 17)
EPSILON = 1e-6
THETA = 1000000.0
AVX2_FALLBACK = "Qwen3: AVX2 indisponível. Projeções na CPU escalar.\n".encode()


def pack(fmt, *values):
    return struct.pack("<" + fmt, *values)


def string(value):
    return pack("Q", len(value)) + value.encode("ascii")


def run(binary, *args):
    return subprocess.run([binary, *map(str, args)], capture_output=True, check=True).stdout


def encode_row(rng, cols, dtype, norm):
    if dtype in (F32, F16, BF16):
        values = [rng.uniform(0.7, 1.3) if norm else rng.uniform(-0.18, 0.18) for _ in range(cols)]
        if dtype == BF16:
            bits = [struct.unpack("<I", pack("f", value))[0] & 0xffff0000 for value in values]
            encoded = pack(f"{cols}H", *(value >> 16 for value in bits))
            return encoded, struct.unpack(f"<{cols}f", pack(f"{cols}I", *bits))
        fmt = f"{cols}{'f' if dtype == F32 else 'e'}"
        if dtype == F16:
            values[0] = 2**-20
        data = pack(fmt, *values)
        return data, struct.unpack("<" + fmt, data)

    encoded, decoded = bytearray(), []
    block_width = 32 if dtype in (Q4_0, Q8_0) else 256
    assert cols % block_width == 0
    for _ in range(cols // block_width):
        if dtype == Q4_0:
            scale = -1 / 64
            quants = [rng.randrange(16) for _ in range(32)]
            encoded.extend(pack("e", scale))
            encoded.extend(low | (high << 4) for low, high in zip(quants[:16], quants[16:]))
            decoded.extend(scale * (q - 8) for q in quants)
        elif dtype == Q8_0:
            scale = 1 / 512
            quants = [rng.randrange(-80, 81) for _ in range(32)]
            encoded.extend(pack("e32b", scale, *quants))
            decoded.extend(scale * q for q in quants)
        elif dtype in (Q4_K, Q5_K):
            d, dmin = 1 / 4096, 1 / 2048
            scales = [rng.randrange(8, 39) for _ in range(8)]
            mins = [rng.randrange(4, 35) for _ in range(8)]
            quants = [rng.randrange(32 if dtype == Q5_K else 16) for _ in range(256)]
            little = [(scales[i] & 63) | ((scales[i + 4] >> 4) << 6) for i in range(4)]
            little += [(mins[i] & 63) | ((mins[i + 4] >> 4) << 6) for i in range(4)]
            little += [(scales[i] & 15) | ((mins[i] & 15) << 4) for i in range(4, 8)]
            encoded.extend(pack("ee", d, dmin))
            encoded.extend(little)
            if dtype == Q5_K:
                encoded.extend(sum((quants[g*32 + lane] >> 4) << g for g in range(8))
                               for lane in range(32))
            for i in range(0, 256, 64):
                encoded.extend((low & 15) | ((high & 15) << 4)
                               for low, high in zip(quants[i:i+32], quants[i+32:i+64]))
            decoded.extend(d * scales[i//32] * q - dmin * mins[i//32] for i, q in enumerate(quants))
        elif dtype == Q6_K:
            d = 1 / 2048
            quants = [rng.randrange(64) for _ in range(256)]
            scales = [rng.randrange(-11, 12) for _ in range(16)]
            for i in (0, 128):
                encoded.extend((low & 15) | ((high & 15) << 4)
                               for low, high in zip(quants[i:i+64], quants[i+64:i+128]))
            for i in (0, 128):
                for lane in range(32):
                    encoded.append(sum((quants[i + 32*g + lane] >> 4) << (2*g) for g in range(4)))
            encoded.extend(pack("16be", *scales, d))
            decoded.extend(d * scales[i//16] * (q - 32) for i, q in enumerate(quants))
        else:
            raise ValueError(dtype)
    return encoded, decoded


class Fixture:
    def __init__(self, path, mixed, output_dtype=None, *, width=None, hidden=None, tied=False, vocab=21,
                 depth=2, context=20, heads=4, kv_heads=2, head_dim=None,
                 last_ffn_dtypes=None, last_attn_out_dtype=None):
        self.path = path
        self.width, self.head_dim, self.hidden = (256, 128, 256) if mixed else (12, 8, 128)
        if width is not None:
            self.width = width
        if hidden is not None:
            self.hidden = hidden
        if head_dim is not None:
            self.head_dim = head_dim
        self.heads, self.kv_heads, self.depth, self.context, self.vocab = (heads, kv_heads, depth, context, vocab)
        self.epsilon, self.theta = struct.unpack("<ff", pack("ff", EPSILON, THETA))
        self.rng = random.Random(983 + mixed)
        self.weights, self.offsets = {}, {}
        self.offset_entries = {}
        data = bytearray()
        table = bytearray()
        self.data = data

        def tensor(name, cols, rows, dtype=F32):
            dims = (cols,) if rows == 0 else (cols, rows)
            data.extend(bytes((-len(data)) % 32))
            self.offsets[name] = len(data)
            table.extend(string(name) + pack("I", len(dims)) + pack(f"{len(dims)}Q", *dims))
            table.extend(pack("I", dtype))
            self.offset_entries[name] = len(table)
            table.extend(pack("Q", len(data)))
            decoded = []
            for _ in range(rows or 1):
                payload, values = encode_row(self.rng, cols, dtype, rows == 0)
                data.extend(payload)
                decoded.append(values)
            self.weights[name] = decoded if rows else decoded[0]

        tensor("output_norm.weight", self.width, 0)
        tensor("token_embd.weight", self.width, self.vocab, Q4_K if mixed else F32)
        if (mixed or output_dtype is not None) and not tied:
            tensor("output.weight", self.width, self.vocab, Q6_K if output_dtype is None else output_dtype)
        mode = (Q8_0, Q6_K, Q4_0, F16, Q4_K, BF16, Q5_K) if mixed else (F32,) * 7
        for layer in range(self.depth):
            prefix = f"blk.{layer}."
            layer_mode = mode
            if layer + 1 == self.depth:
                if last_ffn_dtypes is not None:
                    layer_mode = (*layer_mode[:-3], *last_ffn_dtypes)
                if last_attn_out_dtype is not None:
                    layer_mode = (*layer_mode[:3], last_attn_out_dtype, *layer_mode[4:])
            q_width = self.heads * self.head_dim
            kv_width = self.kv_heads * self.head_dim
            for name, width in (
                ("attn_norm", self.width), ("attn_q_norm", self.head_dim),
                ("attn_k_norm", self.head_dim), ("ffn_norm", self.width),
            ):
                tensor(prefix + name + ".weight", width, 0)
            for (name, cols, rows), dtype in zip((
                ("attn_q", self.width, q_width), ("attn_k", self.width, kv_width),
                ("attn_v", self.width, kv_width), ("attn_output", q_width, self.width),
                ("ffn_gate", self.width, self.hidden), ("ffn_up", self.width, self.hidden),
                ("ffn_down", self.hidden, self.width),
            ), layer_mode):
                tensor(prefix + name + ".weight", cols, rows, dtype)

        metadata = {
            "general.architecture": (8, string("qwen3")),
            "qwen3.embedding_length": (4, pack("I", self.width)),
            "qwen3.feed_forward_length": (4, pack("I", self.hidden)),
            "qwen3.block_count": (4, pack("I", self.depth)),
            "qwen3.context_length": (4, pack("I", self.context)),
            "qwen3.attention.head_count": (4, pack("I", self.heads)),
            "qwen3.attention.head_count_kv": (4, pack("I", self.kv_heads)),
            "qwen3.attention.key_length": (4, pack("I", self.head_dim)),
            "qwen3.attention.value_length": (4, pack("I", self.head_dim)),
            "qwen3.rope.freq_base": (6, pack("f", THETA)),
            "qwen3.attention.layer_norm_rms_epsilon": (6, pack("f", EPSILON)),
        }
        if not mixed:
            metadata["qwen3.rope.dimension_count"] = (4, pack("I", self.head_dim))
        header = b"GGUF" + pack("IQQ", 3, len(self.weights), len(metadata))
        header += b"".join(string(key) + pack("I", dtype) + val for key, (dtype, val) in metadata.items())
        self.info_offset = len(header)
        header += table
        self.header = header + bytes(-len(header) % 32)
        path.write_bytes(self.header + data)

    def write_sparse(self, path):
        split = self.offsets["blk.1.attn_norm.weight"]
        gap = 1 << 32
        header = bytearray(self.header)
        for name, position in self.offset_entries.items():
            offset = self.offsets[name]
            if offset >= split:
                struct.pack_into("<Q", header, self.info_offset + position, offset + gap)
        with path.open("wb") as stream:
            stream.write(header)
            stream.write(self.data[:split])
            stream.seek(gap, os.SEEK_CUR)
            stream.write(self.data[split:])


def dot(a, b):
    return math.fsum(x * y for x, y in zip(a, b))


def norm(a, weights, epsilon):
    rms = math.sqrt(dot(a, a) / len(a) + epsilon)
    return [x * w / rms for x, w in zip(a, weights)]


def project(matrix, vector):
    return [dot(row, vector) for row in matrix]


def heads(vector, head_dim):
    return [vector[i:i+head_dim] for i in range(0, len(vector), head_dim)]


def rotated(head, scales, position, model):
    x = norm(head, scales, model.epsilon)
    half = len(x) // 2
    for i in range(half):
        angle = position * model.theta ** (-i / half)
        c, s = math.cos(angle), math.sin(angle)
        left, right = x[i], x[i + half]
        x[i], x[i + half] = left*c - right*s, left*s + right*c
    return x


def attention(query, keys, values):
    scores = [dot(query, key) / math.sqrt(len(query)) for key in keys]
    largest = max(scores)
    probs = [math.exp(score - largest) for score in scores]
    total = math.fsum(probs)
    return [dot(probs, column) / total for column in zip(*values)]


class Reference:
    def __init__(self, fixture):
        self.model = fixture
        self.history = [[] for _ in range(fixture.depth)]

    def step(self, token):
        model = self.model
        weight = model.weights
        embedding = weight["token_embd.weight"]
        act = embedding[token]
        for i, history in enumerate(self.history):
            def tensor(name):
                return weight[f"blk.{i}.{name}.weight"]

            x = norm(act, tensor("attn_norm"), model.epsilon)
            queries = [rotated(h, tensor("attn_q_norm"), len(history), model)
                       for h in heads(project(tensor("attn_q"), x), model.head_dim)]
            keys = [rotated(h, tensor("attn_k_norm"), len(history), model)
                    for h in heads(project(tensor("attn_k"), x), model.head_dim)]
            values = heads(project(tensor("attn_v"), x), model.head_dim)
            history.append((keys, values))
            attended = []
            for head, query in enumerate(queries):
                group = head // (model.heads // model.kv_heads)
                attended.extend(attention(query, [k[group] for k, _ in history], [v[group] for _, v in history]))
            act = [a + b for a, b in zip(act, project(tensor("attn_output"), attended))]
            x = norm(act, tensor("ffn_norm"), model.epsilon)
            gate = project(tensor("ffn_gate"), x)
            up = project(tensor("ffn_up"), x)
            fused = [g / (1 + math.exp(-g)) * u for g, u in zip(gate, up)]
            act = [a + b for a, b in zip(act, project(tensor("ffn_down"), fused))]
        return project(weight.get("output.weight", embedding), norm(act, weight["output_norm.weight"], model.epsilon))

    def cache(self):
        return [
            value
            for position in range(len(self.history[0]))
            for kv in (0, 1)
            for layer in self.history
            for head in layer[position][kv]
            for value in head
        ]


def compare(actual, expected, tolerance):
    assert len(actual) == len(expected), (len(actual), len(expected))
    for i, (got, want) in enumerate(zip(actual, expected)):
        assert math.isclose(got, want, rel_tol=tolerance, abs_tol=tolerance), (i, got, want)
    return max(abs(a - b) for a, b in zip(actual, expected))


def reject(binary, args, diagnostic):
    error = subprocess.run([binary, "qwen3-generate", *map(str, args)], capture_output=True)
    assert error.returncode == 1 and not error.stdout and diagnostic in error.stderr, error


def prefill_pair_payload(fixture, serial):
    size = 4 * fixture.vocab
    logits = b"".join(serial[i*size:(i+1)*size] for i in (0, 2, 4))
    return logits + serial[5*size:]


def compare_prefill_pair(fixture, serial, paired):
    assert paired == prefill_pair_payload(fixture, serial), fixture.path


def check_prefill_cli(cli, fixture):
    for count in (1, 2, 5, fixture.context):
        prefix = (PREFIX * ((count + len(PREFIX) - 1) // len(PREFIX)))[:count]
        args = [cli, "qwen3-generate", str(fixture.path), "1", *map(str, prefix)]
        serial = run(cli, *args[1:], "--prefill", "serial")
        result = subprocess.run([*args, "--timings", "--prefill", "batch"], capture_output=True, check=True)
        assert result.stdout == serial and len(serial.split()) == 1, result
        timings = result.stderr.splitlines()
        assert len(timings) == 3, result
        for name, line in zip((b"map_ns", b"setup_ns", b"prefill_ns"), timings):
            key, duration = line.split(b"=")
            assert key == b"Qwen3 " + name and int(duration) > 0, line
    for options in (("--timings", "--timings"), ("--prefill",), ("--prefill", "all"),
                    ("--prefill", "batch", "--prefill", "serial"), ("--threads",),
                    ("--threads", "0"), ("--threads", "65"), ("--threads", "1", "--threads", "2")):
        result = subprocess.run([*args, *options], capture_output=True)
        assert result.returncode == 2 and not result.stdout and b"Uso:" in result.stderr, result


def check_fixture(cli, session, directory, mixed):
    name = "mixed" if mixed else "f32"
    fixture = Fixture(directory / f"{name}.gguf", mixed)
    reference = Reference(fixture)
    logits = [reference.step(t) for t in PREFIX]
    expected = [x for row in logits for x in row] + reference.cache()
    payload = run(session, fixture.path)
    error = compare(struct.unpack(f"<{len(payload)//4}f", payload), expected, 8e-5)
    print(f"{name}: {len(expected)} logits e componentes K/V, erro absoluto máximo {error:.3g}")
    pair = run(session, fixture.path, "pair")
    compare_prefill_pair(fixture, payload, pair)
    print(f"{name}: 63 logits e {len(expected) - 5 * fixture.vocab} componentes K/V idênticos no prefill em pares")
    kv_only = run(session, fixture.path, "kv-only")
    assert kv_only == payload[4 * fixture.vocab * 4:], fixture.path
    print(f"{name}: logits finais e cache K/V idênticos após passos unitário e em par sem logits")

    if mixed:
        for threads in (2, 4, 6):
            assert run(session, fixture.path, "pair", threads) == pair, threads
        generated = max(range(fixture.vocab), key=logits[-1].__getitem__)
        assert run(cli, "qwen3-generate", fixture.path, 1, *PREFIX) == f"{generated}\n".encode()
        bad = directory / "partial-quant-block.gguf"
        original = string("token_embd.weight") + pack("IQ", 2, fixture.width)
        malformed = string("token_embd.weight") + pack("IQ", 2, fixture.width - 1)
        bad.write_bytes(fixture.header.replace(original, malformed) + fixture.data)
        reject(cli, [bad, 1, *PREFIX], b"GGUF")
        return
    check_prefill_cli(cli, fixture)
    # Atinge exatamente o limite e cruza a fronteira de 16 posições.
    count = fixture.context + 1 - len(PREFIX)
    row = logits[-1]
    tokens = []
    for step in range(count):
        tokens.append(max(range(fixture.vocab), key=row.__getitem__))
        if step + 1 < count:
            row = reference.step(tokens[-1])
    def generate(repetitions):
        return run(cli, "qwen3-generate", fixture.path, repetitions, *PREFIX).split()

    with ThreadPoolExecutor(max_workers=2) as workers:
        full, first = workers.map(generate, (count, 1))
    assert full == [str(t).encode() for t in tokens]
    assert first == full[:1]
    reject(cli, [fixture.path, count + 1, *PREFIX], b"contexto")
    reject(cli, [fixture.path, "18446744073709551615", *PREFIX], b"contexto")


def check_avx2(cli, session, directory):
    for label, dtype, width, hidden, ffn_types in (
        ("Q4_K", Q4_K, 256, 256, (Q4_K, Q4_K, Q4_K)),
        ("Q6_K", Q6_K, 768, 512, (Q6_K, Q6_K, Q6_K)),
        ("misto", Q6_K, 512, 256, (Q4_K, Q6_K, Q5_K)),
        ("BF16", BF16, 257, 129, (BF16,) * 3),
    ):
        fixture = Fixture(directory / f"avx2-{label}.gguf", mixed=dtype != BF16,
                          output_dtype=dtype, width=width, hidden=hidden, last_ffn_dtypes=ffn_types,
                          last_attn_out_dtype=BF16 if dtype == BF16 else None)
        payload = run(session, fixture.path)
        vector = subprocess.run([session, str(fixture.path), "avx2"], capture_output=True)
        args = [cli, "qwen3-generate", str(fixture.path), "12", *map(str, PREFIX), "--backend"]
        generated = subprocess.run([*args, "cpu"], capture_output=True, check=True).stdout
        result = subprocess.run([*args, "avx2"], capture_output=True, check=True)
        assert result.stdout == generated and len(generated.split()) == 12, result
        if vector.returncode == 77:
            assert result.stderr == AVX2_FALLBACK, result
            print("AVX2 indisponível: geração escalar conferida")
            return
        vector.check_returncode()
        assert not result.stderr, result
        pair = run(session, fixture.path, "avx2-pair")
        compare_prefill_pair(fixture, vector.stdout, pair)
        if dtype == BF16:
            assert payload == vector.stdout
            assert run(session, fixture.path, "pair") == pair
        for threads in (2, 4, 6):
            assert run(session, fixture.path, "avx2-pair", threads) == pair, (label, threads)
            assert run(session, fixture.path, "avx2", threads) == vector.stdout, (label, threads)
            assert run(cli, *args[1:], "avx2", "--threads", threads) == generated, (label, threads)
        assert run(cli, *args[1:], "avx2", "--prefill", "serial") == generated
        fmt = f"<{len(payload)//4}f"
        scalar, actual = struct.unpack(fmt, payload), struct.unpack(fmt, vector.stdout)
        count = len(PREFIX) * fixture.vocab
        logit_error = compare(actual[:count], scalar[:count], 8e-5)
        cache_error = compare(actual[count:], scalar[count:], 8e-5)
        print(f"AVX2 {label}: {count} logits e {len(actual) - count} componentes K/V, "
              f"erros absolutos máximos {logit_error:.3g} e {cache_error:.3g}, saídas idênticas com 1, 2, 4 e 6 threads")
    with ThreadPoolExecutor(max_workers=2) as workers:
        concurrent = list(workers.map(lambda _: run(cli, *args[1:], "avx2", "--threads", 4), range(2)))
    assert concurrent == [generated, generated]
    invalid = subprocess.run([*args, "avx2", "--gpu-index", "0"], capture_output=True)
    assert invalid.returncode == 2 and not invalid.stdout and b"Uso:" in invalid.stderr, invalid
    reject(cli, [fixture.path, 1, fixture.vocab], b"ID")
    reject(cli, [fixture.path, 1, "-1"], b"ID")

    bad = directory / "bad.gguf"
    bad.write_bytes(fixture.header.replace(b"blk.1.attn_q_norm.weight", b"blk.1.attn_z_norm.weight") + fixture.data)
    reject(cli, [bad, 1, *PREFIX], b"GGUF")
    bad.write_bytes(fixture.header + fixture.data[:-1])
    reject(cli, [bad, 1, *PREFIX], b"GGUF")
    offset = fixture.offsets["output_norm.weight"]
    fixture.data[offset:offset+4] = pack("I", 0x7fc00000)
    bad.write_bytes(fixture.header + fixture.data)
    reject(cli, [bad, 1, *PREFIX], b"CPU")


def load_published(path):
    source = BytesIO(path.read_bytes())

    def read(fmt):
        return struct.unpack("<" + fmt, source.read(struct.calcsize("<" + fmt)))

    def get_string():
        return source.read(read("Q")[0]).decode("utf-8")

    def get_value(dtype):
        if dtype == 8:
            return get_string()
        if dtype == 9:
            element, count = read("IQ")
            return [get_value(element) for _ in range(count)]
        return read(("B", "b", "H", "h", "I", "i", "f", "?", "", "", "Q", "q", "d")[dtype])[0]

    assert source.read(4) == b"GGUF"
    version, tensors, fields = read("IQQ")
    assert version == 3
    metadata = {get_string(): get_value(read("I")[0]) for _ in range(fields)}
    info = []
    for _ in range(tensors):
        name = get_string()
        rank = read("I")[0]
        dims = read(f"{rank}Q")
        dtype, offset = read("IQ")
        info.append((name, dims, dtype, offset))
    alignment = metadata.get("general.alignment", 32)
    base = source.tell() + (-source.tell() % alignment)
    weights = {}
    for name, dims, dtype, offset in info:
        source.seek(base + offset)
        cols = dims[0]
        if len(dims) == 1:
            assert dtype == F32
            weights[name] = read(f"{cols}f")
            continue
        assert dtype == Q4_0 and cols % 32 == 0
        matrix = []
        for _ in range(dims[1]):
            row = []
            for _ in range(cols // 32):
                scale, *quants = read("e16B")
                row.extend(scale * ((q & 15) - 8) for q in quants)
                row.extend(scale * ((q >> 4) - 8) for q in quants)
            matrix.append(row)
        weights[name] = matrix
    return SimpleNamespace(weights=weights, depth=metadata["qwen3.block_count"],
                           heads=metadata["qwen3.attention.head_count"],
                           kv_heads=metadata["qwen3.attention.head_count_kv"],
                           head_dim=metadata["qwen3.attention.key_length"],
                           epsilon=metadata["qwen3.attention.layer_norm_rms_epsilon"],
                           theta=metadata["qwen3.rope.freq_base"])


def check_published(cli, session, model, reference_path):
    ref = json.loads(reference_path.read_text())
    prefix = tuple(ref["prefill_token_ids"])
    tokens = prefix + (ref["decode_token_id"],)
    assert tokens == PREFIX
    n = ref["vocab_size"]
    payload = run(session, model)
    reference = Reference(load_published(model))
    expected_cpu = [x for token in prefix + (ref["decode_token_id"],) for x in reference.step(token)]
    expected_cpu.extend(reference.cache())
    error = compare(struct.unpack(f"<{len(payload)//4}f", payload), expected_cpu, 8e-5)
    print(f"Q4_0 publicado: {len(expected_cpu)} logits e componentes K/V, erro escalar máximo {error:.3g}")
    for offset, label in ((n * (len(prefix) - 1), "prefill_last_logits"), (n * len(prefix), "decode_logits")):
        expected = ref[label]
        actual = struct.unpack_from(f"<{n}f", payload, offset * 4)
        # A referência nativa publicada requantiza as ativações de Q4_0 em Q8_0.
        error = compare(actual, expected, 0.01)
        predicted = max(range(n), key=expected.__getitem__)
        length = offset // n + 1
        assert run(cli, "qwen3-generate", model, 1, *tokens[:length]) == f"{predicted}\n".encode()
        print(f"{label}: {n} logits publicados, erro absoluto máximo {error:.3g}, próximo ID {predicted}")


GPU_NOTICE = "Qwen3: logits calculados via Vulkan.\n".encode()
GPU_GATE_NOTICE, GPU_UP_NOTICE, GPU_DOWN_NOTICE = (
    f"Qwen3: ffn_{name} da última camada calculado via Vulkan.\n".encode() for name in ("gate", "up", "down")
)
ALL_GPU_NOTICES = GPU_NOTICE + GPU_GATE_NOTICE + GPU_UP_NOTICE + GPU_DOWN_NOTICE
GPU_PAIR_NOTICE = "Qwen3: ffn_gate e ffn_up da última camada calculados em um despacho Vulkan.\n".encode()
PAIRED_GPU_NOTICES = GPU_NOTICE + GPU_PAIR_NOTICE + GPU_DOWN_NOTICE
GPU_ATTN_NOTICE = "Qwen3: attn_output da última camada calculado via Vulkan.\n".encode()
CPU_FALLBACK = "Qwen3: projeção na CPU após falha ou indisponibilidade do Vulkan.\n".encode()
GPU_ONLY_NOTICE = "Qwen3: prefill e decode calculados integralmente via Vulkan.\n".encode()


def check_vulkan(cli, session, gpu_cli, gpu_session, *timeouts, device_lost, weight_mocks, upload_timeout, directory):
    def command(binary, args, options=(), env=None, status=0):
        completed = subprocess.run([binary, *map(str, args), *options], capture_output=True, env=env)
        assert completed.returncode == status, (args, options, completed.returncode, completed.stderr)
        return completed.stdout, completed.stderr

    def compare_session(cpu_bytes, gpu_bytes, count):
        logits_cpu = struct.unpack_from(f"<{count}f", cpu_bytes)
        logits_gpu = struct.unpack_from(f"<{count}f", gpu_bytes)
        error = compare(logits_gpu, logits_cpu, 8e-5)
        assert gpu_bytes[count * 4:] == cpu_bytes[count * 4:], "Os pares K/V na mesma CPU divergiram"
        return error

    def compare_split(fixture, library, prefix, test_mode="x"):
        env = dict(os.environ, LD_PRELOAD=library)
        args = ("qwen3-generate", fixture.path, 5, *prefix)
        options = ("--backend", "vulkan-only", "--gpu-index", "0")
        full = command(gpu_session, (fixture.path, test_mode))[0]
        assert command(gpu_session, (fixture.path, test_mode), env=env)[0] == full
        expected = run(cli, *args)
        assert command(gpu_cli, args, options, env=env) == (expected, GPU_ONLY_NOTICE)
        return args

    def compare_tiled(fixture, library, prefix):
        env = dict(os.environ, LD_PRELOAD=library)
        args = ("qwen3-generate", fixture.path, 5, *prefix)
        options = ("--backend", "vulkan-only", "--gpu-index", "0")
        full = command(gpu_session, (fixture.path, "z"))[0]
        tiled = command(gpu_session, (fixture.path, "z"), env=env)[0]
        assert len(tiled) == len(full)
        values = f"<{len(full) // 4}f"
        reference, actual = struct.unpack(values, full), struct.unpack(values, tiled)
        logits = len(prefix) * fixture.vocab
        logit_error = compare(actual[:logits], reference[:logits], 2e-4)
        cache_error = compare(actual[logits:], reference[logits:], 2e-4)
        assert command(gpu_cli, args, options, env=env) == (run(cli, *args), GPU_ONLY_NOTICE)
        print(f"Atenção em blocos {fixture.path.stem}: erros máximos {logit_error:.3g} nos logits "
              f"e {cache_error:.3g} no cache K/V")
        return args

    wide = Fixture(directory / "argmax-wide.gguf", mixed=False, output_dtype=F32, hidden=33, vocab=8193)
    wide_options = ("--backend", "vulkan-only", "--gpu-index", "0")
    wide_args = ("qwen3-generate", wide.path, 1, *PREFIX)
    reference = Reference(wide)
    expected_logits = [reference.step(token) for token in PREFIX]
    gpu_payload = run(gpu_session, wide.path, "x")
    expected_values = [logit for row in expected_logits for logit in row] + reference.cache()
    error = compare(struct.unpack(f"<{len(expected_values)}f", gpu_payload), expected_values, 2e-4)
    assert command(gpu_cli, wide_args, wide_options) == (run(cli, *wide_args), GPU_ONLY_NOTICE)

    # O grupo do último ID visita a cauda depois de ler vários blocos.
    last_logits = expected_logits[-1]
    best = max(range(wide.vocab), key=last_logits.__getitem__)
    assert last_logits[best] > 0
    row = pack(f"{wide.width}f", *wide.weights["output.weight"][best])
    output = wide.offsets["output.weight"]
    early, tail = 33, wide.vocab - 1
    wide.data[output:output + len(row) * wide.vocab] = bytes(len(row) * wide.vocab)
    wide.data[output + tail * len(row):output + (tail + 1) * len(row)] = row
    wide.path.write_bytes(wide.header + wide.data)
    assert command(gpu_cli, wide_args, wide_options) == (f"{tail}\n".encode(), GPU_ONLY_NOTICE)
    wide.data[output + early * len(row):output + (early + 1) * len(row)] = row
    wide.path.write_bytes(wide.header + wide.data)
    assert command(gpu_cli, wide_args, wide_options) == (f"{early}\n".encode(), GPU_ONLY_NOTICE)
    assert run(cli, *wide_args) == f"{early}\n".encode()
    struct.pack_into("<I", wide.data, output + (tail - 1) * len(row), 0x7fc00000)
    wide.path.write_bytes(wide.header + wide.data)
    failed, message = command(gpu_cli, wide_args, wide_options, status=1)
    assert not failed and b"Erro -34" in message and CPU_FALLBACK not in message
    print(f"Argmax Vulkan com 8193 IDs: erro máximo {error:.3g}, cauda, empate entre grupos e NaN conferidos")

    for width, vocab in ((24, 129), (24, 130), (25, 131)):
        rotary = Fixture(directory / f"rope-{vocab}.gguf", mixed=False, width=width,
                         hidden=33, depth=4, vocab=vocab, head_dim=130)
        reference = Reference(rotary)
        expected = [logit for token in PREFIX for logit in reference.step(token)] + reference.cache()
        actual = run(gpu_session, rotary.path, "x")
        error = compare(struct.unpack(f"<{len(expected)}f", actual), expected, 2e-4)
        args = ("qwen3-generate", rotary.path, 5, *PREFIX)
        assert command(gpu_cli, args, wide_options) == (run(cli, *args), GPU_ONLY_NOTICE)
        print(f"RoPE Vulkan com 130 dimensões e {vocab} IDs: logits, K/V e IDs, erro máximo {error:.3g}")

    fixtures = (
        ("F32", False, None, None, False, (F32,) * 3, F32),
        ("F16", True, F16, 512, False, (F16,) * 3, F16),
        ("BF16", True, BF16, 512, False, (BF16,) * 3, BF16),
        ("16 bits mistos", True, BF16, 512, False, (BF16, F16, Q6_K), F16),
        ("Q4_0", True, Q4_0, 512, False, (Q4_0,) * 3, Q4_0),
        ("Q8_0", True, Q8_0, None, False, (Q8_0,) * 3, Q8_0),
        ("Q4_K", True, None, 512, True, (Q4_K,) * 3, Q4_K),
        ("Q5_K", True, Q5_K, 512, False, (Q5_K,) * 3, Q5_K),
        ("Q6_K", True, Q6_K, 768, False, (Q6_K,) * 3, Q6_K),
        ("misto", True, Q8_0, 768, False, (Q4_K, Q5_K, Q6_K), Q4_K),
    )
    for name, mixed, output_dtype, width, tied, ffn_dtypes, attn_dtype in fixtures:
        hidden = 129 if name == "F32" else None
        fixture = Fixture(directory / f"{name}.gguf", mixed, output_dtype, width=width, hidden=hidden,
                          tied=tied, last_ffn_dtypes=ffn_dtypes, last_attn_out_dtype=attn_dtype)
        payload_cpu = run(session, fixture.path)
        vector_session = subprocess.run([session, str(fixture.path), "avx2"], capture_output=True)
        assert vector_session.returncode in (0, 77), vector_session
        payload_cpu_same_kernel = vector_session.stdout if vector_session.returncode == 0 else payload_cpu
        payload_gpu = run(gpu_session, fixture.path)
        count = len(PREFIX) * fixture.vocab
        error = compare_session(payload_cpu_same_kernel, payload_gpu, count)
        compare_prefill_pair(fixture, payload_gpu, run(gpu_session, fixture.path, "p"))
        all_values = f"<{len(payload_cpu)//4}f"
        scalar_error = compare(struct.unpack(all_values, payload_gpu), struct.unpack(all_values, payload_cpu), 8e-5)
        paired = ffn_dtypes[0] == ffn_dtypes[1]
        first_notices = PAIRED_GPU_NOTICES if paired else ALL_GPU_NOTICES
        notices = first_notices + GPU_ATTN_NOTICE
        gate_up = "agrupados" if paired else "separados"
        print(f"{name} Vulkan com gate/up {gate_up}: {count} logits, erro máximo {error:.3g}, "
              f"K/V idêntico com o mesmo kernel de CPU, erro máximo {scalar_error:.3g} frente à referência escalar")

        args = ("qwen3-generate", fixture.path, 5, *PREFIX)
        expected = run(cli, *args)
        gpu_only = ("--backend", "vulkan-only", "--gpu-index", "0")
        full_gpu = run(gpu_session, fixture.path, "x")
        assert len(full_gpu) == len(payload_cpu)
        full_error = compare(struct.unpack(all_values, full_gpu), struct.unpack(all_values, payload_cpu), 2e-4)
        assert command(gpu_cli, args, gpu_only) == (expected, GPU_ONLY_NOTICE)
        local_weights = (*gpu_only, "--weights-device-local")
        assert command(gpu_session, (fixture.path, "w"))[0] == full_gpu
        assert command(gpu_cli, args, local_weights) == (expected, GPU_ONLY_NOTICE)
        print(f"{name} Vulkan integral: {count} logits e K/V, erro máximo {full_error:.3g}")
        if name == "F32":
            for options in (("--weights-device-local",), (*local_weights, "--weights-device-local")):
                failed, message = command(gpu_cli, args, options, status=2)
                assert not failed and b"Uso:" in message
            if upload_timeout:
                env = dict(os.environ, LD_PRELOAD=str(Path(upload_timeout[0]).resolve()))
                failed, message = command(gpu_cli, args, local_weights, env=env, status=1)
                assert not failed and message.endswith(b"Erro 2\n") and b"inicializar" in message
                print("Vulkan integral: pesos locais e timeout durante a primeira transferência conferidos")
            sparse = directory / "sparse.gguf"
            fixture.write_sparse(sparse)
            sparse_args = ("qwen3-generate", sparse, 5, *PREFIX)
            assert sparse.stat().st_size > 1 << 32
            assert command(gpu_session, (sparse, "x"))[0] == full_gpu
            assert command(gpu_cli, sparse_args, gpu_only) == (expected, GPU_ONLY_NOTICE)
            concurrent_env = None
            if weight_mocks:
                exact, split, packed, workspace, allocations, oom, cache, cache_oom, tile, grid = (
                    str(Path(path).resolve()) for path in weight_mocks)
                env = dict(os.environ, LD_PRELOAD=exact)
                assert command(gpu_session, (fixture.path, "x"), env=env)[0] == full_gpu
                assert command(gpu_cli, args, gpu_only, env=env) == (expected, GPU_ONLY_NOTICE)
                concurrent_env = dict(os.environ, LD_PRELOAD=split)
                assert command(gpu_session, (sparse, "x"), env=concurrent_env)[0] == full_gpu
                tied_f32 = Fixture(directory / "split-tied-f32.gguf", mixed=False, width=128, hidden=129, vocab=65)
                tied_args = compare_split(tied_f32, split, (11, 12, 23, 24, 64))
                tied_packed = Fixture(directory / "split-tied-packed.gguf", mixed=True, width=256, hidden=768, vocab=513,
                                      tied=True, last_ffn_dtypes=(Q6_K,) * 3)
                compare_split(tied_packed, packed, (451, 452, 453, 511, 512))
                env = dict(os.environ, LD_PRELOAD=packed)
                assert command(gpu_session, (tied_packed.path, "w"), env=env)[0] == run(gpu_session, tied_packed.path, "x")
                paired_f32 = Fixture(directory / "paired-f32.gguf", mixed=False, width=29, hidden=33, vocab=8193)
                compare_split(paired_f32, packed, PREFIX)
                print("Projeções FP32 Vulkan: 29 colunas e caudas ímpares por faixa conferidas")
                if upload_timeout:
                    batch_timeout = Path(upload_timeout[1]).resolve()
                    env = dict(os.environ, LD_PRELOAD=f"{packed}:{batch_timeout}")
                    packed_args = ("qwen3-generate", tied_packed.path, 5, *PREFIX)
                    failed, message = command(gpu_cli, packed_args, local_weights, env=env, status=1)
                    assert not failed and message.endswith(b"Erro 2\n") and b"inicializar" in message
                    print("Vulkan integral: várias cópias antes da primeira fence e timeout do lote conferidos")
                deep = Fixture(directory / "cache-groups.gguf", mixed=False, width=96, hidden=129, depth=9, context=160)
                rotary_split = Fixture(directory / "rope-split.gguf", mixed=False, width=96, hidden=33,
                                       depth=4, context=160, vocab=130, head_dim=130)
                compare_split(rotary_split, tile, (129, 97, 37, 11, 17) * 13, test_mode="z")
                compare_split(deep, cache, PREFIX)
                compare_split(deep, grid, PREFIX * 13, test_mode="z")
                print("Vulkan integral: grade indireta com 31 grupos em X e 65 posições conferida")
                paged_args = compare_split(deep, cache, PREFIX * 13, test_mode="z")
                long_args = ("qwen3-generate", deep.path, 27, *PREFIX)
                cache_env = dict(os.environ, LD_PRELOAD=cache)
                long_ids = run(cli, *long_args)
                with ThreadPoolExecutor(max_workers=2) as workers:
                    sessions = [workers.submit(command, gpu_cli, long_args, mode, env=cache_env)
                                for mode in (gpu_only, local_weights)]
                    assert all(run_result.result() == (long_ids, GPU_ONLY_NOTICE) for run_result in sessions)
                extended = ("qwen3-generate", deep.path, 128, *PREFIX)
                assert command(gpu_cli, extended, gpu_only, env=cache_env) == (run(cli, *extended), GPU_ONLY_NOTICE)
                tiled = Fixture(directory / "causal-tile-paged.gguf", mixed=False, width=96, hidden=170, context=160)
                streaming_args = compare_tiled(tiled, cache, PREFIX * 13)
                whole = Fixture(directory / "causal-tile-single-range.gguf", mixed=False, hidden=1400, context=128)
                compare_tiled(whole, tile, PREFIX * 13)
                for lib, case, code in ((workspace, args, b"-28"), (allocations, args, b"-28"),
                                        (oom, tied_args, b"-2"),
                                        (cache_oom, args, b"-2")):
                    env = dict(os.environ, LD_PRELOAD=lib)
                    failed, message = command(gpu_cli, case, gpu_only, env=env, status=1)
                    assert not failed and message.endswith(b"Erro " + code + b"\n") and CPU_FALLBACK not in message
                print("Vulkan integral: matrizes F32 e compactadas repartidas, embeddings compartilhados, "
                      "GGUF esparso e falhas de alocação conferidos")
                timeout_cache = dict(os.environ, LD_PRELOAD=f"{cache}:{Path(timeouts[0]).resolve()}")
                failed, message = command(gpu_cli, paged_args, gpu_only, env=timeout_cache, status=1)
                assert not failed and message.endswith(b"Erro 2\n") and CPU_FALLBACK not in message
                failed, message = command(gpu_cli, streaming_args, gpu_only, env=timeout_cache, status=1)
                assert not failed and message.endswith(b"Erro 2\n") and CPU_FALLBACK not in message
                print("Vulkan integral: cache K/V em grupos de camadas e faixas de posições, "
                      "65 passos com logits idênticos e timeout no prefill conferidos")
            with ThreadPoolExecutor(max_workers=2) as workers:
                sessions = [workers.submit(command, gpu_cli, sparse_args, gpu_only, env=concurrent_env) for _ in range(2)]
                assert all(s.result() == (expected, GPU_ONLY_NOTICE) for s in sessions)
            absent = str(directory / "icd-inexistente.json")
            env = dict(os.environ, VK_DRIVER_FILES=absent, VK_ICD_FILENAMES=absent)
            failed, message = command(gpu_cli, args, ("--backend", "vulkan-only"), env=env, status=1)
            assert not failed and CPU_FALLBACK not in message and b"integral" in message
            env = dict(os.environ, LD_PRELOAD=str(Path(timeouts[0]).resolve()))
            failed, message = command(gpu_cli, args, gpu_only, env=env, status=1)
            assert not failed and CPU_FALLBACK not in message and b"Erro 2" in message
            env = dict(os.environ, LD_PRELOAD=str(Path(timeouts[1]).resolve()))
            partial, message = command(gpu_cli, args, gpu_only, env=env, status=1)
            assert partial == expected.splitlines(keepends=True)[0] and CPU_FALLBACK not in message
            env = dict(os.environ, LD_PRELOAD=str(Path(device_lost).resolve()))
            failed, message = command(gpu_cli, args, gpu_only, env=env, status=1)
            assert not failed and b"Erro -4" in message and CPU_FALLBACK not in message
            failed, message = command(gpu_cli, args, ("--backend", "vulkan-only", "--gpu-index", "4294967295"),
                                      status=1)
            assert not failed and b"Erro -19" in message
            mutations = (
                ("nan", fixture.offsets["blk.0.attn_q.weight"], pack("I", 0x7fc00000)),
                ("overflow-rms", fixture.offsets["token_embd.weight"] + PREFIX[0] * fixture.width * 4,
                 pack("f", 1e30)),
            )
            for detail, offset, value in mutations:
                corrupted = directory / f"full-gpu-{detail}.gguf"
                damaged = bytearray(fixture.path.read_bytes())
                start = len(fixture.header) + offset
                damaged[start:start + len(value)] = value
                corrupted.write_bytes(damaged)
                failed, message = command(gpu_cli, ("qwen3-generate", corrupted, 1, *PREFIX), gpu_only, status=1)
                assert not failed and CPU_FALLBACK not in message and b"Erro -34" in message
        auto_first = {
            "BF16": CPU_FALLBACK,
            "16 bits mistos": GPU_UP_NOTICE + GPU_DOWN_NOTICE,
        }.get(name, first_notices)
        auto_notices = auto_first if name == "BF16" else auto_first + GPU_ATTN_NOTICE
        explicit_vulkan = ("--backend", "vulkan", "--gpu-index", "0")
        with ThreadPoolExecutor(max_workers=2) as workers:
            default = workers.submit(command, gpu_cli, args)
            indexed = workers.submit(command, gpu_cli, args, explicit_vulkan)
            assert default.result() == (expected, auto_notices)
            assert indexed.result() == (expected, notices)
        if name in ("BF16", "16 bits mistos"):
            assert command(gpu_cli, args, ("--backend", "auto")) == (expected, auto_notices)
        assert command(gpu_cli, args, ("--backend", "cpu")) == (expected, b"")
        even_args = ("qwen3-generate", fixture.path, 1, *PREFIX[:-1])
        even_cpu = run(cli, *even_args)
        even_expected = (even_cpu, auto_first)
        assert command(gpu_cli, even_args) == even_expected
        assert command(gpu_cli, even_args, ("--prefill", "serial")) == even_expected
        assert command(gpu_cli, even_args, explicit_vulkan) == (even_cpu, first_notices)
        if name == "BF16":
            late_vulkan = ("--backend", "vulkan-decode")
            payload_late = run(gpu_session, fixture.path, "v")
            compare_session(payload_cpu_same_kernel, payload_late, count)
            assert command(gpu_cli, args, (*late_vulkan, "--gpu-index", "0")) == (expected, notices)
            assert command(gpu_cli, args, (*late_vulkan, "--prefill", "serial")) == (expected, notices)
            env = dict(os.environ, LD_PRELOAD=str(Path(timeouts[1]).resolve()))
            assert command(gpu_cli, args, late_vulkan, env=env) == (expected, notices + CPU_FALLBACK)
            absent = str(directory / "icd-inexistente.json")
            env = dict(os.environ, VK_DRIVER_FILES=absent, VK_ICD_FILENAMES=absent)
            assert command(gpu_cli, even_args, (*late_vulkan, "--gpu-index", "0"), env=env) == (even_cpu, b"")
            assert command(gpu_cli, args, late_vulkan, env=env) == (expected, CPU_FALLBACK)
            partial, diagnostic = command(gpu_cli, args, (*late_vulkan, "--gpu-index", "4294967295"), status=1)
            assert partial == expected.splitlines(keepends=True)[0] and b"gpu-info --details" in diagnostic
        if name in ("F16", "BF16", "Q4_0", "Q5_K", "Q6_K", "misto"):
            if paired:
                stages, native_timeouts = "agdl", timeouts[:4]
                cli_timeouts = (timeouts[3], *timeouts[:3])
            else:
                stages, native_timeouts = "agudl", timeouts[1:]
                cli_timeouts = (timeouts[5], *timeouts[1:5])
            for stage, native_mock, cli_mock in zip(stages, native_timeouts, cli_timeouts):
                env = dict(os.environ, LD_PRELOAD=str(Path(cli_mock).resolve()))
                assert command(gpu_cli, args, explicit_vulkan, env=env) == (expected, notices + CPU_FALLBACK)
                env = dict(os.environ, LD_PRELOAD=str(Path(native_mock).resolve()))
                during_timeout, _ = command(gpu_session, (fixture.path, stage), env=env)
                compare_session(payload_cpu_same_kernel, during_timeout, count)
        if name == "misto":
            expected_pair = prefill_pair_payload(fixture, payload_cpu_same_kernel)
            for stage, native_mock in zip(("pg", "pu"), timeouts[2:4]):
                env = dict(os.environ, LD_PRELOAD=str(Path(native_mock).resolve()))
                pair_timeout, _ = command(gpu_session, (fixture.path, stage), env=env)
                compare_session(expected_pair, pair_timeout, 3 * fixture.vocab)
        if name == "Q6_K":
            env = dict(os.environ, LD_PRELOAD=str(Path(timeouts[0]).resolve()))
            pair_timeout, _ = command(gpu_session, (fixture.path, "pa"), env=env)
            compare_session(prefill_pair_payload(fixture, payload_cpu_same_kernel), pair_timeout, 3 * fixture.vocab)
            env = dict(os.environ, LD_PRELOAD=str(Path(device_lost).resolve()))
            assert command(gpu_cli, args, env=env) == (expected, PAIRED_GPU_NOTICES + CPU_FALLBACK)
            for threads in ("2", "4", "6"):
                assert command(gpu_cli, args, ("--threads", threads)) == (expected, notices)
            assert command(gpu_cli, even_args, ("--threads", "6")) == even_expected
            absent = str(directory / "icd-inexistente.json")
            env = dict(os.environ, VK_DRIVER_FILES=absent, VK_ICD_FILENAMES=absent)
            fallback, diagnostic = command(gpu_cli, args, ("--backend", "auto"), env=env)
            assert fallback == expected and CPU_FALLBACK in diagnostic, diagnostic
            vector, diagnostic = command(gpu_cli, args, ("--backend", "avx2"), env=env)
            assert vector == expected and diagnostic in (b"", AVX2_FALLBACK), diagnostic
            out, diagnostic = command(gpu_cli, args, ("--gpu-index", "4294967295"), status=1)
            assert not out and b"gpu-info --details" in diagnostic
            for opts in (("--backend",), ("--backend", "avx512"), ("--backend", "cpu", "--gpu-index", "0"),
                         ("--backend", "vulkan", "--backend", "cpu"), ("--gpu-index", "4294967296")):
                out, diagnostic = command(gpu_cli, args, opts, status=2)
                assert not out and b"--backend" in diagnostic

    print("IDs iguais e fallback independente conferido após timeout em cada projeção e perda do dispositivo")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cli")
    parser.add_argument("session")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--published", nargs=2, type=Path, metavar=("GGUF", "JSON"))
    modes.add_argument("--vulkan", nargs=9,
                       metavar=("CLI_VULKAN", "SESSAO_VULKAN", *(f"TIMEOUT_{i}" for i in range(5, 11)), "DEVICE_LOST"))
    parser.add_argument("--weight-mocks", nargs=10, metavar=(
        "EXATO", "DIVIDIDO", "COMPACTADO", "TRABALHO", "ALOCACOES", "OOM", "CACHE", "CACHE_OOM", "BLOCOS", "GRADE"))
    parser.add_argument("--upload-timeout", nargs=2, metavar=("FAIXA", "LOTE"))
    args = parser.parse_args()
    if args.published:
        check_published(args.cli, args.session, *args.published)
    else:
        with tempfile.TemporaryDirectory(prefix="ramvex-qwen3-") as directory:
            path = Path(directory)
            if args.vulkan:
                check_vulkan(args.cli, args.session, *args.vulkan[:-1], device_lost=args.vulkan[-1],
                             weight_mocks=args.weight_mocks, upload_timeout=args.upload_timeout, directory=path)
            else:
                check_fixture(args.cli, args.session, path, mixed=False)
                check_fixture(args.cli, args.session, path, mixed=True)
                check_avx2(args.cli, args.session, path)


if __name__ == "__main__":
    main()

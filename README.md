<p align="center">
  <img src="assets/logo.png" alt="RAMVEX logo" width="280">
</p>
<h1 align="center">RAMVEX</h1>
<p align="center"><strong>RAM Vector Execution</strong><br>Assembly-native heterogeneous AI inference research</p>
<p align="center">
  <img src="https://img.shields.io/badge/status-research-orange" alt="Research status">
  <img src="https://img.shields.io/badge/architecture-V7-blue" alt="Architecture V7">
  <img src="https://img.shields.io/badge/platform-Linux%20x86--64-lightgrey" alt="Linux x86-64">
  <img src="https://img.shields.io/badge/runtime-NASM%20Assembly-008f83" alt="NASM Assembly">
</p>
<p align="center">English | <a href="README.pt-BR.md">Português (Brasil)</a></p>

## Overview

RAMVEX is an experimental inference engine designed to investigate how large language models can run on affordable heterogeneous hardware, even when their weights exceed available GPU memory. Its central hypothesis is that minimizing data movement and maximizing useful tokens per weight read can improve inference efficiency.

**Research status:** architecture V7, with a validated foundational memory arena. No functional LLM inference, measured speedup or multi-GPU support has been demonstrated yet.

## Design goals

- Assembly-native runtime: NASM x86-64 on the host, SPIR-V Assembly for GPU kernels.
- RAM-first model storage, with selective VRAM residency and computation near the data.
- Packet-based memory management: aligned arenas, offset addressing, reusable pools and execution-ordered tensor packing.
- Heterogeneous CPU/GPU scheduling using measured bandwidth, latency and compute costs.
- Speculative decoding with batched verification, exact sampling and transactional KV-cache rollback.
- Asynchronous transfers, persistent buffers, prefetch and optional zero-copy or peer-to-peer paths when supported.
- Reproducible benchmarks against established inference engines.

## Architecture

```mermaid
flowchart TD
    A[Assembly Runtime] --> S[Adaptive Scheduler]
    A --> M[Packet Memory Engine]
    A --> D[Speculative Engine]
    M --> W[RAM Model Store]
    M --> K[KV and Speculative Arenas]
    S --> F[Minimal Transfer Fabric]
    W --> F
    D --> S
    F --> C[CPU AVX2 / FMA]
    F --> G[GPU 0 Vulkan / SPIR-V]
    F --> H[GPU N Vulkan / SPIR-V]
    C --> V[Verification and Commit]
    G --> V
    H --> V
```

The diagram represents the proposed architecture, not implemented functionality. Linux, Vulkan loaders and device drivers remain external dependencies; RAMVEX does not replace them.

## Memory architecture

| Arena | Purpose |
|---|---|
| Weight | Immutable, aligned model weights |
| KV | Dynamic attention context |
| Compute | Reusable worker and device scratch space |
| Transfer | Persistent DMA buffers and queues |
| Speculative | Checkpoints, commit and safe rollback |

Virtual contiguity does not guarantee physical contiguity. Huge pages, NUMA placement and DMA capabilities are optional, hardware-dependent optimizations.

## Getting started

On Ubuntu or Debian (Linux x86-64):

```bash
sudo apt update
sudo apt install nasm binutils make
make
make test
```

For future GPU development:

```bash
sudo apt install libvulkan-dev vulkan-tools spirv-tools
vulkaninfo --summary
```

The current Makefile builds the initial Assembly CLI and runs the [arena tests](tests/README.md). The CLI does not load GGUF models or generate tokens.

[Docker Compose](README.pt-BR.md#desenvolvimento-com-docker-compose)

## Development roadmap

| Phase | Scope | Status |
|---|---|---|
| 1 | Assembly foundation and arenas | In progress |
| 2 | Hardware profiling and research laboratory | Planned |
| 3 | Scalar and AVX2 quantized CPU kernels | Planned |
| 4 | Vulkan and SPIR-V compute | Planned |
| 5 | Packet memory and transfer fabric | Planned |
| 6 | Adaptive multi-device scheduling | Planned |
| 7 | GGUF, tokenizer and Transformer runtime | Planned |
| 8 | Linear and tree speculative decoding | Planned |
| 9–10 | Optimization and scientific validation | Planned |

See [the full roadmap](docs/ROADMAP.md).

## Documentation and research

| Document | Contents |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | System design |
| [Memory](docs/MEMORY.md) | Arenas, packets and layout |
| [Communication](docs/COMMUNICATION.md) | PCIe, DMA and device topology |
| [Speculation](docs/SPECULATION.md) | Draft, verification and rollback |
| [Mathematical model](docs/MATHEMATICAL_MODEL.md) | Performance hypotheses |
| [Research](docs/RESEARCH.md) | Papers and references to verify |
| [Benchmarks](docs/BENCHMARKS.md) | Experimental methodology |
| [Assembly standard](docs/ASSEMBLY_STANDARD.md) | ABI and coding rules |
| [Decisions](docs/DECISIONS.md) | Constraints and risks |

Research starting points include Speculative Decoding, SpecExec, Dovetail, FlexGen, FlashAttention, PagedAttention, vAttention, MARLIN and DPDK. Their results are not RAMVEX benchmarks.

## Contributing and AI-assisted development

Read [AGENTS.md](AGENTS.md) before modifying the runtime. Local agent skills are available under `.agents/skills/`, and [PROMPT_CODEX.md](PROMPT_CODEX.md) provides the first implementation task. Prioritize correctness, measured results, reproducible tests and small changes. Do not introduce high-level-language runtime components or claim unverified performance.

## License

MIT is proposed but has not yet been approved by the project owner. No open-source license is granted by this README.

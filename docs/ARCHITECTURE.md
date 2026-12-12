# Arquitetura V7
A arquitetura V7 parte de um runtime Assembly com RAM central e propõe arenas especializadas, layout pré-empacotado e memória transacional. O [roadmap](ROADMAP.md) registra os caminhos validados.

```mermaid
flowchart TD
 A[CLI / API] --> B[Assembly Master Controller]
 B --> C[GGUF / Transformer / Tokenizer]
 B --> D[APME: RAM central]
 B --> E[Adaptive Scheduler]
 C --> E
 D --> F[Minimal Transfer Fabric]
 E --> F
 F --> G[CPU AVX2/FMA]
 F --> H[GPU 0 Vulkan]
 F --> I[GPU N Vulkan]
 G --> J[Verification / Commit]
 H --> J
 I --> J
 J --> C
```
12 subsistemas: Core, Memory, CPU, GPU, Communication, Scheduler, Speculative, Verification, Tensor, Model, Inference, Telemetry. Pesos imutáveis em RAM; VRAM mantém subconjuntos residentes e buffers. CPU calcula pesos locais; GPU auxiliar pode prever tokens ou verificar; papéis adaptativos. Não é obrigatório manter duplicata RAM de pesos residentes se política futura permitir, mas V7 conserva fonte canônica.
Fluxo: detectar hardware → carregar GGUF validado → planejar layout e buffers → prefill → draft → verificar lote → aceitar/rejeitar → atualizar KV → repetir. Fallback convencional obrigatório.
O escopo inicial usa Linux x86-64, NASM, Vulkan e SPIR-V. Stories260K completa prompts de texto com o vocabulário SentencePiece e BPE do arquivo original e aceita Q8_0 na projeção de logits. Qwen3 denso gera IDs com as dimensões do GGUF e pode executar projeções Q4_K e Q6_K em AVX2 a partir dos blocos compactados. MoE, API HTTP, cluster, FPGA, CXL, PIM e ISA nativa de GPU estão no roadmap. [Stories260K](../src/models/stories260k/README.md) · [Tokenizer SentencePiece](../src/tokenizer/README.md) · [Qwen3 denso](../src/models/qwen3/README.md)

# Arquitetura V7
Status: proposta, sem validação experimental. V1–V5: runtime Assembly, RAM central, especulação, multi-GPU e comunicação mínima. V6: APME. V7: arenas especializadas, layout pré-empacotado, memória transacional.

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
Escopo inicial: Linux x86-64, NASM, Vulkan, SPIR-V, Transformer denso de família única a selecionar, FP32 de referência, Q4/Q8 depois. MoE, API HTTP, cluster, FPGA, CXL, PIM e ISA nativa GPU são futuros. Não confundir SPIR-V com ISA física.

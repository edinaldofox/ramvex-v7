# Faixas de pesos do Qwen3 em Vulkan

Na Radeon integrada, o modo `vulkan-only` com faixas de pesos manteve a mediana para 12 IDs próxima à versão anterior. No GGUF sintético de largura 768 ela passou de 66,252 para 68,488 ms. Na largura 2.048, passou de 107,673 para 106,674 ms. Ambos os GGUFs cabem em uma única faixa nessa Radeon. A medição verifica o efeito da mudança nesse caso, com um controle em CPU AVX2.

| Largura | Caminho | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: |
| 768 | Sprint 54, `vulkan-only` | 44,519 / 53,866 | 19,628 / 39,390 | 66,252 / 82,247 |
| 768 | Sprint 55, `vulkan-only` | 43,541 / 54,558 | 23,036 / 37,010 | 68,488 / 82,531 |
| 768 | CPU AVX2 | 12,083 / 14,773 | 74,338 / 80,050 | 86,257 / 92,866 |
| 2.048 | Sprint 54, `vulkan-only` | 59,019 / 76,434 | 45,811 / 63,026 | 107,673 / 149,363 |
| 2.048 | Sprint 55, `vulkan-only` | 60,035 / 76,034 | 44,714 / 60,648 | 106,674 / 126,046 |
| 2.048 | CPU AVX2 | 33,426 / 45,390 | 202,803 / 220,031 | 237,368 / 257,917 |

O benchmark executou o prefixo `5 7 11 13` e conferiu os 12 IDs em todas as 240 amostras. Foram duas séries de 20 por caminho e largura, cada uma após quatro aquecimentos. A segunda série inverteu as larguras. A semente 40 definiu a ordem dos caminhos. O p95 usa o posto 38. O primeiro ID é medido desde a criação do processo e o decode desde a leitura do primeiro ID até a leitura do último. A mediana de preparação da GPU na Sprint 55 passou de 35,102 para 33,473 ms na largura 768 e de 42,289 para 42,308 ms na 2.048. [Amostras, fases e hashes da geração](qwen3-vulkan-weight-ranges-2026-12-12.csv)

A validação de múltiplas faixas usou também um GGUF sintético F32 esparso de 4.295.017.136 bytes lógicos e 57.344 bytes alocados no disco. Logits, K/V e IDs coincidiram com a cópia compacta de 49.840 bytes. Um limite de descritor reduzido em teste também obrigou a repartir a cópia compacta em várias faixas com pesos materializados. Ainda falta medir um checkpoint treinado cujo volume de pesos real exceda uma faixa e a residência em VRAM na GTX 1650. [Validação da Sprint 55](../../docs/SPRINTS.md#sprint-55--pesos-do-qwen3-em-múltiplas-faixas-vulkan)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. A inferência usou uma thread de CPU fixada na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 348 leituras a cada 100 ms. A Radeon variou de 66 a 77 °C e de 200 a 2.000 MHz. O sensor `k10temp` variou de 82,750 a 90,000 °C.

A árvore estava baseada em `2c69c77` com alterações locais. O `ramvex-vulkan` da Sprint 54 tinha SHA-256 `a6adcc39f9541ab58d72482ba5180eec5475f38479fff23e1f64b032dabbc41f` e o da Sprint 55 tinha `8f25270f88330367bc6e8edf240e6d1c93e1eb32c3934b3a1ca833d07cd7f6f3`. Os dois GGUFs BF16 e seus hashes estão no [benchmark da Sprint 54](qwen3-vulkan-only-2026-12-12.md#reprodução).

```bash
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline build/sprint54/ramvex-vulkan --candidate build/sprint55/ramvex-vulkan \
    --baseline-backend vulkan-only --candidate-backend vulkan-only \
    --prefix-length 4 --repetitions 20
}
narrow=build/sprint51/fixtures/qwen3-bf16-768.gguf
wide=build/sprint50/fixtures/qwen3-bf16-2048.gguf
measure "$narrow"
measure "$wide"
measure "$wide"
measure "$narrow"
```

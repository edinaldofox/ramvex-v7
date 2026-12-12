# Matrizes repartidas por linhas no Qwen3 Vulkan

Na Radeon integrada, com a faixa limitada a 1 MiB, a mediana dos 11 IDs após o primeiro passou de **19,319 para 19,776 ms** no GGUF sintético de largura 768 e de **42,903 para 47,467 ms** no de largura 2.048. A GPU calculou os mesmos IDs nos dois casos. O limite foi aplicado no processo de teste para repartir matrizes que cabem nas faixas nativas da Radeon.

| Largura | Faixa Vulkan | Preparação, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: |
| 768 | Nativa | 34,432 / 42,092 | 19,319 / 33,473 | 65,675 / 79,488 |
| 768 | 1 MiB | 33,448 / 38,703 | 19,776 / 33,879 | 67,198 / 76,567 |
| 2.048 | Nativa | 39,089 / 43,221 | 42,903 / 59,849 | 101,729 / 116,431 |
| 2.048 | 1 MiB | 40,833 / 47,525 | 47,467 / 72,153 | 110,650 / 127,413 |

A preparação inclui a cópia dos pesos e a gravação dos despachos. O total inclui o tempo de execução do programa que ativa a biblioteca de teste. O decode é contado a partir da leitura do primeiro ID, após essa etapa. Nos limites nativos, a mediana de decode entre as Sprints 55 e 56 passou de 18,369 para 18,982 ms na largura 768 e de 44,345 para 43,942 ms na 2.048. [Amostras de latência, fases e hashes](qwen3-vulkan-split-rows-2026-12-12.csv)

O teste fixou o prefixo em `5 7 11 13` e comparou os 12 IDs de saída em todas as 360 amostras, incluindo CPU AVX2. Houve duas séries de 20 amostras por largura no comparativo com 1 MiB, com inversão das larguras na segunda série, e uma série de 20 por largura no comparativo entre sprints. Cada série teve quatro aquecimentos por caminho. A semente 40 definiu a ordem dos caminhos. O p95 corresponde ao posto 38 ou 19, conforme a quantidade de amostras.

A suíte funcional validou limites menores para repartir também a tabela compartilhada de embeddings e logits e conferir offsets desalinhados em matrizes Q6_K. As medições de desempenho cobrem GGUFs sintéticos no Vulkan da Radeon integrada. [Testes da Sprint 56](../../docs/SPRINTS.md#sprint-56--matrizes-do-qwen3-repartidas-por-linhas)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. O benchmark usou uma thread na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 504 leituras a cada 100 ms. A Radeon variou de 66 a 77 °C e de 200 a 2.000 MHz. O `k10temp` variou de 80,250 a 89,500 °C.

A árvore estava baseada em `2c69c77` com alterações locais. O `ramvex-vulkan` da Sprint 55 tinha SHA-256 `8f25270f88330367bc6e8edf240e6d1c93e1eb32c3934b3a1ca833d07cd7f6f3`. O da Sprint 56 tinha `d226ab9d67c94c7056165f9840fc3a4743427551b90a1b41c233aa552a2cea16`. Os dois GGUFs BF16 e seus hashes estão no [benchmark da Sprint 54](qwen3-vulkan-only-2026-12-12.md#reprodução).

```bash
nasm -f elf64 -I include/ -DSTORAGE_RANGE=1048576 \
  -o build/sprint56/benchmark-cap.o tests/fixtures/vulkan_weight_limits.asm
ld -shared -z noexecstack -o build/sprint56/benchmark-cap.so build/sprint56/benchmark-cap.o
cat >build/sprint56/ramvex-vulkan-split <<'SH'
#!/bin/sh
exec env LD_PRELOAD="$PWD/build/sprint56/benchmark-cap.so" "$PWD/build/sprint56/ramvex-vulkan" "$@"
SH
chmod +x build/sprint56/ramvex-vulkan-split
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline "$2" --candidate "$3" --baseline-backend vulkan-only \
    --candidate-backend vulkan-only --prefix-length 4 --repetitions 20
}
narrow=build/sprint51/fixtures/qwen3-bf16-768.gguf
wide=build/sprint50/fixtures/qwen3-bf16-2048.gguf
current=build/sprint56/ramvex-vulkan
split=build/sprint56/ramvex-vulkan-split
previous=build/sprint55/ramvex-vulkan
measure "$narrow" "$current" "$split"
measure "$wide" "$current" "$split"
measure "$wide" "$current" "$split"
measure "$narrow" "$current" "$split"
measure "$narrow" "$previous" "$current"
measure "$wide" "$previous" "$current"
```

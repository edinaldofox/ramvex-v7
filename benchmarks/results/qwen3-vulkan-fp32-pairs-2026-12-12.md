# Duas linhas por grupo Vulkan em FP32

Na Radeon integrada, a projeção de vocabulário de **151.936 × 12** passou de **1,467 para 0,662 ms** por token. A mediana para gerar os 11 IDs seguintes caiu de **21,764 para 11,701 ms**. Para **16.385 × 29**, a projeção passou de **179,40 para 149,76 µs** e o decode caiu de **4,841 para 4,497 ms**. Os dois casos mantiveram os IDs.

| Forma da projeção | Linhas por grupo | Mediana por processo (µs) | p95 entre processos (µs) |
| ---: | ---: | ---: | ---: |
| 151.936 × 12 | 1 | 1.467,42 | 1.490,32 |
| 151.936 × 12 | 2 | 661,82 | 696,64 |
| 16.385 × 29 | 1 | 179,40 | 224,44 |
| 16.385 × 29 | 2 | 149,76 | 192,60 |

O laboratório insere dois timestamps no estágio compute, um de cada lado do despacho que projeta os logits. A coleta usa a fence existente e converte os ticks por `timestampPeriod` e `timestampValidBits`. Foram quatro aquecimentos e 20 processos por forma e versão. Cada amostra é a mediana das 11 projeções após o primeiro ID. O p95 usa o posto 19. A instrumentação conferiu as grades de 151.936 e 75.968 grupos no primeiro modelo e de 16.385 e 8.193 grupos no segundo. [Timestamps Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdWriteTimestamp.html) · [Amostras do dispositivo](qwen3-vulkan-fp32-pairs-gpu-2026-12-12.csv)

| Largura | Modo | Preparação, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | Decode, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 12 | AVX2, uma thread | 0,005 / 0,006 | 2,758 / 3,351 | 12,038 / 15,657 | 14,899 / 18,455 |
| 12 | Vulkan, uma linha | 34,553 / 39,058 | 38,669 / 44,722 | 21,764 / 30,401 | 62,728 / 70,528 |
| 12 | Vulkan, duas linhas | 33,899 / 37,649 | 37,027 / 41,706 | 11,701 / 17,339 | 49,365 / 55,942 |
| 29 | AVX2, uma thread | 0,005 / 0,005 | 1,307 / 1,488 | 3,126 / 3,406 | 4,392 / 4,819 |
| 29 | Vulkan, uma linha | 33,165 / 38,168 | 36,434 / 40,254 | 4,841 / 11,229 | 42,600 / 45,333 |
| 29 | Vulkan, duas linhas | 32,000 / 37,581 | 35,801 / 39,933 | 4,497 / 9,415 | 41,108 / 44,917 |

O benchmark de geração usa dois GGUFs FP32 sintéticos de duas camadas e embeddings compartilhados, com prefixo `5 7 11 13` e 12 IDs de saída. Foram duas séries de 20 execuções por cenário e modo, com quatro aquecimentos por modo, ordem embaralhada com semente 40 e ordem dos cenários invertida na segunda série. O p95 usa o posto 38. O primeiro ID é medido desde a criação do processo. O decode é o intervalo da leitura do primeiro ID à leitura do último. O total é calculado por execução. Os três modos produziram os mesmos IDs em todas as 240 amostras. O controle AVX2 manteve a menor latência até o primeiro ID nos dois GGUFs. [Amostras de geração](qwen3-vulkan-fp32-pairs-2026-12-12.csv)

Na versão preliminar em 64 colunas, a projeção de 16.385 linhas passou de 271,60 para 288,30 µs por token. A seleção final usa no máximo 32 colunas. Com o limite de armazenamento reduzido a 65.099 bytes, uma faixa de 561 linhas e 29 colunas registrou 281 grupos e produziu os mesmos logits e K/V da Sprint 63. As medições cobrem a Radeon integrada e os GGUFs sintéticos. [Validação no Compose](../../docs/SPRINTS.md#sprint-64--duas-linhas-por-grupo-vulkan-em-fp32)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. A CPU lógica 2 executou os processos com governador `performance`. A CPU lógica 4 fez 174 leituras em intervalos de aproximadamente 100 ms. A Radeon variou de 72 a 79 °C e de 200 a 2.000 MHz. O `k10temp` variou de 84,875 a 91,125 °C.

| Arquivo | SHA-256 |
| --- | --- |
| `build/sprint63/ramvex-vulkan` | `2f1f200b16010d7d407b4c22cb0e8efff7abf3c0fdf1b2adb57e7e9f9d752c6c` |
| `build/sprint64/ramvex-vulkan` | `8f3eb586c0c499361c960706ec230fd52d7a99186b1f7567be3fc45c2b0f0ace` |
| `vocab-151936.gguf` | `ccb08ab4096efcdb38264d159f8912a28707dd70047529ce2fcbf70305dae2a5` |
| `width29-vocab16385.gguf` | `d4e5563f369a90630e29c946903dbb8bc0f57533db0e365e4febf44a98313207` |

A árvore estava baseada em `c277626` com as alterações locais das Sprints 60 a 64. [Gerador do GGUF de largura 12](qwen3-vulkan-argmax-2026-12-12.md#reprodução) · [Gerador do GGUF de largura 29](../../docs/SPRINTS.md#sprint-64--duas-linhas-por-grupo-vulkan-em-fp32)

```bash
base=build/sprint64
narrow=build/sprint62/vocab-151936.gguf
wide="$base/width29-vocab16385.gguf"
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline build/sprint63/ramvex-vulkan --candidate "$base/ramvex-vulkan" \
    --baseline-backend vulkan-only --candidate-backend vulkan-only \
    --prefix-length 4 --repetitions 20
}
measure "$narrow" >"$base/final-width12-1.csv"
measure "$wide" >"$base/final-width29-1.csv"
measure "$wide" >"$base/final-width29-2.csv"
measure "$narrow" >"$base/final-width12-2.csv"
```

A instrumentação local preparada para a medição pode ser executada na mesma árvore de trabalho.

```bash
cc -shared -fPIC -O2 -Wall -Wextra -Werror -o "$base/projection-timestamps.so" \
  "$base/projection-timestamps.c" -lvulkan -ldl
python3 -B "$base/measure-projection.py" >"$base/projection-gpu.csv"
```

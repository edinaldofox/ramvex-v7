# Grade causal no Qwen3 Vulkan

Na Radeon integrada, com um prompt sintético de 3.072 IDs, a mediana do prefill caiu de **2.878,666 para 2.814,459 ms**. A primeira resposta caiu de **2.917,022 para 2.848,280 ms**. A mediana dos 11 IDs de decode variou de 36,203 para 36,132 ms. No controle AVX2, a primeira resposta levou 961,347 ms no mesmo GGUF de largura 12.

O teste compara o Qwen3 `vulkan-only` da Sprint 62, cuja grade de pontuações usa a capacidade inteira, com a Sprint 63, que limita os grupos ao prefixo ativo. A sessão usa uma faixa K/V por camada e mantém todas as pontuações. Os dois GGUFs sintéticos têm pesos FP32, duas camadas, quatro cabeças de atenção e largura 12. A capacidade declarada no GGUF é de 640 no caso de 64 e 512 IDs no prompt e de 4.096 nos casos de 1.024 e 3.072 IDs.

| IDs no prompt | Modo | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | Decode, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1.024 | AVX2, uma thread | 0,008 / 0,016 | 105,376 / 111,745 | 106,462 / 113,350 | 4,589 / 5,383 |
| 1.024 | Vulkan, grade fixa | 33,825 / 40,108 | 384,471 / 411,286 | 419,163 / 447,057 | 13,242 / 16,078 |
| 1.024 | Vulkan, grade causal | 35,512 / 44,225 | 376,616 / 419,471 | 414,883 / 453,297 | 13,061 / 16,498 |
| 3.072 | AVX2, uma thread | 0,014 / 0,024 | 959,137 / 968,829 | 961,347 / 970,392 | 13,610 / 16,707 |
| 3.072 | Vulkan, grade fixa | 37,367 / 42,888 | 2.878,666 / 2.926,282 | 2.917,022 / 2.965,688 | 36,203 / 37,372 |
| 3.072 | Vulkan, grade causal | 34,899 / 38,393 | 2.814,459 / 2.874,997 | 2.848,280 / 2.909,584 | 36,132 / 38,055 |

Na versão de teste com despacho indireto ativo a partir de 64 posições, a mediana do prefill para 64 IDs variou de 8,859 para 8,868 ms. Para 512 IDs, subiu de 122,039 para 124,140 ms. O tempo até o primeiro ID subiu de 41,471 para 43,637 ms e de 156,343 para 158,672 ms, respectivamente. Na mesma versão de teste, o prefill de 1.024 IDs caiu de 380,467 para 378,283 ms e o de 3.072 IDs caiu de 2.896,097 para 2.838,086 ms. O código final aplica o despacho indireto a partir de uma capacidade de 1.024 posições ou quando o limite em X exige repartir a grade em Z.

Cada processo gerou 12 IDs com um prefixo formado pela repetição de `5 7 11 13 17`, truncado no comprimento escolhido. O prefill e a preparação vêm dos temporizadores da CLI. A primeira resposta começa na criação do processo e termina na leitura do primeiro ID. O decode cobre a leitura dos 11 IDs seguintes. A versão de teste teve duas séries de 15 amostras por modo para 64 e 512 IDs, com a ordem dos comprimentos invertida na segunda série. Os testes-piloto de 1.024 e 3.072 IDs e as medições da versão final usam uma série de 10 amostras por modo. O p95 da tabela usa o posto 10. Cada série teve quatro aquecimentos por modo e ordem dos backends embaralhada com semente 40. A referência AVX2 usa uma thread. Os IDs coincidiram entre todos os modos nas 300 execuções medidas. [Amostras de geração](qwen3-vulkan-causal-grid-2026-12-12.csv)

O GDB leu 65 conjuntos de argumentos indiretos com o limite de 31 grupos em X anunciado pela biblioteca de teste. As três dimensões ficam nos 12 bytes após os dados visíveis ao shader. Na posição de índice 0 a grade foi `1 × 4 × 1`. Na de índice 31 foi `31 × 4 × 2` e na de índice 62 foi `31 × 4 × 3`. A GPU mascara as posições excedentes do último plano. A GTX 1650 e checkpoints treinados seguem pendentes. [Testes no Compose](../../docs/SPRINTS.md#sprint-63--grade-causal-no-qwen3-vulkan)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. O benchmark fixou os processos na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 1.119 leituras durante o teste final, em intervalos de aproximadamente 100 ms. A GPU variou de 73 a 82 °C e de 200 a 2.000 MHz. O `k10temp` variou de 85 a 88,750 °C.

A árvore estava baseada em `c277626` com as alterações locais das Sprints 60 a 63. Os dois GGUFs medidos têm 22.192 bytes. [Gerar os GGUFs e executar os testes](../../docs/SPRINTS.md#sprint-63--grade-causal-no-qwen3-vulkan)

| Arquivo | SHA-256 |
| --- | --- |
| `build/sprint62/ramvex-vulkan` | `2a861962726e9cd8957f61879ce0892ab0216da7556872690d99560c01137667` |
| `build/sprint63/ramvex-vulkan-trial` | `b3b327e06f1a47ff90d11f8f1d3e398a9eb8250722a9e6459b7bca04c84e8e58` |
| `build/sprint63/ramvex-vulkan` | `2f1f200b16010d7d407b4c22cb0e8efff7abf3c0fdf1b2adb57e7e9f9d752c6c` |
| `causal-grid.gguf` | `1469a0bcabd6750937b22c98c3c459e7317f24ee9e8c8e60f875fa1f62b0910b` |
| `causal-grid-long.gguf` | `2ff646f2e00b2b6f16eb4798c5ed8597453493a98a8681000d3094b6dd4f532a` |

```bash
base=build/sprint63
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$base/$1" \
    --baseline build/sprint62/ramvex-vulkan --candidate "$base/$2" \
    --baseline-backend vulkan-only --candidate-backend vulkan-only \
    --prefix-length "$3" --repetitions "$4"
}
measure causal-grid.gguf ramvex-vulkan-trial 64 15 >"$base/prefill-64-1.csv"
measure causal-grid.gguf ramvex-vulkan-trial 512 15 >"$base/prefill-512-1.csv"
measure causal-grid.gguf ramvex-vulkan-trial 512 15 >"$base/prefill-512-2.csv"
measure causal-grid.gguf ramvex-vulkan-trial 64 15 >"$base/prefill-64-2.csv"
measure causal-grid-long.gguf ramvex-vulkan-trial 1024 10 >"$base/pilot-1024.csv"
measure causal-grid-long.gguf ramvex-vulkan-trial 3072 10 >"$base/pilot-3072.csv"
measure causal-grid-long.gguf ramvex-vulkan 3072 10 >"$base/final-3072.csv"
measure causal-grid-long.gguf ramvex-vulkan 1024 10 >"$base/final-1024.csv"
```

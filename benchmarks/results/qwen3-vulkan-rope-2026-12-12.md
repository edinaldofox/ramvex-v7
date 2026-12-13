# Reuso dos coeficientes de RoPE no Vulkan

No GGUF sintético misto de oito camadas, 16 cabeças Q, quatro cabeças K/V e 128 dimensões por cabeça, a tabela de RoPE reduziu o prefill mediano de **105,958 para 101,291 ms** na Radeon integrada. Com 32 IDs de prompt, a primeira resposta passou de **145,865 para 138,881 ms**. O decode de 11 IDs variou de 41,962 para 41,866 ms. O prefill favoreceu a tabela nas duas séries finais.

| Modo | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | Decode, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| AVX2, uma thread | 0,005 / 0,008 | 363,962 / 378,074 | 364,886 / 379,295 | 326,931 / 367,215 | 694,196 / 746,510 |
| Vulkan, fórmula em cada cabeça | 37,586 / 49,300 | 105,958 / 116,268 | 145,865 / 157,063 | 41,962 / 46,864 | 190,398 / 198,531 |
| Vulkan, tabela por posição | 36,362 / 46,463 | 101,291 / 113,881 | 138,881 / 153,915 | 41,866 / 46,080 | 183,973 / 197,087 |

| Dimensões por cabeça | Código medido | Embedding, mediana / p95 (µs) | Normalizações com RoPE, mediana / p95 (µs) | Soma, mediana / p95 (µs) |
| ---: | --- | ---: | ---: | ---: |
| 66 | Fórmula em cada cabeça | 2,96 / 5,00 | 32,92 / 44,24 | 35,96 / 48,76 |
| 66 | Tabela preliminar | 3,04 / 3,84 | 37,36 / 56,16 | 40,24 / 60,48 |
| 128 | Fórmula em cada cabeça | 3,40 / 3,48 | 109,16 / 122,64 | 112,64 / 125,96 |
| 128 | Tabela final | 3,64 / 5,04 | 109,84 / 125,44 | 113,46 / 129,20 |

Os timestamps cercam cada despacho do embedding e das normalizações com RoPE no comando de decode. A coleta após a fence converte os ticks por `timestampPeriod` e considera `timestampValidBits`. Cada processo fornece a mediana dos 11 passos após o primeiro ID. São 20 processos por modo e dimensão, após quatro aquecimentos. O p95 usa o posto 19. O somatório cobre nove despachos por token no caso de 66 dimensões e 17 no de 128 em ambas as versões. A medição isolada mostrou aumento no trecho instrumentado, mesmo com a redução observada no prefill completo do modelo misto. [Timestamps Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdWriteTimestamp.html) · [Amostras do dispositivo](qwen3-vulkan-rope-gpu-2026-12-12.csv)

O teste de ponta a ponta roda sem instrumentação e usa um prefixo formado pela repetição de `5 7 11 13 17`, truncado no comprimento escolhido, seguido de 12 IDs de saída. O p95 da tabela usa o posto 29 de 30, com duas séries finais de 15 amostras por modo e quatro aquecimentos por série. As medições preliminares usaram duas séries de 20 por forma e modo. A execução embaralha os modos com semente 40. O prefill e a preparação vêm dos temporizadores da CLI. A primeira resposta inclui a criação do processo, e o decode mede da leitura do primeiro ID à leitura do último. O total soma os dois intervalos por execução. Os três modos produziram os mesmos IDs nas 330 amostras do CSV. [Amostras de geração](qwen3-vulkan-rope-2026-12-12.csv)

A versão final usa a tabela a partir de 128 dimensões por cabeça, com pelo menos quatro camadas e espaço alinhado no vetor de logits. No caso de 66 dimensões, a versão preliminar aumentou o trecho medido de 35,96 para 40,24 µs. Todos os resultados são de GGUFs sintéticos. O modelo misto usa pesos FP32 nas normalizações e projeções F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K e Q6_K. [Validação no Compose](../../docs/SPRINTS.md#sprint-65--reuso-dos-coeficientes-de-rope-no-vulkan)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. Os processos foram fixados na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 416 leituras durante o benchmark final de geração em intervalos de aproximadamente 100 ms. A Radeon variou de 71 a 84 °C e de 200 a 2.000 MHz. O `k10temp` variou de 84,875 a 89,625 °C.

| Arquivo | SHA-256 |
| --- | --- |
| `build/sprint64/ramvex-vulkan` | `8f3eb586c0c499361c960706ec230fd52d7a99186b1f7567be3fc45c2b0f0ace` |
| `build/sprint65/ramvex-vulkan-trial64` | `c76fd3fbcea2d49632906293c99dbf2d0513b6f3df84ee68dcf0a2286c231d12` |
| `build/sprint65/ramvex-vulkan` | `27244158d49de2573996de51ce9047c8e973622151f6d255e5ba90077c7ea870` |
| `rope-exact-66.gguf` | `a0d78f8fd83a79f51fdf2b1256ade838bd074b3c7a70e1dc589a9fc3b6833351` |
| `rope-deep-mixed.gguf` | `025ce4128aec762fceb7e3a24a0ad131ce304e8246e9b7fa36242df5f9f492b5` |

A árvore estava baseada em `c277626` com alterações locais até a Sprint 65. O GGUF preliminar de 66 dimensões tem 354.848 bytes e o modelo misto tem 16.121.376 bytes. [Gerador do modelo misto](../../docs/SPRINTS.md#sprint-65--reuso-dos-coeficientes-de-rope-no-vulkan)

```bash
base=build/sprint65
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$base/$1" \
    --baseline build/sprint64/ramvex-vulkan --candidate "$base/$2" \
    --baseline-backend vulkan-only --candidate-backend vulkan-only \
    --prefix-length "$3" --repetitions "$4"
}
measure rope-exact-66.gguf ramvex-vulkan-trial64 4 20 >"$base/head66-1.csv"
measure rope-deep-mixed.gguf ramvex-vulkan-trial64 32 20 >"$base/head128-1.csv"
measure rope-deep-mixed.gguf ramvex-vulkan-trial64 32 20 >"$base/head128-2.csv"
measure rope-exact-66.gguf ramvex-vulkan-trial64 4 20 >"$base/head66-2.csv"
measure rope-deep-mixed.gguf ramvex-vulkan 32 15 >"$base/final-head128-1.csv"
measure rope-deep-mixed.gguf ramvex-vulkan 32 15 >"$base/final-head128-2.csv"
```

Para recriar o GGUF preliminar, invoque `Fixture` com `mixed=False, width=24, hidden=33, depth=4, vocab=66, head_dim=66`. A instrumentação da versão final foi preparada na árvore de trabalho local.

```bash
cc -shared -fPIC -O2 -Wall -Wextra -Werror -o "$base/rope-timestamps.so" \
  "$base/rope-timestamps.c" -lvulkan -ldl
python3 -B "$base/measure-rope-final.py" >"$base/rope-gpu-final.csv"
```

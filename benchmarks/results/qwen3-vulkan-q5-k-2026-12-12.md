# Projeções Q5_K do Qwen3 em Vulkan

Na Radeon integrada, executar a FFN da última camada em Q5_K no Vulkan reduziu a mediana dos 11 IDs seguintes de **171,315 para 95,046 ms** na largura 768 e de **448,869 para 238,530 ms** na largura 2.048. O tempo até o primeiro ID caiu **12,5% e 20,2%**, respectivamente. Na versão anterior, as três matrizes Q5_K da FFN rodavam na CPU. As duas versões usaram Vulkan para o vocabulário e a projeção de saída da atenção em Q6_K. [Amostras brutas](qwen3-vulkan-q5-k-2026-12-12.csv)

| Largura | Caminho | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 768 | Vulkan + AVX2, Sprint 47 | 33,367 / 37,572 | 20,617 / 24,512 | 55,600 / 60,218 | 171,315 / 176,988 |
| 768 | Vulkan + AVX2, Sprint 48 | 33,134 / 38,798 | 13,758 / 16,612 | 48,648 / 54,397 | 95,046 / 98,811 |
| 768 | CPU AVX2, Sprint 48 | 0,005 / 0,007 | 19,892 / 23,386 | 20,855 / 24,644 | 162,843 / 170,296 |
| 2.048 | Vulkan + AVX2, Sprint 47 | 33,521 / 37,730 | 54,067 / 59,825 | 90,838 / 96,737 | 448,869 / 475,037 |
| 2.048 | Vulkan + AVX2, Sprint 48 | 34,072 / 40,584 | 35,630 / 41,565 | 72,501 / 78,568 | 238,530 / 246,933 |
| 2.048 | CPU AVX2, Sprint 48 | 0,005 / 0,007 | 53,074 / 59,742 | 54,207 / 60,701 | 434,160 / 448,191 |

A CPU teve a menor mediana até o primeiro ID nas duas larguras. O modo CPU AVX2 usa o kernel escalar nas matrizes Q5_K. No controle com as projeções Vulkan em Q6_K e largura 2.048, a mediana do primeiro ID variou de 55,992 para 55,573 ms e a dos 11 IDs seguintes de 154,570 para 154,872 ms.

As duas séries Q5_K tiveram 20 amostras por caminho e largura, com quatro aquecimentos. A segunda inverteu a ordem das larguras. A semente 40 definiu a ordem pseudoaleatória dos caminhos. O p95 da tabela é a observação de posto 38 de 40. O controle Q6_K usou 20 amostras por caminho depois de quatro aquecimentos. As 300 amostras usaram uma thread de inferência, processaram `5 7 11 13` e preservaram os 12 IDs dentro de cada modelo. O primeiro ID inclui a abertura do processo. A geração após esse ID inclui a inicialização adiada de `attn_output`.

## Validação

O shader leu os blocos Q5_K de 176 bytes e recompôs o quinto bit junto aos quatro bits baixos. Os testes cobriram o primeiro e o último grupos do bloco, uma matriz de origem desalinhada, duas posições no lote e rejeição de escala inválida. Na sessão Q5_K, 105 logits foram comparados à CPU, com erro absoluto máximo de `4,2e-5` e cache K/V idêntico com o mesmo kernel de CPU. O GGUF com todas as projeções elegíveis em Q5_K gerou os mesmos 12 IDs em CPU, no fallback da Sprint 47, no Vulkan da Sprint 48 e no Compose. [Layout GGML de Q5_K](https://github.com/ggml-org/ggml/blob/master/src/ggml-common.h) · [Contrato do kernel](../../src/compute/gpu/kernels/README.md#matriz-vetor-q4_k-q5_k-e-q6_k)

Na largura 2.048 com FFN Q5_K, o breakpoint em `vkQueueSubmit` registrou 23 chamadas na Sprint 47 e 47 na Sprint 48. As 24 adicionais correspondem a um despacho de gate/up e um de down por ID. Os IDs coincidiram entre as duas execuções.

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A afinidade usou a CPU lógica 2 com governador `performance`. O `k10temp` marcou 88,625 °C, 90,250 °C e 90,500 °C na primeira série, e 90,500 °C, 90,625 °C e 90,500 °C na segunda. O controle Q6_K começou a 84,250 °C e terminou a 90,750 °C. Os clocks instantâneos ficaram sem registro. A validação com checkpoints treinados do Qwen3 e com a GTX 1650 no WSL segue pendente.

Os GGUFs com FFN Q5_K têm dimensão interna 1.024 e SHA-256 `669f7965fd0ca6168903d197f0aee79fb2e4b4d2c7d5870e66446e4ede2c4962` (768) e `eeae038efdce20533aabbd11bd32b05a2fd14ec960bcf689dfb68855cfa8ed26` (2.048). O GGUF de validação `qwen3-q5.gguf` tem SHA-256 `cb11df1e48726cebbed65ee53a683dfc5a80551adb8e8955f1336cf100afdbde`. O controle Q6_K tem SHA-256 `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f`. Os binários `ramvex-vulkan` das Sprints 47 e 48 têm SHA-256 `e80a568eab7205bc9e1ae058b36dff3f9cfc0652d9c20e3cce8fc5444e0fe6aa` e `d9c2c130c4e4d2d6eab31c8fb5bc89027654f46d7ecbe5716c7ded326292d853`. A árvore de trabalho estava baseada em `2c69c77`. [Geração do GGUF de controle](qwen3-attn-output-2026-12-12.md#reprodução)

```bash
PYTHONPATH=tests python3 -B - <<'PY'
from pathlib import Path
from check_qwen3 import Fixture, Q5_K, Q6_K

folder = Path("build/sprint48/fixtures")
folder.mkdir(parents=True, exist_ok=True)
for width in (768, 2048):
    Fixture(folder / f"qwen3-ffn-q5-{width}.gguf", mixed=True, output_dtype=Q6_K,
            width=width, hidden=1024, last_ffn_dtypes=(Q5_K,) * 3, last_attn_out_dtype=Q6_K)
Fixture(folder / "qwen3-q5.gguf", mixed=True, output_dtype=Q5_K, width=768,
        last_ffn_dtypes=(Q5_K,) * 3, last_attn_out_dtype=Q5_K)
PY

for order in "768 2048" "2048 768"; do
  for width in $order; do
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint48/fixtures/qwen3-ffn-q5-$width.gguf" \
      --baseline build/sprint47-default/ramvex-vulkan --candidate build/sprint48/ramvex-vulkan \
      --prefix-length 4 --repetitions 20
  done
done
taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
  build/sprint40/fixtures/qwen3-attn-q6-2048.gguf \
  --baseline build/sprint47-default/ramvex-vulkan --candidate build/sprint48/ramvex-vulkan \
  --prefix-length 4 --repetitions 20
```

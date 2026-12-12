# Envio de gate e up antes da primeira espera no Qwen3

O experimento enviou `ffn_gate` e `ffn_up` à mesma fila Vulkan antes de esperar pelos dois resultados. A sonda confirmou a ordem e os 12 IDs de referência. A mediana para os 11 IDs seguintes subiu de **95,037 para 95,197 ms** na largura 768 e de **238,840 para 239,532 ms** na largura 2.048. O efeito no primeiro ID variou entre séries. O caminho padrão continua intercalando cada submissão com sua coleta. A implementação testada está disponível como patch. [Patch do experimento](../projection/experiments/qwen3-gate-up.patch) · [Amostras brutas](qwen3-vulkan-gate-up-2026-12-12.csv)

| Largura | Caminho | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 768 | Vulkan + AVX2, padrão | 33,114 / 39,079 | 13,818 / 16,212 | 48,111 / 53,932 | 95,037 / 98,089 |
| 768 | Vulkan + AVX2, experimento | 33,670 / 39,491 | 14,026 / 15,981 | 49,091 / 54,105 | 95,197 / 101,020 |
| 768 | CPU AVX2 | 0,005 / 0,006 | 12,867 / 14,537 | 13,741 / 15,456 | 85,961 / 88,749 |
| 2.048 | Vulkan + AVX2, padrão | 35,695 / 40,819 | 36,031 / 41,469 | 72,625 / 78,273 | 238,840 / 252,460 |
| 2.048 | Vulkan + AVX2, experimento | 34,048 / 42,573 | 36,075 / 40,821 | 71,524 / 80,447 | 239,532 / 250,950 |
| 2.048 | CPU AVX2 | 0,005 / 0,006 | 35,244 / 38,243 | 36,172 / 39,126 | 229,496 / 240,632 |

Foram duas séries com 20 amostras por caminho e largura, após quatro aquecimentos. A primeira série começou na largura 768 e a segunda na 2.048. O benchmark embaralhou os caminhos com a semente 40. O p95 da tabela é a observação de posto 38 de 40. As 240 amostras usaram uma thread de inferência na CPU lógica 2, processaram `5 7 11 13` e geraram a mesma sequência de 12 IDs dentro de cada largura. O tempo até o primeiro ID inclui a abertura do processo. O trecho após o primeiro ID inclui a inicialização adiada de `attn_output`.

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. O governador era `performance`. O sensor `k10temp` marcou 83,875 °C, 90,250 °C e 90,750 °C antes, entre as larguras e depois da série 1. Na série 2 marcou 90,750 °C, 90,875 °C e 90,250 °C. Os clocks instantâneos ficaram sem registro. Checkpoints treinados do Qwen3 e a GTX 1650 no WSL seguem pendentes.

## Validação

Na largura 2.048, breakpoints em `vkQueueSubmit` e `vkWaitForFences` registraram 59 submissões e 59 esperas em cada versão. No primeiro token, as quatro primeiras chamadas passaram de `submit, wait, submit, wait` para `submit, submit, wait, wait`. Cada projeção manteve seus mapas e sua fence. A validação de sincronização no Compose passou também com timeout em cada uma das duas projeções. [Ordem de submissão Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkQueueSubmit.html) · [Espera de fences](https://docs.vulkan.org/refpages/latest/refpages/source/vkWaitForFences.html)

O GDB também retornou `(int)-2` na segunda chamada de `vkQueueSubmit`. O Qwen3 coletou gate, refez up na CPU e preservou os IDs. Com `(int)-4` na primeira chamada de `vkWaitForFences`, as duas projeções já tinham sido submetidas. A sessão terminou na CPU, preservou os IDs e deixou o trabalho pendente para o encerramento do contexto.

## Reprodução

Os GGUFs sintéticos têm dimensão interna 1.024, com gate Q4_K e up, down, atenção de saída e vocabulário Q6_K nas projeções avaliadas. Os SHA-256 são `72b81e4a54a5afd6dc054e2ce9c0a8514d8d1a644606f262606276274d413667` (768) e `9ed6e7da2eef0af8fe610d426bb2dad4457791796e9763c64b7de3ed3922085c` (2.048). Os binários `ramvex-vulkan` têm SHA-256 `e80a568eab7205bc9e1ae058b36dff3f9cfc0652d9c20e3cce8fc5444e0fe6aa` (padrão) e `82df755d42231d01c5b6ea7c6a0d09c24ffc97043ed23c0086843dede1276f50` (experimento). A árvore de trabalho estava baseada em `2c69c77`.

```bash
make -s -j4 BUILD_DIR=build/sprint47-default 'NASM=nasm -w+error' vulkan
scratch=$(mktemp -d)
cp -a Makefile include src tests benchmarks "$scratch/"
git -C "$scratch" apply "$PWD/benchmarks/projection/experiments/qwen3-gate-up.patch"
make -s -j4 -C "$scratch" 'NASM=nasm -w+error' vulkan

PYTHONPATH=tests python3 -B - <<'PY'
from pathlib import Path
from check_qwen3 import Fixture, Q4_K, Q6_K

folder = Path("build/sprint47/fixtures")
folder.mkdir(parents=True, exist_ok=True)
for width in (768, 2048):
    Fixture(folder / f"qwen3-gate-q4-up-q6-{width}.gguf", mixed=True, output_dtype=Q6_K,
            width=width, hidden=1024, last_ffn_dtypes=(Q4_K, Q6_K, Q6_K), last_attn_out_dtype=Q6_K)
PY

for order in "768 2048" "2048 768"; do
  for width in $order; do
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint47/fixtures/qwen3-gate-q4-up-q6-$width.gguf" \
      --baseline build/sprint47-default/ramvex-vulkan --candidate "$scratch/build/ramvex-vulkan" \
      --prefix-length 4 --repetitions 20
  done
done
```

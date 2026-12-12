# Área de pontuações limitada no Qwen3 Vulkan

Com a faixa de armazenamento reduzida a 4.095 bytes, o Qwen3 sintético F32 processou 132 posições. O buffer de trabalho passou de **4.844 para 3.756 bytes** e as pontuações, de **2.112 para 1.024 bytes**. A Sprint 58 rejeitou o mesmo caso com `-ENOSPC`. Na Sprint 59, os 12 IDs gerados coincidiram com os da execução integral sem o limite injetado e com a CPU. [Amostras de latência e hashes dos IDs](qwen3-vulkan-score-tiles-2026-12-12.csv)

| GGUF e caminho | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| --- | ---: | ---: | ---: |
| F32, limite nativo | 65,935 / 85,995 | 4,553 / 4,828 | 70,488 / 91,283 |
| F32, limite de 4.095 bytes | 99,957 / 124,756 | 9,734 / 10,381 | 109,735 / 135,137 |
| F32, CPU AVX2 | 6,943 / 10,591 | 1,431 / 2,557 | 8,361 / 13,154 |
| BF16 768, Sprint 58 | 46,655 / 69,798 | 20,770 / 28,335 | 69,145 / 95,346 |
| BF16 768, Sprint 59 | 44,859 / 60,780 | 26,366 / 39,130 | 69,278 / 105,452 |
| BF16 2.048, Sprint 58 | 54,339 / 66,757 | 49,242 / 62,396 | 104,517 / 127,858 |
| BF16 2.048, Sprint 59 | 55,356 / 63,096 | 44,490 / 60,812 | 100,758 / 116,355 |

O F32 usa largura 96, 121 IDs de prompt e 12 IDs de saída. A mesma versão Vulkan usa o limite nativo ou o limite reduzido. Nesse segundo caso, o cache K/V de cada camada usa faixas de 31, 31, 31, 31 e oito posições, e matrizes de pesos também são subdivididas. Os tempos medem o efeito combinado dessas condições. As medianas internas de prefill foram 29,582 e 61,900 ms. O primeiro ID e o total incluem a execução do programa que ativa a biblioteca de teste.

Os GGUFs BF16 usam os limites nativos, quatro IDs de prompt e 12 de saída. Cada caso usa 20 amostras por caminho, após quatro aquecimentos. A semente 40 define a ordem dos caminhos, e o p95 é a amostra de posto 19. Os 12 IDs coincidiram entre os caminhos em todas as 180 amostras. A suíte funcional comparou também os logits e o cache K/V, incluindo um caso de duas etapas de atenção na mesma faixa K/V. [Validação da Sprint 59](../../docs/SPRINTS.md#sprint-59--atenção-do-qwen3-com-pontuações-limitadas)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. O benchmark usou uma thread na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 227 leituras a cada 100 ms. A Radeon variou de 70 a 80 °C e de 200 a 2.000 MHz. O `k10temp` variou de 84,875 a 90,125 °C.

A árvore estava baseada em `2c69c77` com alterações locais. O `ramvex-vulkan` da Sprint 58 tinha SHA-256 `5a6a9f465396cb24738bf231a9d0b9eb343590534d61b7ebb8b65da8c205c117`. O da Sprint 59 tinha `3f016ad0edfe2d4ebd24236ddd4bbdeb1862c0330a22e1cafcbcf57b7966c4cf`. O GGUF F32 tinha `0cda0b73756caacef3dfe8fd3f96d00f4e189d97669de16a4296e03dcb35c91c`. As formas e os hashes dos GGUFs BF16 constam no [benchmark da Sprint 54](qwen3-vulkan-only-2026-12-12.md#reprodução).

```bash
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

Fixture(Path('build/sprint59/benchmark-tile.gguf'), mixed=False, width=96, hidden=129, context=160)
PY
cat >build/sprint59/ramvex-vulkan-tiled <<'SH'
#!/bin/sh
exec env LD_PRELOAD="$PWD/build/sprint59/vulkan_weight_cache.so" "$PWD/build/sprint59/ramvex-vulkan" "$@"
SH
chmod +x build/sprint59/ramvex-vulkan-tiled
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline "$2" --candidate "$3" --baseline-backend vulkan-only \
    --candidate-backend vulkan-only --prefix-length "$4" --repetitions 20
}
current=build/sprint59/ramvex-vulkan
previous=build/sprint58/ramvex-vulkan
measure build/sprint59/benchmark-tile.gguf "$current" build/sprint59/ramvex-vulkan-tiled 121
measure build/sprint51/fixtures/qwen3-bf16-768.gguf "$previous" "$current" 4
measure build/sprint50/fixtures/qwen3-bf16-2048.gguf "$previous" "$current" 4
```

# Cache K/V do Qwen3 em grupos de camadas

Na Radeon integrada, a mediana dos 11 IDs após o primeiro passou de **10,522 para 10,671 ms** ao repartir o cache K/V em dois buffers. O p95 passou de 11,342 para 13,819 ms em 20 amostras por caminho. O teste usa um GGUF F32 sintético de nove camadas com 80 IDs de prompt mais 12 de saída. A CPU AVX2 teve mediana de 1,841 ms no decode desse GGUF pequeno. [Amostras de latência e hashes dos IDs](qwen3-vulkan-kv-groups-2026-12-12.csv)

| GGUF e caminho | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| --- | ---: | ---: | ---: |
| F32, um grupo | 88,368 / 99,164 | 10,522 / 11,342 | 99,575 / 109,859 |
| F32, dois grupos | 90,122 / 103,478 | 10,671 / 13,819 | 102,643 / 114,802 |
| F32, CPU AVX2 | 7,775 / 8,822 | 1,841 / 2,546 | 9,617 / 11,314 |
| BF16 768, Sprint 56 | 40,404 / 45,836 | 20,436 / 32,592 | 62,083 / 76,388 |
| BF16 768, Sprint 57 | 40,634 / 49,986 | 18,364 / 37,367 | 64,970 / 78,387 |
| BF16 2.048, Sprint 56 | 54,714 / 71,514 | 43,577 / 59,925 | 103,891 / 128,121 |
| BF16 2.048, Sprint 57 | 52,871 / 75,276 | 43,880 / 73,301 | 99,742 / 137,626 |

O caso F32 reserva 91 posições e 104.832 bytes de K/V. O mesmo binário foi executado com o limite nativo e com uma biblioteca de teste que informa uma faixa de 96 KiB. Nesse segundo caso o cache ocupa dois buffers, com oito camadas no primeiro e uma no segundo. O GGUF tem 73.136 bytes e seus pesos cabem em uma faixa nos dois caminhos. O primeiro ID e o total incluem a execução do programa que ativa a biblioteca de teste. O decode é medido entre a leitura do primeiro e a do último ID. A mediana do tempo de preparação passou de 31,901 para 31,888 ms no F32.

O comparativo com GGUFs BF16 mede os limites nativos, com quatro IDs de prompt e 12 de saída. Cada conjunto teve 20 amostras por caminho após quatro aquecimentos. A semente 40 definiu a ordem dos caminhos. O p95 é a amostra de posto 19. Os 12 IDs foram idênticos entre os caminhos em todas as 180 amostras. A validação funcional com limites de 4.095 bytes verificou o contexto, os componentes K/V e a limpeza após falha de alocação. [Testes da Sprint 57](../../docs/SPRINTS.md#sprint-57--cache-kv-do-qwen3-em-grupos-de-camadas)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. O benchmark usou uma thread na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 223 leituras a cada 100 ms. A Radeon variou de 67 a 79 °C e de 200 a 2.000 MHz. O `k10temp` variou de 79,500 a 89,500 °C.

A árvore estava baseada em `2c69c77` com alterações locais. O `ramvex-vulkan` da Sprint 56 tinha SHA-256 `d226ab9d67c94c7056165f9840fc3a4743427551b90a1b41c233aa552a2cea16`. O da Sprint 57 tinha `6dce3999d0e2299c40cd91e8db2e5b5f6a0d75ed6a0fb1e2ffb208b92b4e0ee8`. As formas e os hashes dos dois GGUFs BF16 constam no [benchmark da Sprint 54](qwen3-vulkan-only-2026-12-12.md#reprodução).

```bash
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

Fixture(Path('build/sprint57/benchmark-cache.gguf'), mixed=False, hidden=17, depth=9, context=128)
PY
nasm -f elf64 -I include/ -DSTORAGE_RANGE=98304 \
  -o build/sprint57/benchmark-cap.o tests/fixtures/vulkan_weight_limits.asm
ld -shared -z noexecstack -o build/sprint57/benchmark-cap.so build/sprint57/benchmark-cap.o
cat >build/sprint57/ramvex-vulkan-grouped <<'SH'
#!/bin/sh
exec env LD_PRELOAD="$PWD/build/sprint57/benchmark-cap.so" "$PWD/build/sprint57/ramvex-vulkan" "$@"
SH
chmod +x build/sprint57/ramvex-vulkan-grouped
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline "$2" --candidate "$3" --baseline-backend vulkan-only \
    --candidate-backend vulkan-only --prefix-length "$4" --repetitions 20
}
current=build/sprint57/ramvex-vulkan
previous=build/sprint56/ramvex-vulkan
measure build/sprint57/benchmark-cache.gguf "$current" build/sprint57/ramvex-vulkan-grouped 80
measure build/sprint51/fixtures/qwen3-bf16-768.gguf "$previous" "$current" 4
measure build/sprint50/fixtures/qwen3-bf16-2048.gguf "$previous" "$current" 4
```

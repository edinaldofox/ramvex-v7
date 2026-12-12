# Cache K/V do Qwen3 repartido por posições

Na Radeon integrada, passar de uma para duas faixas de K/V por camada elevou a mediana dos 11 IDs seguintes ao primeiro de **3,788 para 4,121 ms**. O p95 foi de 5,559 para 5,833 ms. O teste usa um GGUF F32 sintético de duas camadas, com 200 IDs de prompt e 12 de saída. Nesse GGUF pequeno, a CPU AVX2 teve mediana de 0,933 ms para os mesmos 11 IDs. [Amostras de latência e hashes dos IDs](qwen3-vulkan-kv-pages-2026-12-12.csv)

| GGUF e caminho | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| --- | ---: | ---: | ---: |
| F32, uma faixa | 73,725 / 84,168 | 3,788 / 5,559 | 78,375 / 87,885 |
| F32, duas faixas | 77,452 / 103,785 | 4,121 / 5,833 | 81,932 / 108,070 |
| F32, CPU AVX2 | 6,048 / 7,443 | 0,933 / 1,306 | 6,995 / 8,701 |
| BF16 768, Sprint 57 | 43,104 / 55,815 | 21,533 / 35,582 | 70,542 / 77,570 |
| BF16 768, Sprint 58 | 43,017 / 47,309 | 20,857 / 34,456 | 65,522 / 72,788 |
| BF16 2.048, Sprint 57 | 58,647 / 75,797 | 45,335 / 60,567 | 110,833 / 136,896 |
| BF16 2.048, Sprint 58 | 63,729 / 74,432 | 44,837 / 61,216 | 113,661 / 122,323 |

O caso F32 reserva 211 posições, com 128 bytes de K/V por posição em cada camada. A biblioteca de teste anuncia uma faixa de 24 KiB e força a divisão em 192 e 19 posições. O mesmo binário executa com o limite nativo. O GGUF tem 17.584 bytes e os pesos cabem em uma faixa nos dois caminhos. O primeiro ID e o total incluem a execução do programa que ativa a biblioteca de teste. O decode é cronometrado entre a leitura do primeiro e a do último ID. As medianas internas de preparação foram 30,948 e 31,108 ms. As de prefill foram 39,217 e 42,373 ms.

O comparativo BF16 usa os limites nativos, com quatro IDs de prompt. Cada caso teve 20 amostras por caminho após quatro aquecimentos. A semente 40 definiu a ordem dos caminhos e o p95 corresponde ao posto 19. Os 12 IDs coincidiram em todas as 180 amostras. A suíte funcional também comparou três faixas de uma camada e verificou o encerramento após falhas. [Validação da Sprint 58](../../docs/SPRINTS.md#sprint-58--cache-kv-do-qwen3-repartido-por-posições)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. O benchmark usou uma thread na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 219 leituras a cada 100 ms. A Radeon variou de 70 a 80 °C e de 200 a 2.000 MHz. O sensor `k10temp` variou de 83,125 a 89,875 °C.

A árvore estava baseada em `2c69c77` com alterações locais. O `ramvex-vulkan` da Sprint 57 tinha SHA-256 `6dce3999d0e2299c40cd91e8db2e5b5f6a0d75ed6a0fb1e2ffb208b92b4e0ee8`. O da Sprint 58 tinha `5a6a9f465396cb24738bf231a9d0b9eb343590534d61b7ebb8b65da8c205c117`. O GGUF F32 tinha `900a993eb600de3dd033392ca9264fb75cc593bc073101cb0ba5121f14ff2ed7`. As formas e os hashes dos GGUFs BF16 constam no [benchmark da Sprint 54](qwen3-vulkan-only-2026-12-12.md#reprodução).

```bash
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

Fixture(Path('build/sprint58/benchmark-pages.gguf'), mixed=False, hidden=17, context=256)
PY
nasm -f elf64 -I include/ -DSTORAGE_RANGE=24576 \
  -o build/sprint58/benchmark-cap.o tests/fixtures/vulkan_weight_limits.asm
ld -shared -z noexecstack -o build/sprint58/benchmark-cap.so build/sprint58/benchmark-cap.o
cat >build/sprint58/ramvex-vulkan-paged <<'SH'
#!/bin/sh
exec env LD_PRELOAD="$PWD/build/sprint58/benchmark-cap.so" "$PWD/build/sprint58/ramvex-vulkan" "$@"
SH
chmod +x build/sprint58/ramvex-vulkan-paged
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline "$2" --candidate "$3" --baseline-backend vulkan-only \
    --candidate-backend vulkan-only --prefix-length "$4" --repetitions 20
}
current=build/sprint58/ramvex-vulkan
previous=build/sprint57/ramvex-vulkan
measure build/sprint58/benchmark-pages.gguf "$current" build/sprint58/ramvex-vulkan-paged 200
measure build/sprint51/fixtures/qwen3-bf16-768.gguf "$previous" "$current" 4
measure build/sprint50/fixtures/qwen3-bf16-2048.gguf "$previous" "$current" 4
```

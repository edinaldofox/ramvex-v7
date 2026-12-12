# Projeção de saída da atenção do Qwen3 em Vulkan

No Ryzen 7 5825U com Radeon integrada, mover `attn_output.weight` da última camada para Vulkan reduziu a mediana dos 11 passos de decode seguintes de **210,048 ms para 198,945 ms** no GGUF sintético de largura 2.048. Na largura 768, a mediana passou de 82,892 ms para 85,900 ms. A primeira implementação, que abria o contexto antes do prompt, acrescentava custo até o primeiro ID. A versão medida abaixo adia a abertura quando outra projeção já está ativa em Vulkan.

| Largura | Backend | Primeiro ID, mediana / p95 (ms) | Decode, mediana / p95 (ms) |
| ---: | --- | ---: | ---: |
| 768 | Vulkan, Sprint 39 | 71,059 / 74,725 | 82,892 / 88,359 |
| 768 | Vulkan, Sprint 40 | 71,979 / 76,437 | 85,900 / 92,098 |
| 768 | CPU AVX2 | 12,585 / 13,520 | 48,598 / 52,189 |
| 2.048 | Vulkan, Sprint 39 | 109,182 / 114,514 | 210,048 / 217,941 |
| 2.048 | Vulkan, Sprint 40 | 107,562 / 111,517 | 198,945 / 217,047 |
| 2.048 | CPU AVX2 | 32,703 / 37,002 | 131,921 / 138,995 |

As matrizes `attn_output.weight` têm 512 colunas, com 768 ou 2.048 linhas e pesos Q6_K. Cada execução processou o prompt `5 7 11 13 17` e emitiu 12 IDs, conferidos integralmente nas 120 amostras. Foram quatro aquecimentos e 20 repetições por caso, com ordem embaralhada pela semente 40. O p95 é a observação de posto 19. O cronômetro externo mede o tempo de parede desde a criação do processo até a leitura do primeiro ID e o intervalo entre esse ID e o último. Esse intervalo inclui a abertura adiada de `attn_output` na Sprint 40. Os tempos internos de abertura, preparação e prefill também constam no CSV. [Amostras brutas](qwen3-attn-output-2026-12-12.csv)

O host executou com afinidade na CPU lógica 2 e governador `performance`. A máquina usou Linux `7.0.0-44-generic`, Mesa 25.2.8, RADV RENOIR e loader Vulkan 1.3.275. A frequência máxima anunciada era 4,548 GHz. As leituras `k10temp` foram 77,5 °C antes da medição, 88,9 °C entre as séries e 90,1 °C ao fim. NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A revisão base era `2c69c77` com alterações locais. Binários `ramvex-vulkan` com SHA-256 `cabc9997cd3d36f202d352b7251f1d3eb472180b68acbe8fdc80840d7b119658` na Sprint 39 e `3d9f4bd2b6fd90b8fd50cb669160fcecb22d6cd43175b5ad5f808e1827574c17` na Sprint 40.

## Reprodução

```bash
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture, Q6_K

directory = Path('build/sprint40/fixtures')
directory.mkdir(parents=True, exist_ok=True)
for width in (768, 2048):
    Fixture(directory / f'qwen3-attn-q6-{width}.gguf', mixed=True, output_dtype=Q6_K, width=width,
            last_ffn_dtypes=(Q6_K,) * 3, last_attn_out_dtype=Q6_K)
PY
for width in 768 2048; do
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
    "build/sprint40/fixtures/qwen3-attn-q6-$width.gguf" \
    --baseline build/sprint39/ramvex-vulkan --candidate build/sprint40/ramvex-vulkan --repetitions 20
done
```

Os GGUFs de largura 768 e 2.048 tiveram SHA-256 `9603238739eddcbaffa20af33a4c9588e7a1204438160659e5db865406b87908` e `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f`. Os resultados cobrem os GGUFs sintéticos na Radeon integrada. Checkpoints treinados e a GTX 1650 no WSL seguem pendentes.

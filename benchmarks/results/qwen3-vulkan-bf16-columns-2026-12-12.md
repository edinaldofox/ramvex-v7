# Pesos BF16 por colunas no Vulkan

Na Radeon integrada, a FFN BF16 de largura 2.048 completou os 11 IDs seguintes em **252,554 ms** na mediana, ante **283,454 ms** com o Vulkan da Sprint 50. A redução foi de **10,9%**, com melhora nas duas séries. O p95 do decode caiu de 356,489 para 310,609 ms. O primeiro ID teve mediana de 80,097 ms no novo Vulkan e 75,855 ms no modo automático da Sprint 50, que calcula as matrizes BF16 na CPU. A seleção automática continua usando a CPU para BF16. [Amostras de latência](qwen3-vulkan-bf16-columns-2026-12-12.csv) · [Amostras de clocks e temperatura](qwen3-vulkan-bf16-clocks-2026-12-12.csv)

| FFN | Caminho | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| BF16, 768 | Sprint 50, Vulkan explícito | 33,979 / 38,245 | 14,413 / 18,341 | 50,096 / 54,985 | 111,188 / 124,059 |
| BF16, 768 | Sprint 51, Vulkan explícito | 35,295 / 42,896 | 14,524 / 18,508 | 51,287 / 62,803 | 110,159 / 122,528 |
| BF16, 768 | Sprint 50, automático | 32,320 / 38,017 | 15,701 / 19,259 | 49,634 / 55,488 | 118,448 / 132,319 |
| BF16, 768 | CPU AVX2 | 0,005 / 0,005 | 14,320 / 16,160 | 15,258 / 17,064 | 107,034 / 112,447 |
| BF16, 2.048 | Sprint 50, Vulkan explícito | 38,059 / 51,118 | 40,152 / 55,887 | 80,206 / 98,121 | 283,454 / 356,489 |
| BF16, 2.048 | Sprint 51, Vulkan explícito | 41,263 / 57,960 | 37,488 / 49,269 | 80,097 / 108,421 | 252,554 / 310,609 |
| BF16, 2.048 | Sprint 50, automático | 32,569 / 39,848 | 41,847 / 45,599 | 75,855 / 85,056 | 302,870 / 350,689 |
| BF16, 2.048 | CPU AVX2 | 0,005 / 0,008 | 41,084 / 64,134 | 42,024 / 65,501 | 288,302 / 425,264 |
| F16, 768 | Sprint 50, Vulkan explícito | 40,891 / 53,977 | 16,633 / 25,553 | 65,514 / 80,403 | 125,694 / 221,571 |
| F16, 768 | Sprint 51, Vulkan explícito | 40,322 / 49,214 | 18,248 / 25,241 | 58,835 / 75,196 | 123,803 / 213,277 |
| F16, 768 | CPU AVX2 | 0,006 / 0,007 | 21,401 / 31,043 | 22,253 / 32,347 | 162,388 / 235,973 |

No BF16 de largura 2.048, as medianas de decode em Vulkan passaram de 285,452 para 262,658 ms na primeira série e de 283,013 para 251,638 ms na segunda. O p95 até o primeiro ID subiu de 101,211 para 113,034 ms na primeira e caiu de 91,918 para 87,928 ms na segunda. Na largura 768, a mediana de decode em Vulkan variou menos de 1%. Os dois formatos mantiveram os mesmos 12 IDs em todos os caminhos de cada GGUF.

Os modos com GPU usaram Vulkan para a projeção de vocabulário e a saída da atenção em Q6_K. O modo automático da Sprint 50 executou a FFN BF16 na CPU. O modo CPU AVX2 usou os kernels escalares nas matrizes F16 e BF16. O mapeamento do GGUF continua separado das etapas da tabela. Nas duas larguras BF16, sua mediana foi de 0,024 ou 0,025 ms em todos os caminhos. O tempo até o primeiro ID inclui a abertura do processo. O decode inclui a inicialização adiada de `attn_output`.

## Correção

O runtime valida os pesos de 16 bits enquanto os transpõe com SSE2 em blocos de até 32 × 32. Um temporário de 2 KiB permite copiar trechos contíguos de cada coluna para o mapa. O shader lê pesos contíguos para linhas vizinhas e preserva a ordem da acumulação FP32 dentro de cada linha. As capacidades de entrada e saída permanecem as mesmas. A transposição ocorre na vinculação de pesos residentes e na submissão direta de uma matriz. [Contrato Vulkan](../../src/compute/gpu/vulkan/README.md#matriz-vetor-f16-e-bf16)

O teste de compute conferiu duas matrizes BF16 de 33 × 35 com origens desalinhadas e duas ativações. Foram verificados os resultados exatos, as caudas de linhas e colunas, a rejeição de NaN e infinito e a invalidação de um par após erro. A suíte Vulkan do Qwen3 comparou 1.050 logits em dez GGUFs sintéticos. No caso BF16, 105 logits e o cache K/V coincidiram com a CPU com AVX2. O desvio absoluto máximo frente à referência escalar foi `5,96e-6`. Timeout e falha injetada de alocação preservaram os IDs. [Sprint 51](../../docs/SPRINTS.md#sprint-51--pesos-bf16-por-colunas-no-vulkan)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. A inferência usou uma thread na CPU lógica 2 com governador `performance`. Foram 20 amostras por modo e série após quatro aquecimentos, com ordem pseudoaleatória determinada pela semente 40. A série 2 inverteu a ordem das larguras BF16. O p95 usa o posto 38 em 40 amostras BF16 e o posto 19 em 20 no controle F16. O prefixo foi `5 7 11 13` e cada geração retornou 12 IDs greedy.

Um processo fixado na CPU lógica 4 amostrou os sensores a cada 100 ms durante cada série. As 1.158 amostras leram `freq1_input`, `temp1_input` e `gpu_busy_percent` do amdgpu, além do clock da CPU lógica 2 e da temperatura do `k10temp`. No BF16, a maioria das amostras de clock da GPU foi de 400 MHz, com leituras de 200 a 2.000 MHz e uma leitura isolada de 2.489 MHz. A GPU marcou 66 a 74 °C e a CPU, 81,375 a 90,875 °C. O sampler registrou a atividade global do dispositivo ao longo da série. A origem da dispersão de latência permanece indeterminada. [Sensores do amdgpu](https://docs.kernel.org/gpu/amdgpu/thermal.html)

A árvore de trabalho estava baseada em `2c69c77`. Os SHA-256 dos binários das Sprints 50 e 51 são `988266918cbebc62aa4345efeea08ebfbe31ba6bd686436bc582cdcfa802b59e` e `c76b8e045afffd360c0c1240eb8a3c5366ca48b7fe936db6554a4d1e1e646bbd`. Os GGUFs sintéticos têm dimensão interna 1.024. Os SHA-256 são `47ea8006f9aa4347b85e3e48a8744066e79da45de7e374cf864925825bfc6bfb` para BF16 de largura 768, `66bfe28ff69f0bf583cf54885cdf8b96b2ee12e7a490921b39bb6d2e96e88068` para BF16 de largura 2.048 e `ab406f3ccafa487df96f1f1b9c1eb862abbc543326ddbff81b8b6275bf6e6252` para F16 de largura 768. A validação com checkpoints treinados e a GTX 1650 no WSL segue pendente.

```bash
PYTHONPATH=tests python3 -B - <<'PY'
from pathlib import Path
from check_qwen3 import Fixture, BF16, F16, Q6_K

for sprint, dtype, name, width in ((51, BF16, "bf16", 768), (50, BF16, "bf16", 2048), (50, F16, "f16", 768)):
    path = Path(f"build/sprint{sprint}/fixtures/qwen3-{name}-{width}.gguf")
    path.parent.mkdir(parents=True, exist_ok=True)
    Fixture(path, mixed=True, output_dtype=Q6_K, width=width, hidden=1024,
            last_ffn_dtypes=(dtype,) * 3, last_attn_out_dtype=Q6_K)
PY

for order in "768 2048" "2048 768"; do
  for width in $order; do
    sprint=50
    if [ "$width" = 768 ]; then sprint=51; fi
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint$sprint/fixtures/qwen3-bf16-$width.gguf" \
      --baseline build/sprint50/ramvex-vulkan --candidate build/sprint51/ramvex-vulkan \
      --include-baseline-auto --prefix-length 4 --repetitions 20
  done
done
taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
  build/sprint50/fixtures/qwen3-f16-768.gguf \
  --baseline build/sprint50/ramvex-vulkan --candidate build/sprint51/ramvex-vulkan \
  --prefix-length 4 --repetitions 20
```

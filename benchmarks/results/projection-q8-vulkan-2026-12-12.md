# Projeção Q8_0 de Stories260K na Radeon

A rodada greedy de oito candidatos teve mediana de **2,02 ms na Radeon integrada**, **1,70 ms na CPU escalar** e **0,53 ms com todas as projeções vetorizadas na CPU**. Os caminhos usaram os mesmos pesos Q8_0 e aceitaram os mesmos candidatos. O caminho Vulkan continua disponível por opção. [Amostras brutas](projection-q8-vulkan-2026-12-12.csv)

## Reproduzir

~~~bash
make build/matvec_f32.spv build/matvec_q8_0.spv
docker compose run --rm -T vulkan make -s -j all vulkan \
  BUILD_DIR=build/sprint27-bench VULKAN_MATVEC_SPV=build/matvec_f32.spv \
  VULKAN_Q8_SPV=build/matvec_q8_0.spv 'NASM=nasm -w+error'
docker compose run --rm -T \
  -v /usr/bin/python3.12:/usr/bin/python3.12:ro \
  -v /usr/lib/python3.12:/usr/lib/python3.12:ro \
  -e PYTHONDONTWRITEBYTECODE=1 vulkan taskset -c 2 /usr/bin/python3.12 \
  benchmarks/projection/q8.py build/stories260K.gguf \
  --build build/sprint27-bench --repetitions 40 > amostras.csv
~~~

O teste usou o serviço Vulkan em Ubuntu 24.04.5 com Mesa RADV 25.2.8, uma AMD Radeon Graphics (RENOIR) e um Ryzen 7 5825U no Linux 7.0.0-44-generic. O Python 3.12.3 montado em somente leitura serve ao benchmark. Os binários foram compilados com NASM 2.16.01 e GNU ld 2.42 a partir da revisão base `2c69c77` com alterações locais da Sprint 27. O processo ficou na CPU lógica 2 com governador `performance`. A CPU irmã 3 ficou disponível ao sistema. As leituras antes e depois foram 4,29 e 4,08 GHz e 82,38 e 86,88 °C no sensor `k10temp`. A validação Vulkan rodou à parte da medição.

| Arquivo | SHA-256 |
|---|---|
| GGUF de origem FP32 | `047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b` |
| GGUF gerado com `output.weight` Q8_0 | `d052404f6e87b95ff39f6721e8709c2a4277b8c114755e102182d8a68e5bfd6a` |
| SPIR-V Q8_0 | `879f0a2398e9445420d5d69f8f44833afe47af5929c66f92a554ecc907f39d41` |
| Binário Vulkan | `cb1ffa24a25ab04b5c6a28ec57827907496620d7cac36c99d5e0683412a84734` |

## Resultados

Cada caminho teve três aquecimentos descartados e 40 amostras. A ordem foi embaralhada com semente 24. A projeção isolada mede 32 vetores sintéticos uniformes em `[-2, 2]` por amostra, com pesos já vinculados e arena já reservada. Cada chamada de CPU projeta um vetor. O tempo Vulkan começa antes da cópia da ativação e termina depois da espera da fence e da cópia dos logits. A verificação mede uma rodada a partir do BOS, após prefill e vinculação dos pesos, com uma única submissão Vulkan para oito posições.

| Carga | Caminho | Mediana | p95 |
|---|---|---:|---:|
| Projeção isolada | CPU escalar | 82,52 µs/posição | 85,52 µs/posição |
| Projeção isolada | CPU AVX2/FMA | 3,85 µs/posição | 6,81 µs/posição |
| Projeção isolada | Vulkan, uma posição por despacho | 194,29 µs/posição | 329,83 µs/posição |
| Projeção isolada | Vulkan, oito posições por despacho | 121,03 µs/posição | 157,94 µs/posição |
| Rodada de oito candidatos | CPU escalar | 1,701 ms | 1,944 ms |
| Rodada de oito candidatos | AVX2/FMA só em Q8_0 | 1,121 ms | 1,192 ms |
| Rodada de oito candidatos | AVX2/FMA em Q8_0 e FP32 | 0,528 ms | 0,624 ms |
| Rodada de oito candidatos | Vulkan em Q8_0 e CPU escalar em FP32 | 2,020 ms | 2,624 ms |

O p95 usa a posição `ceil(0,95 × n)` da amostra ordenada. Na projeção isolada, o erro normalizado máximo dos logits Vulkan foi de `1,03 × 10⁻⁶` frente à CPU escalar. A rodada verificou a aceitação dos oito candidatos e o ID extra em todos os caminhos. O teste comparou o cache KV byte a byte nos caminhos com as camadas FP32 escalares.

O lote reduziu a latência Vulkan por posição em 37,7%. No lote de oito, as medianas por posição foram de 5,67 µs na submissão e 115,70 µs na coleta. A coleta inclui a espera pelo shader, sincronização e leitura. Os dados medem a projeção final de um modelo pequeno em um dispositivo, com uma sessão por vez e o custo de abertura do modelo fora do cronômetro. [Casos de validação](../../docs/SPRINTS.md#sprint-27--projeção-q8_0-na-radeon)

# Projeção em lote de Stories260K em Vulkan

Na Radeon integrada, um despacho para oito posições reduziu a mediana de **149,98 para 100,92 µs por posição**, uma redução de **32,7%** frente aos despachos individuais. A rodada real de verificação de oito candidatos levou **1,54 ms em CPU** e **2,27 ms com projeção Vulkan em lote**. [Amostras brutas](projection-batch-2026-12-12.csv)

## Reproduzir

~~~bash
make build/matvec_f32.spv
docker compose run --rm -T vulkan make -s -j all vulkan \
  BUILD_DIR=build/sprint22-bench VULKAN_MATVEC_SPV=build/matvec_f32.spv 'NASM=nasm -w+error'
PYTHONDONTWRITEBYTECODE=1 taskset -c 2 python3 benchmarks/projection/batch.py \
  build/stories260K.gguf --build build/sprint22-bench --repetitions 40 > amostras.csv
~~~

O runtime foi compilado no Compose Ubuntu 24.04 com NASM 2.16.01 e GNU ld 2.42. A revisão base era `2c69c77` com as alterações locais até a Sprint 22. O runner carregou os objetos em uma biblioteca temporária no host Linux 7.0.0-44-generic com Python 3.12.3, CPU Ryzen 7 5825U e Radeon integrada RADV RENOIR com Mesa 25.2.8. O processo foi fixado à CPU lógica 2 com governador `performance`. A CPU lógica irmã 3 permaneceu disponível ao sistema. As sondagens antes e depois indicaram 3,65 e 4,07 GHz e 86,25 e 88,25 °C no sensor `k10temp`, respectivamente.

O GGUF FP32 tinha SHA-256 `047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b`. O shader validado tinha SHA-256 `3981feb223fd3408c3015cbd1ff4f5aad204fb146d5de6759942e0cfb0955ee2`. O executável Vulkan tinha SHA-256 `992fe2fa64d6a620de01318918897bb97d86a9d32a8fb80b1939c577c97bff45`.

Cada combinação teve três aquecimentos descartados e 40 amostras medidas em ordem embaralhada com semente 21. O relógio mede tempo de parede no host. O p95 usa a posição `ceil(0,95 × n)` na amostra ordenada. O CSV registra a dispersão e os tempos de submissão e coleta.

## Projeção isolada

Cada amostra projeta 32 ativações sintéticas FP32 com a matriz real de 512×64. Os dois caminhos Vulkan usam o mesmo contexto e a matriz já vinculada. A submissão inclui a cópia das ativações, o flush e o envio à fila. A coleta inclui a espera pela fence, invalidação e cópia da saída. Todo resultado de GPU foi comparado byte a byte com o escalar.

| Posições por lote | CPU, µs por posição | Vulkan individual, µs por posição | Vulkan em lote, µs por posição | Despachos em lote por amostra |
|---:|---:|---:|---:|---:|
| 1 | 25,89 / 41,18 | 145,96 / 365,19 | 144,04 / 423,29 | 32 |
| 2 | 30,97 / 46,59 | 176,95 / 417,62 | 118,70 / 286,74 | 16 |
| 4 | 27,69 / 40,67 | 159,41 / 432,29 | 120,02 / 208,11 | 8 |
| 8 | 28,10 / 42,28 | 149,98 / 448,27 | 100,92 / 180,61 | 4 |

Os valores são mediana / p95 do tempo médio por posição em cada amostra de 32. Na janela de oito, as medianas por posição das fases de submissão e coleta do caminho em lote foram 2,63 e 98,21 µs.

## Verificação de candidatos com Stories260K

A sessão começa no BOS. O teste verifica os oito candidatos `403 407 261 378 432 383 286 261` com greedy. O prefill e a primeira projeção ficam fora do cronômetro. O intervalo medido inclui o forward das posições provisórias, as projeções, o argmax e o commit do prefixo aceito.

| Caminho | Verificação, ms | Despachos da rodada |
|---|---:|---:|
| CPU escalar | 1,542 / 2,338 | 0 |
| Vulkan com projeção em lote | 2,272 / 2,920 | 1 |

Os dois caminhos aceitaram os oito candidatos e devolveram o mesmo próximo ID e cache KV em cada amostra. A medição cobre um checkpoint FP32, um prefixo e uma Radeon integrada. A CPU teve a menor latência nesse cenário.

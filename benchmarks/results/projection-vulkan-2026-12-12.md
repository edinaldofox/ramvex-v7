# Projeção final de Stories260K em Vulkan

Em 12/12/2026, manter a matriz em um buffer Vulkan reduziu em **13,2%** o tempo mediano da projeção em relação ao reenvio dos pesos a cada despacho. O decode completo de 32 tokens, já com reuso, teve mediana de **17,55 ms na Radeon** e **6,10 ms na CPU**. [Amostras brutas](projection-vulkan-2026-12-12.csv)

## Reproduzir

~~~bash
make build/matvec_f32.spv
docker compose run --rm -T vulkan make -s -j all vulkan \
  BUILD_DIR=build/sprint21-bench VULKAN_MATVEC_SPV=build/matvec_f32.spv 'NASM=nasm -w+error'
PYTHONDONTWRITEBYTECODE=1 taskset -c 2 python3 benchmarks/projection/run.py \
  build/stories260K.gguf --build build/sprint21-bench --repetitions 40 > amostras.csv
~~~

O runtime foi compilado no Compose Ubuntu 24.04 com NASM 2.16.01 e GNU ld 2.42. A revisão base era `2c69c77` com as alterações locais até a Sprint 21. O runner carregou os objetos em uma biblioteca temporária no host Linux 7.0.0-44-generic, usando Python 3.12.3, CPU Ryzen 7 5825U e Radeon integrada RADV RENOIR com Mesa 25.2.8. O processo foi fixado à CPU lógica 2 com governador `performance`. A CPU lógica irmã 3 permaneceu disponível ao sistema. As sondagens antes e depois indicaram 3,49 e 3,93 GHz e 88,6 e 90,0 °C no sensor `k10temp`, respectivamente.

O GGUF FP32 tinha SHA-256 `047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b`. O executável Vulkan correspondente tinha SHA-256 `6ca97f8cec049475d9de6004fb5c3dcdf7549301dbe47466e0648eb77b55b2ee`.

Os cenários alternaram a ordem dos caminhos com semente 21. Cada caminho teve três aquecimentos descartados e 40 amostras medidas. O cronômetro mede tempo de parede no host. O p95 usa a posição `ceil(0,95 × n)` na amostra ordenada. As amostras individuais mantêm a dispersão observada.

## Projeção isolada

Cada amostra executa 32 produtos da matriz final FP32 de 512×64 com 32 ativações sintéticas de semente 21. A arena e o contexto Vulkan ficam abertos. No reuso, cada amostra mede separadamente a cópia inicial da matriz para o buffer persistente. Os três caminhos comparam todos os 512 logits por projeção, byte a byte, com a referência escalar.

Tempos em microssegundos por projeção, mediana / p95 do tempo médio de cada lote de 32. A submissão inclui cópias de entrada, flush, gravação e envio à fila. A coleta inclui espera da fence, invalidação e cópia de saída. O total é calculado por amostra e exclui a cópia inicial única da matriz.

| Caminho | Submissão | Coleta | Total |
|---|---:|---:|---:|
| CPU escalar | — | — | 19,48 / 29,05 |
| Vulkan com reenvio | 48,35 / 78,12 | 214,88 / 469,19 | 264,48 / 534,57 |
| Vulkan com reuso | 20,77 / 36,78 | 206,94 / 483,86 | 229,60 / 520,64 |

A cópia inicial da matriz teve mediana de 27,63 µs. Incluindo essa cópia nos 32 despachos, o total com reuso ficou em 230,46 µs por projeção, com p95 de 522,21 µs. As cópias lógicas feitas pelo host na entrada por lote passaram de 4.202.496 para 139.264 bytes. Após a cópia inicial de 131.072 bytes de pesos, o host copia 256 bytes de ativação por despacho. Os contadores representam bytes copiados pelo runtime para o mapa `HOST_VISIBLE`. A medição de latência de coleta agrega execução e sincronização no driver e no dispositivo.

## Prefill e decode

O prefixo de cinco IDs inclui BOS e o texto `Once upon a time`. Cada amostra abre uma sessão, processa o prefixo e gera 32 tokens greedy com janela zero. Todos os IDs coincidiram entre CPU e Vulkan. O prefill inclui a primeira projeção e, no Vulkan, a cópia inicial da matriz. A sessão Vulkan confirmou uma cópia da matriz para 32 projeções. O carregamento do arquivo, a tokenização e a detokenização ficam fora das fases cronometradas.

| Caminho | Preparação, ms | Prefill, ms | Decode, ms |
|---|---:|---:|---:|
| CPU escalar | 0,015 / 0,028 | 0,777 / 1,041 | 6,102 / 7,787 |
| Vulkan com reuso | 16,550 / 21,421 | 1,815 / 3,092 | 17,547 / 24,134 |

A CPU mantém a menor latência para esse modelo nesta máquina. A análise cobre uma Radeon integrada, um único processo, uma matriz e um prompt. A próxima medição deve avaliar o custo por posição quando um lote usa uma única espera de fence.

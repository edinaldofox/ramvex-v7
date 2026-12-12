# Janela de rascunho de Stories260K em CPU

Em 12/12/2026, as janelas fixas de 1 a 8 levaram **1,16 a 2,32 vezes** o tempo mediano de geração convencional. Com `auto`, a mediana ficou entre **0,3% abaixo e 5,9% acima** da janela zero. As diferenças pequenas variaram entre os prompts e não estabelecem ganho sobre a geração convencional. [Amostras brutas](speculation-window-2026-12-12.csv)

## Reproduzir

~~~bash
docker compose exec -T dev make -s -j BUILD_DIR=build/speculation 'NASM=nasm -w+error'
PYTHONDONTWRITEBYTECODE=1 taskset -c 2 python3 benchmarks/speculation/run.py \
  build/stories260K.gguf --build build/speculation --repetitions 20 > amostras.csv
~~~

O runtime foi compilado no Compose Ubuntu 24.04 com NASM 2.16.01 e GNU ld 2.42. A revisão base era `2c69c77` com as alterações locais até a Sprint 18. O runner executou os objetos em uma biblioteca temporária no host Linux 7.0.0-44-generic, com Python 3.12.3, em um Ryzen 7 5825U fixado à CPU lógica 2 e com governador `performance`. O irmão SMT 3 permaneceu disponível ao sistema. As sondagens antes e depois indicaram 3,81 e 3,57 GHz e 86,75 e 89,75 °C no sensor `k10temp`, respectivamente.

O GGUF FP32 de 1.185.376 bytes tinha SHA-256 `047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b`. O executável correspondente tinha SHA-256 `9c0c96328836acf2cde7c26315cfe53efa70370e59c783206f92a322657b2acb`.

Cada combinação de prompt, modo e janela teve três aquecimentos descartados e 20 amostras medidas. A ordem das janelas mudou a cada repetição com semente fixa. O relógio mediu separadamente o prefill e a geração de 32 novos tokens, com pesos mapeados e uma sessão nova por amostra. A medição começa depois da tokenização e da reserva da sessão e termina antes da conversão dos IDs em texto. O p95 usa a posição `ceil(0,95 × n)` na amostra ordenada.

O cenário natural tem 24 IDs no prefixo com BOS, o repetido tem 13 e o contexto longo tem 93. A amostragem usa semente 17 e temperatura 1. O runner confere todos os IDs greedy contra a janela zero. Cada cenário amostrado repete os mesmos IDs dentro de sua janela. As sequências de amostragem podem variar entre janelas mesmo com a mesma semente.

## Resultados

Tempo de geração em milissegundos, mediana / p95. A vazão corresponde aos 32 tokens divididos pelo tempo mediano. Os valores das janelas 2 a 7 também constam no CSV.

| Prompt | Modo | Janela 0 | Janela 1 | Janela 8 | Adaptativa | Tokens/s na janela adaptativa |
|---|---|---:|---:|---:|---:|---:|
| Natural | Greedy | 8,348 / 11,471 | 9,670 / 10,192 | 19,391 / 20,241 | 8,335 / 11,682 | 3.839 |
| Natural | Amostragem | 8,559 / 9,298 | 11,065 / 12,334 | 17,946 / 19,018 | 8,832 / 10,121 | 3.623 |
| Repetido | Greedy | 7,817 / 13,500 | 9,881 / 13,364 | 16,507 / 19,025 | 8,277 / 11,621 | 3.866 |
| Repetido | Amostragem | 7,858 / 8,846 | 9,478 / 10,908 | 14,533 / 19,189 | 7,890 / 8,867 | 4.056 |
| Contexto longo | Greedy | 12,467 / 14,918 | 14,653 / 16,457 | 22,352 / 25,363 | 12,673 / 13,854 | 2.525 |
| Contexto longo | Amostragem | 12,521 / 13,803 | 14,992 / 19,124 | 27,717 / 31,916 | 12,483 / 13,433 | 2.564 |

As medianas de prefill da janela zero ficaram entre 2,425 e 24,164 ms. O CSV registra os tempos individuais de ambas as fases. `proposed` conta candidatos enviados ao verificador, `accepted` conta os confirmados, `peak` é o maior lote observado na sessão, `fallbacks` conta falhas de verificação com rollback e `skipped` conta passos em que a política evitou verificar após a triagem ou durante a pausa.

Na janela fixa 8, os seis cenários confirmaram de 2 a 9 candidatos por execução e entregaram de 26 a 49 ao verificador. A janela adaptativa enviou de 1 a 8 candidatos por execução, confirmou todos em cinco dos seis cenários e evitou a verificação em 10 a 25 passos. O maior lote adaptativo observado foi de três IDs. A suíte sintética exercita o crescimento até oito. A cobertura da medição se limita a três prompts, uma semente de amostragem, um processo e o caminho escalar em CPU.

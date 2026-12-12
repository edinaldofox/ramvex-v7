# Cópia Vulkan na Radeon integrada

A Radeon em `0000:04:00.0` completou 160 cópias medidas com saída conferida byte a byte. As medianas do percurso de ida e volta foram **72,19 µs para 4 KiB**, **533,92 µs para 64 KiB**, **4,88 ms para 1 MiB** e **119,36 ms para 16 MiB**. O percurso inclui as cópias do host, a submissão do comando e a espera pela fence. [Amostras brutas](vulkan-copy-2026-12-12.csv)

## Reproduzir

~~~bash
docker compose run --rm -T vulkan make -s build/sprint28/vulkan_copy_bench \
  BUILD_DIR=build/sprint28 'NASM=nasm -w+error'
docker compose run --rm -T vulkan taskset -c 2 bash benchmarks/transfer/run.sh \
  build/sprint28/vulkan_copy_bench 0 > amostras.csv
~~~

O executável NASM gera a carga, consulta `CLOCK_MONOTONIC` e valida os bytes. Bash, `od` e AWK formatam as amostras. O runtime medido passa dois buffers `HOST_VISIBLE` e uma fila compute por dispositivo. O arquivo de saída registra os nanossegundos de submissão e coleta por amostra. A medição exclui inicialização, primeiro preenchimento, validação byte a byte e escrita do CSV.

O Compose usou Ubuntu 24.04.5, Mesa 25.2.8 com RADV RENOIR, NASM 2.16.01 e GNU ld 2.42. O Ryzen 7 5825U executou o processo na CPU lógica 2 com governador `performance` no Linux 7.0.0-44-generic. A CPU irmã 3 ficou disponível ao sistema. As leituras antes e depois foram 4,24 e 4,19 GHz e 77,75 e 81,63 °C no sensor `k10temp`. A execução cronometrada usou o driver sem a camada de validação. A revisão base era `2c69c77` com alterações locais da Sprint 28 e o binário tinha SHA-256 `db0838d2a4bbd078f86fe672e0908bcd08f423e76c58bd0fb6c8175c27b73166`.

## Resultados

| Tamanho | Ida e volta, mediana | Ida e volta, p95 | Submissão, mediana | Coleta, mediana | Vazão lógica |
|---|---:|---:|---:|---:|---:|
| 4 KiB | 72,189 µs | 96,820 µs | 17,552 µs | 54,652 µs | 0,053 GiB/s |
| 64 KiB | 533,918 µs | 805,178 µs | 32,987 µs | 495,712 µs | 0,114 GiB/s |
| 1 MiB | 4.876,437 µs | 5.906,108 µs | 116,642 µs | 4.749,340 µs | 0,200 GiB/s |
| 16 MiB | 119.357,633 µs | 135.023,000 µs | 2.078,651 µs | 117.071,807 µs | 0,131 GiB/s |

Foram três aquecimentos descartados e 40 amostras por tamanho. O p95 é a 38ª observação ordenada. A vazão divide o tamanho lógico pelo tempo mediano do percurso inteiro. A coleta inclui execução da cópia, espera pela fence, invalidação do mapa e leitura para o destino. A medição usa relógio do host e cobre a API completa. A dispersão por amostra está no CSV.

O inventário nativo no Compose e `lspci -Dnn` localizaram uma GPU física nesta máquina. Com duas GPUs disponíveis, execute primeiro cada índice isoladamente e use `benchmarks/transfer/run.sh` com os dois índices para enfileirar as duas cópias antes da primeira coleta. Faça as três medições com os mesmos tamanhos e condições do host. A comparação física em duas GPUs aguarda o hardware.

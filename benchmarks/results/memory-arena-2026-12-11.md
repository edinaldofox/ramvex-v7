# Arena e `mmap` direto em CPU · 11/12/2026

**Hipótese.** Uma arena reduz o custo de reservar um lote de buffers ao compartilhar um mapeamento. A reserva, o primeiro toque e o reuso foram medidos separadamente.

## Ambiente e reprodução

AMD Ryzen 7 5825U, cerca de 30 GiB de RAM reportados pelo Linux, kernel `7.0.0-44-generic` e Ubuntu 24.04 no serviço `dev`. NASM 2.16.01, GNU ld 2.42 e GNU Make 4.3. Cada amostra usou uma thread fixada na CPU lógica 2. A CPU irmã 3 ficou disponível para outros processos. O governador era `performance` com `amd-pstate-epp`. As leituras antes e depois do lote foram 4,39 e 3,47 GHz e 70,5 e 72,25 °C. A política de huge pages transparentes era `madvise` e o benchmark não solicitou huge pages.

O diretório de trabalho não tinha metadados Git. O SHA-256 do executável medido foi `bacfe148a6fe97f00f32b37b4baf984a5913b54220f6aa6b5155f0d21c600066`. A entrada é determinística e independe de modelo ou seed.

```bash
docker compose exec -T dev make -j test
docker compose exec -T dev taskset -c 2 make -s benchmark-memory > /tmp/ramvex-memory.csv
```

## Cenário

Cada amostra usa 64 buffers de 64 KiB, totalizando 4 MiB, com alinhamento de 4 KiB. Os dois caminhos usam `mmap` anônimo e privado. O caminho direto reserva cada buffer separadamente. A arena reserva uma região, marca o checkpoint e aloca os buffers dentro dela. No reuso, o caminho direto escreve nos buffers já mapeados e a arena faz rollback, realoca os blocos e escreve. Cada passe grava um byte por página de 4 KiB com um padrão por buffer e verifica todos os bytes escritos fora da etapa cronometrada. A liberação ocorre fora das medições.

O relógio foi `CLOCK_MONOTONIC`. Cada caminho teve três aquecimentos descartados e 20 amostras registradas. A ordem dos caminhos foi alternada entre os pares. O tempo representa um lote inteiro. O p95 usa o valor de posição `ceil(0,95 × n)` na amostra ordenada. O mínimo e o máximo mostram a dispersão observada.

## Resultados

| Caminho | Fase | Mediana (µs) | P95 (µs) | Mínimo (µs) | Máximo (µs) |
|---|---|---:|---:|---:|---:|
| Arena | Reserva | 5,32 | 8,69 | 4,77 | 12,11 |
| `mmap` direto | Reserva | 82,24 | 98,83 | 81,12 | 110,75 |
| Arena | Primeiro toque | 2.357,16 | 3.029,65 | 1.491,36 | 3.296,68 |
| `mmap` direto | Primeiro toque | 2.148,62 | 3.469,06 | 1.553,72 | 4.050,85 |
| Arena | Reuso | 7,81 | 9,00 | 7,29 | 13,83 |
| `mmap` direto | Reuso | 7,75 | 8,06 | 7,10 | 789,46 |

[Amostras brutas em CSV](memory-arena-2026-12-11.csv).

`make -j test` passou no container. No host, `strace -qq -c -e trace=mmap,munmap ./build/arena_bench a` e o mesmo comando com `m` confirmaram um `mmap` e um `munmap` no caminho da arena e 64 de cada no caminho direto. A coleta de latência ocorreu sem `strace`.

A arena teve menor latência de reserva neste lote. O primeiro toque dominou o custo observado e teve ampla dispersão nos dois caminhos. As medianas de reuso ficaram próximas e o caminho direto teve uma amostra de 789,46 µs. O experimento verificou um único tamanho de lote e uma máquina em uso. O tráfego físico e os contadores de faltas de página ficaram fora da coleta. A interpretação fica limitada ao custo de buffers temporários em CPU.

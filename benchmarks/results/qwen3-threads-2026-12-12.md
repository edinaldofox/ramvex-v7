# Projeções do Qwen3 com 1, 2, 4 e 6 threads

No Ryzen 7 5825U, o Qwen3 em AVX2 passou de **170,2 para 704,6 tokens/s** no decode entre uma e seis threads, um ganho de **4,14×**. A mediana até o primeiro ID caiu de **16,464 ms para 5,940 ms**. Quatro threads tiveram o menor p95 até o primeiro ID em AVX2 nesta coleta.

| Backend | Threads | Primeiro ID mediana / p95 (ms) | Prefill mediana (ms) | Tempo dos 11 IDs seguintes mediana / p95 (ms) | Tokens/s no decode |
| --- | ---: | ---: | ---: | ---: | ---: |
| AVX2 | 1 | 16,464 / 21,005 | 15,896 | 64,617 / 67,629 | 170,2 |
| AVX2 | 2 | 9,487 / 12,110 | 8,875 | 35,095 / 44,421 | 313,4 |
| AVX2 | 4 | 6,131 / 9,769 | 5,568 | 20,872 / 36,472 | 527,0 |
| AVX2 | 6 | 5,940 / 14,576 | 5,175 | 15,612 / 30,054 | 704,6 |
| Escalar | 1 | 25,122 / 29,049 | 24,606 | 95,137 / 99,277 | 115,6 |
| Escalar | 2 | 14,654 / 27,245 | 13,940 | 53,141 / 76,610 | 207,0 |
| Escalar | 4 | 8,364 / 18,000 | 7,742 | 31,720 / 43,567 | 346,8 |
| Escalar | 6 | 7,086 / 12,089 | 6,347 | 20,718 / 38,656 | 531,0 |

Cada configuração processou os IDs `5 7 11 13 17` com prefill em pares e gerou 12 IDs. O tempo até o primeiro ID inclui a criação do processo. O tempo de decode foi medido entre a primeira e a última linha de stdout. A vazão usa os 11 IDs emitidos nesse intervalo divididos pela duração mediana. A mediana de preparação em AVX2 foi de 0,005 ms com uma thread e 0,185 ms com seis. Foram quatro aquecimentos e 30 repetições por caso, com ordem embaralhada pela semente 37. Cada p95 é a amostra de posto 29 entre 30. As 240 amostras produziram a mesma sequência de IDs. [Amostras brutas com abertura e preparação separadas](qwen3-threads-2026-12-12.csv)

## Ambiente e reprodução

O processo e os workers herdaram a máscara com as primeiras N CPUs de `2,4,6,8,10,12`, que pertencem a seis núcleos físicos distintos. O escalonador escolheu a CPU de cada thread dentro dessa máscara. O host rodava Linux `7.0.0-44-generic` x86-64, com política de frequência `performance`, frequência máxima anunciada de 4,548 GHz e 16 MiB de cache L3. O sensor `k10temp` indicou 86,6 °C antes da coleta e 90,1 °C ao final. Os clocks instantâneos ficaram sem registro. O build usou NASM 2.16.01 e GNU ld 2.42. A medição externa usou Python 3.12.3.

O GGUF sintético de 4.116.704 bytes foi o mesmo da Sprint 36, com SHA-256 `3a3e5b35f07f913bd304414e2c30776c7c9ca36db7ca37a7e1e451b97145d124`. O binário `ramvex` da Sprint 37 tinha SHA-256 `6f5fef3fc6d61ff7dd35985f0b101d68b708b6f6c5d32216569165c211b354e6`. A árvore de trabalho estava baseada em `2c69c77`. A vazão vale para esse GGUF sintético, cujo arquivo cabe no cache L3. A escala em checkpoints treinados maiores e sob concorrência de produção segue em aberto.

```bash
make -s -j4 BUILD_DIR=build/sprint37 'NASM=nasm -w+error'
for backend in avx2 cpu; do
  python3 -B benchmarks/projection/qwen3_threads.py build/sprint33/fixtures/qwen3-last-ffn-q6.gguf \
    --cli build/sprint37/ramvex --backend "$backend" --cpus 2 4 6 8 10 12 --repetitions 30
done
```

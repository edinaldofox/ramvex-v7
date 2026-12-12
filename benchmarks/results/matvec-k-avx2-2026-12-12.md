# Projeções Q4_K e Q6_K em AVX2

Em 12/12/2026, a mediana por projeção caiu entre 19,7× e 19,9× em Q4_K e entre 13,5× e 13,6× em Q6_K, comparada ao kernel escalar do RAMVEX. Cada modo usou os mesmos blocos compactados e o mesmo vetor de ativações FP32.

| Formato | Linhas × colunas | Escalar mediana / p95 (ms) | AVX2 mediana / p95 (ms) | Erro absoluto máximo |
| --- | ---: | ---: | ---: | ---: |
| Q4_K | 3.072 × 1.024 | 8,905 / 10,561 | 0,451 / 0,536 | `6,20 × 10⁻⁶` |
| Q4_K | 1.024 × 3.072 | 8,721 / 10,677 | 0,437 / 0,501 | `2,48 × 10⁻⁵` |
| Q6_K | 3.072 × 1.024 | 7,466 / 10,080 | 0,554 / 0,868 | `4,05 × 10⁻⁶` |
| Q6_K | 1.024 × 3.072 | 7,415 / 9,927 | 0,547 / 0,591 | `9,54 × 10⁻⁶` |

Foram 30 amostras por modo e formato em cada dimensão, após quatro aquecimentos por modo. A ordem dos modos foi invertida a cada repetição. O cronômetro inclui a chamada do kernel por `ctypes`. A alocação, a geração dos pesos e a conferência da saída ocorreram fora da janela medida. Todas as amostras passaram na comparação com a tolerância absoluta ou relativa de `8 × 10⁻⁵`. O p95 é o valor de posto 29 das 30 amostras. Os pesos binários e as ativações foram gerados com a semente 35. O CSV registra o SHA-256 da concatenação desses dados e os tempos individuais. [Amostras brutas](matvec-k-avx2-2026-12-12.csv)

Host Linux `7.0.0-44-generic` x86-64, AMD Ryzen 7 5825U, uma thread fixada na CPU lógica 12 e política de frequência `performance`. A frequência máxima anunciada era 4,548 GHz e os clocks instantâneos ficaram sem registro. O sensor `k10temp` marcou 77,9 °C antes da coleta e 86,4 °C ao fim. NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A árvore de trabalho da Sprint 35 estava baseada em `2c69c77`.

```bash
make -s -j4 BUILD_DIR=build/sprint35 'NASM=nasm -w+error'
python3 benchmarks/matvec/run_k.py --build build/sprint35 --cpu 12 --repetitions 30
```

## Geração de IDs

No GGUF sintético da Sprint 33, com SHA-256 `3a3e5b35f07f913bd304414e2c30776c7c9ca36db7ca37a7e1e451b97145d124`, a CLI completa levou mediana de **133,803 ms no escalar e 90,225 ms em AVX2**, um ganho de **1,48×**. Os p95 foram 139,969 ms e 91,492 ms. Cada amostra abriu o GGUF, processou o prefixo de cinco IDs, gerou 12 IDs e encerrou o processo. Os 12 IDs foram iguais em todas as amostras. A medição usou `perf_counter_ns` no processo pai, com quatro aquecimentos e 30 amostras por backend, invertendo a ordem a cada repetição. O processo pai e a CLI herdaram a afinidade da CPU lógica 12.

```bash
taskset -c 12 build/sprint35/ramvex qwen3-generate \
  build/sprint33/fixtures/qwen3-last-ffn-q6.gguf 12 5 7 11 13 17 --backend cpu
taskset -c 12 build/sprint35/ramvex qwen3-generate \
  build/sprint33/fixtures/qwen3-last-ffn-q6.gguf 12 5 7 11 13 17 --backend avx2
```

Em três GGUFs sintéticos, `make test-qwen3` comparou 315 logits e 15.360 componentes do cache K/V com a sessão escalar. Os maiores erros absolutos foram `4,29 × 10⁻⁶` nos logits e `6,20 × 10⁻⁶` no cache. Checkpoints treinados, incluindo o arquivo usado no WSL, ainda precisam de medição. [Validação da Sprint 35](../../docs/SPRINTS.md#sprint-35--projeções-q4_k-e-q6_k-em-avx2)

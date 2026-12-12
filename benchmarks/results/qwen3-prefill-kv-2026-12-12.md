# Gravação de K/V na última camada do prefill do Qwen3

Na Radeon integrada, encerrar a última camada após gravar K e V nos passos sem logits reduziu a mediana do prefill de **13,444 para 11,776 ms** na largura 768 e de **34,648 para 30,556 ms** na largura 2.048. O tempo mediano até o primeiro ID caiu de **46,597 para 44,671 ms** e de **69,811 para 64,735 ms**, respectivamente. A mediana para os 11 IDs seguintes variou menos de 0,5% nas duas larguras.

| Largura | Caminho | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 768 | Vulkan + AVX2, Sprint 43 | 32,575 / 38,399 | 13,444 / 15,191 | 46,597 / 53,578 | 63,091 / 70,264 |
| 768 | Vulkan + AVX2, Sprint 44 | 31,992 / 36,669 | 11,776 / 12,414 | 44,671 / 51,090 | 62,834 / 72,047 |
| 768 | CPU AVX2, Sprint 44 | 0,005 / 0,005 | 10,601 / 11,338 | 11,539 / 12,287 | 52,051 / 55,075 |
| 2.048 | Vulkan + AVX2, Sprint 43 | 33,763 / 42,280 | 34,648 / 39,268 | 69,811 / 82,158 | 150,667 / 157,736 |
| 2.048 | Vulkan + AVX2, Sprint 44 | 32,907 / 38,022 | 30,556 / 35,719 | 64,735 / 73,372 | 151,023 / 163,093 |
| 2.048 | CPU AVX2, Sprint 44 | 0,005 / 0,007 | 28,878 / 30,098 | 29,866 / 31,034 | 136,249 / 141,664 |

A mediana de prefill caiu 12,3% e 12,2% nas duas séries individuais de largura 768. Na largura 2.048, caiu 12,1% e 11,8%. O tempo até o primeiro ID inclui a abertura do processo e a preparação Vulkan. A mediana de preparação também variou entre as séries. O trecho entre o primeiro e o último ID inclui a inicialização adiada de `attn_output`. O controle em CPU AVX2 da Sprint 44 teve menor latência mediana que Vulkan nas duas larguras.

Foram 20 amostras por configuração, após quatro aquecimentos, em cada série. O benchmark embaralhou a ordem com a semente 40. A primeira série mediu a largura 768 antes da 2.048 e a segunda inverteu essa ordem. O p95 da tabela é a observação de posto 38 de 40. As 240 amostras usaram uma thread de inferência e produziram a mesma sequência de 12 IDs dentro de cada largura, a partir do prefixo `5 7 11 13 17`. [Amostras brutas, incluindo a fase de mapeamento](qwen3-prefill-kv-2026-12-12.csv)

Host Ryzen 7 5825U, GPU integrada AMD Radeon Graphics (RADV RENOIR), Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A afinidade usou a CPU lógica 2 com governador `performance`. O sensor `k10temp` marcou 83,625 °C, 90,125 °C e 90,750 °C antes, entre as larguras e após a primeira série. Na segunda série, marcou 90,750 °C, 90,625 °C e 90,500 °C. Os clocks instantâneos ficaram sem registro. A validação com checkpoints treinados e GTX 1650 no WSL segue pendente.

## Reprodução

Os GGUFs sintéticos Q6_K de largura 768 e 2.048 têm SHA-256 `9603238739eddcbaffa20af33a4c9588e7a1204438160659e5db865406b87908` e `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f`. Os binários `ramvex-vulkan` das Sprints 43 e 44 têm SHA-256 `a85dc052512a14ad9f93153920b1ea9a3b54182504e3bd2166881a29527235a6` e `737a887bceb035ada584001cf4abd1f0abc833c4379c779094db670599e6a904`. A árvore de trabalho estava baseada em `2c69c77`. [Geração dos GGUFs](qwen3-attn-output-2026-12-12.md#reprodução)

```bash
for order in "768 2048" "2048 768"; do
  for width in $order; do
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint40/fixtures/qwen3-attn-q6-$width.gguf" \
      --baseline build/sprint43/ramvex-vulkan --candidate build/sprint44/ramvex-vulkan --repetitions 20
  done
done
```

Na largura 2.048, os breakpoints de `attend_token` e `swiglu_f32_scalar` registraram 32 chamadas de cada na Sprint 43 e 28 de cada na Sprint 44. A diferença corresponde às quatro posições do prompt que só alimentam o cache. O breakpoint em `vkQueueSubmit` contou 47 submissões por execução. A contagem foi a mesma em `batch` e `serial` e as quatro execuções produziram os mesmos 12 IDs.

```bash
for sprint in 43 44; do
  for mode in batch serial; do
    gdb -q --args "build/sprint$sprint/ramvex-vulkan" qwen3-generate \
      build/sprint40/fixtures/qwen3-attn-q6-2048.gguf 12 5 7 11 13 17 --gpu-index 0 --prefill "$mode"
  done
done
```

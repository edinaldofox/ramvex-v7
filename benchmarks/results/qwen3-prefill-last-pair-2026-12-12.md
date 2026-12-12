# Último par do prefill do Qwen3 em Vulkan

Com um prompt de quatro tokens, processar o último par em conjunto reduziu a mediana do prefill na Radeon integrada de **12,539 para 8,459 ms** na largura 768 e de **31,595 para 20,814 ms** na largura 2.048. O tempo mediano até o primeiro ID caiu de **46,881 para 42,840 ms** e de **67,531 para 55,846 ms**, respectivamente. A mediana dos 11 IDs seguintes subiu 1,3% na largura 768 e caiu 1,1% na largura 2.048.

| Largura | Caminho | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 768 | Vulkan + AVX2, Sprint 44 | 33,428 / 42,536 | 12,539 / 15,481 | 46,881 / 59,061 | 62,646 / 70,772 |
| 768 | Vulkan + AVX2, Sprint 45 | 32,256 / 39,225 | 8,459 / 11,457 | 42,840 / 49,895 | 63,454 / 72,401 |
| 768 | CPU AVX2, Sprint 45 | 0,005 / 0,007 | 7,278 / 10,100 | 8,226 / 11,117 | 52,620 / 57,483 |
| 2.048 | Vulkan + AVX2, Sprint 44 | 33,979 / 37,272 | 31,595 / 35,972 | 67,531 / 71,437 | 154,139 / 159,358 |
| 2.048 | Vulkan + AVX2, Sprint 45 | 33,043 / 36,679 | 20,814 / 26,010 | 55,846 / 62,001 | 152,432 / 161,353 |
| 2.048 | CPU AVX2, Sprint 45 | 0,005 / 0,007 | 19,584 / 23,227 | 20,486 / 24,111 | 141,980 / 146,231 |

A mediana de prefill caiu 33,0% e 32,5% nas duas séries individuais de largura 768. Na largura 2.048, caiu 33,5% e 34,2%. O tempo até o primeiro ID inclui a abertura do processo e a preparação Vulkan. A diferença observada na preparação também entra no resultado de ponta a ponta. O trecho entre o primeiro e o último ID inclui a inicialização adiada de `attn_output`. A CPU AVX2 da Sprint 45 obteve as menores medianas de ponta a ponta nessas duas geometrias.

Foram duas séries de 20 amostras por configuração, após quatro aquecimentos em cada série. A primeira mediu a largura 768 antes da 2.048 e a segunda inverteu essa ordem. O benchmark embaralhou os caminhos com a semente 40. O p95 da tabela é a observação de posto 38 de 40. As 240 amostras usaram uma thread de inferência, partiram do prefixo `5 7 11 13` e produziram a mesma sequência de 12 IDs dentro de cada largura. [Amostras brutas e fase de mapeamento](qwen3-prefill-last-pair-2026-12-12.csv)

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A afinidade usou a CPU lógica 2 com governador `performance`. O sensor `k10temp` marcou 90,625 °C, 90,375 °C e 90,750 °C antes, entre as larguras e após a primeira série. Na segunda série, marcou 90,750 °C, 90,750 °C e 90,375 °C. Os clocks instantâneos ficaram sem registro. Checkpoints treinados e a GTX 1650 no WSL seguem pendentes.

## Reprodução

Os GGUFs sintéticos Q6_K de largura 768 e 2.048 têm SHA-256 `9603238739eddcbaffa20af33a4c9588e7a1204438160659e5db865406b87908` e `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f`. Os binários `ramvex-vulkan` das Sprints 44 e 45 têm SHA-256 `737a887bceb035ada584001cf4abd1f0abc833c4379c779094db670599e6a904` e `db9cba1adb5f06865e6cdac414daf4b16126eab1cd0ffaeb242ec13d525fbce7`. A árvore de trabalho estava baseada em `2c69c77`. [Geração dos GGUFs](qwen3-attn-output-2026-12-12.md#reprodução)

```bash
for order in "768 2048" "2048 768"; do
  for width in $order; do
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint40/fixtures/qwen3-attn-q6-$width.gguf" \
      --baseline build/sprint44/ramvex-vulkan --candidate build/sprint45/ramvex-vulkan \
      --prefix-length 4 --repetitions 20
  done
done
```

Na largura 2.048, o GDB contou as chamadas a `decode_layer`, `decode_layer_pair` e `vkQueueSubmit`. Na Sprint 44 foram 26 chamadas unitárias, duas em par e 47 submissões Vulkan. Na Sprint 45 foram 22 chamadas unitárias, quatro em par e 47 submissões. As duas execuções produziram os mesmos 12 IDs.

```bash
for sprint in 44 45; do
  gdb -q --args "build/sprint$sprint/ramvex-vulkan" qwen3-generate \
    build/sprint40/fixtures/qwen3-attn-q6-2048.gguf 12 5 7 11 13 --gpu-index 0 --prefill batch
done
```

# Reutilização da gravação de comandos Vulkan

Na Radeon integrada, uma geração de 12 IDs do Qwen3 Q6_K com largura 2.048 passou de **47 gravações e 47 resets do pool para quatro de cada**. As duas versões fizeram 47 submissões e geraram os mesmos IDs. Cada command buffer fica associado ao vínculo e ao tamanho do lote. A reutilização começa após a conclusão da fence anterior. [Estados do command buffer na submissão](https://docs.vulkan.org/refpages/latest/refpages/source/vkQueueSubmit.html) · [Regras de reset do pool](https://docs.vulkan.org/refpages/latest/refpages/source/vkResetCommandPool.html)

## Projeção isolada

Em 32 projeções FP32 com pesos residentes de Stories260K, a mediana acumulada da submissão caiu de **0,609 para 0,516 ms**. Nas duas séries individuais, a redução foi de 5,2% e 23,2%. O cronômetro de submissão inclui cópia e flush da ativação e chamadas ao driver. O de coleta inclui espera da fence, invalidação e cópia da saída. Cada passagem comparou todos os logits byte a byte com a referência escalar. [Amostras de Stories260K](vulkan-command-reuse-stories-2026-12-12.csv)

| Caminho Vulkan | Submissão, mediana / p95 (ms) | Coleta, mediana / p95 (ms) | Submissão + coleta, mediana / p95 (ms) |
| --- | ---: | ---: | ---: |
| Sprint 45 | 0,609 / 0,751 | 1,488 / 5,710 | 2,111 / 6,458 |
| Sprint 46 | 0,516 / 0,683 | 1,445 / 4,481 | 1,958 / 5,204 |

O harness Python foi ajustado de 464 para 496 bytes de armazenamento para `VulkanMatvec`. O teste agora confere os tamanhos e o offset do contexto no objeto NASM antes de carregar a biblioteca. A primeira tentativa abortou com a reserva antiga. As medições registradas usaram a reserva corrigida nas duas versões.

## Geração Qwen3

O ganho na submissão isolada ficou pequeno diante da preparação e do restante da inferência. Na largura 768, a mediana dos 11 IDs seguintes caiu 0,2%. Na largura 2.048, subiu 0,5%. A mediana até o primeiro ID caiu de 42,753 para 41,335 ms na largura 768 e subiu de 55,638 para 56,277 ms na largura 2.048. [Amostras de Qwen3](vulkan-command-reuse-qwen3-2026-12-12.csv)

| Largura | Caminho | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 768 | Vulkan + AVX2, Sprint 45 | 32,741 / 37,079 | 8,364 / 10,564 | 42,753 / 47,045 | 62,307 / 67,595 |
| 768 | Vulkan + AVX2, Sprint 46 | 31,960 / 37,040 | 8,133 / 10,858 | 41,335 / 46,547 | 62,152 / 65,245 |
| 768 | CPU AVX2, Sprint 46 | 0,005 / 0,007 | 7,121 / 7,950 | 8,072 / 8,883 | 53,038 / 56,244 |
| 2.048 | Vulkan + AVX2, Sprint 45 | 33,608 / 41,010 | 20,810 / 23,681 | 55,638 / 65,768 | 150,204 / 179,142 |
| 2.048 | Vulkan + AVX2, Sprint 46 | 32,979 / 40,570 | 20,981 / 24,929 | 56,277 / 63,515 | 150,978 / 166,562 |
| 2.048 | CPU AVX2, Sprint 46 | 0,005 / 0,005 | 19,649 / 21,814 | 20,523 / 22,786 | 136,331 / 150,345 |

## Reprodução

Foram duas séries de 20 amostras por configuração, após três aquecimentos em Stories260K e quatro em Qwen3. O p95 das tabelas é a observação de posto 38 de 40. Os benchmarks usaram ordem pseudoaleatória com sementes 21 e 40, respectivamente, e afinidade na CPU lógica 2. A segunda série inverteu a ordem dos binários no Stories260K e das larguras no Qwen3. As 240 amostras do Qwen3 usaram uma thread, partiram de `5 7 11 13` e produziram os mesmos 12 IDs dentro de cada largura. O tempo até o primeiro ID inclui abrir o processo, e o dos 11 IDs seguintes inclui a inicialização adiada de `attn_output`.

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. O governador era `performance`. Antes, entre e depois dos dois casos de cada série, o `k10temp` registrou 82,375, 86,625 e 88,250 °C e 88,250, 89,000 e 89,500 °C no Stories260K. No Qwen3 registrou 82,250, 90,000 e 90,625 °C e 82,500, 90,625 e 90,500 °C. Os clocks instantâneos ficaram sem registro. A validação com checkpoints treinados do Qwen3 e com a GTX 1650 no WSL segue pendente.

O GGUF Stories260K tem SHA-256 `047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b`. Os GGUFs sintéticos Q6_K de largura 768 e 2.048 têm SHA-256 `9603238739eddcbaffa20af33a4c9588e7a1204438160659e5db865406b87908` e `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f`. Os binários `ramvex-vulkan` das Sprints 45 e 46 têm SHA-256 `db9cba1adb5f06865e6cdac414daf4b16126eab1cd0ffaeb242ec13d525fbce7` e `e80a568eab7205bc9e1ae058b36dff3f9cfc0652d9c20e3cce8fc5444e0fe6aa`. A árvore de trabalho estava baseada em `2c69c77`. [Geração dos GGUFs sintéticos](qwen3-attn-output-2026-12-12.md#reprodução)

```bash
for order in "45 46" "46 45"; do
  for sprint in $order; do
    taskset -c 2 python3 -B benchmarks/projection/run.py build/stories260K.gguf \
      --build "build/sprint$sprint" --repetitions 20
  done
done
for order in "768 2048" "2048 768"; do
  for width in $order; do
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint40/fixtures/qwen3-attn-q6-$width.gguf" \
      --baseline build/sprint45/ramvex-vulkan --candidate build/sprint46/ramvex-vulkan \
      --prefix-length 4 --repetitions 20
  done
done
```

Para a contagem, os breakpoints em `vkBeginCommandBuffer`, `vkResetCommandPool` e `vkQueueSubmit` registraram cada passagem antes de continuar.

```bash
for sprint in 45 46; do
  gdb -q --args "build/sprint$sprint/ramvex-vulkan" qwen3-generate \
    build/sprint40/fixtures/qwen3-attn-q6-2048.gguf 12 5 7 11 13 --gpu-index 0 --prefill batch
done
```

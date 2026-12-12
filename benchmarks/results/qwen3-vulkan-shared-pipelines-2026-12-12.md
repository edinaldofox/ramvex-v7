# Pipelines Vulkan compartilhados no Qwen3

Na Radeon integrada, as quatro projeções Vulkan em Q6_K usaram um pipeline por sessão. Uma sonda GDB contou **quatro criações e quatro destruições na Sprint 41** e **uma criação e uma destruição na Sprint 42** durante a geração de 12 IDs na largura 2.048. A reutilização reduziu a quantidade de objetos Vulkan. Nesta medição, a mediana de preparação aumentou 0,852 ms na largura 768 e 1,334 ms na largura 2.048. A latência mediana até o primeiro ID também aumentou nas duas larguras.

| Largura | Backend | Preparação, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: |
| 768 | Vulkan, Sprint 41 | 31,804 / 37,105 | 56,607 / 60,932 | 78,012 / 84,610 |
| 768 | Vulkan, Sprint 42 | 32,656 / 35,962 | 56,750 / 60,230 | 77,481 / 80,010 |
| 768 | CPU AVX2 | 0,005 / 0,006 | 12,785 / 15,581 | 50,514 / 54,130 |
| 2.048 | Vulkan, Sprint 41 | 32,147 / 37,581 | 93,476 / 99,692 | 190,353 / 195,444 |
| 2.048 | Vulkan, Sprint 42 | 33,481 / 39,883 | 94,706 / 109,898 | 189,717 / 195,616 |
| 2.048 | CPU AVX2 | 0,005 / 0,006 | 33,551 / 39,896 | 135,515 / 138,963 |

Foram 20 amostras por configuração após quatro aquecimentos, com ordem pseudoaleatória e semente 40. As 120 amostras processaram o prefixo `5 7 11 13 17`, geraram 12 IDs e produziram a mesma sequência dentro de cada largura. O p95 é a observação de posto 19. O primeiro ID inclui a abertura do processo. Os 11 IDs seguintes incluem a inicialização adiada de `attn_output`. As fases de mapeamento e prefill estão no CSV. [Amostras brutas](qwen3-vulkan-shared-pipelines-2026-12-12.csv)

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A afinidade foi fixada na CPU lógica 2 com governador `performance`. O sensor `k10temp` marcou 80,125 °C no início, 90,250 °C entre as séries e 90,750 °C ao fim. Os clocks instantâneos ficaram sem registro. Checkpoints treinados e a GTX 1650 no WSL continuam pendentes.

## Reprodução

Os GGUFs sintéticos Q6_K de largura 768 e 2.048 têm SHA-256 `9603238739eddcbaffa20af33a4c9588e7a1204438160659e5db865406b87908` e `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f`. Os binários da Sprint 41 e 42 têm SHA-256 `e188f4af89acbb8d1224cdddfaba82f178298845bb5526de7191be5b8d1aaabb` e `c609d30458940620a54df94e5c13041e3129d4e1858805b091c1095cee5d107e`. A árvore de trabalho estava baseada em `2c69c77`. [Geração dos GGUFs](qwen3-attn-output-2026-12-12.md#reprodução)

```bash
for width in 768 2048; do
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
    "build/sprint40/fixtures/qwen3-attn-q6-$width.gguf" \
    --baseline build/sprint41/ramvex-vulkan --candidate build/sprint42/ramvex-vulkan --repetitions 20
done
```

Para a contagem, o GDB registrou cada passagem pelos breakpoints de `vkCreateComputePipelines` e `vkDestroyPipeline`, com continuação automática.

```bash
for sprint in 41 42; do
  gdb -q --args "build/sprint$sprint/ramvex-vulkan" qwen3-generate \
    build/sprint40/fixtures/qwen3-attn-q6-2048.gguf 12 5 7 11 13 17 --gpu-index 0
done
```

Em duas execuções da Sprint 42, o GDB forçou `return (int)-2` (`VK_ERROR_OUT_OF_DEVICE_MEMORY`) na primeira chamada de `vkCreateComputePipelines` ou de `vkCreateDescriptorPool`. Nos dois casos, os logits usaram CPU e as projeções restantes terminaram na GPU com a mesma sequência de 12 IDs. No primeiro, a próxima projeção criou o pipeline. No segundo, ela reaproveitou o pipeline já criado. Cada execução liberou seu único pipeline ao final. [Criação de pipelines Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCreateComputePipelines.html)

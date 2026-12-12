# Leitura de volta com cache de CPU no Vulkan

Na Radeon integrada, o RAMVEX escolheu o tipo 5 (`0x0e`, `HOST_VISIBLE | HOST_COHERENT | HOST_CACHED`) para download. O tipo 2 (`0x06`, `HOST_VISIBLE | HOST_COHERENT`) continuou no upload e serviu de fallback no download. A diferença de política reduziu a mediana do percurso de 16 MiB de **119,067 ms para 6,498 ms**, um ganho de **18,3×** neste teste. [Amostras das transferências](vulkan-cached-readback-2026-12-12.csv)

| Tamanho | Ida e volta anterior, mediana / p95 | Ida e volta com cache, mediana / p95 | Coleta após a fence, mediana anterior → com cache |
| --- | ---: | ---: | ---: |
| 4 KiB | 62,923 / 94,507 µs | 46,988 / 81,253 µs | 16,261 → 1,212 µs |
| 64 KiB | 428,214 / 635,953 µs | 59,597 / 80,181 µs | 282,340 → 4,689 µs |
| 1 MiB | 4,613 / 5,491 ms | 0,441 / 0,960 ms | 4,084 → 0,109 ms |
| 16 MiB | 119,067 / 127,803 ms | 6,498 / 8,339 ms | 114,219 → 2,047 ms |

Cada execução teve três aquecimentos e 40 amostras por tamanho. Os binários rodaram na ordem anterior, com cache, com cache e anterior. Foram 80 observações por tamanho e modo. O p95 foi a observação de posto 76. Cada amostra teve os bytes conferidos. A ida e volta soma submissão e coleta por amostra. O tempo após a fence usa `collect_ns - fence_ns` e cobre invalidação, cópia ao destino e custo da instrumentação. O teste mede o caminho com dois mapas `HOST_VISIBLE`. A vazão do enlace PCIe ficou fora deste ensaio.

## Efeito no Qwen3

O GGUF sintético Q6_K com 151.936 logits e largura 1.024 produziu o ID `5` em todas as amostras. O tempo de parede até a primeira linha de stdout teve mediana de **126,037 ms para 108,081 ms**, com p95 de 153,242 ms e 120,019 ms. O prefill medido pelo runtime teve mediana de 42,059 ms e 18,875 ms. A mediana da preparação, que inclui a carga dos pesos em Vulkan, foi de 82,787 ms e 82,373 ms. Foram 12 amostras por binário após quatro aquecimentos por modo, alternando a ordem. [Amostras do Qwen3](qwen3-wide-cached-readback-2026-12-12.csv)

O arquivo `build/sprint31/fixtures/wide-Q6_K-synthetic.gguf` tem SHA-256 `8319513989739fb108b89f78fe6db8ccccac747696a0ecf1a5886843ffc2227a`. No host, os dois binários processaram um ID de prompt e geraram um ID com as projeções Vulkan ativas. O cronômetro externo usou `benchmarks/projection/qwen3_prefill.py` para ler a primeira saída.

```bash
taskset -c 2 build/sprint38/ramvex-vulkan qwen3-generate \
  build/sprint31/fixtures/wide-Q6_K-synthetic.gguf 1 5 --backend vulkan --gpu-index 0 --timings
taskset -c 2 build/sprint39/ramvex-vulkan qwen3-generate \
  build/sprint31/fixtures/wide-Q6_K-synthetic.gguf 1 5 --backend vulkan --gpu-index 0 --timings
```

## Ambiente e verificações

AMD Ryzen 7 5825U e Radeon integrada RADV RENOIR em `0000:04:00.0`. Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01 e GNU ld 2.42. O benchmark fixou o processo na CPU lógica 2 com governador `performance`. O sensor `k10temp` marcou de 81,5 °C a 84,8 °C entre as quatro passagens de transferência. A árvore de trabalho estava baseada em `2c69c77`. O SHA-256 de `vulkan_copy_bench` foi `bc1ff9194ebb7f8fa5b0584c401c4f04eca7cb37aae63e3c2e61224e77a68dba` na Sprint 38 e `618f52798ecbf393fcdff5564bbd101488212147d7be0ec011a97b49edb1cad9` na Sprint 39.

```bash
for sprint in 38 39 39 38; do
  taskset -c 2 bash benchmarks/transfer/validate.sh Radeon "build/sprint$sprint"
done
```

O seletor foi testado com máscaras que excluem o tipo em cache, tipos invisíveis ao host, o índice 31 e o limite da tabela. A falha injetada na segunda chamada a `vkAllocateMemory` produziu a sequência de tipos 2, 5, 2 e o teste concluiu as oito transferências corretamente. As suítes de cópia e compute passaram com validação Vulkan e de sincronização no Compose. A validação da GTX 1650 no WSL permanece pendente. [Preferência de memória e coerência](https://docs.vulkan.org/refpages/latest/refpages/source/VkMemoryPropertyFlagBits.html)

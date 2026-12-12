# Inicialização do Vulkan após o primeiro ID no Qwen3

Na Radeon integrada, com FFN BF16 de largura 2.048, `--backend vulkan-decode` reduziu a mediana até o primeiro ID de **78,144 para 42,514 ms** frente ao modo Vulkan da Sprint 51. O intervalo seguinte passou de **22,423 para 63,500 ms** e inclui a abertura da GPU. Depois do segundo ID, o tempo para gerar os dez restantes passou de **227,856 para 228,883 ms**. O total dos 12 IDs passou de 329,633 para 338,622 ms. [Amostras de latência](qwen3-vulkan-decode-start-2026-12-12.csv) · [Clocks e temperaturas](qwen3-vulkan-decode-clocks-2026-12-12.csv)

| FFN | Caminho | Primeiro ID, mediana / p95 (ms) | Do primeiro ao segundo, mediana / p95 (ms) | Dez IDs restantes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| BF16, 768 | Sprint 51, Vulkan | 54,287 / 62,495 | 9,247 / 12,794 | 99,101 / 106,893 | 163,688 / 179,849 |
| BF16, 768 | Sprint 52, Vulkan após o primeiro ID | 16,325 / 19,386 | 48,521 / 58,597 | 98,101 / 106,903 | 161,581 / 181,317 |
| BF16, 768 | Sprint 51, automático | 50,222 / 63,053 | 10,947 / 14,880 | 108,553 / 123,838 | 170,144 / 195,464 |
| BF16, 768 | CPU AVX2 | 15,930 / 19,477 | 9,943 / 12,209 | 100,459 / 118,302 | 126,614 / 149,677 |
| BF16, 2.048 | Sprint 51, Vulkan | 78,144 / 88,415 | 22,423 / 29,958 | 227,856 / 245,002 | 329,633 / 349,500 |
| BF16, 2.048 | Sprint 52, Vulkan após o primeiro ID | 42,514 / 46,864 | 63,500 / 70,931 | 228,883 / 250,256 | 338,622 / 359,602 |
| BF16, 2.048 | Sprint 51, automático | 76,527 / 81,172 | 27,011 / 31,362 | 279,374 / 288,127 | 384,834 / 397,872 |
| BF16, 2.048 | CPU AVX2 | 41,698 / 45,566 | 25,595 / 27,759 | 261,759 / 269,458 | 330,477 / 344,968 |
| F16, 768 | Sprint 51, Vulkan | 49,216 / 56,234 | 9,197 / 13,552 | 101,423 / 104,763 | 160,506 / 167,028 |
| F16, 768 | Sprint 52, Vulkan após o primeiro ID | 19,029 / 19,612 | 44,074 / 49,830 | 99,216 / 107,862 | 162,977 / 170,869 |
| F16, 768 | CPU AVX2 | 19,124 / 21,136 | 13,676 / 14,426 | 134,095 / 138,028 | 166,884 / 173,129 |

O ganho no primeiro ID BF16 foi de 69,9% na largura 768 e 45,6% na largura 2.048. Na primeira e na segunda séries da largura 2.048, o tempo total do modo adiado foi 338,668 e 338,622 ms, ante 330,498 e 328,418 ms no Vulkan da Sprint 51. Na largura 768, a CPU completou os 12 IDs BF16 mais cedo. O modo adiado fica disponível por seleção explícita da CLI.

O mapeamento do GGUF teve mediana de 0,024 a 0,026 ms. No BF16 de largura 2.048, a preparação anterior ao prefill passou de 39,898 para 0,005 ms e o prefill passou de 37,322 para 41,610 ms. O ensaio inicial que adiou apenas a FFN BF16 teve 77,512 ms até o primeiro ID nessa largura, ante 77,289 ms com Vulkan explícito. A versão entregue desloca a inicialização de todas as projeções Vulkan para o intervalo entre os primeiros IDs.

## Validação

Os 12 IDs greedy coincidiram em todos os caminhos de cada GGUF. Nas matrizes medidas, o Vulkan explícito usou Q6_K para o vocabulário e para `attn_output`. O modo automático da Sprint 51 também usou essas projeções em Vulkan, com a FFN BF16 na CPU. O modo CPU AVX2 usou o kernel escalar para pesos F16 e BF16.

A suíte comparou logits e cache K/V após a transição CPU–Vulkan. No caso BF16 de teste, 105 logits e o cache K/V coincidiram com a CPU usando os mesmos kernels. Ela também confirmou que um checkpoint ativo rejeita a ativação do Vulkan, que uma solicitação de um ID termina com o ICD ausente e que timeout e falha de alocação preservam a geração com os mecanismos de recuperação. [Sprint 52](../../docs/SPRINTS.md#sprint-52--inicialização-do-vulkan-após-o-primeiro-id)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. A inferência usou uma thread na CPU lógica 2 com governador `performance`. Foram 20 amostras por caminho e série após quatro aquecimentos. A ordem dos caminhos foi definida pela semente 40 e a segunda série inverteu a ordem das larguras BF16. O p95 usa o posto 38 em 40 amostras BF16 e o posto 19 em 20 no controle F16.

A medição usou o prefixo `5 7 11 13` e 12 IDs de saída. O primeiro ID inclui a abertura do processo. Os tempos de saída foram medidos pela leitura de cada linha de stdout. O CSV guarda o tempo até o primeiro ID, o intervalo até o segundo e o decode completo após o primeiro. A coluna dos dez IDs restantes é a diferença entre decode e intervalo até o segundo, calculada por amostra. O total é a soma do tempo até o primeiro ID e do decode, também por amostra.

Uma tarefa na CPU lógica 4 registrou sensores a cada 100 ms durante as séries. As 1.118 amostras registraram clock da GPU entre 200 e 2.000 MHz, com 400 MHz como valor mais frequente, e temperatura entre 68 e 76 °C. O `k10temp` marcou de 85,750 a 91,000 °C. Os clocks descritos no CSV são leituras globais dos sensores durante cada série.

A árvore de trabalho estava baseada em `2c69c77`. Os binários das Sprints 51 e 52 têm SHA-256 `c76b8e045afffd360c0c1240eb8a3c5366ca48b7fe936db6554a4d1e1e646bbd` e `78658db5ce8bfc831ac9266551d57ae18050e66a5dc2debc653c3d5b6bac0ef9`. Os três GGUFs são os mesmos da [Sprint 51](qwen3-vulkan-bf16-columns-2026-12-12.md#reprodução), com dimensão interna 1.024. Checkpoints treinados do Qwen3 e a GTX 1650 no WSL seguem pendentes.

```bash
for order in "768 2048" "2048 768"; do
  for width in $order; do
    sprint=50
    if [ "$width" = 768 ]; then sprint=51; fi
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint$sprint/fixtures/qwen3-bf16-$width.gguf" \
      --baseline build/sprint51/ramvex-vulkan --candidate build/sprint52/ramvex-vulkan \
      --candidate-backend vulkan-decode --include-baseline-auto --prefix-length 4 --repetitions 20
  done
done
taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
  build/sprint50/fixtures/qwen3-f16-768.gguf \
  --baseline build/sprint51/ramvex-vulkan --candidate build/sprint52/ramvex-vulkan \
  --candidate-backend vulkan-decode --prefix-length 4 --repetitions 20
```

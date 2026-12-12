# Dispositivo Vulkan compartilhado no Qwen3

Na Radeon integrada, compartilhar a instância, o dispositivo lógico e a fila nas projeções do Qwen3 reduziu a mediana de preparação de **47,160 ms para 32,187 ms** na largura 768 e de **48,837 ms para 31,913 ms** na largura 2.048. Na geração de 12 IDs do GGUF de largura 2.048, uma sonda GDB contou quatro chamadas de criação de instância, quatro criações e quatro destruições de dispositivo na Sprint 40. Na Sprint 41, contou uma de cada.

| Largura | Backend | Preparação, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: |
| 768 | Vulkan, Sprint 40 | 47,160 / 52,985 | 70,721 / 76,167 | 85,956 / 92,464 |
| 768 | Vulkan, Sprint 41 | 32,187 / 36,833 | 55,047 / 61,626 | 76,252 / 80,332 |
| 768 | CPU AVX2 | 0,005 / 0,005 | 12,585 / 13,466 | 48,776 / 52,552 |
| 2.048 | Vulkan, Sprint 40 | 48,837 / 57,548 | 108,072 / 119,003 | 196,000 / 223,304 |
| 2.048 | Vulkan, Sprint 41 | 31,913 / 36,423 | 91,654 / 96,354 | 187,239 / 192,896 |
| 2.048 | CPU AVX2 | 0,005 / 0,006 | 33,047 / 35,716 | 130,635 / 140,321 |

Foram 20 amostras por configuração após quatro aquecimentos. O benchmark embaralhou a ordem com a semente 40. Cada execução processou o prefixo `5 7 11 13 17` e emitiu 12 IDs. As 120 amostras produziram a mesma sequência dentro de cada tamanho. O p95 é a observação de posto 19. O tempo até o primeiro ID inclui a abertura do processo. O intervalo entre o primeiro e o último ID inclui a inicialização adiada de `attn_output`, que em ambas as versões ocorre após emitir o primeiro ID quando outras projeções estão disponíveis. [Amostras brutas e durações por fase](qwen3-vulkan-shared-device-2026-12-12.csv)

Os dois GGUFs sintéticos Q6_K são os da Sprint 40. Os SHA-256 são `9603238739eddcbaffa20af33a4c9588e7a1204438160659e5db865406b87908` (768) e `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f` (2.048). Os binários `ramvex-vulkan` têm SHA-256 `3d9f4bd2b6fd90b8fd50cb669160fcecb22d6cd43175b5ad5f808e1827574c17` (Sprint 40) e `e188f4af89acbb8d1224cdddfaba82f178298845bb5526de7191be5b8d1aaabb` (Sprint 41). A árvore de trabalho estava baseada em `2c69c77`. [Geração dos GGUFs](qwen3-attn-output-2026-12-12.md#reprodução)

```bash
for width in 768 2048; do
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
    "build/sprint40/fixtures/qwen3-attn-q6-$width.gguf" \
    --baseline build/sprint40/ramvex-vulkan --candidate build/sprint41/ramvex-vulkan --repetitions 20
done
```

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A afinidade foi fixada na CPU lógica 2, com governador `performance`. A frequência máxima anunciada era 4,548 GHz. O sensor `k10temp` marcou 76,0 °C no início, 89,5 °C entre as séries e 90,6 °C ao fim. Os clocks instantâneos ficaram sem registro.

O teste de sessão confirmou o mesmo dispositivo e a mesma fila em todas as projeções ativas. Um timeout injetado deixou a faixa do contexto pendente enquanto as outras projeções continuaram usando suas próprias fences. Uma perda simulada do dispositivo levou toda a sessão para a CPU. Uma falha de alocação isolada em `attn_output` preservou as outras projeções. Os resultados são do host com Radeon e pesos sintéticos. Checkpoints treinados e a GTX 1650 no WSL seguem em aberto.

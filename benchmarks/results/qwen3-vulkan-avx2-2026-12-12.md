# Qwen3 com Vulkan e AVX2 na mesma sessão

Na Radeon integrada, usar AVX2 para as projeções Q4_K e Q6_K executadas na CPU reduziu a mediana do prefill de **25,296 para 14,569 ms** na largura 768 e de **64,464 para 36,963 ms** na largura 2.048, nas duas séries reunidas. Na largura 2.048, o ganho até o primeiro ID se repetiu nas duas séries, com reduções de 22,8% e 28,4%. Na largura 768, as reduções foram de 0,1% e 17,3%. A preparação Vulkan apresentou dispersão maior na primeira série. A CPU AVX2 teve a menor mediana até o primeiro ID e entre o primeiro e o último ID nas duas larguras.

| Largura | Caminho | Preparação, mediana / p95 (ms) | Prefill, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 768 | Vulkan + CPU escalar, Sprint 42 | 34,142 / 60,813 | 25,296 / 42,707 | 59,974 / 102,928 | 80,159 / 124,073 |
| 768 | Vulkan + AVX2, Sprint 43 | 34,125 / 66,059 | 14,569 / 24,802 | 49,347 / 90,024 | 64,203 / 95,143 |
| 768 | CPU AVX2 | 0,005 / 0,009 | 12,530 / 23,876 | 13,511 / 25,363 | 54,041 / 85,025 |
| 2.048 | Vulkan + CPU escalar, Sprint 42 | 35,632 / 78,375 | 64,464 / 122,956 | 100,191 / 190,269 | 198,527 / 373,378 |
| 2.048 | Vulkan + AVX2, Sprint 43 | 34,760 / 71,679 | 36,963 / 73,209 | 72,674 / 146,917 | 153,119 / 275,041 |
| 2.048 | CPU AVX2 | 0,005 / 0,010 | 35,501 / 69,636 | 36,457 / 71,226 | 141,719 / 254,551 |

Foram duas séries com 20 amostras por configuração e quatro aquecimentos em cada série. O benchmark embaralhou a ordem com a semente 40. A primeira série mediu a largura 768 antes da 2.048 e a segunda inverteu essa ordem. O p95 da tabela é a observação de posto 38 entre 40 amostras. As 240 amostras usaram uma thread de inferência, processaram o prefixo `5 7 11 13 17` e produziram a mesma sequência de 12 IDs dentro de cada largura. O relógio do primeiro ID começa antes de criar o processo. O tempo dos 11 IDs seguintes inclui a inicialização adiada de `attn_output`. [Amostras brutas, incluindo o mapeamento](qwen3-vulkan-avx2-2026-12-12.csv)

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42 e Python 3.12.3. A afinidade usou a CPU lógica 2, com governador `performance`. O sensor `k10temp` marcou 80,750 °C, 89,375 °C e 90,625 °C antes, entre as larguras e após a primeira série. Na segunda série marcou 85,875 °C, 90,750 °C e 90,750 °C. Os clocks instantâneos ficaram sem registro. Checkpoints treinados e a GTX 1650 no WSL seguem pendentes.

## Reprodução e validação

Os GGUFs sintéticos Q6_K de largura 768 e 2.048 têm SHA-256 `9603238739eddcbaffa20af33a4c9588e7a1204438160659e5db865406b87908` e `71f4309bba9625d421111fc0ce317d31bbb0737068f5e3a5f065bcc311025a3f`. Os binários `ramvex-vulkan` das Sprints 42 e 43 têm SHA-256 `c609d30458940620a54df94e5c13041e3129d4e1858805b091c1095cee5d107e` e `a85dc052512a14ad9f93153920b1ea9a3b54182504e3bd2166881a29527235a6`. A árvore de trabalho estava baseada em `2c69c77`. [Geração dos GGUFs](qwen3-attn-output-2026-12-12.md#reprodução)

```bash
for order in "768 2048" "2048 768"; do
  for width in $order; do
    taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py \
      "build/sprint40/fixtures/qwen3-attn-q6-$width.gguf" \
      --baseline build/sprint42/ramvex-vulkan --candidate build/sprint43/ramvex-vulkan --repetitions 20
  done
done
```

No GGUF de largura 2.048, breakpoints em `gguf_weight_matvec_f32_avx2`, `gguf_weight_matvec_pair_f32_avx2` e `vkQueueSubmit` contaram 121 chamadas à entrada AVX2 unitária, 28 à entrada em pares e 47 submissões na Sprint 43. A Sprint 42 e a Sprint 43 com `cpu_detect_features` simulada pelo GDB com `return (int)0` registraram zero entradas AVX2 e as mesmas 47 submissões. As três execuções geraram os mesmos 12 IDs.

```bash
for sprint in 42 43; do
  gdb -q --args "build/sprint$sprint/ramvex-vulkan" qwen3-generate \
    build/sprint40/fixtures/qwen3-attn-q6-2048.gguf 12 5 7 11 13 17 --gpu-index 0
done
```

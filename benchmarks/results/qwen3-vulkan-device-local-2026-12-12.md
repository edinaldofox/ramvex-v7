# Pesos em memória local Vulkan no Qwen3

Na Radeon integrada do Ryzen 7 5825U, `--weights-device-local` aumentou a mediana até o primeiro ID de 56,083 para 61,704 ms no GGUF de largura 2.048. A mediana dos 11 IDs seguintes caiu de 45,427 para 39,762 ms. A mediana total caiu de 109,011 para 102,746 ms. Na largura 768, a mediana total variou de 65,269 para 64,606 ms e o p95 subiu de 76,695 para 78,537 ms.

| Largura | Modo | Preparação, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 768 | AVX2, uma thread | 0,005 / 0,007 | 12,204 / 15,389 | 75,562 / 84,679 | 88,158 / 96,992 |
| 768 | Vulkan, pesos mapeáveis pela CPU | 34,889 / 40,392 | 43,147 / 51,189 | 19,785 / 33,970 | 65,269 / 76,695 |
| 768 | Vulkan, pesos `DEVICE_LOCAL` | 37,295 / 42,032 | 43,348 / 52,891 | 18,752 / 33,215 | 64,606 / 78,537 |
| 2.048 | AVX2, uma thread | 0,005 / 0,006 | 32,394 / 40,706 | 202,970 / 211,884 | 235,542 / 246,397 |
| 2.048 | Vulkan, pesos mapeáveis pela CPU | 40,386 / 45,393 | 56,083 / 70,483 | 45,427 / 60,042 | 109,011 / 120,489 |
| 2.048 | Vulkan, pesos `DEVICE_LOCAL` | 46,061 / 52,061 | 61,704 / 70,976 | 39,762 / 54,323 | 102,746 / 115,505 |

O teste usou o prefixo `5 7 11 13` e 12 IDs de saída. Os três modos emitiram os mesmos IDs nas 240 execuções medidas. O primeiro ID é medido desde a criação do processo e o decode desde a leitura do primeiro ID até a leitura do último. O total soma esses dois intervalos por execução. A preparação Vulkan inclui a transferência dos pesos e a criação dos recursos de inferência. O mapeamento do GGUF, registrado à parte, teve medianas entre 0,024 e 0,025 ms. Cada largura teve duas séries de 20 amostras por modo, com quatro aquecimentos por modo e ordem embaralhada com semente 40. A segunda série inverteu a ordem das larguras. O p95 usa o posto 38 das 40 amostras de cada modo. [Amostras e hashes dos IDs](qwen3-vulkan-device-local-2026-12-12.csv)

No caso de largura 2.048, o GDB registrou a alocação de 26.136.672 bytes no tipo 0, com a propriedade `DEVICE_LOCAL` e sem `HOST_VISIBLE`, e duas chamadas a `vkCmdCopyBuffer` de 16.777.216 e 9.359.456 bytes. O buffer temporário usou o tipo 2, com `HOST_VISIBLE` e `HOST_COHERENT`, e foi reutilizado após a espera da fence. A Radeon integrada usa RAM compartilhada. As duas medições usaram GGUFs sintéticos BF16 de 9.804.512 e 26.138.624 bytes, respectivamente. A comparação com checkpoints treinados e a medição na GTX 1650 seguem pendentes. [Validação da Sprint 60](../../docs/SPRINTS.md#sprint-60--pesos-em-memória-local-vulkan)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. O benchmark fixou o processo na CPU lógica 2, com governador `performance`. Uma tarefa na CPU lógica 4 coletou 342 leituras em intervalos de aproximadamente 100 ms. A temperatura da Radeon variou de 70 a 81 °C, a do `k10temp` de 85,375 a 90,125 °C e o clock da GPU de 200 a 2.000 MHz.

A árvore estava baseada em `c277626` com as alterações da Sprint 60. As três variantes usaram o mesmo `ramvex-vulkan`, com SHA-256 `c1c45450613ba003f2e9fe9a7b7299c4ae1557851cc48ad8b271a828567a6d75`. Foram reutilizados os dois GGUFs da Sprint 54. [Hashes dos GGUFs](qwen3-vulkan-only-2026-12-12.md#reprodução)

```bash
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline build/sprint60/ramvex-vulkan --candidate build/sprint60/ramvex-vulkan \
    --baseline-backend vulkan-only --candidate-backend vulkan-only \
    --candidate-local-weights --prefix-length 4 --repetitions 20
}
narrow=build/sprint51/fixtures/qwen3-bf16-768.gguf
wide=build/sprint50/fixtures/qwen3-bf16-2048.gguf
measure "$narrow"
measure "$wide"
measure "$wide"
measure "$narrow"
```

# Envio de pesos Vulkan em lotes no Qwen3

O teste compara a Sprint 60, que espera uma fence por cópia, com a Sprint 61, que usa uma fence por lote de cópias. Ambos os binários usam `--backend vulkan-only --weights-device-local`. O cenário `split` anuncia `maxStorageBufferRange` de 1 MiB por meio de uma biblioteca de teste. O cenário `native` usa o limite real da Radeon. Os dois executam os mesmos pesos BF16 sintéticos de largura 2.048 na Radeon integrada, com um controle AVX2 de uma thread.

Com faixas de até 1 MiB, o código da Sprint 61 reduziu as esperas de 31 para 7. A mediana de preparação caiu de 44,698 para 43,776 ms. A mediana até o primeiro ID variou de 58,669 para 58,364 ms e o p95 subiu de 71,543 para 72,876 ms. No cenário com o limite real da Radeon, os dois binários fizeram duas cópias e duas esperas. A mediana até o primeiro ID favoreceu o agrupamento em uma das duas séries desse cenário.

| Limite de faixa | Modo | Preparação, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| Nativo | AVX2, uma thread | 0,005 / 0,006 | 33,067 / 38,054 | 206,786 / 232,562 | 239,596 / 269,332 |
| Nativo | Vulkan por faixa | 45,848 / 50,939 | 59,857 / 75,581 | 42,138 / 54,287 | 105,908 / 120,976 |
| Nativo | Vulkan em lotes | 45,327 / 52,547 | 59,475 / 68,185 | 43,417 / 54,661 | 102,233 / 114,099 |
| 1 MiB | AVX2, uma thread | 0,005 / 0,007 | 32,619 / 36,075 | 205,135 / 212,258 | 237,918 / 246,916 |
| 1 MiB | Vulkan por faixa | 44,698 / 49,438 | 58,669 / 71,543 | 45,148 / 60,495 | 106,061 / 120,258 |
| 1 MiB | Vulkan em lotes | 43,776 / 48,402 | 58,364 / 72,876 | 45,027 / 57,707 | 105,054 / 123,189 |

O GDB contou chamadas a `vkCmdCopyBuffer`, `vkQueueSubmit` e `vkWaitForFences` antes do primeiro `vkCmdDispatch`. Com faixas de 1 MiB, o novo código usou 37 cópias para mover os mesmos 26.136.672 bytes de pesos. Seis faixas atravessaram o limite entre lotes. Os primeiros seis lotes carregaram 4.194.304 bytes cada e o último carregou 970.848 bytes. A área de envio temporária cresceu de 1 MiB para 4 MiB nesse cenário. A Radeon usa memória compartilhada. A GTX 1650 e checkpoints treinados seguem pendentes. [Testes no Compose](../../docs/SPRINTS.md#sprint-61--envio-de-pesos-vulkan-em-lotes)

No experimento inicial, uma área de envio de 16 MiB reduziu de 31 para 2 as esperas no cenário de faixas de 1 MiB. Nesse mesmo cenário, a mediana de preparação subiu de 43,354 para 45,936 ms e a mediana até o primeiro ID subiu de 57,700 para 60,246 ms. A implementação final usa até 4 MiB quando todas as faixas são menores que esse valor e preserva o teto de 16 MiB para faixas maiores.

O prefixo foi `5 7 11 13` e cada processo gerou 12 IDs. Todos os IDs coincidiram nas 240 execuções medidas. O tempo até o primeiro ID começa na criação do processo. O decode mede os 11 IDs seguintes e o total soma os dois intervalos por execução. A preparação inclui todas as alocações, o envio dos pesos e a criação dos demais recursos Vulkan. Cada cenário teve duas séries de 20 amostras por modo, com quatro aquecimentos por modo, ordem embaralhada com semente 40 e ordem dos cenários invertida na segunda série. O p95 usa o posto 38 das 40 amostras de cada modo. [Amostras e hashes dos IDs](qwen3-vulkan-weight-upload-2026-12-12.csv)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. Os processos foram fixados na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 fez 456 leituras de sensores em intervalos de aproximadamente 100 ms. A Radeon variou de 71 a 81 °C e de 200 a 2.000 MHz. O `k10temp` variou de 85,500 a 90,125 °C.

A árvore estava baseada em `c277626` com as alterações locais das duas sprints. O SHA-256 do binário da Sprint 60 é `c1c45450613ba003f2e9fe9a7b7299c4ae1557851cc48ad8b271a828567a6d75` e o da Sprint 61 é `c850b36e7dc932aff4c5deb62abd1b493f01ba1daf03409aafdf3eb1bf6d00da`. O GGUF sintético de 26.138.624 bytes tem SHA-256 `66bfe28ff69f0bf583cf54885cdf8b96b2ee12e7a490921b39bb6d2e96e88068` e foi reutilizado das Sprints 54 e 60. [Gerador do GGUF](qwen3-vulkan-bf16-columns-2026-12-12.md#reprodução) · [Compilação da biblioteca de teste](../../docs/SPRINTS.md#sprint-61--envio-de-pesos-vulkan-em-lotes)

```bash
base=build/sprint61
model=build/sprint50/fixtures/qwen3-bf16-2048.gguf
cap="$PWD/$base/weight-limit-1m.so"
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$model" \
    --baseline build/sprint60/ramvex-vulkan --candidate "$base/ramvex-vulkan" \
    --baseline-backend vulkan-only --candidate-backend vulkan-only \
    --baseline-local-weights --candidate-local-weights --prefix-length 4 --repetitions 20
}
measure >"$base/final-native-1.csv"
LD_PRELOAD="$cap" measure >"$base/final-split-1.csv"
LD_PRELOAD="$cap" measure >"$base/final-split-2.csv"
measure >"$base/final-native-2.csv"
```

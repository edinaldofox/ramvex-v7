# Argmax em paralelo no Qwen3 Vulkan

Com 151.936 IDs, o argmax na Radeon integrada caiu de **1.887,46 para 108,50 µs por token**. A mediana de geração dos 11 tokens seguintes caiu de **42,47 para 20,08 ms** e a mediana até o primeiro token caiu de **39,44 para 36,61 ms**. As duas séries de ponta a ponta apresentaram ganhos no decode. O controle AVX2 de uma thread mediu 11,66 ms de decode nesse GGUF sintético de largura 12.

| Vocabulário | Grupos de busca | Mediana por processo (µs) | p95 entre processos (µs) |
| ---: | ---: | ---: | ---: |
| 8.193 | 1 | 99,22 | 107,20 |
| 8.193 | 32 | 9,30 | 23,20 |
| 151.936 | 1 | 1.887,46 | 2.027,12 |
| 151.936 | 32 | 108,50 | 126,44 |

O tempo no dispositivo começa antes do despacho de argmax e termina após o último despacho da redução. Uma biblioteca de teste local em `build/sprint62/argmax-timestamps.c` insere duas chamadas `vkCmdWriteTimestamp` no estágio compute e lê o par depois da fence. Ela respeita `timestampValidBits` da fila e converte os ticks por `timestampPeriod`. Cada cenário teve 20 processos por binário após quatro aquecimentos. A amostra de cada processo é a mediana dos 11 tokens de decode e o p95 usa o posto 19. O primeiro token também foi registrado no CSV. A instrumentação verificou as grades `1 × 1 × 1` na Sprint 61 e `32 × 1 × 1` seguida de `1 × 1 × 1` na Sprint 62. [Timestamps Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdWriteTimestamp.html) · [Amostras de GPU](qwen3-vulkan-argmax-gpu-2026-12-12.csv)

| Vocabulário | Modo | Preparação, mediana / p95 (ms) | Primeiro ID, mediana / p95 (ms) | Decode, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| ---: | --- | ---: | ---: | ---: | ---: |
| 8.193 | AVX2, uma thread | 0,004 / 0,005 | 0,967 / 1,322 | 0,814 / 1,209 | 1,795 / 2,424 |
| 8.193 | Vulkan, um grupo | 31,116 / 40,295 | 34,085 / 42,308 | 4,132 / 16,398 | 41,919 / 50,966 |
| 8.193 | Vulkan, 32 grupos | 30,886 / 36,702 | 33,029 / 38,874 | 3,126 / 7,711 | 36,164 / 47,627 |
| 151.936 | AVX2, uma thread | 0,005 / 0,006 | 2,694 / 3,501 | 11,659 / 13,547 | 14,401 / 17,705 |
| 151.936 | Vulkan, um grupo | 33,260 / 39,870 | 39,440 / 48,426 | 42,467 / 53,348 | 86,347 / 97,411 |
| 151.936 | Vulkan, 32 grupos | 32,443 / 40,006 | 36,612 / 45,193 | 20,076 / 32,860 | 58,445 / 68,386 |

O benchmark de geração rodou sem a instrumentação de timestamps e usou o prefixo `5 7 11 13`. Cada cenário teve duas séries de 20 amostras por modo, com quatro aquecimentos por modo e ordem embaralhada com semente 40. A segunda série inverteu a ordem dos vocabulários. O p95 usa o posto 38. A primeira resposta começa na criação do processo e o decode vai da leitura do primeiro ID até a leitura do último. O total é calculado por execução. Os três modos produziram os mesmos IDs nas 240 amostras. Os modelos têm duas camadas e pesos FP32 com embeddings compartilhados na projeção de saída. A validação com pesos treinados e na GTX 1650 segue pendente. [Amostras de geração](qwen3-vulkan-argmax-2026-12-12.csv) · [Teste no Compose](../../docs/SPRINTS.md#sprint-62--argmax-em-paralelo-no-qwen3-vulkan)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. Os processos usaram a CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou 194 leituras em intervalos de aproximadamente 100 ms. A GPU variou de 70 a 77 °C e de 200 a 2.000 MHz. O `k10temp` variou de 81,875 a 90,500 °C.

| Arquivo | SHA-256 |
| --- | --- |
| `build/sprint61/ramvex-vulkan` | `c850b36e7dc932aff4c5deb62abd1b493f01ba1daf03409aafdf3eb1bf6d00da` |
| `build/sprint62/ramvex-vulkan` | `2a861962726e9cd8957f61879ce0892ab0216da7556872690d99560c01137667` |
| `vocab-8193.gguf` | `eeea6909dcbc6954ad7ec483d5336dff0192cecbdb79f5deb379f2e5a855ad8f` |
| `vocab-151936.gguf` | `ccb08ab4096efcdb38264d159f8912a28707dd70047529ce2fcbf70305dae2a5` |

A árvore estava baseada em `c277626` com as mudanças locais das Sprints 60 a 62. Os GGUFs têm 414.448 e 7.314.096 bytes. [Gerar os GGUFs e executar os testes](../../docs/SPRINTS.md#sprint-62--argmax-em-paralelo-no-qwen3-vulkan)

```bash
base=build/sprint62
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$base/vocab-$1.gguf" \
    --baseline build/sprint61/ramvex-vulkan --candidate "$base/ramvex-vulkan" \
    --baseline-backend vulkan-only --candidate-backend vulkan-only \
    --prefix-length 4 --repetitions 20
}
measure 8193 >"$base/e2e-8193-1.csv"
measure 151936 >"$base/e2e-151936-1.csv"
measure 151936 >"$base/e2e-151936-2.csv"
measure 8193 >"$base/e2e-8193-2.csv"
```

No diretório de trabalho desta medição, a instrumentação de timestamps pode ser repetida com os arquivos locais preparados em `build/sprint62`.

```bash
cc -shared -fPIC -O2 -Wall -Wextra -Werror -o "$base/argmax-timestamps.so" \
  "$base/argmax-timestamps.c" -lvulkan -ldl
python3 -B "$base/measure-argmax.py" >"$base/argmax-gpu.csv"
```

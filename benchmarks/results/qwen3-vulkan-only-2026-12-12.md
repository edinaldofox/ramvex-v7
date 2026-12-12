# Inferência integral do Qwen3 em Vulkan

Na Radeon integrada do Ryzen 7 5825U, o modo `vulkan-only` reduziu a mediana dos 11 IDs posteriores ao primeiro em **3,48×** no GGUF de largura 768 e **3,98×** no de largura 2.048, em comparação com CPU AVX2 com uma thread e prefixo de quatro IDs. A preparação da GPU aumentou o tempo até o primeiro ID. Na largura 768, o p95 do tempo total também subiu, de 100,053 para 105,897 ms.

| Largura | IDs no prompt | Backend | Primeiro ID, mediana / p95 (ms) | 11 IDs seguintes, mediana / p95 (ms) | Total, mediana / p95 (ms) |
| ---: | ---: | --- | ---: | ---: | ---: |
| 768 | 4 | `avx2` | 12,129 / 15,920 | 73,832 / 84,586 | 85,956 / 100,053 |
| 768 | 4 | `vulkan-decode` | 11,881 / 14,132 | 136,626 / 171,560 | 148,626 / 187,243 |
| 768 | 4 | `vulkan-only` | 45,204 / 76,524 | 21,214 / 38,391 | 68,268 / 105,897 |
| 2.048 | 4 | `avx2` | 45,862 / 49,566 | 261,922 / 275,275 | 308,012 / 322,783 |
| 2.048 | 4 | `vulkan-decode` | 45,974 / 47,325 | 342,530 / 418,203 | 386,014 / 465,032 |
| 2.048 | 4 | `vulkan-only` | 79,140 / 135,804 | 65,732 / 149,325 | 144,426 / 284,396 |
| 2.048 | 8 | `avx2` | 116,251 / 148,738 | 352,652 / 431,406 | 470,113 / 569,323 |
| 2.048 | 8 | `vulkan-decode` | 116,377 / 135,016 | 544,236 / 627,326 | 660,583 / 755,091 |
| 2.048 | 8 | `vulkan-only` | 226,416 / 239,712 | 107,489 / 133,486 | 342,646 / 367,762 |

O teste usa 12 IDs de saída por execução. Os três backends emitiram os mesmos IDs nas 300 amostras. O primeiro ID é medido desde a criação do processo e o decode desde a leitura do primeiro ID até a leitura do último. Para `vulkan-decode`, o intervalo do decode inclui abrir os recursos Vulkan usados nas projeções híbridas. Para `vulkan-only`, a cópia dos pesos e a preparação do Vulkan entram na primeira resposta. Com quatro IDs de prompt, a mediana de preparação em Vulkan foi de 35,519 ms na largura 768 e 55,647 ms na largura 2.048. Na largura 2.048 com oito IDs de prompt, o prefill serial em Vulkan teve mediana de 146,844 ms e o prefill em pares com AVX2 teve mediana de 114,619 ms. O arquivo de amostras separa o mapeamento, a preparação e o prefill. [Amostras e hashes dos IDs](qwen3-vulkan-only-2026-12-12.csv)

O prefixo foi `5 7 11 13` nas duas larguras. O caso de oito posições usou `5 7 11 13 17 5 7 11`. Cada largura no caso de quatro posições teve duas séries de 20 amostras por backend, com a ordem das larguras invertida na segunda série. O caso de oito posições teve uma série de 20 amostras após as duas primeiras. Cada série teve quatro aquecimentos e embaralhou os backends com semente 40. O p95 usa os postos 38 e 19, respectivamente. Os GGUFs são sintéticos, com pesos mistos e FFN final BF16 de dimensão interna 1.024. A validação em checkpoints treinados e na GTX 1650 no WSL segue pendente. [Gerador dos GGUFs](qwen3-vulkan-bf16-columns-2026-12-12.md#reprodução) · [Testes da Sprint 54](../../docs/SPRINTS.md#sprint-54--inferência-integral-do-qwen3-em-vulkan)

## Reprodução

Host Ryzen 7 5825U, Radeon integrada RADV RENOIR, Linux `7.0.0-44-generic`, Mesa 25.2.8, loader Vulkan 1.3.275, NASM 2.16.01, GNU ld 2.42, SPIRV-Tools 2025.1 e Python 3.12.3. O benchmark usou uma thread de CPU fixada na CPU lógica 2 com governador `performance`. Uma tarefa na CPU lógica 4 coletou os sensores em intervalos de 100 ms. Nas 871 leituras, o `k10temp` variou de 77,250 a 90,125 °C, a Radeon de 61 a 73 °C e o clock da GPU de 200 a 2.000 MHz. [Telemetria](qwen3-vulkan-only-clocks-2026-12-12.csv)

A árvore estava baseada em `2c69c77` com alterações locais. O `ramvex-vulkan` da Sprint 53 tinha SHA-256 `8601fc557004c6dec98cac7e5e397ac59913315da95aead3ebb8c17a5d11e49f` e o da Sprint 54 tinha `a6adcc39f9541ab58d72482ba5180eec5475f38479fff23e1f64b032dabbc41f`. Os GGUFs tinham SHA-256 `47ea8006f9aa4347b85e3e48a8744066e79da45de7e374cf864925825bfc6bfb` e `66bfe28ff69f0bf583cf54885cdf8b96b2ee12e7a490921b39bb6d2e96e88068` para larguras 768 e 2.048, respectivamente.

```bash
measure() {
  taskset -c 2 python3 -B benchmarks/projection/qwen3_attn_out.py "$1" \
    --baseline build/sprint53/ramvex-vulkan --candidate build/sprint54/ramvex-vulkan \
    --baseline-backend vulkan-decode --candidate-backend vulkan-only \
    --prefix-length "$2" --repetitions 20
}
narrow=build/sprint51/fixtures/qwen3-bf16-768.gguf
wide=build/sprint50/fixtures/qwen3-bf16-2048.gguf
measure "$narrow" 4
measure "$wide" 4
measure "$wide" 4
measure "$narrow" 4
measure "$wide" 8
```

# Tempo até o primeiro token do Qwen3

No Ryzen 7 5825U, com 20 tokens no prompt, o prefill em pares reduziu a mediana até o primeiro ID de **113,656 ms para 50,289 ms** em AVX2. O tempo de processamento do prompt caiu de 113,230 ms para 49,846 ms. A mediana de abertura e validação do GGUF ficou entre 0,024 ms e 0,031 ms nas configurações medidas.

| Backend | Tokens no prompt | Prefill serial mediana / p95 (ms) | Prefill em pares mediana / p95 (ms) | Primeiro ID serial mediana / p95 (ms) | Primeiro ID em pares mediana / p95 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| AVX2 | 1 | 5,509 / 5,676 | 5,526 / 6,288 | 5,830 / 6,079 | 5,856 / 6,660 |
| AVX2 | 5 | 27,190 / 28,096 | 15,145 / 16,358 | 27,628 / 28,386 | 15,595 / 16,793 |
| AVX2 | 12 | 68,480 / 70,209 | 29,064 / 32,949 | 68,921 / 70,662 | 29,513 / 33,357 |
| AVX2 | 20 | 113,230 / 116,105 | 49,846 / 56,457 | 113,656 / 116,666 | 50,289 / 57,095 |
| Escalar | 1 | 8,186 / 8,460 | 8,196 / 8,318 | 8,555 / 8,952 | 8,548 / 8,838 |
| Escalar | 5 | 40,652 / 42,321 | 23,225 / 24,591 | 41,067 / 42,707 | 23,673 / 25,036 |
| Escalar | 12 | 100,903 / 104,608 | 47,563 / 52,384 | 101,332 / 105,173 | 48,078 / 52,806 |
| Escalar | 20 | 166,671 / 175,497 | 76,162 / 80,478 | 167,197 / 175,952 | 76,649 / 80,921 |
| Vulkan | 5 | 41,187 / 45,845 | 23,400 / 26,167 | 90,586 / 99,440 | 72,408 / 77,776 |
| Vulkan | 20 | 166,832 / 174,571 | 85,841 / 90,160 | 215,867 / 223,189 | 134,659 / 139,752 |

Com um único token, os dois modos executam o passo unitário. Em AVX2, a diferença de medianas foi de 0,026 ms e o p95 variou de 6,079 ms a 6,660 ms. O resultado de 20 tokens em AVX2 equivale a 2,26× na mediana até o primeiro ID. A área temporária para os pares acrescentou 20 KiB em vetores de trabalho para a geometria deste GGUF, antes de alinhamento e arredondamento de páginas.

## Como foi medido

Cada backend usou o mesmo binário para as duas variantes de prefill. O SHA-256 de `ramvex` foi `13d711d856b5acc5b81a39c9c788acf06cb7ad412cfe8a9efffe6f3892053597` e o de `ramvex-vulkan`, `65b62e812b7be26be9058a97f3c58484149f30f17b47f10d2202a47f2e07e1bc`. O GGUF sintético de 4.116.704 bytes da Sprint 33 tem SHA-256 `3a3e5b35f07f913bd304414e2c30776c7c9ca36db7ca37a7e1e451b97145d124`. O benchmark repete os IDs `5 7 11 13 17` até completar cada comprimento. A CLI gera um ID. Foram quatro aquecimentos e 30 amostras por caso e modo, invertendo a ordem a cada repetição. O p95 é a amostra de posto 29 de 30. O primeiro ID foi `4` em todas as 600 amostras. [Amostras brutas](qwen3-prefill-2026-12-12.csv)

O tempo até o primeiro ID começa antes de criar o subprocesso e termina na leitura da primeira linha em stdout. O relógio monotônico do motor mede abertura, preparação e prefill separadamente. A decisão do primeiro ID encerra o prefill e precede a escrita. As chamadas de abertura e mapeamento usam o cache de páginas aquecido pelas rodadas anteriores. Leituras de pesos sob demanda podem entrar no tempo de prefill. Os dados do CSV permitem medir separadamente a dispersão de cada fase.

Host Linux `7.0.0-44-generic` x86-64, AMD Ryzen 7 5825U, uma thread de inferência fixada na CPU lógica 12 e política de frequência `performance`. O sensor `k10temp` marcou 85,1 °C no início e 89,9 °C no fim das séries de CPU, e 76,4 °C e 90,0 °C na série Vulkan. A frequência máxima anunciada era 4,548 GHz. Os clocks instantâneos ficaram sem registro. O build usou NASM 2.16.01 e GNU ld 2.42. O cronômetro externo usou Python 3.12.3. A árvore de trabalho estava baseada em `2c69c77`.

A série Vulkan usou a Radeon integrada RADV RENOIR com Mesa 25.2.8 e loader Vulkan 1.3.275. O prefill em pares roda as posições anteriores em CPU e mantém na GPU as projeções da última FFN e de vocabulário da posição final. Com 20 tokens, a mediana de preparação ficou entre 46,818 ms e 47,225 ms, incluindo a inicialização Vulkan e o envio de pesos das projeções residentes.

```bash
make -s -j4 BUILD_DIR=build/sprint36 'NASM=nasm -w+error'
for backend in avx2 cpu; do
  python3 benchmarks/projection/qwen3_prefill.py build/sprint33/fixtures/qwen3-last-ffn-q6.gguf \
    --cli build/sprint36/ramvex --backend "$backend" --cpu 12 --repetitions 30
done
make -s -j4 vulkan BUILD_DIR=build/sprint36 'NASM=nasm -w+error'
python3 benchmarks/projection/qwen3_prefill.py build/sprint33/fixtures/qwen3-last-ffn-q6.gguf \
  --cli build/sprint36/ramvex-vulkan --backend vulkan --gpu-index 0 --cpu 12 --prefix-lengths 5 20 --repetitions 30
```

A suíte comparou logits e cache K/V byte a byte entre prefill serial e em pares dentro de cada backend. A medição com pesos treinados, o GGUF do WSL e o cache de arquivos frio seguem pendentes. [Validação da Sprint 36](../../docs/SPRINTS.md#sprint-36--prefill-em-pares-e-tempo-até-o-primeiro-token)

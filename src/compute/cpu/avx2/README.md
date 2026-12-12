# Kernels AVX2

## Matriz-vetor FP32

`matvec_f32_avx2` aceita os mesmos argumentos e buffers da [referência escalar](../scalar/README.md). O kernel acumula oito produtos por vetor, reduz os acumuladores e processa a cauda com FMA escalar. A multiplicação fundida e a redução mudam a ordem de arredondamento. As diferenças observadas estão no [benchmark](../../../../benchmarks/results/matvec-avx2-2026-12-12.md). [Aritmética FMA, manual Intel](https://cdrdv2-public.intel.com/843827/253665-sdm-vol-1-dec-24.pdf#page=366)

`matvec_f32_select` retorna o endereço do kernel compatível com as capacidades da thread. `matvec_f32_for_features` recebe em `EDI` uma máscara de capacidades utilizáveis e só escolhe a variante vetorial com AVX, AVX2 e FMA. Use a máscara comum às CPUs permitidas se o trabalhador puder migrar entre CPUs com recursos distintos. [Detecção e afinidade](../../../core/README.md#recursos-da-cpu)

O caminho vetorial usa a mesma arena e publica a saída depois de calcular todas as linhas. Matrizes com menos de oito colunas e projeções com operandos de magnitude acima de `2^24` usam a referência escalar. Esse limite conservador mantém a acumulação vetorial finita e preserva o tratamento escalar de NaN, infinito e overflow intermediário. A rotina restaura o `MXCSR` do chamador e limpa a parte superior dos registradores YMM antes de retornar do caminho vetorial.

## Matriz-vetor Q8_0

`matvec_q8_0_avx2` usa a mesma ABI do escalar Q8_0 e exige AVX, AVX2 e FMA utilizáveis pela thread. O kernel lê grupos de oito pesos com sinal, converte a escala FP16, desquantiza em registradores e acumula produtos em FP32. O comprimento de cada linha é múltiplo de 32 colunas. A função usa a mesma transação de arena do escalar. [ABI dos pesos Q8_0](../scalar/README.md#pesos-gguf-q8_0) · [Instrução de extensão de sinal](https://clang.llvm.org/doxygen/avx2intrin_8h.html)

Ativações com magnitude acima de `2^24` ou não finitas fazem a projeção inteira seguir o caminho escalar. Uma escala não finita devolve `-ERANGE` e preserva o destino. O FMA e a redução em paralelo podem produzir arredondamentos diferentes dos do escalar, inclusive perto de empates. [Benchmark e limites observados](../../../../benchmarks/results/matvec-q8-avx2-2026-12-12.md)

## Matriz-vetor Q4_K e Q6_K

`gguf_weight_matvec_f32_avx2` recebe uma vista GGUF validada com linhas de blocos completos de 256 pesos e a mesma ABI de `gguf_weight_matvec_f32`. Requer AVX2 com estado YMM habilitado pelo sistema. O kernel lê os blocos compactados, converte oito pesos por vez nos registradores e acumula diretamente os produtos das ativações FP32. A soma reduz dois acumuladores por linha. As multiplicações e somas são separadas, o que dispensa FMA. A redução em paralelo pode mudar o arredondamento, inclusive perto de empates.

O chamador fornece a linha temporária para os tipos encaminhados ao escalar e para ativações não finitas ou com magnitude acima de `2^24`. No caminho vetorial, uma escala não finita retorna `-ERANGE`. Linhas anteriores ao erro podem ter sido escritas no destino privado. O decoder do Qwen3 só confirma o token quando o passo inteiro termina. O kernel restaura `MXCSR` e limpa a metade superior dos registradores YMM. [Benchmark de projeções compactadas](../../../../benchmarks/results/matvec-k-avx2-2026-12-12.md)

`gguf_weight_matvec_pair_f32_avx2` recebe dois vetores contíguos de entrada e dois de saída. O tamanho de cada vetor é o número de colunas ou linhas da matriz, respectivamente. O kernel reaproveita cada grupo de oito pesos desquantizados e acumula separadamente para as duas posições. A variante escalar reaproveita uma linha, com acesso direto aos pesos F32. [Prefill do Qwen3](../../../models/qwen3/README.md#prefill-e-tempo-até-o-primeiro-token)

## Projeções BF16

As mesmas funções despacham BF16 para um kernel que converte os pesos de 16 bits em registradores. Cada lane AVX2 acumula uma linha diferente. Os produtos e as somas FP32 seguem a ordem escalar dentro de cada linha, inclusive para duas ativações contíguas. O kernel lê apenas os pesos efetivos, respeita o passo da matriz e trata as caudas de linhas e colunas. O temporário de linha do chamador fica disponível. Com MXCSR padrão, a saída e a publicação parcial em `-ERANGE` coincidem com a referência escalar. [Validação da Sprint 53](../../../docs/SPRINTS.md#sprint-53--projeções-bf16-em-avx2)

# Kernels GPU

## Matriz-vetor F32, F16 e BF16

[`matvec_f32.spvasm`](matvec_f32.spvasm) calcula `Y = A × X` com uma invocação por linha e posição. O eixo X usa grupos de 64 invocações, e o eixo Y identifica o vetor do lote. As invocações além da última linha encerram antes de acessar os buffers. A multiplicação e a soma usam `NoContraction` e percorrem as colunas na ordem do kernel escalar.

O descritor de entrada contém a matriz, seguida pelos vetores FP32 contíguos a partir do próximo múltiplo de quatro bytes. Os pesos F32 e F16 ficam em ordem de linhas. Os pesos BF16 ficam em ordem de colunas para que invocações vizinhas leiam linhas adjacentes da mesma coluna. O segundo descritor recebe uma saída FP32 por posição. As constantes push contêm a quantidade de linhas e colunas como inteiros de 32 bits. O módulo usa SPIR-V 1.0 em Vulkan 1.0. O código NASM seleciona uma fila compute e consulta os limites de grupos, invocações, constantes push e faixa de armazenamento. [Limites do Vulkan](https://docs.vulkan.org/spec/latest/chapters/limits.html)

O ponto de entrada `main` lê F32. Os pontos `f16` e `bf16` escolhem a metade baixa ou alta de cada palavra pelo índice absoluto do peso. O F16 usa `UnpackHalf2x16` com um viés para pesos de expoente zero e subtrai esse viés em FP32. O BF16 desloca o peso por 16 bits e reinterpreta o resultado como FP32. Quando um operando é subnormal em FP32, os caminhos F16 e BF16 deslocam o fator de escala para preservar produtos normais. Os buffers e a aritmética do shader usam tipos de 32 bits. [Conversões GLSL.std.450](https://registry.khronos.org/SPIR-V/specs/unified1/GLSL.std.450.html) · [Recursos de shaders Vulkan](https://docs.vulkan.org/guide/latest/extensions/shader_features.html)

A suíte compara oito formas, de 1×1 a 512×64, com `matvec_f32_scalar` e verifica o fim do buffer pelo mapa da GPU. [Executar no host e no Compose](../vulkan/README.md#matriz-vetor-fp32) · [Registro da Sprint 19](../../../../docs/SPRINTS.md#sprint-19--matriz-vetor-fp32-na-gpu)

## Matriz-vetor Q8_0

Cada grupo de 32 invocações calcula uma linha para uma posição. Cada invocação extrai um peso com sinal por bloco GGUF, converte a escala FP16 e acumula sua parcela em FP32. As parcelas são somadas por redução em árvore em 128 bytes de memória do grupo. Cada etapa usa uma barreira de execução e de memória no escopo do grupo. [Shader em SPIR-V Assembly](matvec_q8_0.spvasm) · [Barreiras SPIR-V](https://docs.vulkan.org/glsl/latest/chapters/spirvmappings.html)

O formato de entrada guarda a matriz compactada de 34 bytes por bloco. As ativações começam no múltiplo de quatro seguinte aos pesos. Os acessos ao mapa usam palavras de 32 bits, e `UnpackHalf2x16` converte a escala para FP32. O módulo SPIR-V 1.0 usa a capacidade `Shader` e memória compartilhada, com limites conferidos na inicialização. A ordem da redução pode alterar o arredondamento em relação à CPU. [Contrato Vulkan](../vulkan/README.md#matriz-vetor-q8_0) · [Ambiente SPIR-V do Vulkan](https://docs.vulkan.org/spec/latest/appendices/spirvenv.html)

Para vocabulários largos, o host distribui as linhas pelos eixos X e Z. O shader calcula a linha como `WorkgroupId.z × NumWorkgroups.x + WorkgroupId.x`. Todos os membros dos grupos excedentes saem antes do acesso aos mapas e das barreiras. O eixo Y continua selecionando a posição do lote. Use o SPIR-V gerado a partir da versão atual deste shader ao fornecer binários ao Compose. [NumWorkgroups](https://docs.vulkan.org/refpages/latest/refpages/source/NumWorkgroups.html) · [vkCmdDispatch](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdDispatch.html)

## Matriz-vetor Q4_0

O ponto de entrada `q4_0` usa o mesmo módulo SPIR-V do Q8_0. Em cada bloco GGUF de 18 bytes, a escala FP16 precede 16 bytes de nibbles. Os nibbles baixos correspondem às colunas 0 a 15 e os altos às colunas 16 a 31. Cada invocação extrai um nibble e calcula `(q - 8) × d` em FP32 antes de multiplicar pela ativação. O despacho e a redução são compartilhados com Q8_0. [Layout GGML](https://github.com/ggml-org/ggml/blob/master/src/ggml-common.h) · [ABI e validação](../vulkan/README.md#matriz-vetor-q4_0)

## Matriz-vetor Q4_K, Q5_K e Q6_K

O módulo tem três pontos de entrada. Cada grupo de 32 invocações percorre uma linha, com oito passos por bloco de 256 elementos. Q4_K e Q5_K leem as duas escalas FP16, recompõem as subescalas de seis bits e aplicam a escala e o mínimo a cada grupo de 32 elementos. Q5_K combina os quatro bits baixos com o quinto bit, armazenado em 32 bytes antes dos nibbles. Q6_K recompõe os valores de seis bits e multiplica cada grupo de 16 elementos por sua escala com sinal e pela escala FP16 do bloco. A leitura usa palavras de 32 bits para acessar os pesos compactados. [Layout de blocos do GGML](https://github.com/ggml-org/ggml/blob/master/src/ggml-common.h) · [Módulo SPIR-V Assembly](matvec_k.spvasm)

Os pontos compartilham o despacho X/Z, a associação das posições ao eixo Y e a redução em FP32. O host completa o alinhamento de quatro bytes depois dos pesos e valida os campos FP16 antes de vincular a matriz. O acúmulo paralelo pode arredondar de forma diferente do escalar. [ABI e validação](../vulkan/README.md#matriz-vetor-q4_k-q5_k-e-q6_k)

## Inferência integral do Qwen3 denso

[`qwen3_full.spvasm`](qwen3_full.spvasm) usa grupos de 32 invocações e recebe uma operação e seus deslocamentos nas constantes push. O primeiro conjunto de descritores vincula a faixa de pesos compactados e o buffer de trabalho com entrada, ativações, logits e o par status/ID. O segundo conjunto vincula o cache K/V das camadas do grupo atual. A GPU executa projeções, normalização, RoPE, atenção agrupada, SwiGLU, somas residuais e argmax. As projeções e reduções usam FP32 e acumulam em árvore, com arredondamento que pode diferir da referência escalar.

O host grava dois buffers de comandos, um completo e um para posições intermediárias do prompt. Barreiras compute encadeiam as operações que usam o mesmo estado. O runtime confirma uma posição após a fence e a verificação de status. [Sincronização do Vulkan](https://docs.vulkan.org/spec/latest/chapters/synchronization.html) · [Uso na CLI](../../../models/qwen3/README.md#inferência-integral-via-vulkan)

Cada projeção de uma matriz repartida grava linhas contíguas na posição correspondente do vetor de saída. O argmax recebe todos os logits após a última fatia. Nos embeddings, os parâmetros informam a primeira linha e a quantidade de linhas da faixa. O shader compara o ID com esse intervalo antes de ler qualquer peso e apenas a faixa correspondente grava a ativação.

A projeção de valores e a rotação de chaves escrevem no buffer de cache do grupo vinculado. A atenção lê K/V desse mesmo buffer. Os índices de cache são relativos ao grupo, com uma região K e outra V por camada e posições contíguas em cada região. Os conjuntos de pesos e cache são vinculados independentemente no mesmo layout do pipeline. [Vínculo de conjuntos Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdBindDescriptorSets.html)

Quando a camada é repartida por posições, o shader armazena o K/V atual na faixa que contém sua posição. As pontuações usam a posição global na área de trabalho e a posição local ao ler K. Um despacho normaliza as pontuações de todo o prefixo causal por cabeça. Os despachos seguintes aplicam V em ordem crescente de posição, retomando o acumulador da faixa anterior. Faixas posteriores ao token atual ficam fora do cálculo. [Sincronização entre despachos](https://docs.vulkan.org/spec/latest/chapters/synchronization.html)

Quando o conjunto de pontuações excede a área de trabalho, a gravação percorre blocos de até 64 posições dentro das faixas de K/V. Cada bloco reaproveita os índices de pontuação a partir de zero. Por cabeça, o shader preserva o maior valor observado, a soma das exponenciais e o numerador ponderado até o bloco anterior. Um novo máximo reescala a soma e o numerador anteriores. A saída é dividida pelo denominador ao terminar o último bloco causal. O cache guarda cada posição em seu buffer e o host mantém uma submissão por token. [Softmax incremental](https://arxiv.org/abs/1805.02867) · [Atenção em blocos](https://arxiv.org/abs/2205.14135)

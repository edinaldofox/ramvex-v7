# Matriz-vetor escalar em CPU

## Pesos FP32

`matvec_f32_scalar` calcula `Y = A × X` em NASM x86-64. A matriz é contígua em ordem de linhas. Os vetores são contíguos e os três ponteiros FP32 exigem alinhamento de quatro bytes. O chamador fornece regiões válidas para `rows × cols` elementos em `A`, `cols` em `X` e `rows` em `Y`.

| Registrador SysV AMD64 | Argumento |
|---|---|
| `rdi` | Ponteiro para `Arena` inicializada, alinhada a oito bytes e de posse exclusiva do worker durante a chamada. |
| `rsi` | Saída `Y`. |
| `rdx` | Matriz `A`. |
| `rcx` | Vetor `X`. |
| `r8` | Número positivo de linhas. |
| `r9` | Número positivo de colunas. |

O worker pode reutilizar a mesma arena em chamadas sucessivas. Cada chamada abre um checkpoint, reserva `rows × 4` bytes com alinhamento de 16 bytes e calcula toda a saída nesse temporário. O alinhamento pode consumir até 15 bytes adicionais. A função só copia o resultado quando todas as linhas estão prontas e recupera o temporário com rollback. A saída pode sobrepor as entradas porque a cópia ocorre após todas as leituras. Operandos alocados nessa arena devem estar na região ocupada antes do checkpoint e separados do descritor.

Cada linha acumula da primeira à última coluna com multiplicação e soma arredondadas separadamente em FP32, para o valor mais próximo com empate para o par. O `MXCSR` do chamador é restaurado. Uma linha com `NaN` ou infinito interrompe a operação. Chamadas simultâneas exigem arenas independentes ou posse sincronizada pelo chamador.

| Retorno em `rax` | Significado |
|---|---|
| `0` | Saída gravada e temporário liberado. |
| `-EINVAL` | Ponteiro nulo ou desalinhado, dimensão zero ou arena inativa. |
| `-EOVERFLOW` | Overflow no cálculo de um tamanho ou endereço. |
| `-EBUSY` | A arena já tem um checkpoint ativo. |
| `-ENOSPC` | A capacidade livre é insuficiente, incluindo o preenchimento para alinhamento. |
| `-ERANGE` | Uma linha produziu resultado não finito. |

Esses erros preservam o conteúdo de `Y`. Um erro após abrir o checkpoint também restaura o cursor da arena.

## Pesos GGUF Q8_0

`matvec_q8_0_scalar` usa a mesma ABI, com `A` apontando para linhas compactas de blocos Q8_0. Cada bloco guarda uma escala FP16 little-endian e 32 inteiros de 8 bits com sinal. `cols` deve ser múltiplo de 32, e `A` precisa cobrir `rows × (cols / 32) × 34` bytes. O endereço de `A` aceita qualquer alinhamento. `X` e `Y` continuam em FP32 com alinhamento de quatro bytes. [Layout Q8_0 do GGML](https://github.com/ggml-org/ggml/blob/master/src/ggml-common.h#L2523-L2533)

O kernel desquantiza cada peso em registradores, multiplica pela ativação e acumula na ordem das colunas com as mesmas regras do escalar FP32. Usa `rows × 4` bytes temporários, mais o preenchimento da arena. A escala pode ser negativa, zero ou subnormal. Escala ou resultado não finito retorna `-ERANGE` e preserva toda a saída. [Desquantização de referência do GGML](https://github.com/ggml-org/ggml/blob/master/src/ggml-quants.c#L2950-L2970)

## Atenção causal escalar FP32

`attention_f32_scalar` calcula a saída de uma cabeça para uma consulta `Q`. Usa o produto `Q · K / sqrt(largura)` e a média de `V` ponderada pelo softmax. A posição é inclusiva e a função percorre os pares confirmados desde o índice zero até essa posição. [Atenção por produto escalar, seção 3.2.1](https://arxiv.org/html/1706.03762#S3.SS2.SSS1)

| Registrador SysV AMD64 | Argumento |
|---|---|
| `rdi` | `KvCache` ativo, estável durante a chamada, com vetores do mesmo comprimento. |
| `rsi` | `Arena` de trabalho inicializada e exclusiva do worker, separada da arena do cache. |
| `rdx` | Consulta `Q` em FP32. |
| `rcx` | Saída `Y` em FP32. |
| `r8` | Índice iniciado em zero de uma posição confirmada. |
| `r9` | Largura positiva de Q, K, V e Y em elementos FP32. |

Os descritores exigem alinhamento de oito bytes e Q e Y exigem quatro. A saída pode sobrepor Q e deve ficar fora do mapa do cache. O chamador fornece os intervalos válidos, separados dos descritores e do temporário. Quando Q ou Y estão na arena de trabalho, devem pertencer ao prefixo alocado antes da chamada. Vários workers podem ler um cache estável com arenas de trabalho próprias e saídas independentes.

A arena de trabalho usa `16 × (posição + 1 + largura)` bytes, mais até 15 de preenchimento para alinhamento. O kernel salva as pontuações e referências de V, subtrai o máximo antes da exponencial e usa soma compensada FP64 nas reduções. A exponencial usa redução por `ln(2)` e um polinômio de grau 12. Argumentos abaixo de `-708` têm peso zero. A função converte a saída para FP32 após normalizar, restaura o `MXCSR` do chamador e recupera o temporário com rollback.

O retorno é `0` no sucesso. `-ENOENT` indica posição fora do prefixo confirmado. `-EINVAL` indica argumento inválido, desalinhamento, largura incompatível ou saída sobre o mapa do cache. `-EOVERFLOW` indica overflow em tamanho ou endereço. `-ERANGE` indica resultado não finito na pontuação ou em uma componente de saída. Checkpoint ocupado e capacidade insuficiente da arena propagam `-EBUSY` e `-ENOSPC`. Esses erros preservam `Y` e o estado da arena de trabalho.

A tolerância da suíte é `|obtido - referência| ≤ 10⁻⁶ × (1 + |referência|)`. O teste em Assembly recalcula K e V de vetores sintéticos a cada posição e usa exponencial x87 como referência independente. [Registro da Sprint 7](../../../../docs/SPRINTS.md#sprint-7--atenção-causal-escalar-em-cpu)

`attention_f32_scalar_draft` tem a mesma ABI e inclui pares provisórios até a posição informada. O chamador mantém posse exclusiva do cache durante a consulta. O [bloco Transformer escalar](../../../models/dense/README.md) usa essa variante para incluir o token atual antes do commit.

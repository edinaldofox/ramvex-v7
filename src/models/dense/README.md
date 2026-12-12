# Bloco Transformer escalar

`transformer_block_f32_scalar` executa um token de um bloco de referência em NASM x86-64. O bloco usa uma cabeça, RMSNorm antes da atenção e do feed-forward, conexões residuais e ReLU. Os pesos e vetores são FP32 e o descritor tem um `epsilon` positivo compartilhado pelas duas normalizações. [Atenção e feed-forward](https://arxiv.org/html/1706.03762#S3) · [RMSNorm](https://arxiv.org/abs/1910.07467)

O `TransformerBlockF32` de `include/transformer.inc` fornece largura `d`, largura intermediária `h`, duas escalas de comprimento `d`, matrizes `Wq`, `Wk`, `Wv` e `Wo` de `d × d`, `W1` de `h × d` e `W2` de `d × h`. As matrizes são contíguas por linhas. As projeções são lineares e os resíduos usam soma componente a componente.

| Registrador SysV AMD64 | Argumento |
|---|---|
| `rdi` | Descritor de pesos `TransformerBlockF32`. |
| `rsi` | Cache KV da camada, com espaço para o token e vetores de `4 × d` bytes. |
| `rdx` | Arena temporária do bloco. |
| `rcx` | Arena própria dos kernels chamados pelo bloco. |
| `r8` | Entrada FP32 de comprimento `d`. |
| `r9` | Saída FP32 de comprimento `d`. |

Os descritores exigem alinhamento de oito bytes. Pesos, entrada e saída exigem quatro. O chamador fornece regiões válidas e mantém posse exclusiva do cache e das duas arenas distintas durante a operação. A saída pode sobrepor a entrada, deve ficar fora do mapa KV e deve ter vida útil própria. Pesos, descritores e área temporária permanecem separados da saída.

A sequência de cálculo é `n = RMSNorm(x)`, projeções Q/K/V de `n`, atenção causal com o par atual provisório, `r = x + Wo × atenção`, e `y = r + W2 × ReLU(W1 × RMSNorm(r))`. O bloco confirma um par K/V depois que todas as etapas terminam. Em caso de falha, descarta o par provisório e preserva a saída, o prefixo confirmado e o estado anterior das arenas. A atenção normal continua lendo o prefixo confirmado. [Contrato da atenção escalar](../../compute/cpu/scalar/README.md#atenção-causal-escalar-fp32) · [Contrato do cache KV](../../memory/core/README.md#cache-kv-de-cpu)

`transformer_block_f32_scalar_draft` recebe os mesmos argumentos e entrega a ativação com o par K/V ainda provisório. No sucesso, o chamador fecha a transação com commit de um par ou rollback. A sessão incremental usa esse contrato para confirmar o par depois de calcular os logits. [Sessão de inferência](../../inference/README.md#abi)

A arena do bloco precisa de `4 × (3d + h)` bytes livres e a arena dos kernels precisa do maior valor entre `4d`, `4h` e `16 × (d + comprimento_do_prefixo_após_o_append)`. Cada arena pode precisar de até 15 bytes adicionais de preenchimento. O bloco reutiliza os temporários de K e V após anexar o par ao cache e restaura o `MXCSR` do chamador.

O retorno é `0` no sucesso. `-EINVAL` indica argumentos, largura ou epsilon inválidos. `-EOVERFLOW` indica overflow e `-ERANGE` indica valores não finitos durante o cálculo. `-ENOSPC` indica falta de espaço no cache ou em uma arena e `-EBUSY` indica checkpoint ocupado. Outros erros do cache ou dos kernels são propagados.

O escopo validado usa uma camada de referência e pesos sintéticos. [Registro da Sprint 8](../../../docs/SPRINTS.md#sprint-8--primeiro-bloco-transformer-escalar)

## Perfil GGUF `ramvex`

O perfil tem uma camada, uma cabeça de atenção, embeddings de posição absoluta armazenados no arquivo e uma projeção linear de saída. O carregador usa `general.architecture = "ramvex"` e exige os 11 tensores FP32 abaixo em GGUF v3 little-endian. A busca usa o nome completo. As dimensões estão na ordem GGUF, com o primeiro eixo contíguo. `d` é a largura da ativação, `h` é a largura intermediária, `v` é o tamanho do vocabulário e `p` é a capacidade de posições. As duas RMSNorm usam `epsilon = 10⁻⁵`. [Especificação GGUF](https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) · [Embeddings de posição absoluta](https://arxiv.org/html/1706.03762#S3.SS5)

| Tensor | Dimensões |
|---|---|
| `token_embd.weight` | `[d, v]` |
| `position_embd.weight` | `[d, p]` |
| `blk.0.attn_norm.weight` | `[d]` |
| `blk.0.attn_q.weight`, `blk.0.attn_k.weight`, `blk.0.attn_v.weight`, `blk.0.attn_output.weight` | `[d, d]` |
| `blk.0.ffn_norm.weight` | `[d]` |
| `blk.0.ffn_up.weight` | `[d, h]` |
| `blk.0.ffn_down.weight` | `[h, d]` |
| `output.weight` | `[d, v]` |

`dense_model_map_fd` recebe em `rdi` um `DenseModelF32` zerado, definido em `include/dense_model.inc`, e em `esi` um fd emprestado. Ao retornar `0`, o descritor referencia os pesos diretamente no mapa de somente leitura. O chamador pode fechar o fd e mantém o arquivo estável até `dense_model_unmap` com o descritor em `rdi`. O mapeamento e a liberação requerem posse exclusiva do descritor. As operações retornam `0` ou `-errno`. [Leitor GGUF](../gguf/README.md) · [CLI e ABI de inferência](../../inference/README.md)

# Inferência escalar a partir de GGUF

O GGUF treinado de Stories260K roda em CPU com [`stories-complete`](../models/stories260k/README.md#completar-um-prompt-de-texto) para texto ou [`stories-generate`](../models/stories260k/README.md#gerar-a-partir-de-ids) para IDs. A demonstração abaixo usa o perfil sintético `ramvex`.

Para identificar um arquivo antes de escolher o comando, execute `ramvex gguf-info <modelo.gguf>`. Use `qwen3-generate` para inferência em CPU com Qwen3 denso a partir de IDs do vocabulário. As demonstrações `next-token` e `generate` desta página usam o perfil sintético `ramvex`. [Formato da inspeção](../models/gguf/README.md#inspecionar-um-gguf) · [Qwen3 denso](../models/qwen3/README.md)

Na raiz do projeto, a demonstração compila o runtime, monta um GGUF sintético e prevê o próximo ID para o prefixo `1 3 0`.

~~~bash
docker compose exec -T dev make -s demo
~~~

O comando imprime `2`. No host, `make -s demo` gera o arquivo em `build/dense_demo.gguf`. Com esse arquivo ou outro do [perfil GGUF `ramvex`](../models/dense/README.md#perfil-gguf-ramvex), execute a CLI diretamente.

~~~bash
./build/ramvex next-token build/dense_demo.gguf 1 3 0
~~~

Para gerar cinco IDs a partir do mesmo prefixo, execute o comando abaixo. Cada ID aparece em uma linha. Nesse exemplo, a sequência é `2 4 2 0 2`.

~~~bash
./build/ramvex generate build/dense_demo.gguf 5 1 3 0
~~~

A entrada usa IDs decimais a partir de zero. O prefixo é processado uma vez. A sessão reaproveita o cache KV e as duas arenas de trabalho ao alimentar cada novo ID no Transformer. O maior logit determina a escolha greedy. Em caso de empate, vence o menor ID.

`generate` usa a quantidade explícita, sem tratamento de EOS. O prefixo mais os IDs gerados, exceto o último, precisa caber na tabela de posições. O último ID é previsto a partir da última posição consumida.

A CLI retorna `0` no sucesso, `2` para uso incorreto ou sintaxe inválida e `1` para falha ao abrir ou executar o modelo. Erros de entrada e cálculo são enviados à saída de erro. Se um passo falhar durante a geração, a saída pode conter os IDs já emitidos.

## ABI

`dense_model_next_token` recebe um `DenseModelF32` mapeado em `rdi`, um vetor de IDs `uint64_t` em `rsi`, o número de IDs em `rdx` e o endereço gravável do próximo ID em `rcx`. Descritor, IDs e saída exigem alinhamento de oito bytes. O chamador mantém o descritor e os pesos estáveis, fornece a saída separada e aguarda todas as chamadas antes de fechar o mapa.

Para o decode incremental, use um `DenseDecodeF32` zerado de `include/dense_decode.inc`. A sessão pertence a uma sequência. Ela exige posse exclusiva e permanece vinculada ao mesmo `DenseModelF32`. Sessões independentes podem compartilhar os pesos mapeados. Destrua cada sessão antes de fechar o modelo.

| Função | Argumentos SysV AMD64 | Efeito no sucesso |
|---|---|---|
| `dense_decode_init` | Sessão em `rdi`, modelo em `rsi` e capacidade de posições da sessão em `rdx`. | Reserva um cache KV e duas arenas de trabalho. |
| `dense_decode_prefill` | Sessão vazia em `rdi`, vetor de IDs `uint64_t` em `rsi`, tamanho em `rdx` e saída em `rcx`. | Consome o prefixo e escreve o próximo ID. |
| `dense_decode_push` | Sessão em `rdi`, ID consumido em `rsi` e endereço de saída em `rdx`. Passe zero em `rdx` para omitir a projeção de saída. | Anexa um par K/V e escreve o próximo ID quando solicitado. |
| `dense_decode_destroy` | Sessão em `rdi`. | Libera os mapas e zera a sessão. Aceita uma sessão já zerada. |

Descritores, vetor de IDs e saída exigem alinhamento de oito bytes. Mantenha a saída gravável separada do modelo e da memória da sessão. As funções retornam `0` ou `-errno`. `-EINVAL` indica argumento ou ID inválido, `-ENOSPC` indica limite de posições e `-EBUSY` indica sessão já inicializada ou prefill com cache ocupado. Erros de overflow, alocação e cálculo são propagados.

O par K/V fica provisório até que o passo termine. Falhas em `dense_decode_push` preservam o prefixo confirmado e o ID de saída. O prefill valida todos os IDs antes de começar e preserva os passos já concluídos se um cálculo falhar. As operações de inferência restauram o `MXCSR`. Se a destruição falhar, repita `dense_decode_destroy` para liberar os mapas restantes. [Testes da Sprint 10](../../docs/SPRINTS.md#sprint-10--decode-incremental-com-cache-kv-persistente)

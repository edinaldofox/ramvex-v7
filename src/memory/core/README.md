# Arena de memória

A arena da F1 usa um mapeamento anônimo privado com permissão de leitura e escrita. Cada alocação avança um cursor em ordem crescente. A capacidade lógica é o tamanho solicitado pelo chamador, mesmo quando o kernel arredonda o mapeamento por página.

Reserve espaço para `Arena_size`, zere o descritor e mantenha-o fora da região mapeada. O descritor é de posse exclusiva e tem um único checkpoint ativo. Para transferir a posse entre threads, sincronize a transferência e encerre os acessos pendentes aos buffers que serão descartados antes de chamar `arena_rollback` ou `arena_destroy`.

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `arena_init` | `rdi` descritor, `rsi` capacidade em bytes | `0` no sucesso. Capacidade zero retorna `-EINVAL` e uma arena ativa retorna `-EBUSY`. |
| `arena_alloc` | `rdi` descritor, `rsi` tamanho positivo, `rdx` alinhamento em potência de dois | Endereço em `rax` ou `-EINVAL`, `-EOVERFLOW`, `-ENOSPC`. O endereço absoluto é alinhado e o preenchimento consome capacidade. |
| `arena_checkpoint` | `rdi` descritor | Grava o cursor. Retorna `0` ou `-EBUSY` se já houver checkpoint ativo. |
| `arena_commit` | `rdi` descritor | Consome o checkpoint e preserva as alocações. Retorna `0` ou `-EINVAL` se faltar checkpoint ativo. |
| `arena_commit_prefix` | `rdi` descritor, `rsi` offset final | Consome o checkpoint e conserva as alocações até o offset. Retorna `-EINVAL` se faltar checkpoint ou o offset estiver fora do intervalo entre a marca e o cursor. |
| `arena_rollback` | `rdi` descritor | Consome o checkpoint, restaura o cursor e invalida as alocações posteriores à marca. Retorna `0` ou `-EINVAL` se faltar checkpoint ativo. |
| `arena_destroy` | `rdi` descritor | Desmapeia a região, zera o descritor e retorna `0`. Aceita um descritor já zerado. |

Ponteiro de descritor nulo retorna `-EINVAL`. Alocação, checkpoint, commit e rollback também exigem uma arena inicializada. Falhas de `mmap` ou `munmap` propagam `-errno` do kernel. Em caso de erro, o descritor é preservado. O rollback permite reutilizar os bytes descartados, que podem conter dados da alocação anterior.

Em `arena_commit_prefix`, o chamador fornece a fronteira de uma alocação válida e encerra todo acesso às alocações que serão descartadas.

## Cache KV de CPU

Cada `KvCache` armazena o prefixo confirmado de uma sequência em uma camada. O chamador define os bytes de cada vetor, os tokens por bloco e a capacidade máxima em tokens. K e V têm o mesmo comprimento e são copiados como bytes. O descritor começa zerado e fica fora do mapa.

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `kv_cache_init` | `rdi` cache zerado, `rsi` bytes por vetor, `rdx` tokens por bloco, `rcx` capacidade em tokens. | Reserva o espaço virtual em uma arena própria. Os três tamanhos devem ser positivos. |
| `kv_cache_append` | `rdi` cache, `rsi` K, `rdx` V, `rcx` comprimento de cada vetor em bytes. | Copia o par no próximo índice. Depois das duas cópias, incrementa a contagem provisória com checkpoint ativo ou a confirmada fora de uma transação. |
| `kv_cache_get` | `rdi` cache, `rsi` índice iniciado em zero, `rdx` destino `KvEntry`. | Devolve uma vista somente leitura do par confirmado e seu comprimento em bytes. |
| `kv_cache_get_draft` | Mesmos argumentos de `kv_cache_get`. | Devolve uma vista do par no prefixo confirmado ou provisório. |
| `kv_cache_checkpoint` | `rdi` cache. | Abre uma transação de posse exclusiva. |
| `kv_cache_commit` | `rdi` cache, `rsi` quantidade provisória aceita desde o checkpoint. | Confirma a quantidade inicial aceita, descarta o sufixo e consome a marca. Aceita zero para descarte total. |
| `kv_cache_rollback` | `rdi` cache. | Descarta todos os pares provisórios e consome a marca. |
| `kv_cache_destroy` | `rdi` cache. | Libera a arena, invalida as vistas e zera o descritor. Aceita um cache já zerado. |

Os descritores exigem alinhamento de oito bytes. As funções retornam `0` no sucesso. `-EINVAL` indica argumento inválido, cache inativo, fechamento sem checkpoint ou aceitação acima do rascunho. `-EOVERFLOW` indica overflow aritmético, `-EBUSY` indica inicialização repetida ou segundo checkpoint, `-ENOSPC` indica capacidade esgotada e `-ENOENT` indica índice fora do prefixo visível para a consulta. Erros de alocação e liberação da arena propagam `-errno`.

Cada vetor ocupa um stride arredondado para 16 bytes. Cada token ocupa dois strides consecutivos, K seguido de V. A reserva virtual é `capacidade × 2 × stride`. O primeiro token de cada bloco aloca o bloco na arena e o último bloco pode ser menor. Os endereços de pares confirmados ficam estáveis durante a expansão. Em caso de falha, os pares confirmados e a contagem são preservados.

`token_count` conta os pares confirmados e `pending_count` conta os provisórios. A soma consome a capacidade configurada. O commit parcial retém os blocos que contêm pares aceitos, inclusive o último bloco ocupado. O espaço disponível no fim desse bloco e nos blocos descartados pode ser usado pela próxima chamada. O rollback restaura o cursor do checkpoint. Os dois caminhos preservam os dados já confirmados e a reserva virtual permanece com o cache.

O chamador mantém as regiões de entrada válidas durante a cópia. As entradas podem apontar para pares anteriores do mesmo cache. `kv_cache_get` empresta os ponteiros confirmados até a destruição. Use posse exclusiva do checkpoint até seu fechamento e sincronize as consultas com o escritor. Vistas provisórias expiram ao fechar o checkpoint, inclusive as que correspondem a pares aceitos. Encerre seus acessos antes de commit ou rollback e consulte novamente os pares aceitos. Aguarde todos os leitores antes da destruição. Cada sequência e camada tem seu próprio `KvCache`.

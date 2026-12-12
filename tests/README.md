# Testes

`make test` roda o teste de inicialização e as suítes da arena, da multiplicação matriz-vetor, do leitor GGUF, do cache KV, das transações especulativas, da atenção causal, do bloco Transformer e da CLI de inferência. No container em execução, use `docker compose exec -T dev make test`.

A suíte verifica argumentos inválidos, `mmap` com erro real, liberação do mapa via `mincore`, reabertura, alinhamento até 64 KiB, esgotamento da capacidade lógica e overflow. Também valida que falhas preservam o cursor, que o rollback reaproveita o espaço e preserva o prefixo e que o commit mantém os dados. Dois descritores ativos exercitam a independência entre arenas.

No host com `strace` disponível, `strace -e trace=mmap,munmap,mincore ./build/arena_test` mostra o ciclo dos mapeamentos após `make test`.

A suíte da multiplicação matriz-vetor verifica resultados FP32, alinhamento, cálculo de tamanhos e endereços, recuperação após falta de espaço e preservação da saída quando há erro. Exercita sobreposição de buffers, saída alocada antes do checkpoint, política de arredondamento, restauração de `MXCSR` e 32 chamadas consecutivas no limite exato da arena. `strace -qq -c -e trace=mmap,munmap ./build/matvec_test` mostra o mapeamento e a liberação das duas arenas usadas pelo teste.

A suíte GGUF gera arquivos pequenos a partir de `tests/fixtures/gguf.asm`. Confere offsets absolutos, dimensões, bytes dos pesos FP32 e FP16, alinhamento padrão e explícito e o ciclo do mapa com o fd emprestado. Também verifica 388 truncamentos, campos fora dos limites, intervalos sobrepostos, overflow, tipos fora do escopo e descritores de arquivos não regulares.

A suíte do cache KV confirma a alocação sob demanda de três blocos, incluindo o último bloco parcial. Confere os bytes de todos os pares após esgotar a capacidade, os endereços estáveis, os índices fora do prefixo, erros de tamanho e overflow, a falha real de `mmap`, a independência de dois caches e a liberação. No host, `strace -e trace=mmap,munmap,mincore ./build/kv_cache_test` mostra a reserva e a liberação das arenas.

A suíte do KV especulativo verifica checkpoint exclusivo, visibilidade provisória, capacidade cheia, aceitação total e parcial, descarte total e reuso de blocos. Uma projeção FP32 em vocabulário sintético confirma os mesmos cinco pares K/V e o próximo token EOS nos caminhos especulativo e convencional. `strace -e trace=mmap,munmap ./build/kv_speculation_test` mostra os mapeamentos de criação e liberação dos caches e da arena temporária.

A suíte de atenção causal compara cinco posições que atravessam três blocos com uma referência que recalcula K e V. Verifica exclusão de pares provisórios e futuros, proteção do mapa KV, restauração da arena e do `MXCSR`, cancelamento com valores extremos, tamanho insuficiente e rejeição de valores não finitos. A tolerância é `10⁻⁶ × (1 + |referência|)` por componente.

A suíte do bloco Transformer compara a saída e os pares K/V de cinco tokens com resultados de referência, com a mesma tolerância. Verifica a consulta ao par atual provisório, a passagem entre blocos, o uso da saída sobre a entrada e o rollback quando falta espaço após o append ou quando a segunda projeção do feed-forward produz um valor não finito. `strace -qq -c -e trace=mmap,munmap ./build/transformer_block_test` mostra as reservas das arenas e do cache e as liberações no ciclo da suíte.

A suíte da CLI monta o GGUF sintético de `tests/fixtures/dense_demo.asm`. Confere sete previsões, incluindo prefixos que cruzam blocos KV, o limite da tabela de posições e o desempate entre logits iguais. Verifica a rejeição de IDs inválidos, contexto longo, arquivo truncado, arquitetura incompatível, tensor com nome, tipo ou dimensão incompatível e peso não finito. `make -s demo` roda a demonstração desse mesmo perfil.

`make test-vulkan` roda separadamente a suíte da GPU. Ela verifica oito transferências entre 1 e 65.539 bytes, compara os bytes, confere que os mapas se mantêm estáveis e exercita a recusa de submissão com faixa ocupada e a destruição com operação pendente. [Comando Compose e camada de validação](../src/compute/gpu/vulkan/README.md#executar-os-testes).

Os testes de kernels adicionais e sampling entram com esses módulos.

# Testes

O runtime é escrito em NASM x86-64 e os kernels da GPU em SPIR-V Assembly. Os scripts Python executam referências numéricas e benchmarks externos. `make test` e os alvos de teste Vulkan exercitam os binários Assembly sem usar Python.

A suíte `gguf-info` usa metadados sintéticos Qwen3 com um tensor FP32 ou Q4_K. Confere que a inspeção retorna arquitetura, tipo predominante e tokenizer e que a geração retorna incompatibilidade em ambos os casos. Também cobre metadados repetidos, truncamento, tipo de metadado inválido, caminho ausente, FIFO, limite de exibição e o erro por executar o binário com o caminho do GGUF no lugar de um subcomando.

`make test` roda o teste de inicialização e as suítes da arena, da multiplicação matriz-vetor, do leitor GGUF, do cache KV, das transações especulativas, da atenção causal, do bloco Transformer e da CLI de inferência. No container em execução, use `docker compose exec -T dev make test`.

A suíte de CPU executa a detecção nativa e simula 16 cenários de CPUID e XGETBV com a mesma rotina NASM. Verifica a ordem das sondagens, as folhas ausentes, XMM e YMM, AVX2 e FMA independentes e preservação de RBX. O teste da CLI `cpu-info` confere o formato e o erro por argumentos extras. [ABI e saída](../src/core/README.md#recursos-da-cpu)

A suíte verifica argumentos inválidos, `mmap` com erro real, liberação do mapa via `mincore`, reabertura, alinhamento até 64 KiB, esgotamento da capacidade lógica e overflow. Também valida que falhas preservam o cursor, que o rollback reaproveita o espaço e preserva o prefixo e que o commit mantém os dados. Dois descritores ativos exercitam a independência entre arenas.

No host com `strace` disponível, `strace -e trace=mmap,munmap,mincore ./build/arena_test` mostra o ciclo dos mapeamentos após `make test`.

A suíte da multiplicação matriz-vetor verifica resultados FP32, alinhamento, cálculo de tamanhos e endereços, recuperação após falta de espaço e preservação da saída quando há erro. Exercita sobreposição de buffers, saída alocada antes do checkpoint, política de arredondamento, restauração de `MXCSR` e 32 chamadas consecutivas no limite exato da arena. `strace -qq -c -e trace=mmap,munmap ./build/matvec_test` mostra o mapeamento e a liberação das duas arenas usadas pelo teste.

A suíte AVX2 confere a seleção para todas as combinações de bits de capacidade e, quando aplicável, um caso de FMA com cauda desalinhada, aliasing, restauração de `MXCSR`, falta de espaço, checkpoint ocupado e rollback após NaN ou overflow. A suíte de Stories260K exercita quatro continuações e um erro de cálculo com `--backend avx2`. O teste externo com `--avx2` compara logits, IDs e K/V com uma sessão escalar usando os pesos treinados.

A suíte Q8_0 compara uma matriz de dois blocos por linha com pesos FP32 desquantizados e exercita peso sem alinhamento, escalas normais e subnormais, aliasing, overflow, falta de espaço, checkpoint ocupado e ausência de saída parcial. As suítes de CLI conferem verificação greedy, amostragem, janela, contexto cheio, uso de CPU ao pedir Vulkan e rejeição de uma escala NaN. O teste externo com `--q8` gera a variante com pesos treinados e verifica logits, IDs, cache KV e rollback. [Executar a comparação](../src/models/stories260k/README.md#comparar-com-a-referência-cpu)

A suíte AVX2 testa no Q8_0 um cancelamento que distingue a redução vetorial da escalar. Também cobre fallback para ativações grandes, aliasing, desquantização de escala subnormal e ausência de publicação após uma escala NaN na última linha. `--q8 --avx2` valida a precisão da projeção vetorial nos mesmos pesos Q8_0 e confere IDs e cache KV em três sessões concorrentes.

`make test-vulkan-compute` cobre Q8_0 com pesos desalinhados, preenchimento após um único bloco, lotes, limites de despacho, escala inválida e escala subnormal. `make test-vulkan-stories` cobre Q8_0 com janela em lote, amostragem, timeout, ICD ausente e ausência de texto parcial se os pesos estiverem inválidos. O teste externo com `--q8 --vulkan` compara logits, IDs, cache KV e rollback com os pesos treinados. [Comandos da Sprint 27](../docs/SPRINTS.md#sprint-27--projeção-q8_0-na-radeon)

`make test-vulkan-stories` também confere `gpu-info --details` na GPU disponível e com o loader simulado. O teste simula uma GPU sem a extensão PCI e uma instância Vulkan 1.0 e confere a capacidade nominal dos heaps em 64 bits. [Validação da Sprint 28](../docs/SPRINTS.md#sprint-28--inventário-pci-e-cópia-vulkan)

A seleção automática de `stories-complete` é conferida com a GPU disponível, ICD ausente, loader simulado sem fila compute e timeout após uma projeção. Um loader simulado que falha se chamado confirma que `--backend cpu` e os GGUFs `qwen3` incompatíveis chegam ao resultado esperado antes de inicializar Vulkan.

A suíte GGUF gera arquivos pequenos a partir de `tests/fixtures/gguf.asm`. Confere offsets absolutos, dimensões, bytes dos pesos FP32, FP16 e Q8_0, alinhamento padrão e explícito e o ciclo do mapa com o fd emprestado. Também verifica 388 truncamentos no arquivo FP32/FP16, payload Q8_0 truncado, linha Q8_0 incompleta, campos fora dos limites, intervalos sobrepostos, overflow, tipos fora do escopo e descritores de arquivos não regulares.

A suíte do cache KV confirma a alocação sob demanda de três blocos, incluindo o último bloco parcial. Confere os bytes de todos os pares após esgotar a capacidade, os endereços estáveis, os índices fora do prefixo, erros de tamanho e overflow, a falha real de `mmap`, a independência de dois caches e a liberação. No host, `strace -e trace=mmap,munmap,mincore ./build/kv_cache_test` mostra a reserva e a liberação das arenas.

A suíte do KV especulativo verifica checkpoint exclusivo, visibilidade provisória, capacidade cheia, aceitação total e parcial, descarte total e reuso de blocos. Uma projeção FP32 em vocabulário sintético confirma os mesmos cinco pares K/V e o próximo token EOS nos caminhos especulativo e convencional. `strace -e trace=mmap,munmap ./build/kv_speculation_test` mostra os mapeamentos de criação e liberação dos caches e da arena temporária.

A suíte de atenção causal compara cinco posições que atravessam três blocos com uma referência que recalcula K e V. Verifica exclusão de pares provisórios e futuros, proteção do mapa KV, restauração da arena e do `MXCSR`, cancelamento com valores extremos, tamanho insuficiente e rejeição de valores não finitos. A tolerância é `10⁻⁶ × (1 + |referência|)` por componente.

A suíte do bloco Transformer compara a saída e os pares K/V de cinco tokens com resultados de referência, com a mesma tolerância. Verifica a consulta ao par atual provisório, a passagem entre blocos, o uso da saída sobre a entrada e o rollback quando falta espaço após o append ou quando a segunda projeção do feed-forward produz um valor não finito. `strace -qq -c -e trace=mmap,munmap ./build/transformer_block_test` mostra as reservas das arenas e do cache e as liberações no ciclo da suíte.

A suíte da CLI monta o GGUF sintético de `tests/fixtures/dense_demo.asm`. Confere sete previsões, incluindo prefixos que cruzam blocos KV, o limite da tabela de posições e o desempate entre logits iguais. Verifica a rejeição de IDs inválidos, contexto longo, arquivo truncado, arquitetura incompatível, tensor com nome, tipo ou dimensão incompatível e peso não finito. `make -s demo` roda a demonstração desse mesmo perfil.

A suíte de decode compara 44 IDs de `generate` com chamadas de `next-token` sobre prefixos completos. Inclui o limite de 20 posições e desempate. Um teste de sessão em Assembly usa uma projeção de logits com NaN para verificar rollback, reutilização do cache na fronteira do segundo bloco, preservação de K/V confirmado e restauração do `MXCSR`.

`make test-qwen3` gera dois GGUFs pequenos com Python da biblioteca padrão e confronta todos os logits e o cache KV de cinco passos com uma referência escalar. O teste nativo força falta de espaço após o append, verifica a restauração do MXCSR, repete o passo e confere o contexto cheio. A CLI também testa geração através da fronteira de blocos do cache, ID inválido, modelo truncado, tensor ausente e peso NaN. [Comparar um GGUF publicado](../src/models/qwen3/README.md#validar-a-execução)

A suíte [SentencePiece](../src/tokenizer/README.md) gera GGUF sintéticos e valida nove sequências e 16 falhas pela CLI. Compara a saída byte a byte, incluindo Unicode, NUL, marcadores de espaço, símbolos de controle e bytes isolados. Os casos de erro cobrem ID fora do vocabulário, metadado ausente ou repetido, tipos ou contagens incorretos e arquivos truncados.

A suíte BPE verifica sete codificações e 14 erros. Cobre prioridade de score, desempate entre `-0.0` e `+0.0`, fusões encadeadas, compressão de espaços, fallback Unicode, UTF-8 inválido e scores ausentes, incompatíveis ou não finitos.

A suíte Stories260K gera um GGUF sintético e testa 128 posições de geração e dez falhas de CLI, formato e cálculo. O [teste externo com os pesos treinados](../src/models/stories260k/README.md#comparar-com-a-referência-cpu) confere os logits e os IDs contra o checkpoint FP32 original e testa rollback na fronteira de blocos KV.

A suíte de continuação de texto usa dez casos de saída e 14 falhas. Testa BOS e EOS em IDs variados, EOS no primeiro passo, preservação de espaço inicial, limite de contexto, fallback UTF-8 e erro de cálculo após um token previsto. O teste externo compara nove continuações reais com o fluxo de geração por IDs.

A suíte de verificação greedy cobre oito rodadas e sete falhas pela CLI. O teste externo repete oito rodadas no modelo treinado, compara o cache e a previsão com a sessão convencional e verifica rollback seguido de nova tentativa.

A suíte de rascunho automático confere oito gerações e seis falhas de janela pela CLI, incluindo uma falha de logits que ocorre apenas no rascunho e aciona o fallback. O teste externo compara 30 continuações, dez rodadas greedy e sete gerações automáticas com verificação de IDs e cache KV.

A suíte de amostragem confere seis continuações e sete falhas de opções. Exercita EOS, a última previsão no contexto, sementes nos extremos de `uint64_t` e fallback após erro de projeção. O teste externo confere a distribuição em 160 mil sorteios sintéticos e compara sete rodadas com os pesos treinados, incluindo semente, saída, logits e cache. [Reproduzir a comparação](../src/models/stories260k/README.md#comparar-com-a-referência-cpu)

A suíte adaptativa confere sete gerações pela CLI e rejeita um valor de janela inválido. O teste externo compara IDs e cache KV da janela adaptativa com o decode convencional, exercita crescimento até oito, redução após rejeição parcial, pausa e rejeição de saídas sobrepostas.

`make test-vulkan` roda separadamente a suíte da GPU. Ela verifica oito transferências entre 1 e 65.539 bytes, compara os bytes, confere que os mapas se mantêm estáveis e exercita a recusa de submissão com faixa ocupada e a destruição com operação pendente. [Comando Compose e camada de validação](../src/compute/gpu/vulkan/README.md#executar-os-testes).

`make test-vulkan-compute` compara 872 resultados FP32 de oito formas com a referência escalar. Verifica o limite de grupos, o fim da saída no host e no mapa da GPU, dimensões inválidas, desalinhamento, overflow, valores não finitos, timeout, faixa ocupada e destruição com trabalho pendente. [Comandos para host e Compose](../src/compute/gpu/vulkan/README.md#matriz-vetor-fp32)

A mesma suíte usa duas ativações com uma matriz retida de 65 linhas. Confere que a matriz original do chamador pode ser alterada após a cópia, que uma faixa pendente impede nova escrita e que uma cópia de matriz incompleta ou um reenvio invalida o vínculo. A comparação de Stories260K também confere uma única cópia bem-sucedida da matriz por sessão com pesos imutáveis.

A suíte em lote confere a ordem de quatro vetores, os limites independentes de entrada e saída, o eixo Y do despacho, overflow de ponteiro e a ausência de saída parcial quando a última projeção produz infinito. A referência com Stories260K compara todas as linhas em lotes de 2, 4 e 8 posições e verifica o cache após rollback, commit greedy e amostragem. A CLI injeta timeout em um despacho com várias posições e confere a saída após fallback para CPU.

`make test-vulkan-stories` compara cinco continuações com a CPU, incluindo amostragem, especulação, EOS e contexto cheio. Exercita o fallback com ICD ausente e com timeout na segunda projeção, depois de uma projeção Vulkan concluída. A suíte também confere erro de cálculo sem texto parcial e três erros de opções. O [teste externo com `--vulkan`](../src/models/stories260k/README.md#comparar-com-a-referência-cpu) compara 32 projeções e uma rodada de amostragem com a CPU e verifica o rollback após falha nos dois caminhos.

`make test-vulkan-qwen3` compara logits, IDs e cache KV em variantes sintéticas com a saída da atenção, as três projeções da última FFN e a projeção de vocabulário. Cobre F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K, Q6_K, formatos mistos, seleção por índice, sessões concorrentes e etapas sem logits. A suíte injeta timeout nos caminhos agrupado e separado. O teste de compute valida dimensões ímpares, preenchimento, subnormais e rejeição de NaN e infinito com F16 e BF16. Também verifica que um resultado não finito preserva o destino e que uma segunda matriz inválida cancela a vinculação do par. Em BF16, duas matrizes 33 × 35 exercitam a ordem por colunas em blocos completos e duas caudas. [Sprint 51](../docs/SPRINTS.md#sprint-51--pesos-bf16-por-colunas-no-vulkan)

O modo de teste `v` em `qwen3_session_vulkan_test` confirma o primeiro passo em CPU, verifica que um checkpoint ativo impede a ativação do Vulkan e compara logits e K/V após a transição. A suíte de CLI também cobre `--backend vulkan-decode` com um único ID, prefill serial e em pares, ICD ausente, índice inválido e timeout após a transição. [Sprint 52](../docs/SPRINTS.md#sprint-52--inicialização-do-vulkan-após-o-primeiro-id)

O modo `x` de `qwen3_session_vulkan_test` lê os logits e o cache K/V produzidos pela sessão integral para comparação com a referência escalar. Também verifica a rejeição de ID fora do vocabulário e a capacidade esgotada. Os testes da CLI em `--backend vulkan-only` cobrem duas sessões em paralelo, índice inválido, loader sem ICD, pesos não finitos, timeout no prefill ou no decode e perda do dispositivo. [Sprint 54](../docs/SPRINTS.md#sprint-54--inferência-integral-do-qwen3-em-vulkan)

A suíte Vulkan também cria uma cópia esparsa do GGUF F32, com uma lacuna de 4 GiB entre as camadas. Confere os mesmos logits, K/V e IDs da cópia compacta. Bibliotecas de teste reduzem os limites anunciados pelo driver para forçar projeções repartidas em F32 e Q6_K, inclusive com faixas que começam em offset de dois bytes no GGUF. Os testes cobrem IDs junto às divisões da tabela compartilhada de embeddings e logits, o limite do buffer de trabalho, o número máximo de alocações e uma falha após carregar parte de uma matriz. [Sprint 56](../docs/SPRINTS.md#sprint-56--matrizes-do-qwen3-repartidas-por-linhas)

Com a faixa anunciada de 4.095 bytes, uma sessão de nove camadas confere logits e cache K/V entre grupos. O modo de teste `z` processa 65 posições com logits em todas elas. Nesse limite, cada camada usa faixas de 31, 31 e 3 posições e o comparador confronta o resultado com a execução em uma única faixa por camada. A CLI testa um prefill de 65 posições seguido por geração, falha injetada durante o prefill e limite da área de trabalho. A suíte simula ainda falha de alocação do cache após carregar os pesos. [Sprint 58](../docs/SPRINTS.md#sprint-58--cache-kv-do-qwen3-repartido-por-posições)

A atenção incremental é testada com uma e com várias faixas de K/V por camada. O modo `z` compara os 65 conjuntos de logits e o cache K/V dentro da tolerância numérica. A CLI confere os IDs com a CPU, percorre um contexto de 132 posições sob limite reduzido e exercita timeout durante um prefill em blocos. [Sprint 59](../docs/SPRINTS.md#sprint-59--atenção-do-qwen3-com-pontuações-limitadas)

O modo `w` de `qwen3_session_vulkan_test` compara a execução com pesos em `DEVICE_LOCAL` com a sessão que usa pesos visíveis ao host. A suíte confere a igualdade dos logits, K/V e IDs, incluindo faixas compactadas cuja última palavra recebe preenchimento. Também injeta timeout no envio inicial e confirma que a CLI encerra sem emitir IDs. [Sprint 60](../docs/SPRINTS.md#sprint-60--pesos-em-memória-local-vulkan)

A suíte exige várias cópias de pesos antes da primeira espera de transferência e injeta timeout nessa espera. A validação no Compose força a divisão de um GGUF BF16 entre faixas de até 1 MiB e cobre faixas que continuam no lote seguinte. A comparação cobre logits e K/V byte a byte, IDs da CPU, timeout no primeiro e no segundo lote e falha de alocação sem saída parcial. [Sprint 61](../docs/SPRINTS.md#sprint-61--envio-de-pesos-vulkan-em-lotes)

O caso sintético com 8.193 IDs compara logits e cache K/V com a referência escalar. Exercita o último ID, um empate entre grupos distintos e a rejeição de um logit NaN fora dos candidatos a máximo. [Sprint 62](../docs/SPRINTS.md#sprint-62--argmax-em-paralelo-no-qwen3-vulkan)

O teste da grade causal exige um despacho indireto sob um limite simulado de 31 grupos em X. Compara os 65 passos do caso repartido entre X e Z com a execução usando o limite nativo e confere os IDs com a referência de CPU. [Sprint 63](../docs/SPRINTS.md#sprint-63--grade-causal-no-qwen3-vulkan)

O teste de projeções FP32 com 29 colunas e 8.193 linhas separa a matriz em faixas com caudas ímpares. Compara logits e K/V com a sessão sem divisão e verifica os IDs com a CPU. O caso de 8.193 IDs da suíte de argmax também exercita a rejeição de NaN em uma projeção de duas linhas por grupo. [Sprint 64](../docs/SPRINTS.md#sprint-64--duas-linhas-por-grupo-vulkan-em-fp32)

Os casos de RoPE com 130 dimensões por cabeça exercitam espaço insuficiente, tamanho exato e alinhamento do vetor de logits. A suíte compara logits e K/V com a referência escalar. O teste com limite de armazenamento reduzido também cobre embeddings repartidos e rotação para um cache K/V paginado. [Sprint 65](../docs/SPRINTS.md#sprint-65--reuso-dos-coeficientes-de-rope-no-vulkan)

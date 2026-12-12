# Sprints de gerenciamento de memória

Trabalhamos em uma sprint por vez. Cada sprint tem uma entrega verificável. O fechamento registra os comandos, os resultados e as limitações. As dependências do [roadmap](ROADMAP.md) orientam a abertura da sprint seguinte.

| Sprint | Entrega | Critério de conclusão | Estado |
|---|---|---|---|
| 1 | Medir a arena em comparação com `mmap` direto. | Repetir os dois caminhos no Compose com os mesmos buffers e acessos. Registrar reserva, primeiro acesso, reuso, resultados brutos e limitações. | [x] Concluída |
| 2 | Usar a arena para buffers temporários de computação por worker. | Integrar um primeiro consumidor escalar e verificar resultados, limites e reuso em chamadas sucessivas. | [x] Concluída |
| 3 | Mapear pesos GGUF em modo somente leitura e descrever tensores por offsets. | Validar os offsets e os tamanhos com arquivos válidos, truncados e com campos fora dos limites. | [x] Concluída |
| 4 | Implementar cache KV com crescimento por blocos. | Cruzar limites de bloco, esgotar a capacidade de forma controlada e preservar o prefixo confirmado. | [x] Concluída |
| 5 | Reutilizar buffers persistentes nas transferências Vulkan. | Confirmar a conclusão por fence antes de reciclar cada faixa e comparar os dados transferidos. Requer o primeiro caminho Vulkan validado. | [x] Concluída |
| 6 | Integrar checkpoint, commit e rollback ao cache KV da especulação. | Exercitar aceitação e rejeição e conferir o cache e o próximo token contra a execução convencional. | [x] Concluída |
| 7 | Executar atenção causal escalar FP32 de uma cabeça em CPU. | Comparar com a referência que recalcula K e V para cada posição, incluindo uma sequência que cruza blocos do cache no Compose. | [x] Concluída |
| 8 | Executar o primeiro bloco Transformer escalar FP32. | Comparar a saída e o cache com uma referência em uma sequência de vários tokens e verificar rollback quando uma operação falhar. | [x] Concluída |
| 9 | Gerar um próximo ID com um modelo GGUF do perfil `ramvex`. | Validar os pesos e a sequência de entrada e comparar a previsão da CLI com uma referência em vários prefixos sintéticos. | [x] Concluída |

## Sprint 1 · Arena e `mmap` direto

- [x] Implementar o cenário e conferir o mesmo volume de memória e os mesmos acessos nos dois caminhos.
- [x] Executar a suíte da arena e coletar as amostras no container.
- [x] Registrar as amostras, a mediana, o p95 e a dispersão no diretório de resultados do projeto.

Sprint fechada em 11/12/2026. A [comparação medida](../benchmarks/results/memory-arena-2026-12-11.md) mostrou menor latência de reserva com a arena para 64 buffers de 64 KiB. O reuso teve medianas próximas. A próxima sprint usa essa referência para integrar um buffer temporário a uma operação escalar.

## Sprint 2 · Buffer temporário de computação

- [x] Integrar a arena de cada worker ao [kernel matriz-vetor escalar FP32](../src/compute/cpu/scalar/README.md).
- [x] `make -j test` no host e `docker compose exec -T dev sh -ec 'make clean && make -j test'` passaram. A suíte verificou 32 chamadas sucessivas com capacidade exata, falta de espaço seguida de nova tentativa, aliasing, overflow e saída preservada para resultados não finitos. O Make sinalizou data de modificação futura em `src/main.asm`.
- [x] `strace -qq -c -e trace=mmap,munmap ./build/matvec_test` observou dois mapeamentos e duas liberações, correspondentes à vida útil das duas arenas da suíte. Uma sondagem externa no host comparou 1.200 casos bit a bit com referência escalar FP32 em quatro workers com arenas próprias.

Sprint fechada em 11/12/2026. O kernel trabalha com matriz e vetores contíguos. O chamador fornece os buffers válidos e a posse exclusiva da arena durante a operação.

## Sprint 3 · Mapeamento de pesos GGUF

- [x] Mapear arquivos GGUF v3 em somente leitura e expor [descritores dos tensores FP32 e FP16](../src/models/gguf/README.md).
- [x] `docker compose exec -T dev sh -ec 'make clean && make -j test'` e `make -B -j test 'NASM=nasm -w+error'` passaram. A suíte verificou 388 truncamentos e casos de desalinhamento, sobreposição, overflow e limites. O Make sinalizou a data de modificação futura de `src/main.asm`.
- [x] Com arquivos gerados a partir de `tests/fixtures/gguf.asm`, `strace -e trace=mmap,munmap,close` confirmou o mapa `PROT_READ | MAP_PRIVATE` e a liberação após rejeitar um arquivo truncado. `strace -e inject=mmap:error=ENOMEM:when=1` confirmou propagação da falha sem publicar o descritor.
- [x] Uma sondagem externa no host realizou 800 consultas em quatro threads e executou o matvec escalar diretamente sobre pesos FP32 do mapa, com o resultado esperado.

Sprint fechada em 11/12/2026. O escopo validado usa amostras sintéticas em GGUF v3 little-endian com valores FP32 e FP16 e intervalos em ordem de offset. O chamador mantém o arquivo estável até a liberação do mapa.

## Sprint 4 · Cache KV por blocos

- [x] Implementar o [cache de uma sequência e camada](../src/memory/core/README.md#cache-kv-de-cpu) em uma arena exclusiva.
- [x] `docker compose exec -T dev sh -ec 'make clean && make -j test'` e `make -B -j test 'NASM=nasm -w+error'` passaram. O caso principal conferiu três blocos, oito pares K/V e a preservação de todos os bytes após `-ENOSPC`. O Make sinalizou data de modificação futura em `src/main.asm`.
- [x] `strace -e trace=mmap,munmap,mincore ./build/kv_cache_test` confirmou a falha real de mapeamento superdimensionado e a liberação. Uma sondagem externa no host conferiu, byte a byte, 260 pares em caches independentes e 260 em um cache protegido por mutex, com quatro threads e vetores de até 4.097 bytes.

Sprint fechada em 11/12/2026. O cache tem capacidade de tokens definida na criação, reserva virtual correspondente e alocação lógica dos blocos por demanda. O chamador mantém a posse e a sincronização.

## Sprint 5 · Transferência Vulkan com buffers persistentes

- [x] Descobrir a GPU e uma fila compatível e preparar o serviço Vulkan com `docker compose build vulkan`. Foram conferidos 87 valores, tamanhos e offsets com os headers Vulkan 1.3.275 no host.
- [x] `make -B -j test-vulkan 'NASM=nasm -w+error'` passou no host. O [comando Compose](../src/compute/gpu/vulkan/README.md#executar-os-testes) passou na AMD Radeon Graphics, PCI `1002:15e7`, com RADV Mesa `25.2.8-0ubuntu0.24.04.5`, loader `1.3.275.0-1build1` e camada Khronos `1.3.275.0-1`. O log confirmou o carregamento da camada. As oito cópias conferiram de 1 a 65.539 bytes, com mapas estáveis e bloqueio da faixa até a coleta.
- [x] Uma sonda externa no host injetou `VK_TIMEOUT` na primeira consulta e `VK_ERROR_OUT_OF_DEVICE_MEMORY` na segunda alocação. O teste verificou coleta posterior após timeout e destruição do contexto parcial após falha. `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json ./build/vulkan_transfer_test n` confirmou erro controlado na presença exclusiva do dispositivo CPU.
- [x] Uma sonda em quatro threads com posse externa por mutex conferiu mais 64 cópias. `docker compose exec -T dev make -s -j test` passou na imagem de CPU, com aviso de data de modificação futura em `src/main.asm`.

Sprint fechada em 11/12/2026. A entrega usa uma GPU, uma fila e uma faixa ocupada por vez em memória visível ao host. A validação mede integridade e sincronização. A fase F4 segue com computação SPIR-V pendente.

## Sprint 6 · Cache KV especulativo

- [x] Integrar checkpoint, commit total e parcial e rollback ao [cache KV](../src/memory/core/README.md#cache-kv-de-cpu).
- [x] `docker compose exec -T dev sh -ec 'make clean && make -j test'` e `make -B -j test 'NASM=nasm -w+error'` passaram. O cenário sintético aceitou dois de seis candidatos, aplicou a correção e obteve os mesmos cinco pares K/V e o próximo token EOS `2` nos dois caminhos. O Make sinalizou data de modificação futura em `src/main.asm`.
- [x] `strace -e trace=mmap,munmap ./build/kv_speculation_test` observou quatro mapas de criação e quatro liberações. Uma sondagem externa com quatro threads conferiu 2.325 combinações de prefixo, rascunho e aceitação com uma referência em memória e mais 64 transações sobre um cache compartilhado sob mutex.
- [x] `docker compose run --rm -T -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation vulkan make -s test-vulkan` passou na Radeon.

Sprint fechada em 11/12/2026. A entrega cobre uma transação por cache, com posse exclusiva e verificação greedy em dados sintéticos. A verificação com um Transformer e o sampling exato seguem na F8.

## Sprint 7 · Atenção causal escalar em CPU

- [x] Calcular a [atenção de uma cabeça](../src/compute/cpu/scalar/README.md#atenção-causal-escalar-fp32) sobre o prefixo KV confirmado.
- [x] `docker compose exec -T dev sh -ec 'make clean && make -j test'` e `make -B -j test 'NASM=nasm -w+error'` passaram. A referência em Assembly recalculou K e V em cinco posições distribuídas por três blocos. Também passaram os casos de posições futuras e provisórias, capacidade, alinhamento e valores não finitos. O Make sinalizou data de modificação futura em `src/main.asm`.
- [x] A soma compensada corrigiu o cancelamento observado em `Q · K` e na soma ponderada de V. As duas entradas extremas entraram na suíte. `strace -qq -c -e trace=mmap,munmap ./build/attention_test` observou seis criações e seis liberações de arenas no ciclo do teste.
- [x] Uma sondagem externa em quatro threads conferiu 800 casos com caches próprios e 256 consultas a um cache estável compartilhado. A referência reconstruiu K e V e usou `math.exp` e `math.fsum`. O maior erro `|obtido - referência| / (1 + |referência|)` foi `5,23 × 10⁻⁸`, dentro da tolerância `10⁻⁶`. A regressão `make test-vulkan` passou no serviço `vulkan`.

Sprint fechada em 11/12/2026. A entrega cobre uma cabeça, consultas de posição única e dados sintéticos. A integração de um bloco Transformer segue na F7.

## Sprint 8 · Primeiro bloco Transformer escalar

- [x] Compor RMSNorm, projeções, atenção causal, resíduos e feed-forward no [bloco escalar](../src/models/dense/README.md). O par K/V do token atual fica provisório até a saída estar pronta.
- [x] `docker compose exec -T dev sh -ec 'make clean && make -j test'` e `make -B -j test 'NASM=nasm -w+error'` passaram. A suíte comparou cinco tokens, exercitou a falta de espaço após o append e uma falha tardia em `W2`, preservou transações do chamador e verificou saída sobreposta à entrada. O Make sinalizou a data de modificação futura de `src/main.asm`.
- [x] Uma sondagem externa com referência escalar independente conferiu 96 sequências e 683 tokens em quatro workers, com 96 rollbacks injetados por pesos não finitos. Os valores de saída e os pares K/V coincidiram componente a componente nas amostras. `strace -qq -c -e trace=mmap,munmap ./build/transformer_block_test` observou cinco reservas e cinco liberações, correspondentes ao cache e às arenas da suíte. A regressão `make test-vulkan` passou no serviço `vulkan`.

Sprint fechada em 11/12/2026. A entrega cobre uma camada de referência de uma cabeça, com pesos sintéticos. O primeiro token com um modelo denso carregado segue na F7.

## Sprint 9 · Primeiro token a partir de GGUF

- [x] Ligar os tensores GGUF aos embeddings de token e posição, ao bloco escalar e à cabeça de logits. O perfil `ramvex` usa pesos FP32 e seleciona o menor ID em caso de empate. [Formato e ABI](../src/models/dense/README.md#perfil-gguf-ramvex) · [Comando de inferência](../src/inference/README.md)
- [x] `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` e `make -s -B -j test 'NASM=nasm -w+error'` passaram. A suíte verificou sete previsões pela CLI, incluindo a transição de bloco KV, o limite de 20 posições e o desempate. Também verificou 18 falhas controladas de entrada, formato e cálculo. A demonstração retornou `2` para o prefixo `1 3 0`.
- [x] Uma sondagem externa comparou 427 previsões de até 20 tokens com referência escalar independente em quatro threads, usando o mesmo mapa de pesos. Três chamadas inválidas preservaram o ID de saída e uma nova chamada válida produziu o resultado esperado.
- [x] `strace -qq -c -e trace=mmap,munmap ./build/ramvex next-token build/dense_demo.gguf 1 3 0` observou quatro mapas e quatro liberações. A injeção de `ENOMEM` em cada mapa verificou o erro e a liberação de todos os mapas anteriores. `docker compose run --rm -T -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation vulkan make -s test-vulkan` passou na Radeon.

Sprint fechada em 11/12/2026. A validação cobre um modelo sintético de uma camada e uma cabeça. A CLI processa IDs e cria um cache KV por chamada. O decode incremental, o tokenizer e a integração de pesos treinados seguem na F7.

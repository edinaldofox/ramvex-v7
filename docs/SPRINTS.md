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
| 10 | Gerar vários IDs com cache KV persistente em CPU. | Comparar o decode incremental com o prefixo completo e verificar o estado da sessão após limites e falhas. | [x] Concluída |
| 11 | Ler vocabulário SentencePiece em GGUF e converter IDs em texto. | Conferir a saída com dados sintéticos e com o GGUF publicado de Stories260K. | [x] Concluída |
| 12 | Codificar texto UTF-8 em IDs com o BPE de Stories260K. | Comparar os IDs com uma referência baseada no tokenizer original e verificar limites da arena. | [x] Concluída |
| 13 | Executar Stories260K em CPU com os pesos treinados. | Comparar logits e geração greedy com uma referência do checkpoint original. | [x] Concluída |
| 14 | Completar um prompt de texto com Stories260K. | Conferir BOS e EOS, o limite de contexto e a saída no mesmo fluxo de tokenização e inferência. | [x] Concluída |
| 15 | Verificar rascunhos greedy com Stories260K. | Comparar os IDs e o cache KV com o decode convencional após rejeição, aceitação parcial, aceitação total e EOS. | [x] Concluída |
| 16 | Propor rascunhos automaticamente e verificar janelas por camada. | Comparar a geração com o caminho greedy convencional, incluindo EOS, limites e fallback. | [x] Concluída |
| 17 | Amostrar com aceitação especulativa e correção residual. | Comparar a distribuição com o alvo e verificar integração a EOS, semente e rollback. | [x] Concluída |
| 18 | Medir e ajustar a janela de rascunho em CPU. | Comparar janelas fixas e adaptativa com a geração convencional e verificar limites, equivalência e fallback. | [x] Concluída |
| 19 | Executar matriz-vetor FP32 em SPIR-V. | Comparar com a referência escalar e verificar limites e sincronização na GPU Vulkan. | [x] Concluída |
| 20 | Integrar a projeção de logits Vulkan a Stories260K. | Conferir logits, IDs, cache KV e fallback na CLI. | [x] Concluída |
| 21 | Reutilizar a matriz final em Vulkan e medir a projeção híbrida. | Comparar CPU, reenvio e reuso, com validação de dados e de sincronização. | [x] Concluída |
| 22 | Projetar vários logits do rascunho em um despacho Vulkan. | Conferir ordem, rollback e custo por posição frente a despachos individuais. | [x] Concluída |
| 23 | Detectar AVX, AVX2 e FMA com CPUID e XGETBV. | Conferir recursos disponíveis para a thread e cobrir ausência de suporte da CPU ou do sistema. | [x] Concluída |
| 24 | Implementar matriz-vetor FP32 com AVX2/FMA. | Comparar a precisão, o fallback e a latência com a referência escalar. | [x] Concluída |
| 25 | Executar a projeção de logits de Stories260K com pesos GGUF Q8_0. | Comparar logits, IDs e cache KV com a desquantização de referência e verificar geometria, overflow e rollback. | [x] Concluída |
| 26 | Vetorizar matriz-vetor Q8_0 com AVX2/FMA. | Conferir precisão e fallback e medir a projeção, o decode e a verificação greedy com os mesmos pesos. | [x] Concluída |
| 27 | Projetar logits Q8_0 na Radeon integrada com Vulkan. | Validar os logits e o cache KV e medir a latência da rodada completa contra a CPU, incluindo submissão e sincronização. | [x] Concluída |
| 28 | Inventariar PCI e heaps e medir a cópia Vulkan. | Conferir os dados do dispositivo, a ausência de PCI quando a consulta não estiver disponível e a cópia byte a byte na GPU do host. | [x] Concluída |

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

## Sprint 10 · Decode incremental com cache KV persistente

- [x] Manter pesos mapeados, cache KV e arenas durante a [sessão de inferência](../src/inference/README.md). Cada passo usa a contagem de pares confirmados como posição absoluta e pode confirmar o novo par após selecionar o próximo ID.
- [x] `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` e `make -s -B -j test 'NASM=nasm -w+error'` passaram. A suíte comparou 44 IDs com o prefixo completo e verificou limite de posições, desempate, erros de CLI e rollback após um logit não finito na fronteira entre blocos KV. O comando `generate` com cinco passos e prefixo `1 3 0` retornou `2 4 2 0 2`.
- [x] Uma sondagem externa conferiu 1.040 previsões de 96 sessões com quatro threads e um único mapa de pesos. As previsões coincidiram com chamadas de `next-token` sobre o prefixo completo usando o executável da Sprint 9.
- [x] `strace -qq -c -e trace=mmap,munmap ./build/ramvex generate build/dense_demo.gguf 18 1 3 0` observou quatro mapeamentos e quatro liberações no ciclo completo. A injeção de `ENOMEM` em cada mapa confirmou a liberação dos anteriores. A injeção de `EINTR` em cada um dos três `munmap` da sessão confirmou que os mapas restantes puderam ser liberados em uma nova chamada. A regressão `make test-vulkan` passou no serviço `vulkan`.

Sprint fechada em 12/12/2026. A validação cobre geração greedy em CPU com quantidade explícita e pesos sintéticos de uma camada. A integração de pesos treinados e tokenizer continua na F7.

## Sprint 11 · Vocabulário SentencePiece em GGUF

- [x] Ler os metadados do tokenizer e indexar os 512 IDs do vocabulário de Stories260K. A CLI `detokenize` converte `1 403 407 261 378 2` em `Once upon a time` no host e no serviço `dev`. O arquivo publicado tem 1.185.376 bytes. [Comandos e SHA-256](../src/tokenizer/README.md)
- [x] `make -s -B -j test 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram. A suíte verifica nove sequências e 16 falhas controladas. `make test-vulkan` também passou no serviço `vulkan`.
- [x] Uma sondagem externa comparou 771 sequências do GGUF publicado com uma referência independente, incluindo os 512 IDs isolados. Quatro threads compartilharam um índice. Capacidade insuficiente, ID inválido e overflow preservaram os bytes de saída.
- [x] `strace -qq -c -e trace=mmap,munmap ./build/ramvex detokenize build/stories260K.gguf 1 403 407 261 378 2` observou três mapeamentos e três liberações. A injeção de `ENOMEM` em cada mapa confirmou a liberação dos mapas anteriores e ausência de bytes na saída padrão.

Sprint fechada em 12/12/2026. A validação cobre IDs para texto com o vocabulário publicado e mantém a geração com pesos sintéticos. A próxima entrega da F7 é codificar texto em IDs. O carregamento dos pesos para inferência fica após essa etapa.

## Sprint 12 · Codificação BPE de Stories260K

- [x] Implementar [`tokenize`](../src/tokenizer/README.md#codificar-texto-em-ids) com a normalização de Stories260K, fusão por score e fallback por byte. A CLI no Compose retornou `403 407 261 378` para `Once upon a time`.
- [x] `make -s -B -j test 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram. A suíte conferiu sete codificações e 14 casos de erro, incluindo desempate, UTF-8 incompleto e scores inválidos. `make test-vulkan` passou no serviço `vulkan`.
- [x] Uma referência em Python padrão leu o `tok512.model` original, conferiu os 512 textos, tipos e scores contra o GGUF e comparou 771 entradas com o codificador Assembly em quatro threads. Os testes incluíram um texto de 2.816 bytes, saída de capacidade exata, reuso da arena após uma alocação ímpar, buffer curto, arena curta, checkpoint ocupado e overflow. SHA-256 de `tok512.model` usado na comparação: `dfff07d929db979913f166ec94a6f5ecad4c70cfed8eb5c9cbe7e464455e46f5`. [Tokenizer original](https://huggingface.co/karpathy/tinyllamas/tree/0bd21da/stories260K)
- [x] `strace -qq -c -e trace=mmap,munmap ./build/ramvex tokenize build/stories260K.gguf 'Once upon a time'` observou três mapeamentos e três liberações. A injeção de `ENOMEM` em cada mapa confirmou que os mapas anteriores foram liberados e a CLI saiu sem emitir IDs.

Sprint fechada em 12/12/2026. A validação cobre texto UTF-8 com a normalização e o vocabulário de Stories260K. O próximo marco da F7 é executar os pesos treinados com referência em CPU.

## Sprint 13 · Inferência CPU com Stories260K

- [x] Mapear e executar os 48 tensores FP32 de [Stories260K](../src/models/stories260k/README.md), com RoPE intercalado, atenção agrupada, SwiGLU e cache KV de cinco camadas. O comando `stories-generate build/stories260K.gguf 12 1` produziu os IDs `403 407 261 378 432 383 286 261 376 298 315 421` no Compose.
- [x] `make -s -B -j test 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram. A nova suíte confirmou a geração sintética no limite de 128 posições e dez falhas de sintaxe, formato, capacidade e cálculo. A regressão Vulkan passou na Radeon.
- [x] [A referência CPU em Python padrão](../tests/check_stories260k.py) leu o checkpoint FP32 original e conferiu 95.744 logits em 187 posições e quatro sessões. O maior erro `|obtido - referência| / (1 + |referência|)` foi `1,28409 × 10⁻⁵`, abaixo da tolerância de `3 × 10⁻⁵`. Os IDs greedy coincidiram. O teste de rollback preservou o prefixo e o cursor após falhar na normalização final na fronteira de um bloco KV.
- [x] `strace -qq -c -e trace=mmap,munmap ./build/ramvex stories-generate build/stories260K.gguf 12 1` registrou três mapas e três liberações. A injeção de `ENOMEM` em cada mapa liberou os anteriores e encerrou a geração antes de emitir IDs.

Sprint fechada em 12/12/2026. O escopo validado cobre o GGUF legado de Stories260K e geração greedy por IDs no contexto de 128 posições. A entrada de texto com BOS e EOS segue na F7.

## Sprint 14 · Continuação de texto com Stories260K

- [x] Integrar [`stories-complete`](../src/models/stories260k/README.md#completar-um-prompt-de-texto) com BOS e EOS validados no GGUF e parada pela quantidade ou pelo contexto. No Compose, oito novos tokens após `Once upon a time` produziram `, there was a little girl`.
- [x] `make -s -B -j test 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram. A suíte confirmou dez continuações e 14 falhas, incluindo EOS imediato, espaço inicial após o prompt, UTF-8 de fallback, contexto completo e erro de cálculo com saída preservada. A regressão Vulkan passou na Radeon.
- [x] `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin` confirmou nove continuações byte a byte com até quatro CLIs simultâneas. A comparação de 95.744 logits com o checkpoint original continuou dentro da tolerância.
- [x] `strace -qq -c -e trace=mmap,munmap` sobre o exemplo registrou seis mapas e seis liberações. A injeção de `ENOMEM` em cada alocação liberou todos os mapas anteriores e preservou a saída vazia. A escrita repetiu após `EINTR` e o comando propagou `EIO`.

Sprint fechada em 12/12/2026. A F7 fica concluída para o caminho CPU de referência de Stories260K. A F8 segue com a comparação da verificação especulativa com a geração greedy convencional.

## Sprint 15 · Verificação greedy com Stories260K

- [x] Implementar a rodada [`stories-verify`](../src/speculative/README.md). No Compose, o prefixo `1` e os candidatos `403 407 0 378` produziram `403 407 261`. Os dois primeiros foram confirmados no cache e `261` saiu como correção.
- [x] `make -s -B -j test 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram. O GGUF sintético confirmou oito rodadas e sete falhas, incluindo EOS, contexto cheio e erro no cálculo do rascunho. A regressão Vulkan passou na Radeon.
- [x] `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin` confirmou oito rodadas no modelo treinado e comparou 171 pares K/V acumulados byte a byte. A correção e o token extra produziram os mesmos logits e estado após o consumo convencional. A falha injetada nos logits preservou a previsão, o cache e a saída e permitiu repetir a rodada.
- [x] `strace -qq -c -e trace=mmap,munmap ./build/ramvex stories-verify build/stories260K.gguf 1 -- 403 407 0 378` registrou quatro mapas e quatro liberações. A injeção de `ENOMEM` em cada mapa liberou os anteriores com saída vazia.

Sprint fechada em 12/12/2026. O escopo validado é uma rodada greedy escalar em CPU com candidatos fornecidos. A próxima etapa da F8 integra um proponente e verifica janelas em lote.

## Sprint 16 · Rascunho automático e verificação em lote

- [x] Integrar `stories-complete --draft-window` com propostas pelo histórico e blocos de até oito posições por camada. No Compose, `Once upon a time. Once upon a time. Once upon` produziu ` a time, there was a little girl named Lily` com máximo de 12 novos IDs. [Comando e contrato](../src/speculative/README.md#geração-com-rascunho-automático)
- [x] `make -s -B -j test 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram. A nova suíte exercitou oito gerações e seis falhas, incluindo uma falha provocada no rascunho seguida de fallback greedy. A regressão Vulkan passou na Radeon.
- [x] `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin` confirmou 30 continuações byte a byte, dez rodadas com 199 pares K/V comparados, sete propostas e sete gerações automáticas com IDs e K/V iguais ao caminho convencional. As rodadas incluíram janelas divididas em dois blocos e o limite de contexto.
- [x] `strace -qq -c -e trace=mmap,munmap` no exemplo com janela 8 observou seis mapeamentos e seis liberações. A injeção de `ENOMEM` em cada mapa liberou os anteriores sem produzir texto.

Sprint fechada em 12/12/2026. A validação cobre equivalência greedy em CPU, com projeções escalares por posição. O sampling especulativo exato continua na F8.

## Sprint 17 · Amostragem especulativa exata

- [x] Implementar aceitação `min(1, p/q)` e correção residual em FP64. Integrar ao softmax de Stories260K com rascunho pelo histórico e expor a semente em [`stories-complete --sample-seed`](../src/speculative/README.md#amostragem-com-semente). No Compose, a execução com janela 8 e semente 17 produziu os mesmos bytes com as opções nas duas ordens.
- [x] Executar `make -s -B -j test 'NASM=nasm -w+error'` no host e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'`. Foram seis continuações e sete falhas de opções na nova suíte. A regressão Vulkan também confirmou oito transferências na Radeon com a camada de validação.
- [x] Executar `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin`. Em 160 mil sorteios sintéticos com dois pares de distribuições, a maior diferença absoluta entre frequência observada e probabilidade alvo foi de 0,0035. Sete rodadas no modelo treinado conferiram aceitação, rejeição, token extra e EOS contra a referência, com logits e cache confirmado idênticos ao caminho escalar. Falhas por janela acima do limite, ID inválido, overflow, desalinhamento, sobreposição, checkpoint ocupado e projeção inválida preservaram semente, logits, saída e cache.
- [x] Usar `strace -qq -e trace=mmap,munmap` em `stories-complete` com 18 tokens, janela 8, semente 17 e prompt `Once upon a time. Once upon a time. Once upon`. Foram seis mapeamentos e seis liberações. A injeção de `ENOMEM` em cada mapeamento liberou todos os anteriores e preservou a saída vazia.

Sprint fechada em 12/12/2026. A validação cobre o proponente determinístico do histórico e o alvo escalar em CPU com temperatura 1. A próxima etapa da F8 mede custo e aceitação para orientar o ajuste automático da janela.

## Sprint 18 · Janela adaptativa em CPU

- [x] Integrar [`stories-complete --draft-window auto`](../src/speculative/README.md#janela-adaptativa). A política cresce após aceitação de um lote cheio, encolhe após rejeição parcial e pausa após divergência inicial, falha de verificação com rollback ou rejeição total. A decisão usa o estado da sessão e preserva a reprodução com semente.
- [x] Comparar janelas de 0 a 8 e `auto` em 1.200 medições de prefill e geração. As janelas fixas de 1 a 8 levaram de 1,16 a 2,32 vezes a mediana da janela zero. O tempo mediano do modo adaptativo variou entre 0,3% abaixo e 5,9% acima do convencional. [Comando, ambiente e amostras](../benchmarks/results/speculation-window-2026-12-12.md)
- [x] `make -s -B -j test 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram. A regressão Vulkan confirmou oito transferências na Radeon com a camada de validação. A suíte de CPU verificou sete gerações adaptativas, incluindo EOS, contexto cheio e semente.
- [x] `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin` verificou o crescimento até oito candidatos, redução após rejeição parcial, pausa e recusa de saídas sobrepostas. Em sete cenários reais, os IDs e o cache KV com janela adaptativa coincidiram com os do caminho convencional.
- [x] `strace -qq -e trace=mmap,munmap` com janela adaptativa, semente 17 e até 32 novos IDs registrou seis mapeamentos e seis liberações. A injeção de `ENOMEM` em cada mapa liberou os anteriores e preservou a saída vazia. A execução normal produziu os mesmos bytes no host e no Compose, com o prompt `Once upon a time. Once upon a time. Once upon`.

Sprint fechada em 12/12/2026. A medição cobre três prompts de Stories260K em CPU. A geração convencional segue como padrão e a janela adaptativa fica disponível por opção. A próxima entrega é executar um kernel SPIR-V e comparar sua saída com a referência escalar.

## Sprint 19 · Matriz-vetor FP32 na GPU

- [x] Montar e validar [o primeiro kernel SPIR-V](../src/compute/gpu/kernels/README.md) com `spirv-as --target-env vulkan1.0` e `spirv-val --target-env vulkan1.0`. O módulo teve 1.256 bytes, SHA-256 `ee754ce3b98df8dc35de4f62040c54fc96d72af1be9a71f10b9fdcfc9661567d`. As ferramentas SPIRV-Tools 2025.1 foram executadas a partir de uma extração temporária do pacote Ubuntu `2025.1~rc1-1~ubuntu0.24.04.2`, sem instalação no sistema.
- [x] Rodar `make -s -B -j test-vulkan test-vulkan-compute 'NASM=nasm -w+error'` com `SPIRV_AS` e `SPIRV_VAL` apontando para as ferramentas. As oito transferências continuaram iguais byte a byte. Os oito produtos matriz-vetor, de 1×1 a 512×64, produziram 872 valores FP32 byte a byte iguais à CPU. A suíte verificou o fim do buffer no host e na GPU, entradas inválidas, overflow aritmético, saída não finita, faixa ocupada, timeout e destruição com submissão pendente.
- [x] Rodar `docker compose run --rm -T -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT vulkan make -s -B -j test-vulkan test-vulkan-compute VULKAN_MATVEC_SPV=build/matvec_f32.spv 'NASM=nasm -w+error'`. A Radeon integrada com RADV RENOIR passou sem diagnósticos de validação. O Compose usou Mesa 25.2.8 e a camada de validação 1.3.275. Duas execuções simultâneas no host também passaram com contextos independentes.
- [x] Injetar `VK_ERROR_OUT_OF_DEVICE_MEMORY` via `LD_PRELOAD` na primeira e na segunda chamada de `vkAllocateMemory`, em `vkCreateDescriptorPool` e em `vkCreateComputePipelines`. Em cada cenário, `./build/vulkan_matvec_test m` confirmou a propagação do erro e o descritor zerado.
- [x] `make -s -B -j test BUILD_DIR=build/sprint19-cpu 'NASM=nasm -w+error'` e `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && make -s demo'` passaram.

Sprint fechada em 12/12/2026. A validação cobre o kernel isolado na Radeon integrada, com dois buffers `HOST_VISIBLE` e uma faixa pendente por contexto. A próxima entrega é integrar a primeira projeção de Stories260K com fallback para CPU.

## Sprint 20 · Projeção de logits de Stories260K em Vulkan

- [x] Integrar [`stories-complete --backend vulkan`](../src/models/stories260k/README.md#projeção-de-logits-via-vulkan) no binário opcional `ramvex-vulkan`. A sessão reaproveita o contexto Vulkan para a projeção final de 512 logits no prefill, no decode e na verificação especulativa. O executável padrão continua disponível sem dependência do loader.
- [x] Executar `make -s -B -j test-vulkan test-vulkan-compute test-vulkan-stories 'NASM=nasm -w+error'` no host com SPIRV-Tools. Repetir os três alvos no serviço `vulkan` com `VK_LAYER_KHRONOS_validation`, validação de sincronização e `VULKAN_MATVEC_SPV=build/matvec_f32.spv`. As suítes passaram na Radeon integrada e o log do Compose ficou livre de diagnósticos de validação.
- [x] Conferir cinco continuações sintéticas e três falhas de opções pela CLI. O ICD ausente acionou a CPU. Um timeout injetado na segunda espera de fence preservou a saída e manteve a sessão na CPU pelas rodadas seguintes. Erro de projeção nos dois caminhos encerrou a CLI com saída vazia.
- [x] Executar `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin --vulkan`. A comparação de 32 projeções, com até dois contextos no mesmo processo, confirmou logits, próximo ID e cache KV byte a byte. Uma rodada especulativa amostrada confirmou a mesma semente, correção e cache. Uma projeção com NaN nos pesos acionou fallback e rollback, preservando cache e logits e permitindo retomar em CPU.
- [x] No Compose, usar o GGUF treinado com `--backend vulkan --draft-window auto --sample-seed 17` e até 14 novos tokens. Para `Once upon a time. Once upon a time. Once upon`, a saída ` a time, in a tall tree, there was a` coincidiu byte a byte com a CPU. A regressão de CPU passou no host e no serviço `dev`.

Sprint fechada em 12/12/2026. A validação cobre a projeção final na Radeon integrada. Cada despacho ainda envia os pesos da matriz final junto com a ativação. A próxima etapa é medir esse custo e avaliar a permanência da matriz no dispositivo.

## Sprint 21 · Reuso de pesos e medição da projeção Vulkan

- [x] Reter a matriz final de 131.072 bytes no mapa Vulkan `HOST_VISIBLE` da sessão e copiar 256 bytes de ativação nas projeções seguintes. O flush começa no limite alinhado do dispositivo. Uma cópia de matriz interrompida invalida o vínculo e o backend conserva o fallback para CPU.
- [x] Comparar CPU, Vulkan com reenvio e Vulkan com reuso em 200 amostras. Por projeção, as medianas foram 19,48 µs, 264,48 µs e 229,60 µs, respectivamente. No decode completo de 32 tokens, as medianas foram 6,10 ms em CPU e 17,55 ms com Vulkan e reuso. [Ambiente, comandos, p95 e amostras](../benchmarks/results/projection-vulkan-2026-12-12.md)
- [x] `make -s -B -j test-vulkan test-vulkan-compute test-vulkan-stories BUILD_DIR=build/sprint21-vulkan 'NASM=nasm -w+error'` passou no host com SPIRV-Tools. Os três alvos passaram no serviço `vulkan` com `VK_LAYER_KHRONOS_validation`, validação de sincronização e o shader já validado. A suíte confirmou alteração da ativação sem reenvio dos pesos, alinhamento com matriz de 260 bytes, bloqueio enquanto a faixa está em voo, invalidação após cópia incompleta, reenvio e fallback após timeout.
- [x] `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin --vulkan` confirmou uma única cópia da matriz por sessão, logits e K/V idênticos na comparação de 32 projeções e uma rodada especulativa, e rollback após falha de cálculo nos dois caminhos.
- [x] `make -s -B -j test BUILD_DIR=build/sprint21-cpu 'NASM=nasm -w+error'` e a suíte de CPU no Compose passaram.

Sprint fechada em 12/12/2026. A CPU permanece como padrão para Stories260K. A próxima etapa agrupa posições para medir quanto da espera por projeção pode ser amortizado em um despacho.

## Sprint 22 · Projeção de logits em lote no Vulkan

- [x] Projetar até oito posições com a matriz retida em um despacho Vulkan. A coleta publica o lote inteiro após a fence. Um timeout conserva a faixa pendente até a destruição e aciona a projeção escalar para o lote.
- [x] Comparar CPU, despachos individuais e lotes de 1, 2, 4 e 8 posições. O benchmark registrou 560 amostras, das quais 80 mediram uma rodada real de verificação. Para oito posições, a mediana isolada caiu de 149,98 para 100,92 µs por posição frente aos despachos individuais. A verificação real levou 1,54 ms em CPU e 2,27 ms com Vulkan em lote. [Comandos, p95 e resultados brutos](../benchmarks/results/projection-batch-2026-12-12.md)
- [x] `make -s -B -j test-vulkan test-vulkan-compute test-vulkan-stories BUILD_DIR=build/sprint22-vulkan 'NASM=nasm -w+error'` passou no host com SPIRV-Tools. Os três alvos passaram no serviço `vulkan` do Compose com validação de sincronização e o shader validado. Os testes exercitaram ordem, limites, erro na última linha e timeout no segundo despacho da CLI, com pelo menos duas posições nesse despacho.
- [x] `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin --vulkan` comparou todas as linhas de logits de lotes de 2, 4 e 8 posições, além de rodada greedy, amostragem e cache KV. No Compose, `stories-complete` com os pesos treinados, janela 8 e semente 17 produziu os mesmos bytes que a CPU para 20 novos tokens.
- [x] `make -s -B -j test BUILD_DIR=build/sprint22-cpu 'NASM=nasm -w+error'` e a suíte de CPU no Compose passaram.

Sprint fechada em 12/12/2026. A medição cobre Stories260K FP32 na Radeon integrada. A próxima entrega da fundação é detectar AVX2/FMA e o estado estendido com CPUID e XGETBV para preparar o caminho vetorial em CPU.

## Sprint 23 · Detecção de AVX, AVX2 e FMA

- [x] Implementar [`cpu_detect_features` e `ramvex cpu-info`](../src/core/README.md#recursos-da-cpu). A rotina verifica as folhas CPUID antes de consultá-las, condiciona `XGETBV(0)` a XSAVE, OSXSAVE e AVX e exige XMM e YMM em XCR0. AVX2 e FMA têm bits independentes na máscara.
- [x] `make -s -B -j test BUILD_DIR=build/sprint23-cpu 'NASM=nasm -w+error'` passou no host. A suíte conferiu a detecção nativa, 16 cenários sintéticos e a CLI. As sondas simuladas falham em qualquer consulta imprópria e verificam a preservação de RBX.
- [x] `docker compose exec -T dev sh -ec 'make -s clean && make -s -j test && /tmp/ramvex-build/ramvex cpu-info && make -s demo'` passou. O Ryzen 7 5825U reportou `avx=1`, `avx2=1` e `fma=1` no host e no Compose. A saída concordou com `/proc/cpuinfo` nas 16 CPUs lógicas após fixar a afinidade para cada consulta. Uma sondagem externa conferiu 1.024 chamadas com quatro workers.
- [x] `strace -qq -e trace=write -e inject=write:error=EINTR:when=1 ./build/ramvex cpu-info` confirmou a repetição da escrita e a saída completa. A injeção de `EIO` retornou status 1 com stdout vazio. As três suítes Vulkan passaram no Compose com a validação de sincronização.

Sprint fechada em 12/12/2026. A fundação expõe as capacidades utilizáveis pela thread. A próxima entrega implementa matriz-vetor FP32 em CPU vetorial e compara com o kernel escalar.

## Sprint 24 · Matriz-vetor FP32 com AVX2/FMA

- [x] Implementar [`matvec_f32_avx2`](../src/compute/cpu/avx2/README.md) e expor `stories-complete --backend avx2`. A seleção exige AVX, AVX2 e FMA utilizáveis. Os casos fora da faixa vetorial usam a referência escalar na mesma transação de saída.
- [x] Executar `make -s -B -j test BUILD_DIR=build/sprint24-cpu 'NASM=nasm -w+error'` no host e a suíte de CPU no Compose. A suíte conferiu seleção, arredondamento fundido, desalinhamento, cauda, aliasing, capacidade insuficiente, rollback e `MXCSR`. Uma sondagem externa processou larguras de 8, 9, 15, 64 e 172 com os operandos encostados a páginas protegidas. O executável temporário com máscara simulada de AVX2 sem FMA completou o prompt pelo caminho escalar. As três suítes Vulkan também passaram sob a validação do Compose.
- [x] `python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin --avx2` confirmou IDs iguais em 44 posições com os pesos treinados. O erro máximo `|vetorial - escalar| / (1 + |escalar|)` foi de `1,44243 × 10⁻⁵` nos logits e `3,01186 × 10⁻⁶` no cache KV. O Compose repetiu a mesma continuação amostrada com semente 17 e janela adaptativa ao trocar a ordem das opções.
- [x] Comparar latência em 480 amostras. O decode greedy de 32 tokens passou de 7,85 para 3,44 ms na mediana. A projeção final de 512×64 passou de 24,94 para 3,69 µs. [Comandos, p95 e dados brutos](../benchmarks/results/matvec-avx2-2026-12-12.md)

Sprint fechada em 12/12/2026. A validação cobre Stories260K FP32 no Ryzen 7 5825U. O caminho AVX2/FMA é optativo e a referência escalar fornece o padrão numérico da CLI. A próxima entrega testa a primeira projeção com pesos quantizados Q8_0.

## Sprint 25 · Primeira projeção com pesos Q8_0

- [x] O leitor valida blocos Q8_0 no GGUF v3. O [kernel escalar](../src/compute/cpu/scalar/README.md#pesos-gguf-q8_0) lê os pesos mapeados diretamente e publica a saída após calcular todas as linhas. A matriz de logits de 512 × 64 caiu de 128 KiB para 34 KiB, uma redução de 73,4% no tensor. A execução quantizada desta sprint cobre `output.weight` em CPU escalar. [Integração](../src/models/stories260k/README.md#projeção-de-logits-com-q8_0)
- [x] `make -s -B -j test demo BUILD_DIR=build/sprint25 'NASM=nasm -w+error'` e `docker compose exec -T dev make -s -j test demo BUILD_DIR=/tmp/ramvex-sprint25 'NASM=nasm -w+error'` passaram. Os testes cobriram linha incompleta, truncamento, sobreposição de tensores, overflow, arena ocupada ou sem espaço, escalas subnormais, pesos desalinhados e erros sem publicação parcial. Uma sondagem externa conferiu as 63.488 codificações FP16 finitas contra `struct` do Python e larguras de 32, 64 e 96 com os operandos encostados em páginas protegidas.
- [x] A referência externa verificou **83 posições com logits idênticos bit a bit**, sendo 59 após prefill ou passo convencional e 24 posições em três rascunhos de oito. IDs, estado confirmado e cache KV coincidiram entre três sessões concorrentes e após rollback. A comparação usou o mesmo tensor Q8_0 desquantizado escalarmente como referência. A qualidade frente ao tensor FP32 original e o desempenho Q8_0 ficaram fora dessa medição.
- [x] As três suítes Vulkan passaram no Compose com a camada de validação e sincronização. A CLI produziu a mesma continuação ao solicitar Vulkan com `output.weight` Q8_0 e informou o fallback CPU.

~~~bash
make -s vulkan BUILD_DIR=build/sprint25 VULKAN_MATVEC_SPV=build/matvec_f32.spv
python3 tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin \
  --build build/sprint25 --q8 --avx2 --vulkan
docker compose run --rm -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan make -s -j test-vulkan test-vulkan-compute test-vulkan-stories \
  VULKAN_MATVEC_SPV=build/matvec_f32.spv
~~~

Os comandos Vulkan reutilizaram o binário SPIR-V validado nas sprints anteriores. A referência usou o GGUF com SHA-256 `047bf46455a544931cff6fef14d7910154c56afbc23ab1c5e56a72e69912c04b` e o checkpoint com SHA-256 `b0a507e7ad0f626624f17112325e66691f9076d622e1d3274d103d00299f2696`.

Sprint fechada em 12/12/2026 no Ryzen 7 5825U. A próxima entrega vetoriza o kernel Q8_0 com AVX2 e compara a latência com a referência escalar.

## Sprint 26 · Matriz-vetor Q8_0 com AVX2/FMA

- [x] Integrar `matvec_q8_0_avx2` ao `stories-complete --backend avx2`. A seleção usa a detecção já aplicada ao FP32. O kernel lê blocos compactados do GGUF, desquantiza em registradores e só publica a saída após concluir todas as linhas. [Contrato](../src/compute/cpu/avx2/README.md#matriz-vetor-q8_0)
- [x] `make -s -B -j test demo BUILD_DIR=build/sprint26 'NASM=nasm -w+error'` passou no host. A suíte confirmou cancelamento em magnitudes grandes, escala subnormal, fallback, sobreposição com a ativação, geometria, overflow, arena ocupada ou sem espaço, restauração de `MXCSR` e saída preservada após uma escala NaN na última linha. Uma sondagem externa verificou 63.488 escalas FP16 finitas e larguras de 32, 64, 96 e 320 com matriz e ativação junto a páginas protegidas.
- [x] `docker compose exec -T dev make -s -j test demo BUILD_DIR=/tmp/ramvex-sprint26 'NASM=nasm -w+error'` passou. Uma compilação temporária simulou AVX2 sem FMA e produziu a mesma saída do caminho escalar para Q8_0. As três suítes Vulkan passaram no Compose com validação e sincronização na Radeon integrada.
- [x] O teste externo comparou 83 posições Q8_0 em três sessões, incluindo rascunhos e rollback. Mantendo as projeções internas FP32 escalares, o erro normalizado máximo dos logits vetoriais foi de `1,75669 × 10⁻⁶`. IDs, estado confirmado e cache KV coincidiram nas posições verificadas.
- [x] O benchmark coletou 320 amostras. A projeção de logits caiu de 94,78 para 3,28 µs na mediana. O decode de 32 tokens caiu de 9,44 para 6,80 ms ao vetorizar só Q8_0 e chegou a 3,30 ms com todas as projeções vetorizadas. A rodada de oito candidatos levou 0,565 ms com ambas as projeções vetorizadas. [Ambiente, comandos, p95 e amostras](../benchmarks/results/matvec-q8-avx2-2026-12-12.md)

~~~bash
make -s -j vulkan BUILD_DIR=build/sprint26 VULKAN_MATVEC_SPV=build/matvec_f32.spv 'NASM=nasm -w+error'
PYTHONDONTWRITEBYTECODE=1 python3 tests/check_stories260k.py \
  build/stories260K.gguf build/stories260K-original.bin --build build/sprint26 --q8 --avx2 --vulkan
docker compose run --rm -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan make -s -j test-vulkan test-vulkan-compute test-vulkan-stories \
  VULKAN_MATVEC_SPV=build/matvec_f32.spv BUILD_DIR=/tmp/ramvex-sprint26-vulkan 'NASM=nasm -w+error'
~~~

Sprint fechada em 12/12/2026 no Ryzen 7 5825U. A medida cobre o tensor final Q8_0 com as demais matrizes em FP32. Os resultados fornecem a referência de CPU para a projeção na Radeon.

## Sprint 27 · Projeção Q8_0 na Radeon

- [x] Implementar matriz-vetor Q8_0 em SPIR-V Assembly com 32 invocações por linha e posição e reuso do tensor de 34 KiB em um buffer Vulkan. O módulo passou no `spirv-as` e no `spirv-val` 2025.1 para Vulkan 1.0. O NASM confere os limites do dispositivo e preserva a faixa em voo até a coleta ou destruição. [Contrato do kernel](../src/compute/gpu/kernels/README.md#matriz-vetor-q8_0)
- [x] `make -s -B -j test demo BUILD_DIR=build/sprint27-cpu 'NASM=nasm -w+error'` passou no host, e `docker compose exec -T dev make -s -j test demo BUILD_DIR=/tmp/ramvex-sprint27-cpu 'NASM=nasm -w+error'` passou no Compose. As três suítes Vulkan passaram com a camada de validação e sincronização na Radeon RADV RENOIR. Cobriram pesos desalinhados, escala subnormal e NaN, preenchimento, limites de dimensão e grupo, overflow, reaproveitamento, timeout em lote e ICD ausente.
- [x] A referência externa verificou 32 projeções Q8_0 em sessões com pesos treinados, lotes de 2, 4 e 8, amostragem, rollback e nova tentativa em CPU. IDs e cache KV confirmado coincidiram com a referência escalar. O erro normalizado máximo dos logits comparados foi `1,84452 × 10⁻⁶`.
- [x] O benchmark coletou 320 amostras. Na projeção isolada, agrupar oito posições reduziu a mediana de 194,29 para 121,03 µs por posição no Vulkan. A rodada de oito candidatos levou 2,02 ms na Radeon, 1,70 ms na CPU escalar, 1,12 ms com AVX2/FMA só em Q8_0 e 0,53 ms com todas as projeções vetorizadas. [Ambiente, comandos, p95 e amostras](../benchmarks/results/projection-q8-vulkan-2026-12-12.md)

~~~bash
make build/matvec_f32.spv build/matvec_q8_0.spv
docker compose run --rm -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan make -s -j test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=/tmp/ramvex-sprint27-tests VULKAN_MATVEC_SPV=build/matvec_f32.spv \
  VULKAN_Q8_SPV=build/matvec_q8_0.spv 'NASM=nasm -w+error'
docker compose run --rm -T \
  -v /usr/bin/python3.12:/usr/bin/python3.12:ro \
  -v /usr/lib/python3.12:/usr/lib/python3.12:ro \
  -e PYTHONDONTWRITEBYTECODE=1 -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan /usr/bin/python3.12 tests/check_stories260k.py \
  build/stories260K.gguf build/stories260K-original.bin \
  --build build/sprint27-bench --q8 --avx2 --vulkan
~~~

Sprint fechada em 12/12/2026. O backend Vulkan Q8_0 fica disponível como opção. A medição cobre a projeção final de Stories260K, uma Radeon integrada e uma sessão por vez. O teste externo e o benchmark usam Python para orquestrar os binários e comparar as saídas.

## Sprint 28 · Inventário PCI e cópia Vulkan

- [x] `gpu-info --details` registra endereço PCI e heaps por GPU. No Compose, a Radeon RADV RENOIR reportou `0000:04:00.0`, consistente com `lspci -Dnn` e sysfs. O relatório registra as capacidades nominais dos heaps Vulkan e os 512 MiB informados em `mem_info_vram_total`. [Hardware validado](HARDWARE.md#host-validado-em-12122026)
- [x] A suíte Vulkan com validação de sincronização passou na Radeon. O loader simulado verificou dois índices, capacidade de heap acima de 4 GiB, ausência da extensão PCI, retorno `VK_INCOMPLETE` e fallback Vulkan 1.0. Uma execução com `strace -e inject=mmap:error=ENOMEM` fez falhar o mapa do vetor de extensões e manteve os heaps na saída. As suítes `make test demo` passaram no host e no Compose.
- [x] O benchmark em NASM completou 160 amostras e verificou cada destino byte a byte. Os tamanhos foram 4 KiB, 64 KiB, 1 MiB e 16 MiB. Os comandos, a mediana e o p95 de ida e volta estão registrados no relatório. [Medições e amostras](../benchmarks/results/vulkan-copy-2026-12-12.md)
- [x] O executável rejeitou índices repetidos e um segundo índice ausente. Uma enumeração simulada expôs dois índices da Radeon e o benchmark conferiu 160 pares de cópias com contextos e fences independentes. A comparação de desempenho entre duas GPUs discretas aguarda a disponibilidade física das placas.

~~~bash
make -s -B -j test demo BUILD_DIR=build/sprint28-cpu 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j test demo BUILD_DIR=/tmp/ramvex-sprint28-cpu 'NASM=nasm -w+error'
docker compose run --rm -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan make -s -j test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint28 VULKAN_MATVEC_SPV=build/matvec_f32.spv \
  VULKAN_Q8_SPV=build/matvec_q8_0.spv 'NASM=nasm -w+error'
docker compose run --rm -T vulkan build/sprint28/ramvex-vulkan gpu-info --details
~~~

Sprint fechada em 12/12/2026 na Radeon integrada do Ryzen 7 5825U. O relatório usa o relógio do host e mede o percurso completo de cada cópia, incluindo espera e leitura do destino.

## Diagnóstico de compatibilidade GGUF

- [x] `gguf-info` consulta arquitetura, nome, tamanho declarado, tipo predominante e tokenizer de arquivos GGUF v3 sem ler o conteúdo dos tensores. A API de metadados bloqueia a consulta dos pesos. [Contrato](../src/models/gguf/README.md#inspecionar-um-gguf)
- [x] Um comando desconhecido retorna status 2. Os comandos de geração reportam GGUF incompatível no caminho de `-ENOTSUP` e indicam `gguf-info`.
- [x] `make -s -j test demo all vulkan 'NASM=nasm -w+error'` passou no host. `docker compose exec -T dev make -s -j test demo BUILD_DIR=/tmp/ramvex-qwen3-diagnostico 'NASM=nasm -w+error'` e as três suítes Vulkan com validação de sincronização passaram. O teste inspecionou arquivos sintéticos `qwen3` com F32 e Q4_K e confirmou que os carregadores de execução os rejeitam.

A validação usa arquivos sintéticos para reproduzir o diagnóstico. Os metadados do GGUF da outra máquina permitem confirmar a variante a priorizar no carregador. [Roadmap dos modelos](ROADMAP.md#validação-da-f7)

## Preferência por Vulkan na inferência de texto

- [x] O padrão de `ramvex-vulkan stories-complete` passou a ser `--backend auto`. A seleção tenta a projeção de logits via Vulkan e recorre à CPU escalar quando necessário. `--backend cpu` e `--backend avx2` selecionam a CPU explicitamente. [Backend e opções](../src/models/stories260k/README.md#projeção-de-logits-via-vulkan)
- [x] No Compose com validação de sincronização, os alvos `test-vulkan`, `test-vulkan-compute` e `test-vulkan-stories` passaram. A suíte exercitou o padrão, `--backend auto`, override de CPU, ausência de fila compute, ICD ausente, índice explícito e timeout. Arquivos sintéticos `qwen3` em F32 e Q4_K foram rejeitados antes da abertura do Vulkan.
- [x] O Stories260K local com o prompt `Once upon a time` e limite oito devolveu `, there was a little girl` na Radeon, com `--backend cpu` e com o ICD Mesa de software. No terceiro caso, o diagnóstico informou a ausência de GPU com fila compute e a CPU executou a projeção. `make test demo` também passou no serviço `dev`.

~~~bash
docker compose run --rm -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan make -s -j test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/gpu-preferida VULKAN_MATVEC_SPV=build/matvec_f32.spv \
  VULKAN_Q8_SPV=build/matvec_q8_0.spv 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j test demo BUILD_DIR=/tmp/ramvex-gpu-preferida 'NASM=nasm -w+error'
~~~

A GPU validada foi a Radeon integrada do host Linux. A GPU e o ICD da máquina WSL ainda precisam ser conferidos no ambiente em que o teste rodou. A comparação de desempenho do Qwen3 requer uma variante executável no RAMVEX. [Verificar no WSL](../src/models/stories260k/README.md#verificar-no-wsl)

## Sprint 29 · Qwen3 denso em CPU

- [x] O comando `qwen3-generate` roda por IDs em NASM. A associação dos tensores usa as dimensões declaradas no GGUF. Cobre saída compartilhada ou independente, RMSNorm em Q/K, RoPE entre metades de cada cabeça, atenção agrupada, SwiGLU e commit transacional do cache KV. [Contrato do perfil Qwen3](../src/models/qwen3/README.md)
- [x] Os kernels escalares reutilizáveis aceitam matrizes F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K e Q6_K. Os testes sintéticos compararam 425 valores no caso F32 e 5.225 com pesos mistos, incluindo todos os logits e componentes K/V de cinco posições. Os erros absolutos máximos foram `4,46 × 10⁻⁷` e `3,16 × 10⁻⁶`. Os testes também cobriram concorrência de processos, bloco quantizado incompleto, contexto cheio, uma falha de scratch após o append, repetição do passo e restauração do MXCSR.
- [x] O GGUF público Q4_0 de 294.112 bytes, com pesos aleatórios e SHA-256 `6af2e0d230a7919c6b1a02b6462f0441ffbadbb8188b1bd9c0f8174fecd9308f`, gerou os IDs 13 e 17 nas duas posições comparadas com a referência publicada. O erro absoluto máximo em 3.200 logits e componentes K/V, comparados com a referência escalar que dequantiza os mesmos pesos, foi `1,29 × 10⁻⁶`. Para os 256 logits da referência nativa publicada, os erros máximos foram 0,00448 no prefill e 0,00318 no decode. Essa referência usa ativações quantizadas em Q8_0 para os produtos com pesos Q4_0. [GGUF público e referência](https://huggingface.co/datasets/shibatch/random_models/tree/main/qwen3-random-model)
- [x] A inspeção dos primeiros 12 MiB do GGUF oficial Qwen3-0.6B Q8_0 confirmou 310 descritores de tensor, 113 F32 e 197 Q8_0. A associação nativa aceitou o índice oficial em um arquivo esparso temporário com o comprimento declarado. O teste conferiu 28 camadas, largura de 1.024, projeção de consulta de 2.048 e 151.936 entradas de vocabulário. O arquivo esparso serve ao teste de layout e contém lacunas no lugar dos pesos restantes. [GGUF oficial Qwen3-0.6B](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/blob/main/Qwen3-0.6B-Q8_0.gguf)
- [x] A suíte de CPU passou no host e no Compose. Os três alvos de regressão Vulkan passaram na Radeon RADV RENOIR. O comando por IDs também executou o GGUF público no Compose. A inferência Qwen3 roda na CPU nos dois binários.
- [ ] Validar a geração com o checkpoint treinado usado no WSL, integrar BBPE e implementar o caminho Vulkan de Qwen3.

```bash
make -s -j4 test demo test-qwen3 vulkan test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint29 'NASM=nasm -w+error' \
  VULKAN_MATVEC_SPV=build/matvec_f32.spv VULKAN_Q8_SPV=build/matvec_q8_0.spv
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint29-cpu 'NASM=nasm -w+error'
python3 tests/check_qwen3.py build/sprint29/ramvex build/sprint29/qwen3_session_test \
  --published build/qwen3-test/qwen3-Q4_0.gguf build/qwen3-test/reference.json
```

## Sprint 30 · Projeção de logits do Qwen3 em Vulkan

- [x] `ramvex-vulkan qwen3-generate` tenta a projeção final F32 ou Q8_0 em Vulkan por padrão. Faz uma carga inicial da matriz e reutiliza o buffer para cada previsão. A sessão mantém as camadas Transformer e o cache KV na CPU. `--backend cpu` seleciona o caminho escalar, e `--gpu-index` seleciona a GPU. O diagnóstico fica em stderr. [Uso na CLI](../src/models/qwen3/README.md#projeção-de-logits-via-vulkan)
- [x] O novo inicializador aceita capacidades independentes para entrada e saída. O alocador verifica a faixa de armazenamento do dispositivo antes de criar os buffers. O despacho Q8_0 distribui as linhas pelos eixos X e Z e descarta grupos excedentes antes das barreiras. A suíte conferiu 151.936 logits exatos de uma matriz sintética Q8_0 de 32 colunas, com limite de 65.535 grupos em X, margem de guarda na saída e rejeição de um limite insuficiente em Z. Os módulos passaram em `spirv-as` e `spirv-val` para Vulkan 1.0. [Contrato da grade Q8_0](../src/compute/gpu/kernels/README.md#matriz-vetor-q8_0)
- [x] Na Radeon integrada RADV RENOIR, `make test-vulkan-qwen3` comparou 105 logits F32 com erro absoluto máximo zero e 105 logits Q8_0 com erro máximo de `2,62 × 10⁻⁶`. Os IDs gerados coincidiram com a CPU e o cache K/V foi idêntico byte a byte nas cinco posições comparadas em cada formato. A suíte abriu sessões em processos concorrentes e conferiu o fallback com ICD ausente, matriz de saída Q6_K e timeout após uma projeção bem-sucedida. Uma injeção adicional de `VK_ERROR_OUT_OF_DEVICE_MEMORY` na primeira e na segunda chamadas de `vkAllocateMemory` conferiu a limpeza do contexto e a geração em CPU.
- [x] Uma sondagem de ponta a ponta com GGUF sintético e saída compartilhada exercitou a forma da matriz final do Qwen3-0.6B oficial. O teste usou 151.936 linhas de 1.024 colunas em Q8_0, com 165.306.368 bytes de pesos, 4.096 bytes de ativação e 607.744 bytes de logits. A Radeon calculou a projeção via Vulkan e gerou os mesmos três IDs `5 5 5` do caminho escalar. A sondagem usou uma camada sintética e pesos esparsos. [Forma do Qwen3-0.6B oficial](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/blob/main/Qwen3-0.6B-Q8_0.gguf)
- [x] As regressões de CPU e Vulkan passaram no host. A suíte de CPU também passou no serviço `dev` do Compose. No serviço `vulkan`, a camada de validação e a validação de sincronização passaram nas suítes de transferência, compute e Stories260K e na geração Qwen3 Q8_0 com GPU e timeout injetado.
- [ ] Medir a geração em CPU e Vulkan com um checkpoint treinado e validar o GGUF usado no WSL. A aceleração de camadas internas e de tipos finais Q4_K e Q6_K permanece pendente.

```bash
make -s -j4 test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint30 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint30-cpu 'NASM=nasm -w+error'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan build/sprint30/vulkan_matvec_test
```

## Sprint 31 · Projeção Q4_K e Q6_K em Vulkan

- [x] O backend Vulkan do Qwen3 aceita matrizes finais GGUF em Q4_K e Q6_K. Os pesos permanecem compactados no buffer de entrada. Um módulo SPIR-V Assembly usa dois pontos de entrada para desquantizar e calcular os logits. O host verifica os campos de escala FP16 e reaproveita a grade X/Z, o lote em Y, a fence e o fallback escalar. Os shaders passaram em `spirv-as` e `spirv-val` para Vulkan 1.0. [Contrato Q4_K e Q6_K](../src/compute/gpu/vulkan/README.md#matriz-vetor-q4_k-e-q6_k) · [Layout dos blocos](https://github.com/ggml-org/ggml/blob/master/src/ggml-common.h)
- [x] Na Radeon RADV RENOIR, os GGUFs sintéticos de projeção Q4_K e Q6_K coincidiram com a CPU nos IDs e no cache KV. A comparação de 105 logits por formato mediu erro absoluto máximo de `2,86 × 10⁻⁶` em Q4_K e `3,58 × 10⁻⁶` em Q6_K. Q4_K usou embeddings compartilhados e duas unidades de 256 elementos por linha. Q6_K usou uma matriz final separada com três unidades por linha, 21 linhas e preenchimento no fim do buffer. A suíte conferiu sessões concorrentes, GPU explícita, pesos desalinhados, lotes, escalas inválidas, escala subnormal e overflow.
- [x] Dois GGUFs sintéticos exercitaram projeções com 151.936 linhas por 1.024 colunas. As matrizes ocuparam 87.515.136 bytes em Q4_K e 127.626.240 bytes em Q6_K. A Radeon calculou as projeções e os dois caminhos geraram os mesmos dois IDs `5 5` em cada arquivo. [Forma do Qwen3-0.6B oficial](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF/blob/main/Qwen3-0.6B-Q8_0.gguf)
- [x] As regressões de CPU e Vulkan passaram no host. No Docker Compose, a suíte CPU passou no serviço `dev` e a validação Vulkan e de sincronização passou no serviço `vulkan`. O teste de integração conferiu fallback para CPU por timeout após a primeira projeção e por falha na primeira e na segunda chamadas de `vkAllocateMemory`, nos dois tipos novos. Na suíte do host, os testes também conferiram fallback com ICD ausente e matriz final Q5_K.
- [ ] Validar com checkpoints treinados do Qwen3, incluindo o arquivo usado no WSL. As projeções internas continuam em CPU. O próximo marco de GPU é mover essas projeções e medir a geração ponta a ponta.

```bash
make -s -j4 test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories \
  test-vulkan-qwen3 BUILD_DIR=build/sprint31 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint31-cpu 'NASM=nasm -w+error'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan build/sprint31/vulkan_matvec_test
```

## Sprint 32 · Primeira projeção interna do Qwen3 em Vulkan

- [x] Nos passos que preveem um ID, o Qwen3 tenta executar `ffn_down` da última camada em Vulkan. A projeção recebe a saída do SwiGLU e devolve o vetor à CPU para a soma residual e a normalização final. O runtime escolhe o backend da projeção de vocabulário separadamente. Cada matriz elegível é carregada uma vez em um contexto Vulkan com sua própria fence. [Execução do Qwen3](../src/models/qwen3/README.md#projeção-de-logits-via-vulkan)
- [x] Na Radeon RADV RENOIR, os testes compararam 105 logits por tipo com a referência CPU. Os erros absolutos máximos foram zero em F32, `2,86 × 10⁻⁶` em Q8_0, `2,38 × 10⁻⁶` em Q4_K e `3,34 × 10⁻⁶` em Q6_K. Os IDs coincidiram e o cache K/V permaneceu idêntico byte a byte. A sessão de teste confirmou que um passo sem logits conserva as contagens de despachos.
- [x] O teste injetou timeout na segunda `ffn_down` e, em outra sessão, na segunda projeção de logits. A operação que falhou completou apenas uma projeção em Vulkan, a outra completou cinco e o cache K/V coincidiu com a referência. O teste também cobriu ICD ausente, execução em processos concorrentes e modelos com apenas uma matriz elegível.
- [x] As regressões passaram no host. No Docker Compose, o serviço `dev` executou a suíte CPU e o serviço `vulkan` confirmou as duas projeções com validação Vulkan e de sincronização. Uma sonda injetou falhas de alocação nos dois buffers de cada contexto e confirmou que a outra projeção continuou na GPU. Os módulos passaram em `spirv-as` e `spirv-val` para Vulkan 1.0.
- [ ] Levar as demais projeções internas ao Vulkan e medir prefill e decode nos mesmos pesos treinados. A validação com o GGUF usado no WSL segue pendente.

```bash
make -s -j4 test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint32 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint32-cpu 'NASM=nasm -w+error'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan build/sprint32/vulkan_matvec_test
```

## Sprint 33 · Projeções da última FFN do Qwen3 em Vulkan

- [x] Nos passos com logits, o Qwen3 pode executar `ffn_gate`, `ffn_up` e `ffn_down` da última camada em Vulkan. Cada matriz tem um contexto residente, capacidade própria e fallback independente. Gate e up recebem a mesma entrada normalizada e seus despachos são sequenciais. A normalização, o SwiGLU, o resíduo e o cache KV rodam na CPU. [Execução do Qwen3](../src/models/qwen3/README.md#projeção-de-logits-via-vulkan)
- [x] Na Radeon RADV RENOIR, cinco GGUFs sintéticos produziram os mesmos IDs da CPU, com cache K/V idêntico byte a byte. A suíte comparou 525 logits, 105 por configuração. Os erros absolutos máximos foram zero em F32, `2,38 × 10⁻⁶` em Q8_0, `8,11 × 10⁻⁶` em Q4_K, `2,86 × 10⁻⁶` em Q6_K e `5,72 × 10⁻⁶` com formatos mistos. Os testes também conferiram sessões concorrentes, seleção explícita de GPU e ausência de despachos em passos que não solicitam logits.
- [x] Quatro injeções isoladas de timeout confirmaram que a projeção que falhou completou só um despacho GPU. Cada contexto saudável completou cinco. O fallback produziu os mesmos IDs e preservou o cache K/V. O teste de tipos incompatíveis cobriu configurações com somente vocabulário ativo na GPU, somente up ativo e gate mais down ativos.
- [x] As regressões de CPU e Vulkan passaram no host. O serviço `dev` passou a suíte CPU no Compose. Com a camada Vulkan e a validação de sincronização ativas no serviço `vulkan`, a suíte nativa confirmou as quatro projeções e injetou falhas nas oito alocações de upload e download. Em cada falha, as outras três projeções continuaram no Vulkan e os IDs coincidiram com a CPU.
- [x] As sondagens com 151.936 logits da Sprint 31 voltaram a produzir os IDs `5 5` na Radeon para as saídas Q4_K e Q6_K, com as três projeções da FFN em F32 também habilitadas no Vulkan.
- [ ] Medir custo das transferências e latência de prefill e decode com checkpoints treinados. A validação com o GGUF do WSL e a expansão para outras camadas seguem pendentes.

```bash
make -s -j4 test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint33 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint33-cpu 'NASM=nasm -w+error'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan build/sprint33/vulkan_matvec_test
```

## Sprint 34 · Despacho conjunto de gate e up no Qwen3

- [x] Quando `ffn_gate` e `ffn_up` da última camada têm o mesmo tipo, dimensões e passo de linha, o runtime vincula os dois conjuntos de pesos compactados a um contexto Vulkan. Copia a ativação uma vez e coleta as duas saídas em vetores contíguos antes do SwiGLU na CPU. Com todas as projeções disponíveis, o número de despachos e fences por token previsto caiu de quatro para três. O mesmo despacho usa uma cópia a menos da ativação de gate/up. [ABI do vínculo em par](../src/compute/gpu/vulkan/README.md#matriz-vetor-fp32) · [Execução do Qwen3](../src/models/qwen3/README.md#projeção-de-logits-via-vulkan)
- [x] Na Radeon RADV RENOIR, os GGUFs sintéticos F32, Q8_0, Q4_K, Q6_K e misto produziram os mesmos IDs da CPU e cache KV idêntico byte a byte. Os erros absolutos máximos de 105 logits por caso foram zero, `2,38 × 10⁻⁶`, `8,11 × 10⁻⁶`, `2,86 × 10⁻⁶` e `5,72 × 10⁻⁶`. O caso F32 exercitou 129 componentes por saída, e o caso de tipos diferentes manteve gate e up separados. A suíte conferiu as contagens dos despachos também após timeouts.
- [x] As regressões passaram no host e no Docker Compose, com validação Vulkan e de sincronização na Radeon. O teste nativo conferiu a ordem de duas matrizes Q8_0 sem padding entre seus blocos, o limite cumulativo, ponteiro com overflow, faixa em voo e invalidação do vínculo se a segunda escala for inválida. As sondas confirmaram o uso de contextos separados quando falhou a alocação do contexto agrupado e o recálculo de gate/up em CPU quando houve timeout durante o despacho conjunto.
- [x] Na comparação de tempo de parede da CLI com o GGUF sintético Q6_K de SHA-256 `3a3e5b35f07f913bd304414e2c30776c7c9ca36db7ca37a7e1e451b97145d124`, a mediana foi de 188,003 ms com gate/up separados na Sprint 33 e de 182,033 ms com o par na Sprint 34. Os p95 foram 200,697 ms e 185,906 ms. Foram 20 execuções por binário após três aquecimentos por modo, em ordem alternada, cada uma com 12 IDs gerados a partir de cinco IDs fixos. As saídas coincidiram em todas as repetições. O cronômetro inclui abertura, upload, geração e encerramento do processo. Host Ryzen 7 5825U, Radeon RADV RENOIR com Mesa 25.2.8 e loader Vulkan 1.3.275, afinidade padrão.
- [ ] Medir prefill e decode com um checkpoint treinado, incluindo o GGUF usado no WSL. As demais camadas internas seguem no roadmap.

```bash
make -s -j4 test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint34 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint34-cpu 'NASM=nasm -w+error'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan build/sprint34/vulkan_matvec_test
```

Nas medições alternadas, a chamada foi a mesma para os executáveis das sprints 33 e 34 e o tempo de cada subprocesso foi coletado com `perf_counter_ns`.

```bash
build/sprint34/ramvex-vulkan qwen3-generate build/sprint33/fixtures/qwen3-last-ffn-q6.gguf \
  12 5 7 11 13 17 --gpu-index 0
```

## Sprint 35 · Projeções Q4_K e Q6_K em AVX2

- [x] Implementar matriz-vetor Q4_K e Q6_K em NASM com AVX2. O kernel lê blocos compactados de 256 pesos e acumula produtos com ativações FP32 em registradores. O modo `--backend avx2` seleciona o kernel em sessões Qwen3 de CPU. `--backend cpu` seleciona a referência escalar e a ausência de suporte a AVX2 faz a CLI usar essa referência com aviso. Uma compilação com CPUID simulado conferiu o fallback. [ABI dos kernels](../src/compute/cpu/avx2/README.md#matriz-vetor-q4_k-e-q6_k)
- [x] Conferir 315 logits e 15.360 componentes do cache K/V em três GGUFs sintéticos. Os erros absolutos máximos em logits foram `2,38 × 10⁻⁶` no caso Q4_K, `4,29 × 10⁻⁶` em Q6_K e `2,86 × 10⁻⁶` em pesos mistos. As gerações tiveram 12 IDs idênticos por caso. A suíte também exercitou duas sessões em paralelo, o rollback após falha de scratch, a restauração de MXCSR, a rejeição de uma troca de backend após o primeiro token e a seleção do AVX2 no binário Vulkan com o ICD indisponível.
- [x] Testar linha com padding, pesos e ativações sem alinhamento AVX de 32 bytes, escalas FP16 subnormais e não finitas, overflow e ativações acima do limite vetorial. Os testes conferiram que o caminho vetorial deixa a linha temporária intacta e que a segunda linha deixa seu destino intacto quando a sua escala é inválida.
- [x] Medir 30 amostras por caso após quatro aquecimentos no Ryzen 7 5825U. O ganho mediano das projeções isoladas ficou entre 19,7× e 19,9× em Q4_K e entre 13,5× e 13,6× em Q6_K. Na geração de 12 IDs do GGUF sintético Q6_K, o tempo da CLI passou de 133,803 ms para 90,225 ms. [Método, p95 e amostras](../benchmarks/results/matvec-k-avx2-2026-12-12.md)
- [x] Executar as regressões CPU, Qwen3 e Vulkan no host. A suíte nativa de CPU passou no serviço `dev`. No serviço `vulkan`, os testes nativos de transferência, kernel, Stories260K e sessão Qwen3 passaram com a validação Vulkan e de sincronização. As suítes de comparação dos logits e os benchmarks em Python foram executados no host, pois as imagens de container não incluem o interpretador.
- [ ] Medir e conferir logits com um checkpoint Qwen3 treinado, incluindo o GGUF do WSL.

```bash
make -s -j4 test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint35 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint35-cpu 'NASM=nasm -w+error'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'make -s BUILD_DIR=build/sprint35 test-vulkan test-vulkan-compute test-vulkan-stories &&
    build/sprint35/qwen3_session_vulkan_test build/sprint33/fixtures/qwen3-last-ffn-q6.gguf > /dev/null'
```

O build Vulkan no host usou `SPIRV_AS` e `SPIRV_VAL` apontados para as ferramentas SPIR-V disponíveis em `/tmp/ramvex-spirv.sl0dtF47/usr/bin`.

## Sprint 36 · Prefill em pares e tempo até o primeiro token

- [x] Processar pares de posições por camada na CPU, compartilhando cada linha de pesos no escalar ou cada grupo desquantizado em AVX2. Cada consulta de atenção lê até sua própria posição e os dois pares KV são confirmados juntos. Com Vulkan ativo, a última posição do prompt segue pelo passo unitário, preservando as projeções da última FFN e dos logits na GPU. [Modos de prefill](../src/models/qwen3/README.md#prefill-e-tempo-até-o-primeiro-token)
- [x] Adicionar `--timings` com durações de abertura, preparação e prefill em nanossegundos. Medir também o tempo de parede até a primeira linha de IDs. Com 20 tokens no prompt, a mediana até o primeiro ID caiu de 113,656 ms para 50,289 ms em AVX2, de 167,197 ms para 76,649 ms no escalar e de 215,867 ms para 134,659 ms com Vulkan. A mediana de abertura do GGUF sintético ficou entre 0,024 ms e 0,031 ms. As 600 amostras devolveram o mesmo primeiro ID. [Metodologia e p95](../benchmarks/results/qwen3-prefill-2026-12-12.md)
- [x] Conferir 315 logits e 20.800 componentes K/V byte a byte com o caminho serial dentro de cada backend. Exercitar prompts pares, ímpares, unitários e no limite do contexto, além de ID inválido na segunda posição, capacidade insuficiente, falha de scratch e rollback preservando o prefixo confirmado. Testar fallback escalar quando somente a segunda ativação excede o limite do AVX2.
- [x] Executar as regressões CPU e Vulkan no host e os testes nativos no Compose. A suíte confirmou os despachos Vulkan legados com prefill em lote e serial. O teste em Python comparou as duas estratégias com o mesmo prompt par.
- [ ] Confirmar a latência em checkpoints treinados e medir abertura e primeiro toque com cache frio.

```bash
make -s -j4 test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories \
  BUILD_DIR=build/sprint36 'NASM=nasm -w+error'
docker compose exec -T dev make -s -j4 test demo \
  BUILD_DIR=/tmp/ramvex-sprint36-cpu 'NASM=nasm -w+error'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'make -s BUILD_DIR=build/sprint36 test-vulkan test-vulkan-compute test-vulkan-stories &&
    build/sprint36/ramvex-vulkan qwen3-generate build/sprint33/fixtures/qwen3-last-ffn-q6.gguf \
      1 5 7 11 13 --gpu-index 0 --prefill batch --timings'
```

## Sprint 37 · Projeções CPU com workers persistentes

- [x] Dividir as linhas das projeções de CPU do Qwen3 em fatias contíguas. A thread da sessão calcula uma fatia e as demais são executadas por workers NASM persistentes. Cada worker usa pilha com página de guarda, área temporária própria e uma vista imutável da matriz. A sessão espera todas as fatias antes de reutilizar buffers ou confirmar o cache KV. `--threads N` inclui a thread da sessão. Matrizes com menos de 32.768 pesos ou menos linhas do que workers seguem pela thread da sessão. [Uso e ciclo de vida](../src/models/qwen3/README.md#projeções-com-múltiplas-threads-de-cpu)
- [x] Conferir logits, cache KV e IDs com 1, 2, 4 e 6 threads em GGUFs sintéticos. As saídas coincidiram byte a byte com uma thread dentro do mesmo backend. A suíte nativa executou 300 projeções consecutivas com 13 linhas para seis threads, propagou um erro de cálculo na última fatia e confirmou reuso e reabertura do pool. Duas sessões de CLI em paralelo produziram os mesmos IDs da execução individual.
- [x] Confirmar com `strace` cinco chamadas `clone` durante uma geração de 12 IDs com seis threads totais. Injetar falha na terceira criação de thread e na segunda página de guarda. Em cada caso a CLI retornou erro e encerrou as threads criadas, preservando stdout vazio.
- [x] Medir 30 amostras por configuração com escalar e AVX2, após quatro aquecimentos. Em AVX2, seis threads reduziram a mediana até o primeiro ID de 16,464 ms para 5,940 ms e aumentaram a vazão de 170,2 para 704,6 tokens/s. Os 240 casos geraram a mesma sequência de IDs. O menor p95 até o primeiro ID em AVX2 foi de 9,769 ms com quatro threads. [Amostras e reprodução](../benchmarks/results/qwen3-threads-2026-12-12.md)
- [x] Executar as regressões CPU e Vulkan no host. O serviço `dev` do Compose passou a suíte nativa, o teste do pool e uma geração com seis threads. O serviço `vulkan` confirmou os despachos de logits e da última FFN com seis threads de CPU e a validação de sincronização ativa.
- [ ] Medir a escala em checkpoints treinados maiores e em sessões concorrentes com pressão de memória.

```bash
make -s -j4 BUILD_DIR=build/sprint37 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories
docker compose exec -T dev sh -ec 'make -s -j4 BUILD_DIR=/tmp/ramvex-sprint37-cpu \
  test demo /tmp/ramvex-sprint37-cpu/cpu_row_pool_test && /tmp/ramvex-sprint37-cpu/cpu_row_pool_test'
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan build/sprint37/ramvex-vulkan qwen3-generate build/sprint33/fixtures/qwen3-last-ffn-q6.gguf \
    2 5 7 11 13 17 --gpu-index 0 --threads 6 --timings
```

## Sprint 38 · Validação da GPU e medição da fence

- [x] Vincular o teste de transferência ao índice do dispositivo e conferir o nome reportado pelo teste e pelo benchmark. O verificador exige um único nome correspondente e retém o CSV até validar o dispositivo efetivamente aberto. O modo `--fence` mede a chamada real de `vkWaitForFences` dentro da coleta. O modo de benchmark anterior continua disponível.
- [x] No host Linux, a enumeração do RAMVEX confirmou a Radeon física em `0000:04:00.0`. As 160 amostras passaram na comparação byte a byte. Para 4 KiB, as medianas foram 26,499 µs na espera da fence e 62,771 µs no percurso completo. Para 16 MiB, foram 2,875 ms e 122,627 ms. O teste de sincronização em Compose confirmou timeout, preservação da faixa em voo e coleta posterior na Radeon com a camada Khronos de validação ativa. As regressões Vulkan de cópia, compute, Stories260K e Qwen3 passaram no host. [Medições da Radeon e escopo](../benchmarks/results/vulkan-fence-radeon-2026-12-12.md)
- [x] Reproduzir a enumeração por software restringindo o loader ao ICD llvmpipe. O log do loader confirmou llvmpipe e o RAMVEX retornou lista vazia. O benchmark rejeitou o índice 0 nesse controle. O verificador também recusou medir a GTX 1650 na enumeração normal deste host, porque a única GPU elegível era a Radeon.
- [-] Confirmar a GTX 1650 no WSL e obter suas medidas. O reteste do usuário encontrou apenas llvmpipe. O host conectado tem Radeon e não possui `/dev/dxg`. A GTX precisa aparecer através de um ICD Vulkan acelerado na distribuição usada para medir. [Diagnóstico e teste dirigido à GTX 1650](../src/compute/gpu/vulkan/README.md#verificar-uma-gpu-no-wsl)

```bash
make -s -j4 BUILD_DIR=build/sprint38 'NASM=nasm -w+error' \
  test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3 build/sprint38/vulkan_copy_bench
VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json VK_LOADER_DEBUG=driver \
  build/sprint38/ramvex-vulkan gpu-info --details
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan build/sprint38/vulkan_transfer_test t 0
```

## Sprint 39 · Leitura de volta Vulkan com cache

- [x] Preferir `HOST_CACHED` nos buffers de download enquanto o upload conserva o primeiro tipo compatível. Se o buffer admitir somente tipos sem a flag preferida, a seleção retorna ao primeiro `HOST_VISIBLE` permitido por `memoryTypeBits`. Se a alocação preferida retornar `VK_ERROR_OUT_OF_DEVICE_MEMORY`, tenta esse primeiro tipo. Continua usando barreira, fence e invalidação antes de ler. [Contrato do buffer](../src/compute/gpu/vulkan/README.md)
- [x] Conferir a seleção com máscaras e propriedades sintéticas. Na Radeon, o upload abriu o tipo 2 e o download abriu o tipo 5 em cache. Com falha injetada no download em cache, a sequência foi 2, 5, 2 e as oito transferências continuaram corretas. Os testes Vulkan no Compose passaram com a camada de validação e sincronização ativa. As regressões CPU, Stories260K e Qwen3 passaram no host.
- [x] Medir 640 transferências com os binários anterior e atual. Em 16 MiB, a mediana do percurso caiu de 119,067 ms para 6,498 ms. No Qwen3 sintético Q6_K com 151.936 logits, a mediana até o primeiro ID caiu de 126,037 ms para 108,081 ms, com o mesmo ID `5` nas 24 amostras. [Metodologia, p95 e amostras](../benchmarks/results/vulkan-cached-readback-2026-12-12.md)
- [ ] Repetir a medição de download em GPU discreta. A validação da GTX 1650 depende da enumeração pelo loader no WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint39 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3 \
  build/sprint39/vulkan_copy_bench
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'build/sprint39/vulkan_transfer_test t 0 && build/sprint39/vulkan_matvec_test'
```

## Sprint 40 · Projeção de saída da atenção em Vulkan

- [x] Vincular `attn_output.weight` da última camada do Qwen3 a um contexto Vulkan independente. O kernel recebe as saídas da atenção calculadas na CPU e devolve o vetor usado no resíduo. A CLI inicializa essa projeção após emitir o primeiro ID quando já há outra projeção Vulkan e a geração continua. Quando é a única projeção elegível, inicializa antes do prefill. [Execução do Qwen3](../src/models/qwen3/README.md#projeção-de-logits-via-vulkan)
- [x] Conferir 525 logits e o cache KV com a CPU em cinco GGUFs que exercitam F32, Q8_0, Q4_K, Q6_K e pesos mistos. O erro absoluto máximo foi `9,54 × 10⁻⁶` e o cache KV coincidiu byte a byte. Os IDs coincidiram com a CPU. A suíte injetou timeout em `attn_output` e nas demais projeções com gate/up agrupados e separados. Uma injeção de erro de alocação confirmou a recuperação na CPU com os demais contextos na GPU. Os testes nativos também passaram no Compose com validação de sincronização.
- [x] Medir 20 amostras por configuração na Radeon com o mesmo GGUF nas Sprints 39 e 40. Na largura 2.048, a mediana dos 11 passos após o primeiro ID caiu de 210,048 ms para 198,945 ms. Na largura 768, subiu de 82,892 ms para 85,900 ms. Os IDs coincidiram em todas as 120 amostras. [Medianas, p95 e reprodução](../benchmarks/results/qwen3-attn-output-2026-12-12.md)
- [ ] Medir a projeção com checkpoint treinado e com a GTX 1650 exposta ao Vulkan do WSL. As projeções anteriores a `attn_output` e as das demais camadas ainda ficam na CPU.

```bash
make -s -j4 BUILD_DIR=build/sprint40 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint40-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'build/sprint40/qwen3_session_vulkan_test build/sprint40/fixtures/qwen3-attn-q6-768.gguf > /dev/null &&
    LD_PRELOAD=build/sprint40/vulkan_wait_timeout_5.so build/sprint40/qwen3_session_vulkan_test \
    build/sprint40/fixtures/qwen3-attn-q6-768.gguf a > /dev/null'
```

## Sprint 41 · Dispositivo Vulkan compartilhado no Qwen3

- [x] Usar uma instância, um dispositivo lógico e uma fila Vulkan por sessão do Qwen3. Cada projeção continua com sua área mapeada, pool de comandos, pipeline e fence. Uma sonda GDB contou quatro criações de dispositivo e quatro destruições antes da mudança, e uma de cada depois, ao gerar 12 IDs com gate/up agrupados. As projeções são liberadas antes do dispositivo proprietário. [Contrato Vulkan](../src/compute/gpu/vulkan/README.md#capacidades-independentes-dos-mapas)
- [x] Validar o dispositivo e a fila compartilhados nas sessões de teste. Os logits, IDs e cache KV continuaram dentro dos critérios em F32, Q8_0, Q4_K, Q6_K e formatos mistos. Um timeout deixou a faixa pendente no contexto afetado enquanto as outras fences continuaram a ser coletadas. Uma falha injetada em `vkAllocateMemory` desativou somente `attn_output`. Uma perda simulada do dispositivo impediu novas esperas na GPU e a geração terminou na CPU com os mesmos IDs.
- [x] Medir o custo de preparação e execução nas mesmas matrizes Q6_K de largura 768 e 2.048 da Sprint 40. A mediana de preparação caiu de 47,160 ms para 32,187 ms e de 48,837 ms para 31,913 ms. As 120 amostras preservaram a sequência de 12 IDs. [Medianas, p95 e amostras](../benchmarks/results/qwen3-vulkan-shared-device-2026-12-12.md)
- [x] Executar as regressões CPU e Vulkan no host. Os testes nativos de CPU passaram no Compose. No serviço Vulkan, as execuções normal, com timeout e com perda simulada do dispositivo passaram com a camada Khronos e a validação de sincronização ativas.
- [ ] Medir com checkpoints treinados e com a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint41 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint41-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint40/fixtures/qwen3-attn-q6-768.gguf
    build/sprint41/qwen3_session_vulkan_test "$model" > /dev/null
    LD_PRELOAD=build/sprint41/vulkan_wait_timeout_5.so build/sprint41/qwen3_session_vulkan_test "$model" a > /dev/null
    LD_PRELOAD=build/sprint41/vulkan_device_lost.so build/sprint41/ramvex-vulkan qwen3-generate \
      "$model" 3 5 7 11 13 17 --gpu-index 0'
```

## Sprint 42 · Pipelines Vulkan compartilhados no Qwen3

- [x] Reutilizar um pipeline e seus layouts por formato de peso e por dispositivo da sessão. Cada projeção mantém seus descritores, buffers, comandos e fence. Uma sonda GDB contou a redução de quatro criações e quatro destruições para uma de cada no GGUF Q6_K de largura 2.048. [Contrato Vulkan](../src/compute/gpu/vulkan/README.md#capacidades-independentes-dos-mapas)
- [x] Conferir o reuso por formato e a liberação após a última projeção. Os testes Vulkan passaram com 525 logits comparados à referência e cache KV idêntico nos cenários F32, Q8_0, Q4_K, Q6_K e misto. O maior erro absoluto nos logits foi `9,54e-6`. Uma falha injetada na primeira criação do pipeline permitiu nova tentativa na projeção seguinte. Uma falha no pool de descritores preservou o pipeline para a próxima projeção. Nas duas injeções, os logits usaram CPU e a sessão preservou os 12 IDs.
- [x] Medir a preparação e a geração na Radeon integrada. Nas larguras 768 e 2.048, a mediana até o primeiro ID variou de 56,607 para 56,750 ms e de 93,476 para 94,706 ms. A CPU AVX2 teve menor latência mediana nas duas larguras sintéticas. [Medianas, p95 e amostras](../benchmarks/results/qwen3-vulkan-shared-pipelines-2026-12-12.md)
- [x] Executar as regressões de CPU e Vulkan no host e os testes nativos de CPU no Compose. As execuções normal, com timeout e com perda simulada do dispositivo passaram na Radeon com a camada Khronos e a validação de sincronização no Compose.
- [ ] Repetir as medições com checkpoints treinados e com a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint42 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint42-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint40/fixtures/qwen3-attn-q6-768.gguf
    build/sprint42/qwen3_session_vulkan_test "$model" > build/sprint42/session-normal.out
    LD_PRELOAD=build/sprint42/vulkan_wait_timeout_5.so build/sprint42/qwen3_session_vulkan_test \
      "$model" a > build/sprint42/session-timeout.out
    LD_PRELOAD=build/sprint42/vulkan_device_lost.so build/sprint42/ramvex-vulkan qwen3-generate \
      "$model" 3 5 7 11 13 17 --gpu-index 0'
```

## Sprint 43 · Qwen3 com Vulkan e AVX2 na mesma sessão

- [x] Usar AVX2 nas projeções Q4_K e Q6_K executadas na CPU em `auto` e `vulkan`. A seleção considera as capacidades dos workers quando há múltiplas threads. A sonda GDB contou 47 submissões na Radeon antes e depois da mudança, com os mesmos 12 IDs. A simulação de CPU sem AVX2 manteve as 47 submissões e usou o caminho escalar para as projeções de CPU.
- [x] Conferir 525 logits, cache K/V e IDs em F32, Q8_0, Q4_K, Q6_K e formatos mistos. O erro absoluto máximo frente à referência escalar foi `1,05e-5`. Os pares K/V ficaram idênticos à execução de CPU com o mesmo kernel. O teste de geração Q6_K preservou os IDs com 1, 2, 4 e 6 threads e após timeout, perda de dispositivo ou ausência de ICD.
- [x] Medir duas séries nas larguras 768 e 2.048. A mediana de prefill das séries reunidas caiu de 25,296 para 14,569 ms e de 64,464 para 36,963 ms. Na largura 2.048, a redução na mediana até o primeiro ID foi de 22,8% e 28,4% nas séries individuais. [Medianas, p95 e amostras](../benchmarks/results/qwen3-vulkan-avx2-2026-12-12.md)
- [x] Executar regressões CPU e Vulkan no host. Os testes nativos de CPU passaram no Compose. As execuções normal, com timeout e com perda simulada do dispositivo passaram na Radeon com a camada Khronos e a validação de sincronização no Compose.
- [ ] Medir com checkpoints treinados e com a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint43 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint43-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint40/fixtures/qwen3-attn-q6-768.gguf
    build/sprint43/qwen3_session_vulkan_test "$model" > build/sprint43/session-normal.out
    LD_PRELOAD=build/sprint43/vulkan_wait_timeout_5.so build/sprint43/qwen3_session_vulkan_test \
      "$model" a > build/sprint43/session-timeout.out
    LD_PRELOAD=build/sprint43/vulkan_device_lost.so build/sprint43/ramvex-vulkan qwen3-generate \
      "$model" 3 5 7 11 13 17 --gpu-index 0'
```

## Sprint 44 · Gravação de KV na última camada do prefill

- [x] Nos passos unitários e em pares que só alimentam o cache, encerrar a última camada depois de gravar K e V. A sonda GDB contou a redução de 32 para 28 chamadas de atenção e de SwiGLU na CPU ao gerar 12 IDs a partir de cinco tokens. O teste usou 47 submissões Vulkan por geração nos modos `batch` e `serial`.
- [x] Conferir os logits finais e o cache byte a byte com o caminho que calcula logits em cada posição nos casos F32 e misto. Uma falha injetada por limite da arena em um par sem logits preservou a posição já confirmada e descartou as duas posições provisórias. As suítes de CPU, AVX2 e Vulkan passaram no host.
- [x] Medir prefill e tempo até o primeiro ID na Radeon integrada. Nas séries reunidas, o prefill caiu 12,4% na largura 768 e 11,8% na largura 2.048. O tempo mediano até o primeiro ID caiu 4,1% e 7,3%, respectivamente. As 240 amostras preservaram os IDs. [Medianas, p95 e amostras](../benchmarks/results/qwen3-prefill-kv-2026-12-12.md)
- [x] Rodar testes nativos de CPU no Compose e validar sessão normal, prefill em pares, timeout e perda simulada de dispositivo com a camada Khronos e a validação de sincronização no serviço Vulkan.
- [ ] Medir com checkpoints treinados e com a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint44 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint44-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint40/fixtures/qwen3-attn-q6-768.gguf
    build/sprint44/qwen3_session_vulkan_test "$model" > build/sprint44/session-normal.out
    LD_PRELOAD=build/sprint44/vulkan_wait_timeout_5.so build/sprint44/qwen3_session_vulkan_test \
      "$model" a > build/sprint44/session-timeout.out
    build/sprint44/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 17 --gpu-index 0 \
      > build/sprint44/compose-batch.out
    LD_PRELOAD=build/sprint44/vulkan_device_lost.so build/sprint44/ramvex-vulkan qwen3-generate \
      "$model" 3 5 7 11 13 17 --gpu-index 0'
```

## Sprint 45 · Último par do prefill em Vulkan

- [x] Conservar os pares até o fim do prompt. Na última camada, o par compartilha as projeções de K e V na CPU e a segunda posição completa a atenção e a FFN. O GDB contou 26 chamadas unitárias de camada e duas em par na Sprint 44, e 22 unitárias e quatro em par na Sprint 45. As duas execuções fizeram 47 submissões Vulkan e produziram os mesmos 12 IDs.
- [x] Conferir logits e cache K/V byte a byte com o modo serial nos cinco casos Vulkan, incluindo pesos mistos. Uma falha de scratch no par descartou as duas posições provisórias e manteve o prefixo confirmado. O timeout injetado na projeção de atenção do primeiro par permitiu o fallback com resultado dentro da tolerância da execução em CPU.
- [x] Medir o prefill com um prompt de quatro tokens na Radeon integrada. Nas séries reunidas, a mediana de prefill caiu 32,5% na largura 768 e 34,1% na 2.048. A mediana até o primeiro ID caiu 8,6% e 17,3%, respectivamente. As 240 amostras preservaram os IDs. [Medianas, p95 e amostras](../benchmarks/results/qwen3-prefill-last-pair-2026-12-12.md)
- [x] Rodar regressões CPU e Vulkan no host e os testes nativos de CPU no Compose. O serviço Vulkan passou na sessão em pares, no timeout e na perda simulada de dispositivo com a camada Khronos e a validação de sincronização ativas.
- [ ] Medir com checkpoints treinados e com a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint45 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint45-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint40/fixtures/qwen3-attn-q6-768.gguf
    build/sprint45/qwen3_session_vulkan_test "$model" p > build/sprint45/session-pair.out
    LD_PRELOAD=build/sprint45/vulkan_wait_timeout_5.so build/sprint45/qwen3_session_vulkan_test \
      "$model" pa > build/sprint45/session-pair-timeout.out
    build/sprint45/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --gpu-index 0 \
      > build/sprint45/compose-batch.out
    LD_PRELOAD=build/sprint45/vulkan_device_lost.so build/sprint45/ramvex-vulkan qwen3-generate \
      "$model" 3 5 7 11 13 --gpu-index 0'
```

## Sprint 46 · Reutilização da gravação de comandos Vulkan

- [x] Reenviar a gravação das projeções residentes para o mesmo vínculo e tamanho de lote. A sonda GDB contou a redução de 47 gravações e resets para quatro de cada, com as mesmas 47 submissões e os mesmos 12 IDs no Qwen3 de largura 2.048.
- [x] Conferir a resposta com ativações diferentes e testar reenvio direto, troca de lote, troca de colunas, vínculo incompleto, timeout e perda simulada de dispositivo. A faixa pendente permaneceu protegida até a coleta. O serviço Vulkan no Compose passou nos testes de cópia, matriz-vetor e geração com a camada Khronos e a validação de sincronização.
- [x] Corrigir a reserva do teste Python de Stories260K de 464 para 496 bytes e validar o layout do objeto NASM antes de carregar o runtime. A reserva antiga foi rejeitada na sondagem. A suíte completa comparou o checkpoint original com CPU, AVX2/FMA e Vulkan, incluindo projeção FP32, Q8_0, lotes e rollback.
- [x] Medir o custo da projeção isolada e a geração. Em 32 projeções FP32 residentes, a mediana de submissão caiu de 0,609 para 0,516 ms. No Qwen3, a variação mediana dos 11 IDs seguintes ficou abaixo de 1% nas duas larguras. As 240 amostras do Qwen3 preservaram os IDs. [Medianas, p95 e amostras](../benchmarks/results/vulkan-command-reuse-2026-12-12.md)
- [ ] Medir com checkpoints treinados do Qwen3 e com a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint46 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
python3 -B tests/check_stories260k.py build/stories260K.gguf build/stories260K-original.bin \
  --build build/sprint46 --vulkan --avx2 --q8
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint46-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint40/fixtures/qwen3-attn-q6-768.gguf
    build/sprint46/vulkan_transfer_test
    build/sprint46/vulkan_matvec_test
    build/sprint46/qwen3_session_vulkan_test "$model" p > build/sprint46/session-pair.out
    LD_PRELOAD=build/sprint46/vulkan_wait_timeout_5.so build/sprint46/qwen3_session_vulkan_test \
      "$model" pa > build/sprint46/session-pair-timeout.out
    build/sprint46/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --gpu-index 0 \
      > build/sprint46/compose-batch.out
    LD_PRELOAD=build/sprint46/vulkan_device_lost.so build/sprint46/ramvex-vulkan qwen3-generate \
      "$model" 3 5 7 11 13 --gpu-index 0'
```

## Sprint 47 · Envio de gate e up antes da primeira espera

- [x] Experimentar duas submissões na mesma fila antes de coletar as projeções gate e up, com pesos em Q4_K e Q6_K. O GDB confirmou a ordem e contou 59 submissões e 59 esperas com os mesmos 12 IDs em cada versão.
- [x] Conferir logits e cache K/V com a referência em CPU. Os testes cobriram timeout separado de gate e up no primeiro par que gera logits e passaram com validação de sincronização no Compose. As injeções de falta de memória no segundo envio e de perda do dispositivo na primeira espera preservaram os IDs.
- [x] Medir em duas larguras e preservar o caminho padrão. A mediana de decode subiu 0,2% na largura 768 e 0,3% na 2.048. O patch recompilado em uma cópia isolada reproduziu o binário do experimento. O build padrão corresponde byte a byte ao da Sprint 46. [Medianas, amostras e reprodução](../benchmarks/results/qwen3-vulkan-gate-up-2026-12-12.md)
- [ ] Retestar a ordem de envio com checkpoints treinados e com a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint47-default 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint47-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint47/fixtures/qwen3-gate-q4-up-q6-768.gguf
    build/sprint47/qwen3_session_vulkan_test "$model" p > build/sprint47/session-pair.out
    LD_PRELOAD=build/sprint47/vulkan_wait_timeout_7.so build/sprint47/qwen3_session_vulkan_test \
      "$model" pg > build/sprint47/session-gate-timeout.out
    LD_PRELOAD=build/sprint47/vulkan_wait_timeout_8.so build/sprint47/qwen3_session_vulkan_test \
      "$model" pu > build/sprint47/session-up-timeout.out
    build/sprint47/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --gpu-index 0 \
      > build/sprint47/compose-batch.out'
```

## Sprint 48 · Projeções Q5_K em Vulkan

- [x] Acrescentar Q5_K ao módulo SPIR-V e ao cache de pipelines por formato. Validar Vulkan 1.0 com `spirv-as` e `spirv-val`. O teste nativo conferiu o quinto bit em grupos distintos, origem desalinhada, lotes e rejeição de escala inválida.
- [x] Conferir logits, IDs e cache K/V em Q5_K e nos formatos anteriores. A suíte comparou 630 logits com a CPU. Em Q5_K, o erro absoluto máximo foi `4,2e-5`, com cache idêntico ao da referência que usa os mesmos kernels na CPU. O host e o Compose passaram nos testes de timeout e fallback.
- [x] Medir a FFN Q5_K em duas larguras. A mediana do decode caiu 44,5% na largura 768 e 46,9% na 2.048. A mediana até o primeiro ID caiu 12,5% e 20,2%. O controle Q6_K de largura 2.048 teve variação de 0,2% no decode. A sonda contou 23 e 47 submissões no Q5_K de largura 2.048 antes e depois, com os mesmos 12 IDs. [Medianas, p95 e amostras](../benchmarks/results/qwen3-vulkan-q5-k-2026-12-12.md)
- [ ] Medir pesos treinados do Qwen3 e testar a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint48 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint48-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/sprint48/fixtures/qwen3-q5.gguf
    build/sprint48/vulkan_matvec_test
    build/sprint48/qwen3_session_vulkan_test "$model" p > build/sprint48/session-pair.out
    LD_PRELOAD=build/sprint48/vulkan_wait_timeout_6.so build/sprint48/qwen3_session_vulkan_test \
      "$model" pg > build/sprint48/session-timeout.out
    build/sprint48/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --gpu-index 0 \
      > build/sprint48/compose-generation.out'
```

## Sprint 49 · Projeções Q4_0 em Vulkan

- [x] Acrescentar Q4_0 ao módulo SPIR-V de Q8_0 e ao cache de pipelines por formato. `spirv-as` e `spirv-val` passaram no alvo Vulkan 1.0. O teste nativo conferiu ambos os nibbles, escala subnormal, origem desalinhada, preenchimento, lotes e rejeição de infinito.
- [x] Conferir logits, IDs e cache K/V nos sete casos sintéticos e no GGUF publicado de pesos aleatórios. No publicado, o erro absoluto máximo em 640 logits perante a CPU do RAMVEX foi `2,38419e-7`. Cache K/V e 12 IDs coincidiram. Os testes passaram no host e no Compose, incluindo timeout e fallback.
- [x] Medir a FFN Q4_0 em duas larguras. A mediana do decode caiu 29,3% na largura 768 e 30,9% na 2.048. A mediana até o primeiro ID caiu 6,4% e 12,7%. No controle Q8_0 de largura 768, a mediana do decode subiu 0,4%. [Medianas, p95 e amostras](../benchmarks/results/qwen3-vulkan-q4-0-2026-12-12.md)
- [ ] Medir pesos treinados do Qwen3 e testar a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint49 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
python3 -B tests/check_qwen3.py build/sprint49/ramvex-vulkan build/sprint49/qwen3_session_vulkan_test \
  --published build/qwen3-test/qwen3-Q4_0.gguf build/qwen3-test/reference.json
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint49-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec 'model=build/qwen3-test/qwen3-Q4_0.gguf
    build/sprint49/vulkan_matvec_test
    build/sprint49/qwen3_session_vulkan_test "$model" p > build/sprint49/session-pair.out
    LD_PRELOAD=build/sprint49/vulkan_wait_timeout_6.so build/sprint49/qwen3_session_vulkan_test \
      "$model" pg > build/sprint49/session-timeout.out
    build/sprint49/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --gpu-index 0 \
      > build/sprint49/compose-generation.out'
```

## Sprint 50 · Projeções F16 e BF16 em Vulkan

- [x] Adicionar F16 e BF16 ao matvec residente em SPIR-V 1.0 e verificar os pesos durante a cópia em NASM com SSE2. A área de entrada mantém os pesos de 16 bits e alinha os vetores FP32 após a matriz. Os testes conferiram origens desalinhadas, linhas e colunas ímpares, pares de matrizes, lotes, estouro de tamanho, NaN, infinito e overflow na coleta. Também conferiram produtos normais com operandos subnormais.
- [x] Comparar 1.050 logits em dez GGUFs sintéticos na Radeon RADV RENOIR. Nos casos F16 e BF16, os logits coincidiram com a CPU com AVX2, com desvios absolutos máximos de `5,25e-6` e `5,96e-6` perante a referência escalar. Os IDs e o cache K/V coincidiram com a CPU com AVX2. As suítes do host e do Compose exercitaram timeout e retomada na CPU. Uma falha injetada no upload de `ffn_down` manteve as demais projeções elegíveis na GPU e preservou os 12 IDs nos dois formatos. O GGUF Q4_0 de pesos aleatórios publicado passou na regressão.
- [x] Medir a FFN F16 e BF16 antes e depois da mudança. F16 entrou no modo automático. A mediana do decode BF16 na largura 2.048 variou entre as séries, com caudas longas. O modo automático calcula as projeções BF16 na CPU e `--backend vulkan` habilita esse formato na GPU. [Medianas, p95 e amostras](../benchmarks/results/qwen3-vulkan-f16-bf16-2026-12-12.md)
- [ ] Validar checkpoints treinados do Qwen3 e medir a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint50 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
python3 -B tests/check_qwen3.py build/sprint50/ramvex-vulkan build/sprint50/qwen3_session_vulkan_test \
  --published build/qwen3-test/qwen3-Q4_0.gguf build/qwen3-test/reference.json
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint50-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    build/sprint50/vulkan_matvec_test
    for fixture in f16-768 bf16-2048; do
      model="build/sprint50/fixtures/qwen3-$fixture.gguf"
      build/sprint50/qwen3_session_vulkan_test "$model" p > "build/sprint50/$fixture-compose-pair.out"
      LD_PRELOAD=build/sprint50/vulkan_wait_timeout_6.so build/sprint50/qwen3_session_vulkan_test \
        "$model" pg > "build/sprint50/$fixture-compose-timeout.out"
      build/sprint50/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --backend vulkan --gpu-index 0 \
        > "build/sprint50/$fixture-compose-generation.out"
      build/sprint50/ramvex qwen3-generate "$model" 12 5 7 11 13 --backend avx2 \
        | cmp - "build/sprint50/$fixture-compose-generation.out"
    done'
```

## Sprint 51 · Pesos BF16 por colunas no Vulkan

- [x] Transpor os pesos BF16 por blocos com SSE2 antes de gravá-los no mapa Vulkan. Cada bloco usa até 2 KiB temporários na pilha. Invocações vizinhas leem pesos contíguos da mesma coluna. O shader mantém a ordem escalar da soma por linha.
- [x] Validar o par de matrizes 33 × 35 com duas ativações, origem desalinhada, caudas e rejeição de NaN e infinito. A suíte Qwen3 comparou 1.050 logits na Radeon. No caso BF16, os logits e o cache K/V coincidiram com a CPU com AVX2. O desvio máximo perante a referência escalar foi `5,96e-6`. As suítes passaram no host e no Compose, com recuperação em CPU após timeout e uma falha de alocação em `ffn_down`.
- [x] Medir o BF16 em duas larguras e registrar os clocks da Radeon. Na largura 2.048, a mediana de decode para 11 IDs caiu de 283,454 para 252,554 ms com Vulkan explícito. O primeiro ID levou 80,097 ms na mediana perante 75,855 ms do modo automático da Sprint 50. A política automática continua executando BF16 na CPU. [Tempos, p95 e telemetria](../benchmarks/results/qwen3-vulkan-bf16-columns-2026-12-12.md)
- [ ] Validar checkpoints treinados do Qwen3 e medir a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint51 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
python3 -B tests/check_qwen3.py build/sprint51/ramvex-vulkan build/sprint51/qwen3_session_vulkan_test \
  --published build/qwen3-test/qwen3-Q4_0.gguf build/qwen3-test/reference.json
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint51-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    build/sprint51/vulkan_matvec_test
    model=build/sprint50/fixtures/qwen3-bf16-2048.gguf
    build/sprint51/qwen3_session_vulkan_test "$model" p > build/sprint51/compose-pair.out
    LD_PRELOAD=build/sprint51/vulkan_wait_timeout_6.so build/sprint51/qwen3_session_vulkan_test \
      "$model" pg > build/sprint51/compose-timeout.out
    build/sprint51/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --backend vulkan --gpu-index 0 \
      > build/sprint51/compose-generated.out
    build/sprint51/ramvex qwen3-generate "$model" 12 5 7 11 13 --backend avx2 \
      | cmp - build/sprint51/compose-generated.out'
```

## Sprint 52 · Inicialização do Vulkan após o primeiro ID

- [x] Adicionar `--backend vulkan-decode` ao Qwen3. O prefill e o primeiro ID usam CPU. Para uma continuação maior, a CLI inicializa as projeções Vulkan uma vez, entre os dois primeiros IDs, e mantém o cache K/V confirmado. Uma geração de um único ID encerra na CPU.
- [x] Comparar a transição com a sessão CPU e conferir a contagem de despachos Vulkan. Os 105 logits e o cache K/V coincidiram no caso BF16 sintético com os mesmos kernels na CPU. O teste verificou a rejeição de ativação durante um checkpoint, prefill em pares e serial, ICD ausente, índice inválido e recuperação em CPU após timeout e falha de alocação em `ffn_down`. O host e o Compose passaram nas regressões, com validação de sincronização no Compose.
- [x] Medir o primeiro ID, o intervalo até o segundo e o decode depois da transição. No BF16 de largura 2.048, o primeiro ID passou de 78,144 para 42,514 ms. A espera pelo segundo passou de 22,423 para 63,500 ms e os dez IDs seguintes passaram de 227,856 para 228,883 ms. O modo é opcional. [Amostras e telemetria](../benchmarks/results/qwen3-vulkan-decode-start-2026-12-12.md)
- [ ] Validar checkpoints treinados do Qwen3 e medir a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint52 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
python3 -B tests/check_qwen3.py build/sprint52/ramvex-vulkan build/sprint52/qwen3_session_vulkan_test \
  --published build/qwen3-test/qwen3-Q4_0.gguf build/qwen3-test/reference.json
docker compose exec -T dev make -s -j4 BUILD_DIR=/tmp/ramvex-sprint52-cpu 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    model=build/sprint50/fixtures/qwen3-bf16-2048.gguf
    build/sprint52/vulkan_matvec_test
    build/sprint52/qwen3_session_vulkan_test "$model" v > build/sprint52/compose-session.out
    build/sprint52/ramvex qwen3-generate "$model" 12 5 7 11 13 --backend avx2 \
      > build/sprint52/cpu-generate.out
    build/sprint52/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --backend vulkan-decode --gpu-index 0 \
      > build/sprint52/compose-generate.out
    LD_PRELOAD=build/sprint52/vulkan_wait_timeout_6.so build/sprint52/ramvex-vulkan \
      qwen3-generate "$model" 12 5 7 11 13 --backend vulkan-decode --gpu-index 0 \
      > build/sprint52/compose-timeout.out
    cmp build/sprint52/cpu-generate.out build/sprint52/compose-generate.out
    cmp build/sprint52/cpu-generate.out build/sprint52/compose-timeout.out'
```

## Sprint 53 · Projeções BF16 em AVX2

- [x] Converter pesos BF16 em registradores e calcular oito linhas por grupo AVX2, acumulando as colunas na ordem da referência escalar. O kernel reusa os pesos para duas ativações no prefill em pares e trata as caudas de linhas e colunas.
- [x] Verificar igualdade bit a bit em matrizes desalinhadas com padding e dimensões ímpares. Os testes de NaN, infinito, subnormal e overflow conferiram a publicação das linhas anteriores à primeira saída inválida. O Qwen3 sintético conferiu 105 logits, 320 componentes K/V e IDs com 1, 2, 4 e 6 threads.
- [x] Exercitar o fallback de Vulkan e medir o cálculo por matriz e a geração. Na largura 2.048, a mediana até o primeiro ID em `vulkan-decode` caiu de 38,255 para 30,133 ms. Em CPU com AVX2, a mediana total caiu de 301,496 para 219,962 ms. [Medianas, p95 e amostras](../benchmarks/results/qwen3-bf16-avx2-2026-12-12.md)
- [ ] Validar checkpoints treinados do Qwen3 e medir a GTX 1650 exposta ao Vulkan do WSL.

```bash
make -s -j4 BUILD_DIR=build/sprint53 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
python3 -B tests/check_qwen3.py build/sprint53/ramvex-vulkan build/sprint53/qwen3_session_vulkan_test \
  --published build/qwen3-test/qwen3-Q4_0.gguf build/qwen3-test/reference.json
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint53/dev 'NASM=nasm -w+error' \
  test demo build/sprint53/dev/qwen3_session_test build/sprint53/dev/cpu_row_pool_test
docker compose exec -T dev build/sprint53/dev/cpu_row_pool_test
python3 -B tests/check_qwen3.py build/sprint53/dev/ramvex build/sprint53/dev/qwen3_session_test
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    model=build/sprint50/fixtures/qwen3-bf16-2048.gguf
    build/sprint53/vulkan_matvec_test
    build/sprint53/qwen3_session_vulkan_test "$model" v > build/sprint53/compose-session.out
    build/sprint53/ramvex qwen3-generate "$model" 12 5 7 11 13 --backend cpu \
      > build/sprint53/cpu-generate.out
    build/sprint53/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --backend vulkan-decode --gpu-index 0 \
      > build/sprint53/compose-generate.out
    LD_PRELOAD=build/sprint53/vulkan_wait_timeout_6.so build/sprint53/ramvex-vulkan \
      qwen3-generate "$model" 12 5 7 11 13 --backend vulkan-decode --gpu-index 0 \
      > build/sprint53/compose-timeout.out
    cmp build/sprint53/cpu-generate.out build/sprint53/compose-generate.out
    cmp build/sprint53/cpu-generate.out build/sprint53/compose-timeout.out'
```

O serviço `dev` fornece NASM e o linker. Como a imagem local está sem `python3`, o comparador externo roda no host sobre os binários produzidos no container.

## Sprint 54 · Inferência integral do Qwen3 em Vulkan

- [x] Adicionar `qwen3-generate --backend vulkan-only` ao Qwen3 denso. O prefill e o decode executam todos os cálculos de tensores na GPU. O host envia o ID e a posição, espera uma fence e recebe o status e o próximo ID. Dois comandos reutilizáveis mantêm o cache K/V na sessão e omitem a parte final da última camada nas posições intermediárias do prompt.
- [x] Comparar logits, cache e IDs com a referência escalar em dez combinações de F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K e Q6_K. O maior erro absoluto observado foi de `4,20e-5`. No GGUF Q4_0 publicado com pesos aleatórios, o maior erro absoluto foi de `1,43e-6` em 3.200 valores de logits e K/V, com os mesmos 12 IDs da CPU. Exercitar duas sessões concorrentes, ID inválido, capacidade esgotada, índice de GPU inválido, ICD ausente, NaN, overflow, timeout no prefill e no decode e perda do dispositivo. As falhas da CLI integral encerram a execução com status 1, sem fallback.
- [x] Confirmar os IDs no perfil Compose `vulkan` na Radeon RADV RENOIR com validação Vulkan e de sincronização. Medir a primeira resposta e o decode separadamente. [Medições e amostras](../benchmarks/results/qwen3-vulkan-only-2026-12-12.md)
- [ ] Validar checkpoints Qwen3 treinados e a GTX 1650 no WSL. O modo integral requer que o payload do GGUF e a área de trabalho com K/V caibam, cada um, em uma faixa de armazenamento Vulkan.

```bash
make -s -j4 BUILD_DIR=build/sprint54 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
python3 -B tests/check_qwen3.py build/sprint54/ramvex-vulkan build/sprint54/qwen3_session_vulkan_test \
  --published build/qwen3-test/qwen3-Q4_0.gguf build/qwen3-test/reference.json
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint54/dev 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    model=build/sprint50/fixtures/qwen3-bf16-2048.gguf
    build/sprint54/vulkan_matvec_test
    build/sprint54/qwen3_session_vulkan_test "$model" x > build/sprint54/compose-session.out
    build/sprint54/ramvex qwen3-generate "$model" 12 5 7 11 13 --backend cpu \
      > build/sprint54/cpu-generate.out
    build/sprint54/ramvex-vulkan qwen3-generate "$model" 12 5 7 11 13 --backend vulkan-only --gpu-index 0 \
      > build/sprint54/compose-generate.out
    cmp build/sprint54/cpu-generate.out build/sprint54/compose-generate.out'
```

## Sprint 55 · Pesos do Qwen3 em múltiplas faixas Vulkan

- [x] Planejar buffers de pesos a partir dos offsets GGUF de 64 bits. Cada faixa guarda tensores inteiros em formato compactado, com tamanho limitado por `maxStorageBufferRange`. Os dois buffers de comandos vinculam descritores imutáveis para cada faixa e compartilham as ativações e o cache K/V no mesmo buffer de trabalho.
- [x] Gerar um GGUF F32 esparso com uma lacuna de 4 GiB. O arquivo tem 4.295.017.136 bytes lógicos e 57.344 bytes alocados no disco. O binário da Sprint 54 retornou `-ENOSPC`. Na Sprint 55, os 105 logits e os 320 componentes K/V ficaram idênticos aos da cópia compacta no modo integral. Os cinco IDs ficaram iguais aos da CPU. A suíte testou também duas sessões concorrentes com o arquivo esparso.
- [x] Reduzir em teste a faixa anunciada para verificar o maior tensor no limite alinhado de 6.192 bytes e o mesmo tensor acima de uma faixa menor. Simular ainda o limite de alocações e uma falha ao alocar o segundo buffer de pesos. A CLI retornou status 1, sem emitir IDs ou executar fallback. A cópia esparsa e a falha de alocação também passaram no Compose com a camada de validação Vulkan e de sincronização, na Radeon integrada.
- [x] Medir as duas versões de `vulkan-only` com os mesmos GGUFs sintéticos BF16, prefixo e quantidade de tokens. [Resultados e amostras](../benchmarks/results/qwen3-vulkan-weight-ranges-2026-12-12.md)
- [ ] Validar checkpoints Qwen3 treinados e a GTX 1650 no WSL. Cada tensor individual e o buffer de trabalho continuam sujeitos ao limite de uma faixa.

```bash
make -s -j6 BUILD_DIR=build/sprint55 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint55/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

folder = Path('build/sprint55')
fixture = Fixture(folder / 'compact.gguf', mixed=False, hidden=129)
fixture.write_sparse(folder / 'sparse.gguf')
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint55
    "$base/qwen3_session_vulkan_test" "$base/compact.gguf" x >"$base/compose-compact.bin"
    "$base/qwen3_session_vulkan_test" "$base/sparse.gguf" x >"$base/compose-sparse.bin"
    cmp "$base/compose-compact.bin" "$base/compose-sparse.bin"
    "$base/ramvex" qwen3-generate "$base/compact.gguf" 5 5 7 11 13 17 --backend cpu >"$base/compose-cpu.out"
    "$base/ramvex-vulkan" qwen3-generate "$base/sparse.gguf" 5 5 7 11 13 17 \
      --backend vulkan-only --gpu-index 0 >"$base/compose-vulkan.out"
    cmp "$base/compose-cpu.out" "$base/compose-vulkan.out"
    result=0
    LD_PRELOAD=/workspace/build/sprint55/vulkan_weight_oom.so "$base/ramvex-vulkan" \
      qwen3-generate "$base/compact.gguf" 5 5 7 11 13 17 --backend vulkan-only --gpu-index 0 \
      >"$base/compose-oom.out" || result=$?
    test "$result" -eq 1
    test ! -s "$base/compose-oom.out"'
```

## Sprint 56 · Matrizes do Qwen3 repartidas por linhas

- [x] Dividir matrizes maiores que uma faixa Vulkan em grupos de linhas inteiras, com os pesos no formato GGUF original. O host calcula o número de faixas e seus limites antes da alocação e grava os despachos. A GPU usa o ID do token para selecionar a faixa de embeddings e reúne todos os logits antes do argmax. As projeções de valores mantêm o deslocamento da posição no cache K/V em todas as faixas.
- [x] Comparar matrizes inteiras e repartidas na Radeon. Com limite anunciado de 6.191 bytes, testar projeções F32, uma matriz de valores K/V e uma tabela compartilhada de 65 IDs. Com limite anunciado de 65.099 bytes, testar uma tabela compartilhada Q4_K de 513 IDs e uma FFN Q6_K. A FFN usa faixas de 309 linhas de 210 bytes, com a segunda faixa começando em offset de dois bytes no GGUF. Logits e cache K/V coincidiram byte a byte com a execução integral sem redução dos limites. Os IDs coincidiram com a referência de CPU.
- [x] Verificar o GGUF esparso em duas sessões concorrentes com faixas de matrizes repartidas. Exercitar o limite da área de trabalho, o número máximo de alocações e a falha ao alocar uma faixa de embeddings. Conferir F32, formatos compactados e a falha injetada no perfil Compose `vulkan` com validação Vulkan e de sincronização.
- [x] Medir 12 IDs com faixas reduzidas para 1 MiB e comparar as duas versões com os limites nativos. [Medições da Sprint 56](../benchmarks/results/qwen3-vulkan-split-rows-2026-12-12.md)
- [ ] Medir com checkpoints treinados e com a GTX 1650 no WSL. Uma linha inteira, os vetores de normalização e a área de trabalho com o cache K/V precisam caber em uma faixa.

```bash
make -s -j6 BUILD_DIR=build/sprint56 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint56/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture, Q6_K

folder = Path('build/sprint56')
Fixture(folder / 'tied-f32.gguf', mixed=False, width=128, hidden=129, vocab=65)
Fixture(folder / 'tied-packed.gguf', mixed=True, width=256, hidden=768, vocab=513,
        tied=True, last_ffn_dtypes=(Q6_K,) * 3)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint56
    model="$base/tied-packed.gguf"
    "$base/qwen3_session_vulkan_test" "$model" x >"$base/packed-whole.bin"
    LD_PRELOAD="/workspace/$base/vulkan_weight_packed.so" \
      "$base/qwen3_session_vulkan_test" "$model" x >"$base/packed-split.bin"
    cmp "$base/packed-whole.bin" "$base/packed-split.bin"'
```

## Sprint 57 · Cache K/V do Qwen3 em grupos de camadas

- [x] Separar as ativações, os logits e o estado de controle do cache K/V. Agrupar camadas inteiras de cache em buffers que cabem no limite Vulkan e vincular o grupo independentemente dos pesos. Os dois comandos reutilizáveis de prefill e decode gravam e leem K/V na GPU.
- [x] Comparar o K/V e os logits a cada posição em um GGUF F32 de nove camadas, com capacidade de cinco posições. O limite anunciado de 4.095 bytes produziu grupos de seis e três camadas. Os 105 logits e os 1.440 componentes K/V coincidiram byte a byte com a execução em um grupo.
- [x] Gerar 27 IDs com prefixo de cinco e capacidade de 31 posições sob o mesmo limite. Cada camada usou 3.968 bytes de K/V. A Sprint 56 retornou `-ENOSPC` para esse contexto. Na Sprint 57, duas sessões simultâneas emitiram os mesmos IDs da CPU. Com capacidade de 32 posições, uma camada exigiu 4.096 bytes e a CLI retornou `-ENOSPC`. A falha injetada durante a alocação do cache retornou `-2` sem emitir IDs ou recorrer à CPU.
- [x] Conferir equivalência e a falha de alocação no perfil Compose `vulkan` com validação Vulkan e de sincronização. Medir a latência com um e dois grupos de cache na Radeon integrada. [Medições da Sprint 57](../benchmarks/results/qwen3-vulkan-kv-groups-2026-12-12.md)
- [ ] Validar com checkpoints treinados e a GTX 1650 no WSL. Repartir o K/V por posições para acomodar contextos que ultrapassem a faixa de uma camada.

```bash
make -s -j6 BUILD_DIR=build/sprint57 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint57/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

folder = Path('build/sprint57')
Fixture(folder / 'cache-groups.gguf', mixed=False, width=96, hidden=129, depth=9, context=64)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint57
    model="$base/cache-groups.gguf"
    "$base/qwen3_session_vulkan_test" "$model" x >"$base/cache-native.bin"
    LD_PRELOAD="/workspace/$base/vulkan_weight_cache.so" \
      "$base/qwen3_session_vulkan_test" "$model" x >"$base/cache-groups.bin"
    cmp "$base/cache-native.bin" "$base/cache-groups.bin"
    "$base/ramvex" qwen3-generate "$model" 27 5 7 11 13 17 --backend cpu >"$base/compose-cpu.out"
    LD_PRELOAD="/workspace/$base/vulkan_weight_cache.so" \
      "$base/ramvex-vulkan" qwen3-generate "$model" 27 5 7 11 13 17 \
      --backend vulkan-only --gpu-index 0 >"$base/compose-vulkan.out"
    cmp "$base/compose-cpu.out" "$base/compose-vulkan.out"'
```

## Sprint 58 · Cache K/V do Qwen3 repartido por posições

- [x] Repartir o K/V de uma camada em faixas de posições consecutivas quando a camada inteira excede o limite Vulkan. A GPU grava o par atual na faixa correspondente, reúne as pontuações causais, aplica um softmax por cabeça sobre o histórico inteiro e acumula V em ordem crescente de posição.
- [x] Comparar 65 posições de um GGUF sintético de nove camadas com o limite anunciado de 4.095 bytes. Cada camada usa faixas de 31, 31 e 3 posições. Os 1.365 logits e 18.720 componentes K/V coincidiram byte a byte com a execução em uma faixa. Um prompt de 65 posições seguido de cinco IDs, rejeitado na Sprint 57 com esse limite, coincidiu com a geração de CPU.
- [x] Conferir a execução no perfil Compose `vulkan` com validação Vulkan e de sincronização. A CLI interrompeu um prefill com timeout injetado e aguardou a fila no encerramento. Uma injeção na quarta alocação Vulkan do caso com faixas de 24 KiB reproduziu a falha ao reservar a segunda faixa de K/V, com status 1 e sem IDs. O teste do limite do buffer de trabalho retorna erro antes da geração.
- [x] Medir a passagem de uma para duas faixas por camada no mesmo binário, com prefixo de 200 posições. [Medições da Sprint 58](../benchmarks/results/qwen3-vulkan-kv-pages-2026-12-12.md)
- [ ] Reduzir o espaço das pontuações, que ainda cresce com o contexto e o número de cabeças. A validação com checkpoints treinados e com a GTX 1650 no WSL segue pendente.

```bash
make -s -j6 BUILD_DIR=build/sprint58 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint58/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

Fixture(Path('build/sprint58/paged.gguf'), mixed=False, width=96, hidden=129, depth=9, context=160)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint58
    model="$base/paged.gguf"
    cap="/workspace/$base/vulkan_weight_cache.so"
    "$base/qwen3_session_vulkan_test" "$model" z >"$base/compose-native.bin"
    LD_PRELOAD="$cap" "$base/qwen3_session_vulkan_test" "$model" z >"$base/compose-paged.bin"
    cmp "$base/compose-native.bin" "$base/compose-paged.bin"
    ids=
    for group in 1 2 3 4 5 6 7 8 9 10 11 12 13; do ids="$ids 5 7 11 13 17"; done
    "$base/ramvex" qwen3-generate "$model" 5 $ids --backend cpu >"$base/compose-cpu.out"
    LD_PRELOAD="$cap" "$base/ramvex-vulkan" qwen3-generate "$model" 5 $ids \
      --backend vulkan-only --gpu-index 0 >"$base/compose-vulkan.out"
    cmp "$base/compose-cpu.out" "$base/compose-vulkan.out"'
```

## Sprint 59 · Atenção do Qwen3 com pontuações limitadas

- [x] Reutilizar um buffer de até 64 pontuações por cabeça quando a área de trabalho inteira exceder uma faixa Vulkan. Selecionar o tamanho pela capacidade da GPU. Aplicar softmax incremental por cabeça e combinar V com o máximo, o denominador e o numerador acumulados. Os dois comandos da sessão continuam com uma submissão por token.
- [x] Processar 132 posições com a faixa anunciada de 4.095 bytes, com os mesmos 128 IDs gerados pela CPU a partir de cinco IDs de prompt. Nesse caso, a área de pontuações passou de 2.112 para 1.024 bytes, e o buffer de trabalho passou de 4.844 para 3.756 bytes.
- [x] Comparar 65 conjuntos de logits e K/V com a atenção que mantém todas as pontuações. Os erros absolutos máximos observados foram de `1,43e-6` nos logits e `1,31e-6` no cache. Os casos incluem várias faixas K/V por camada e duas etapas de atenção dentro de uma única faixa, com blocos de 63 posições no caso de faixa única.
- [x] Conferir as duas formas no Compose com validação Vulkan e de sincronização. Os IDs coincidiram com os da CPU e o teste de timeout encerrou o prefill em blocos com status 1. [Medições da Sprint 59](../benchmarks/results/qwen3-vulkan-score-tiles-2026-12-12.md)
- [ ] Validar checkpoints treinados e a GTX 1650 no WSL. Os pesos, o cache K/V e a quantidade de alocações ainda limitam o contexto disponível.

```bash
make -s -j6 BUILD_DIR=build/sprint59 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint59/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

folder = Path('build/sprint59')
Fixture(folder / 'tile-paged.gguf', mixed=False, width=96, hidden=170, context=160)
Fixture(folder / 'tile-whole.gguf', mixed=False, hidden=1400, context=128)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint59
    ids=
    for group in 1 2 3 4 5 6 7 8 9 10 11 12 13; do ids="$ids 5 7 11 13 17"; done
    for model in paged whole; do
      if [ "$model" = paged ]; then mock=vulkan_weight_cache.so
      else mock=vulkan_weight_tile.so
      fi
      file="$base/tile-$model.gguf"
      "$base/qwen3_session_vulkan_test" "$file" z >"$base/$model-native.bin"
      LD_PRELOAD="/workspace/$base/$mock" \
        "$base/qwen3_session_vulkan_test" "$file" z >"$base/$model-tiled.bin"
      "$base/ramvex" qwen3-generate "$file" 5 $ids --backend cpu >"$base/$model-cpu.out"
      LD_PRELOAD="/workspace/$base/$mock" "$base/ramvex-vulkan" qwen3-generate "$file" 5 $ids \
        --backend vulkan-only --gpu-index 0 >"$base/$model-vulkan.out"
      cmp "$base/$model-cpu.out" "$base/$model-vulkan.out"
    done'
```

## Sprint 60 · Pesos em memória local Vulkan

- [x] Adicionar `--weights-device-local` ao Qwen3 `vulkan-only`. Alocar os pesos compactados em `DEVICE_LOCAL` e carregá-los por uma área de envio de até 16 MiB. Confirmar cada fence antes de reutilizar essa área, encadear as escritas de transferência com as leituras compute e liberar o envio antes de alocar o cache K/V.
- [x] Conferir, na Radeon integrada, a alocação de 26.136.672 bytes no tipo 0, heap 1, com propriedade `DEVICE_LOCAL` e sem `HOST_VISIBLE`. A gravação fez duas cópias, de 16.777.216 e 9.359.456 bytes, nos offsets 0 e 16.777.216. A área de envio usou o tipo 2, heap 0, com `HOST_VISIBLE | HOST_COHERENT`.
- [x] Comparar logits e K/V byte a byte e conferir os IDs entre as duas colocações de pesos, incluindo matrizes compactadas repartidas com preenchimento na última palavra. No Compose com validação Vulkan e de sincronização, a falha injetada na alocação local e o timeout da segunda transferência encerraram a geração com status 1 e sem emitir IDs.
- [x] Medir a preparação, a primeira resposta e o decode com os mesmos GGUFs sintéticos BF16. [Medições da Sprint 60](../benchmarks/results/qwen3-vulkan-device-local-2026-12-12.md)
- [ ] Validar a colocação em VRAM dedicada na GTX 1650 e comparar a geração com checkpoints Qwen3 treinados.

```bash
make -s -j6 BUILD_DIR=build/sprint60 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint60/dev 'NASM=nasm -w+error' test demo
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint60
    model=build/sprint50/fixtures/qwen3-bf16-2048.gguf
    "$base/qwen3_session_vulkan_test" "$model" x >"$base/host-visible.bin"
    "$base/qwen3_session_vulkan_test" "$model" w >"$base/device-local.bin"
    cmp "$base/host-visible.bin" "$base/device-local.bin"
    "$base/ramvex" qwen3-generate "$model" 12 5 7 11 13 --backend cpu >"$base/compose-cpu.out"
    "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 \
      --backend vulkan-only --gpu-index 0 --weights-device-local >"$base/compose-local.out"
    cmp "$base/compose-cpu.out" "$base/compose-local.out"
    for mock in vulkan_wait_timeout_2.so vulkan_weight_cache_oom.so; do
      rc=0
      LD_PRELOAD="/workspace/$base/$mock" \
        "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 \
        --backend vulkan-only --gpu-index 0 --weights-device-local >"$base/compose-falha.out" || rc=$?
      test "$rc" -eq 1
      test ! -s "$base/compose-falha.out"
    done'
```

## Sprint 61 · Envio de pesos Vulkan em lotes

- [x] Reunir cópias de várias faixas `DEVICE_LOCAL` em um lote. Usar offsets alinhados, continuar uma faixa no lote seguinte quando necessário e esperar a fence antes de reutilizar a área. A área temporária agrupa faixas pequenas em até 4 MiB e acompanha faixas maiores até 16 MiB, respeitando o tamanho total dos pesos com preenchimento.
- [x] Contar as submissões na Radeon integrada com o limite real e com 1 MiB anunciado por uma biblioteca de teste. Com 1 MiB, as esperas caíram de 31 para 7 para os mesmos 26.136.672 bytes. Foram gravadas 37 cópias porque seis faixas atravessaram os limites dos lotes. O caso com o limite real manteve duas cópias e duas esperas.
- [x] Comparar logits e cache K/V byte a byte e verificar IDs com a referência de CPU. A suíte inclui pesos compactados com preenchimento e sessões simultâneas. No Compose com validação Vulkan e de sincronização, timeouts no primeiro e no segundo lote e uma falha de alocação abortaram a inicialização com status 1 e sem IDs. A biblioteca que exige várias cópias antes da primeira espera rejeitou o binário da Sprint 60.
- [x] Medir a preparação, a primeira resposta e o decode da carga agrupada e da Sprint 60 com o mesmo GGUF sintético. [Medições da Sprint 61](../benchmarks/results/qwen3-vulkan-weight-upload-2026-12-12.md)
- [ ] Medir a carga de pesos de um checkpoint treinado em VRAM dedicada. O teste de 1 MiB limita as faixas artificialmente e mantém a execução na Radeon integrada.

```bash
make -s -j6 BUILD_DIR=build/sprint61 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint61/dev 'NASM=nasm -w+error' test demo
nasm -w+error -f elf64 -I include/ -DSTORAGE_RANGE=1048576 \
  -o build/sprint61/weight-limit-1m.o tests/fixtures/vulkan_weight_limits.asm
ld -shared -z noexecstack -o build/sprint61/weight-limit-1m.so build/sprint61/weight-limit-1m.o
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint61
    model=build/sprint50/fixtures/qwen3-bf16-2048.gguf
    cap="/workspace/$base/weight-limit-1m.so"
    "$base/qwen3_session_vulkan_test" "$model" x >"$base/compose-native.bin"
    LD_PRELOAD="$cap" "$base/qwen3_session_vulkan_test" "$model" w >"$base/compose-batched.bin"
    cmp "$base/compose-native.bin" "$base/compose-batched.bin"
    "$base/ramvex" qwen3-generate "$model" 12 5 7 11 13 --backend cpu >"$base/compose-cpu.out"
    LD_PRELOAD="$cap" "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 \
      --backend vulkan-only --gpu-index 0 --weights-device-local >"$base/compose-batched.out"
    cmp "$base/compose-cpu.out" "$base/compose-batched.out"
    for spec in vulkan_upload_batch_timeout.so:2 vulkan_wait_timeout_2.so:2 vulkan_weight_cache_oom.so:-2
    do
      mock="${spec%:*}"
      expected="${spec##*:}"
      status=0
      LD_PRELOAD="$cap:/workspace/$base/$mock" \
        "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 \
        --backend vulkan-only --gpu-index 0 --weights-device-local \
        >"$base/$mock.out" 2>"$base/$mock.err" || status=$?
      test "$status" -eq 1
      test ! -s "$base/$mock.out"
      tail -n 1 "$base/$mock.err" | grep -Fx "Qwen3: falha ao inicializar o modo Vulkan integral. Erro $expected"
    done'
```

## Sprint 62 · Argmax em paralelo no Qwen3 Vulkan

- [x] Dividir a busca do maior logit entre 32 grupos a partir de 8.192 IDs quando a área de ativações liberada comporta os 32 pares. Usar um segundo despacho para combinar os candidatos e manter uma submissão por token. O menor ID entre máximos iguais é publicado.
- [x] Comparar logits, cache K/V e IDs com a referência escalar em um GGUF com 8.193 IDs. O erro absoluto máximo dos valores conferidos foi de `4,63e-7`. A suíte exercitou o último ID, o empate de dois grupos e a presença de NaN fora dos candidatos vencedores.
- [x] Conferir no Compose com validação Vulkan e de sincronização. Para 151.936 IDs, os logits e o cache K/V coincidiram byte a byte com a Sprint 61. A geração com pesos locais coincidiu com os IDs de CPU. Um timeout durante o prefill encerrou a CLI com status 1 e sem IDs.
- [x] Executar duas sessões Vulkan simultâneas de 151.936 IDs e conferir as duas sequências com a CPU. No GGUF aleatório Q4_0 publicado, com 128 IDs, os logits e o K/V seguiram idênticos byte a byte à Sprint 61.
- [x] Medir o argmax por timestamps Vulkan e a geração completa em duas séries por vocabulário. Na Radeon, o argmax de 151.936 IDs passou de 1.887,46 para 108,50 µs por token e o decode dos 11 IDs seguintes passou de 42,47 para 20,08 ms em mediana. [Medições da Sprint 62](../benchmarks/results/qwen3-vulkan-argmax-2026-12-12.md)
- [ ] Repetir a comparação com um Qwen3 treinado e na GTX 1650 quando o Vulkan enumerar a GPU física.

```bash
make -s -j6 BUILD_DIR=build/sprint62 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint62/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

base = Path('build/sprint62')
for vocab in (8193, 151936):
    Fixture(base / f'vocab-{vocab}.gguf', mixed=False, hidden=33, vocab=vocab, context=40)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint62
    before=build/sprint61
    model="$base/vocab-151936.gguf"
    "$before/qwen3_session_vulkan_test" "$model" x >"$base/before.bin"
    "$base/qwen3_session_vulkan_test" "$model" x >"$base/after.bin"
    cmp "$base/before.bin" "$base/after.bin"
    "$base/ramvex" qwen3-generate "$model" 12 5 7 11 13 --backend cpu >"$base/cpu.ids"
    "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 \
      --backend vulkan-only --gpu-index 0 --weights-device-local >"$base/vulkan.ids"
    cmp "$base/cpu.ids" "$base/vulkan.ids"
    status=0
    LD_PRELOAD="/workspace/$base/vulkan_wait_timeout_1.so" \
      "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 \
      --backend vulkan-only --gpu-index 0 >"$base/timeout.ids" || status=$?
    test "$status" -eq 1
    test ! -s "$base/timeout.ids"'
```

## Sprint 63 · Grade causal no Qwen3 Vulkan

- [x] Dimensionar o despacho de pontuações pela posição atual quando toda a área de pontuações cabe e o K/V de cada camada usa uma única faixa. Reaproveitar a gravação, reservar 12 bytes após a faixa do descritor de armazenamento e publicar a grade antes da submissão. O host espera a fence antes de sobrescrever os argumentos.
- [x] Exercitar 65 posições com o limite de 31 grupos em X anunciado por uma biblioteca de teste. O GDB registrou as grades `1 × 4 × 1`, `31 × 4 × 2` e `31 × 4 × 3` nas posições de índice 0, 31 e 62. A cauda arredondada em Z mantém a máscara causal. O teste exige que a gravação use `vkCmdDispatchIndirect`.
- [x] Comparar no Compose os 1.365 logits e 18.720 componentes K/V byte a byte com a Sprint 62 e conferir os IDs da CPU com a geração de pesos locais. A validação Vulkan e de sincronização foi executada na Radeon. O timeout injetado no prefill encerrou a CLI com status 1 e sem IDs.
- [x] Executar duas sessões Vulkan simultâneas com 1.024 IDs no prompt. As duas sequências de 12 IDs coincidiram com a CPU.
- [x] Medir prompts longos e curtos. A implementação usa o despacho indireto com capacidade de pelo menos 1.024 posições ou quando a grade inteira excede o limite de X. Essa escolha preserva a grade direta nos casos menores do benchmark. [Medições da Sprint 63](../benchmarks/results/qwen3-vulkan-causal-grid-2026-12-12.md)
- [ ] Repetir a medição na GTX 1650 e com um checkpoint treinado. Avaliar a grade causal quando o cache de uma camada está repartido entre várias faixas.

```bash
make -s -j6 BUILD_DIR=build/sprint63 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint63/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

base = Path('build/sprint63')
Fixture(base / 'causal-grid.gguf', mixed=False, hidden=33, context=640)
Fixture(base / 'causal-grid-long.gguf', mixed=False, hidden=33, context=4096)
Fixture(base / 'causal-grid-deep.gguf', mixed=False, width=96, hidden=129, depth=9, context=160)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint63
    model="$base/causal-grid-deep.gguf"
    grid="/workspace/$base/vulkan_weight_grid.so"
    build/sprint62/qwen3_session_vulkan_test "$model" z >"$base/compose-before.bin"
    "$base/qwen3_session_vulkan_test" "$model" z >"$base/compose-native.bin"
    LD_PRELOAD="$grid" "$base/qwen3_session_vulkan_test" "$model" z >"$base/compose-split.bin"
    cmp "$base/compose-before.bin" "$base/compose-native.bin"
    cmp "$base/compose-native.bin" "$base/compose-split.bin"
    ids=
    for group in 1 2 3 4 5 6 7 8 9 10 11 12 13
    do
      ids="$ids 5 7 11 13 17"
    done
    "$base/ramvex" qwen3-generate "$model" 12 $ids --backend cpu >"$base/compose-cpu.ids"
    LD_PRELOAD="$grid" "$base/ramvex-vulkan" qwen3-generate "$model" 12 $ids \
      --backend vulkan-only --gpu-index 0 --weights-device-local >"$base/compose-gpu.ids"
    cmp "$base/compose-cpu.ids" "$base/compose-gpu.ids"
    status=0
    LD_PRELOAD="$grid:/workspace/$base/vulkan_wait_timeout_5.so" \
      "$base/ramvex-vulkan" qwen3-generate "$model" 12 $ids \
      --backend vulkan-only --gpu-index 0 >"$base/timeout.ids" || status=$?
    test "$status" -eq 1
    test ! -s "$base/timeout.ids"'
```

## Sprint 64 · Duas linhas por grupo Vulkan em FP32

- [x] Despachar duas linhas por grupo para projeções FP32 de pelo menos 64 linhas e até 32 colunas que escrevem no buffer de trabalho. Cada metade do grupo calcula as mesmas contribuições do caminho de uma linha e preserva a ordem de redução, sem alocação adicional. A medição da versão preliminar em 64 colunas motivou o limite final de 32.
- [x] Conferir com GDB uma faixa ímpar de 561 linhas e 29 colunas em 281 grupos. A metade sem linha válida participa das barreiras sem acessar pesos nem escrever resultados. A suíte também verifica a rejeição de NaN no caso de vocabulário largo.
- [x] Comparar no Compose os 40.965 logits e 320 componentes K/V byte a byte com a Sprint 63, incluindo a repartição dos pesos. Conferir os IDs da CPU com os pesos em memória local. O timeout no segundo token gerado devolveu status 1 e preservou o primeiro ID já emitido.
- [x] Conferir byte a byte os logits e o K/V das duas formas medidas e de um controle com 97 colunas. Duas sessões simultâneas de 151.936 IDs produziram a mesma sequência.
- [x] Medir a projeção por timestamps Vulkan e a geração completa com 151.936 linhas de 12 colunas e 16.385 linhas de 29 colunas. [Medições da Sprint 64](../benchmarks/results/qwen3-vulkan-fp32-pairs-2026-12-12.md)
- [ ] Medir em uma GPU discreta e avaliar outras geometrias e formatos de peso antes de ampliar a seleção da variante.

```bash
make -s -j6 BUILD_DIR=build/sprint64 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint64/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

base = Path('build/sprint64')
Fixture(base / 'width29-vocab8193.gguf', mixed=False, width=29, hidden=33, vocab=8193)
Fixture(base / 'width29-vocab16385.gguf', mixed=False, width=29, hidden=33, vocab=16385, context=40)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint64
    before=build/sprint63
    model="$base/width29-vocab8193.gguf"
    cap="/workspace/$base/vulkan_weight_packed.so"
    "$before/qwen3_session_vulkan_test" "$model" x >"$base/split-before.bin"
    "$base/qwen3_session_vulkan_test" "$model" x >"$base/split-native.bin"
    LD_PRELOAD="$cap" "$base/qwen3_session_vulkan_test" "$model" x >"$base/split-after.bin"
    cmp "$base/split-before.bin" "$base/split-after.bin"
    cmp "$base/split-native.bin" "$base/split-after.bin"
    "$base/ramvex" qwen3-generate "$model" 12 5 7 11 13 --backend cpu >"$base/compose-cpu.ids"
    LD_PRELOAD="$cap" "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 \
      --backend vulkan-only --gpu-index 0 --weights-device-local >"$base/compose-gpu.ids"
    cmp "$base/compose-cpu.ids" "$base/compose-gpu.ids"
    status=0
    LD_PRELOAD="$cap:/workspace/$base/vulkan_wait_timeout_5.so" \
      "$base/ramvex-vulkan" qwen3-generate "$model" 12 5 7 11 13 --backend vulkan-only --gpu-index 0 \
      >"$base/compose-timeout.ids" || status=$?
    test "$status" -eq 1
    head -n 1 "$base/compose-cpu.ids" | cmp - "$base/compose-timeout.ids"'
```

## Sprint 65 · Reuso dos coeficientes de RoPE no Vulkan

- [x] Calcular os pares FP32 de seno e cosseno no despacho de embedding que contém o ID atual. Reusar o início do vetor de logits como tabela alinhada até a última rotação. A seleção final exige quatro camadas, ao menos 128 dimensões por cabeça e espaço para todos os pares. O caminho com tabela mantém o número de despachos da sessão.
- [x] Validar os limites com 130 dimensões por cabeça. No caso de 129 IDs, o embedding registrou um grupo sem tabela. Com espaço exato e com um termo de preenchimento para alinhamento, o GDB registrou 65 pares em três grupos, com offsets pares de 1.962 e 1.966 palavras.
- [x] Comparar os logits e o cache K/V byte a byte com a Sprint 64, incluindo 65 posições com embeddings repartidos e K/V paginado. Comparar os IDs com a CPU no Compose e conferir o erro de timeout durante o segundo token. A suíte compara os casos de limite com a referência escalar.
- [x] Medir o embedding, as normalizações com RoPE e a geração completa. A seleção de 128 dimensões exclui o caso preliminar de 66 dimensões, que ficou mais lento no trecho instrumentado da GPU. [Medições da Sprint 65](../benchmarks/results/qwen3-vulkan-rope-2026-12-12.md)
- [ ] Validar os tempos com checkpoints treinados e em uma GPU discreta.

```bash
make -s -j6 BUILD_DIR=build/sprint65 'NASM=nasm -w+error' \
  test demo test-qwen3 test-vulkan test-vulkan-compute test-vulkan-stories test-vulkan-qwen3
docker compose exec -T dev make -s -j4 BUILD_DIR=build/sprint65/dev 'NASM=nasm -w+error' test demo
python3 -B - <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, 'tests')
from check_qwen3 import Fixture

base = Path('build/sprint65')
for width, vocab in ((24, 129), (24, 130), (25, 131)):
    Fixture(base / f'rope-exact-{vocab}.gguf', mixed=False, width=width, hidden=33,
            depth=4, vocab=vocab, head_dim=130)
Fixture(base / 'rope-split.gguf', mixed=False, width=96, hidden=33, depth=4,
        context=160, vocab=130, head_dim=130)
Fixture(base / 'rope-deep-mixed.gguf', mixed=True, width=256, hidden=256, depth=8,
        vocab=257, context=160, heads=16, kv_heads=4)
PY
docker compose --profile vulkan run --rm --no-deps -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan sh -ec '
    base=build/sprint65
    before=build/sprint64
    for model in "$base/rope-exact-129.gguf" "$base/rope-exact-130.gguf" "$base/rope-exact-131.gguf" "$base/rope-deep-mixed.gguf"
    do
      name="${model##*/}"
      "$before/qwen3_session_vulkan_test" "$model" x >"$base/$name-compose-before.bin"
      "$base/qwen3_session_vulkan_test" "$model" x >"$base/$name-compose-after.bin"
      cmp "$base/$name-compose-before.bin" "$base/$name-compose-after.bin"
    done
    model="$base/rope-split.gguf"
    cap="/workspace/$base/vulkan_weight_tile.so"
    "$before/qwen3_session_vulkan_test" "$model" z >"$base/compose-kv-before.bin"
    LD_PRELOAD="$cap" "$base/qwen3_session_vulkan_test" "$model" z >"$base/compose-kv-paged.bin"
    cmp "$base/compose-kv-before.bin" "$base/compose-kv-paged.bin"
    "$base/ramvex" qwen3-generate "$model" 12 129 97 37 11 17 --backend cpu >"$base/compose-cpu.ids"
    LD_PRELOAD="$cap" "$base/ramvex-vulkan" qwen3-generate "$model" 12 129 97 37 11 17 \
      --backend vulkan-only --gpu-index 0 --weights-device-local >"$base/compose-gpu.ids"
    cmp "$base/compose-cpu.ids" "$base/compose-gpu.ids"
    status=0
    LD_PRELOAD="$cap:/workspace/$base/vulkan_wait_timeout_6.so" \
      "$base/ramvex-vulkan" qwen3-generate "$model" 12 129 97 37 11 17 \
      --backend vulkan-only --gpu-index 0 >"$base/compose-timeout.ids" || status=$?
    test "$status" -eq 1
    head -n 1 "$base/compose-cpu.ids" | cmp - "$base/compose-timeout.ids"'
```

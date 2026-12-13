# Roadmap

O trabalho de memória está organizado no [plano de sprints](SPRINTS.md).

- [x] F1 Foundation: ELF64, syscalls, CPUID, arena com bounds, testes.
- [-] F2 Laboratório: RAM/TLB, PCIe, latência, topologia e telemetria.
- [-] F3 CPU: escalar, AVX2/FMA, Q4/Q8 matvec e matmul.
- [-] F4 GPU: Vulkan discovery, buffer copy, SPIR-V compute e validação.
- [ ] F5 APME: pools, packing, DMA ring, huge pages, lifetimes e rollback.
- [-] F6 Scheduler: DAG, custo medido, CPU/GPU e multi-GPU.
- [x] F7 Model: GGUF, tokenizer, Transformer denso de referência, KV, prefill/decode.
- [-] F8 Speculation: greedy linear, sampling exato, janela adaptativa, árvores.
- [ ] F9 Otimizações: prefetch, fusion, recompute, concorrência, compressão.
- [ ] F10 Validação: comparação llama.cpp, energia, documentação reproduzível.

## Validação da F1

- [x] [Arena de posse exclusiva](../src/memory/core/README.md) com `mmap` e `munmap`, alocação alinhada e checkpoint com commit ou rollback.
- [x] `make -j test` no host e `docker compose exec -T dev sh -ec 'make clean && make -j test'` no container passaram. A suíte verificou alinhamento até 64 KiB, limites, overflow, falha do kernel, liberação do mapeamento e integridade dos dados. O Make sinalizou data de modificação futura em `src/main.asm`.
- [x] `strace -e trace=mmap,munmap,mincore ./build/arena_test` confirmou `ENOMEM` no mapeamento acima do espaço virtual suportado e após a liberação no teste com `mincore`. Uma sondagem externa com quatro threads no host executou 800 ciclos em arenas próprias e 800 em uma arena com posse protegida por mutex. A arena depende de exclusão fornecida pelo chamador.
- [x] Sonda em Assembly com `strace -e inject=munmap:error=EINTR:when=1` confirmou que uma falha de `munmap` preserva os campos do descritor e os dados. A segunda chamada liberou o mapeamento.
- [x] [Detectar AVX, AVX2 e FMA com CPUID e XGETBV](../src/core/README.md#recursos-da-cpu). A [Sprint 23](SPRINTS.md#sprint-23--detecção-de-avx-avx2-e-fma) registra a validação nativa, as respostas simuladas e a CLI.

## Validação da F2

- [x] [Medir arena e `mmap` direto no Compose](../benchmarks/results/memory-arena-2026-12-11.md) com `docker compose exec -T dev taskset -c 2 make -s benchmark-memory`. Foram 20 amostras por caminho com 64 buffers de 64 KiB. O escopo medido cobre reserva, primeiro toque e reuso em CPU.

## Validação da F3

- [x] [Kernel matriz-vetor escalar FP32](../src/compute/cpu/scalar/README.md) com temporário na arena do worker. A [Sprint 2](SPRINTS.md#sprint-2--buffer-temporário-de-computação) registra os testes de resultado, falhas, reuso e concorrência.
- [x] [Executar matriz-vetor FP32 com AVX2/FMA](../src/compute/cpu/avx2/README.md). A [Sprint 24](SPRINTS.md#sprint-24--matriz-vetor-fp32-com-avx2fma) registra precisão, fallback e desempenho nas dimensões de Stories260K.
- [x] [Executar matriz-vetor escalar para pesos GGUF Q8_0](../src/compute/cpu/scalar/README.md#pesos-gguf-q8_0) na projeção de logits de Stories260K. A [Sprint 25](SPRINTS.md#sprint-25--primeira-projeção-com-pesos-q8_0) registra a comparação com os mesmos pesos desquantizados em FP32.
- [x] Vetorizar matriz-vetor Q8_0 com AVX2/FMA e manter o fallback escalar. A Sprint 26 registra precisão e latência da projeção, do decode e da verificação greedy em CPU. [Validação](SPRINTS.md#sprint-26--matriz-vetor-q8_0-com-avx2fma)
- [x] Vetorizar as projeções Q4_K e Q6_K do Qwen3 em AVX2 com acumulação a partir dos blocos compactados. Medir a latência e conferir logits, IDs e cache K/V com a referência escalar. [Validação da Sprint 35](SPRINTS.md#sprint-35--projeções-q4_k-e-q6_k-em-avx2)
- [x] Vetorizar as projeções BF16 do Qwen3 em AVX2, com uma linha por lane e ordem de soma escalar. Conferir uma ativação, prefill em pares e recuperação em CPU. [Validação da Sprint 53](SPRINTS.md#sprint-53--projeções-bf16-em-avx2)

## Validação da F4

- [x] [Enumerar a GPU e copiar buffers persistentes via Vulkan](../src/compute/gpu/vulkan/README.md) com reuso após fence. A [Sprint 5](SPRINTS.md#sprint-5--transferência-vulkan-com-buffers-persistentes) registra a execução com RADV, os limites e as falhas exercitadas.
- [x] [Executar matriz-vetor FP32 em SPIR-V](../src/compute/gpu/kernels/README.md) e comparar com a referência escalar. A [Sprint 19](SPRINTS.md#sprint-19--matriz-vetor-fp32-na-gpu) registra as comparações, a sincronização e as falhas.
- [x] [Usar Vulkan na projeção final de Stories260K](../src/models/stories260k/README.md#projeção-de-logits-via-vulkan), com fallback para CPU. A [Sprint 20](SPRINTS.md#sprint-20--projeção-de-logits-de-stories260k-em-vulkan) registra a equivalência de logits, IDs e cache KV.
- [x] [Medir a projeção híbrida e reaproveitar a matriz final em um buffer Vulkan](../benchmarks/results/projection-vulkan-2026-12-12.md). A [Sprint 21](SPRINTS.md#sprint-21--reuso-de-pesos-e-medição-da-projeção-vulkan) registra o custo de cópia, submissão, coleta, prefill e decode.
- [x] [Agrupar projeções de logits de até oito posições em um despacho Vulkan](../benchmarks/results/projection-batch-2026-12-12.md). A [Sprint 22](SPRINTS.md#sprint-22--projeção-de-logits-em-lote-no-vulkan) registra a equivalência e o custo por posição.
- [x] Projetar logits Q8_0 na Radeon integrada com SPIR-V e medir a latência de ponta a ponta com os mesmos pesos da CPU. A opção Vulkan reaproveita a matriz compactada e mantém o fallback em CPU. [Sprint 27](SPRINTS.md#sprint-27--projeção-q8_0-na-radeon)
- [x] Preferir Vulkan na projeção de logits de `ramvex-vulkan stories-complete`, com fallback escalar e diagnóstico de abertura ou falha em execução. [Validação](SPRINTS.md#preferência-por-vulkan-na-inferência-de-texto)
- [x] [Listar e selecionar GPUs Vulkan por sessão](../src/compute/gpu/vulkan/README.md). No Ryzen 7 5825U com RADV, `make test test-vulkan test-vulkan-compute test-vulkan-stories BUILD_DIR=build/multi-gpu` passou com SPIRV-Tools e NASM com `-w+error`. A suíte conferiu seleção explícita nas projeções FP32 e Q8_0 e rejeitou um índice ausente. O loader simulado apresentou duas GPUs compute, uma CPU e uma GPU sem compute, e a suíte confirmou a seleção da segunda GPU compute e da sua fila. O teste nativo usou uma GPU.
- [x] Registrar endereço PCI e heaps por GPU e medir cópia de ida e volta na Radeon disponível. [Sprint 28](SPRINTS.md#sprint-28--inventário-pci-e-cópia-vulkan)
- [-] Medir cópias isoladas e concorrentes em duas GPUs discretas. O benchmark aceita dois índices e o caminho de dois contextos foi validado em uma GPU física. As medições em duas placas aguardam hardware. [Protocolo](../benchmarks/results/vulkan-copy-2026-12-12.md)
- [-] Confirmar a GTX 1650 no Vulkan do RAMVEX no WSL e medir transferência e espera da fence. O verificador, a instrumentação e o controle na Radeon estão validados. O reteste reportado no WSL enumerou apenas llvmpipe. [Validação da Sprint 38](SPRINTS.md#sprint-38--validação-da-gpu-e-medição-da-fence)
- [x] Preferir memória `HOST_CACHED` para download Vulkan quando compatível. Preservar a sincronização e o fallback e medir cópia e geração no host com a Radeon integrada. [Validação da Sprint 39](SPRINTS.md#sprint-39--leitura-de-volta-vulkan-com-cache)
- [x] Compartilhar o dispositivo lógico e a fila entre as projeções do Qwen3. Preservar os recursos e fences de cada operação, testar perda do dispositivo e medir o custo de inicialização. [Validação da Sprint 41](SPRINTS.md#sprint-41--dispositivo-vulkan-compartilhado-no-qwen3)
- [x] Reutilizar os pipelines Vulkan por formato de peso no Qwen3. Validar os descritores independentes, a limpeza após falha e a recuperação em outra projeção. [Validação da Sprint 42](SPRINTS.md#sprint-42--pipelines-vulkan-compartilhados-no-qwen3)
- [x] Reenviar o command buffer das projeções residentes Vulkan quando o vínculo e o tamanho do lote se repetem. Conferir sincronização, mudança de dimensões, falhas e custo de submissão. [Validação da Sprint 46](SPRINTS.md#sprint-46--reutilização-da-gravação-de-comandos-vulkan)

## Validação da F6

- [x] Distribuir linhas das projeções CPU do Qwen3 entre workers persistentes. Medir prefill e decode com 1, 2, 4 e 6 threads e conferir os resultados com uma thread. [Validação da Sprint 37](SPRINTS.md#sprint-37--projeções-cpu-com-workers-persistentes)
- [x] Usar AVX2 nas projeções Q4_K e Q6_K que rodam na CPU em sessões Vulkan do Qwen3, incluindo o fallback. Validar as saídas com a referência escalar e medir prefill e decode. [Validação da Sprint 43](SPRINTS.md#sprint-43--qwen3-com-vulkan-e-avx2-na-mesma-sessão)
- [x] Avaliar o envio de gate e up antes da primeira espera em sessões Vulkan do Qwen3. A Radeon integrada manteve os IDs e apresentou medianas de decode ligeiramente maiores. O caminho serial segue como padrão. [Experimento da Sprint 47](SPRINTS.md#sprint-47--envio-de-gate-e-up-antes-da-primeira-espera)

- [x] [Conferir submissão em lotes de até quatro contextos Vulkan](COMMUNICATION.md#projeções-em-lote-com-até-quatro-gpus). Com os objetos de `build/multi-gpu` e `build/stories260K.gguf`, a Radeon integrada conferiu 32 projeções por amostra com lote de sete e cauda de quatro, em dez repetições após aquecimento. Uma sondagem abriu quatro contextos na mesma GPU, confirmou quatro submissões antes da coleta e comparou todos os logits com CPU. A vazão em quatro GPUs físicas segue pendente.
- [ ] Manter pesos e cache KV dos blocos alocados nos dispositivos que os executam. Validar primeiro com uma GPU discreta.
- [ ] Executar grupos contíguos de camadas em duas GPUs. Transferir ativações pela RAM do host e conferir logits, IDs e cache KV com a referência escalar.
- [ ] Medir vazão de requisições independentes por GPU e latência de uma sessão repartida, com uma, duas e quatro placas. Relatar a topologia negociada e o tráfego por token.

## Validação da F7

- [x] [Mapear GGUF v3 em somente leitura](../src/models/gguf/README.md) e validar os tamanhos e offsets dos tensores FP32 e FP16. A [Sprint 3](SPRINTS.md#sprint-3--mapeamento-de-pesos-gguf) registra a suíte de truncamento, a verificação de mapeamento e a leitura concorrente.
- [x] [Cache KV de CPU com crescimento por blocos](../src/memory/core/README.md#cache-kv-de-cpu). A [Sprint 4](SPRINTS.md#sprint-4--cache-kv-por-blocos) registra os testes de capacidade, integridade do prefixo e sincronização pelo chamador.
- [x] [Atenção causal escalar FP32 de uma cabeça](../src/compute/cpu/scalar/README.md#atenção-causal-escalar-fp32) sobre o cache KV confirmado. A [Sprint 7](SPRINTS.md#sprint-7--atenção-causal-escalar-em-cpu) registra a comparação com referência sem cache.
- [x] [Primeiro bloco Transformer escalar](../src/models/dense/README.md) com projeções Q/K/V, atenção causal, RMSNorm, resíduos e feed-forward. A [Sprint 8](SPRINTS.md#sprint-8--primeiro-bloco-transformer-escalar) registra a comparação com referência e o rollback de K/V após falhas.
- [x] [Prever o primeiro próximo ID](../src/inference/README.md) com o perfil GGUF sintético `ramvex`, embeddings de token e posição e cabeça de logits. A [Sprint 9](SPRINTS.md#sprint-9--primeiro-token-a-partir-de-gguf) registra a comparação com referência, a execução concorrente e os testes do ciclo de memória.
- [x] [Reutilizar cache KV e arenas entre passos de decode](../src/inference/README.md), com confirmação do par após a previsão. A [Sprint 10](SPRINTS.md#sprint-10--decode-incremental-com-cache-kv-persistente) registra a equivalência com o prefixo completo e os testes de rollback.
- [x] [Ler o vocabulário SentencePiece e converter IDs em texto](../src/tokenizer/README.md) com o GGUF de Stories260K. A [Sprint 11](SPRINTS.md#sprint-11--vocabulário-sentencepiece-em-gguf) registra a validação com o arquivo publicado.
- [x] [Codificar texto em IDs com BPE](../src/tokenizer/README.md#codificar-texto-em-ids) de Stories260K. A [Sprint 12](SPRINTS.md#sprint-12--codificação-bpe-de-stories260k) registra a comparação com a referência e os testes da arena.
- [x] [Carregar e executar Stories260K em CPU](../src/models/stories260k/README.md). A [Sprint 13](SPRINTS.md#sprint-13--inferência-cpu-com-stories260k) registra os logits, a geração greedy e a validação do cache KV.
- [x] [Completar um prompt de texto](../src/models/stories260k/README.md#completar-um-prompt-de-texto) com prefill, BOS, EOS e conversão dos IDs em UTF-8. A [Sprint 14](SPRINTS.md#sprint-14--continuação-de-texto-com-stories260k) registra a equivalência e as falhas testadas.

- [x] Inspecionar o cabeçalho e os metadados GGUF v3 pelo comando `gguf-info`, incluindo arquitetura e tipo predominante declarado quando o arquivo usa tensores fora do suporte. [Diagnóstico GGUF](../src/models/gguf/README.md#inspecionar-um-gguf)
- [x] Executar Qwen3 denso por IDs em CPU, com dimensões do GGUF e kernels reutilizáveis para F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K e Q6_K. A [Sprint 29](SPRINTS.md#sprint-29--qwen3-denso-em-cpu) registra a comparação de logits e cache KV com a referência escalar e o teste com um GGUF publicado.
- [ ] Validar logits e geração com checkpoints treinados Qwen3 densos em Q8_0 e Q4_K_M, incluindo o arquivo usado no WSL.
- [ ] Implementar o tokenizer BBPE do Qwen, a conversão de IDs em texto UTF-8 e a terminação por EOS. Conferir prompts com acentos, números, espaços e símbolos especiais.
- [x] Preferir Vulkan na projeção final de Qwen3 denso para pesos F32 e Q8_0, com fallback escalar, reuso da matriz e despacho dimensionado para vocabulários largos. [Validação da Sprint 30](SPRINTS.md#sprint-30--projeção-de-logits-do-qwen3-em-vulkan)
- [x] Executar a projeção final de Qwen3 em Vulkan com matrizes compactadas Q4_K e Q6_K. Conferir logits, cache KV e fallback em CPU com GGUFs sintéticos, incluindo a forma de saída de 151.936 × 1.024. [Validação da Sprint 31](SPRINTS.md#sprint-31--projeção-q4_k-e-q6_k-em-vulkan)
- [x] Executar matrizes compactadas Q5_K nas projeções Vulkan do Qwen3. Conferir o quinto bit, escalas inválidas, lotes, fallback e desempenho da FFN com pesos Q5_K. [Validação da Sprint 48](SPRINTS.md#sprint-48--projeções-q5_k-em-vulkan)
- [x] Executar matrizes compactadas Q4_0 nas projeções Vulkan do Qwen3. Conferir ambos os nibbles, escalas inválidas, lotes, fallback e logits com o GGUF aleatório publicado. [Validação da Sprint 49](SPRINTS.md#sprint-49--projeções-q4_0-em-vulkan)
- [x] Executar pesos F16 e BF16 nas projeções Vulkan do Qwen3. Conferir dimensões ímpares, subnormais, lotes, resultados não finitos e fallback. O BF16 em Vulkan requer seleção explícita de backend. [Validação da Sprint 50](SPRINTS.md#sprint-50--projeções-f16-e-bf16-em-vulkan)
- [x] Reorganizar os pesos BF16 por colunas no Vulkan, preservar a acumulação escalar e medir o efeito na Radeon. [Validação da Sprint 51](SPRINTS.md#sprint-51--pesos-bf16-por-colunas-no-vulkan)
- [x] Oferecer a inicialização do Vulkan após o primeiro ID do Qwen3 e medir separadamente a primeira resposta, a transição e o decode. [Validação da Sprint 52](SPRINTS.md#sprint-52--inicialização-do-vulkan-após-o-primeiro-id)
- [-] Reavaliar a seleção automática de Vulkan para BF16. A Sprint 51 registrou os clocks e reduziu a latência de decode no caso BF16 de largura 2.048. A preparação e o primeiro ID ainda favorecem a política automática com BF16 na CPU. [Medições da Sprint 51](../benchmarks/results/qwen3-vulkan-bf16-columns-2026-12-12.md)
- [x] Executar `ffn_down` da última camada do Qwen3 em Vulkan nos passos com logits. Manter a matriz residente e validar fallback independente da projeção de vocabulário. [Validação da Sprint 32](SPRINTS.md#sprint-32--primeira-projeção-interna-do-qwen3-em-vulkan)
- [x] Executar `ffn_gate` e `ffn_up` da última camada do Qwen3 em Vulkan nos passos com logits. Validar pesos mistos e a recuperação independente das três projeções da FFN e da projeção de vocabulário. [Validação da Sprint 33](SPRINTS.md#sprint-33--projeções-da-última-ffn-do-qwen3-em-vulkan)
- [x] Agrupar `ffn_gate` e `ffn_up` do Qwen3 em um despacho Vulkan quando os pesos têm o mesmo formato e dimensões. Validar a redução de cópias, as saídas e o fallback. [Validação da Sprint 34](SPRINTS.md#sprint-34--despacho-conjunto-de-gate-e-up-no-qwen3)
- [x] Processar o prompt do Qwen3 em pares por camada e medir a abertura do GGUF, o prefill e o tempo até o primeiro token separadamente. Conferir logits, IDs e cache KV com o caminho serial. [Validação da Sprint 36](SPRINTS.md#sprint-36--prefill-em-pares-e-tempo-até-o-primeiro-token)
- [x] Encerrar a última camada após gravar K e V nos passos de prefill sem logits. Conferir o cache e os logits finais, testar rollback e medir a latência. [Validação da Sprint 44](SPRINTS.md#sprint-44--gravação-de-kv-na-última-camada-do-prefill)
- [x] Processar o último par do prompt em Vulkan e CPU. Reutilizar a leitura dos pesos da CPU e executar as projeções elegíveis da posição que gera logits na GPU. Conferir o cache, o fallback e a latência. [Validação da Sprint 45](SPRINTS.md#sprint-45--último-par-do-prefill-em-vulkan)
- [x] Projetar `attn_output` da última camada do Qwen3 com pesos residentes no Vulkan. Conferir logits, IDs e cache KV, testar fallback independente e medir o impacto da abertura adiada. [Validação da Sprint 40](SPRINTS.md#sprint-40--projeção-de-saída-da-atenção-em-vulkan)
- [x] Executar o prefill e o decode integrais do Qwen3 denso em GPU, com cache K/V, logits, argmax e modo sem fallback. Conferir a referência escalar e medir CPU, Vulkan híbrido e Vulkan integral com os mesmos GGUFs de teste. [Validação da Sprint 54](SPRINTS.md#sprint-54--inferência-integral-do-qwen3-em-vulkan)
- [x] Distribuir os pesos Vulkan entre buffers com faixas independentes. Conferir a execução integral de um GGUF esparso com offsets acima de 4 GiB, a equivalência de logits, IDs e K/V e a limpeza após falha de alocação. [Validação da Sprint 55](SPRINTS.md#sprint-55--pesos-do-qwen3-em-múltiplas-faixas-vulkan)
- [x] Repartir matrizes que excedam uma faixa de armazenamento por linhas completas. Conferir projeções, cache K/V, embeddings e logits compartilhados com limites de descritor reduzidos. [Validação da Sprint 56](SPRINTS.md#sprint-56--matrizes-do-qwen3-repartidas-por-linhas)
- [x] Carregar pesos do Qwen3 em buffers `DEVICE_LOCAL` com envio Vulkan em blocos. Validar a equivalência e as falhas no modo integral na Radeon e medir o tempo até o primeiro ID e o decode. [Validação da Sprint 60](SPRINTS.md#sprint-60--pesos-em-memória-local-vulkan)
- [x] Agrupar cópias de várias faixas de pesos em um envio Vulkan de até 16 MiB. Medir o efeito na preparação e no primeiro ID, conferir o conteúdo de uma faixa dividida entre dois lotes e exercitar falhas de alocação e timeout. [Validação da Sprint 61](SPRINTS.md#sprint-61--envio-de-pesos-vulkan-em-lotes)
- [ ] Medir a colocação dos pesos em memória local de uma GPU discreta e validar o modo integral com checkpoints treinados.
- [x] Separar o buffer de trabalho e o cache K/V no Vulkan integral. Repartir o cache por grupos de camadas e validar um contexto cujo cache completo exceda uma faixa de armazenamento. [Validação da Sprint 57](SPRINTS.md#sprint-57--cache-kv-do-qwen3-em-grupos-de-camadas)
- [x] Repartir o cache K/V por posições dentro da camada. Conferir softmax sobre o prefixo inteiro, a ordem de acumulação da atenção e a continuidade após a troca de faixa. [Validação da Sprint 58](SPRINTS.md#sprint-58--cache-kv-do-qwen3-repartido-por-posições)
- [x] Limitar a área das pontuações de atenção quando o comprimento e o número de cabeças excederem uma faixa Vulkan. Validar o softmax incremental, a troca de faixas K/V e a geração com contexto antes rejeitado. [Validação da Sprint 59](SPRINTS.md#sprint-59--atenção-do-qwen3-com-pontuações-limitadas)
- [x] Limitar a grade de pontuações da atenção ao prefixo causal quando o cache de cada camada e a área de pontuações cabem em suas faixas. Conferir o limite de X, o transbordo para Z, a equivalência do cache e o tempo até o primeiro ID. [Validação da Sprint 63](SPRINTS.md#sprint-63--grade-causal-no-qwen3-vulkan)
- [x] Distribuir a escolha do próximo ID no Vulkan integral para vocabulários largos. Conferir desempates, cauda e falha por logit inválido. Medir o argmax na GPU e a geração completa. [Validação da Sprint 62](SPRINTS.md#sprint-62--argmax-em-paralelo-no-qwen3-vulkan)
- [x] Calcular duas linhas por grupo nas projeções Vulkan FP32 estreitas. Preservar a árvore de soma e validar a geometria, as caudas ímpares e a latência do decode. [Validação da Sprint 64](SPRINTS.md#sprint-64--duas-linhas-por-grupo-vulkan-em-fp32)
- [x] Reutilizar os coeficientes de RoPE entre Q, K e as camadas no Vulkan integral. Validar a produção no despacho do embedding, o alinhamento, o cache paginado e o tempo na GPU. [Validação da Sprint 65](SPRINTS.md#sprint-65--reuso-dos-coeficientes-de-rope-no-vulkan)
- [ ] Reutilizar os kernels de pesos em outros perfis GGUF e validar cada arquitetura e quantização com um arquivo e uma referência. Começar pelas famílias densas e tratar arquiteturas com especialistas como perfis próprios.

## Validação da F8

- [x] [Checkpoint, commit parcial e rollback no cache KV](SPECULATION.md#cache-kv-transacional). A [Sprint 6](SPRINTS.md#sprint-6--cache-kv-especulativo) registra a equivalência num cenário sintético greedy e os casos de borda.
- [x] [Verificar candidatos greedy com Stories260K](../src/speculative/README.md) e comparar os pares K/V com a execução convencional. A [Sprint 15](SPRINTS.md#sprint-15--verificação-greedy-com-stories260k) registra a equivalência, a rejeição parcial e o EOS.
- [x] [Propor rascunhos pelo histórico e verificar janelas por camada](../src/speculative/README.md#geração-com-rascunho-automático). A [Sprint 16](SPRINTS.md#sprint-16--rascunho-automático-e-verificação-em-lote) registra o fallback e a equivalência com greedy.
- [x] [Amostrar com aceitação especulativa e correção residual](SPECULATION.md#amostragem-especulativa-de-stories260k). A [Sprint 17](SPRINTS.md#sprint-17--amostragem-especulativa-exata) registra a validação da distribuição, do cache e da semente.
- [x] [Medir custo, latência e taxa de aceitação e ajustar a janela em CPU](../benchmarks/results/speculation-window-2026-12-12.md). A [Sprint 18](SPRINTS.md#sprint-18--janela-adaptativa-em-cpu) registra a política, a equivalência greedy e o fallback.

## Ambiente de desenvolvimento

- [x] Subir o serviço de CPU com `docker compose up -d --build` e executar `docker compose exec -T dev make test`. Em 11/12/2026, o esqueleto compilou e executou com NASM 2.16.01, GNU ld 2.42 e GNU Make 4.3 em Ubuntu 24.04 x86-64. A limpeza e a recompilação no container passaram. O Make sinalizou data de modificação futura no arquivo `src/main.asm` montado do host. A validação cobre a inicialização em CPU.

# APME — Packet Memory Engine

A F1 implementa uma [arena linear de posse exclusiva](../src/memory/core/README.md), com mapeamento anônimo, alocação alinhada e um checkpoint por descritor. O desenho abaixo orienta a evolução do APME.

Cinco arenas: Weight (imutável), KV (crescimento dinâmico), Compute (scratch por worker/dispositivo), Transfer (buffers persistentes e ring), Speculative (checkpoint/commit/rollback).
Classes experimentais: 4 KiB, 64 KiB, 256 KiB, 1 MiB, 2 MiB, 16 MiB; superblocos 256 MiB, arenas >=1 GiB conforme orçamento. Pequenos tensores compartilham pacotes. Não confundir pacote lógico, página OS, bloco quantizado e transação PCIe.
Endereço = base + offset; pacote fixo = base + id * stride. Validar overflow e bounds. Descritor: arena_id, offset, length, alignment, dtype, shape, layout, generation, owner, residency, last_use_event. Offsets não eliminam metadados necessários.
Usar mmap, madvise, munmap; THP opcional, HugeTLB explícito com fallback; 1 GiB apenas quando suportado. Continuidade virtual não garante física. NUMA first-touch/afinidade e medição; não sacrificar interleaving sem benchmark. mlock limitado por orçamento e permissões, não é garantia de pin DMA.
Layout EOML: ordenar pesos por grafo, empacotar por kernel AVX2/RDNA2, manter escalas junto dos blocos, evitar cópias duplicadas sem amortização. GGUF mmap direto é baseline. Repacking opcional com cache versionado e hash; preservar quantização e resultado.

O [leitor GGUF](../src/models/gguf/README.md) mantém os pesos FP32, FP16 e Q8_0 no mapa em somente leitura e os referencia por offset absoluto e tamanho. O kernel Q8_0 desquantiza blocos em registradores e reserva espaço temporário somente para o vetor de saída.
KV: comparar blocos PagedAttention e continuidade virtual inspirada em vAttention; Vulkan sparse binding apenas se suportado. Arena especulativa exclusiva permite restaurar cursor; árvores exigem referências e liberação após fences. Não sobrescrever KV confirmado.

O [cache KV inicial de CPU](../src/memory/core/README.md#cache-kv-de-cpu) reserva uma arena para a capacidade escolhida e aloca blocos à medida que pares K/V são adicionados. Os pares confirmados preservam seus endereços até a liberação do cache.

Com um checkpoint ativo, o cache separa os pares provisórios do prefixo confirmado. O commit mantém o prefixo aceito e o rollback devolve a arena ao cursor da marca. O chamador encerra todos os usos das vistas provisórias antes de fechar a transação.

Compute: planejar lifetimes, reutilizar intervalos não sobrepostos, alinhar por requisito do kernel, evitar alocação no decode estável. Pools locais inspirados em mimalloc/DPDK; ring SPSC inicial, MPMC somente após testes.

O [primeiro kernel matriz-vetor FP32](../src/compute/cpu/scalar/README.md) usa a arena de posse do worker como área temporária. O resultado completo é copiado para a saída antes do rollback, e a região fica disponível para a próxima chamada.

A [atenção causal em CPU](../src/compute/cpu/scalar/README.md#atenção-causal-escalar-fp32) lê os pares confirmados diretamente do cache e usa a arena temporária do worker para pontuações e acumuladores. O temporário é recuperado após cada consulta.

A [sessão de inferência em CPU](../src/inference/README.md#abi) mantém o cache e duas arenas temporárias durante o prefill e o decode. O cache cresce por blocos dentro da capacidade reservada na abertura. Nos passos com previsão, o par K/V é confirmado depois da projeção dos logits. Sessões independentes compartilham o mapa imutável dos pesos.

A [sessão de Stories260K](../src/models/stories260k/README.md#execução-e-abi) guarda K/V das cinco camadas no mesmo par por posição. O passo convencional confirma um par. A [verificação greedy](SPECULATION.md#verificação-greedy-de-stories260k) reúne os pares da rodada em um checkpoint e confirma apenas o prefixo aceito. Os dois caminhos compartilham a arena de computação da sessão.

A arena de computação de Stories260K reserva ativações temporárias para oito posições por sessão. O verificador reutiliza essas posições por bloco e mantém os pares K/V provisórios na arena do cache até o fechamento da janela. [Verificação em lote](SPECULATION.md#proposição-por-histórico-e-verificação-em-lote)

O pool de projeções do Qwen3 reserva as pilhas e os temporários na abertura da sessão. O processo cria os workers por `clone` e publica um lote de fatias com `futex`. Cada fatia recebe uma vista imutável dos pesos e regiões de saída exclusivas. O controlador aguarda a conclusão de todas as fatias mesmo quando há erro. No encerramento, espera o kernel zerar o TID de cada worker antes de liberar as regiões que eles usam. [Pool de projeções](../src/models/qwen3/README.md#projeções-com-múltiplas-threads-de-cpu) · [clone(2)](https://man7.org/linux/man-pages/man2/clone.2.html) · [FUTEX_WAIT](https://man7.org/linux/man-pages/man2/FUTEX_WAIT.2const.html) · [set_tid_address(2)](https://man7.org/linux/man-pages/man2/set_tid_address.2.html)

O comando de texto de Stories260K libera a arena temporária de tokenização antes do prefill. A saída usa uma arena de tamanho medido após o encerramento da sessão de inferência.

O backend opcional Vulkan de Stories260K abre um contexto de matriz-vetor por sessão. A primeira projeção copia a matriz final para o mapa de entrada, com 131.072 bytes em FP32 ou 34.816 bytes em Q8_0. Cada despacho copia 256 bytes de ativação normalizada por posição, até oito posições contíguas. A saída publica 2.048 bytes de logits por posição após uma única fence. Uma falha deixa a sessão na CPU e qualquer faixa pendente fica vinculada ao contexto até a liberação. [Projeção de logits via Vulkan](../src/models/stories260k/README.md#projeção-de-logits-via-vulkan)

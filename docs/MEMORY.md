# APME — Packet Memory Engine

A F1 implementa uma [arena linear de posse exclusiva](../src/memory/core/README.md), com mapeamento anônimo, alocação alinhada e um checkpoint por descritor. O desenho abaixo orienta a evolução do APME.

Cinco arenas: Weight (imutável), KV (crescimento dinâmico), Compute (scratch por worker/dispositivo), Transfer (buffers persistentes e ring), Speculative (checkpoint/commit/rollback).
Classes experimentais: 4 KiB, 64 KiB, 256 KiB, 1 MiB, 2 MiB, 16 MiB; superblocos 256 MiB, arenas >=1 GiB conforme orçamento. Pequenos tensores compartilham pacotes. Não confundir pacote lógico, página OS, bloco quantizado e transação PCIe.
Endereço = base + offset; pacote fixo = base + id * stride. Validar overflow e bounds. Descritor: arena_id, offset, length, alignment, dtype, shape, layout, generation, owner, residency, last_use_event. Offsets não eliminam metadados necessários.
Usar mmap, madvise, munmap; THP opcional, HugeTLB explícito com fallback; 1 GiB apenas quando suportado. Continuidade virtual não garante física. NUMA first-touch/afinidade e medição; não sacrificar interleaving sem benchmark. mlock limitado por orçamento e permissões, não é garantia de pin DMA.
Layout EOML: ordenar pesos por grafo, empacotar por kernel AVX2/RDNA2, manter escalas junto dos blocos, evitar cópias duplicadas sem amortização. GGUF mmap direto é baseline. Repacking opcional com cache versionado e hash; preservar quantização e resultado.

O [leitor GGUF inicial](../src/models/gguf/README.md) mantém os pesos FP32 e FP16 no mapa em somente leitura e os referencia por offset absoluto e tamanho.
KV: comparar blocos PagedAttention e continuidade virtual inspirada em vAttention; Vulkan sparse binding apenas se suportado. Arena especulativa exclusiva permite restaurar cursor; árvores exigem referências e liberação após fences. Não sobrescrever KV confirmado.

O [cache KV inicial de CPU](../src/memory/core/README.md#cache-kv-de-cpu) reserva uma arena para a capacidade escolhida e aloca blocos à medida que pares K/V são adicionados. Os pares confirmados preservam seus endereços até a liberação do cache.

Com um checkpoint ativo, o cache separa os pares provisórios do prefixo confirmado. O commit mantém o prefixo aceito e o rollback devolve a arena ao cursor da marca. O chamador encerra todos os usos das vistas provisórias antes de fechar a transação.

Compute: planejar lifetimes, reutilizar intervalos não sobrepostos, alinhar por requisito do kernel, evitar alocação no decode estável. Pools locais inspirados em mimalloc/DPDK; ring SPSC inicial, MPMC somente após testes.

O [primeiro kernel matriz-vetor FP32](../src/compute/cpu/scalar/README.md) usa a arena de posse do worker como área temporária. O resultado completo é copiado para a saída antes do rollback, e a região fica disponível para a próxima chamada.

A [atenção causal em CPU](../src/compute/cpu/scalar/README.md#atenção-causal-escalar-fp32) lê os pares confirmados diretamente do cache e usa a arena temporária do worker para pontuações e acumuladores. O temporário é recuperado após cada consulta.

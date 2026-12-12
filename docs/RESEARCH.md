# Registro de pesquisa
Referências levantadas durante as conversas; links abaixo são pontos de partida, não revisão integral nem reprodução. Conferir título, versão, licença, hardware, baseline e resultados antes de citar números. Não copiar código sem revisão de licença.

| Referência | Aplicação | Limitação |
|---|---|---|
| [Speculative Decoding](https://arxiv.org/abs/2211.17192) | aceitação exata linear | compatibilidade e custo draft |
| [SpecExec](https://arxiv.org/abs/2406.02532) | árvore e verificação em lote | custo de nós |
| [SpecOffload](https://arxiv.org/abs/2505.10259) | aproveitar GPU ociosa | dependências |
| [Dovetail](https://aclanthology.org/2025.emnlp-main.879/) | draft GPU, target CPU | capacidade CPU |
| [FlexGen](https://arxiv.org/abs/2303.06865) | placement/offload | throughput em lote |
| [HeteGen](https://arxiv.org/abs/2403.01164) | paralelismo híbrido | contenção |
| [FlashAttention](https://arxiv.org/abs/2205.14135) | tiling e online softmax | não elimina PCIe |
| [PagedAttention](https://arxiv.org/abs/2309.06180) | KV paginado | indireções |
| [vAttention](https://arxiv.org/abs/2405.04437) | KV virtual contínuo | suporte GPU/driver |
| [MARLIN](https://github.com/IST-DASLab/marlin) | packing quantizado | kernels NVIDIA não portáveis diretamente |
| [DPDK](https://doc.dpdk.org/guides/prog_guide/) | pools, rings, NUMA | adaptar sem dependência |
| [mimalloc](https://www.microsoft.com/en-us/research/publication/mimalloc-free-list-sharding-in-action/) | listas locais | concorrência |
| [HugeTLB](https://docs.kernel.org/admin-guide/mm/hugetlbpage.html) | TLB | disponibilidade |
| [Linux DMA API](https://docs.kernel.org/core-api/dma-api-howto.html) | scatter-gather | kernel/driver |
| [Fiddler](https://syfi.cs.washington.edu/publications/fiddler/) | compute near data | foco MoE |
| [PowerInfer](https://arxiv.org/abs/2312.12456) | esparsidade | dependente do modelo |
| [Medusa](https://arxiv.org/abs/2401.10774) / [EAGLE](https://arxiv.org/abs/2401.15077) | draft especializado | treinamento |
| [KTransformers](https://github.com/kvcache-ai/ktransformers) | híbrido MoE | futuro |
| [Vulkan](https://registry.khronos.org/vulkan/) | ABI e GPU | features variáveis |

Referências adicionais citadas anteriormente, a verificar antes de adoção: APEX (2506.03296), ATSInfer (2607.10183), Multipath Memory Access (2512.16056), FlowLoader (DOI 10.1007/s11227-025-07646-4), BOOST (mast.stanford.edu/pubs/boost/paper.pdf), FlexInfer, KVPR, FastDecode, BaM, SpecInfer. Não considerar identificadores ou números anteriores confirmados sem leitura da fonte.

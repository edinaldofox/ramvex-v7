# Minimal Transfer Fabric
Prioridade: manter pesos onde são usados, transferir ativações menores, cache residente, agrupar comandos e sobrepor DMA/cálculo. Descobrir topologia via sysfs PCI e Vulkan; medir links individuais e concorrentes. Não inferir pistas pelo tamanho do slot.
Vulkan: enumerar physical devices, memory heaps/types, queue families, limites, extensões; HOST_VISIBLE não implica zero-copy eficiente. Mapear persistentemente quando possível, flush/invalidate conforme coerência e nonCoherentAtomSize. Usar buffers staging, vkCmdCopyBuffer com regiões agrupadas, barriers e fences/timeline quando suportado. Scatter-gather físico é responsabilidade do driver/IOMMU. Não programar DMA físico em userspace.
Double/triple buffering: FREE → FILLING → READY → IN_FLIGHT → COMPLETE → FREE. Reuso somente após evento concluído. Medir sobreposição real; filas distintas podem compartilhar hardware.

O [primeiro caminho Vulkan](../src/compute/gpu/vulkan/README.md) usa dois mapas persistentes e uma faixa por contexto. `vk_transfer_submit` ocupa a faixa e `vk_transfer_collect` confirma a fence e lê a saída antes de liberar o reuso. O chamador detém posse exclusiva do contexto.

Os mapas de download para cópia e compute preferem um tipo `HOST_CACHED` compatível com o buffer. A leitura da CPU segue a barreira, a fence e a invalidação do mapa. O primeiro tipo `HOST_VISIBLE` compatível permanece disponível como fallback. [Medições da leitura de volta](../benchmarks/results/vulkan-cached-readback-2026-12-12.md)

O [kernel matriz-vetor Vulkan](../src/compute/gpu/vulkan/README.md#matriz-vetor-fp32) reaproveita a faixa, os mapas, o command pool e a fence. Seleciona uma fila compute e registra a barreira da escrita do shader para a leitura pelo host. Cada contexto tem duas alocações `HOST_VISIBLE` distintas. A coleta invalida o mapa de saída após a fence.

Para uma matriz vinculada e lotes de tamanho constante, o runtime reenvia o command buffer gravado. As ativações passam pelo flush antes de cada submissão. A faixa só volta a aceitar escrita depois que a coleta confirma a fence e invalida o mapa de saída. [Sincronização das escritas no host](https://docs.vulkan.org/spec/latest/chapters/synchronization.html#synchronization-submission-host-writes)

Na projeção de logits de Qwen3, os dois mapas têm capacidades independentes. O mapa de entrada conserva os pesos e recebe uma ativação por despacho. O mapa de saída contém os logits. O contexto mantém uma submissão que excedeu o timeout até aguardar a fila na destruição. [Capacidades e sincronização](../src/compute/gpu/vulkan/README.md#capacidades-independentes-dos-mapas)

Nos passos com logits, as projeções da última FFN do Qwen3 podem usar Vulkan. Quando gate e up são compatíveis, um contexto guarda as duas matrizes compactadas em ordem de linhas, recebe a ativação normalizada uma vez e publica as duas saídas após uma fence. A CPU aplica SwiGLU antes de enviar a ativação a down e, depois de coletar down, aplica a soma residual e a normalização final. Em timeout, apenas o contexto afetado deixa de receber submissões. [Projeções híbridas do Qwen3](../src/models/qwen3/README.md#projeções-híbridas-via-vulkan)

A projeção de saída da atenção da última camada recebe as ativações das cabeças calculadas na CPU. Um contexto Vulkan independente mantém a matriz `attn_output.weight` e coleta o vetor de saída antes do resíduo e da FFN. A CLI pode adiar a criação desse contexto até depois de emitir o primeiro ID. [Projeções híbridas do Qwen3](../src/models/qwen3/README.md#projeções-híbridas-via-vulkan)

As projeções do Qwen3 usam um único dispositivo lógico e uma única fila por sessão. O controlador serializa submissões e coleta cada resultado pela fence desse contexto. Em timeout, os buffers do contexto continuam vinculados até o encerramento. Se houver perda do dispositivo, todas as projeções vinculadas a ele passam para a CPU. [Tempo de preparação com o dispositivo compartilhado](../benchmarks/results/qwen3-vulkan-shared-device-2026-12-12.md)

No modo integral do Qwen3, cada faixa de pesos tem um conjunto de descritores imutável que referencia também o buffer de trabalho comum. Um segundo conjunto vincula o buffer K/V do grupo de camadas ativo. A gravação escolhe os conjuntos pelo offset do tensor e pelo grupo da camada. A CPU escreve o ID e a posição no buffer de trabalho antes da submissão. Após a fence, recebe o status e o ID gerado. Em falha, a sessão termina e os buffers em voo aguardam a fila antes da liberação. [Vínculo de conjuntos Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdBindDescriptorSets.html) · [Inferência integral do Qwen3](../src/models/qwen3/README.md#inferência-integral-via-vulkan)

Multi-GPU: começar por camadas residentes, depois dividir linhas de saída de W e concatenar Y; divisão da dimensão de redução exige soma. Transferir ativações, não pesos entre GPUs. P2P opcional, fallback host staging. Multipath com NVLink não se transfere automaticamente a RX6600; switch PLX compartilha uplink.
Scheduler escolhe CPU local, GPU residente, streaming ou acesso mapeado por custo medido. Recompute apenas tensores derivados; não pesos arbitrários. Agrupar command buffers e evitar waits por operação. Compressão sem perdas experimental, medir razão e custo.

## Projeções em lote com até quatro GPUs

O [benchmark multi-GPU](../benchmarks/projection/multigpu.py) abre um contexto Vulkan por índice. Carrega a matriz uma vez por contexto e divide 32 posições em lotes contíguos. O modo serial coleta cada despacho antes de enviar o seguinte. O modo concorrente envia até um lote por contexto antes da primeira coleta da rodada. As duas medições executam os mesmos lotes e comparam a saída de todas as posições com a referência escalar.

Com o GGUF local de Stories260K, use `python3 benchmarks/projection/multigpu.py build/stories260K.gguf --build build/multi-gpu --gpus 0,1,2,3 --batch 8`. Use os índices apresentados por `gpu-info`. Cada linha do CSV registra os bytes lógicos de ativações e logits e o tempo de parede de uma passagem. O tempo exclui a inicialização, a carga dos pesos e a comparação. Os contadores descrevem as cópias do runtime, sem inferir atividade física do enlace.

Em um nó com pesos repartidos, o plano é carregar cada grupo na VRAM e transferir apenas ativações por fronteira, através de áreas de staging na RAM. Pesos e cache KV permanecem no dispositivo responsável pelo grupo. Os grupos preservam a ordem de um mesmo lote e as filas podem sobrepor lotes independentes depois de medida a concorrência.

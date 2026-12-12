# Transferência Vulkan

O módulo em NASM usa o loader `libvulkan.so.1` pela ABI SysV AMD64. O contexto escolhe a primeira GPU integrada, discreta ou virtual com fila de cópia disponível. A descoberta consulta até 32 dispositivos e até 128 famílias de filas por dispositivo. O descritor registra a família selecionada e o nome e os identificadores da GPU.

Com `make vulkan`, `build/ramvex-vulkan gpu-info` lista as GPUs com fila compute. Cada linha contém o índice, uma tabulação e o nome. Os índices começam em zero e seguem a ordem do loader após o filtro. Consulte a lista novamente quando mudar as placas, o driver ou a configuração do loader. O comando termina com a lista vazia se a instância estiver disponível e nenhuma GPU for elegível. [Enumeração de dispositivos Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkEnumeratePhysicalDevices.html)

`gpu-info --details` escreve TSV. Cada linha `gpu` contém o índice, o nome e o endereço PCI. Cada linha `heap` contém o índice da GPU, o índice do heap, sua capacidade nominal em bytes e as flags em hexadecimal. A flag `0x00000001` indica `DEVICE_LOCAL`. Na GPU integrada, um heap local pode usar RAM compartilhada. O campo PCI mostra `indisponivel` quando a consulta Vulkan 1.1 ou a extensão `VK_EXT_pci_bus_info` está indisponível. [Propriedades de memória](https://docs.vulkan.org/spec/latest/chapters/memory.html) · [Extensão PCI](https://docs.vulkan.org/refpages/latest/refpages/source/VK_EXT_pci_bus_info.html)

Cada contexto usa uma fila, uma faixa em voo e dois buffers `HOST_VISIBLE` com alocações e mapas persistentes distintos. O caminho copia da entrada do chamador para o mapa de upload, faz o flush da alocação e grava `vkCmdCopyBuffer`. Uma barreira torna a escrita do dispositivo visível à CPU. Após a fence, a coleta invalida o mapa de download e copia o resultado. Os mapas usam offset zero e `VK_WHOLE_SIZE`, preservando os requisitos de alinhamento das operações sobre memória não coerente. [Sincronização Vulkan](https://docs.vulkan.org/guide/latest/synchronization_examples.html) · [Regras do intervalo mapeado](https://docs.vulkan.org/refpages/latest/refpages/source/VkMappedMemoryRange.html)

O upload usa o primeiro tipo `HOST_VISIBLE` permitido pelo buffer. Para download de cópias e de resultados compute, a seleção prefere um tipo `HOST_CACHED` entre os tipos visíveis e compatíveis. Se o dispositivo não oferecer esse tipo ou sua alocação retornar `VK_ERROR_OUT_OF_DEVICE_MEMORY`, o runtime usa o primeiro tipo compatível. A coleta continua esperando a fence e invalidando o mapa antes de ler o resultado. [Flags dos tipos de memória](https://docs.vulkan.org/refpages/latest/refpages/source/VkMemoryPropertyFlagBits.html) · [Medições na Radeon](../../../../benchmarks/results/vulkan-cached-readback-2026-12-12.md)

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `vk_transfer_init` | `rdi` contexto `VulkanTransfer` zerado e alinhado a oito bytes, `rsi` capacidade de 1 byte a 16 MiB. | Cria e vincula os recursos do contexto. Se uma etapa falhar, libera o que foi adquirido. |
| `vk_transfer_init_on_device` | Mesmos argumentos, com o índice de `gpu-info` em `edx`. | Abre um contexto de cópia na GPU e fila compute do índice. |
| `vk_transfer_submit` | `rdi` contexto, `rsi` origem, `rdx` comprimento positivo em bytes. | Copia a entrada e ocupa a faixa. A origem do chamador pode ser reutilizada após o retorno. |
| `vk_transfer_collect` | `rdi` contexto, `rsi` destino, `rdx` bytes disponíveis no destino, `rcx` timeout em nanossegundos. | Grava a saída e libera a faixa depois da fence. `VK_TIMEOUT` mantém a saída e a faixa pendente. |
| `vk_transfer_destroy` | `rdi` contexto. | Aguarda operações pendentes, libera os recursos e zera o descritor. Aceita um contexto zerado. |

As funções retornam `0` no sucesso. Respostas de Vulkan são propagadas como `VkResult` estendido para 64 bits. A validação local retorna `-EINVAL` para argumentos inválidos, `-ENODEV` para GPU ou fila ausente, `-EBUSY` para faixa pendente ou inicialização repetida, `-ENOSPC` para capacidade insuficiente, `-ENOENT` para coleta sem submissão e `-EOVERFLOW` quando um intervalo aritmético dá a volta. `VK_ERROR_DEVICE_LOST` retém o estado do contexto para destruição. [Espera por fences](https://docs.vulkan.org/refpages/latest/refpages/source/vkWaitForFences.html)

O chamador mantém posse exclusiva do contexto e sincroniza a troca de posse entre threads. Os buffers de entrada e saída devem ser válidos durante a respectiva chamada e separados do descritor e dos mapas internos. A faixa permanece ocupada até a coleta mesmo quando a fence já foi sinalizada.

## Executar os testes

```bash
docker compose build vulkan
docker compose run --rm -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan make -j test-vulkan
```

O serviço `vulkan` usa `/dev/dri/renderD128` com o GID de render `992` por padrão, os valores deste host. Em outro ambiente, ajuste `RAMVEX_RENDER_NODE` e `RAMVEX_RENDER_GID` para o nó e grupo correspondentes. Perto do código, `include/vulkan_abi.inc` registra os layouts conferidos com os headers Vulkan 1.3.275. No host com loader e driver instalados, use `make test-vulkan`.

A validação registrada cobre cópias em uma Radeon integrada com RADV, usando um único contexto. [Registro da Sprint 5](../../../../docs/SPRINTS.md#sprint-5--transferência-vulkan-com-buffers-persistentes)

O benchmark de cópia aceita um índice para medir uma GPU e dois índices distintos para submeter a ambas antes da coleta. Cada contexto usa buffers e fence próprios. O teste vem com um executável NASM e um script shell que formata as amostras. [Comandos e medições na Radeon](../../../../benchmarks/results/vulkan-copy-2026-12-12.md)

## Verificar uma GPU no WSL

No PowerShell do Windows, `wsl.exe --list --verbose` informa se a distribuição usa WSL 2. `nvidia-smi --query-gpu=name,driver_version,pci.bus_id --format=csv` identifica a placa e o driver do Windows. Dentro da distribuição do teste, consulte `/dev/dxg`, o utilitário NVIDIA e o loader Vulkan. A identificação por `nvidia-smi` e a enumeração Vulkan são verificações distintas. [GPU no WSL 2](https://learn.microsoft.com/en-us/windows/wsl/faq#can-i-access-the-gpu-in-wsl-2-are-there-plans-to-increase-hardware-support) · [Driver NVIDIA no WSL](https://docs.nvidia.com/cuda/wsl-user-guide/#getting-started-with-cuda-on-wsl)

```bash
uname -r
ls -l /dev/dxg
nvidia-smi --query-gpu=name,driver_version,pci.bus_id --format=csv
vulkaninfo --summary
VK_LOADER_DEBUG=driver ./build/ramvex-vulkan gpu-info --details
```

Se `nvidia-smi` estiver fora do `PATH`, confira `/usr/lib/wsl/lib/nvidia-smi`. `llvmpipe` é renderização por software em CPU e o RAMVEX exclui dispositivos Vulkan do tipo CPU. Se `/dev/dxg` e `nvidia-smi` estiverem disponíveis e o Vulkan mostrar só `llvmpipe`, verifique se o loader encontrou um ICD acelerado compatível com WSL. O Mesa Dozen (`dzn`) é um caminho Vulkan sobre D3D12 e depende do ICD instalado e do driver Windows. Se houver um manifesto `dzn` disponível, use `VK_DRIVER_FILES=/caminho/dzn_icd.x86_64.json` por comando para conferir se ele enumera a placa. [LLVMpipe](https://docs.mesa3d.org/drivers/llvmpipe.html) · [Dozen no WSLg](https://github.com/microsoft/wslg/issues/1340) · [Seleção de ICD pelo loader](https://github.com/KhronosGroup/Vulkan-Loader/blob/main/docs/LoaderDriverInterface.md#overriding-the-default-driver-discovery)

Compile e execute na própria distribuição WSL com a configuração do loader usada na inferência. O verificador exige um único nome correspondente, testa o índice e confirma o dispositivo efetivamente aberto também pelo benchmark. Em caso de placa ausente ou divergência no nome, não publica amostras. Um endereço PCI `indisponivel` no inventário indica que a consulta de PCI do Vulkan não estava disponível. O nome completo e o driver em `vulkaninfo --summary` ajudam a conferir o adaptador.

```bash
make -s -j4 vulkan build/vulkan_transfer_test build/vulkan_copy_bench
bash benchmarks/transfer/validate.sh 'GTX 1650' build > gtx1650-transfer.csv
```

O CSV inclui `submit_ns`, `collect_ns` e `fence_ns`. A espera da fence é parte do tempo de coleta. O teste de oito transferências verifica a saída e a faixa ocupada antes da coleta. Com a camada Khronos disponível, execute separadamente `vulkan_transfer_test <índice>` com `VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation` e `VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT`. Para exigir que pelo menos uma espera imediata devolva timeout, use `vulkan_transfer_test t <índice>`. [Controle com fence cronometrada na Radeon](../../../../benchmarks/results/vulkan-fence-radeon-2026-12-12.md)

## Matriz-vetor FP32

O [kernel SPIR-V](../kernels/README.md#matriz-vetor-fp32) usa dois buffers persistentes `HOST_VISIBLE`. O NASM copia a matriz e o vetor para a entrada e faz o flush antes da submissão. O despacho registra uma barreira de escrita pelo compute shader para leitura pelo host. A coleta espera a fence, invalida o mapa de saída e valida os resultados antes de copiá-los. [Exemplos de sincronização Vulkan](https://docs.vulkan.org/guide/latest/synchronization_examples.html)

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `vk_matvec_init` | `rdi` recebe `VulkanMatvec` zerado e alinhado a oito bytes. `rsi` recebe a capacidade de cada mapa em bytes. | Cria a fila, os buffers, os comandos, os descritores e o pipeline. |
| `vk_matvec_submit` | `rdi` recebe o contexto, `rsi` a matriz, `rdx` o vetor, `rcx` a quantidade de linhas e `r8` a de colunas. | Copia as entradas FP32 finitas e ocupa a faixa até a coleta. |
| `vk_matvec_bind_matrix` | `rdi` recebe o contexto ocioso, `rsi` a matriz FP32, `rdx` a quantidade de linhas e `rcx` a de colunas. | Copia a matriz e confirma sua forma após o flush. |
| `vk_matvec_bind_matrix_pair` | `rdi` recebe o contexto ocioso, `rsi` e `rdx` as duas origens, `rcx` as linhas de cada matriz e `r8` as colunas. | Copia a primeira matriz seguida pela segunda. A forma vinculada tem o dobro das linhas. |
| `vk_matvec_submit_bound` | `rdi` recebe o contexto com matriz vinculada e `rsi` o vetor FP32. | Copia a ativação, reaproveita os pesos e ocupa a faixa até a coleta. |
| `vk_matvec_submit_bound_batch` | `rdi` recebe o contexto, `rsi` os vetores FP32 consecutivos e `rdx` a contagem de posições de 1 a 8. | Copia as ativações e gera saídas contíguas na ordem de entrada em um despacho e uma fence. |
| `vk_matvec_collect` | `rdi` recebe o contexto, `rsi` a saída FP32, `rdx` os bytes disponíveis e `rcx` o timeout em nanossegundos. | Publica o resultado após a fence. `VK_TIMEOUT` preserva a saída e mantém a faixa ocupada. |
| `vk_matvec_destroy` | `rdi` recebe o contexto exclusivo. | Aguarda trabalho pendente, libera os recursos e zera o descritor. |

Com `vk_matvec_init`, a capacidade de cada mapa vai de 8 bytes a 16 MiB, em múltiplos de quatro. As entradas ocupam `(linhas + 1) × colunas × 4` bytes do mapa. O destino comporta pelo menos `linhas × 4` bytes. Os operandos exigem alinhamento de quatro bytes e regiões válidas separadas dos mapas internos e do descritor. As chamadas retornam zero no sucesso, `VkResult` do loader ou `-errno` da validação local. Um resultado não finito devolve `-ERANGE`, libera a faixa concluída e preserva o destino.

A matriz vinculada permanece no mapa durante a vida do contexto ou até a próxima escrita de matriz. O flush da ativação começa no múltiplo de `nonCoherentAtomSize` que contém o primeiro byte do vetor e vai até o fim do mapa. Uma nova vinculação que falha depois de iniciar a escrita deixa a matriz indisponível. `vk_matvec_submit_bound` devolve `-ENOENT` nesse estado. [Alinhamento de intervalos mapeados](https://docs.vulkan.org/refpages/latest/refpages/source/VkMappedMemoryRange.html)

No vínculo em par, as duas origens são legíveis, têm o tipo do contexto e ficam fora dos mapas da operação. A segunda matriz começa imediatamente após os bytes da primeira, inclusive para linhas compactadas. O alinhamento para o vetor de entrada é aplicado após o par. Uma falha ao copiar qualquer uma invalida o vínculo.

Em um lote, os mapas devem comportar `(linhas + posições) × colunas × 4` bytes de entrada e `linhas × posições × 4` bytes de saída. O eixo Y do despacho identifica a posição. A coleta valida todos os resultados antes de publicar qualquer linha. [Limites de despacho Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdDispatch.html)

Com pesos vinculados, o runtime reaproveita a última gravação Vulkan quando o lote tem a mesma contagem de posições. Um novo vínculo ou uma mudança no tamanho do lote exige outra gravação. Cada submissão recebe suas próprias ativações e usa a fence do contexto. A coleta libera o reuso depois de confirmar a fence e invalidar o mapa de saída. Um timeout mantém a faixa ocupada. [Estados do command buffer na submissão](https://docs.vulkan.org/refpages/latest/refpages/source/vkQueueSubmit.html) · [Regras de reset do pool](https://docs.vulkan.org/refpages/latest/refpages/source/vkResetCommandPool.html)

Com `spirv-as` e `spirv-val` disponíveis no host, o Make monta e valida os shaders antes de incorporá-los ao executável de teste. No Compose, use os mesmos binários SPIR-V validados no host.

~~~bash
make build/matvec_f32.spv build/matvec_q8_0.spv build/matvec_k.spv
docker compose run --rm -T \
  -e VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
  -e VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT \
  vulkan make -j test-vulkan test-vulkan-compute \
  VULKAN_MATVEC_SPV=build/matvec_f32.spv VULKAN_Q8_SPV=build/matvec_q8_0.spv \
  VULKAN_K_SPV=build/matvec_k.spv
~~~

O teste também pode rodar diretamente no host com `make test-vulkan-compute`. [Casos e resultados](../../../../docs/SPRINTS.md#sprint-19--matriz-vetor-fp32-na-gpu)

## Matriz-vetor Q8_0

`vk_matvec_init_q8_0` usa os mesmos argumentos de `vk_matvec_init` e cria um contexto de pesos compactados. `vk_matvec_init_q8_0_on_device` recebe também o índice da GPU em `edx`. As funções de vinculação, submissão e coleta recebem o mesmo contexto e usam sua representação. As colunas devem ser múltiplas de 32. O mapa de entrada comporta `align4(linhas × (colunas / 32) × 34) + posições × colunas × 4` bytes, e o de saída comporta `linhas × posições × 4` bytes. O ponteiro para os pesos aceita qualquer alinhamento. As ativações e a saída exigem quatro bytes. [Layout do shader Q8_0](../kernels/README.md#matriz-vetor-q8_0)

O host confere as escalas FP16 antes de publicar a matriz e aceita ativações finitas de magnitude até `2^24`. Uma escala inválida ou ativação fora dessa faixa retorna `-ERANGE`. Depois de um timeout, a faixa continua em voo até que a fence confirme a conclusão ou o contexto seja destruído. O backend de Stories260K refaz a projeção em CPU quando a operação Vulkan falha. [Validação da Sprint 27](../../../../docs/SPRINTS.md#sprint-27--projeção-q8_0-na-radeon)

## Capacidades independentes dos mapas

`vk_matvec_init_sized_on_device` recebe o contexto zerado em `rdi`, os bytes de entrada em `rsi`, os de saída em `rdx`, o índice da GPU em `ecx` e o tipo GGML F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K ou Q6_K em `r8d`. As duas capacidades são múltiplas de quatro. A entrada tem no mínimo oito bytes e a saída no mínimo quatro. O inicializador verifica `maxStorageBufferRange` do dispositivo antes de alocar e propaga falhas de criação de buffer e alocação. A capacidade de cada descritor coincide com a do seu buffer.

O Qwen3 usa esse caminho para manter uma única cópia da matriz final no mapa de entrada e reservar a saída somente para os logits. Para os formatos quantizados, os limites X e Z do dispositivo determinam a grade de linhas, e a quantidade de posições continua limitada pelo eixo Y. Os mapas têm posse exclusiva do contexto até coleta ou destruição. [Projeção de logits do Qwen3](../../../models/qwen3/README.md#projeção-de-logits-via-vulkan) · [Limites de despacho Vulkan](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdDispatch.html)

`vk_matvec_init_sized_shared` recebe os mesmos argumentos e um contexto proprietário distinto em `r9`. A primeira projeção compatível abre o dispositivo no proprietário com o índice indicado. Os contextos seguintes usam os handles do proprietário. O chamador mantém o proprietário vivo, serializa a atividade na fila e destrói as projeções antes do proprietário. Cada projeção possui os próprios buffers, comandos e fence. Em caso de `VK_ERROR_DEVICE_LOST`, o proprietário registra a perda e as operações posteriores nesse dispositivo devolvem o erro. [Regras de perda e destruição do dispositivo](https://docs.vulkan.org/spec/latest/chapters/devsandqueues.html#devsandqueues-lost-device)

`vk_matvec_init_sized_shared_program` recebe um `VulkanMatvecDevice` em `r9` e também reaproveita o pipeline compute, o layout do pipeline e o layout de descritores por formato de peso. A primeira inicialização bem-sucedida do pipeline preenche a entrada. Cada contexto mantém seu próprio pool e conjunto de descritores, vinculados aos seus buffers. As dimensões continuam sendo informadas em cada despacho. Depois de liberar todos os contextos, o chamador libera os pipelines, os layouts e o dispositivo com `vk_matvec_destroy_shared_device`. [Vinculação dos descritores](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdBindDescriptorSets.html) · [Ciclo de vida do pipeline](https://docs.vulkan.org/refpages/latest/refpages/source/vkDestroyPipeline.html)

## Matriz-vetor F16 e BF16

Selecione `GGUF_TENSOR_F16` ou `GGUF_TENSOR_BF16` em `vk_matvec_init_sized_on_device`. A entrada comporta `align4(linhas × colunas × 2) + posições × colunas × 4` bytes e a saída comporta `linhas × posições × 4` bytes. A origem dos pesos é por linhas, aceita qualquer alinhamento e as dimensões podem ser ímpares. O host transpõe BF16 em blocos de até 32 × 32 com SSE2 e usa um temporário de 2 KiB na pilha. Ao vincular duas matrizes BF16, cada coluna guarda as linhas da primeira matriz seguidas pelas da segunda. O preenchimento fica depois de todos os pesos.

A vinculação rejeita pesos NaN ou infinitos. As ativações aceitam valores FP32 finitos. A coleta devolve `-ERANGE` sem publicar a saída se a acumulação FP32 produzir um resultado não finito. O hardware pode arredondar subnormais no acumulador. [Shader e conversões](../kernels/README.md#matriz-vetor-f32-f16-e-bf16)

## Matriz-vetor Q4_0

Selecione `GGUF_TENSOR_Q4_0` em `vk_matvec_init_sized_on_device`. As colunas são múltiplas de 32. A entrada comporta `align4(linhas × (colunas / 32) × 18) + posições × colunas × 4` bytes e a saída comporta `linhas × posições × 4`. Os pesos compactados aceitam origem desalinhada. O host rejeita escalas FP16 não finitas e conserva o limite de magnitude de ativações de `2^24` dos kernels quantizados. [Layout do shader Q4_0](../kernels/README.md#matriz-vetor-q4_0)

<a id="matriz-vetor-q4_k-e-q6_k"></a>

## Matriz-vetor Q4_K, Q5_K e Q6_K

A matriz de entrada preserva o layout GGUF, com colunas múltiplas de 256. Cada bloco ocupa 144 bytes em Q4_K, 176 em Q5_K e 210 em Q6_K. A entrada comporta `align4(linhas × (colunas / 256) × bytes_do_bloco) + posições × colunas × 4` bytes. A saída comporta `linhas × posições × 4` bytes. As ativações FP32 seguem o limite de magnitude `2^24` dos demais kernels quantizados. Os pesos compactados aceitam origem desalinhada.

O host valida `d` e `dmin` de Q4_K e Q5_K e `d` de Q6_K. Ao encontrar escala não finita durante uma vinculação, devolve `-ERANGE` e invalida a matriz. A coleta conserva as mesmas garantias de publicação e timeout do caminho Q8_0. [Kernels Q4_K, Q5_K e Q6_K](../kernels/README.md#matriz-vetor-q4_k-q5_k-e-q6_k) · [Testes da Sprint 48](../../../../docs/SPRINTS.md#sprint-48--projeções-q5_k-em-vulkan)

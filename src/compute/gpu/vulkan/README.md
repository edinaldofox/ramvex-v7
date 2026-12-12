# Transferência Vulkan

O módulo em NASM usa o loader `libvulkan.so.1` pela ABI SysV AMD64. O contexto escolhe a primeira GPU integrada, discreta ou virtual com fila de cópia disponível. A descoberta consulta até 32 dispositivos e até 128 famílias de filas por dispositivo. O descritor registra a família selecionada e o nome e os identificadores da GPU.

Cada contexto usa uma fila, uma faixa em voo e dois buffers `HOST_VISIBLE` com alocações e mapas persistentes distintos. O caminho copia da entrada do chamador para o mapa de upload, faz o flush da alocação e grava `vkCmdCopyBuffer`. Uma barreira torna a escrita do dispositivo visível à CPU. Após a fence, a coleta invalida o mapa de download e copia o resultado. Os mapas usam offset zero e `VK_WHOLE_SIZE`, preservando os requisitos de alinhamento das operações sobre memória não coerente. [Sincronização Vulkan](https://docs.vulkan.org/guide/latest/synchronization_examples.html) · [Regras do intervalo mapeado](https://docs.vulkan.org/refpages/latest/refpages/source/VkMappedMemoryRange.html)

| Função | Argumentos SysV AMD64 | Resultado |
|---|---|---|
| `vk_transfer_init` | `rdi` contexto `VulkanTransfer` zerado e alinhado a oito bytes, `rsi` capacidade de 1 byte a 16 MiB. | Cria e vincula os recursos do contexto. Se uma etapa falhar, libera o que foi adquirido. |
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

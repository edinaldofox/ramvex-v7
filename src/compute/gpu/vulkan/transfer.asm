bits 64
default rel

%include "linux.inc"
%include "vulkan_transfer.inc"

extern vkt_open_device, vkt_create_buffer
extern vkCreateCommandPool, vkAllocateCommandBuffers, vkCreateFence
extern vkResetCommandPool, vkBeginCommandBuffer, vkCmdCopyBuffer, vkCmdPipelineBarrier
extern vkEndCommandBuffer, vkResetFences, vkQueueSubmit, vkWaitForFences
extern vkFlushMappedMemoryRanges, vkInvalidateMappedMemoryRanges
extern vkDeviceWaitIdle, vkDestroyFence, vkDestroyCommandPool
extern vkUnmapMemory, vkDestroyBuffer, vkFreeMemory, vkDestroyDevice, vkDestroyInstance
extern vkGetPhysicalDeviceProperties
global vk_transfer_init:function, vk_transfer_submit:function
global vk_transfer_init_on_device:function
global vk_transfer_collect:function, vk_transfer_destroy:function
global vkt_init_compute_buffers:function, vkt_flush_upload:function, vkt_flush_upload_from:function
global vkt_init_compute_workspace:function
global vkt_flush_buffer:function, vkt_invalidate_buffer:function, vkt_destroy_buffer:function
global vkt_flush_buffer_from:function
global vkt_begin_commands:function, vkt_submit_commands:function, vkt_record_host_read:function
global vkt_record_memory_barrier:function, vkt_wait_submission:function
global vkt_collect_f32:function, vkt_wait_idle:function, vkt_destroy_resources:function

COMMAND_RESULT equ VkCommandBufferAllocateInfo_size
COMMAND_FRAME_SIZE equ COMMAND_RESULT + 16

section .text

; Usa o espaço de chamadas em rsp. Os buffers têm mapas integrais distintos,
; o que permite usar offset zero e VK_WHOLE_SIZE também em memória não coerente.
%macro vkt_sync_mapping 2-4 0,VK_WHOLE_SIZE
    vkt_init_info rsp, VkMappedMemoryRange, VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE
    mov rax, [rbx + %1 + VulkanTransferBuffer.memory]
    mov [rsp + VkMappedMemoryRange.memory], rax
    mov qword [rsp + VkMappedMemoryRange.offset], %3
    mov qword [rsp + VkMappedMemoryRange.size], %4
    mov rdi, [rbx + VulkanTransfer.device]
    mov esi, 1
    mov rdx, rsp
    call %2 wrt ..plt
%endmacro

; rdi = contexto VulkanTransfer zerado, rsi = capacidade positiva em bytes.
; rax = VkResult ou -errno. Adquire dispositivo, buffers, comandos e fence.
; O chamador detém posse exclusiva; os registradores SysV não voláteis são preservados.
vk_transfer_init:
    xor ecx, ecx
    mov r8d, VK_QUEUE_TRANSFER_BIT | VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT
    jmp init_copy_buffers

; Mesma ABI de cópia, EDX = índice na enumeração de GPUs com compute.
vk_transfer_init_on_device:
    mov ecx, edx
    mov r8d, VK_QUEUE_COMPUTE_BIT
init_copy_buffers:
    xor r11d, r11d
    xor eax, eax
    xor r10d, r10d
    xor edx, edx
    mov r9, rsi
    cmp rsi, VKT_MAX_CAPACITY
    ja init_on_queue_mask.too_large
    jmp init_on_queue_mask

; rdi = contexto zerado, rsi/rdx = bytes de upload/download, ecx = GPU,
; r9 = contexto proprietário opcional da fila e do dispositivo.
; Upload zero reserva apenas o buffer de trabalho.
; Confere o limite de descritor do dispositivo antes de alocar os buffers.
vkt_init_compute_buffers:
    xor r11d, r11d
    xor eax, eax
    mov r10, r9
    mov r9, rdx
    mov edx, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT
    jmp init_compute

; rdi = contexto, rsi = bytes mínimos, rdx = bytes preferidos, ecx = GPU.
; r8 = alvo reduzido em bytes. Se o preferido exceder o limite, usa o
; menor entre o alvo reduzido e o limite de armazenamento alinhado.
vkt_init_compute_workspace:
    mov r11, rsi
    mov rax, r8
    xor esi, esi
    xor r10d, r10d
    mov r9, rdx
    mov edx, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT
init_compute:
    mov r8d, VK_QUEUE_COMPUTE_BIT
init_on_queue_mask:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    test r10b, 7
    jnz .invalid
    cmp rdi, r10
    je .invalid
    test r9, r9
    jz .invalid
    cmp qword [rdi + VulkanTransfer.download_capacity], 0
    jne .busy
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, r10
    mov r14d, edx
    mov r15, r9
    mov [rsp], r11
    mov [rsp + 8], rax
    mov esi, r8d
    mov edx, ecx
    test r13, r13
    jnz .shared
    call vkt_open_device
    test eax, eax
    jnz .cleanup
    jmp .opened
.shared:
    cmp dword [r13 + VulkanTransfer.device_lost], 0
    jne .lost
    cmp qword [r13 + VulkanTransfer.device], 0
    jne .borrow
    mov rdi, r13
    call vkt_open_device
    test eax, eax
    jnz .cleanup_owner
.borrow:
    mov [rbx + VulkanTransfer.shared_device], r13
    ; Copia os handles emprestados, a família da fila e a identidade da GPU.
    mov rsi, r13
    mov rdi, rbx
    mov ecx, VulkanTransfer.command_pool / 8
    rep movsq
    lea rsi, [r13 + VulkanTransfer.queue_family]
    lea rdi, [rbx + VulkanTransfer.queue_family]
    mov ecx, (VulkanTransfer.shared_device - VulkanTransfer.queue_family) / 4
    rep movsd
.opened:
    test r14d, r14d
    jz .upload
    mov rdi, [rbx + VulkanTransfer.physical_device]
    mov rsi, r12
    cmp rsi, r15
    cmovb rsi, r15
    call check_storage_range
    test eax, eax
    jz .upload
    mov rcx, [rsp]
    test rcx, rcx
    jz .cleanup
    and edx, -4
    cmp rcx, rdx
    ja .cleanup
    mov r15, [rsp + 8]
    cmp r15, rdx
    cmova r15, rdx

.upload:
    test r12, r12
    jz .download
    mov rdi, rbx
    lea rsi, [rbx + VulkanTransfer.upload]
    mov rdx, r12
    mov ecx, VK_BUFFER_USAGE_TRANSFER_SRC_BIT
    test r14d, r14d
    cmovnz ecx, r14d
    xor r8d, r8d
    call vkt_create_buffer
    test eax, eax
    jnz .cleanup

.download:
    mov rdi, rbx
    lea rsi, [rbx + VulkanTransfer.download]
    mov rdx, r15
    mov ecx, VK_BUFFER_USAGE_TRANSFER_DST_BIT
    test r14d, r14d
    cmovnz ecx, r14d
    test ecx, VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT
    jz .allocate_download
    ; A capacidade publicada termina antes dos argumentos indiretos.
    add rdx, VK_DISPATCH_INDIRECT_BYTES
.allocate_download:
    mov r8d, VK_MEMORY_PROPERTY_HOST_CACHED_BIT
    call vkt_create_buffer
    test eax, eax
    jnz .cleanup

    mov rdi, rbx
    call create_commands
    test eax, eax
    jnz .cleanup
    mov [rbx + VulkanTransfer.capacity], r12
    mov [rbx + VulkanTransfer.download_capacity], r15
    jmp .return
.cleanup:
    vkt_record_device_lost rbx
    mov r13d, eax
    mov rdi, rbx
    call vkt_destroy_resources
    mov eax, r13d
    jmp .return
.cleanup_owner:
    mov r14d, eax
    mov rdi, r13
    call vkt_destroy_resources
    mov eax, r14d
    jmp .return
.lost:
    mov eax, VK_ERROR_DEVICE_LOST
.return:
    movsxd rax, eax
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret
.too_large:
    mov rax, -ENOSPC
    ret

; rdi = dispositivo físico, rsi = maior faixa requerida. EDX = limite.
check_storage_range:
    push rbx
    sub rsp, VkPhysicalDeviceProperties_size + 8
    mov rbx, rsi
    mov rsi, rsp
    call vkGetPhysicalDeviceProperties wrt ..plt
    mov edx, [rsp + VkPhysicalDeviceProperties.limits + VkPhysicalDeviceLimits.maxStorageBufferRange]
    xor eax, eax
    mov ecx, -ENOSPC
    cmp rbx, rdx
    cmova eax, ecx
    add rsp, VkPhysicalDeviceProperties_size + 8
    pop rbx
    ret

; rdi = contexto em inicialização. eax = VkResult.
; Os recursos adquiridos ficam no contexto para limpeza pelo chamador.
create_commands:
    push rbx
    sub rsp, COMMAND_FRAME_SIZE
    mov rbx, rdi
    vkt_init_info rsp, VkCommandPoolCreateInfo, VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
    mov eax, [rbx + VulkanTransfer.queue_family]
    mov [rsp + VkCommandPoolCreateInfo.queueFamilyIndex], eax
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, rsp
    xor edx, edx
    lea rcx, [rsp + COMMAND_RESULT]
    call vkCreateCommandPool wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + COMMAND_RESULT]
    mov [rbx + VulkanTransfer.command_pool], rax

    vkt_init_info rsp, VkCommandBufferAllocateInfo, VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
    mov rax, [rbx + VulkanTransfer.command_pool]
    mov [rsp + VkCommandBufferAllocateInfo.commandPool], rax
    mov dword [rsp + VkCommandBufferAllocateInfo.commandBufferCount], 1
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, rsp
    lea rdx, [rsp + COMMAND_RESULT]
    call vkAllocateCommandBuffers wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + COMMAND_RESULT]
    mov [rbx + VulkanTransfer.command_buffer], rax

    vkt_init_info rsp, VkFenceCreateInfo, VK_STRUCTURE_TYPE_FENCE_CREATE_INFO
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, rsp
    xor edx, edx
    lea rcx, [rsp + COMMAND_RESULT]
    call vkCreateFence wrt ..plt
    test eax, eax
    jnz .return
    mov rax, [rsp + COMMAND_RESULT]
    mov [rbx + VulkanTransfer.fence], rax
    xor eax, eax
.return:
    add rsp, COMMAND_FRAME_SIZE
    pop rbx
    ret

; rdi = contexto ativo, rsi = origem legível, rdx = comprimento positivo.
; rax = VkResult ou -errno. Copia para o mapa de upload e submete a transferência.
; Exige posse exclusiva. A faixa permanece ocupada até coleta ou destruição.
; A origem pode ser reaproveitada pelo chamador depois do retorno.
vk_transfer_submit:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + VulkanTransfer.capacity], 0
    je .invalid
    vkt_check_device_lost rdi, .lost
    cmp qword [rdi + VulkanTransfer.pending_length], 0
    jne .busy
    test rsi, rsi
    jz .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, [rdi + VulkanTransfer.capacity]
    ja .too_large
    lea rax, [rsi + rdx]
    cmp rax, rsi
    jb .overflow

    push rbx
    push r12
    sub rsp, VkBufferCopy_size
    mov rbx, rdi
    mov r12, rdx
    mov rdi, [rbx + VulkanTransfer.upload + VulkanTransferBuffer.mapped]
    mov rcx, r12
    rep movsb
    mov rdi, rbx
    call vkt_flush_upload
    test eax, eax
    jnz .return

    mov rdi, rbx
    mov esi, VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
    call vkt_begin_commands
    test eax, eax
    jnz .return

    mov qword [rsp + VkBufferCopy.srcOffset], 0
    mov qword [rsp + VkBufferCopy.dstOffset], 0
    mov [rsp + VkBufferCopy.size], r12
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov rsi, [rbx + VulkanTransfer.upload + VulkanTransferBuffer.handle]
    mov rdx, [rbx + VulkanTransfer.download + VulkanTransferBuffer.handle]
    mov ecx, 1
    mov r8, rsp
    call vkCmdCopyBuffer wrt ..plt

    mov rdi, rbx
    mov esi, VK_PIPELINE_STAGE_TRANSFER_BIT
    mov edx, VK_ACCESS_TRANSFER_WRITE_BIT
    call vkt_record_host_read

    mov rdi, rbx
    mov rsi, r12
    xor edx, edx
    call vkt_submit_commands
.return:
    vkt_record_device_lost rbx
    movsxd rax, eax
    add rsp, VkBufferCopy_size
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.lost:
    mov rax, VK_ERROR_DEVICE_LOST
    ret
.busy:
    mov rax, -EBUSY
    ret
.too_large:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; Estas rotinas internas usam um contexto de posse exclusiva.
; rdi = contexto. eax = VkResult. O chamador já preencheu o mapa de upload.
vkt_flush_upload:
    xor esi, esi
; rsi = início alinhado a nonCoherentAtomSize dentro da alocação.
vkt_flush_upload_from:
    push rbx
    sub rsp, 48
    mov rbx, rdi
    vkt_sync_mapping VulkanTransfer.upload, vkFlushMappedMemoryRanges, rsi
    add rsp, 48
    pop rbx
    ret

; rdi = contexto, rsi = buffer mapeado, rdx = tamanho a partir de zero.
; O tamanho é múltiplo de nonCoherentAtomSize ou VK_WHOLE_SIZE.
vkt_flush_buffer:
    xor ecx, ecx
; Mesma ABI, com RCX para o início alinhado a nonCoherentAtomSize.
vkt_flush_buffer_from:
    lea r9, [flush_buffer_range]
    jmp sync_buffer_range

; Mesma ABI, após a fence que confirma as escritas do dispositivo.
vkt_invalidate_buffer:
    xor ecx, ecx
    lea r9, [invalidate_buffer_range]
sync_buffer_range:
    sub rsp, VkMappedMemoryRange_size
    mov r8, rdi
    vkt_init_info rsp, VkMappedMemoryRange, VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE
    mov rax, [rsi + VulkanTransferBuffer.memory]
    mov [rsp + VkMappedMemoryRange.memory], rax
    mov [rsp + VkMappedMemoryRange.offset], rcx
    mov [rsp + VkMappedMemoryRange.size], rdx
    mov rdi, [r8 + VulkanTransfer.device]
    mov esi, 1
    mov rdx, rsp
    call r9
    add rsp, VkMappedMemoryRange_size
    ret
flush_buffer_range:
    jmp vkFlushMappedMemoryRanges wrt ..plt
invalidate_buffer_range:
    jmp vkInvalidateMappedMemoryRanges wrt ..plt

; rdi = contexto sem trabalho pendente, esi = flags de gravação. eax = VkResult.
vkt_begin_commands:
    push rbx
    sub rsp, VkCommandBufferBeginInfo_size + 16
    mov rbx, rdi
    mov [rsp + VkCommandBufferBeginInfo_size], esi
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, [rbx + VulkanTransfer.command_pool]
    xor edx, edx
    call vkResetCommandPool wrt ..plt
    test eax, eax
    jnz .return
    vkt_init_info rsp, VkCommandBufferBeginInfo, VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
    mov eax, [rsp + VkCommandBufferBeginInfo_size]
    mov [rsp + VkCommandBufferBeginInfo.flags], eax
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov rsi, rsp
    call vkBeginCommandBuffer wrt ..plt
.return:
    add rsp, VkCommandBufferBeginInfo_size + 16
    pop rbx
    ret

; rdi = contexto gravando, esi = estágio produtor, edx = acesso de escrita.
; Registra uma dependência de memória para a leitura pelo host.
vkt_record_host_read:
    mov ecx, VK_PIPELINE_STAGE_HOST_BIT
    mov r8d, VK_ACCESS_HOST_READ_BIT
; rdi = contexto, esi/edx = estágio/acesso de origem,
; ecx/r8d = estágio/acesso de destino.
vkt_record_memory_barrier:
    sub rsp, 32 + VkMemoryBarrier_size
    mov qword [rsp], 0
    mov qword [rsp + 8], 0
    mov qword [rsp + 16], 0
    mov qword [rsp + 24], 0
    lea r9, [rsp + 32]
    mov qword [r9], VK_STRUCTURE_TYPE_MEMORY_BARRIER
    mov qword [r9 + 8], 0
    mov [r9 + VkMemoryBarrier.srcAccessMask], edx
    mov [r9 + VkMemoryBarrier.dstAccessMask], r8d
    mov rdi, [rdi + VulkanTransfer.command_buffer]
    mov edx, ecx
    xor ecx, ecx
    mov r8d, 1
    call vkCmdPipelineBarrier wrt ..plt
    add rsp, 32 + VkMemoryBarrier_size
    ret

; rdi = contexto, rsi = bytes de resultado, edx = 1 se a gravação já foi
; concluída ou zero para finalizá-la. eax = VkResult. Publica a faixa
; pendente somente após submeter a gravação.
vkt_submit_commands:
    push rbx
    push r12
    sub rsp, VkSubmitInfo_size
    mov rbx, rdi
    mov r12, rsi
    test edx, edx
    jnz .queue
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    call vkEndCommandBuffer wrt ..plt
    test eax, eax
    jnz .return
.queue:
    mov rdi, [rbx + VulkanTransfer.device]
    mov esi, 1
    lea rdx, [rbx + VulkanTransfer.fence]
    call vkResetFences wrt ..plt
    test eax, eax
    jnz .return
    vkt_init_info rsp, VkSubmitInfo, VK_STRUCTURE_TYPE_SUBMIT_INFO
    mov dword [rsp + VkSubmitInfo.commandBufferCount], 1
    lea rax, [rbx + VulkanTransfer.command_buffer]
    mov [rsp + VkSubmitInfo.pCommandBuffers], rax
    mov rdi, [rbx + VulkanTransfer.queue]
    mov esi, 1
    mov rdx, rsp
    mov rcx, [rbx + VulkanTransfer.fence]
    call vkQueueSubmit wrt ..plt
    test eax, eax
    jnz .return
    mov [rbx + VulkanTransfer.pending_length], r12
.return:
    add rsp, VkSubmitInfo_size
    pop r12
    pop rbx
    ret

; rdi = contexto com submissão pendente, rsi = timeout. Confirma a
; fence sem ler nenhum buffer. Em falha mantém a faixa em voo.
vkt_wait_submission:
    push rbx
    mov rbx, rdi
    call wait_for_fence
    vkt_record_device_lost rbx
    test eax, eax
    jnz .return
    mov qword [rbx + VulkanTransfer.pending_length], 0
.return:
    movsxd rax, eax
    pop rbx
    ret

; rdi = contexto, rsi = timeout.
wait_for_fence:
    mov r8, rsi
    lea rdx, [rdi + VulkanTransfer.fence]
    mov rdi, [rdi + VulkanTransfer.device]
    mov esi, 1
    mov ecx, 1
    jmp vkWaitForFences wrt ..plt

; rdi = contexto, rsi = destino gravável, rdx = capacidade do destino,
; rcx = timeout em ns. rax = VkResult ou -errno. Exige posse exclusiva.
; Copia a saída e libera a faixa somente depois da fence e da invalidação.
vk_transfer_collect:
    xor r8d, r8d
    jmp collect_impl

; Mesma ABI para resultado FP32. Uma saída não finita libera a faixa
; já concluída, preserva o destino do chamador e retorna -ERANGE.
vkt_collect_f32:
    test sil, 3
    jnz collect_impl.invalid
    mov r8d, 1
collect_impl:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + VulkanTransfer.download_capacity], 0
    je .invalid
    vkt_check_device_lost rdi, .lost
    mov rax, [rdi + VulkanTransfer.pending_length]
    test rax, rax
    jz .missing
    test rsi, rsi
    jz .invalid
    cmp rdx, rax
    jb .too_small
    add rax, rsi
    jc .overflow

    push rbx
    push r12
    sub rsp, VkMappedMemoryRange_size + 16
    mov rbx, rdi
    mov r12, rsi
    mov [rsp + VkMappedMemoryRange_size], r8d
    mov rdi, rbx
    mov rsi, rcx
    call wait_for_fence
    test eax, eax
    jnz .return
    vkt_sync_mapping VulkanTransfer.download, vkInvalidateMappedMemoryRanges
    test eax, eax
    jnz .return

    mov rsi, [rbx + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    mov rcx, [rbx + VulkanTransfer.pending_length]
    cmp dword [rsp + VkMappedMemoryRange_size], 0
    je .publish
    xor edx, edx
.check_finite:
    mov eax, [rsi + rdx]
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    add rdx, 4
    cmp rdx, rcx
    jb .check_finite
.publish:
    mov rdi, r12
    rep movsb
    mov qword [rbx + VulkanTransfer.pending_length], 0
    xor eax, eax
    jmp .return
.nonfinite:
    mov qword [rbx + VulkanTransfer.pending_length], 0
    mov eax, -ERANGE
.return:
    vkt_record_device_lost rbx
    movsxd rax, eax
    add rsp, VkMappedMemoryRange_size + 16
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.lost:
    mov rax, VK_ERROR_DEVICE_LOST
    ret
.missing:
    mov rax, -ENOENT
    ret
.too_small:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = contexto. rax = VkResult ou -EINVAL. Exige posse exclusiva.
; Aguarda operações pendentes antes de destruir e aceita contexto zerado.
; Em perda do dispositivo, usa a garantia de liberação prevista pelo Vulkan.
vk_transfer_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    mov rbx, rdi
    call vkt_wait_idle
    test eax, eax
    jnz .return
    mov rdi, rbx
    call vkt_destroy_resources
    xor eax, eax
.return:
    movsxd rax, eax
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = contexto. eax = VkResult. VK_ERROR_DEVICE_LOST permite liberar.
vkt_wait_idle:
    cmp qword [rdi + VulkanTransfer.pending_length], 0
    jne .wait
    cmp dword [rdi + VulkanTransfer.device_lost], 0
    je .idle
.wait:
    mov rdi, [rdi + VulkanTransfer.device]
    sub rsp, 8
    call vkDeviceWaitIdle wrt ..plt
    add rsp, 8
    cmp eax, VK_ERROR_DEVICE_LOST
    jne .return
.idle:
    xor eax, eax
.return:
    ret

; rdi = contexto de posse exclusiva, com fila ociosa ou sem submissões.
; Libera os recursos adquiridos em ordem de dependência e zera o descritor.
vkt_destroy_resources:
    push rbx
    mov rbx, rdi
    cmp qword [rbx + VulkanTransfer.device], 0
    je .instance
    mov rsi, [rbx + VulkanTransfer.fence]
    test rsi, rsi
    jz .pool
    mov rdi, [rbx + VulkanTransfer.device]
    xor edx, edx
    call vkDestroyFence wrt ..plt
.pool:
    mov rsi, [rbx + VulkanTransfer.command_pool]
    test rsi, rsi
    jz .buffers
    mov rdi, [rbx + VulkanTransfer.device]
    xor edx, edx
    call vkDestroyCommandPool wrt ..plt
.buffers:
    lea rsi, [rbx + VulkanTransfer.download]
    mov rdi, [rbx + VulkanTransfer.device]
    call vkt_destroy_buffer
    lea rsi, [rbx + VulkanTransfer.upload]
    mov rdi, [rbx + VulkanTransfer.device]
    call vkt_destroy_buffer
    cmp qword [rbx + VulkanTransfer.shared_device], 0
    jne .clear
    mov rdi, [rbx + VulkanTransfer.device]
    xor esi, esi
    call vkDestroyDevice wrt ..plt
.instance:
    mov rdi, [rbx + VulkanTransfer.instance]
    test rdi, rdi
    jz .clear
    xor esi, esi
    call vkDestroyInstance wrt ..plt
.clear:
    mov rdi, rbx
    mov ecx, VulkanTransfer_size / 8
    xor eax, eax
    rep stosq
    pop rbx
    ret

; rdi = VkDevice, rsi = buffer ocioso. Libera mapa, handle e memória.
vkt_destroy_buffer:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    cmp qword [r12 + VulkanTransferBuffer.mapped], 0
    je .buffer
    mov rdi, rbx
    mov rsi, [r12 + VulkanTransferBuffer.memory]
    call vkUnmapMemory wrt ..plt
.buffer:
    mov rsi, [r12 + VulkanTransferBuffer.handle]
    test rsi, rsi
    jz .memory
    mov rdi, rbx
    xor edx, edx
    call vkDestroyBuffer wrt ..plt
.memory:
    mov rsi, [r12 + VulkanTransferBuffer.memory]
    test rsi, rsi
    jz .return
    mov rdi, rbx
    xor edx, edx
    call vkFreeMemory wrt ..plt
.return:
    add rsp, 8
    pop r12
    pop rbx
    ret

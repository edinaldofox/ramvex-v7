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
global vk_transfer_init:function, vk_transfer_submit:function
global vk_transfer_collect:function, vk_transfer_destroy:function

COMMAND_RESULT equ VkCommandBufferAllocateInfo_size
COMMAND_FRAME_SIZE equ COMMAND_RESULT + 16

section .rodata
align 8
host_read_barrier:
    dd VK_STRUCTURE_TYPE_MEMORY_BARRIER, 0
    dq 0
    dd VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT

section .text

; Usa o espaço de chamadas em rsp. Os buffers têm mapas integrais distintos,
; o que permite usar offset zero e VK_WHOLE_SIZE também em memória não coerente.
%macro vkt_sync_mapping 2
    vkt_init_info rsp, VkMappedMemoryRange, VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE
    mov rax, [rbx + %1 + VulkanTransferBuffer.memory]
    mov [rsp + VkMappedMemoryRange.memory], rax
    mov qword [rsp + VkMappedMemoryRange.size], VK_WHOLE_SIZE
    mov rdi, [rbx + VulkanTransfer.device]
    mov esi, 1
    mov rdx, rsp
    call %2 wrt ..plt
%endmacro

; rdi = contexto VulkanTransfer zerado, rsi = capacidade positiva em bytes.
; rax = VkResult ou -errno. Adquire dispositivo, buffers, comandos e fence.
; O chamador detém posse exclusiva; os registradores SysV não voláteis são preservados.
vk_transfer_init:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    test rsi, rsi
    jz .invalid
    cmp qword [rdi + VulkanTransfer.capacity], 0
    jne .busy
    cmp rsi, VKT_MAX_CAPACITY
    ja .too_large

    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    call vkt_open_device
    test eax, eax
    jnz .cleanup

    mov rdi, rbx
    lea rsi, [rbx + VulkanTransfer.upload]
    mov rdx, r12
    mov ecx, VK_BUFFER_USAGE_TRANSFER_SRC_BIT
    call vkt_create_buffer
    test eax, eax
    jnz .cleanup

    mov rdi, rbx
    lea rsi, [rbx + VulkanTransfer.download]
    mov rdx, r12
    mov ecx, VK_BUFFER_USAGE_TRANSFER_DST_BIT
    call vkt_create_buffer
    test eax, eax
    jnz .cleanup

    mov rdi, rbx
    call create_commands
    test eax, eax
    jnz .cleanup
    mov [rbx + VulkanTransfer.capacity], r12
    jmp .return
.cleanup:
    mov r13d, eax
    mov rdi, rbx
    call destroy_resources
    mov eax, r13d
.return:
    movsxd rax, eax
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
    cmp dword [rdi + VulkanTransfer.device_lost], 0
    jne .lost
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
    sub rsp, VkSubmitInfo_size
    mov rbx, rdi
    mov r12, rdx
    mov rdi, [rbx + VulkanTransfer.upload + VulkanTransferBuffer.mapped]
    mov rcx, r12
    rep movsb
    vkt_sync_mapping VulkanTransfer.upload, vkFlushMappedMemoryRanges
    test eax, eax
    jnz .return

    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, [rbx + VulkanTransfer.command_pool]
    xor edx, edx
    call vkResetCommandPool wrt ..plt
    test eax, eax
    jnz .return

    vkt_init_info rsp, VkCommandBufferBeginInfo, VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
    mov dword [rsp + VkCommandBufferBeginInfo.flags], VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov rsi, rsp
    call vkBeginCommandBuffer wrt ..plt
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

    ; A barreira torna as escritas da cópia visíveis à leitura da CPU.
    mov qword [rsp], 0
    mov qword [rsp + 8], 0
    mov qword [rsp + 16], 0
    mov qword [rsp + 24], 0
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov esi, VK_PIPELINE_STAGE_TRANSFER_BIT
    mov edx, VK_PIPELINE_STAGE_HOST_BIT
    xor ecx, ecx
    mov r8d, 1
    lea r9, [host_read_barrier]
    call vkCmdPipelineBarrier wrt ..plt

    mov rdi, [rbx + VulkanTransfer.command_buffer]
    call vkEndCommandBuffer wrt ..plt
    test eax, eax
    jnz .return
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
    cmp eax, VK_ERROR_DEVICE_LOST
    jne .restore
    mov dword [rbx + VulkanTransfer.device_lost], 1
.restore:
    movsxd rax, eax
    add rsp, VkSubmitInfo_size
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

; rdi = contexto, rsi = destino gravável, rdx = capacidade do destino,
; rcx = timeout em ns. rax = VkResult ou -errno. Exige posse exclusiva.
; Copia a saída e libera a faixa somente depois da fence e da invalidação.
vk_transfer_collect:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + VulkanTransfer.capacity], 0
    je .invalid
    cmp dword [rdi + VulkanTransfer.device_lost], 0
    jne .lost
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
    sub rsp, VkMappedMemoryRange_size
    mov rbx, rdi
    mov r12, rsi
    mov r8, rcx
    mov rdi, [rbx + VulkanTransfer.device]
    mov esi, 1
    lea rdx, [rbx + VulkanTransfer.fence]
    mov ecx, 1
    call vkWaitForFences wrt ..plt
    test eax, eax
    jnz .return
    vkt_sync_mapping VulkanTransfer.download, vkInvalidateMappedMemoryRanges
    test eax, eax
    jnz .return

    mov rdi, r12
    mov rsi, [rbx + VulkanTransfer.download + VulkanTransferBuffer.mapped]
    mov rcx, [rbx + VulkanTransfer.pending_length]
    rep movsb
    mov qword [rbx + VulkanTransfer.pending_length], 0
.return:
    cmp eax, VK_ERROR_DEVICE_LOST
    jne .restore
    mov dword [rbx + VulkanTransfer.device_lost], 1
.restore:
    movsxd rax, eax
    add rsp, VkMappedMemoryRange_size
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
    cmp qword [rbx + VulkanTransfer.pending_length], 0
    jne .wait
    cmp dword [rbx + VulkanTransfer.device_lost], 0
    je .cleanup
.wait:
    mov rdi, [rbx + VulkanTransfer.device]
    call vkDeviceWaitIdle wrt ..plt
    test eax, eax
    jz .cleanup
    cmp eax, VK_ERROR_DEVICE_LOST
    jne .return
.cleanup:
    mov rdi, rbx
    call destroy_resources
    xor eax, eax
.return:
    movsxd rax, eax
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = contexto de posse exclusiva, com fila ociosa ou sem submissões.
; Libera os recursos adquiridos em ordem de dependência e zera o descritor.
destroy_resources:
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
    call destroy_buffer
    lea rsi, [rbx + VulkanTransfer.upload]
    mov rdi, [rbx + VulkanTransfer.device]
    call destroy_buffer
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
destroy_buffer:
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

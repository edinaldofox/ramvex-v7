bits 64
default rel

%include "linux.inc"
%include "qwen3.inc"
%include "qwen3_gpu.inc"

extern arena_init, arena_alloc, arena_destroy
extern vkt_create_buffer, vkt_destroy_buffer, vkm_alloc_cache_set
global qwen3_gpu_cache_plan:function, qwen3_gpu_cache_load:function
global qwen3_gpu_cache_location:function, qwen3_gpu_cache_destroy:function

section .text

; rdi = sessão com modelo, capacidade e limites Vulkan disponíveis.
; Agrupa camadas completas sempre que uma camada cabe inteira. Para
; camadas maiores, divide cada uma em faixas de posições contíguas.
qwen3_gpu_cache_plan:
    mov rsi, [rdi + Qwen3Gpu.model]
    mov r8, [rsi + Qwen3Model.kv_width]
    imul r8, 8
    jo .overflow
    test r8, r8
    jz .full
    mov eax, [rdi + VulkanMatvec.storage_range]
    xor edx, edx
    div r8
    test eax, eax
    jz .full
    mov r9d, [rdi + Qwen3Gpu.capacity]
    cmp eax, r9d
    cmova eax, r9d
    mov [rdi + Qwen3Gpu.kv_page_positions], eax
    mov ecx, eax
    lea eax, [r9 - 1]
    xor edx, edx
    div ecx
    inc eax
    mov [rdi + Qwen3Gpu.kv_pages], eax
    mov ecx, [rsi + Qwen3Model.depth]
    cmp eax, 1
    je .group_layers
    mov dword [rdi + Qwen3Gpu.kv_group_layers], 1
    mul ecx
    test edx, edx
    jnz .full
    jmp .count
.group_layers:
    imul r8, r9
    mov eax, [rdi + VulkanMatvec.storage_range]
    xor edx, edx
    div r8
    cmp eax, ecx
    cmova eax, ecx
    mov [rdi + Qwen3Gpu.kv_group_layers], eax
    mov r8d, eax
    lea eax, [rcx - 1]
    xor edx, edx
    div r8d
    inc eax
.count:
    mov [rdi + Qwen3Gpu.kv_count], eax
    xor eax, eax
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret
.full:
    mov rax, -ENOSPC
    ret

; rdi = sessão com o plano do cache e o pool de descritores.
; Cada buffer guarda K e V em regiões contíguas por camada.
qwen3_gpu_cache_load:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, VkDescriptorBufferInfo_size + 8
    mov rbx, rdi
    mov eax, [rbx + Qwen3Gpu.kv_count]
    imul r14, rax, Qwen3GpuCache_size
    lea rdi, [rbx + Qwen3Gpu.kv_arena]
    mov rsi, r14
    call arena_init
    test rax, rax
    jnz .return
    lea rdi, [rbx + Qwen3Gpu.kv_arena]
    mov rsi, r14
    mov edx, 8
    call arena_alloc
    test rax, rax
    js .return
    mov [rbx + Qwen3Gpu.kv_groups], rax
    mov r12, rax
    mov rax, [rbx + Qwen3Gpu.model]
    mov r13d, [rax + Qwen3Model.depth]
    mov r14d, [rbx + Qwen3Gpu.capacity]
    mov qword [rsp + VkDescriptorBufferInfo.offset], 0
.next:
    mov r15d, [rbx + Qwen3Gpu.kv_group_layers]
    cmp r15d, r13d
    cmova r15d, r13d
    mov eax, [rbx + Qwen3Gpu.kv_page_positions]
    cmp eax, r14d
    cmova eax, r14d
    mov [r12 + Qwen3GpuCache.positions], eax
    mov rcx, [rbx + Qwen3Gpu.model]
    imul eax, [rcx + Qwen3Model.kv_width]
    mov [r12 + Qwen3GpuCache.value_words], eax
    imul rax, r15
    lea rdx, [rax * 8]
    mov [rsp + VkDescriptorBufferInfo.range], rdx
    mov rdi, rbx
    lea rsi, [r12 + Qwen3GpuCache.buffer]
    mov ecx, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT
    xor r8d, r8d
    call vkt_create_buffer
    test eax, eax
    jnz .return
    mov rax, [r12 + Qwen3GpuCache.buffer + VulkanTransferBuffer.handle]
    mov [rsp + VkDescriptorBufferInfo.buffer], rax
    mov rdi, rbx
    mov rsi, rsp
    lea rdx, [r12 + Qwen3GpuCache.descriptor]
    call vkm_alloc_cache_set
    test eax, eax
    jnz .return
    sub r14d, [r12 + Qwen3GpuCache.positions]
    lea r12, [r12 + Qwen3GpuCache_size]
    jnz .next
    mov r14d, [rbx + Qwen3Gpu.capacity]
    sub r13d, r15d
    jnz .next
.return:
    movsxd rax, eax
    add rsp, VkDescriptorBufferInfo_size + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = sessão ativa, esi = camada, edx = índice da faixa na camada.
; Retorna o registro da faixa em RAX e a base de K em palavras em EDX.
qwen3_gpu_cache_location:
    mov eax, [rdi + Qwen3Gpu.kv_pages]
    cmp eax, 1
    je .layers
    imul eax, esi
    add eax, edx
    xor edx, edx
    imul rax, Qwen3GpuCache_size
    add rax, [rdi + Qwen3Gpu.kv_groups]
    ret
.layers:
    mov eax, esi
    xor edx, edx
    div dword [rdi + Qwen3Gpu.kv_group_layers]
    imul rax, Qwen3GpuCache_size
    add rax, [rdi + Qwen3Gpu.kv_groups]
    imul edx, [rax + Qwen3GpuCache.value_words]
    add edx, edx
    ret

; rdi = sessão sem trabalho em voo. Aceita alocação parcial.
qwen3_gpu_cache_destroy:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, [rbx + Qwen3Gpu.kv_groups]
    test r12, r12
    jz .arena
    mov r13d, [rbx + Qwen3Gpu.kv_count]
.free:
    mov rdi, [rbx + VulkanTransfer.device]
    lea rsi, [r12 + Qwen3GpuCache.buffer]
    call vkt_destroy_buffer
    add r12, Qwen3GpuCache_size
    dec r13d
    jnz .free
.arena:
    mov qword [rbx + Qwen3Gpu.kv_groups], 0
    mov dword [rbx + Qwen3Gpu.kv_count], 0
    lea rdi, [rbx + Qwen3Gpu.kv_arena]
    call arena_destroy
    pop r13
    pop r12
    pop rbx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits

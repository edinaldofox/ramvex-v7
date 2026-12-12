bits 64
default rel

%include "linux.inc"
%include "qwen3.inc"
%include "qwen3_gpu.inc"

extern arena_init, arena_alloc, arena_destroy
extern gguf_read_tensor
extern vkt_create_buffer, vkt_flush_buffer, vkt_destroy_buffer
extern vkm_create_storage_pool, vkm_alloc_storage_pair

global qwen3_gpu_weights_load:function, qwen3_gpu_weights_destroy:function

struc WeightPlan
 .tensor: resb GgufTensor_size
 .limit: resq 1
 .range_bytes: resq 1
 .count: resd 1
 .max_count: resd 1
endstruc

section .text

; rdi = sessão Vulkan inicializada com o buffer de trabalho. Conta e
; materializa as faixas antes de alocar memória Vulkan para os pesos.
qwen3_gpu_weights_load:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov edx, [rbx + VulkanMatvec.allocation_limit]
    sub edx, [rbx + Qwen3Gpu.kv_count]
    jc .full
    cmp edx, 2
    jb .full
    dec edx                          ; uma alocação pertence ao trabalho
    mov eax, 0x7fffffff               ; o pool usa dois descritores por faixa
    cmp edx, eax
    cmova edx, eax
    xor esi, esi
    call plan_weights
    test eax, eax
    js .return
    mov r12d, eax
    imul r13, r12, Qwen3GpuWeights_size
    lea rdi, [rbx + Qwen3Gpu.weight_arena]
    mov rsi, r13
    call arena_init
    test rax, rax
    jnz .return
    lea rdi, [rbx + Qwen3Gpu.weight_arena]
    mov rsi, r13
    mov edx, 8
    call arena_alloc
    test rax, rax
    js .return
    mov [rbx + Qwen3Gpu.weights], rax
    mov rdi, rbx
    mov rsi, rax
    mov edx, r12d
    call plan_weights
    test eax, eax
    js .return
    cmp eax, r12d
    jne .invalid
    mov [rbx + Qwen3Gpu.weight_count], eax
    mov ecx, [rbx + Qwen3Gpu.kv_count]
    lea rdx, [rcx + rax * 2]
    mov esi, 0xffffffff
    cmp rdx, rsi
    ja .full
    lea esi, [rax + rcx]
    mov rdi, rbx
    call vkm_create_storage_pool
    test eax, eax
    jnz .return
    mov rdi, rbx
    call upload_weights
.return:
    pop r13
    pop r12
    pop rbx
    ret
.full:
    mov eax, -ENOSPC
    jmp .return
.invalid:
    mov eax, -EINVAL
    jmp .return

; rdi = sessão, rsi = destino opcional, edx = limite de faixas.
; Tensores GGUF inteiros compartilham uma faixa quando couberem. Cada fatia
; de uma matriz grande tem sua própria faixa, começando na primeira linha
; local. Isso preserva o alinhamento relativo mesmo com pitch de 2 mod 4.
plan_weights:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, WeightPlan_size + 8
    mov rbp, rsp
    mov rbx, rdi
    mov r12, rsi
    mov [rbp + WeightPlan.max_count], edx
    mov dword [rbp + WeightPlan.count], 0
    mov rax, [rbx + Qwen3Gpu.model]
    mov r15, [rax + Qwen3Model.file + GgufFile.tensor_count]
    mov rsi, [rax + Qwen3Model.file + GgufFile.base]
    mov r13, rsi
    add r13, [rax + Qwen3Model.file + GgufFile.data_offset]
    add rsi, [rax + Qwen3Model.file + GgufFile.info_offset]
    xor r14d, r14d
    mov eax, [rbx + VulkanMatvec.storage_range]
    and eax, -4
    mov [rbp + WeightPlan.limit], rax
.next_tensor:
    lea rdi, [rbp + WeightPlan.tensor]
    mov rdx, r13
    call gguf_read_tensor
    test eax, eax
    jnz .return
    mov rcx, [rbp + WeightPlan.tensor + GgufTensor.length]
    mov r9, [rbp + WeightPlan.tensor + GgufTensor.file_offset]
    add r9, r13
    cmp rcx, [rbp + WeightPlan.limit]
    ja .split
    test r14, r14
    jz .new_range
    mov r8, r9
    sub r8, r14
    add r8, rcx
    cmp r8, [rbp + WeightPlan.limit]
    jbe .extend
    call .save_range
    test eax, eax
    jnz .return
.new_range:
    mov r14, r9
    mov r8, rcx
.extend:
    mov [rbp + WeightPlan.range_bytes], r8
.advance:
    dec r15
    jnz .next_tensor
    call .save_range
    test eax, eax
    jnz .return
    mov eax, [rbp + WeightPlan.count]
    jmp .return
.split:
    ; Comprimento e número de linhas vieram do mesmo tensor validado.
    cmp dword [rbp + WeightPlan.tensor + GgufTensor.rank], 2
    jne .full
    mov rax, rcx
    xor edx, edx
    div qword [rbp + WeightPlan.tensor + GgufTensor.dims + 8]
    mov r8, rax
    mov rax, [rbp + WeightPlan.limit]
    xor edx, edx
    div r8
    test rax, rax
    jz .full
    imul r8, rax                     ; maior faixa com linhas completas
    call .save_range
    test eax, eax
    jnz .return
.slice:
    mov r14, r9
    mov rdi, rcx
    cmp rdi, r8
    cmova rdi, r8
    mov [rbp + WeightPlan.range_bytes], rdi
    call .save_range
    test eax, eax
    jnz .return
    add r9, rdi
    sub rcx, rdi
    jnz .slice
    jmp .advance
.full:
    mov eax, -ENOSPC
.return:
    movsxd rax, eax
    add rsp, WeightPlan_size + 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

.save_range:
    xor eax, eax
    test r14, r14
    jz .saved
    mov edx, [rbp + WeightPlan.count]
    cmp edx, [rbp + WeightPlan.max_count]
    jae .full_range_table
    inc dword [rbp + WeightPlan.count]
    test r12, r12
    jz .clear_range
    mov rdx, [rbp + WeightPlan.range_bytes]
    mov [r12 + Qwen3GpuWeights.source], r14
    mov [r12 + Qwen3GpuWeights.bytes], rdx
    add r12, Qwen3GpuWeights_size
.clear_range:
    xor r14d, r14d
.saved:
    ret
.full_range_table:
    mov eax, -ENOSPC
    ret

upload_weights:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 2 * VkDescriptorBufferInfo_size
    mov rbx, rdi
    mov r12, [rbx + Qwen3Gpu.weights]
    mov r13d, [rbx + Qwen3Gpu.weight_count]
    mov qword [rsp + VkDescriptorBufferInfo.offset], 0
    mov qword [rsp + VkDescriptorBufferInfo_size + VkDescriptorBufferInfo.offset], 0
    mov rax, [rbx + VulkanTransfer.download + VulkanTransferBuffer.handle]
    mov [rsp + VkDescriptorBufferInfo_size + VkDescriptorBufferInfo.buffer], rax
    mov rax, [rbx + VulkanTransfer.download_capacity]
    mov [rsp + VkDescriptorBufferInfo_size + VkDescriptorBufferInfo.range], rax
.next_range:
    mov r14, [r12 + Qwen3GpuWeights.bytes]
    lea r15, [r14 + 3]
    and r15, -4
    mov rdi, rbx
    lea rsi, [r12 + Qwen3GpuWeights.buffer]
    mov rdx, r15
    mov ecx, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT
    xor r8d, r8d
    call vkt_create_buffer
    test eax, eax
    jnz .return
    mov rdi, [r12 + Qwen3GpuWeights.buffer + VulkanTransferBuffer.mapped]
    mov rsi, [r12 + Qwen3GpuWeights.source]
    mov rcx, r14
    rep movsb
    mov rcx, r15
    sub rcx, r14
    xor eax, eax
    rep stosb
    mov rdi, rbx
    lea rsi, [r12 + Qwen3GpuWeights.buffer]
    mov rdx, VK_WHOLE_SIZE
    call vkt_flush_buffer
    test eax, eax
    jnz .return
    mov rax, [r12 + Qwen3GpuWeights.buffer + VulkanTransferBuffer.handle]
    mov [rsp + VkDescriptorBufferInfo.buffer], rax
    mov [rsp + VkDescriptorBufferInfo.range], r15
    mov rdi, rbx
    mov rsi, rsp
    lea rdx, [r12 + Qwen3GpuWeights.descriptor]
    call vkm_alloc_storage_pair
    test eax, eax
    jnz .return
    add r12, Qwen3GpuWeights_size
    dec r13d
    jnz .next_range
.return:
    add rsp, 2 * VkDescriptorBufferInfo_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = sessão sem trabalho em voo. Aceita alocação parcial.
qwen3_gpu_weights_destroy:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, [rbx + Qwen3Gpu.weights]
    mov r13d, [rbx + Qwen3Gpu.weight_count]
    test r13d, r13d
    jz .arena
.next:
    mov rdi, [rbx + VulkanTransfer.device]
    lea rsi, [r12 + Qwen3GpuWeights.buffer]
    call vkt_destroy_buffer
    add r12, Qwen3GpuWeights_size
    dec r13d
    jnz .next
.arena:
    mov qword [rbx + Qwen3Gpu.weights], 0
    mov dword [rbx + Qwen3Gpu.weight_count], 0
    lea rdi, [rbx + Qwen3Gpu.weight_arena]
    call arena_destroy
    pop r13
    pop r12
    pop rbx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits

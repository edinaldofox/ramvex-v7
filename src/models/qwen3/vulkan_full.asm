bits 64
default rel

%include "linux.inc"
%include "qwen3.inc"
%include "qwen3_gpu.inc"

extern vkm_init_program_on_device, vkm_destroy_idle
extern vkt_flush_buffer, vkt_wait_idle
extern vkt_submit_commands, vkt_record_host_read, vk_transfer_collect
extern vkCmdBindPipeline, vkCmdBindDescriptorSets, vkCmdPushConstants
extern vkCmdDispatch, vkCmdPipelineBarrier, vkEndCommandBuffer
extern vkAllocateCommandBuffers, vkBeginCommandBuffer
extern qwen3_gpu_weights_load, qwen3_gpu_weights_destroy
extern qwen3_gpu_cache_plan, qwen3_gpu_cache_load, qwen3_gpu_cache_location, qwen3_gpu_cache_destroy

global qwen3_gpu_init:function, qwen3_gpu_step:function, qwen3_gpu_destroy:function

struc Qwen3GpuRecord
 .job: resb Qwen3GpuJob_size
 .prefill: resd 1
 .layer: resd 1
 .descriptor: resq 1
 .cache_descriptor: resq 1
 .padding: resq 2
endstruc

struc Qwen3GpuTile
 .pages: resd 1
 .key: resd 1
 .local: resd 1
 .padding: resd 1
endstruc

; Faz a reserva em palavras e confere o limite de bytes do descritor.
%macro reserve_words 1
    mov [rbx + Qwen3Gpu.%1], eax
    add rax, rcx
    jc .overflow
    cmp rax, 0x3fffffff
    ja .full
%endmacro

%macro reserve_vector 2
    mov rcx, [r12 + Qwen3Model.%2]
    reserve_words %1
%endmacro

section .rodata
align 8
program:
    dd 0, QGPU_LANES, 1, 0, 0, 0, Qwen3GpuJob_size, 1
    dq shader_end - shader, shader, main_name
main_name: db "main", 0
align 4
shader: incbin QWEN3_FULL_SPV
shader_end:
align 4
compute_barrier:
    dq VK_STRUCTURE_TYPE_MEMORY_BARRIER, 0
    dd VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT

section .text

; rdi = sessão zerada de posse exclusiva, rsi = modelo GGUF validado e
; emprestado, rdx = capacidade de tokens, ecx = índice Vulkan.
; Carrega os pesos compactados em faixas Vulkan e grava o grafo.
qwen3_gpu_init:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, [rsi + Qwen3Model.context]
    ja .invalid
    cmp qword [rdi + Qwen3Gpu.model], 0
    jne .busy
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14d, ecx
    mov [rbx + Qwen3Gpu.capacity], r13d

    mov eax, QGPU_HEADER / 4
    reserve_vector act, width
    reserve_vector norm, width
    reserve_vector result, width
    reserve_vector query_raw, query_width
    reserve_vector query, query_width
    reserve_vector key_raw, kv_width
    reserve_vector attended, query_width
    reserve_vector gate, hidden
    reserve_vector up, hidden
    reserve_vector logits, vocab
    mov [rbx + Qwen3Gpu.scores], eax
    mov rdx, [r12 + Qwen3Model.heads]
    lea rsi, [rax + rdx]
    cmp rsi, 0x3fffffff
    ja .full
    shl rsi, 2
    mov ecx, QGPU_SCORE_TILE
    cmp rcx, r13
    cmova rcx, r13
    imul rcx, rdx
    add rcx, rax
    lea r9, [rcx * 4]
    mov rax, r13
    mul qword [r12 + Qwen3Model.heads]
    test rdx, rdx
    jnz .prefer_limit
    mov ecx, [rbx + Qwen3Gpu.scores]
    add rax, rcx
    jc .prefer_limit
    cmp rax, 0x3fffffff
    ja .prefer_limit
    lea r15, [rax * 4]
    jmp .allocate
.prefer_limit:
    mov r15, 0x100000000

.allocate:
    mov rdi, rbx
    mov rdx, r15
    cmp r9, rdx
    cmova r9, rdx
    mov ecx, r14d
    lea r8, [program]
    call vkm_init_program_on_device
    test rax, rax
    jnz .return
    mov rax, [rbx + VulkanTransfer.download_capacity]
    shr rax, 2
    mov ecx, [rbx + Qwen3Gpu.scores]
    sub rax, rcx
    xor edx, edx
    div qword [r12 + Qwen3Model.heads]
    mov [rbx + Qwen3Gpu.score_positions], eax

    mov rax, [rbx + VulkanMatvec.atom_mask]
    mov ecx, QGPU_HEADER - 1
    sub rcx, rax
    and rcx, rax
    cmp rcx, [rbx + VulkanTransfer.download_capacity]
    mov rax, VK_WHOLE_SIZE
    cmova rcx, rax
    mov [rbx + Qwen3Gpu.flush_head], rcx

    mov [rbx + Qwen3Gpu.model], r12
    mov rdi, rbx
    call qwen3_gpu_cache_plan
    test eax, eax
    jnz .cleanup
    mov rdi, rbx
    call qwen3_gpu_weights_load
    test eax, eax
    jnz .cleanup
    mov rdi, rbx
    call qwen3_gpu_cache_load
    test eax, eax
    jnz .cleanup
    mov rdi, rbx
    call create_prefill_command
    test eax, eax
    jnz .cleanup
    mov rdi, rbx
    xor esi, esi
    call record_graph
    test eax, eax
    jnz .cleanup
    mov r13, [rbx + VulkanTransfer.command_buffer]
    mov rax, [rbx + Qwen3Gpu.prefill_command]
    mov [rbx + VulkanTransfer.command_buffer], rax
    mov rdi, rbx
    mov esi, 1
    call record_graph
    mov [rbx + VulkanTransfer.command_buffer], r13
    test eax, eax
    jz .return
.cleanup:
    vkt_record_device_lost rbx
    mov r14d, eax
    mov rdi, rbx
    call qwen3_gpu_destroy
    mov eax, r14d
    jmp .return
.overflow:
    mov eax, -EOVERFLOW
    jmp .return
.full:
    mov eax, -ENOSPC
.return:
    movsxd rax, eax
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

; rdi = sessão, rsi = ID de entrada, rdx = endereço opcional do próximo ID.
; O host publica apenas a posição e o ID. O cache confirma a posição após a
; fence e a validação do status e do resultado produzidos pelo shader.
qwen3_gpu_step:
    test rdi, rdi
    jz .invalid
    mov rax, [rdi + Qwen3Gpu.model]
    test rax, rax
    jz .invalid
    cmp rsi, [rax + Qwen3Model.vocab]
    jae .invalid
    mov ecx, [rdi + Qwen3Gpu.confirmed]
    cmp ecx, [rdi + Qwen3Gpu.capacity]
    jae .full
    cmp qword [rdi + VulkanTransfer.pending_length], 0
    jne .busy
    vkt_check_device_lost rdi, .lost
    push rbx
    push r12
    sub rsp, 24
    mov rbx, rdi
    mov r12, rdx
    mov r8d, esi
    lea rsi, [rbx + VulkanTransfer.download]
    mov rax, [rsi + VulkanTransferBuffer.mapped]
    mov [rax + QGPU_READBACK], r8d
    mov [rax + QGPU_READBACK + 4], ecx
    mov rdx, [rbx + Qwen3Gpu.flush_head]
    call vkt_flush_buffer
    test eax, eax
    jnz .return
    mov rax, [rbx + VulkanTransfer.command_buffer]
    mov [rsp + 8], rax
    test r12, r12
    cmovz rax, [rbx + Qwen3Gpu.prefill_command]
    mov [rbx + VulkanTransfer.command_buffer], rax
    mov rdi, rbx
    mov esi, QGPU_READBACK
    mov edx, 1
    call vkt_submit_commands
    mov rcx, [rsp + 8]
    mov [rbx + VulkanTransfer.command_buffer], rcx
    test eax, eax
    jnz .return
    mov rdi, rbx
    mov rsi, rsp
    mov edx, QGPU_READBACK
    mov rcx, QGPU_WAIT_NS
    call vk_transfer_collect
    test eax, eax
    jnz .return
    cmp dword [rsp], 0
    jne .range
    test r12, r12
    jz .confirm
    mov edx, [rsp + 4]
    mov rax, [rbx + Qwen3Gpu.model]
    cmp rdx, [rax + Qwen3Model.vocab]
    jae .range
    mov [r12], rdx
.confirm:
    inc dword [rbx + Qwen3Gpu.confirmed]
    xor eax, eax
    jmp .return
.range:
    mov eax, -ERANGE
.return:
    vkt_record_device_lost rbx
    movsxd rax, eax
    add rsp, 24
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.full:
    mov rax, -ENOSPC
    ret
.busy:
    mov rax, -EBUSY
    ret
.lost:
    mov rax, VK_ERROR_DEVICE_LOST
    ret

; rdi = sessão de posse exclusiva. Aceita sessão zerada e aguarda
; os recursos em voo ao destruir. A origem GGUF pertence ao chamador.
qwen3_gpu_destroy:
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
    call qwen3_gpu_cache_destroy
    test rax, rax
    jnz .return
    mov rdi, rbx
    call qwen3_gpu_weights_destroy
    test rax, rax
    jnz .return
    mov rdi, rbx
    call vkm_destroy_idle
    lea rdi, [rbx + Qwen3Gpu.model]
    mov ecx, (Qwen3Gpu_size - Qwen3Gpu.model) / 8
    rep stosq
.return:
    movsxd rax, eax
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; Segundo comando no mesmo pool. É liberado com o pool do contexto.
create_prefill_command:
    sub rsp, VkCommandBufferAllocateInfo_size + 8
    mov r8, rdi
    vkt_init_info rsp, VkCommandBufferAllocateInfo, VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
    mov rax, [r8 + VulkanTransfer.command_pool]
    mov [rsp + VkCommandBufferAllocateInfo.commandPool], rax
    mov dword [rsp + VkCommandBufferAllocateInfo.commandBufferCount], 1
    mov rdi, [r8 + VulkanTransfer.device]
    mov rsi, rsp
    lea rdx, [r8 + Qwen3Gpu.prefill_command]
    call vkAllocateCommandBuffers wrt ..plt
    add rsp, VkCommandBufferAllocateInfo_size + 8
    ret

; RBX = sessão, R12 = modelo, R13 = camada, R14D e R15D = bases K e V.
; RSP contém os parâmetros do próximo despacho.
%macro job 1
    mov dword [rsp + Qwen3GpuJob.op], %1
%endmacro
%macro from_gpu 2
    mov eax, [rbx + Qwen3Gpu.%2]
    mov [rsp + Qwen3GpuJob.%1], eax
%endmacro
%macro from_model 2
    mov eax, [r12 + Qwen3Model.%2]
    mov [rsp + Qwen3GpuJob.%1], eax
%endmacro
%macro weight_offset 0
    mov rsi, rax
    mov rdi, rbx
    lea rdx, [rsp + Qwen3GpuRecord.descriptor]
    call bind_weight
    test rax, rax
    js .return
    mov [rsp + Qwen3GpuJob.weights], eax
%endmacro
%macro matrix_dispatch 1
    mov rdi, rbx
    lea rsi, [%1]
    mov rdx, rsp
    call record_matrix
    test eax, eax
    jnz .return
%endmacro
%macro dispatch 1-2 1
    mov rdi, rbx
    mov esi, %1
    mov edx, %2
    mov rcx, rsp
    call record_job
    test eax, eax
    jnz .return
%endmacro
%macro page_dispatch 0
    mov rdi, rbx
    mov rsi, rsp
    call record_cache_pages
    test eax, eax
    jnz .return
%endmacro
%macro linear_dispatch 0
    mov eax, [rsp + Qwen3GpuJob.rows]
    add eax, QGPU_LANES - 1
    shr eax, 5
    dispatch eax
%endmacro
%macro project 3
    job QGPU_MATVEC
    from_gpu dst, %1
    from_gpu src, %2
    mov dword [rsp + Qwen3GpuJob.cache_stride], 0
    matrix_dispatch %3
%endmacro
%macro norm 4
    job QGPU_NORM
    from_gpu dst, %1
    from_gpu src, %2
    mov rax, [%3]
    weight_offset
    from_model rows, %4
    from_model arg, epsilon
    mov dword [rsp + Qwen3GpuJob.pitch], 0
    mov dword [rsp + Qwen3GpuJob.cache_stride], 0
    dispatch 1
%endmacro
%macro rope 4-5 0
    job QGPU_NORM
    mov [rsp + Qwen3GpuJob.dst], %1
    from_gpu src, %2
    mov rax, [r13 + Qwen3Layer.%3]
    weight_offset
    from_model rows, head_dim
    from_model arg, epsilon
    mov dword [rsp + Qwen3GpuJob.pitch], 1
    from_model dtype, theta
    %if %5
        from_model cache_stride, kv_width
    %else
        mov dword [rsp + Qwen3GpuJob.cache_stride], 0
    %endif
    dispatch dword [r12 + Qwen3Model.%4]
%endmacro
%macro pointwise 4
    job %1
    from_gpu dst, %2
    from_gpu src, %2
    from_gpu weights, %3
    from_model rows, %4
    linear_dispatch
%endmacro

; rdi = sessão com dispositivo e descritores disponíveis. ESI = 1 para
; omitir logits e calcular apenas K/V na camada final do prefill.
record_graph:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, Qwen3GpuRecord_size
    mov rbx, rdi
    mov r12, [rbx + Qwen3Gpu.model]
    mov [rsp + Qwen3GpuRecord.prefill], esi
    vkt_init_info rsp, VkCommandBufferBeginInfo, VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov rsi, rsp
    call vkBeginCommandBuffer wrt ..plt
    test eax, eax
    jnz .return
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov esi, VK_PIPELINE_BIND_POINT_COMPUTE
    mov rdx, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline]
    call vkCmdBindPipeline wrt ..plt
    mov qword [rsp + Qwen3GpuRecord.descriptor], 0
    mov qword [rsp + Qwen3GpuRecord.cache_descriptor], 0
    mov dword [rsp + Qwen3GpuRecord.layer], 0
    mov rdi, rsp
    mov ecx, Qwen3GpuJob_size / 8
    xor eax, eax
    rep stosq

    ; O pipeline usa os dois conjuntos estaticamente, inclusive no embedding.
    mov rax, [rbx + Qwen3Gpu.kv_groups]
    lea rsi, [rax + Qwen3GpuCache.descriptor]
    lea rdx, [rsp + Qwen3GpuRecord.cache_descriptor]
    mov rdi, rbx
    mov ecx, 1
    call bind_descriptor
    job QGPU_EMBED
    from_gpu dst, act
    matrix_dispatch r12 + Qwen3Model.embedding

    mov r13, [r12 + Qwen3Model.layers]
.layer:
    mov rdi, rbx
    mov esi, [rsp + Qwen3GpuRecord.layer]
    xor edx, edx
    call qwen3_gpu_cache_location
    mov r14d, edx
    mov r15d, [rax + Qwen3GpuCache.value_words]
    add r15d, r14d
    lea rsi, [rax + Qwen3GpuCache.descriptor]
    lea rdx, [rsp + Qwen3GpuRecord.cache_descriptor]
    mov rdi, rbx
    mov ecx, 1
    call bind_descriptor
    norm norm, act, r13 + Qwen3Layer.attn_norm, width
    project key_raw, norm, r13 + Qwen3Layer.key
    cmp dword [rbx + Qwen3Gpu.kv_pages], 1
    jne .append_pages
    job QGPU_MATVEC
    mov [rsp + Qwen3GpuJob.dst], r15d
    from_gpu src, norm
    from_model cache_stride, kv_width
    matrix_dispatch r13 + Qwen3Layer.value
    rope r14d, key_raw, key_norm, kv_heads, 1
    jmp .cache_ready
.append_pages:
    ; As regiões de atenção e consulta bruta estão livres até formar Q.
    project query_raw, norm, r13 + Qwen3Layer.value
    mov edx, [rbx + Qwen3Gpu.attended]
    rope edx, key_raw, key_norm, kv_heads
    job QGPU_CACHE_APPEND
    from_gpu dst, query_raw
    from_gpu src, attended
    from_model rows, kv_width
    page_dispatch
.cache_ready:
    cmp dword [rsp + Qwen3GpuRecord.prefill], 0
    je .query
    mov eax, [rsp + Qwen3GpuRecord.layer]
    inc eax
    cmp rax, [r12 + Qwen3Model.depth]
    je .finish
.query:
    project query_raw, norm, r13 + Qwen3Layer.query
    mov edx, [rbx + Qwen3Gpu.query]
    rope edx, query_raw, query_norm, heads

    job QGPU_SCORES
    from_gpu dst, scores
    from_gpu src, query
    mov [rsp + Qwen3GpuJob.weights], r14d
    from_model rows, head_dim
    from_model arg, groups
    from_gpu pitch, score_positions
    from_model dtype, kv_width
    from_model cache_stride, heads
    mov eax, [rbx + Qwen3Gpu.score_positions]
    cmp eax, [rbx + Qwen3Gpu.capacity]
    jne .stream_attention
    cmp dword [rbx + Qwen3Gpu.kv_pages], 1
    jne .paged_attention
    mov dword [rsp + Qwen3GpuJob.row_base], 0
    from_gpu cache_positions, capacity
    dispatch dword [rbx + Qwen3Gpu.capacity], dword [r12 + Qwen3Model.heads]

    job QGPU_ATTEND
    from_gpu dst, attended
    from_gpu src, scores
    mov [rsp + Qwen3GpuJob.weights], r15d
    dispatch dword [r12 + Qwen3Model.heads]
    jmp .attention_ready
.paged_attention:
    page_dispatch
    job QGPU_SOFTMAX
    from_gpu src, scores
    from_gpu cols, query_raw
    dispatch dword [r12 + Qwen3Model.heads]
    job QGPU_ACCUMULATE
    from_gpu dst, attended
    page_dispatch
    jmp .attention_ready
.stream_attention:
    from_gpu attention_state, query_raw
    mov rdi, rbx
    mov rsi, rsp
    call record_tiles
    test eax, eax
    jnz .return
.attention_ready:
    project result, attended, r13 + Qwen3Layer.attn_out
    pointwise QGPU_RESIDUAL, act, result, width
    norm norm, act, r13 + Qwen3Layer.ffn_norm, width
    project gate, norm, r13 + Qwen3Layer.gate
    project up, norm, r13 + Qwen3Layer.up
    pointwise QGPU_SWIGLU, gate, up, hidden
    project result, gate, r13 + Qwen3Layer.down
    pointwise QGPU_RESIDUAL, act, result, width

    add r13, Qwen3Layer_size
    mov eax, [rsp + Qwen3GpuRecord.layer]
    inc eax
    mov [rsp + Qwen3GpuRecord.layer], eax
    cmp rax, [r12 + Qwen3Model.depth]
    jb .layer

    norm norm, act, r12 + Qwen3Model.out_norm, width
    project logits, norm, r12 + Qwen3Model.output
    job QGPU_ARGMAX
    from_gpu src, logits
    from_model rows, vocab
    dispatch 1

.finish:
    mov rdi, rbx
    mov esi, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
    mov edx, VK_ACCESS_SHADER_WRITE_BIT
    call vkt_record_host_read
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    call vkEndCommandBuffer wrt ..plt
.return:
    add rsp, Qwen3GpuRecord_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = sessão, rsi = gravação. Cada bloco cabe tanto na faixa ligada
; de K/V como na área de pontuações que o próximo bloco reutiliza.
record_tiles:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, Qwen3GpuTile_size
    mov rbx, rdi
    mov r12, rsi
    mov eax, [rbx + Qwen3Gpu.kv_pages]
    mov [rsp + Qwen3GpuTile.pages], eax
    mov esi, [r12 + Qwen3GpuRecord.layer]
    xor edx, edx
    call qwen3_gpu_cache_location
    mov r13, rax
    mov [rsp + Qwen3GpuTile.key], edx
    mov rax, [rbx + Qwen3Gpu.model]
    mov r14d, [rax + Qwen3Model.heads]
    xor r15d, r15d
.page:
    mov rdi, rbx
    lea rsi, [r13 + Qwen3GpuCache.descriptor]
    lea rdx, [r12 + Qwen3GpuRecord.cache_descriptor]
    mov ecx, 1
    call bind_descriptor
    mov dword [rsp + Qwen3GpuTile.local], 0
.tile:
    mov ecx, [rsp + Qwen3GpuTile.local]
    mov esi, [r13 + Qwen3GpuCache.positions]
    sub esi, ecx
    cmp esi, [rbx + Qwen3Gpu.score_positions]
    cmova esi, [rbx + Qwen3Gpu.score_positions]
    mov [r12 + Qwen3GpuJob.cols], ecx
    mov [r12 + Qwen3GpuJob.cache_positions], esi
    mov [r12 + Qwen3GpuJob.row_base], r15d
    mov eax, [rsp + Qwen3GpuTile.key]
    mov [r12 + Qwen3GpuJob.weights], eax
    mov eax, [rbx + Qwen3Gpu.scores]
    mov [r12 + Qwen3GpuJob.dst], eax
    mov eax, [rbx + Qwen3Gpu.query]
    mov [r12 + Qwen3GpuJob.src], eax
    mov dword [r12 + Qwen3GpuJob.op], QGPU_TILE_SCORES
    mov rdi, rbx
    mov edx, r14d
    mov rcx, r12
    call record_job
    test eax, eax
    jnz .return

    mov eax, [r13 + Qwen3GpuCache.value_words]
    add eax, [rsp + Qwen3GpuTile.key]
    mov [r12 + Qwen3GpuJob.weights], eax
    mov eax, [rbx + Qwen3Gpu.attended]
    mov [r12 + Qwen3GpuJob.dst], eax
    mov eax, [rbx + Qwen3Gpu.scores]
    mov [r12 + Qwen3GpuJob.src], eax
    mov dword [r12 + Qwen3GpuJob.op], QGPU_TILE_ATTEND
    mov rdi, rbx
    mov esi, r14d
    mov edx, 1
    mov rcx, r12
    call record_job
    test eax, eax
    jnz .return
    mov edx, [r12 + Qwen3GpuJob.cache_positions]
    add r15d, edx
    add edx, [rsp + Qwen3GpuTile.local]
    mov [rsp + Qwen3GpuTile.local], edx
    cmp edx, [r13 + Qwen3GpuCache.positions]
    jb .tile
    add r13, Qwen3GpuCache_size
    dec dword [rsp + Qwen3GpuTile.pages]
    jnz .page
.return:
    add rsp, Qwen3GpuTile_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = sessão, rsi = gravação. Reenvia o mesmo operador por faixa na
; ordem das posições. O shader ignora as posições posteriores à atual.
record_cache_pages:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13d, [rbx + Qwen3Gpu.kv_pages]
    mov esi, [r12 + Qwen3GpuRecord.layer]
    xor edx, edx
    call qwen3_gpu_cache_location
    mov r14, rax
    xor r15d, r15d
.next:
    mov rdi, rbx
    lea rsi, [r14 + Qwen3GpuCache.descriptor]
    lea rdx, [r12 + Qwen3GpuRecord.cache_descriptor]
    mov ecx, 1
    call bind_descriptor
    mov [r12 + Qwen3GpuJob.row_base], r15d
    mov ecx, [r14 + Qwen3GpuCache.positions]
    mov [r12 + Qwen3GpuJob.cache_positions], ecx
    mov eax, [r12 + Qwen3GpuJob.op]
    cmp eax, QGPU_CACHE_APPEND
    je .append
    mov rdx, [rbx + Qwen3Gpu.model]
    mov esi, [rdx + Qwen3Model.heads]
    cmp eax, QGPU_SCORES
    je .scores
    mov eax, [r14 + Qwen3GpuCache.value_words]
    mov [r12 + Qwen3GpuJob.weights], eax
    jmp .one_axis
.scores:
    mov dword [r12 + Qwen3GpuJob.weights], 0
    mov edx, esi
    mov esi, ecx
    jmp .dispatch
.append:
    mov eax, [r14 + Qwen3GpuCache.value_words]
    mov [r12 + Qwen3GpuJob.cols], eax
    mov esi, [r12 + Qwen3GpuJob.rows]
    add esi, QGPU_LANES - 1
    shr esi, 5
.one_axis:
    mov edx, 1
.dispatch:
    mov rdi, rbx
    mov rcx, r12
    call record_job
    test eax, eax
    jnz .return
    add r15d, [r14 + Qwen3GpuCache.positions]
    add r14, Qwen3GpuCache_size
    dec r13d
    jnz .next
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = sessão, rsi = matriz, rdx = registro com operação, origem e destino.
; Cada despacho usa linhas completas de uma faixa e escreve na fatia da
; ativação correspondente. Embeddings testam o ID na GPU e escrevem no
; mesmo vetor de saída quando a faixa contém esse ID.
record_matrix:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [r12 + GgufWeight.data]
    xor r15d, r15d
    mov eax, [r12 + GgufWeight.cols]
    mov [r13 + Qwen3GpuJob.cols], eax
    mov eax, [r12 + GgufWeight.pitch]
    mov [r13 + Qwen3GpuJob.pitch], eax
    mov eax, [r12 + GgufWeight.dtype]
    mov [r13 + Qwen3GpuJob.dtype], eax
.slice:
    mov rdi, rbx
    mov rsi, r14
    lea rdx, [r13 + Qwen3GpuRecord.descriptor]
    call bind_weight
    test rax, rax
    js .return
    mov [r13 + Qwen3GpuJob.weights], eax
    mov r8d, [r12 + GgufWeight.rows]
    sub r8d, r15d
    mov rcx, [r12 + GgufWeight.pitch]
    imul rcx, r8
    cmp rcx, rdx
    jbe .record
    mov rax, rdx
    xor edx, edx
    div qword [r12 + GgufWeight.pitch]
    test eax, eax
    jz .invalid
    mov r8d, eax
.record:
    mov [r13 + Qwen3GpuJob.rows], r8d
    mov [r13 + Qwen3GpuJob.row_base], r15d
    mov esi, r8d
    cmp dword [r13 + Qwen3GpuJob.op], QGPU_EMBED
    jne .dispatch
    mov esi, [r13 + Qwen3GpuJob.cols]
    add esi, QGPU_LANES - 1
    shr esi, 5
.dispatch:
    mov rdi, rbx
    mov edx, 1
    mov rcx, r13
    call record_job
    test eax, eax
    jnz .return
    mov ecx, [r13 + Qwen3GpuJob.rows]
    add r15d, ecx
    cmp r15d, [r12 + GgufWeight.rows]
    je .return
    cmp dword [r13 + Qwen3GpuJob.op], QGPU_EMBED
    je .advance
    add [r13 + Qwen3GpuJob.dst], ecx
.advance:
    imul rcx, [r12 + GgufWeight.pitch]
    add r14, rcx
    jmp .slice
.invalid:
    mov eax, -EINVAL
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = sessão, rsi = peso no mapa GGUF, rdx = conjunto atual da gravação.
; Retorna o offset em RAX e os bytes disponíveis a partir dele em RDX.
bind_weight:
    mov rax, [rdi + Qwen3Gpu.weights]
    mov ecx, [rdi + Qwen3Gpu.weight_count]
.range:
    mov r8, rsi
    sub r8, [rax + Qwen3GpuWeights.source]
    jb .invalid
    cmp r8, [rax + Qwen3GpuWeights.bytes]
    jb .found
    add rax, Qwen3GpuWeights_size
    dec ecx
    jnz .range
.invalid:
    mov rax, -EINVAL
    ret
.found:
    mov rcx, [rax + Qwen3GpuWeights.bytes]
    sub rcx, r8
    lea rsi, [rax + Qwen3GpuWeights.descriptor]
    cmp [rdx], rsi
    je .same
    sub rsp, 24
    mov [rsp], r8
    mov [rsp + 8], rcx
    xor ecx, ecx
    call bind_descriptor
    mov r8, [rsp]
    mov rcx, [rsp + 8]
    add rsp, 24
.same:
    mov rax, r8
    mov rdx, rcx
    ret

; rdi = sessão, rsi = endereço do conjunto, rdx = vínculo atual, ecx = índice.
bind_descriptor:
    cmp [rdx], rsi
    je .bound
    mov [rdx], rsi
    mov r9, rsi
    sub rsp, 24
    xor eax, eax
    mov [rsp], rax
    mov [rsp + 8], rax
    mov rdx, [rdi + VulkanMatvec.program + VulkanMatvecProgram.pipeline_layout]
    mov rdi, [rdi + VulkanTransfer.command_buffer]
    mov esi, VK_PIPELINE_BIND_POINT_COMPUTE
    mov r8d, 1
    call vkCmdBindDescriptorSets wrt ..plt
    add rsp, 24
.bound:
    ret

; rdi = sessão, esi/edx = grupos X e Y, rcx = parâmetros.
; Divide X com Z quando o dispositivo limita a largura da grade.
record_job:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 32
    mov rbx, rdi
    mov r12d, esi
    mov r13d, edx
    mov r15, rcx
    cmp r13d, [rbx + VulkanMatvec.max_groups_y]
    ja .full
    mov eax, r12d
    cmp r12d, [rbx + VulkanMatvec.max_groups]
    cmova r12d, [rbx + VulkanMatvec.max_groups]
    dec eax
    xor edx, edx
    div r12d
    inc eax
    mov r14d, eax
    cmp r14d, [rbx + VulkanMatvec.max_groups_z]
    ja .full

    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov rsi, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline_layout]
    mov edx, VK_SHADER_STAGE_COMPUTE_BIT
    xor ecx, ecx
    mov r8d, Qwen3GpuJob_size
    mov r9, r15
    call vkCmdPushConstants wrt ..plt
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov esi, r12d
    mov edx, r13d
    mov ecx, r14d
    call vkCmdDispatch wrt ..plt

    xor eax, eax
    mov [rsp], rax
    mov [rsp + 8], rax
    mov [rsp + 16], rax
    mov [rsp + 24], rax
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov esi, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
    mov edx, esi
    xor ecx, ecx
    mov r8d, 1
    lea r9, [compute_barrier]
    call vkCmdPipelineBarrier wrt ..plt
    xor eax, eax
    jmp .return
.full:
    mov eax, -ENOSPC
.return:
    add rsp, 32
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits

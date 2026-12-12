bits 64
default rel

%include "linux.inc"
%include "gguf.inc"
%include "vulkan_matvec.inc"

extern vkt_init_compute_buffers, vkt_flush_upload, vkt_flush_upload_from, vkt_begin_commands, vkt_submit_commands
extern vkt_init_compute_workspace
extern vkt_record_host_read, vkt_collect_f32, vkt_wait_idle, vkt_destroy_resources
extern vkGetPhysicalDeviceProperties
extern vkCreateDescriptorSetLayout, vkCreatePipelineLayout, vkCreateDescriptorPool
extern vkAllocateDescriptorSets, vkUpdateDescriptorSets, vkCreateShaderModule
extern vkCreateComputePipelines, vkDestroyShaderModule, vkDestroyPipeline
extern vkDestroyPipelineLayout, vkDestroyDescriptorPool, vkDestroyDescriptorSetLayout
extern vkCmdBindPipeline, vkCmdBindDescriptorSets, vkCmdPushConstants, vkCmdDispatch

global vk_matvec_init:function, vk_matvec_init_q8_0:function, vk_matvec_submit:function
global vk_matvec_init_on_device:function, vk_matvec_init_q8_0_on_device:function
global vk_matvec_init_sized_on_device:function
global vk_matvec_init_sized_shared:function
global vk_matvec_init_sized_shared_program:function, vk_matvec_destroy_shared_device:function
global vkm_init_program_on_device:function
global vkm_create_storage_pool:function, vkm_alloc_storage_pair:function, vkm_alloc_cache_set:function
global vkm_destroy_idle:function
global vk_matvec_collect:function, vk_matvec_destroy:function
global vk_matvec_bind_matrix:function, vk_matvec_submit_bound:function
global vk_matvec_bind_matrix_pair:function
global vk_matvec_submit_bound_batch:function

struc MatvecDescriptors
 .writes: resb 2 * VkWriteDescriptorSet_size
 .count: resq 1
 .padding: resq 1
endstruc

struc MatvecPipeline
 .info: resb VkComputePipelineCreateInfo_size
 .shader: resq 1
 .status: resd 1
 .pad: resd 1
endstruc

struc MatvecSubmit
 .dynamic_args: resq 2
 .rows: resd 1
 .cols: resd 1
 .vector_bytes: resq 1
 .flush_offset: resq 1
 .positions: resd 1
 .result_bytes: resd 1
 .groups_z: resd 1
 .padding: resd 3
endstruc

BF16_TILE_DIM equ 32

struc MatvecBf16Tile
 .rows: resq 1
 .column_bytes: resq 1
 .weights: resw BF16_TILE_DIM * BF16_TILE_DIM
 .padding: resq 1
endstruc

%assign format_count 0
%macro matvec_format 9
    %assign format_count format_count + 1
    dd %1, %2, %3, %4, %5, %6
    dd VKM_SHAPE_SIZE, 0
    dq %8 - %7, %7, %9
%endmacro

section .rodata
align 8
storage_bindings:
    dd 0, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT
    dq 0
    dd 1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT
    dq 0
entry_name: db "main", 0
entry_f16: db "f16", 0
entry_bf16: db "bf16", 0
entry_q4_0: db "q4_0", 0
entry_q4_k: db "q4_k", 0
entry_q5_k: db "q5_k", 0
entry_q6_k: db "q6_k", 0
align 4
shader_code: incbin VULKAN_MATVEC_SPV
shader_end:
align 4
q8_shader_code: incbin VULKAN_Q8_SPV
q8_shader_end:
align 4
k_shader_code: incbin VULKAN_K_SPV
k_shader_end:
align 8
formats:
    matvec_format GGUF_TENSOR_F32, VKM_LOCAL_SIZE, 0, 4, 0, 0, shader_code, shader_end, entry_name
    matvec_format GGUF_TENSOR_F16, VKM_LOCAL_SIZE, 0, 2, 0, 1, shader_code, shader_end, entry_f16
    matvec_format GGUF_TENSOR_BF16, VKM_LOCAL_SIZE, 0, 2, 0, 1, shader_code, shader_end, entry_bf16
    matvec_format GGUF_TENSOR_Q4_0, VKM_QUANT_LOCAL_SIZE, GGUF_Q8_0_BLOCK_SHIFT, GGUF_Q4_0_BLOCK_BYTES, 0, 1, q8_shader_code, q8_shader_end, entry_q4_0
    matvec_format GGUF_TENSOR_Q8_0, VKM_QUANT_LOCAL_SIZE, GGUF_Q8_0_BLOCK_SHIFT, GGUF_Q8_0_BLOCK_BYTES, 0, 1, q8_shader_code, q8_shader_end, entry_name
    matvec_format GGUF_TENSOR_Q4_K, VKM_QUANT_LOCAL_SIZE, GGUF_K_BLOCK_SHIFT, GGUF_Q4_K_BLOCK_BYTES, 0, 2, k_shader_code, k_shader_end, entry_q4_k
    matvec_format GGUF_TENSOR_Q5_K, VKM_QUANT_LOCAL_SIZE, GGUF_K_BLOCK_SHIFT, GGUF_Q5_K_BLOCK_BYTES, 0, 2, k_shader_code, k_shader_end, entry_q5_k
    matvec_format GGUF_TENSOR_Q6_K, VKM_QUANT_LOCAL_SIZE, GGUF_K_BLOCK_SHIFT, GGUF_Q6_K_BLOCK_BYTES, GGUF_Q6_K_BLOCK_BYTES - 2, 1, k_shader_code, k_shader_end, entry_q6_k
formats_end:
%if format_count != VKM_FORMAT_COUNT
    %error "A tabela de formatos e o cache Vulkan devem ter o mesmo tamanho"
%endif

section .text

; rdi = VulkanMatvec zerado e alinhado, rsi = capacidade em bytes de cada mapa.
; rax = VkResult ou -errno. Cria uma fila compute e dois buffers persistentes.
; A capacidade inclui a matriz e o vetor contíguos na entrada.
vk_matvec_init:
    xor edx, edx
; Mesma ABI, com edx indicando o índice entre as GPUs com fila compute.
vk_matvec_init_on_device:
    mov r8d, GGUF_TENSOR_F32
    jmp init_symmetric

; Mesma ABI. A entrada guarda a matriz Q8_0 compactada seguida por FP32.
vk_matvec_init_q8_0:
    xor edx, edx
; Mesma seleção por índice para a matriz Q8_0.
vk_matvec_init_q8_0_on_device:
    mov r8d, GGUF_TENSOR_Q8_0
init_symmetric:
    cmp rsi, VKT_MAX_CAPACITY
    ja init_sized.full
    mov ecx, edx
    mov rdx, rsi

; rdi = contexto zerado, rsi/rdx = bytes de entrada/saída, ecx = GPU,
; r8d = tipo GGML F32, F16, BF16, Q4_0, Q8_0, Q4_K, Q5_K ou Q6_K.
; Retorna 0 ou erro de Vulkan/errno.
vk_matvec_init_sized_on_device:
    xor r9d, r9d

; Mesma ABI, com r9 apontando para o contexto proprietário opcional.
vk_matvec_init_sized_shared:
    xor r11d, r11d
    jmp init_sized

; r9 = VulkanMatvecDevice zerado ou já ativo. O chamador serializa o acesso.
vk_matvec_init_sized_shared_program:
    mov r11, r9
init_sized:
    mov rax, rsi
    or rax, rdx
    test al, 3
    jnz .invalid
    cmp rsi, 8
    jb .invalid
    cmp rdx, 4
    jb .invalid
    ; Os shaders calculam endereços de elementos em 32 bits. O limite
    ; maxStorageBufferRange do dispositivo é consultado no alocador.
    mov eax, 0xfffffffc
    cmp rsi, rax
    ja .full
    cmp rdx, rax
    ja .full
    lea rax, [formats]
    lea r10, [formats_end]
.find_format:
    cmp r8d, [rax + MatvecFormat.dtype]
    je .supported
    add rax, MatvecFormat_size
    cmp rax, r10
    jb .find_format
    mov rax, -ENOTSUP
    ret
.supported:
    jmp init_program
.invalid:
    mov rax, -EINVAL
    ret
.full:
    mov rax, -ENOSPC
    ret

; rdi = contexto, rsi/rdx = bytes de trabalho mínimos/preferidos, ecx = GPU,
; r8 = programa estático, r9 = tamanho reduzido desejado.
vkm_init_program_on_device:
    mov rax, rsi
    or rax, rdx
    test al, 3
    jnz init_sized.invalid
    cmp rsi, 4
    jb init_sized.invalid
    cmp rsi, rdx
    ja init_sized.invalid
    cmp r9, rsi
    jb init_sized.invalid
    cmp r9, rdx
    ja init_sized.invalid
    mov eax, 0xfffffffc
    cmp rsi, rax
    ja init_sized.full
    mov rax, r8
    mov r8, r9
    xor r11d, r11d
    lea r10, [vkt_init_compute_workspace]
    jmp init_program_impl
init_program:
    lea r10, [vkt_init_compute_buffers]
init_program_impl:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rax
    mov [rsp], r11
    call r10
    test rax, rax
    jnz .return
    mov [rbx + VulkanMatvec.format], r12
    mov rdi, rbx
    call check_limits
    test eax, eax
    jnz .cleanup
    mov rdi, rbx
    mov rsi, [rsp]
    call prepare_program
    test eax, eax
    jnz .cleanup
    cmp qword [rbx + VulkanTransfer.capacity], 0
    je .private_pipeline
    mov rdi, rbx
    call create_descriptors
    test eax, eax
    jnz .cleanup
    cmp qword [rbx + VulkanMatvec.shared_program], 0
    jne .return
.private_pipeline:
    mov rdi, rbx
    call create_pipeline
    test eax, eax
    jz .return
.cleanup:
    vkt_record_device_lost rbx
    mov r12d, eax
    mov rdi, rbx
    call vk_matvec_destroy
    mov eax, r12d
.return:
    movsxd rax, eax
    add rsp, 8
    pop r12
    pop rbx
    ret
; rdi = contexto em inicialização. Confere a geometria de grupos e constantes
; push. Guarda os limites do despacho e o alinhamento.
check_limits:
    push rbx
    sub rsp, VkPhysicalDeviceProperties_size + 8
    mov rbx, rdi
    mov rdi, [rbx + VulkanTransfer.physical_device]
    mov rsi, rsp
    call vkGetPhysicalDeviceProperties wrt ..plt
    lea rsi, [rsp + VkPhysicalDeviceProperties.limits]
    mov rax, [rbx + VulkanMatvec.format]
    mov ecx, [rax + MatvecFormat.push_bytes]
    cmp dword [rsi + VkPhysicalDeviceLimits.maxPushConstantsSize], ecx
    jb .unsupported
    mov ecx, [rax + MatvecFormat.local_size]
    cmp dword [rax + MatvecFormat.block_shift], 0
    je .check_group
    lea edx, [rcx * 4]
    cmp [rsi + VkPhysicalDeviceLimits.maxComputeSharedMemorySize], edx
    jb .unsupported
.check_group:
    cmp dword [rsi + VkPhysicalDeviceLimits.maxComputeWorkGroupInvocations], ecx
    jb .unsupported
    cmp dword [rsi + VkPhysicalDeviceLimits.maxComputeWorkGroupSize], ecx
    jb .unsupported
    mov eax, [rsi + VkPhysicalDeviceLimits.maxComputeWorkGroupCount]
    test eax, eax
    jz .unsupported
    mov [rbx + VulkanMatvec.max_groups], eax
    mov eax, [rsi + VkPhysicalDeviceLimits.maxComputeWorkGroupCount + 4]
    test eax, eax
    jz .unsupported
    mov [rbx + VulkanMatvec.max_groups_y], eax
    mov eax, [rsi + VkPhysicalDeviceLimits.maxComputeWorkGroupCount + 8]
    test eax, eax
    jz .unsupported
    mov [rbx + VulkanMatvec.max_groups_z], eax
    mov rax, [rsi + VkPhysicalDeviceLimits.nonCoherentAtomSize]
    test rax, rax
    jz .unsupported
    neg rax
    mov [rbx + VulkanMatvec.atom_mask], rax
    mov eax, [rsi + VkPhysicalDeviceLimits.maxStorageBufferRange]
    mov [rbx + VulkanMatvec.storage_range], eax
    mov eax, [rsi + VkPhysicalDeviceLimits.maxMemoryAllocationCount]
    mov [rbx + VulkanMatvec.allocation_limit], eax
    xor eax, eax
    jmp .return
.unsupported:
    mov eax, VK_ERROR_FEATURE_NOT_PRESENT
.return:
    add rsp, VkPhysicalDeviceProperties_size + 8
    pop rbx
    ret

; rdi = contexto, rsi = proprietário opcional. Só publica a entrada depois
; de criar todos os handles. Na falha, os handles parciais ficam com o contexto.
prepare_program:
    test rsi, rsi
    jz create_layouts
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov rax, [rbx + VulkanMatvec.format]
    lea rcx, [formats]
    sub rax, rcx
    xor edx, edx
    mov ecx, MatvecFormat_size
    div rcx
    imul rax, VulkanMatvecProgram_size
    lea r12, [rsi + rax + VulkanMatvecDevice.programs]
    cmp qword [r12 + VulkanMatvecProgram.pipeline], 0
    jne .borrow
    call create_layouts
    test eax, eax
    jnz .return
    mov rdi, rbx
    call create_pipeline
    test eax, eax
    jnz .return
    mov rdi, r12
    lea rsi, [rbx + VulkanMatvec.program]
    mov ecx, VulkanMatvecProgram_size / 8
    rep movsq
    jmp .ready
.borrow:
    lea rdi, [rbx + VulkanMatvec.program]
    mov rsi, r12
    mov ecx, VulkanMatvecProgram_size / 8
    rep movsq
.ready:
    mov [rbx + VulkanMatvec.shared_program], r12
    xor eax, eax
.return:
    add rsp, 8
    pop r12
    pop rbx
    ret

; rdi = contexto em inicialização. eax = VkResult.
create_layouts:
    push rbx
    push r12
    sub rsp, VkPipelineLayoutCreateInfo_size + 24
    mov rbx, rdi
    mov rax, [rbx + VulkanMatvec.format]
    mov r12d, [rax + MatvecFormat.cache_set]
    mov esi, 2
    lea rdx, [rbx + VulkanMatvec.program + VulkanMatvecProgram.set_layout]
    call create_storage_layout
    test eax, eax
    jnz .return
    test r12d, r12d
    jz .pipeline
    mov rdi, rbx
    mov esi, 1
    lea rdx, [rbx + VulkanMatvec.program + VulkanMatvecProgram.cache_layout]
    call create_storage_layout
    test eax, eax
    jnz .return
.pipeline:
    vkt_init_info rsp, VkPipelineLayoutCreateInfo, VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO
    lea eax, [r12 + 1]
    mov [rsp + VkPipelineLayoutCreateInfo.setLayoutCount], eax
    lea rax, [rbx + VulkanMatvec.program + VulkanMatvecProgram.set_layout]
    mov [rsp + VkPipelineLayoutCreateInfo.pSetLayouts], rax
    mov dword [rsp + VkPipelineLayoutCreateInfo.pushConstantRangeCount], 1
    lea rax, [rsp + VkPipelineLayoutCreateInfo_size]
    mov dword [rax], VK_SHADER_STAGE_COMPUTE_BIT
    mov dword [rax + 4], 0
    mov rcx, [rbx + VulkanMatvec.format]
    mov ecx, [rcx + MatvecFormat.push_bytes]
    mov [rax + 8], ecx
    mov [rsp + VkPipelineLayoutCreateInfo.pPushConstantRanges], rax
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, rsp
    xor edx, edx
    lea rcx, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline_layout]
    call vkCreatePipelineLayout wrt ..plt
.return:
    add rsp, VkPipelineLayoutCreateInfo_size + 24
    pop r12
    pop rbx
    ret

; rdi = contexto, esi = número de bindings, rdx = handle de saída.
create_storage_layout:
    sub rsp, VkDescriptorSetLayoutCreateInfo_size + 8
    mov r8, rdi
    vkt_init_info rsp, VkDescriptorSetLayoutCreateInfo, VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO
    mov [rsp + VkDescriptorSetLayoutCreateInfo.bindingCount], esi
    lea rax, [storage_bindings]
    mov [rsp + VkDescriptorSetLayoutCreateInfo.pBindings], rax
    mov rdi, [r8 + VulkanTransfer.device]
    mov rsi, rsp
    mov rcx, rdx
    xor edx, edx
    call vkCreateDescriptorSetLayout wrt ..plt
    add rsp, VkDescriptorSetLayoutCreateInfo_size + 8
    ret

; rdi = contexto, esi = conjuntos, edx = descritores de armazenamento.
vkm_create_storage_pool:
    push rbx
    sub rsp, VkDescriptorPoolCreateInfo_size + 8
    mov rbx, rdi
    vkt_init_info rsp, VkDescriptorPoolCreateInfo, VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO
    mov [rsp + VkDescriptorPoolCreateInfo.maxSets], esi
    mov dword [rsp + VkDescriptorPoolCreateInfo.poolSizeCount], 1
    lea rax, [rsp + VkDescriptorPoolCreateInfo_size]
    mov dword [rax], VK_DESCRIPTOR_TYPE_STORAGE_BUFFER
    mov [rax + 4], edx
    mov [rsp + VkDescriptorPoolCreateInfo.pPoolSizes], rax
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, rsp
    xor edx, edx
    lea rcx, [rbx + VulkanMatvec.descriptor_pool]
    call vkCreateDescriptorPool wrt ..plt
    add rsp, VkDescriptorPoolCreateInfo_size + 8
    pop rbx
    ret

; rdi = contexto, rsi = dois VkDescriptorBufferInfo, rdx = VkDescriptorSet de saída.
vkm_alloc_storage_pair:
    mov ecx, 2
    lea r8, [rdi + VulkanMatvec.program + VulkanMatvecProgram.set_layout]
    jmp alloc_storage_set

; Mesma ABI, com um descritor para o segundo conjunto do pipeline.
vkm_alloc_cache_set:
    mov ecx, 1
    lea r8, [rdi + VulkanMatvec.program + VulkanMatvecProgram.cache_layout]
alloc_storage_set:
    push rbx
    push r12
    push r13
    sub rsp, MatvecDescriptors_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rsp + MatvecDescriptors.count], ecx
    vkt_init_info rsp, VkDescriptorSetAllocateInfo, VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO
    mov rax, [rbx + VulkanMatvec.descriptor_pool]
    mov [rsp + VkDescriptorSetAllocateInfo.descriptorPool], rax
    mov dword [rsp + VkDescriptorSetAllocateInfo.descriptorSetCount], 1
    mov [rsp + VkDescriptorSetAllocateInfo.pSetLayouts], r8
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, rsp
    mov rdx, r13
    call vkAllocateDescriptorSets wrt ..plt
    test eax, eax
    jnz .return

    mov r8, r12
    xor edx, edx
    lea r9, [rsp + MatvecDescriptors.writes]
.binding:
    vkt_init_info r9, VkWriteDescriptorSet, VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
    mov rax, [r13]
    mov [r9 + VkWriteDescriptorSet.dstSet], rax
    mov [r9 + VkWriteDescriptorSet.dstBinding], edx
    mov dword [r9 + VkWriteDescriptorSet.descriptorCount], 1
    mov dword [r9 + VkWriteDescriptorSet.descriptorType], VK_DESCRIPTOR_TYPE_STORAGE_BUFFER
    mov [r9 + VkWriteDescriptorSet.pBufferInfo], r8
    add r8, VkDescriptorBufferInfo_size
    add r9, VkWriteDescriptorSet_size
    inc edx
    cmp edx, [rsp + MatvecDescriptors.count]
    jb .binding

    mov rdi, [rbx + VulkanTransfer.device]
    mov esi, [rsp + MatvecDescriptors.count]
    lea rdx, [rsp + MatvecDescriptors.writes]
    xor ecx, ecx
    xor r8d, r8d
    call vkUpdateDescriptorSets wrt ..plt
    xor eax, eax
.return:
    add rsp, MatvecDescriptors_size
    pop r13
    pop r12
    pop rbx
    ret

; O caminho matriz-vetor usa um único par fixo por contexto.
create_descriptors:
    push rbx
    sub rsp, 2 * VkDescriptorBufferInfo_size
    mov rbx, rdi
    mov esi, 1
    mov edx, 2
    call vkm_create_storage_pool
    test eax, eax
    jnz .return
    mov rax, [rbx + VulkanTransfer.upload + VulkanTransferBuffer.handle]
    mov [rsp + VkDescriptorBufferInfo.buffer], rax
    mov rax, [rbx + VulkanTransfer.download + VulkanTransferBuffer.handle]
    mov [rsp + VkDescriptorBufferInfo_size + VkDescriptorBufferInfo.buffer], rax
    mov qword [rsp + VkDescriptorBufferInfo.offset], 0
    mov qword [rsp + VkDescriptorBufferInfo_size + VkDescriptorBufferInfo.offset], 0
    mov rax, [rbx + VulkanTransfer.capacity]
    mov [rsp + VkDescriptorBufferInfo.range], rax
    mov rax, [rbx + VulkanTransfer.download_capacity]
    mov [rsp + VkDescriptorBufferInfo_size + VkDescriptorBufferInfo.range], rax
    mov rdi, rbx
    mov rsi, rsp
    lea rdx, [rbx + VulkanMatvec.descriptor_set]
    call vkm_alloc_storage_pair
.return:
    add rsp, 2 * VkDescriptorBufferInfo_size
    pop rbx
    ret
; rdi = contexto em inicialização. eax = VkResult.
; O módulo SPIR-V só é necessário durante a criação do pipeline.
create_pipeline:
    push rbx
    sub rsp, MatvecPipeline_size
    mov rbx, rdi
    vkt_init_info rsp + MatvecPipeline.info, VkShaderModuleCreateInfo, VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO
    mov rcx, [rbx + VulkanMatvec.format]
    mov rdx, [rcx + MatvecFormat.code_size]
    mov rax, [rcx + MatvecFormat.code]
    mov [rsp + VkShaderModuleCreateInfo.codeSize], rdx
    mov [rsp + VkShaderModuleCreateInfo.pCode], rax
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, rsp
    xor edx, edx
    lea rcx, [rsp + MatvecPipeline.shader]
    call vkCreateShaderModule wrt ..plt
    test eax, eax
    jnz .return

    vkt_init_info rsp + MatvecPipeline.info, VkComputePipelineCreateInfo, VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO
    lea r8, [rsp + VkComputePipelineCreateInfo.stage]
    mov dword [r8], VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
    mov dword [r8 + VkPipelineShaderStageCreateInfo.stage], VK_SHADER_STAGE_COMPUTE_BIT
    mov rax, [rsp + MatvecPipeline.shader]
    mov [r8 + VkPipelineShaderStageCreateInfo.module], rax
    mov rax, [rbx + VulkanMatvec.format]
    mov rax, [rax + MatvecFormat.entry]
    mov [r8 + VkPipelineShaderStageCreateInfo.pName], rax
    mov rax, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline_layout]
    mov [rsp + VkComputePipelineCreateInfo.layout], rax
    mov dword [rsp + VkComputePipelineCreateInfo.basePipelineIndex], -1
    mov rdi, [rbx + VulkanTransfer.device]
    xor esi, esi
    mov edx, 1
    mov rcx, rsp
    xor r8d, r8d
    lea r9, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline]
    call vkCreateComputePipelines wrt ..plt
    mov [rsp + MatvecPipeline.status], eax

    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, [rsp + MatvecPipeline.shader]
    xor edx, edx
    call vkDestroyShaderModule wrt ..plt
    mov eax, [rsp + MatvecPipeline.status]
.return:
    add rsp, MatvecPipeline_size
    pop rbx
    ret

; A faixa precisa estar ociosa antes de escrever no mapa de entrada.
%macro require_idle_context 0
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + VulkanTransfer.capacity], 0
    je .invalid
    vkt_check_device_lost rdi, .lost
    cmp qword [rdi + VulkanTransfer.pending_length], 0
    jne .busy
%endmacro

; rdi = contexto ativo, rsi = matriz no tipo do contexto, rdx = linhas,
; rcx = colunas. Retorna 0 ou -errno/VkResult. Copia e publica uma matriz.
; Se uma cópia iniciada falhar, invalida a matriz para evitar reuso parcial.
vk_matvec_bind_matrix:
    mov r8, rcx
    mov rcx, rdx
    xor edx, edx
    jmp bind_matrices

; rdi = contexto ativo, rsi/rdx = origens, rcx = linhas por matriz,
; r8 = colunas. A saída preserva as linhas da primeira matriz seguidas
; pelas da segunda. Os pesos BF16 são reorganizados por coluna no mapa.
vk_matvec_bind_matrix_pair:
    test rdx, rdx
    jz bind_matrices.invalid
bind_matrices:
    require_idle_context
    test rsi, rsi
    jz .invalid
    mov rax, [rdi + VulkanMatvec.format]
    cmp dword [rax + MatvecFormat.dtype], GGUF_TENSOR_F32
    jne .aligned
    mov rax, rsi
    or rax, rdx
    test al, 3
    jnz .invalid
.aligned:
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r13, rdx
    test r13, r13
    jz .shape
    add rcx, rcx
    jc .overflow
.shape:
    call checked_shape
    test rax, rax
    js .return
    mov r14, rax
    test r13, r13
    jz .check_first
    shr r14, 1
    mov rdx, r13
    add rdx, r14
    jc .overflow
.check_first:
    mov rdx, rsi
    add rdx, r14
    jc .overflow
    mov r12, r8
    shl r12, 32
    or r12, rcx
    mov qword [rbx + VulkanMatvec.bound_rows], 0
    mov dword [rbx + VulkanMatvec.recorded_positions], 0
    mov r15, [rbx + VulkanTransfer.upload + VulkanTransferBuffer.mapped]
    mov rax, [rbx + VulkanMatvec.format]
    cmp dword [rax + MatvecFormat.dtype], GGUF_TENSOR_BF16
    je .bf16
    mov rdi, r15
    mov rcx, r14
    call copy_matrix
    test eax, eax
    jnz .return
    test r13, r13
    jz .flush
    lea rdi, [r15 + r14]
    mov rsi, r13
    mov rcx, r14
    call copy_matrix
    test eax, eax
    jnz .return
.flush:
    mov rdi, rbx
    call vkt_flush_upload
    test eax, eax
    jnz .return
    mov [rbx + VulkanMatvec.bound_rows], r12
    jmp .return
.bf16:
    mov rdi, r15
    mov edx, r12d
    mov rcx, r12
    shr rcx, 32
    lea r8, [rdx * 2]
    test r13, r13
    jz .bf16_first
    shr edx, 1
.bf16_first:
    call copy_bf16_matrix
    test eax, eax
    jnz .return
    test r13, r13
    jz .bf16_padding
    mov edx, r12d
    ; A segunda matriz começa no meio de cada coluna e conserva o passo.
    lea rdi, [r15 + rdx]
    lea r8, [rdx * 2]
    shr edx, 1
    mov rsi, r13
    mov rcx, r12
    shr rcx, 32
    call copy_bf16_matrix
    test eax, eax
    jz .flush
    jmp .return
.bf16_padding:
    test r14b, 2
    jz .flush
    mov word [r15 + r14], 0
    jmp .flush
.overflow:
    mov eax, -EOVERFLOW
.return:
    vkt_record_device_lost rbx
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
.lost:
    mov rax, VK_ERROR_DEVICE_LOST
    ret
.busy:
    mov rax, -EBUSY
    ret

; rdi = contexto ativo, rsi = matriz por linhas, rdx = vetor, rcx = linhas,
; r8 = colunas. rax = VkResult ou -errno. Copia matriz no tipo do contexto
; e vetor FP32. Pode reutilizar as entradas após o retorno.
; O chamador garante regiões válidas, separadas do contexto e dos mapas.
vk_matvec_submit:
    mov r9d, 1
    xor r10d, r10d
    jmp submit_impl

; rdi = contexto ocioso com matriz vinculada, rsi = vetor FP32.
; Retorna 0 ou -errno/VkResult. Copia apenas a ativação antes do despacho.
vk_matvec_submit_bound:
    mov edx, 1

; rdi = contexto ocioso com matriz vinculada, rsi = vetores FP32 consecutivos,
; rdx = posições de 1 a 8. Um despacho produz as saídas por posição.
vk_matvec_submit_bound_batch:
    mov r9, rdx
    mov rdx, rsi
    xor esi, esi
    mov r10d, 1
submit_impl:
    require_idle_context
    test r9, r9
    jz .invalid
    cmp r9, VKM_MAX_BATCH
    ja .full
    cmp r9d, [rdi + VulkanMatvec.max_groups_y]
    ja .full
    test r10d, r10d
    jnz .bound_shape
    test rsi, rsi
    jz .invalid
    jmp .operands
.bound_shape:
    mov ecx, [rdi + VulkanMatvec.bound_rows]
    mov r8d, [rdi + VulkanMatvec.bound_cols]
    test ecx, ecx
    jz .unbound
.operands:
    test rdx, rdx
    jz .invalid
    test dl, 3
    jnz .invalid
    mov rax, [rdi + VulkanMatvec.format]
    cmp dword [rax + MatvecFormat.dtype], GGUF_TENSOR_F32
    jne .aligned
    test sil, 3
    jnz .invalid
.aligned:
    push rbx
    push r12
    push r13
    sub rsp, MatvecSubmit_size
    mov rbx, rdi
    mov r13, rdx
    call checked_shape
    test rax, rax
    js .return
    mov r12d, edx
    mov [rsp + MatvecSubmit.groups_z], r11d
    mov r10, rax
    lea r11, [rax + 3]
    and r11, -4
    add rax, rsi
    jc .overflow
    mov rax, r8
    imul rax, r9
    shl rax, 2
    mov [rsp + MatvecSubmit.vector_bytes], rax
    add rax, r13
    jc .overflow
    mov rax, [rsp + MatvecSubmit.vector_bytes]
    add rax, r11
    cmp rax, [rbx + VulkanTransfer.capacity]
    ja .batch_full
    mov rax, rcx
    imul rax, r9
    shl rax, 2
    cmp rax, [rbx + VulkanTransfer.download_capacity]
    ja .batch_full
    mov [rsp + MatvecSubmit.rows], ecx
    mov [rsp + MatvecSubmit.cols], r8d
    mov [rsp + MatvecSubmit.positions], r9d
    mov [rsp + MatvecSubmit.result_bytes], eax
    mov rdi, [rbx + VulkanTransfer.upload + VulkanTransferBuffer.mapped]
    mov rcx, r10
    mov qword [rsp + MatvecSubmit.flush_offset], 0
    test rsi, rsi
    jz .activation_only
    mov qword [rbx + VulkanMatvec.bound_rows], 0
    mov dword [rbx + VulkanMatvec.recorded_positions], 0
    mov rax, [rbx + VulkanMatvec.format]
    cmp dword [rax + MatvecFormat.dtype], GGUF_TENSOR_BF16
    je .copy_bf16
    call copy_matrix
    test eax, eax
    jnz .return
    jmp .copy_vector
.copy_bf16:
    mov edx, [rsp + MatvecSubmit.rows]
    mov ecx, [rsp + MatvecSubmit.cols]
    lea r8, [rdx * 2]
    call copy_bf16_matrix
    test eax, eax
    jnz .return
    mov eax, [rsp + MatvecSubmit.rows]
    mul dword [rsp + MatvecSubmit.cols]
    mov rdi, [rbx + VulkanTransfer.upload + VulkanTransferBuffer.mapped]
    lea rdi, [rdi + rax * 2]
    test dil, 2
    jz .copy_vector
    mov word [rdi], 0
    add rdi, 2
    jmp .copy_vector
.activation_only:
    add rdi, r11
    and r11, [rbx + VulkanMatvec.atom_mask]
    mov [rsp + MatvecSubmit.flush_offset], r11
.copy_vector:
    mov rsi, r13
    mov rcx, [rsp + MatvecSubmit.vector_bytes]
    mov r8d, 0x7f7fffff
    mov rax, [rbx + VulkanMatvec.format]
    cmp dword [rax + MatvecFormat.block_shift], 0
    je .copy_activation
    ; O limite conserva produtos e somas finitos, inclusive em ordem escalar.
    mov r8d, 0x4b800000 ; 2^24
.copy_activation:
    call copy_in_range
    test eax, eax
    jnz .return
    mov rdi, rbx
    mov rsi, [rsp + MatvecSubmit.flush_offset]
    call vkt_flush_upload_from
    test eax, eax
    jnz .return
    ; Uma gravação vale apenas para o vínculo e a contagem de posições atuais.
    ; A entrada só foi alterada após conferir que a faixa estava ociosa.
    mov edx, [rsp + MatvecSubmit.positions]
    cmp [rbx + VulkanMatvec.recorded_positions], edx
    je .reuse_commands
    mov dword [rbx + VulkanMatvec.recorded_positions], 0
    xor esi, esi
    mov edx, VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
    cmp dword [rbx + VulkanMatvec.bound_rows], 0
    cmove esi, edx
    mov rdi, rbx
    call vkt_begin_commands
    test eax, eax
    jnz .return

    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov esi, VK_PIPELINE_BIND_POINT_COMPUTE
    mov rdx, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline]
    call vkCmdBindPipeline wrt ..plt
    mov qword [rsp + MatvecSubmit.dynamic_args], 0
    mov qword [rsp + MatvecSubmit.dynamic_args + 8], 0
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov esi, VK_PIPELINE_BIND_POINT_COMPUTE
    mov rdx, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline_layout]
    xor ecx, ecx
    mov r8d, 1
    lea r9, [rbx + VulkanMatvec.descriptor_set]
    call vkCmdBindDescriptorSets wrt ..plt
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov rsi, [rbx + VulkanMatvec.program + VulkanMatvecProgram.pipeline_layout]
    mov edx, VK_SHADER_STAGE_COMPUTE_BIT
    xor ecx, ecx
    mov r8d, VKM_SHAPE_SIZE
    lea r9, [rsp + MatvecSubmit.rows]
    call vkCmdPushConstants wrt ..plt
    mov rdi, [rbx + VulkanTransfer.command_buffer]
    mov esi, r12d
    mov edx, [rsp + MatvecSubmit.positions]
    mov ecx, [rsp + MatvecSubmit.groups_z]
    call vkCmdDispatch wrt ..plt
    mov rdi, rbx
    mov esi, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT
    mov edx, VK_ACCESS_SHADER_WRITE_BIT
    call vkt_record_host_read
    xor edx, edx
    jmp .submit
.reuse_commands:
    mov edx, 1
.submit:
    mov rdi, rbx
    mov esi, [rsp + MatvecSubmit.result_bytes]
    call vkt_submit_commands
    test eax, eax
    jnz .return
    cmp dword [rbx + VulkanMatvec.bound_rows], 0
    je .return
    mov edx, [rsp + MatvecSubmit.positions]
    mov [rbx + VulkanMatvec.recorded_positions], edx
    jmp .return
.batch_full:
    mov eax, -ENOSPC
    jmp .return
.overflow:
    mov eax, -EOVERFLOW
.return:
    vkt_record_device_lost rbx
    movsxd rax, eax
    add rsp, MatvecSubmit_size
    pop r13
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
.unbound:
    mov rax, -ENOENT
    ret
.full:
    mov rax, -ENOSPC
    ret

; rdi = contexto, rcx = linhas, r8 = colunas. Retorna bytes da matriz
; sem preenchimento em rax, grupos X em edx e grupos Z em r11d, ou -errno.
; Altera rax, rdx, r10, r11 e flags.
checked_shape:
    test rcx, rcx
    jz .invalid
    test r8, r8
    jz .invalid
    mov r10, [rdi + VulkanMatvec.format]
    push rcx
    mov ecx, [r10 + MatvecFormat.block_shift]
    mov rax, r8
    shr rax, cl
    mov rdx, rax
    shl rdx, cl
    pop rcx
    cmp rdx, r8
    jnz .invalid
    mov edx, [r10 + MatvecFormat.block_bytes]
    mul rdx
    test rdx, rdx
    jnz .overflow
    mul rcx
    test rdx, rdx
    jnz .overflow
    mov r11, rax
    add rax, 3
    jc .overflow
    and rax, -4
    mov rdx, r8
    shr rdx, 62
    jnz .overflow
    lea rdx, [r8 * 4]
    add rax, rdx
    jc .overflow
    cmp rax, [rdi + VulkanTransfer.capacity]
    ja .full
    cmp dword [r10 + MatvecFormat.block_shift], 0
    jne .quantized
    lea rdx, [rcx + VKM_LOCAL_SIZE - 1]
    shr rdx, VKM_LOCAL_SHIFT
    cmp edx, [rdi + VulkanMatvec.max_groups]
    ja .full
    mov rax, r11
    mov r11d, 1
    ret
.quantized:
    ; Divide as linhas pelos eixos X/Z. A capacidade limita os índices a
    ; 32 bits mesmo com grupos sobrando no fim. O eixo Y continua sendo o lote.
    mov r10d, [rdi + VulkanMatvec.max_groups]
    cmp rcx, r10
    cmovb r10, rcx
    lea rax, [rcx - 1]
    xor edx, edx
    div r10
    inc rax
    mov edx, [rdi + VulkanMatvec.max_groups_z]
    cmp rax, rdx
    ja .full
    mov edx, r10d
    xchg rax, r11
    ret
.invalid:
    mov rax, -EINVAL
    ret
.full:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; RBX = contexto, RDI = mapa, RSI = origem, RCX = bytes da matriz.
copy_matrix:
    mov r10, [rbx + VulkanMatvec.format]
    cmp dword [r10 + MatvecFormat.half_count], 0
    jne .packed
    mov r8d, 0x7f7fffff
    jmp copy_in_range
.packed:
    mov r11d, 0x7c00 ; expoente F16, usado também nas escalas
    cmp dword [r10 + MatvecFormat.block_shift], 0
    je .dense_half
    mov eax, [r10 + MatvecFormat.half_offset]
    lea r8, [rsi + rax]
    mov r9d, [r10 + MatvecFormat.block_bytes]
    xor edx, edx
.block:
    movzx eax, word [r8 + rdx]
    and eax, r11d
    cmp eax, r11d
    je .nonfinite
    cmp dword [r10 + MatvecFormat.half_count], 2
    jne .next
    movzx eax, word [r8 + rdx + 2]
    and eax, 0x7c00
    cmp eax, 0x7c00
    je .nonfinite
.next:
    add rdx, r9
    cmp rdx, rcx
    jb .block
    rep movsb
.pad:
    test dil, 2
    jz .done
    xor eax, eax
    stosw
.done:
    xor eax, eax
    ret
.dense_half:
    ; Valida e copia oito pesos por leitura, inclusive com origem desalinhada.
    movd xmm0, r11d
    pshuflw xmm0, xmm0, 0
    pshufd xmm0, xmm0, 0
    xor edx, edx
    mov r8, rcx
    and r8, -16
    jz .half_tail
.half_vector:
    movdqu xmm1, [rsi + rdx]
    movdqa xmm2, xmm1
    pand xmm2, xmm0
    pcmpeqw xmm2, xmm0
    pmovmskb eax, xmm2
    test eax, eax
    jnz .nonfinite
    movdqu [rdi + rdx], xmm1
    add rdx, 16
    cmp rdx, r8
    jb .half_vector
.half_tail:
    cmp rdx, rcx
    jae .half_done
    movzx eax, word [rsi + rdx]
    mov r9d, eax
    and eax, r11d
    cmp eax, r11d
    je .nonfinite
    mov [rdi + rdx], r9w
    add rdx, 2
    jmp .half_tail
.half_done:
    add rdi, rcx
    jmp .pad
.nonfinite:
    mov eax, -ERANGE
    ret

; rdi = primeira linha no mapa, rsi = origem por linhas, rdx = linhas
; da origem, rcx = colunas, r8 = bytes por coluna de destino. O chamador
; já validou os tamanhos, possui o mapa e cuida do preenchimento final.
; Retorna 0 ou -ERANGE, que pode deixar o mapa parcialmente escrito.
copy_bf16_matrix:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, MatvecBf16Tile_size
    mov rbx, rsi
    mov r12, rdi
    mov r13, rdx
    lea r14, [rcx * 2]
    mov r15, r8
.row_block:
    mov eax, BF16_TILE_DIM
    cmp r13, rax
    cmovb rax, r13
    mov [rsp + MatvecBf16Tile.rows], rax
    xor ebp, ebp
.column_block:
    ; Transpõe em um bloco temporário para escrever cada trecho do mapa
    ; em sequência. O bloco cabe em 2 KiB e é reutilizado em toda a cópia.
    mov rdx, [rsp + MatvecBf16Tile.rows]
    mov rcx, r14
    lea r8, [rdx * 2]
    mov r9, r14
    sub r9, rbp
    mov eax, BF16_TILE_DIM * 2
    cmp r9, rax
    cmova r9, rax
    mov [rsp + MatvecBf16Tile.column_bytes], r9
    lea rsi, [rbx + rbp]
    lea rdi, [rsp + MatvecBf16Tile.weights]
    call copy_bf16_block
    test eax, eax
    jnz .return
    mov r11, rbp
    shr r11, 1
    imul r11, r15
    add r11, r12
    lea rsi, [rsp + MatvecBf16Tile.weights]
    mov rdx, [rsp + MatvecBf16Tile.rows]
    shl rdx, 1
    mov r10, [rsp + MatvecBf16Tile.column_bytes]
    add rbp, r10
    shr r10, 1
.copy_column:
    mov rdi, r11
    mov rcx, rdx
    rep movsb
    add r11, r15
    dec r10
    jnz .copy_column
    cmp rbp, r14
    jb .column_block
    mov rdx, [rsp + MatvecBf16Tile.rows]
    lea r12, [r12 + rdx * 2]
    mov rcx, rdx
    imul rcx, r14
    add rbx, rcx
    sub r13, rdx
    jnz .row_block
.return:
    add rsp, MatvecBf16Tile_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; RDI/RSI = início do bloco, RDX = suas linhas, RCX = bytes por linha da
; origem, R8 = bytes por coluna do temporário, R9 = bytes ativos por linha.
copy_bf16_block:
    push rbx
    push r12
    push r13
    mov r13, r9
    mov r9, rcx
    lea r10, [r9 + r9 * 2]
    mov r12, r13
    and r12, -8
    mov eax, 0x7f80
    movd xmm7, eax
    pshuflw xmm7, xmm7, 0
    pshufd xmm7, xmm7, 0
.rows:
    cmp rdx, 4
    jb .tail_rows
    mov rbx, rdi
    xor eax, eax
    test r12, r12
    jz .tail_cols
.tile:
    ; Transpõe quatro linhas e quatro colunas com palavras de 16 bits.
    lea r11, [rsi + rax]
    movq xmm0, [r11]
    movq xmm1, [r11 + r9]
    movq xmm2, [r11 + r9 * 2]
    movq xmm3, [r11 + r10]
    punpcklwd xmm0, xmm1
    punpcklwd xmm2, xmm3
    movdqa xmm1, xmm0
    punpckldq xmm0, xmm2
    punpckhdq xmm1, xmm2
    movdqa xmm2, xmm0
    movdqa xmm3, xmm1
    pand xmm2, xmm7
    pand xmm3, xmm7
    pcmpeqw xmm2, xmm7
    pcmpeqw xmm3, xmm7
    por xmm2, xmm3
    pmovmskb r11d, xmm2
    test r11d, r11d
    jnz .nonfinite
    movq [rbx], xmm0
    movhps [rbx + r8], xmm0
    lea rbx, [rbx + r8 * 2]
    movq [rbx], xmm1
    movhps [rbx + r8], xmm1
    lea rbx, [rbx + r8 * 2]
    add rax, 8
    cmp rax, r12
    jb .tile
.tail_cols:
    cmp rax, r13
    jae .next_tile_rows
    lea r11, [rsi + rax]
    movzx ecx, word [r11]
    movd xmm0, ecx
    pinsrw xmm0, word [r11 + r9], 1
    pinsrw xmm0, word [r11 + r9 * 2], 2
    pinsrw xmm0, word [r11 + r10], 3
    movdqa xmm1, xmm0
    pand xmm1, xmm7
    pcmpeqw xmm1, xmm7
    pmovmskb ecx, xmm1
    test ecx, ecx
    jnz .nonfinite
    movq [rbx], xmm0
    add rbx, r8
    add rax, 2
    jmp .tail_cols
.next_tile_rows:
    lea rsi, [rsi + r9 * 4]
    add rdi, 8
    sub rdx, 4
    jmp .rows
.tail_rows:
    test rdx, rdx
    jz .done
    mov rbx, rdi
    xor eax, eax
.element:
    movzx ecx, word [rsi + rax]
    mov r11d, ecx
    and r11d, 0x7f80
    cmp r11d, 0x7f80
    je .nonfinite
    mov [rbx], cx
    add rbx, r8
    add rax, 2
    cmp rax, r13
    jb .element
    add rsi, r9
    add rdi, 2
    dec rdx
    jmp .tail_rows
.done:
    xor eax, eax
    jmp .return
.nonfinite:
    mov eax, -ERANGE
.return:
    pop r13
    pop r12
    pop rbx
    ret

; RDI = mapa, RSI = fonte FP32, RCX = bytes positivos, R8D = módulo máximo.
; Avança os ponteiros. Uma falha pode deixar o mapa parcialmente escrito.
copy_in_range:
.element:
    mov eax, [rsi]
    mov edx, eax
    and edx, 0x7fffffff
    cmp edx, r8d
    ja .outside
    stosd
    add rsi, 4
    sub rcx, 4
    jnz .element
    xor eax, eax
    ret
.outside:
    mov eax, -ERANGE
    ret

; rdi = contexto, rsi = saída FP32 alinhada, rdx = capacidade em bytes,
; rcx = timeout em nanossegundos. Só publica um resultado finito após a fence.
vk_matvec_collect:
    jmp vkt_collect_f32

%macro destroy_program_handle 2
    mov rsi, [r12 + VulkanMatvecProgram.%1]
    test rsi, rsi
    jz %%done
    mov rdi, rbx
    xor edx, edx
    call %2 wrt ..plt
%%done:
%endmacro

; rdi = VkDevice, rsi = programa. Aceita handles parciais.
destroy_program:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    destroy_program_handle pipeline, vkDestroyPipeline
    destroy_program_handle pipeline_layout, vkDestroyPipelineLayout
    destroy_program_handle cache_layout, vkDestroyDescriptorSetLayout
    destroy_program_handle set_layout, vkDestroyDescriptorSetLayout
    add rsp, 8
    pop r12
    pop rbx
    ret

; rdi = contexto exclusivo. rax = VkResult ou -EINVAL. Aguarda a fila antes
; de liberar descritores, pipeline e memória. Aceita contexto zerado.
vk_matvec_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    mov rbx, rdi
    call vkt_wait_idle
    test eax, eax
    jnz .done
    mov rdi, rbx
    call vkm_destroy_idle
.done:
    movsxd rax, eax
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = contexto de posse exclusiva, com a fila ociosa.
vkm_destroy_idle:
    push rbx
    mov rbx, rdi
    mov rsi, [rbx + VulkanMatvec.descriptor_pool]
    test rsi, rsi
    jz .program
    mov rdi, [rbx + VulkanTransfer.device]
    xor edx, edx
    call vkDestroyDescriptorPool wrt ..plt
.program:
    cmp qword [rbx + VulkanMatvec.shared_program], 0
    jne .resources
    mov rdi, [rbx + VulkanTransfer.device]
    lea rsi, [rbx + VulkanMatvec.program]
    call destroy_program
.resources:
    mov rdi, rbx
    call vkt_destroy_resources
    lea rdi, [rbx + VulkanTransfer_size]
    mov ecx, (VulkanMatvec_size - VulkanTransfer_size) / 8
    xor eax, eax
    rep stosq
    pop rbx
    ret

; rdi = VulkanMatvecDevice, após liberar todos os contextos que o emprestam.
; Aceita proprietário zerado. O término dos contextos garante a ociosidade.
vk_matvec_destroy_shared_device:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    lea r12, [rbx + VulkanMatvecDevice.programs]
    mov r13d, VKM_FORMAT_COUNT
.next:
    mov rdi, [rbx + VulkanTransfer.device]
    mov rsi, r12
    call destroy_program
    add r12, VulkanMatvecProgram_size
    dec r13d
    jnz .next
    lea rdi, [rbx + VulkanMatvecDevice.programs]
    mov ecx, VKM_FORMAT_COUNT * VulkanMatvecProgram_size / 8
    xor eax, eax
    rep stosq
    mov rdi, rbx
    call vkt_destroy_resources
    pop r13
    pop r12
    pop rbx
    ret

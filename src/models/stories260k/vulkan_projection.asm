bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"
%include "stories_vulkan.inc"

extern stories_decode_check_output
extern vk_matvec_bind_matrix, vk_matvec_submit_bound_batch, vk_matvec_collect, vk_matvec_destroy
extern vk_matvec_init_on_device, vk_matvec_init_q8_0_on_device
global stories_vulkan_enable:function, stories_vulkan_enable_on_device:function, stories_vulkan_destroy:function

STORIES_OUTPUT_CAPACITY equ (STORIES_VOCABULARY + STORIES_BATCH_SIZE) * STORIES_WIDTH * 4
STORIES_OUTPUT_Q8_BYTES equ STORIES_VOCABULARY * (STORIES_WIDTH / GGUF_Q8_0_BLOCK_ELEMENTS) * GGUF_Q8_0_BLOCK_BYTES
STORIES_OUTPUT_Q8_CAPACITY equ ((STORIES_OUTPUT_Q8_BYTES + 3) & -4) + STORIES_BATCH_SIZE * STORIES_WIDTH * 4
STORIES_VULKAN_WAIT_NS equ 5000000000

section .text

; rdi = backend StoriesVulkan zerado, rsi = sessão ativa vazia e exclusiva.
; Retorna 0 ou erro de Vulkan/errno. Em sucesso, a sessão toma emprestada
; a projeção até stories_decode_destroy. Em erro, a sessão permanece escalar.
stories_vulkan_enable:
    xor edx, edx
; Mesma ABI, com edx indicando o índice entre as GPUs com fila compute.
stories_vulkan_enable_on_device:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    mov rax, [rsi + StoriesDecode.model]
    test rax, rax
    je .invalid
    cmp qword [rsi + StoriesDecode.cache + KvCache.token_count], 0
    jne .busy
    cmp qword [rsi + StoriesDecode.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy
    cmp qword [rsi + StoriesDecode.output_projection], 0
    jne .busy
    cmp qword [rdi + StoriesVulkan.projection + StoriesOutputProjection.routine], 0
    jne .busy
    cmp dword [rax + StoriesModel.output_dtype], GGUF_TENSOR_F32
    je .supported
    cmp dword [rax + StoriesModel.output_dtype], GGUF_TENSOR_Q8_0
    jne .unsupported
.supported:
    push rbx
    push r12
    sub rsp, 8
    mov [rsp], edx
    mov rbx, rdi
    mov r12, rsi
    mov rdi, r12
    mov rsi, rbx
    mov edx, StoriesVulkan_size
    call stories_decode_check_output
    test rax, rax
    jnz .return
    lea rdi, [rbx + StoriesVulkan.matvec]
    mov edx, [rsp]
    mov rax, [r12 + StoriesDecode.model]
    cmp dword [rax + StoriesModel.output_dtype], GGUF_TENSOR_Q8_0
    je .init_q8
    mov esi, STORIES_OUTPUT_CAPACITY
    call vk_matvec_init_on_device
    jmp .init_done
.init_q8:
    mov esi, STORIES_OUTPUT_Q8_CAPACITY
    call vk_matvec_init_q8_0_on_device
.init_done:
    mov [rbx + StoriesVulkan.error], rax
    test rax, rax
    jnz .return
    lea rdx, [project_logits]
    mov [rbx + StoriesVulkan.projection + StoriesOutputProjection.routine], rdx
    mov [r12 + StoriesDecode.output_projection], rbx
.return:
    add rsp, 8
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret
.unsupported:
    mov rax, -ENOTSUP
    ret

; rdi = backend, rsi = saída, rdx = matriz no tipo do modelo, rcx = ativações FP32,
; r8 = quantidade de posições.
; Retorna 0 para publicar logits ou erro para refazer a projeção na CPU.
; A primeira falha desabilita novas submissões. A operação pendente, se
; houver, continua pertencendo ao contexto até a destruição.
project_logits:
    mov rax, [rdi + StoriesVulkan.error]
    test rax, rax
    jnz .disabled
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rcx
    mov r14, rdx
    mov r15, r8
    cmp r14, [rbx + StoriesVulkan.matrix_source]
    je .submit
    lea rdi, [rbx + StoriesVulkan.matvec]
    mov rsi, r14
    mov edx, STORIES_VOCABULARY
    mov ecx, STORIES_WIDTH
    call vk_matvec_bind_matrix
    test rax, rax
    jnz .record_error
    mov [rbx + StoriesVulkan.matrix_source], r14
    inc qword [rbx + StoriesVulkan.uploads]
.submit:
    lea rdi, [rbx + StoriesVulkan.matvec]
    mov rsi, r13
    mov rdx, r15
    call vk_matvec_submit_bound_batch
    test rax, rax
    jnz .record_error
    inc qword [rbx + StoriesVulkan.submissions]
    lea rdi, [rbx + StoriesVulkan.matvec]
    mov rsi, r12
    imul edx, r15d, STORIES_LOGIT_BYTES
    mov rcx, STORIES_VULKAN_WAIT_NS
    call vk_matvec_collect
    test rax, rax
    jnz .record_error
    add [rbx + StoriesVulkan.completed], r15
    jmp .return
.record_error:
    mov [rbx + StoriesVulkan.error], rax
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
.disabled:
    ret

; rdi = backend exclusivo. A sessão que o tomou emprestado já foi liberada.
; Aguarda a fila, libera o contexto e zera o backend quando a liberação passa.
stories_vulkan_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    mov rbx, rdi
    lea rdi, [rbx + StoriesVulkan.matvec]
    call vk_matvec_destroy
    test rax, rax
    jnz .return
    mov [rbx + StoriesVulkan.projection + StoriesOutputProjection.routine], rax
    mov [rbx + StoriesVulkan.error], rax
    mov [rbx + StoriesVulkan.completed], rax
    mov [rbx + StoriesVulkan.matrix_source], rax
    mov [rbx + StoriesVulkan.uploads], rax
    mov [rbx + StoriesVulkan.submissions], rax
.return:
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

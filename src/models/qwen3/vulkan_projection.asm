bits 64
default rel

%include "linux.inc"
%include "qwen3.inc"
%include "qwen3_vulkan.inc"

extern vk_matvec_init_sized_shared_program, vk_matvec_bind_matrix
extern vk_matvec_bind_matrix_pair
extern vk_matvec_submit_bound, vk_matvec_collect, vk_matvec_destroy
extern vk_matvec_destroy_shared_device
global qwen3_vulkan_enable:function, qwen3_vulkan_destroy:function
global qwen3_vulkan_enable_attention:function

QWEN3_VULKAN_WAIT_NS equ 5000000000

; rbx = backend, r12 = sessão, r14d = GPU. r15 guarda o resultado
; da primeira tentativa, ou zero assim que houver uma projeção ativa.
%macro attach_projection 3
    lea rdi, [rbx + Qwen3Vulkan.%1]
    lea rsi, [%2]
    mov edx, r14d
    xor ecx, ecx
    lea r8, [rbx + Qwen3Vulkan.device]
    mov r9d, [rbx + Qwen3Vulkan.skip_bf16]
    call bind_projection
%ifidni %1, output
    mov r15, rax
%endif
    test rax, rax
    jnz %%done
    lea rcx, [rbx + Qwen3Vulkan.%1]
    mov [r12 + %3], rcx
    xor r15d, r15d
%%done:
%endmacro

section .text

; rdi = backend zerado, rsi = sessão ativa fora de um passo, edx = índice
; da GPU. Aceita uma sessão com tokens confirmados no cache K/V.
; Tenta alojar gate e up juntas quando têm a mesma representação. Adia
; attn_out se outra projeção pode atender o primeiro passo na GPU.
; Retorna 0 se ao menos uma projeção foi habilitada. A sessão toma
; emprestadas as projeções ativas.
; Exige posse exclusiva. Libere o backend com destroy mesmo após erro.
qwen3_vulkan_enable:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    mov rax, [rsi + Qwen3Session.model]
    test rax, rax
    jz .invalid
    cmp qword [rsi + Qwen3Session.cache + KvCache.pending_count], 0
    jne .busy
    cmp qword [rsi + Qwen3Session.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy
    mov rcx, [rsi + Qwen3Session.output_projection]
    or rcx, [rsi + Qwen3Session.last_layer + Qwen3LayerProjections.gate]
    or rcx, [rsi + Qwen3Session.last_layer + Qwen3LayerProjections.up]
    or rcx, [rsi + Qwen3Session.last_layer + Qwen3LayerProjections.down]
    or rcx, [rsi + Qwen3Session.last_layer + Qwen3LayerProjections.gate_up]
    or rcx, [rsi + Qwen3Session.last_layer + Qwen3LayerProjections.attn_out]
    jnz .busy
    mov rcx, [rdi + Qwen3Vulkan.output + Qwen3VulkanProjection.project]
    or rcx, [rdi + Qwen3Vulkan.gate + Qwen3VulkanProjection.project]
    or rcx, [rdi + Qwen3Vulkan.up + Qwen3VulkanProjection.project]
    or rcx, [rdi + Qwen3Vulkan.down + Qwen3VulkanProjection.project]
    or rcx, [rdi + Qwen3Vulkan.attn_out + Qwen3VulkanProjection.project]
    or rcx, [rdi + Qwen3Vulkan.attention_weight]
    or rcx, [rdi + Qwen3Vulkan.device + VulkanTransfer.device]
    jnz .busy

    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rax
    mov r14d, edx

    attach_projection output, r13 + Qwen3Model.output, Qwen3Session.output_projection
    imul rax, [r13 + Qwen3Model.depth], Qwen3Layer_size
    add rax, [r13 + Qwen3Model.layers]
    lea r13, [rax - Qwen3Layer_size]
    mov eax, [r13 + Qwen3Layer.gate + GgufWeight.dtype]
    cmp eax, [r13 + Qwen3Layer.up + GgufWeight.dtype]
    jne .separate_gate_up
    mov rax, [r13 + Qwen3Layer.gate + GgufWeight.rows]
    cmp rax, [r13 + Qwen3Layer.up + GgufWeight.rows]
    jne .separate_gate_up
    mov rax, [r13 + Qwen3Layer.gate + GgufWeight.cols]
    cmp rax, [r13 + Qwen3Layer.up + GgufWeight.cols]
    jne .separate_gate_up
    mov rax, [r13 + Qwen3Layer.gate + GgufWeight.pitch]
    cmp rax, [r13 + Qwen3Layer.up + GgufWeight.pitch]
    jne .separate_gate_up

    lea rdi, [rbx + Qwen3Vulkan.gate]
    lea rsi, [r13 + Qwen3Layer.gate]
    mov edx, r14d
    mov rcx, [r13 + Qwen3Layer.up + GgufWeight.data]
    lea r8, [rbx + Qwen3Vulkan.device]
    mov r9d, [rbx + Qwen3Vulkan.skip_bf16]
    call bind_projection
    test rax, rax
    jnz .separate_gate_up
    lea rcx, [rbx + Qwen3Vulkan.gate]
    mov [r12 + Qwen3Session.last_layer + Qwen3LayerProjections.gate_up], rcx
    mov qword [rbx + Qwen3Vulkan.paired_gate_up], 1
    xor r15d, r15d
    jmp .bind_down
.separate_gate_up:
    attach_projection gate, r13 + Qwen3Layer.gate, Qwen3Session.last_layer + Qwen3LayerProjections.gate
    attach_projection up, r13 + Qwen3Layer.up, Qwen3Session.last_layer + Qwen3LayerProjections.up
.bind_down:
    attach_projection down, r13 + Qwen3Layer.down, Qwen3Session.last_layer + Qwen3LayerProjections.down
    lea rax, [r13 + Qwen3Layer.attn_out]
    mov [rbx + Qwen3Vulkan.attention_weight], rax
    mov [rbx + Qwen3Vulkan.device_index], r14
    test r15, r15
    jz .return
    mov rdi, rbx
    mov rsi, r12
    call qwen3_vulkan_enable_attention
    test rax, rax
    cmovz r15, rax
.return:
    mov rax, r15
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

; rdi = backend, rsi = sessão associada, sob posse exclusiva. Consome a
; matriz emprestada na tentativa de ativação. Sem pendência, retorna zero.
qwen3_vulkan_enable_attention:
    mov rax, [rdi + Qwen3Vulkan.attention_weight]
    test rax, rax
    jz .done
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov qword [rbx + Qwen3Vulkan.attention_weight], 0
    lea rdi, [rbx + Qwen3Vulkan.attn_out]
    mov rsi, rax
    mov edx, [rbx + Qwen3Vulkan.device_index]
    xor ecx, ecx
    lea r8, [rbx + Qwen3Vulkan.device]
    mov r9d, [rbx + Qwen3Vulkan.skip_bf16]
    call bind_projection
    test rax, rax
    jnz .return
    lea rcx, [rbx + Qwen3Vulkan.attn_out]
    mov [r12 + Qwen3Session.last_layer + Qwen3LayerProjections.attn_out], rcx
.return:
    add rsp, 8
    pop r12
    pop rbx
.done:
    ret

; rdi = projeção zerada, rsi = matriz GGUF validada, edx = índice da GPU.
; rcx = origem opcional de uma segunda matriz com o mesmo layout e forma.
; r8 = contexto proprietário do dispositivo usado pela sessão.
; r9d = 1 para manter as projeções BF16 na CPU no modo automático.
; Abre o contexto com capacidades exatas e vincula os pesos uma vez.
bind_projection:
    test r9d, r9d
    jz .bind
    cmp dword [rsi + GgufWeight.dtype], GGUF_TENSOR_BF16
    jne .bind
    mov qword [rdi + Qwen3VulkanProjection.error], -ENOTSUP
    mov rax, -ENOTSUP
    ret
.bind:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rcx
    mov ecx, edx
    mov r9, r8

    mov rax, [r12 + GgufWeight.pitch]
    mul qword [r12 + GgufWeight.rows]
    test rdx, rdx
    jnz .overflow
    test r13, r13
    jz .align
    add rax, rax
    jc .overflow
.align:
    add rax, 3
    jc .overflow
    and rax, -4
    ; As dimensões ativas do modelo já são limitadas a uint32.
    mov r8, [r12 + GgufWeight.cols]
    shl r8, 2
    add rax, r8
    jc .overflow
    mov rdx, [r12 + GgufWeight.rows]
    shl rdx, 2
    test r13, r13
    jz .init
    add rdx, rdx

.init:
    mov [rbx + Qwen3VulkanProjection.output_bytes], rdx
    lea rdi, [rbx + Qwen3VulkanProjection.matrix]
    mov rsi, rax
    mov r8d, [r12 + GgufWeight.dtype]
    call vk_matvec_init_sized_shared_program
    test rax, rax
    jnz .return
    lea rdi, [rbx + Qwen3VulkanProjection.matrix]
    mov rsi, [r12 + GgufWeight.data]
    test r13, r13
    jz .bind_single
    mov rdx, r13
    mov rcx, [r12 + GgufWeight.rows]
    mov r8, [r12 + GgufWeight.cols]
    call vk_matvec_bind_matrix_pair
    jmp .bound
.bind_single:
    mov rdx, [r12 + GgufWeight.rows]
    mov rcx, [r12 + GgufWeight.cols]
    call vk_matvec_bind_matrix
.bound:
    test rax, rax
    jnz .release_matrix
    lea rcx, [project_bound]
    mov [rbx + Qwen3VulkanProjection.project], rcx
    jmp .return
.release_matrix:
    ; Ainda não houve submissão. Libera os mapas antes do fallback na CPU.
    mov r13, rax
    lea rdi, [rbx + Qwen3VulkanProjection.matrix]
    call vk_matvec_destroy
    mov rax, r13
    jmp .return
.overflow:
    mov rax, -EOVERFLOW
.return:
    mov [rbx + Qwen3VulkanProjection.error], rax
    pop r13
    pop r12
    pop rbx
    ret

; rdi = projeção, rsi = destino FP32, rdx = ativação FP32.
; A primeira falha desativa novas submissões deste contexto. Em timeout,
; a faixa em voo continua no contexto até destroy. Retorna 0 ou erro.
project_bound:
    mov rax, [rdi + Qwen3VulkanProjection.error]
    test rax, rax
    jnz .disabled
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    lea rdi, [rbx + Qwen3VulkanProjection.matrix]
    mov rsi, rdx
    call vk_matvec_submit_bound
    test rax, rax
    jnz .record_error
    lea rdi, [rbx + Qwen3VulkanProjection.matrix]
    mov rsi, r12
    mov rdx, [rbx + Qwen3VulkanProjection.output_bytes]
    mov rcx, QWEN3_VULKAN_WAIT_NS
    call vk_matvec_collect
    test rax, rax
    jnz .record_error
    inc qword [rbx + Qwen3VulkanProjection.completed]
    jmp .return
.record_error:
    mov [rbx + Qwen3VulkanProjection.error], rax
.return:
    add rsp, 8
    pop r12
    pop rbx
.disabled:
    ret

; rdi = backend exclusivo após destruir a sessão. Aceita backend zerado.
; Tenta liberar todos os contextos e permite repetir a chamada após erro.
qwen3_vulkan_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    push r12
    push r13
    mov rbx, rdi
    lea r13, [rdi + Qwen3Vulkan.paired_gate_up]
    xor r12d, r12d
.next:
    mov rdi, rbx
    call destroy_projection
    test r12, r12
    cmovz r12, rax
    add rbx, Qwen3VulkanProjection_size
    cmp rbx, r13
    jb .next
    mov rax, r12
    test rax, rax
    jnz .return
    ; O proprietário só pode ser liberado depois que todas as projeções saírem.
    lea rdi, [r13 + Qwen3Vulkan.device - Qwen3Vulkan.paired_gate_up]
    call vk_matvec_destroy_shared_device
    xor eax, eax
    mov rdi, r13
    mov ecx, (Qwen3Vulkan_size - Qwen3Vulkan.paired_gate_up) / 8
    rep stosq
.return:
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = projeção exclusiva. Aguarda a fila antes de liberar a memória.
destroy_projection:
    push rbx
    mov rbx, rdi
    lea rdi, [rbx + Qwen3VulkanProjection.matrix]
    call vk_matvec_destroy
    test rax, rax
    jnz .return
    mov rdi, rbx
    mov ecx, Qwen3VulkanProjection.matrix / 8
    rep stosq
.return:
    pop rbx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits

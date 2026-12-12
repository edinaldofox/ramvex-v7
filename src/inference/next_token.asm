bits 64
default rel

%include "linux.inc"
%include "dense_model.inc"
%include "dense_decode.inc"

extern arena_init, arena_alloc, arena_destroy
extern kv_cache_init, kv_cache_destroy, kv_cache_commit, kv_cache_rollback
extern transformer_block_f32_scalar, transformer_block_f32_scalar_draft
extern matvec_f32_scalar, argmax_f32_finite
global dense_decode_init:function, dense_decode_destroy:function
global dense_decode_prefill:function, dense_decode_push:function
global dense_model_next_token:function

struc NextTokenFrame
 .session: resb DenseDecodeF32_size
 .prediction: resq 1
 .result: resq 1
endstruc

section .rodata
mxcsr_default: dd 0x1f80

section .text

; rdi = sessão zerada, rsi = modelo mapeado, rdx = capacidade em tokens.
; rax = 0 ou -errno. O modelo fica emprestado durante a vida da sessão.
; A sessão requer posse exclusiva. Em falha, destroy pode ser repetido.
dense_decode_init:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    cmp qword [rsi + DenseModelF32.file + GgufFile.length], 0
    je .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, [rsi + DenseModelF32.positions]
    ja .full
    mov rax, [rdi + DenseDecodeF32.cache + KvCache.arena + Arena.base]
    or rax, [rdi + DenseDecodeF32.workspace + Arena.base]
    or rax, [rdi + DenseDecodeF32.kernel_scratch + Arena.base]
    or rax, [rdi + DenseDecodeF32.model]
    jnz .busy

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [r12 + DenseModelF32.block + TransformerBlockF32.width]
    mov r8, [r12 + DenseModelF32.vocabulary]
    mov r9, [r12 + DenseModelF32.block + TransformerBlockF32.hidden_width]
    mov rax, r14
    or rax, r8
    or rax, r9
    shr rax, 62
    jnz .size_overflow

    ; A arena dos kernels atende à atenção e à maior projeção.
    mov r15, r14
    add r15, r13
    jc .size_overflow
    mov rax, r15
    shr rax, 60
    jnz .size_overflow
    shl r15, 4
    shl r14, 2
    shl r8, 2
    shl r9, 2
    cmp r15, r8
    cmovb r15, r8
    cmp r15, r9
    cmovb r15, r9

    ; Ativação e logits precedem a região temporária do bloco.
    mov rbp, r14
    add rbp, r8
    jc .size_overflow
    mov rsi, rbp
    add rsi, r14
    jc .size_overflow
    add rsi, r14
    jc .size_overflow
    add rsi, r14
    jc .size_overflow
    add rsi, r9
    jc .size_overflow
    add rsi, 15
    jc .size_overflow

    lea rdi, [rbx + DenseDecodeF32.workspace]
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rbx + DenseDecodeF32.kernel_scratch]
    mov rsi, r15
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rbx + DenseDecodeF32.cache]
    mov rsi, r14
    mov edx, 16
    mov rcx, r13
    call kv_cache_init
    test rax, rax
    jnz .release
    lea rdi, [rbx + DenseDecodeF32.workspace]
    mov rsi, rbp
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release

    mov [rbx + DenseDecodeF32.activation], rax
    add rax, r14
    mov [rbx + DenseDecodeF32.logits], rax
    mov [rbx + DenseDecodeF32.model], r12
    xor eax, eax
    jmp .return
.release:
    mov r12, rax
    mov rdi, rbx
    call dense_decode_destroy
    test rax, rax
    cmovz rax, r12
    jmp .return
.size_overflow:
    mov rax, -EOVERFLOW
.return:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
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

; rdi = sessão. rax = 0 ou -errno. Aceita sessão zerada. Exige posse
; exclusiva. Uma liberação com erro preserva o mapa para nova tentativa.
dense_decode_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    xor r12d, r12d
    mov [rbx + DenseDecodeF32.model], r12
    mov [rbx + DenseDecodeF32.activation], r12
    mov [rbx + DenseDecodeF32.logits], r12
    lea rdi, [rbx + DenseDecodeF32.cache]
    call kv_cache_destroy
    mov r12, rax
    lea rdi, [rbx + DenseDecodeF32.kernel_scratch]
    call arena_destroy
    test r12, r12
    cmovz r12, rax
    lea rdi, [rbx + DenseDecodeF32.workspace]
    call arena_destroy
    test r12, r12
    cmovnz rax, r12
    add rsp, 8
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = sessão com cache vazio, rsi = vetor de IDs, rdx = quantidade,
; rcx = saída. Processa o prefixo inicial e projeta logits no último token.
; Valida a entrada toda antes do primeiro passo. Uma falha de cálculo
; preserva os passos anteriores e o ID de saída. Exige posse exclusiva.
dense_decode_prefill:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + DenseDecodeF32.model], 0
    je .invalid
    cmp qword [rdi + DenseDecodeF32.cache + KvCache.token_count], 0
    jne .busy
    cmp rdx, [rdi + DenseDecodeF32.cache + KvCache.token_capacity]
    ja .full
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov rdi, [rbx + DenseDecodeF32.model]
    call validate_prefix
    test rax, rax
    jnz .return

    xor r15d, r15d
.step:
    mov rdi, rbx
    mov rsi, [r12 + r15 * 8]
    xor edx, edx
    inc r15
    cmp r15, r13
    cmove rdx, r14
    call dense_decode_push
    test rax, rax
    jnz .return
    cmp r15, r13
    jb .step
.return:
    pop r15
    pop r14
    pop r13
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

; rdi = sessão, rsi = ID a consumir, rdx = saída opcional (zero omite logits).
; rax = 0 ou -errno. Exige posse exclusiva e saída gravável separada.
; Uma falha preserva o prefixo confirmado e a saída. Preserva MXCSR.
dense_decode_push:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    mov rax, [rdi + DenseDecodeF32.model]
    test rax, rax
    jz .invalid
    cmp rsi, [rax + DenseModelF32.vocabulary]
    jae .invalid
    mov rcx, [rdi + DenseDecodeF32.cache + KvCache.token_count]
    cmp rcx, [rdi + DenseDecodeF32.cache + KvCache.token_capacity]
    jae .full

    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbx, rdi
    mov r12, rax
    mov r13, rsi
    mov r14, rdx
    mov r15, [r12 + DenseModelF32.block + TransformerBlockF32.width]
    test r14, r14
    jz .embed_token
    mov rdi, r12
    mov rsi, r14
    call validate_output
    test rax, rax
    jnz .return

.embed_token:
    stmxcsr [rsp]
    ldmxcsr [mxcsr_default]
    imul r13, r15
    mov rsi, [r12 + DenseModelF32.token_embedding]
    lea rsi, [rsi + r13 * 4]
    mov rax, [rbx + DenseDecodeF32.cache + KvCache.token_count]
    imul rax, r15
    mov rdi, [r12 + DenseModelF32.position_embedding]
    lea rdi, [rdi + rax * 4]
    mov rdx, [rbx + DenseDecodeF32.activation]
    xor ecx, ecx
.embed:
    movss xmm0, [rsi + rcx * 4]
    addss xmm0, [rdi + rcx * 4]
    movss [rdx + rcx * 4], xmm0
    inc rcx
    cmp rcx, r15
    jb .embed

    lea rdi, [r12 + DenseModelF32.block]
    lea rsi, [rbx + DenseDecodeF32.cache]
    lea rdx, [rbx + DenseDecodeF32.workspace]
    lea rcx, [rbx + DenseDecodeF32.kernel_scratch]
    mov r8, [rbx + DenseDecodeF32.activation]
    mov r9, r8
    test r14, r14
    jnz .predict
    call transformer_block_f32_scalar
    jmp .restore_fpu
.predict:
    call transformer_block_f32_scalar_draft
    test rax, rax
    jnz .restore_fpu

    lea rdi, [rbx + DenseDecodeF32.kernel_scratch]
    mov rsi, [rbx + DenseDecodeF32.logits]
    mov rdx, [r12 + DenseModelF32.output_weight]
    mov rcx, [rbx + DenseDecodeF32.activation]
    mov r8, [r12 + DenseModelF32.vocabulary]
    mov r9, r15
    call matvec_f32_scalar
    test rax, rax
    jnz .discard_pair
    mov rdi, [rbx + DenseDecodeF32.logits]
    mov rsi, [r12 + DenseModelF32.vocabulary]
    call argmax_f32_finite
    mov r13, rax
    lea rdi, [rbx + DenseDecodeF32.cache]
    mov esi, 1
    call kv_cache_commit
    test rax, rax
    jnz .discard_pair
    mov [r14], r13
    jmp .restore_fpu
.discard_pair:
    mov [rsp + 8], rax
    lea rdi, [rbx + DenseDecodeF32.cache]
    call kv_cache_rollback
    test rax, rax
    cmovz rax, [rsp + 8]
.restore_fpu:
    ldmxcsr [rsp]
.return:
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
.full:
    mov rax, -ENOSPC
    ret

; rdi = modelo, rsi = IDs, rdx = quantidade, rcx = saída.
; Mantém a previsão avulsa com uma sessão temporária. rax = 0 ou -errno.
dense_model_next_token:
    push rbx
    push r12
    push r13
    push r14
    sub rsp, NextTokenFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    call validate_prefix
    test rax, rax
    jnz .return

    xor eax, eax
    lea rdi, [rsp + NextTokenFrame.session]
    mov ecx, DenseDecodeF32_size / 8
    rep stosq
    lea rdi, [rsp + NextTokenFrame.session]
    mov rsi, rbx
    mov rdx, r13
    call dense_decode_init
    test rax, rax
    jnz .release

    lea rdi, [rsp + NextTokenFrame.session]
    mov rsi, r12
    mov rdx, r13
    lea rcx, [rsp + NextTokenFrame.prediction]
    call dense_decode_prefill
.release:
    mov [rsp + NextTokenFrame.result], rax
    lea rdi, [rsp + NextTokenFrame.session]
    call dense_decode_destroy
    test rax, rax
    cmovz rax, [rsp + NextTokenFrame.result]
    test rax, rax
    jnz .return
    mov rdx, [rsp + NextTokenFrame.prediction]
    mov [r14], rdx
.return:
    add rsp, NextTokenFrame_size
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = modelo, rsi = IDs, rdx = quantidade, rcx = saída obrigatória.
validate_prefix:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    test sil, 7
    jnz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + DenseModelF32.file + GgufFile.length], 0
    je .invalid
    cmp qword [rdi + DenseModelF32.vocabulary], 0
    je .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, [rdi + DenseModelF32.positions]
    ja .full
    mov rax, rdx
    shr rax, 61
    jnz .overflow
    lea rax, [rsi + rdx * 8]
    cmp rax, rsi
    jb .overflow

    mov r8, [rdi + DenseModelF32.vocabulary]
    xor eax, eax
.id:
    cmp [rsi + rax * 8], r8
    jae .invalid
    inc rax
    cmp rax, rdx
    jb .id
    mov rsi, rcx
    jmp validate_output
.invalid:
    mov rax, -EINVAL
    ret
.full:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = modelo válido, rsi = endereço obrigatório do ID de saída.
validate_output:
    test rsi, rsi
    jz .invalid
    test sil, 7
    jnz .invalid
    lea rax, [rsi + 8]
    cmp rax, rsi
    jb .overflow
    mov rdx, [rdi + DenseModelF32.file + GgufFile.base]
    mov rcx, [rdi + DenseModelF32.file + GgufFile.length]
    add rcx, rdx
    cmp rsi, rcx
    jae .valid
    cmp rax, rdx
    ja .invalid
.valid:
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

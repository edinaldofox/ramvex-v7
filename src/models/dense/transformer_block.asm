bits 64
default rel

%include "linux.inc"
%include "structures.inc"
%include "transformer.inc"

extern arena_checkpoint, arena_alloc, arena_rollback
extern kv_cache_checkpoint, kv_cache_append, kv_cache_commit, kv_cache_rollback
extern matvec_f32_scalar, attention_f32_scalar_draft, exp_nonpositive
global transformer_block_f32_scalar:function
global transformer_block_f32_scalar_draft:function
global rmsnorm_f32_scalar:function, add_residual_f32_scalar:function, swiglu_f32_scalar:function

struc BlockFrame
 .output: resq 1
 .width_bytes: resq 1
 .workspace_bytes: resq 1
 .work: resq 1
 .query: resq 1
 .key: resq 1
 .hidden: resq 1
 .failure: resq 1
 .mxcsr: resd 1
 .draft: resd 1
endstruc

; Projeta um vetor temporário usando uma matriz do descritor de pesos.
%macro project 5
    mov rdi, r14
    mov rsi, [rsp + BlockFrame.%1]
    mov rdx, [rbx + TransformerBlockF32.%2]
    mov rcx, [rsp + BlockFrame.%3]
    mov r8, %4
    mov r9, %5
    call matvec_f32_scalar
    test rax, rax
    jnz .calculation_error
%endmacro

section .rodata
mxcsr_default: dd 0x1f80

align 8
swiglu_one: dq 1.0

section .text

; SysV AMD64: rdi = pesos, rsi = cache KV, rdx = arena do bloco,
; rcx = arena dos kernels, r8 = entrada FP32, r9 = saída FP32.
; rax = 0 ou -errno. O chamador possui as arenas e o cache exclusivamente.
; Pesos e entrada permanecem válidos durante a chamada. A saída pode
; sobrepor a entrada. Os pares anteriores, a saída e os cursores são
; preservados em caso de erro. Preserva os registradores não voláteis e MXCSR.
transformer_block_f32_scalar:
    xor r10d, r10d
    jmp block_forward

; Mesmos argumentos. No sucesso deixa um par provisório e entrega a
; ativação. O chamador fecha a transação do KV após verificar os logits.
transformer_block_f32_scalar_draft:
    mov r10d, 1
block_forward:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    test rdx, rdx
    jz .invalid
    test rcx, rcx
    jz .invalid
    mov rax, rdi
    or rax, rsi
    or rax, rdx
    or rax, rcx
    test al, 7
    jnz .invalid
    lea rax, [rsi + KvCache.arena]
    cmp rdx, rax
    je .invalid
    cmp rcx, rax
    je .invalid
    cmp rdx, rcx
    je .invalid
    test r8, r8
    jz .invalid
    test r9, r9
    jz .invalid
    mov rax, r8
    or rax, r9
    test al, 3
    jnz .invalid

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, BlockFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    mov [rsp + BlockFrame.output], r9
    mov [rsp + BlockFrame.draft], r10d

    mov rbp, [rbx + TransformerBlockF32.width]
    mov r8, [rbx + TransformerBlockF32.hidden_width]
    test rbp, rbp
    jz .bad_configuration
    test r8, r8
    jz .bad_configuration
    mov rax, rbp
    or rax, r8
    shr rax, 62
    jnz .overflow
    mov eax, [rbx + TransformerBlockF32.epsilon]
    test eax, eax
    jle .bad_configuration
    cmp eax, 0x7f800000
    jae .bad_configuration
    lea rdx, [rbp * 4]
    mov [rsp + BlockFrame.width_bytes], rdx
    cmp qword [r12 + KvCache.token_capacity], 0
    je .bad_configuration
    cmp rdx, [r12 + KvCache.vector_bytes]
    jne .bad_configuration
    lea rax, [r15 + rdx]
    cmp rax, r15
    jb .overflow
    lea rax, [r9 + rdx]
    cmp rax, r9
    jb .overflow
    mov rcx, [r12 + KvCache.arena + Arena.base]
    mov rsi, [r12 + KvCache.arena + Arena.capacity]
    add rsi, rcx
    cmp r9, rsi
    jae .workspace_size
    cmp rax, rcx
    ja .bad_configuration

.workspace_size:
    mov rax, rdx
    add rax, rdx
    jc .overflow
    add rax, rdx
    jc .overflow
    lea rcx, [r8 * 4]
    add rax, rcx
    jc .overflow
    mov [rsp + BlockFrame.workspace_bytes], rax
    mov rax, [r12 + KvCache.token_count]
    cmp rax, [r12 + KvCache.token_capacity]
    jae .full

    mov rdi, r13
    call arena_checkpoint
    test rax, rax
    jnz .return
    mov rdi, r13
    mov rsi, [rsp + BlockFrame.workspace_bytes]
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release_workspace
    mov rcx, [rsp + BlockFrame.width_bytes]
    mov [rsp + BlockFrame.work], rax
    add rax, rcx
    mov [rsp + BlockFrame.query], rax
    add rax, rcx
    mov [rsp + BlockFrame.key], rax
    add rax, rcx
    mov [rsp + BlockFrame.hidden], rax

    mov rdi, r12
    call kv_cache_checkpoint
    test rax, rax
    jnz .release_workspace
    stmxcsr [rsp + BlockFrame.mxcsr]
    ldmxcsr [mxcsr_default]

    mov rdi, [rsp + BlockFrame.work]
    mov rsi, r15
    mov rdx, [rbx + TransformerBlockF32.attention_norm]
    mov rcx, rbp
    mov r8d, [rbx + TransformerBlockF32.epsilon]
    call rmsnorm_f32_scalar
    test rax, rax
    jnz .calculation_error
    project query, wq, work, rbp, rbp
    project key, wk, work, rbp, rbp
    ; A última projeção pode substituir a entrada normalizada pelo vetor V.
    project work, wv, work, rbp, rbp

    mov rdi, r12
    mov rsi, [rsp + BlockFrame.key]
    mov rdx, [rsp + BlockFrame.work]
    mov rcx, [rsp + BlockFrame.width_bytes]
    call kv_cache_append
    test rax, rax
    jnz .calculation_error
    mov rdi, r12
    mov rsi, r14
    mov rdx, [rsp + BlockFrame.query]
    mov rcx, rdx
    mov r8, [r12 + KvCache.token_count]
    mov r9, rbp
    call attention_f32_scalar_draft
    test rax, rax
    jnz .calculation_error

    ; Após append, o espaço que continha K pode receber o primeiro resíduo.
    project key, wo, query, rbp, rbp
    mov rdi, [rsp + BlockFrame.key]
    mov rsi, r15
    mov rdx, rbp
    call add_residual_f32_scalar
    test rax, rax
    jnz .calculation_error

    mov rdi, [rsp + BlockFrame.work]
    mov rsi, [rsp + BlockFrame.key]
    mov rdx, [rbx + TransformerBlockF32.feed_forward_norm]
    mov rcx, rbp
    mov r8d, [rbx + TransformerBlockF32.epsilon]
    call rmsnorm_f32_scalar
    test rax, rax
    jnz .calculation_error
    project hidden, w1, work, [rbx + TransformerBlockF32.hidden_width], rbp

    mov rdi, [rsp + BlockFrame.hidden]
    mov rdx, [rbx + TransformerBlockF32.hidden_width]
    xor ecx, ecx
    xorps xmm1, xmm1
.relu:
    movss xmm0, [rdi + rcx * 4]
    maxss xmm0, xmm1
    movss [rdi + rcx * 4], xmm0
    inc rcx
    cmp rcx, rdx
    jb .relu
    project work, w2, hidden, rbp, [rbx + TransformerBlockF32.hidden_width]
    mov rdi, [rsp + BlockFrame.work]
    mov rsi, [rsp + BlockFrame.key]
    mov rdx, rbp
    call add_residual_f32_scalar
    test rax, rax
    jnz .calculation_error

    ldmxcsr [rsp + BlockFrame.mxcsr]
    cmp dword [rsp + BlockFrame.draft], 0
    jne .publish_activation
    mov rdi, r12
    mov esi, 1
    call kv_cache_commit
    test rax, rax
    jnz .discard_pair
.publish_activation:
    mov rdi, [rsp + BlockFrame.output]
    mov rsi, [rsp + BlockFrame.work]
    mov rcx, rbp
    rep movsd
    jmp .release_workspace

.calculation_error:
    ldmxcsr [rsp + BlockFrame.mxcsr]
.discard_pair:
    mov [rsp + BlockFrame.failure], rax
    mov rdi, r12
    call kv_cache_rollback
    test rax, rax
    cmovz rax, [rsp + BlockFrame.failure]
.release_workspace:
    mov [rsp + BlockFrame.failure], rax
    mov rdi, r13
    call arena_rollback
    test rax, rax
    cmovz rax, [rsp + BlockFrame.failure]
.return:
    add rsp, BlockFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.bad_configuration:
    mov rax, -EINVAL
    jmp .return
.overflow:
    mov rax, -EOVERFLOW
    jmp .return
.full:
    mov rax, -ENOSPC
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret

; rdi = temporal de saída, rsi = entrada, rdx = escala, rcx = largura,
; r8d = epsilon FP32 positivo. rax = 0 ou -errno. Usa o MXCSR do bloco.
rmsnorm_f32_scalar:
    test rdx, rdx
    jz .invalid
    test dl, 3
    jnz .invalid
    lea rax, [rdx + rcx * 4]
    cmp rax, rdx
    jb .overflow
    xorpd xmm0, xmm0
    xor eax, eax
.squares:
    cvtss2sd xmm1, [rsi + rax * 4]
    mulsd xmm1, xmm1
    addsd xmm0, xmm1
    inc rax
    cmp rax, rcx
    jb .squares
    cvtsi2sd xmm1, rcx
    divsd xmm0, xmm1
    movd xmm1, r8d
    cvtss2sd xmm1, xmm1
    addsd xmm0, xmm1
    sqrtsd xmm0, xmm0

    xor eax, eax
.normalize:
    cvtss2sd xmm1, [rsi + rax * 4]
    divsd xmm1, xmm0
    cvtss2sd xmm2, [rdx + rax * 4]
    mulsd xmm1, xmm2
    cvtsd2ss xmm1, xmm1
    movd r8d, xmm1
    and r8d, 0x7f800000
    cmp r8d, 0x7f800000
    je .nonfinite
    movss [rdi + rax * 4], xmm1
    inc rax
    cmp rax, rcx
    jb .normalize
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret
.nonfinite:
    mov rax, -ERANGE
    ret

; rdi = temporal de destino, rsi = resíduo, rdx = largura. rax = 0 ou -ERANGE.
; Usa o MXCSR do bloco. O temporário só é publicado quando o bloco termina.
add_residual_f32_scalar:
    xor ecx, ecx
.component:
    movss xmm0, [rdi + rcx * 4]
    addss xmm0, [rsi + rcx * 4]
    movd eax, xmm0
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    movss [rdi + rcx * 4], xmm0
    inc rcx
    cmp rcx, rdx
    jb .component
    xor eax, eax
    ret
.nonfinite:
    mov rax, -ERANGE
    ret

; rdi = gate FP32, rsi = up FP32, rdx = largura positiva. Substitui gate por
; SiLU(gate) * up, usando exp(-|gate|) para evitar overflow em exp.
swiglu_f32_scalar:
    sub rsp, 8
    mov r9, rdx
    xor r8d, r8d
.component:
    cvtss2sd xmm3, [rdi + r8 * 4]
    movq rax, xmm3
    bts rax, 63
    movq xmm0, rax
    call exp_nonpositive
    xorpd xmm5, xmm5
    ucomisd xmm3, xmm5
    jae .denominator
    mulsd xmm3, xmm0
.denominator:
    addsd xmm0, [swiglu_one]
    divsd xmm3, xmm0
    cvtss2sd xmm4, [rsi + r8 * 4]
    mulsd xmm3, xmm4
    cvtsd2ss xmm3, xmm3
    movd eax, xmm3
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    movss [rdi + r8 * 4], xmm3
    inc r8
    cmp r8, r9
    jb .component
    xor eax, eax
    add rsp, 8
    ret
.nonfinite:
    mov rax, -ERANGE
    add rsp, 8
    ret

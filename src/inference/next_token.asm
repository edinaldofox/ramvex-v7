bits 64
default rel

%include "linux.inc"
%include "structures.inc"
%include "dense_model.inc"

extern arena_init, arena_alloc, arena_destroy
extern kv_cache_init, kv_cache_destroy
extern transformer_block_f32_scalar, matvec_f32_scalar
global dense_model_next_token:function

struc NextTokenFrame
 .cache: resb KvCache_size
 .workspace: resb Arena_size
 .kernel_scratch: resb Arena_size
 .width_bytes: resq 1
 .prefix_bytes: resq 1
 .workspace_capacity: resq 1
 .kernel_capacity: resq 1
 .activation: resq 1
 .logits: resq 1
 .next_token: resq 1
 .result: resq 1
 .mxcsr: resd 1
 .pad: resd 1
endstruc

%macro release_resource 2
    lea rdi, [rsp + NextTokenFrame.%1]
    call %2
    cmp qword [rsp + NextTokenFrame.result], 0
    jne %%keep_result
    mov [rsp + NextTokenFrame.result], rax
%%keep_result:
%endmacro

section .rodata
mxcsr_default: dd 0x1f80

section .text

; rdi = modelo mapeado, rsi = IDs uint64_t, rdx = quantidade, rcx = ID de saída.
; rax = 0 ou -errno. Processa um prefixo e escolhe o menor ID com logit máximo.
; O chamador mantém pesos e IDs vivos durante a chamada. Cache e temporários
; são privados por chamada. Erros preservam a saída. ABI SysV AMD64.
dense_model_next_token:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    test rcx, rcx
    jz .invalid
    mov rax, rdi
    or rax, rsi
    or rax, rcx
    test al, 7
    jnz .invalid
    cmp qword [rdi + DenseModelF32.file + GgufFile.length], 0
    je .invalid
    cmp qword [rdi + DenseModelF32.vocabulary], 0
    je .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, [rdi + DenseModelF32.positions]
    ja .too_long
    mov rax, rdx
    shr rax, 61
    jnz .overflow
    lea rax, [rsi + rdx * 8]
    cmp rax, rsi
    jb .overflow
    lea rax, [rcx + 8]
    cmp rax, rcx
    jb .overflow

    mov r9, [rdi + DenseModelF32.file + GgufFile.base]
    mov r10, r9
    add r10, [rdi + DenseModelF32.file + GgufFile.length]
    cmp rcx, r10
    jae .check_ids
    cmp rax, r9
    ja .invalid
.check_ids:
    mov r8, [rdi + DenseModelF32.vocabulary]
    xor eax, eax
.id:
    cmp [rsi + rax * 8], r8
    jae .invalid
    inc rax
    cmp rax, rdx
    jb .id

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, NextTokenFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov rbp, [rbx + DenseModelF32.block + TransformerBlockF32.width]
    mov rdi, rsp
    mov ecx, NextTokenFrame_size / 8
    xor eax, eax
    rep stosq

    mov r8, [rbx + DenseModelF32.vocabulary]
    mov r9, [rbx + DenseModelF32.block + TransformerBlockF32.hidden_width]
    mov rax, rbp
    or rax, r8
    or rax, r9
    shr rax, 62
    jnz .size_overflow
    lea rdx, [rbp * 4]
    mov [rsp + NextTokenFrame.width_bytes], rdx
    shl r8, 2
    shl r9, 2

    ; A ativação e os logits precedem o temporário do bloco na mesma arena.
    mov rax, rdx
    add rax, r8
    jc .size_overflow
    mov [rsp + NextTokenFrame.prefix_bytes], rax
    add rax, rdx
    jc .size_overflow
    add rax, rdx
    jc .size_overflow
    add rax, rdx
    jc .size_overflow
    add rax, r9
    jc .size_overflow
    add rax, 15
    jc .size_overflow
    mov [rsp + NextTokenFrame.workspace_capacity], rax

    ; A arena interna atende tanto à atenção quanto à maior projeção.
    mov rcx, rbp
    add rcx, r13
    jc .size_overflow
    mov rax, rcx
    shr rax, 60
    jnz .size_overflow
    shl rcx, 4
    cmp rcx, r8
    cmovb rcx, r8
    cmp rcx, r9
    cmovb rcx, r9
    mov [rsp + NextTokenFrame.kernel_capacity], rcx

    lea rdi, [rsp + NextTokenFrame.workspace]
    mov rsi, [rsp + NextTokenFrame.workspace_capacity]
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + NextTokenFrame.kernel_scratch]
    mov rsi, [rsp + NextTokenFrame.kernel_capacity]
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + NextTokenFrame.cache]
    mov rsi, [rsp + NextTokenFrame.width_bytes]
    mov edx, 16
    mov rcx, r13
    call kv_cache_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + NextTokenFrame.workspace]
    mov rsi, [rsp + NextTokenFrame.prefix_bytes]
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release
    mov [rsp + NextTokenFrame.activation], rax
    add rax, [rsp + NextTokenFrame.width_bytes]
    mov [rsp + NextTokenFrame.logits], rax

    stmxcsr [rsp + NextTokenFrame.mxcsr]
    ldmxcsr [mxcsr_default]
    xor r15d, r15d
.position:
    mov rax, [r12 + r15 * 8]
    imul rax, rbp
    mov rsi, [rbx + DenseModelF32.token_embedding]
    lea rsi, [rsi + rax * 4]
    mov rax, r15
    imul rax, rbp
    mov rdi, [rbx + DenseModelF32.position_embedding]
    lea rdi, [rdi + rax * 4]
    mov rdx, [rsp + NextTokenFrame.activation]
    xor ecx, ecx
.embed:
    movss xmm0, [rsi + rcx * 4]
    addss xmm0, [rdi + rcx * 4]
    movss [rdx + rcx * 4], xmm0
    inc rcx
    cmp rcx, rbp
    jb .embed

    lea rdi, [rbx + DenseModelF32.block]
    lea rsi, [rsp + NextTokenFrame.cache]
    lea rdx, [rsp + NextTokenFrame.workspace]
    lea rcx, [rsp + NextTokenFrame.kernel_scratch]
    mov r8, [rsp + NextTokenFrame.activation]
    mov r9, r8
    call transformer_block_f32_scalar
    test rax, rax
    jnz .restore_fpu
    inc r15
    cmp r15, r13
    jb .position

    lea rdi, [rsp + NextTokenFrame.kernel_scratch]
    mov rsi, [rsp + NextTokenFrame.logits]
    mov rdx, [rbx + DenseModelF32.output_weight]
    mov rcx, [rsp + NextTokenFrame.activation]
    mov r8, [rbx + DenseModelF32.vocabulary]
    mov r9, rbp
    call matvec_f32_scalar
    test rax, rax
    jnz .restore_fpu
    mov rsi, [rsp + NextTokenFrame.logits]
    mov rdx, [rbx + DenseModelF32.vocabulary]
    movss xmm0, [rsi]
    xor eax, eax
    mov ecx, 1
.argmax:
    cmp rcx, rdx
    jae .selected
    movss xmm1, [rsi + rcx * 4]
    ucomiss xmm1, xmm0
    jbe .advance
    movaps xmm0, xmm1
    mov rax, rcx
.advance:
    inc rcx
    jmp .argmax
.selected:
    mov [rsp + NextTokenFrame.next_token], rax
    xor eax, eax
.restore_fpu:
    ldmxcsr [rsp + NextTokenFrame.mxcsr]
.release:
    mov [rsp + NextTokenFrame.result], rax
    release_resource cache, kv_cache_destroy
    release_resource kernel_scratch, arena_destroy
    release_resource workspace, arena_destroy
    mov rax, [rsp + NextTokenFrame.result]
    test rax, rax
    jnz .return
    mov rdx, [rsp + NextTokenFrame.next_token]
    mov [r14], rdx
.return:
    add rsp, NextTokenFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.size_overflow:
    mov rax, -EOVERFLOW
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret
.too_long:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

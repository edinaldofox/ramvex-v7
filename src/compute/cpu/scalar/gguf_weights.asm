bits 64
default rel

%include "linux.inc"
%include "gguf.inc"

extern matvec_f32_scalar, matvec_q8_0_scalar
global gguf_weight_row_f32:function, gguf_weight_matvec_f32:function
global gguf_weight_row_supported:function
global gguf_weight_matvec_pair_f32:function

section .rodata
fp16_subnormal_unit: dd 0x33800000 ; 2^-24

section .text

; edi = GGML type. eax = 1 para tipos com conversão para FP32.
gguf_weight_row_supported:
    xor eax, eax
    cmp edi, GGUF_TENSOR_BF16
    ja .return
    mov edx, (1 << GGUF_TENSOR_F32) | (1 << GGUF_TENSOR_F16) | (1 << GGUF_TENSOR_BF16) | (1 << GGUF_TENSOR_Q4_0) | (1 << GGUF_TENSOR_Q8_0) | (1 << GGUF_TENSOR_Q4_K) | (1 << GGUF_TENSOR_Q5_K) | (1 << GGUF_TENSOR_Q6_K)
    bt edx, edi
    setc al
.return:
    ret

; rdi = destino FP32, rsi = matriz validada, rdx = linha válida.
; O destino é temporário e separado da matriz. Pode conter valores não finitos
; quando os pesos estão corrompidos. O consumidor valida o resultado da operação.
gguf_weight_row_f32:
    mov rcx, [rsi + GgufWeight.cols]
    mov r8d, [rsi + GgufWeight.dtype]
    imul rdx, [rsi + GgufWeight.pitch]
    add rdx, [rsi + GgufWeight.data]
    mov rsi, rdx
    test r8d, r8d
    jnz .encoded
    rep movsd
    ret
.encoded:
    cmp r8d, GGUF_TENSOR_BF16
    je .bf16
    push rbx
    push r12
    push r13
    mov rbx, rcx
    cmp r8d, GGUF_TENSOR_Q8_0
    je .q8_block
    cmp r8d, GGUF_TENSOR_Q4_0
    je .q4_0_block
    cmp r8d, GGUF_TENSOR_Q4_K
    je .q4_k
    cmp r8d, GGUF_TENSOR_Q5_K
    je .q5_k
    cmp r8d, GGUF_TENSOR_Q6_K
    je .q6_block
.fp16:
    movzx eax, word [rsi]
    call fp16_to_f32
    movss [rdi], xmm0
    add rsi, 2
    add rdi, 4
    dec rbx
    jnz .fp16
    jmp .done
.bf16:
    movzx eax, word [rsi]
    shl eax, 16
    mov [rdi], eax
    add rsi, 2
    add rdi, 4
    dec rcx
    jnz .bf16
    ret
.q8_block:
    movzx eax, word [rsi]
    call fp16_to_f32
    add rsi, GGUF_Q8_0_SCALE_BYTES
    mov ecx, GGUF_Q8_0_BLOCK_ELEMENTS
.q8_element:
    movsx eax, byte [rsi]
    cvtsi2ss xmm1, eax
    mulss xmm1, xmm0
    movss [rdi], xmm1
    inc rsi
    add rdi, 4
    dec ecx
    jnz .q8_element
    sub rbx, GGUF_Q8_0_BLOCK_ELEMENTS
    jnz .q8_block
    jmp .done

.q4_0_block:
    movzx eax, word [rsi]
    call fp16_to_f32
    xor ecx, ecx
.q4_0_element:
    movzx eax, byte [rsi + rcx + 2]
    mov edx, eax
    and eax, 15
    shr edx, 4
    sub eax, 8
    sub edx, 8
    cvtsi2ss xmm1, eax
    cvtsi2ss xmm2, edx
    mulss xmm1, xmm0
    mulss xmm2, xmm0
    movss [rdi + rcx * 4], xmm1
    movss [rdi + rcx * 4 + 64], xmm2
    inc ecx
    cmp ecx, 16
    jb .q4_0_element
    add rsi, GGUF_Q4_0_BLOCK_BYTES
    add rdi, GGUF_Q8_0_BLOCK_ELEMENTS * 4
    sub rbx, GGUF_Q8_0_BLOCK_ELEMENTS
    jnz .q4_0_block
    jmp .done

; Q4_K e Q5_K compartilham escalas. Q5_K adiciona 32 bytes de bits altos.
.q4_k:
    mov r13d, GGUF_Q4_K_BLOCK_BYTES
    jmp .k45_block
.q5_k:
    mov r13d, GGUF_Q5_K_BLOCK_BYTES
.k45_block:
    movzx eax, word [rsi]
    call fp16_to_f32
    movaps xmm4, xmm0
    movzx eax, word [rsi + 2]
    call fp16_to_f32
    movaps xmm5, xmm0
    xor r8d, r8d
.q4_group:
    movzx eax, byte [rsi + r8 + 4]
    movzx edx, byte [rsi + r8 + 8]
    cmp r8d, 4
    jae .q4_split_scales
    and eax, 63
    and edx, 63
    jmp .q4_scales_ready
.q4_split_scales:
    movzx ecx, byte [rsi + r8]
    shr ecx, 6
    shl ecx, 4
    mov r9d, edx
    and r9d, 15
    or ecx, r9d
    shr eax, 6
    shl eax, 4
    shr edx, 4
    or edx, eax
    mov eax, ecx
.q4_scales_ready:
    cvtsi2ss xmm2, eax
    mulss xmm2, xmm4
    cvtsi2ss xmm3, edx
    mulss xmm3, xmm5
    mov eax, r8d
    and eax, -2
    shl eax, 4
    lea r9, [rsi + rax + 16]
    mov ecx, r8d
    and ecx, 1
    shl ecx, 2
    mov edx, 32
    cmp r13d, GGUF_Q4_K_BLOCK_BYTES
    je .q4_k_element
    lea r10, [rsi + 16]
    add r9, 32
.q5_k_element:
    movzx eax, byte [r9]
    shr eax, cl
    and eax, 15
    movzx r11d, byte [r10]
    bt r11d, r8d
    sbb r11d, r11d
    and r11d, 16
    or eax, r11d
    cvtsi2ss xmm0, eax
    mulss xmm0, xmm2
    subss xmm0, xmm3
    movss [rdi], xmm0
    inc r9
    inc r10
    add rdi, 4
    dec edx
    jnz .q5_k_element
    jmp .k45_next_group
.q4_k_element:
    movzx eax, byte [r9]
    shr eax, cl
    and eax, 15
    cvtsi2ss xmm0, eax
    mulss xmm0, xmm2
    subss xmm0, xmm3
    movss [rdi], xmm0
    inc r9
    add rdi, 4
    dec edx
    jnz .q4_k_element
.k45_next_group:
    inc r8d
    cmp r8d, 8
    jb .q4_group
    add rsi, r13
    sub rbx, GGUF_K_BLOCK_ELEMENTS
    jnz .k45_block
    jmp .done

; Q6_K. Dois conjuntos de 128 elementos compartilham d.
.q6_block:
    movzx eax, word [rsi + 208]
    call fp16_to_f32
    movaps xmm4, xmm0
    mov r12, rsi
    lea r13, [rsi + 128]
    lea r10, [rsi + 192]
.q6_half:
    xor r8d, r8d
.q6_group:
    xor r9d, r9d
    mov eax, r8d
    and eax, 1
    shl eax, 5
    lea rdx, [r12 + rax]
.q6_element:
    movzx eax, byte [rdx + r9]
    mov ecx, r8d
    and ecx, 2
    shl ecx, 1
    shr eax, cl
    and eax, 15
    movzx r11d, byte [r13 + r9]
    lea ecx, [r8 * 2]
    shr r11d, cl
    and r11d, 3
    shl r11d, 4
    or eax, r11d
    sub eax, 32
    mov r11d, r9d
    shr r11d, 4
    add r11d, ecx
    movsx r11d, byte [r10 + r11]
    imul eax, r11d
    cvtsi2ss xmm0, eax
    mulss xmm0, xmm4
    movss [rdi], xmm0
    add rdi, 4
    inc r9d
    cmp r9d, 32
    jb .q6_element
    inc r8d
    cmp r8d, 4
    jb .q6_group
    add r12, 64
    add r13, 32
    add r10, 8
    lea rcx, [rsi + 128]
    cmp r12, rcx
    jb .q6_half
    add rsi, GGUF_Q6_K_BLOCK_BYTES
    sub rbx, GGUF_K_BLOCK_ELEMENTS
    jnz .q6_block
.done:
    pop r13
    pop r12
    pop rbx
    ret

; eax = binário16. Preserva os registradores além de eax, ecx e xmm0.
fp16_to_f32:
    mov ecx, eax
    shl ecx, 16
    and ecx, 0x80000000
    and eax, 0x7fff
    cmp eax, 0x7c00
    jae .special
    cmp eax, 0x0400
    jb .small
    shl eax, 13
    add eax, (127 - 15) << 23
    jmp .sign
.special:
    and eax, 0x03ff
    shl eax, 13
    or eax, 0x7f800000
    jmp .sign
.small:
    cvtsi2ss xmm0, eax
    mulss xmm0, [fp16_subnormal_unit]
    movd eax, xmm0
.sign:
    or eax, ecx
    movd xmm0, eax
    ret

; rdi = arena, rsi = destino privado, rdx = matriz, rcx = entrada FP32,
; r8 = temporário para uma linha FP32. Destino, entrada e linha são distintos.
; A matriz já foi validada. Usa MXCSR padrão no caminho de desquantização.
gguf_weight_matvec_f32:
    mov r10, rdx
    mov r9, [r10 + GgufWeight.cols]
    cmp qword [r10 + GgufWeight.dtype], GGUF_TENSOR_F32
    je .f32
    cmp qword [r10 + GgufWeight.dtype], GGUF_TENSOR_Q8_0
    je .q8
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, r10
    mov r12, rsi
    mov r13, rcx
    mov r14, r8
    xor r15d, r15d
.row:
    mov rdi, r14
    mov rsi, rbx
    mov rdx, r15
    call gguf_weight_row_f32
    mov rdx, [rbx + GgufWeight.cols]
    xorps xmm0, xmm0
    xor ecx, ecx
.dot:
    movss xmm1, [r14 + rcx * 4]
    mulss xmm1, [r13 + rcx * 4]
    addss xmm0, xmm1
    inc rcx
    cmp rcx, rdx
    jb .dot
    movd eax, xmm0
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    movss [r12 + r15 * 4], xmm0
    inc r15
    cmp r15, [rbx + GgufWeight.rows]
    jb .row
    xor eax, eax
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.f32:
    mov r8, [r10 + GgufWeight.rows]
    mov rdx, [r10 + GgufWeight.data]
    jmp matvec_f32_scalar
.q8:
    mov r8, [r10 + GgufWeight.rows]
    mov rdx, [r10 + GgufWeight.data]
    jmp matvec_q8_0_scalar
.nonfinite:
    mov rax, -ERANGE
    jmp .return

; Mesma ABI do matvec, com duas entradas e duas saídas contíguas. Lê
; cada linha uma vez e mantém a ordem escalar de soma de cada posição.
; Os quatro vetores e o temporário são privados e distintos. MXCSR padrão.
gguf_weight_matvec_pair_f32:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbx, rdx
    mov r12, rsi
    mov r13, rcx
    mov r14, r8
    xor r15d, r15d
    mov rax, [rbx + GgufWeight.rows]
    lea rax, [r12 + rax * 4]
    mov [rsp], rax
    mov rax, [rbx + GgufWeight.cols]
    lea rax, [r13 + rax * 4]
    mov [rsp + 8], rax
.row:
    mov r8, r14
    cmp qword [rbx + GgufWeight.dtype], GGUF_TENSOR_F32
    je .f32
    mov rdi, r14
    mov rsi, rbx
    mov rdx, r15
    call gguf_weight_row_f32
    mov r8, r14
    jmp .prepare
.f32:
    mov r8, [rbx + GgufWeight.pitch]
    imul r8, r15
    add r8, [rbx + GgufWeight.data]
.prepare:
    mov r9, [rsp + 8]
    mov rdx, [rbx + GgufWeight.cols]
    xorps xmm0, xmm0
    xorps xmm1, xmm1
    xor ecx, ecx
.dot:
    movss xmm2, [r8 + rcx * 4]
    movaps xmm3, xmm2
    mulss xmm2, [r13 + rcx * 4]
    mulss xmm3, [r9 + rcx * 4]
    addss xmm0, xmm2
    addss xmm1, xmm3
    inc rcx
    cmp rcx, rdx
    jb .dot
    movd eax, xmm0
    movd ecx, xmm1
    and eax, 0x7f800000
    and ecx, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    cmp ecx, 0x7f800000
    je .nonfinite
    mov rax, [rsp]
    movss [r12 + r15 * 4], xmm0
    movss [rax + r15 * 4], xmm1
    inc r15
    cmp r15, [rbx + GgufWeight.rows]
    jb .row
    xor eax, eax
.return:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.nonfinite:
    mov rax, -ERANGE
    jmp .return

section .note.GNU-stack noalloc noexec nowrite progbits

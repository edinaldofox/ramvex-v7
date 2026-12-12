bits 64
default rel

%include "linux.inc"
%include "gguf.inc"

extern gguf_weight_matvec_f32, gguf_weight_matvec_pair_f32
global gguf_weight_matvec_f32_avx2:function
global gguf_weight_matvec_pair_f32_avx2:function

section .rodata
mxcsr_default: dd 0x1f80
fp16_subnormal_unit: dd 0x33800000 ; 2^-24
abs_mask: dd 0x7fffffff
input_limit: dd 0x4b800000 ; 2^24
nibble_mask: dd 15
high_mask: dd 3
q6_center: dd 32
bf16_exponent: dd 0x7f800000
bf16_lanes: dd 0, 1, 2, 3, 4, 5, 6, 7

; Converte a escala FP16 em r12 + %2. %1 = destino YMM.
; Aceita subnormais sem depender de F16C.
%macro broadcast_fp16 2
    movzx eax, word [r12 + %2]
    mov ecx, eax
    shl ecx, 16
    and ecx, 0x80000000
    and eax, 0x7fff
    cmp eax, 0x7c00
    jae .nonfinite
    cmp eax, 0x0400
    jb %%subnormal
    shl eax, 13
    add eax, (127 - 15) << 23
    jmp %%sign
%%subnormal:
    vcvtsi2ss xmm2, xmm2, eax
    vmulss xmm2, xmm2, [fp16_subnormal_unit]
    vmovd eax, xmm2
%%sign:
    or eax, ecx
    vmovd xmm2, eax
    vbroadcastss %1, xmm2
%endmacro

%macro accumulate_products 3
    %if %3 = 2
        vmulps ymm7, ymm2, [rdi + (%1 * 32 + %2 * 8) * 4]
        %if %2 & 1
            vaddps ymm6, ymm6, ymm7
        %else
            vaddps ymm4, ymm4, ymm7
        %endif
    %endif
    vmulps ymm2, ymm2, [r8 + (%1 * 32 + %2 * 8) * 4]
    %if %2 & 1
        vaddps ymm1, ymm1, ymm2
    %else
        vaddps ymm0, ymm0, ymm2
    %endif
%endmacro

; Q4_K tem oito grupos de 32. Cada par compartilha os bytes de qs.
%macro accumulate_q4_group 2
    %if %1 < 4
        movzx eax, byte [r12 + 4 + %1]
        and eax, 63
        movzx edx, byte [r12 + 8 + %1]
        and edx, 63
    %else
        movzx eax, byte [r12 + 8 + %1]
        mov edx, eax
        and eax, 15
        shr edx, 4
        movzx r11d, byte [r12 + %1]
        and r11d, 0xc0
        shr r11d, 2
        or eax, r11d
        movzx r11d, byte [r12 + 4 + %1]
        and r11d, 0xc0
        shr r11d, 2
        or edx, r11d
    %endif
    vcvtsi2ss xmm2, xmm2, eax
    vcvtsi2ss xmm3, xmm3, edx
    vbroadcastss ymm10, xmm2
    vbroadcastss ymm11, xmm3
    vmulps ymm10, ymm10, ymm8
    vmulps ymm11, ymm11, ymm9
    %assign segment 0
    %rep 4
        vpmovzxbd ymm2, [r12 + 16 + (%1 / 2) * 32 + segment * 8]
        %if %1 & 1
            vpsrld ymm2, ymm2, 4
        %endif
        vpand ymm2, ymm2, ymm13
        vcvtdq2ps ymm2, ymm2
        vmulps ymm2, ymm2, ymm10
        vsubps ymm2, ymm2, ymm11
        accumulate_products %1, segment, %2
        %assign segment segment + 1
    %endrep
%endmacro

; Q6_K empacota ql e qh em duas metades de 128 pesos. A escala
; inteira com sinal muda a cada 16 pesos.
%macro accumulate_q6_group 2
    %assign segment 0
    %rep 4
        %if (segment & 1) = 0
            movsx eax, byte [r12 + 192 + %1 * 2 + segment / 2]
            vmovd xmm5, eax
            vpbroadcastd ymm5, xmm5
        %endif
        vpmovzxbd ymm2, [r12 + (%1 / 4) * 64 + (%1 & 1) * 32 + segment * 8]
        %if %1 & 2
            vpsrld ymm2, ymm2, 4
        %endif
        vpand ymm2, ymm2, ymm13
        vpmovzxbd ymm3, [r12 + 128 + (%1 / 4) * 32 + segment * 8]
        %if %1 & 3
            vpsrld ymm3, ymm3, (%1 & 3) * 2
        %endif
        vpand ymm3, ymm3, ymm14
        vpslld ymm3, ymm3, 4
        vpor ymm2, ymm2, ymm3
        vpsubd ymm2, ymm2, ymm15
        vpmulld ymm2, ymm2, ymm5
        vcvtdq2ps ymm2, ymm2
        vmulps ymm2, ymm2, ymm8
        accumulate_products %1, segment, %2
        %assign segment segment + 1
    %endrep
%endmacro

%macro publish_dot 4
    vaddps %1, %1, %2
    vextractf128 xmm2, %1, 1
    vaddps %3, %3, xmm2
    vhaddps %3, %3, %3
    vhaddps %3, %3, %3
    vmovss [%4], %3
    add %4, 4
%endmacro

%macro project_rows 4
    ; Preserva eventual padding do passo da matriz entre as linhas.
    imul rax, rbx, %1
    sub r10, rax
%%row:
    vxorps ymm0, ymm0, ymm0
    vxorps ymm1, ymm1, ymm1
    %if %4 = 2
        vxorps ymm4, ymm4, ymm4
        vxorps ymm6, ymm6, ymm6
        mov rdi, [rsp + 8]
    %endif
    mov r8, r14
    mov r9, rbx
%%block:
    %2
    %assign group 0
    %rep 8
        %3 group, %4
        %assign group group + 1
    %endrep
    add r12, %1
    add r8, GGUF_K_BLOCK_ELEMENTS * 4
    %if %4 = 2
        add rdi, GGUF_K_BLOCK_ELEMENTS * 4
    %endif
    dec r9
    jnz %%block
    publish_dot ymm0, ymm1, xmm0, r13
    %if %4 = 2
        publish_dot ymm4, ymm6, xmm4, rsi
    %endif
    add r12, r10
    dec r15
    jnz %%row
    xor eax, eax
    jmp .return
%endmacro

%macro q4_scales 0
    broadcast_fp16 ymm8, 0
    broadcast_fp16 ymm9, 2
%endmacro

%macro q6_scale 0
    broadcast_fp16 ymm8, 208
%endmacro

; Lê quatro pesos de cada uma das quatro linhas. Cada metade de 64 bits
; contém uma coluna, na ordem das linhas.
%macro bf16_unpack_rows 3
    vmovq xmm2, [%3]
    vmovq xmm3, [%3 + r10]
    vmovq xmm4, [%3 + r10 * 2]
    vmovq xmm5, [%3 + r11]
    vpunpcklwd xmm2, xmm2, xmm3
    vpunpcklwd xmm4, xmm4, xmm5
    vpunpckldq %1, xmm2, xmm4
    vpunpckhdq %2, xmm2, xmm4
%endmacro

; XMM6 contém oito pesos BF16 de uma coluna, um por linha.
%macro bf16_accumulate_column 2
    vpmovzxwd ymm6, xmm6
    vpslld ymm6, ymm6, 16
    vbroadcastss ymm7, [r14 + r8 * 4 + %2 * 4]
    vmulps ymm7, ymm6, ymm7
    vaddps ymm0, ymm0, ymm7
    %if %1 = 2
        vbroadcastss ymm7, [r9 + r8 * 4 + %2 * 4]
        vmulps ymm7, ymm6, ymm7
        vaddps ymm1, ymm1, ymm7
    %endif
%endmacro

; Mesmo contrato da referência BF16 sob MXCSR padrão. Cada acumulador
; vetorial guarda linhas independentes. Os produtos e as somas em cada
; linha seguem a ordem escalar e o temporário do chamador fica livre.
%macro project_bf16 1
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, [rdx + GgufWeight.cols]
    mov r12, [rdx + GgufWeight.data]
    mov r13, rsi
    mov r14, rcx
    mov r15, [rdx + GgufWeight.rows]
    mov r10, [rdx + GgufWeight.pitch]
    lea r11, [r10 + r10 * 2]
    %if %1 = 2
        lea r9, [r14 + rbx * 4]
        lea rdi, [r13 + r15 * 4]
    %endif
    mov rcx, rbx
    and rcx, -4
    vpbroadcastd ymm14, [bf16_exponent]
%%rows:
    cmp r15, 8
    jb %%tail_rows
    vxorps ymm0, ymm0, ymm0
    %if %1 = 2
        vxorps ymm1, ymm1, ymm1
    %endif
    xor r8d, r8d
    test rcx, rcx
    jz %%tail_columns
%%columns:
    lea rax, [r12 + r8 * 2]
    lea rdx, [rax + r10 * 4]
    bf16_unpack_rows xmm8, xmm9, rax
    bf16_unpack_rows xmm10, xmm11, rdx
    vpunpcklqdq xmm6, xmm8, xmm10
    bf16_accumulate_column %1, 0
    vpunpckhqdq xmm6, xmm8, xmm10
    bf16_accumulate_column %1, 1
    vpunpcklqdq xmm6, xmm9, xmm11
    bf16_accumulate_column %1, 2
    vpunpckhqdq xmm6, xmm9, xmm11
    bf16_accumulate_column %1, 3
    add r8, 4
    cmp r8, rcx
    jb %%columns
%%tail_columns:
    cmp r8, rbx
    jae %%validate
    lea rax, [r12 + r8 * 2]
    lea rdx, [rax + r10 * 4]
    movzx esi, word [rax]
    vmovd xmm6, esi
    vpinsrw xmm6, xmm6, [rax + r10], 1
    vpinsrw xmm6, xmm6, [rax + r10 * 2], 2
    vpinsrw xmm6, xmm6, [rax + r11], 3
    vpinsrw xmm6, xmm6, [rdx], 4
    vpinsrw xmm6, xmm6, [rdx + r10], 5
    vpinsrw xmm6, xmm6, [rdx + r10 * 2], 6
    vpinsrw xmm6, xmm6, [rdx + r11], 7
    bf16_accumulate_column %1, 0
    inc r8
    jmp %%tail_columns
%%validate:
    vpand ymm2, ymm0, ymm14
    vpcmpeqd ymm2, ymm2, ymm14
    %if %1 = 2
        vpand ymm3, ymm1, ymm14
        vpcmpeqd ymm3, ymm3, ymm14
        vpor ymm2, ymm2, ymm3
    %endif
    vmovmskps eax, ymm2
    test eax, eax
    jnz %%partial
    vmovups [r13], ymm0
    add r13, 32
    %if %1 = 2
        vmovups [rdi], ymm1
        add rdi, 32
    %endif
    lea r12, [r12 + r10 * 8]
    sub r15, 8
    jmp %%rows
%%partial:
    ; Publica apenas as linhas anteriores à primeira saída inválida.
    bsf eax, eax
    vmovd xmm2, eax
    vpbroadcastd ymm2, xmm2
    vpcmpgtd ymm2, ymm2, [bf16_lanes]
    vmaskmovps [r13], ymm2, ymm0
    %if %1 = 2
        vmaskmovps [rdi], ymm2, ymm1
    %endif
    jmp .bf16_nonfinite
%%tail_rows:
    test r15, r15
    jz %%success
    vxorps xmm0, xmm0, xmm0
    %if %1 = 2
        vxorps xmm1, xmm1, xmm1
    %endif
    xor r8d, r8d
%%tail_dot:
    movzx eax, word [r12 + r8 * 2]
    shl eax, 16
    vmovd xmm2, eax
    vmulss xmm3, xmm2, [r14 + r8 * 4]
    vaddss xmm0, xmm0, xmm3
    %if %1 = 2
        vmulss xmm3, xmm2, [r9 + r8 * 4]
        vaddss xmm1, xmm1, xmm3
    %endif
    inc r8
    cmp r8, rbx
    jb %%tail_dot
    vmovd eax, xmm0
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .bf16_nonfinite
    %if %1 = 2
        vmovd eax, xmm1
        and eax, 0x7f800000
        cmp eax, 0x7f800000
        je .bf16_nonfinite
        vmovss [rdi], xmm1
        add rdi, 4
    %endif
    vmovss [r13], xmm0
    add r13, 4
    add r12, r10
    dec r15
    jmp %%tail_rows
%%success:
    xor eax, eax
    jmp .bf16_return
%endmacro

section .text

; Mesma ABI de cada referência escalar. As duas projeções do par
; compartilham os pesos desquantizados e mantêm acumuladores próprios.
%macro kernel 3
%1:
    mov r11, [rdx + GgufWeight.dtype]
    cmp r11, GGUF_TENSOR_BF16
    je .bf16
    cmp r11, GGUF_TENSOR_Q4_K
    je .check_input
    cmp r11, GGUF_TENSOR_Q6_K
    jne .scalar
.check_input:
    ; Acima de 2^24 ou com NaN/Inf, mantém a ordem escalar. Até
    ; esse limite, pesos finitos (< 2^28) e a quantidade de colunas
    ; válida garantem que nem produtos nem somas estouram FP32.
    mov r9, [rdx + GgufWeight.cols]
    lea r10, [r9 * %3]
    xor eax, eax
    vpbroadcastd ymm13, [abs_mask]
    vpxor ymm0, ymm0, ymm0
.input:
    vpand ymm2, ymm13, [rcx + rax * 4]
    vpmaxud ymm0, ymm0, ymm2
    add rax, 8
    cmp rax, r10
    jb .input
    vpbroadcastd ymm3, [input_limit]
    vpcmpgtd ymm0, ymm0, ymm3
    vptest ymm0, ymm0
    jnz .scalar_after_avx

    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    stmxcsr [rsp]
    ldmxcsr [mxcsr_default]
    mov rbx, r9
    shr rbx, 8
    mov r12, [rdx + GgufWeight.data]
    mov r13, rsi
    mov r14, rcx
    mov r15, [rdx + GgufWeight.rows]
    mov r10, [rdx + GgufWeight.pitch]
    %if %3 = 2
        lea rsi, [rsi + r15 * 4]
        lea rax, [rcx + r9 * 4]
        mov [rsp + 8], rax
    %endif
    vpbroadcastd ymm13, [nibble_mask]
    cmp r11, GGUF_TENSOR_Q6_K
    je .q6

    project_rows GGUF_Q4_K_BLOCK_BYTES, q4_scales, accumulate_q4_group, %3
.q6:
    vpbroadcastd ymm14, [high_mask]
    vpbroadcastd ymm15, [q6_center]
    project_rows GGUF_Q6_K_BLOCK_BYTES, q6_scale, accumulate_q6_group, %3
.nonfinite:
    mov rax, -ERANGE
.return:
    ldmxcsr [rsp]
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    vzeroupper
    ret
.bf16:
    project_bf16 %3
.bf16_nonfinite:
    mov rax, -ERANGE
.bf16_return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    vzeroupper
    ret
.scalar_after_avx:
    vzeroupper
.scalar:
    jmp %2
%endmacro

kernel gguf_weight_matvec_f32_avx2, gguf_weight_matvec_f32, 1
kernel gguf_weight_matvec_pair_f32_avx2, gguf_weight_matvec_pair_f32, 2

section .note.GNU-stack noalloc noexec nowrite progbits

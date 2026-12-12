bits 64
default rel

%include "gguf.inc"
%include "linux.inc"

global matvec_f32_rows_avx2:function
global matvec_q8_0_rows_avx2:function

; A faixa permite produtos e somas FP32 finitos para as dimensões validadas.
SAFE_ABSOLUTE equ 0x4b800000 ; 2^24

section .rodata
align 32
absolute_mask: times 8 dd 0x7fffffff
safe_max: times 8 dd SAFE_ABSOLUTE
fp16_subnormal_unit: dd 0x33800000 ; 2^-24

; R9 contém a largura arredondada. R10 avança até a primeira coluna da cauda.
%macro scan_f32_vector 0
    vmovdqa ymm5, [absolute_mask]
    vmovdqa ymm6, [safe_max]
    vpxor ymm4, ymm4, ymm4
    xor r10d, r10d
%%scan:
    vpand ymm3, ymm5, [rdx + r10 * 4]
    vpmaxud ymm4, ymm4, ymm3
    add r10, 8
    cmp r10, r9
    jb %%scan
    vpcmpgtd ymm4, ymm4, ymm6
    vptest ymm4, ymm4
    jnz .retry
%endmacro

%macro reduce_lanes 0
    vextractf128 xmm1, ymm0, 1
    vaddps xmm0, xmm0, xmm1
    vhaddps xmm0, xmm0, xmm0
    vhaddps xmm0, xmm0, xmm0
%endmacro

section .text

; Interna. RDI = temporário, RSI = A, RDX = X, RCX = linhas, R8 = colunas >= 8.
; O chamador validou a ABI, as regiões, AVX2/FMA e fixou o MXCSR padrão.
; EAX = 0 no sucesso, 1 para refazer toda a projeção pelo caminho escalar.
matvec_f32_rows_avx2:
    mov r9, r8
    and r9, -8
    scan_f32_vector
.vector_tail:
    cmp r10, r8
    jae .row
    mov eax, [rdx + r10 * 4]
    and eax, 0x7fffffff
    cmp eax, SAFE_ABSOLUTE
    ja .retry
    inc r10
    jmp .vector_tail

.row:
    vxorps ymm0, ymm0, ymm0
    vpxor ymm4, ymm4, ymm4
    xor r10d, r10d
.columns:
    vmovups ymm1, [rsi + r10 * 4]
    vpand ymm3, ymm1, ymm5
    vpmaxud ymm4, ymm4, ymm3
    vfmadd231ps ymm0, ymm1, [rdx + r10 * 4]
    add r10, 8
    cmp r10, r9
    jb .columns
    vpcmpgtd ymm4, ymm4, ymm6
    vptest ymm4, ymm4
    jnz .retry

    reduce_lanes
.row_tail:
    cmp r10, r8
    jae .store
    mov eax, [rsi + r10 * 4]
    and eax, 0x7fffffff
    cmp eax, SAFE_ABSOLUTE
    ja .retry
    vmovss xmm1, [rsi + r10 * 4]
    vfmadd231ss xmm0, xmm1, [rdx + r10 * 4]
    inc r10
    jmp .row_tail
.store:
    vmovss [rdi], xmm0
    add rdi, 4
    lea rsi, [rsi + r8 * 4]
    dec rcx
    jnz .row
    vzeroupper
    xor eax, eax
    ret
.retry:
    vzeroupper
    mov eax, 1
    ret

; ABI interna do FP32, com A em Q8_0 e colunas múltiplas de 32.
; Retorna 0, 1 para refazer no escalar ou -ERANGE para escala não finita.
matvec_q8_0_rows_avx2:
    mov r9, r8
    ; |X| <= 2^24 e |peso| < 2^23 mantêm produtos e somas finitos
    ; para as dimensões validadas, inclusive com a ordem escalar.
    scan_f32_vector
.row:
    vxorps ymm0, ymm0, ymm0
    vxorps ymm3, ymm3, ymm3
    xor r9d, r9d
.block:
    movzx eax, word [rsi]
    mov r11d, eax
    shl r11d, 16
    and r11d, 0x80000000
    and eax, 0x7fff
    cmp eax, 0x7c00
    jae .nonfinite
    cmp eax, 0x0400
    jb .small_scale
    shl eax, 13
    add eax, (127 - 15) << 23
    jmp .scale_ready
.small_scale:
    vcvtsi2ss xmm2, xmm2, eax
    vmulss xmm2, xmm2, [fp16_subnormal_unit]
    vmovd eax, xmm2
.scale_ready:
    or eax, r11d
    vmovd xmm2, eax
    vbroadcastss ymm2, xmm2
    ; Cada grupo lê oito bytes. Os dois acumuladores alternam o trabalho.
    %assign lane 0
    %rep GGUF_Q8_0_BLOCK_ELEMENTS / 8
        vpmovsxbd ymm1, [rsi + GGUF_Q8_0_SCALE_BYTES + lane * 8]
        vcvtdq2ps ymm1, ymm1
        vmulps ymm1, ymm1, ymm2
        %if lane & 1
            vfmadd231ps ymm3, ymm1, [rdx + r9 * 4 + lane * 32]
        %else
            vfmadd231ps ymm0, ymm1, [rdx + r9 * 4 + lane * 32]
        %endif
        %assign lane lane + 1
    %endrep
    add rsi, GGUF_Q8_0_BLOCK_BYTES
    add r9, GGUF_Q8_0_BLOCK_ELEMENTS
    cmp r9, r8
    jb .block
    vaddps ymm0, ymm0, ymm3
    reduce_lanes
    vmovss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz .row
    vzeroupper
    xor eax, eax
    ret
.retry:
    vzeroupper
    mov eax, 1
    ret
.nonfinite:
    vzeroupper
    mov eax, -ERANGE
    ret

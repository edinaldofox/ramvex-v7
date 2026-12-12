bits 64
default rel

%include "linux.inc"
%include "cpu_features.inc"
%include "gguf.inc"

extern arena_checkpoint, arena_alloc, arena_rollback
extern cpu_detect_features, matvec_f32_rows_avx2, matvec_q8_0_rows_avx2
global matvec_f32_scalar:function, argmax_f32_finite:function
global matvec_f32_avx2:function, matvec_f32_select:function, matvec_f32_for_features:function
global matvec_q8_0_scalar:function, matvec_q8_0_avx2:function

MATVEC_FP32_SCALAR equ 0
MATVEC_FP32_AVX2 equ 1
MATVEC_Q8_0_SCALAR equ 2
MATVEC_Q8_0_AVX2 equ 3

section .rodata
mxcsr_default: dd 0x1f80
fp16_subnormal_unit: dd 0x33800000 ; 2^-24

section .text

; Retorna o endereço do kernel para a thread atual. Se o trabalhador puder
; migrar entre CPUs distintas, use a máscara comum com matvec_f32_for_features.
matvec_f32_select:
    sub rsp, 8
    call cpu_detect_features
    add rsp, 8
    mov edi, eax

; EDI = máscara de recursos utilizáveis. RAX = kernel apropriado.
matvec_f32_for_features:
    and edi, CPU_FEATURE_AVX | CPU_FEATURE_AVX2 | CPU_FEATURE_FMA
    cmp edi, CPU_FEATURE_AVX | CPU_FEATURE_AVX2 | CPU_FEATURE_FMA
    lea rax, [matvec_f32_scalar]
    lea rdx, [matvec_f32_avx2]
    cmove rax, rdx
    ret

; SysV AMD64: rdi = arena exclusiva, rsi = Y, rdx = A, rcx = X,
; r8 = linhas, r9 = colunas. Os buffers FP32 são contíguos e A é por linhas.
; O chamador fornece regiões válidas e mantém a posse da arena até o retorno.
; Y pode sobrepor A ou X. Nenhum operando pode sobrepor o descritor ou os bytes
; livres usados pelo temporário. A função restaura o cursor e o MXCSR.
; rax = 0 ou -errno. Registradores voláteis e flags podem ser alterados.
matvec_f32_scalar:
    xor r11d, r11d
    jmp matvec_impl

; Mesma ABI e transação de saída. Exige AVX2 e FMA habilitados pela thread.
matvec_f32_avx2:
    mov r11d, MATVEC_FP32_AVX2
    jmp matvec_impl

; Mesma ABI do escalar Q8_0. Exige AVX2 e FMA habilitados pela thread.
matvec_q8_0_avx2:
    mov r11d, MATVEC_Q8_0_AVX2
    jmp matvec_impl

; Mesma ABI e posse do escalar FP32. A aponta para blocos GGUF Q8_0, sem
; alinhamento adicional. Cada linha tem um número inteiro de blocos de 32.
; Desquantiza em registradores e acumula em FP32 na ordem das colunas.
matvec_q8_0_scalar:
    mov r11d, MATVEC_Q8_0_SCALAR
matvec_impl:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    test rsi, rsi
    jz .invalid
    test rdx, rdx
    jz .invalid
    test rcx, rcx
    jz .invalid
    test r8, r8
    jz .invalid
    test r9, r9
    jz .invalid
    mov rax, rsi
    or rax, rcx
    test al, 3
    jnz .invalid

    ; Confere o tamanho em bytes e o fim de cada região.
    mov r10, rdx
    cmp r11d, MATVEC_Q8_0_SCALAR
    jae .q8_size
    test r10b, 3
    jnz .invalid
    mov rax, r8
    mul r9
    test rdx, rdx
    jnz .overflow
    mov rdx, rax
    shr rdx, 62
    jnz .overflow
    shl rax, 2
    jmp .bounds
.q8_size:
    test r9b, GGUF_Q8_0_BLOCK_ELEMENTS - 1
    jnz .invalid
    mov rax, r9
    shr rax, GGUF_Q8_0_BLOCK_SHIFT
    mov edx, GGUF_Q8_0_BLOCK_BYTES
    mul rdx
    test rdx, rdx
    jnz .overflow
    mul r8
    test rdx, rdx
    jnz .overflow
    mov rdx, r9
    shr rdx, 62
    jnz .overflow
.bounds:
    add rax, r10
    jc .overflow
    lea rax, [rsi + r8 * 4]
    cmp rax, rsi
    jb .overflow
    lea rax, [rcx + r9 * 4]
    cmp rax, rcx
    jb .overflow

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov [rsp + 8], r11d
    mov rbx, rdi
    mov r12, rsi
    mov r13, r10
    mov r14, rcx
    mov r15, r8
    mov rbp, r9

    call arena_checkpoint
    test rax, rax
    jnz .return
    mov rdi, rbx
    lea rsi, [r15 * 4]
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release_error

    mov r10, rax
    stmxcsr [rsp]
    ldmxcsr [mxcsr_default]
    lea r11, [matvec_q8_0_rows_avx2]
    cmp dword [rsp + 8], MATVEC_Q8_0_AVX2
    je .vector
    cmp dword [rsp + 8], MATVEC_FP32_AVX2
    jne .scalar
    cmp rbp, 8
    jb .scalar
    lea r11, [matvec_f32_rows_avx2]
.vector:
    mov [rsp + 16], r10
    mov rdi, r10
    mov rsi, r13
    mov rdx, r14
    mov rcx, r15
    mov r8, rbp
    call r11
    mov r10, [rsp + 16]
    test eax, eax
    js .nonfinite
    jz .publish
.scalar:
    xor r8d, r8d
.row:
    xorps xmm0, xmm0
    xor ecx, ecx
    cmp dword [rsp + 8], MATVEC_Q8_0_SCALAR
    jae .q8_block
.column:
    movss xmm1, [r13]
    mulss xmm1, [r14 + rcx * 4]
    addss xmm0, xmm1
    add r13, 4
    inc rcx
    cmp rcx, rbp
    jb .column

.row_complete:
    ; A soma de uma linha não volta a ser finita depois de NaN ou infinito.
    movd eax, xmm0
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    movss [r10 + r8 * 4], xmm0
    inc r8
    cmp r8, r15
    jb .row

.publish:
    ldmxcsr [rsp]
    mov rdi, r12
    mov rsi, r10
    mov rcx, r15
    rep movsd
    mov rdi, rbx
    call arena_rollback
    jmp .return

.q8_block:
    movzx eax, word [r13]
    add r13, GGUF_Q8_0_SCALE_BYTES
    mov r11d, eax
    shl r11d, 16
    and r11d, 0x80000000
    and eax, 0x7fff
    cmp eax, 0x7c00
    jae .nonfinite
    cmp eax, 0x0400
    jb .q8_small_scale
    ; Mantissa de 10 para 23 bits e viés do expoente de 15 para 127.
    shl eax, 13
    add eax, (127 - 15) << 23
    jmp .q8_signed_scale
.q8_small_scale:
    cvtsi2ss xmm2, eax
    mulss xmm2, [fp16_subnormal_unit]
    movd eax, xmm2
.q8_signed_scale:
    or eax, r11d
    movd xmm2, eax
    mov r9d, GGUF_Q8_0_BLOCK_ELEMENTS
.q8_column:
    movsx eax, byte [r13]
    cvtsi2ss xmm1, eax
    mulss xmm1, xmm2
    mulss xmm1, [r14 + rcx * 4]
    addss xmm0, xmm1
    inc r13
    inc rcx
    dec r9d
    jnz .q8_column
    cmp rcx, rbp
    jb .q8_block
    jmp .row_complete

.nonfinite:
    ldmxcsr [rsp]
    mov rax, -ERANGE
.release_error:
    mov [rsp], rax
    mov rdi, rbx
    call arena_rollback
    test rax, rax
    cmovz rax, [rsp]
.return:
    add rsp, 24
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
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = logits finitos, rsi = quantidade positiva. Retorna o menor ID
; com logit máximo. Os chamadores mantêm MXCSR padrão durante o cálculo.
argmax_f32_finite:
    movss xmm0, [rdi]
    xor eax, eax
    mov ecx, 1
.candidate:
    cmp rcx, rsi
    jae .done
    movss xmm1, [rdi + rcx * 4]
    ucomiss xmm1, xmm0
    jbe .advance
    movaps xmm0, xmm1
    mov rax, rcx
.advance:
    inc rcx
    jmp .candidate
.done:
    ret

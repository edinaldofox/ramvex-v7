bits 64
default rel

%include "linux.inc"

extern arena_checkpoint, arena_alloc, arena_rollback
global matvec_f32_scalar:function

section .rodata
mxcsr_default: dd 0x1f80

section .text

; SysV AMD64: rdi = arena exclusiva, rsi = Y, rdx = A, rcx = X,
; r8 = linhas, r9 = colunas. Os buffers FP32 são contíguos e A é por linhas.
; O chamador fornece regiões válidas e mantém a posse da arena até o retorno.
; Y pode sobrepor A ou X. Nenhum operando pode sobrepor o descritor ou os bytes
; livres usados pelo temporário. A função restaura o cursor e o MXCSR.
; rax = 0 ou -errno. Registradores voláteis e flags podem ser alterados.
matvec_f32_scalar:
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
    or rax, rdx
    or rax, rcx
    test al, 3
    jnz .invalid

    ; Confere o produto em elementos, a escala em bytes e o fim de cada região.
    mov r10, rdx
    mov rax, r8
    mul r9
    test rdx, rdx
    jnz .overflow
    mov r11, rax
    shr rax, 62
    jnz .overflow
    lea rax, [r10 + r11 * 4]
    cmp rax, r10
    jb .overflow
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
    sub rsp, 8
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
    xor r8d, r8d
.row:
    xorps xmm0, xmm0
    xor ecx, ecx
.column:
    movss xmm1, [r13]
    mulss xmm1, [r14 + rcx * 4]
    addss xmm0, xmm1
    add r13, 4
    inc rcx
    cmp rcx, rbp
    jb .column

    ; A soma de uma linha não volta a ser finita depois de NaN ou infinito.
    movd eax, xmm0
    and eax, 0x7f800000
    cmp eax, 0x7f800000
    je .nonfinite
    movss [r10 + r8 * 4], xmm0
    inc r8
    cmp r8, r15
    jb .row

    ldmxcsr [rsp]
    mov rdi, r12
    mov rsi, r10
    mov rcx, r15
    rep movsd
    mov rdi, rbx
    call arena_rollback
    jmp .return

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
.overflow:
    mov rax, -EOVERFLOW
    ret

bits 64
default rel

global matvec_bench_batch:function

section .text

; RDI = kernel, RSI = arena, RDX = saídas contíguas, RCX = matriz,
; R8 = vetores contíguos, R9 = linhas, pilha = colunas, contagem positiva.
; Retorna o primeiro erro ou zero. A medição externa cobre uma única chamada.
matvec_bench_batch:
    mov r10, [rsp + 8]
    mov r11, [rsp + 16]
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 24
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    mov rbp, r9
    mov [rsp], r10
    mov [rsp + 8], r11
.next:
    mov rdi, r12
    mov rsi, r13
    mov rdx, r14
    mov rcx, r15
    mov r8, rbp
    mov r9, [rsp]
    call rbx
    test rax, rax
    jnz .return
    lea r13, [r13 + rbp * 4]
    mov r9, [rsp]
    lea r15, [r15 + r9 * 4]
    dec qword [rsp + 8]
    jnz .next
.return:
    add rsp, 24
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

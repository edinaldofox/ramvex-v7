bits 64
default rel

%include "linux.inc"
%include "cpu_row_pool.inc"
%include "gguf.inc"

extern cpu_row_pool_init, cpu_row_pool_project, cpu_row_pool_destroy
extern gguf_weight_matvec_f32, gguf_weight_matvec_pair_f32
global _start

ROWS equ 13
COLS equ 4
THREADS equ 6

section .data
align 16
matrix: dq weights, COLS * 4, ROWS, COLS, GGUF_TENSOR_F32
weights: times ROWS dd 0.0, 2.0, 0.5, -1.0
inputs: dd 1.0, 0.0, 0.0, 0.0, 2.0, -1.0, 0.0, 0.0

section .bss
align 16
pool: resb CpuRowPool_size
output: resd 2 * ROWS

section .text
_start:
    xor edi, edi
    call cpu_row_pool_init
    cmp rax, -EINVAL
    jne .fail
    lea rdi, [pool]
    mov esi, CPU_ROW_MAX_THREADS + 1
    mov edx, COLS
    mov ecx, ROWS
    call cpu_row_pool_init
    cmp rax, -EINVAL
    jne .fail
    lea rdi, [pool]
    mov esi, THREADS
    mov rdx, 0x100000000
    mov ecx, ROWS
    call cpu_row_pool_init
    cmp rax, -EOVERFLOW
    jne .fail

    lea rdi, [weights]
    mov ecx, 1
.weights:
    cvtsi2ss xmm0, ecx
    movss [rdi], xmm0
    add rdi, COLS * 4
    inc ecx
    cmp ecx, ROWS
    jbe .weights
    call open_pool
    mov r12d, 300
.repeat:
    call project_single
    cmp rax, 0
    jne .fail
    call verify_first
    dec r12d
    jnz .repeat

    ; A última linha pertence a um worker de fundo. O erro deve voltar
    ; ao chamador sem impedir a execução da próxima geração de trabalho.
    mov dword [weights + (ROWS - 1) * COLS * 4], 0x7fc00000
    call project_single
    cmp rax, -ERANGE
    jne .fail
    mov eax, ROWS
    cvtsi2ss xmm0, eax
    movss [weights + (ROWS - 1) * COLS * 4], xmm0

    lea rdi, [pool]
    lea rsi, [output]
    lea rdx, [matrix]
    lea rcx, [inputs]
    lea r8, [gguf_weight_matvec_pair_f32]
    mov r9d, 2
    call cpu_row_pool_project
    cmp rax, 0
    jne .fail
    call verify_first
    lea rdi, [output + ROWS * 4]
    xor ecx, ecx
.second:
    lea eax, [rcx * 2]
    cvtsi2ss xmm0, eax
    movd eax, xmm0
    cmp eax, [rdi + rcx * 4]
    jne .fail
    inc ecx
    cmp ecx, ROWS
    jb .second

    call close_pool
    cmp qword [pool + CpuRowPool.storage + Arena.base], 0
    jne .fail
    call open_pool
    call project_single
    cmp rax, 0
    jne .fail
    call verify_first
    call close_pool
    call close_pool
    xor edi, edi
    jmp .exit
.fail:
    mov edi, 1
.exit:
    mov eax, SYS_exit_group
    syscall

open_pool:
    sub rsp, 8
    lea rdi, [pool]
    mov esi, THREADS
    mov edx, ROWS
    mov ecx, ROWS
    call cpu_row_pool_init
    add rsp, 8
    test rax, rax
    jnz _start.fail
    ret

close_pool:
    sub rsp, 8
    lea rdi, [pool]
    call cpu_row_pool_destroy
    add rsp, 8
    test rax, rax
    jnz _start.fail
    ret

project_single:
    lea rdi, [pool]
    lea rsi, [output]
    lea rdx, [matrix]
    lea rcx, [inputs]
    lea r8, [gguf_weight_matvec_f32]
    mov r9d, 1
    jmp cpu_row_pool_project

verify_first:
    lea rdi, [output]
    xor ecx, ecx
.row:
    lea eax, [rcx + 1]
    cvtsi2ss xmm0, eax
    movd eax, xmm0
    cmp eax, [rdi + rcx * 4]
    jne _start.fail
    inc ecx
    cmp ecx, ROWS
    jb .row
    ret

section .note.GNU-stack noalloc noexec nowrite progbits

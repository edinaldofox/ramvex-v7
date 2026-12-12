bits 64
default rel

%include "linux.inc"
%include "structures.inc"
%include "gguf.inc"

extern arena_init, arena_destroy, arena_checkpoint, arena_rollback
extern matvec_f32_scalar, matvec_f32_avx2, matvec_f32_for_features, matvec_f32_select
extern matvec_q8_0_scalar, matvec_q8_0_avx2
global _start

GUARD equ 0x5a5aa5a5

%macro check 2
    cmp %1, %2
    jne fail
%endmacro

%macro matvec_args 2-4 output, workspace
    lea rdi, [%4]
    lea rsi, [%3]
    lea rdx, [matrix]
    lea rcx, [vector]
    mov r8, %1
    mov r9, %2
%endmacro

%macro q8_args 2-4 output, workspace
    matvec_args %1, %2, %3, %4
    lea rdx, [q8_matrix]
    lea rcx, [q8_vector]
%endmacro

section .rodata
caller_mxcsr: dd 0x5f80
passed: db "RAMVEX: seleção, FMA, cauda FP32, vetorização Q8_0 e rollback AVX2 conferidos", 10
passed_len equ $ - passed
scalar_only: db "RAMVEX: seleção escalar conferida em CPU sem AVX2/FMA disponível", 10
scalar_only_len equ $ - scalar_only
failure: db "RAMVEX: falha no teste de matriz-vetor AVX2", 10
failure_len equ $ - failure

section .data
align 32
    dd GUARD
matrix:
    dd 0xbf800002, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0x3f800001
    dd 0x7fc00001, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
align 32
    dd GUARD
vector: dd 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0x3f800001
    dd GUARD
output: dd GUARD, GUARD
    dd GUARD
    db 0
q8_matrix:
    dw 0x3c00
    db 1, 1
    times 6 db 0
    db -1
    times 23 db 0
    dw 0x8000
    times GGUF_Q8_0_BLOCK_ELEMENTS db 0
    dw 0x7bff
    times GGUF_Q8_0_BLOCK_ELEMENTS db 0
q8_last_scale:
    dw 0x8001
    db -128
    times GGUF_Q8_0_BLOCK_ELEMENTS - 1 db 0
align 32
    dd GUARD
q8_vector:
    dd 16777216.0, 0.5
    times 6 dd 0.0
    dd 16777216.0
    times 23 dd 0.0
    dd 1.5
    times 31 dd 0.0

section .bss
alignb 8
workspace: resb Arena_size
tight: resb Arena_size
original_mxcsr: resd 1
reported_mxcsr: resd 1

section .text
_start:
    xor r12d, r12d
.mask:
    mov edi, r12d
    call matvec_f32_for_features
    lea rcx, [matvec_f32_scalar]
    lea rdx, [matvec_f32_avx2]
    cmp r12d, 7
    cmove rcx, rdx
    check rax, rcx
    inc r12d
    cmp r12d, 8
    jb .mask
    call matvec_f32_select
    lea rdx, [matvec_f32_avx2]
    cmp rax, rdx
    je .vector_available
    lea rcx, [matvec_f32_scalar]
    check rax, rcx
    lea rsi, [scalar_only]
    mov edx, scalar_only_len
    jmp .success

.vector_available:
    lea rdi, [workspace]
    mov esi, 64
    call arena_init
    check rax, 0
    lea rdi, [tight]
    mov esi, 4
    call arena_init
    check rax, 0
    stmxcsr [original_mxcsr]
    ldmxcsr [caller_mxcsr]

    ; O produto da cauda cancela o acumulador com mul/add separados.
    ; Em FMA, o único arredondamento preserva o resíduo positivo 2^-46.
    matvec_args 1, 9
    call matvec_f32_scalar
    check rax, 0
    check dword [output], 0
    matvec_args 1, 9
    call matvec_f32_avx2
    check rax, 0
    check dword [output], 0x28800000
    check dword [output - 4], GUARD
    check dword [output + 4], GUARD
    check qword [workspace + Arena.cursor], 0
    stmxcsr [reported_mxcsr]
    mov eax, [caller_mxcsr]
    check [reported_mxcsr], eax

    ; Um NaN na segunda linha descarta inclusive a primeira linha pronta.
    mov dword [output], GUARD
    matvec_args 2, 9
    call matvec_f32_avx2
    check rax, -ERANGE
    check dword [output], GUARD
    check dword [output + 4], GUARD
    check qword [workspace + Arena.cursor], 0
    check qword [workspace + Arena.checkpoint], ARENA_NO_CHECKPOINT
    stmxcsr [reported_mxcsr]
    mov eax, [caller_mxcsr]
    check [reported_mxcsr], eax

    matvec_args 2, 9, output, tight
    call matvec_f32_avx2
    check rax, -ENOSPC
    check qword [tight + Arena.cursor], 0
    check qword [tight + Arena.checkpoint], ARENA_NO_CHECKPOINT
    lea rdi, [workspace]
    call arena_checkpoint
    check rax, 0
    matvec_args 1, 9
    call matvec_f32_avx2
    check rax, -EBUSY
    lea rdi, [workspace]
    call arena_rollback
    check rax, 0
    check dword [output], GUARD

    matvec_args 1, 9, matrix
    call matvec_f32_avx2
    check rax, 0
    check dword [matrix], 0x28800000

    ; FMA poderia ocultar o overflow do produto ao cancelar contra -FLT_MAX.
    mov dword [matrix], 0xff7fffff
    mov dword [matrix + 32], 0x7f7fffff
    mov dword [vector + 32], __float32__(2.0)
    matvec_args 1, 9
    call matvec_f32_avx2
    check rax, -ERANGE
    check dword [output], GUARD
    check qword [workspace + Arena.cursor], 0

    mov dword [matrix], __float32__(67108864.0)
    mov dword [matrix + 32], 0
    matvec_args 1, 9
    call matvec_f32_avx2
    check rax, 0
    check dword [output], __float32__(67108864.0)

    ; A ordem de redução no vetor conserva 0,5 após o cancelamento de 2^24.
    q8_args 2, 64
    call matvec_q8_0_scalar
    check rax, 0
    check dword [output], 0
    q8_args 2, 64
    call matvec_q8_0_avx2
    check rax, 0
    check dword [output], __float32__(0.5)
    check dword [output + 4], __float32__(0.000011444091796875)

    ; Uma ativação grande demais mantém a ordem escalar para toda a projeção.
    mov dword [q8_vector + 31 * 4], __float32__(33554432.0)
    q8_args 2, 64
    call matvec_q8_0_avx2
    check rax, 0
    check dword [output], 0
    mov dword [q8_vector + 31 * 4], 0
    mov dword [output], GUARD
    mov dword [output + 4], GUARD

    q8_args 2, 48
    call matvec_q8_0_avx2
    check rax, -EINVAL
    q8_args 2, 64
    mov rdx, -34
    call matvec_q8_0_avx2
    check rax, -EOVERFLOW
    q8_args 2, 64, output, tight
    call matvec_q8_0_avx2
    check rax, -ENOSPC
    lea rdi, [workspace]
    call arena_checkpoint
    check rax, 0
    q8_args 2, 64
    call matvec_q8_0_avx2
    check rax, -EBUSY
    lea rdi, [workspace]
    call arena_rollback
    check rax, 0

    mov word [q8_last_scale], 0x7e00
    q8_args 2, 64
    call matvec_q8_0_avx2
    check rax, -ERANGE
    check dword [output], GUARD
    check dword [output + 4], GUARD
    stmxcsr [reported_mxcsr]
    mov eax, [caller_mxcsr]
    check [reported_mxcsr], eax
    check qword [workspace + Arena.cursor], 0
    check qword [workspace + Arena.checkpoint], ARENA_NO_CHECKPOINT

    mov word [q8_last_scale], 0x8001
    q8_args 2, 64, q8_vector
    call matvec_q8_0_avx2
    check rax, 0
    check dword [q8_vector], __float32__(0.5)
    check dword [q8_vector + 4], __float32__(0.000011444091796875)
    check dword [q8_vector - 4], GUARD
    ldmxcsr [original_mxcsr]
    lea rdi, [tight]
    call arena_destroy
    check rax, 0
    lea rdi, [workspace]
    call arena_destroy
    check rax, 0
    lea rsi, [passed]
    mov edx, passed_len
.success:
    mov eax, SYS_write
    mov edi, 1
    syscall
    xor edi, edi
    jmp finish
fail:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [failure]
    mov edx, failure_len
    syscall
    mov edi, 1
finish:
    mov eax, SYS_exit
    syscall

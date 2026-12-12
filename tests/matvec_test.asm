bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern arena_init, arena_alloc, arena_destroy, arena_checkpoint, arena_rollback
extern matvec_f32_scalar, matvec_q8_0_scalar
global _start

SENTINEL equ 0x5a5aa5a5

%macro set_case 1
    section .rodata
    %%message: db "Falha no matvec em ", %1, 10
    %%length equ $ - %%message
    section .text
    lea rbx, [%%message]
    mov ebp, %%length
%endmacro

%macro check_eq 2
    cmp %1, %2
    jne fail
%endmacro

%macro matvec_args 5-6 worker_arena
    lea rdi, [%6]
    lea rsi, [%1]
    lea rdx, [%2]
    lea rcx, [%3]
    mov r8, %4
    mov r9, %5
%endmacro

%macro check_expected 1
    check_eq dword [%1], 0x3fc00000
    check_eq dword [%1 + 4], 0xc0f00000
    check_eq dword [%1 + 8], 0x40c00000
%endmacro

%macro check_untouched 0
    check_eq dword [output], SENTINEL
    check_eq dword [output + 4], SENTINEL
    check_eq dword [output + 8], SENTINEL
%endmacro

section .rodata
align 4
matrix: dd 1.0, 2.0, 3.0, -4.0, 0.5, 2.0, 0.0, -2.0, 8.0
vector: dd 2.0, -1.0, 0.5
nan_matrix: dd 1.0, 0x7fc00001
inf_matrix: dd 1.0, 0x7f800000
large_matrix: dd 1.0, 0x7f7fffff
rounding_matrix: dd 1.0, 0x33800000
unit_vector: dd 1.0, 1.0
caller_mxcsr: dd 0x4000
q8_reference:
    dd -64.0, 63.5, -1.0
    times 29 dd 0.0
    dd -1.0, 2.0
    times 30 dd 0.0
    dd 0.000003814697265625, -0.00000762939453125
    times 30 dd 0.0
    dd 0.000060975551605224609375, -0.000060975551605224609375
    times 30 dd 0.0
align 4
    db 0
q8_matrix:
    dw 0x3800
    db -128, 127, -2
    times 29 db 0
    dw 0xb400
    db 4, -8
    times 30 db 0
    dw 0x0001
    db 64, -128
    times 30 db 0
q8_last_block:
    dw 0x83ff
    db -1, 1
    times 30 db 0
q8_matrix_bytes equ $ - q8_matrix
q8_last_scale_offset equ q8_last_block - q8_matrix
passed: db "RAMVEX: testes do matvec escalar FP32 e Q8_0 passaram", 10
passed_len equ $ - passed

section .data
align 4
guard_before: dd SENTINEL
output: times 3 dd SENTINEL
guard_after: dd SENTINEL
alias_vector: dd 2.0, -1.0, 0.5
alias_matrix: dd 1.0, 2.0, 3.0, -4.0, 0.5, 2.0, 0.0, -2.0, 8.0
q8_vector:
    %rep 2
        dd 2.0, -1.0, 0.5
        times 29 dd 0.0
    %endrep

section .bss
alignb 8
worker_arena: resb Arena_size
small_arena: resb Arena_size
original_mxcsr: resd 1
restored_mxcsr: resd 1
q8_expected: resd 2
q8_invalid: resb q8_matrix_bytes

section .text
_start:
    set_case "arena inativa, dimensões e alinhamento"
    matvec_args output, matrix, vector, 3, 3
    call matvec_f32_scalar
    check_eq rax, -EINVAL

    lea rdi, [worker_arena]
    mov esi, 28
    call arena_init
    check_eq rax, 0
    lea rdi, [worker_arena]
    mov esi, 4
    mov edx, 4
    call arena_alloc
    check_eq rax, [worker_arena + Arena.base]
    mov r12, rax
    mov dword [r12], SENTINEL

    matvec_args output, matrix, vector, 3, 3
    xor edi, edi
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    matvec_args output, matrix, vector, 3, 3
    inc rdi
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    matvec_args output, matrix, vector, 0, 3
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    matvec_args output, matrix, vector, 3, 0
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    matvec_args output, matrix, vector, 3, 3
    xor ecx, ecx
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    matvec_args output + 1, matrix, vector, 3, 3
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    matvec_args output, matrix + 1, vector, 3, 3
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    matvec_args output, matrix, vector + 1, 3, 3
    call matvec_f32_scalar
    check_eq rax, -EINVAL
    check_untouched

    set_case "overflow de dimensões e dos endereços"
    matvec_args output, matrix, vector, 1 << 63, 2
    call matvec_f32_scalar
    check_eq rax, -EOVERFLOW
    matvec_args output, matrix, vector, 1 << 62, 1
    call matvec_f32_scalar
    check_eq rax, -EOVERFLOW
    matvec_args output, matrix, vector, 3, 3
    mov rdx, -4
    call matvec_f32_scalar
    check_eq rax, -EOVERFLOW
    matvec_args output, matrix, vector, 3, 3
    mov rsi, -4
    call matvec_f32_scalar
    check_eq rax, -EOVERFLOW
    matvec_args output, matrix, vector, 3, 3
    mov rcx, -4
    call matvec_f32_scalar
    check_eq rax, -EOVERFLOW
    check_untouched
    check_eq qword [worker_arena + Arena.cursor], 4
    check_eq qword [worker_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT

    set_case "checkpoint ocupado e falha com nova tentativa"
    lea rdi, [worker_arena]
    call arena_checkpoint
    check_eq rax, 0
    matvec_args output, matrix, vector, 3, 3
    call matvec_f32_scalar
    check_eq rax, -EBUSY
    check_untouched
    check_eq qword [worker_arena + Arena.checkpoint], 4
    lea rdi, [worker_arena]
    call arena_rollback
    check_eq rax, 0

    lea rdi, [small_arena]
    mov esi, 27
    call arena_init
    check_eq rax, 0
    lea rdi, [small_arena]
    mov esi, 4
    mov edx, 4
    call arena_alloc
    check_eq rax, [small_arena + Arena.base]
    matvec_args output, matrix, vector, 3, 3, small_arena
    call matvec_f32_scalar
    check_eq rax, -ENOSPC
    check_untouched
    check_eq qword [small_arena + Arena.cursor], 4
    check_eq qword [small_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    matvec_args output, matrix, vector, 1, 3, small_arena
    call matvec_f32_scalar
    check_eq rax, 0
    check_eq dword [output], 0x3fc00000
    check_eq dword [output + 4], SENTINEL
    check_eq dword [output + 8], SENTINEL
    check_eq qword [small_arena + Arena.cursor], 4
    check_eq qword [small_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    lea rdi, [small_arena]
    call arena_destroy
    check_eq rax, 0

    set_case "referência escalar e reuso no limite exato"
    mov r15d, 32
.repeat:
    matvec_args output, matrix, vector, 3, 3
    call matvec_f32_scalar
    check_eq rax, 0
    check_expected output
    check_eq dword [guard_before], SENTINEL
    check_eq dword [guard_after], SENTINEL
    check_eq dword [r12], SENTINEL
    check_eq qword [worker_arena + Arena.cursor], 4
    check_eq qword [worker_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    dec r15d
    jnz .repeat

    set_case "sobreposição da saída com entradas"
    matvec_args alias_vector, matrix, alias_vector, 3, 3
    call matvec_f32_scalar
    check_eq rax, 0
    check_expected alias_vector
    matvec_args alias_matrix, alias_matrix, vector, 3, 3
    call matvec_f32_scalar
    check_eq rax, 0
    check_expected alias_matrix
    check_eq dword [alias_matrix + 12], 0xc0800000
    check_eq qword [worker_arena + Arena.cursor], 4

    set_case "resultados não finitos e preservação de MXCSR"
    mov dword [output], SENTINEL
    mov dword [output + 4], SENTINEL
    mov dword [output + 8], SENTINEL
    stmxcsr [original_mxcsr]
    ldmxcsr [caller_mxcsr]
    matvec_args output, nan_matrix, unit_vector, 2, 1
    call matvec_f32_scalar
    check_eq rax, -ERANGE
    check_untouched
    matvec_args output, inf_matrix, unit_vector, 2, 1
    call matvec_f32_scalar
    check_eq rax, -ERANGE
    check_untouched
    matvec_args output, large_matrix, vector, 2, 1
    call matvec_f32_scalar
    check_eq rax, -ERANGE
    check_untouched
    stmxcsr [restored_mxcsr]
    check_eq dword [restored_mxcsr], 0x4000
    check_eq qword [worker_arena + Arena.cursor], 4
    check_eq qword [worker_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT

    ; 1 + 2^-24 é um empate arredondado para 1 no modo mais próximo e par.
    matvec_args output, rounding_matrix, unit_vector, 1, 2
    call matvec_f32_scalar
    check_eq rax, 0
    stmxcsr [restored_mxcsr]
    check_eq dword [restored_mxcsr], 0x4000
    ldmxcsr [original_mxcsr]
    check_eq dword [output], 0x3f800000
    check_eq dword [output + 4], SENTINEL
    check_eq dword [output + 8], SENTINEL
    check_eq dword [r12], SENTINEL
    check_eq qword [worker_arena + Arena.cursor], 4
    check_eq qword [worker_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT

    set_case "saída alocada antes do checkpoint na mesma arena"
    matvec_args output, matrix, vector, 1, 3
    mov rsi, r12
    call matvec_f32_scalar
    check_eq rax, 0
    check_eq dword [r12], 0x3fc00000
    check_eq qword [worker_arena + Arena.cursor], 4
    check_eq qword [worker_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT

    set_case "Q8_0 com dois blocos por linha, escalas subnormais e saída sobre X"
    matvec_args q8_expected, q8_reference, q8_vector, 2, 64
    call matvec_f32_scalar
    check_eq rax, 0
    matvec_args q8_vector, q8_matrix, q8_vector, 2, 64
    call matvec_q8_0_scalar
    check_eq rax, 0
    mov rax, [q8_expected]
    check_eq qword [q8_vector], rax
    check_eq dword [q8_vector + 8], 0x3f000000

    set_case "geometria, endereços, espaço e posse em Q8_0"
    mov dword [output], SENTINEL
    matvec_args output, q8_matrix, q8_vector, 2, 16
    call matvec_q8_0_scalar
    check_eq rax, -EINVAL
    matvec_args output, q8_matrix, q8_vector + 1, 2, 64
    call matvec_q8_0_scalar
    check_eq rax, -EINVAL
    matvec_args output, q8_matrix, q8_vector, 1 << 62, 32
    call matvec_q8_0_scalar
    check_eq rax, -EOVERFLOW
    matvec_args output, q8_matrix, q8_vector, 1, 1 << 62
    call matvec_q8_0_scalar
    check_eq rax, -EOVERFLOW
    matvec_args output, q8_matrix, q8_vector, 2, 64
    mov rdx, -34
    call matvec_q8_0_scalar
    check_eq rax, -EOVERFLOW
    matvec_args output, q8_matrix, q8_vector, 4, 32
    call matvec_q8_0_scalar
    check_eq rax, -ENOSPC
    lea rdi, [worker_arena]
    call arena_checkpoint
    check_eq rax, 0
    matvec_args output, q8_matrix, q8_vector, 2, 64
    call matvec_q8_0_scalar
    check_eq rax, -EBUSY
    check_eq qword [worker_arena + Arena.checkpoint], 4
    lea rdi, [worker_arena]
    call arena_rollback
    check_eq rax, 0
    check_untouched

    set_case "Q8_0 descarta a saída após falha na última escala ou na ativação"
    lea rsi, [q8_matrix]
    lea rdi, [q8_invalid]
    mov ecx, q8_matrix_bytes
    rep movsb
    ldmxcsr [caller_mxcsr]
    mov word [q8_invalid + q8_last_scale_offset], 0x7e01
    matvec_args output, q8_invalid, q8_vector, 2, 64
    call matvec_q8_0_scalar
    check_eq rax, -ERANGE
    mov word [q8_invalid + q8_last_scale_offset], 0xfc00
    matvec_args output, q8_invalid, q8_vector, 2, 64
    call matvec_q8_0_scalar
    check_eq rax, -ERANGE
    mov dword [q8_vector], 0x7f7fffff
    matvec_args output, q8_matrix, q8_vector, 2, 64
    call matvec_q8_0_scalar
    check_eq rax, -ERANGE
    stmxcsr [restored_mxcsr]
    ldmxcsr [original_mxcsr]
    check_eq dword [restored_mxcsr], 0x4000
    check_untouched
    check_eq qword [worker_arena + Arena.cursor], 4
    check_eq qword [worker_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    lea rdi, [worker_arena]
    call arena_destroy
    check_eq rax, 0

    mov eax, SYS_write
    mov edi, 1
    lea rsi, [passed]
    mov edx, passed_len
    syscall
    xor edi, edi
    jmp exit

fail:
    mov eax, SYS_write
    mov edi, 2
    mov rsi, rbx
    mov edx, ebp
    syscall
    mov edi, 1
exit:
    mov eax, SYS_exit
    syscall

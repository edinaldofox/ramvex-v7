bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern arena_init, arena_destroy, arena_alloc, arena_checkpoint, arena_rollback
extern kv_cache_init, kv_cache_append, kv_cache_checkpoint, kv_cache_commit, kv_cache_destroy
extern attention_f32_scalar
global _start

SENTINEL equ 0x5a5aa5a5

%macro set_case 1
    section .rodata
    %%message: db "Falha na atenção em ", %1, 10
    %%length equ $ - %%message
    section .text
    lea rbx, [%%message]
    mov ebp, %%length
%endmacro

%macro check_eq 2
    cmp %1, %2
    jne fail
%endmacro

%macro call_for 2
    lea rdi, [%2]
    call %1
%endmacro

%macro attend_args 4-6 scratch, cache
    lea rdi, [%6]
    lea rsi, [%5]
    lea rdx, [%1]
    lea rcx, [%2]
    mov r8, %3
    mov r9, %4
%endmacro

%macro append_pair 4
    lea rsi, [%1]
    lea rdx, [%2]
    mov ecx, %3
    call_for kv_cache_append, %4
    check_eq rax, 0
%endmacro

%macro reset_output 0
    mov dword [output], SENTINEL
    mov dword [output + 4], SENTINEL
%endmacro

%macro check_untouched 0
    check_eq dword [output], SENTINEL
    check_eq dword [output + 4], SENTINEL
    check_eq qword [scratch + Arena.cursor], 4
    check_eq qword [scratch + Arena.checkpoint], ARENA_NO_CHECKPOINT
%endmacro

section .rodata
align 8
; O cache recebe as projeções montadas. A referência recalcula K e V de raw_rows.
raw_rows: dd 1.0, 0.0, 0.0, 1.0, 1.0, 1.0, -1.0, 2.0, 2.0, -1.0
keys: dd 1.0, -1.0, 2.0, 1.0, 3.0, 0.0, 3.0, 3.0, 0.0, -3.0
values: dd 1.0, 2.0, -1.0, 1.0, 0.0, 3.0, -3.0, 0.0, 3.0, 3.0
queries: dd 1.0, -0.5, -1.0, 0.5, 0.75, -0.25, 1.25, 1.5, -1.0, 2.0
poison_key: dd 1.0, 1.0
poison_value: dd 9.0, 0x7f800000
bad_query: dd 0x7fc00001, 1.0
huge: dd 0x7f7fffff
negative_huge: dd 0xff7fffff
infinite: dd 0x7f800000
zero: dd 0.0
winning_value: dd -8.0
other_value: dd 3.0
unit_value: dd 1.0
dot_query: dd 0x7f7fffff, 1.0, 0x7f7fffff
dot_key: dd 0x7f7fffff, 1.0, 0xff7fffff
dot_zero: dd 0.0, 0.0, 0.0
dot_value: dd 1.0, 2.0, 3.0
dot_expected: dd 0.6404574756806275
caller_mxcsr: dd 0x4000
align 8
inverse_sqrt_two: dq 0.7071067811865476
tolerance: dq 0.000001
one: dq 1.0
passed: db "RAMVEX: atenção causal conferida com referência escalar", 10
passed_len equ $ - passed

section .data
align 4
guard_before: dd SENTINEL
output: dd SENTINEL, SENTINEL
guard_after: dd SENTINEL

section .bss
alignb 8
cache: resb KvCache_size
sharp_cache: resb KvCache_size
scratch: resb Arena_size
small_scratch: resb Arena_size
reference: resq 2
previous_mxcsr: resd 1
restored_mxcsr: resd 1
inplace: resd 1
dot_output: resd 3

section .text
_start:
    set_case "prefixos e fronteiras de blocos"
    mov esi, 8
    mov edx, 2
    mov ecx, 6
    call_for kv_cache_init, cache
    check_eq rax, 0
    mov esi, 144
    call_for arena_init, scratch
    check_eq rax, 0
    mov esi, 4
    mov edx, 4
    call_for arena_alloc, scratch
    check_eq rax, [scratch + Arena.base]
    mov r12, rax
    mov dword [r12], SENTINEL

    xor r14d, r14d
.position:
    lea rsi, [keys]
    lea rsi, [rsi + r14 * 8]
    lea rdx, [values]
    lea rdx, [rdx + r14 * 8]
    mov ecx, 8
    call_for kv_cache_append, cache
    check_eq rax, 0
    call check_reference
    inc r14d
    cmp r14d, 5
    jb .position
    check_eq qword [cache + KvCache.arena + Arena.cursor], 192

    set_case "posições provisórias e máscara causal"
    call_for kv_cache_checkpoint, cache
    check_eq rax, 0
    append_pair poison_key, poison_value, 8, cache
    reset_output
    attend_args queries, output, 5, 2
    call attention_f32_scalar
    check_eq rax, -ENOENT
    check_untouched
    mov r14d, 4
    call check_reference
    mov esi, 1
    call_for kv_cache_commit, cache
    check_eq rax, 0
    ; A posição zero ignora todos os pares posteriores, inclusive o não finito.
    xor r14d, r14d
    call check_reference
    mov r14d, 4
    call check_reference

    set_case "tamanhos, alinhamento e proteção do cache"
    reset_output
    attend_args queries, output, 6, 2
    call attention_f32_scalar
    check_eq rax, -ENOENT
    attend_args queries, output, 0, 0
    call attention_f32_scalar
    check_eq rax, -EINVAL
    attend_args queries, output, 0, 3
    call attention_f32_scalar
    check_eq rax, -EINVAL
    attend_args queries, output, 0, 1 << 62
    call attention_f32_scalar
    check_eq rax, -EOVERFLOW
    attend_args queries + 1, output, 0, 2
    call attention_f32_scalar
    check_eq rax, -EINVAL
    attend_args queries, output + 1, 0, 2
    call attention_f32_scalar
    check_eq rax, -EINVAL
    attend_args queries, output, 0, 2, cache
    call attention_f32_scalar
    check_eq rax, -EINVAL
    attend_args queries, output, 0, 2
    mov rcx, [cache + KvCache.arena + Arena.base]
    call attention_f32_scalar
    check_eq rax, -EINVAL
    mov rax, [cache + KvCache.arena + Arena.base]
    check_eq dword [rax], 0x3f800000
    attend_args queries, output, 0, 2
    mov rdx, -4
    call attention_f32_scalar
    check_eq rax, -EOVERFLOW
    check_untouched

    set_case "checkpoint ocupado e arena insuficiente"
    call_for arena_checkpoint, scratch
    check_eq rax, 0
    attend_args queries, output, 0, 2
    call attention_f32_scalar
    check_eq rax, -EBUSY
    check_eq qword [scratch + Arena.checkpoint], 4
    call_for arena_rollback, scratch
    check_eq rax, 0
    mov esi, 111
    call_for arena_init, small_scratch
    check_eq rax, 0
    attend_args queries, output, 4, 2, small_scratch
    call attention_f32_scalar
    check_eq rax, -ENOSPC
    check_eq qword [small_scratch + Arena.cursor], 0
    check_eq qword [small_scratch + Arena.checkpoint], ARENA_NO_CHECKPOINT
    call_for arena_destroy, small_scratch
    check_eq rax, 0
    check_untouched

    set_case "entradas não finitas e restauração do MXCSR"
    stmxcsr [previous_mxcsr]
    ldmxcsr [caller_mxcsr]
    attend_args bad_query, output, 0, 2
    call attention_f32_scalar
    check_eq rax, -ERANGE
    check_untouched
    attend_args queries, output, 5, 2
    call attention_f32_scalar
    check_eq rax, -ERANGE
    check_untouched
    stmxcsr [restored_mxcsr]
    check_eq dword [restored_mxcsr], 0x4000
    ldmxcsr [previous_mxcsr]
    call_for kv_cache_destroy, cache
    check_eq rax, 0

    set_case "softmax com pontuações extremas"
    mov esi, 4
    mov edx, 2
    mov ecx, 4
    call_for kv_cache_init, sharp_cache
    check_eq rax, 0
    append_pair huge, winning_value, 4, sharp_cache
    append_pair zero, other_value, 4, sharp_cache
    append_pair negative_huge, other_value, 4, sharp_cache
    mov eax, [huge]
    mov [inplace], eax
    attend_args inplace, inplace, 2, 1, scratch, sharp_cache
    call attention_f32_scalar
    check_eq rax, 0
    check_eq dword [inplace], 0xc1000000
    append_pair infinite, other_value, 4, sharp_cache
    attend_args huge, output, 3, 1, scratch, sharp_cache
    call attention_f32_scalar
    check_eq rax, -ERANGE
    check_untouched
    check_eq dword [r12], SENTINEL
    call_for kv_cache_destroy, sharp_cache
    check_eq rax, 0

    set_case "cancelamento nas reduções"
    mov esi, 4
    mov edx, 2
    mov ecx, 3
    call_for kv_cache_init, sharp_cache
    check_eq rax, 0
    append_pair zero, huge, 4, sharp_cache
    append_pair zero, unit_value, 4, sharp_cache
    append_pair zero, negative_huge, 4, sharp_cache
    attend_args zero, inplace, 2, 1, scratch, sharp_cache
    call attention_f32_scalar
    check_eq rax, 0
    check_eq dword [inplace], 0x3eaaaaab
    call_for kv_cache_destroy, sharp_cache
    check_eq rax, 0
    mov esi, 12
    mov edx, 1
    mov ecx, 2
    call_for kv_cache_init, sharp_cache
    check_eq rax, 0
    append_pair dot_key, dot_value, 12, sharp_cache
    append_pair dot_zero, dot_zero, 12, sharp_cache
    attend_args dot_query, dot_output, 1, 3, scratch, sharp_cache
    call attention_f32_scalar
    check_eq rax, 0
    mov eax, [dot_expected]
    check_eq dword [dot_output], eax
    call_for kv_cache_destroy, sharp_cache
    check_eq rax, 0
    call_for arena_destroy, scratch
    check_eq rax, 0

    mov eax, SYS_write
    mov edi, 1
    lea rsi, [passed]
    mov edx, passed_len
    syscall
    xor edi, edi
    jmp exit

; Usa o índice em r14. Compara cada componente com tolerância abs/rel.
check_reference:
    sub rsp, 8
    attend_args queries, output, r14, 2
    lea rdx, [rdx + r14 * 8]
    call attention_f32_scalar
    check_eq rax, 0
    lea rdi, [queries]
    lea rdi, [rdi + r14 * 8]
    mov rsi, r14
    lea rdx, [reference]
    call reference_attention
    lea rsi, [reference]
    lea rdi, [output]
    xor ecx, ecx
.component:
    movsd xmm1, [rsi + rcx * 8]
    cvtss2sd xmm0, [rdi + rcx * 4]
    subsd xmm0, xmm1
    movq rax, xmm0
    btr rax, 63
    movq xmm0, rax
    movq rax, xmm1
    btr rax, 63
    movq xmm1, rax
    addsd xmm1, [one]
    mulsd xmm1, [tolerance]
    ucomisd xmm0, xmm1
    jp fail
    ja fail
    inc ecx
    cmp ecx, 2
    jb .component
    check_eq dword [guard_before], SENTINEL
    check_eq dword [guard_after], SENTINEL
    check_eq dword [r12], SENTINEL
    check_eq qword [scratch + Arena.cursor], 4
    check_eq qword [scratch + Arena.checkpoint], ARENA_NO_CHECKPOINT
    add rsp, 8
    ret

; rdi = Q, rsi = posição, rdx = saída FP64. Recria as projeções para a
; sequência curta. Usa exponencial x87 direta, suficiente para o fixture.
reference_attention:
    sub rsp, 8
    cvtss2sd xmm6, [rdi]
    cvtss2sd xmm7, [rdi + 4]
    xorpd xmm4, xmm4
    xorpd xmm8, xmm8
    xorpd xmm9, xmm9
    lea r8, [raw_rows]
    xor ecx, ecx
.row:
    cvtss2sd xmm0, [r8 + rcx * 8]
    cvtss2sd xmm1, [r8 + rcx * 8 + 4]
    movapd xmm2, xmm1
    addsd xmm2, xmm1
    addsd xmm2, xmm0
    mulsd xmm2, xmm6
    movapd xmm3, xmm1
    subsd xmm3, xmm0
    mulsd xmm3, xmm7
    addsd xmm2, xmm3
    mulsd xmm2, [inverse_sqrt_two]
    movsd [rsp], xmm2
    fld qword [rsp]
    fldl2e
    fmulp st1, st0
    fld st0
    frndint
    fxch st1
    fsub st0, st1
    f2xm1
    fld1
    faddp st1, st0
    fscale
    fstp st1
    fstp qword [rsp]
    movsd xmm2, [rsp]
    addsd xmm4, xmm2

    movapd xmm3, xmm0
    subsd xmm3, xmm1
    mulsd xmm3, xmm2
    addsd xmm8, xmm3
    addsd xmm0, xmm0
    addsd xmm0, xmm1
    mulsd xmm0, xmm2
    addsd xmm9, xmm0
    inc rcx
    cmp rcx, rsi
    jbe .row
    divsd xmm8, xmm4
    divsd xmm9, xmm4
    movsd [rdx], xmm8
    movsd [rdx + 8], xmm9
    add rsp, 8
    ret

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

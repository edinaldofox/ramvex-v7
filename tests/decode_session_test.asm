bits 64
default rel

%include "linux.inc"
%include "dense_model.inc"
%include "dense_decode.inc"

extern dense_model_map_fd, dense_model_unmap
extern dense_decode_init, dense_decode_prefill, dense_decode_push, dense_decode_destroy
extern kv_cache_get
global _start

CAPACITY equ 17
SENTINEL equ 0x5a5aa5a5
CACHE equ DenseDecodeF32.cache

%macro check 2
    cmp %1, %2
    jne fail
%endmacro

%macro push_id 2
    lea rdi, [session]
    mov esi, %1
    %if %2
        lea rdx, [prediction]
    %else
        xor edx, edx
    %endif
    call dense_decode_push
%endmacro

section .rodata
align 8
prefix: times 16 dq 1
invalid_prefix: dq 1, 3, 5
caller_mxcsr: dd 0x3f80
pass_msg: db "RAMVEX: rollback dos logits e reuso da sessão conferidos", 10
pass_len equ $ - pass_msg
fail_msg: db "RAMVEX: estado inesperado na sessão de decode", 10
fail_len equ $ - fail_msg

section .bss
alignb 8
model: resb DenseModelF32_size
session: resb DenseDecodeF32_size
pair: resb KvEntry_size
snapshot: resb 2 * KV_VECTOR_ALIGNMENT
prediction: resq 1
saved_mxcsr: resd 1

section .text
_start:
    check qword [rsp], 2
    mov rsi, [rsp + 16]
    mov eax, SYS_openat
    mov edi, AT_FDCWD
    mov edx, O_CLOEXEC
    xor r10d, r10d
    syscall
    test rax, rax
    js fail
    mov ebx, eax
    mov esi, eax
    lea rdi, [model]
    call dense_model_map_fd
    check rax, 0
    mov eax, SYS_close
    mov edi, ebx
    syscall
    check rax, 0

    lea rdi, [session]
    lea rsi, [model]
    mov edx, CAPACITY
    call dense_decode_init
    check rax, 0
    lea rdi, [session]
    lea rsi, [model]
    mov edx, CAPACITY
    call dense_decode_init
    check rax, -EBUSY

    mov qword [prediction], SENTINEL
    lea rdi, [session]
    lea rsi, [invalid_prefix]
    mov edx, 3
    lea rcx, [prediction]
    call dense_decode_prefill
    check rax, -EINVAL
    check qword [session + CACHE + KvCache.token_count], 0

    ; A projeção do último token recebe NaN após calcular o par provisório.
    ldmxcsr [caller_mxcsr]
    lea rdi, [session]
    lea rsi, [prefix]
    mov edx, 16
    lea rcx, [prediction]
    call dense_decode_prefill
    check rax, -ERANGE
    stmxcsr [saved_mxcsr]
    check dword [saved_mxcsr], 0x3f80
    check qword [prediction], SENTINEL
    check qword [session + CACHE + KvCache.token_count], 15
    check qword [session + CACHE + KvCache.pending_count], 0
    push_id 1, 0
    check rax, 0
    check qword [session + CACHE + KvCache.token_count], 16

    lea rdi, [session + CACHE]
    xor esi, esi
    lea rdx, [pair]
    call kv_cache_get
    check rax, 0
    mov rsi, [pair + KvEntry.key]
    lea rdi, [snapshot]
    mov ecx, 2 * KV_VECTOR_ALIGNMENT / 8
    rep movsq
    mov r12, [session + CACHE + KvCache.arena + Arena.cursor]

    ; Na fronteira do segundo bloco, o erro também devolve a reserva lógica.
    push_id 4, 1
    check rax, -ERANGE
    check qword [prediction], SENTINEL
    check qword [session + CACHE + KvCache.arena + Arena.cursor], r12
    check qword [session + CACHE + KvCache.pending_count], 0
    check qword [session + CACHE + KvCache.token_count], 16
    check qword [session + CACHE + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    push_id 4, 0
    check rax, 0
    check qword [session + CACHE + KvCache.token_count], CAPACITY
    push_id 0, 1
    check rax, -ENOSPC
    check qword [prediction], SENTINEL
    mov rsi, [pair + KvEntry.key]
    lea rdi, [snapshot]
    mov ecx, 2 * KV_VECTOR_ALIGNMENT / 8
    repe cmpsq
    jne fail

    lea rdi, [session]
    call dense_decode_destroy
    check rax, 0
    lea rdi, [session]
    call dense_decode_destroy
    check rax, 0
    push_id 0, 1
    check rax, -EINVAL
    lea rdi, [model]
    call dense_model_unmap
    check rax, 0
    lea rsi, [pass_msg]
    mov edx, pass_len
    mov edi, 1
    mov eax, SYS_write
    syscall
    xor edi, edi
    jmp exit
fail:
    lea rsi, [fail_msg]
    mov edx, fail_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov edi, 1
exit:
    mov eax, SYS_exit
    syscall

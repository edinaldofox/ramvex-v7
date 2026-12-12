bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern kv_cache_init, kv_cache_append, kv_cache_get, kv_cache_destroy
global _start

%macro set_case 1
    section .rodata
    %%message: db "Falha no cache KV em ", %1, 10
    %%length equ $ - %%message
    section .text
    lea rbx, [%%message]
    mov ebp, %%length
%endmacro

%macro check_eq 2
    cmp %1, %2
    jne fail
%endmacro

%macro init_cache 3-4 cache
    lea rdi, [%4]
    mov rsi, %1
    mov rdx, %2
    mov rcx, %3
    call kv_cache_init
%endmacro

%macro append 3-4 cache
    lea rdi, [%4]
    lea rsi, [%1]
    lea rdx, [%2]
    mov rcx, %3
    call kv_cache_append
%endmacro

%macro get_entry 1-2 cache
    lea rdi, [%2]
    mov rsi, %1
    lea rdx, [entry]
    call kv_cache_get
%endmacro

section .rodata
align 16
    db 0
keys:
%assign token 0
%rep 8
    db token + 1, token + 2, token + 3, token + 4, token + 5
    %assign token token + 1
%endrep
values:
%assign token 0
%rep 8
    db token + 51, token + 61, token + 71, token + 81, token + 91
    %assign token token + 1
%endrep
expected_cursors: dd 96, 96, 96, 192, 192, 192, 256, 256
passed: db "RAMVEX: testes do cache KV passaram", 10
passed_len equ $ - passed

section .bss
alignb 8
cache: resb KvCache_size
other_cache: resb KvCache_size
entry: resb KvEntry_size
resident: resb 1

section .text
_start:
    set_case "argumentos, overflow e falha de mapeamento"
    xor edi, edi
    mov esi, 5
    mov edx, 3
    mov ecx, 8
    call kv_cache_init
    check_eq rax, -EINVAL
    init_cache 0, 3, 8
    check_eq rax, -EINVAL
    init_cache 5, 0, 8
    check_eq rax, -EINVAL
    init_cache 5, 3, 0
    check_eq rax, -EINVAL
    init_cache -1, 3, 8
    check_eq rax, -EOVERFLOW
    init_cache 16, 1, 1 << 60
    check_eq rax, -EOVERFLOW
    init_cache 16, 1, 1 << 59
    check_eq rax, -EOVERFLOW
    init_cache 16, 1, 1 << 57
    check_eq rax, -ENOMEM
    lea rdi, [cache]
    mov ecx, KvCache_size / 8
    xor eax, eax
    repe scasq
    jne fail
    append keys, values, 5
    check_eq rax, -EINVAL
    get_entry 0
    check_eq rax, -EINVAL

    set_case "cache vazio e extensão inválida"
    init_cache 5, 3, 8
    check_eq rax, 0
    init_cache 1, 1, 1
    check_eq rax, -EBUSY
    check_eq qword [cache + KvCache.arena + Arena.capacity], 256
    check_eq qword [cache + KvCache.vector_stride], 16
    mov r12, [cache + KvCache.arena + Arena.base]
    mov qword [entry + KvEntry.length], 123
    get_entry 0
    check_eq rax, -ENOENT
    check_eq qword [entry + KvEntry.length], 123
    append keys, values, 4
    check_eq rax, -EINVAL
    append keys, values, 6
    check_eq rax, -EINVAL
    lea rdi, [cache]
    xor esi, esi
    lea rdx, [values]
    mov ecx, 5
    call kv_cache_append
    check_eq rax, -EINVAL
    lea rdi, [cache]
    lea rsi, [keys]
    mov rdx, -4
    mov ecx, 5
    call kv_cache_append
    check_eq rax, -EOVERFLOW
    check_eq qword [cache + KvCache.token_count], 0
    check_eq qword [cache + KvCache.arena + Arena.cursor], 0

    set_case "passagem de bloco e preservação do prefixo"
    xor r14d, r14d
.append_token:
    cmp r14d, 3
    jne .valid_append
    append keys, values, 4
    check_eq rax, -EINVAL
    check_eq qword [cache + KvCache.token_count], 3
    check_eq qword [cache + KvCache.arena + Arena.cursor], 96
.valid_append:
    lea r15, [r14 + r14 * 4]
    lea rax, [keys]
    lea rsi, [rax + r15]
    lea rax, [values]
    lea rdx, [rax + r15]
    lea rdi, [cache]
    mov ecx, 5
    call kv_cache_append
    check_eq rax, 0
    lea rax, [r14 + 1]
    check_eq qword [cache + KvCache.token_count], rax
    lea rax, [expected_cursors]
    mov eax, [rax + r14 * 4]
    check_eq qword [cache + KvCache.arena + Arena.cursor], rax
    check_eq qword [cache + KvCache.arena + Arena.base], r12
    check_eq byte [r12], 1
    check_eq byte [r12 + 16], 51
    inc r14d
    cmp r14d, 8
    jb .append_token

    set_case "capacidade esgotada e leitura do prefixo completo"
    append keys, values, 5
    check_eq rax, -ENOSPC
    check_eq qword [cache + KvCache.token_count], 8
    check_eq qword [cache + KvCache.arena + Arena.cursor], 256
    xor r14d, r14d
.read_token:
    get_entry r14
    check_eq rax, 0
    check_eq qword [entry + KvEntry.length], 5
    mov rax, r14
    shl rax, 5
    add rax, r12
    check_eq qword [entry + KvEntry.key], rax
    add rax, 16
    check_eq qword [entry + KvEntry.value], rax

    lea r15, [r14 + r14 * 4]
    lea rsi, [keys]
    add rsi, r15
    mov rdi, [entry + KvEntry.key]
    mov ecx, 5
    repe cmpsb
    jne fail
    check_eq byte [rdi], 0
    lea rsi, [values]
    add rsi, r15
    mov rdi, [entry + KvEntry.value]
    mov ecx, 5
    repe cmpsb
    jne fail
    check_eq byte [rdi], 0
    inc r14d
    cmp r14d, 8
    jb .read_token
    mov rax, [entry + KvEntry.key]
    mov r13, rax
    get_entry 8
    check_eq rax, -ENOENT
    check_eq qword [entry + KvEntry.key], r13

    set_case "bloco único parcial e duração das vistas"
    init_cache 5, 64, 1, other_cache
    check_eq rax, 0
    get_entry 0
    check_eq rax, 0
    lea rdi, [other_cache]
    mov rsi, [entry + KvEntry.key]
    mov rdx, [entry + KvEntry.value]
    mov ecx, 5
    call kv_cache_append
    check_eq rax, 0
    check_eq qword [other_cache + KvCache.arena + Arena.cursor], 32

    lea rdi, [cache]
    call kv_cache_destroy
    check_eq rax, 0
    lea rdi, [cache]
    mov ecx, KvCache_size / 8
    xor eax, eax
    repe scasq
    jne fail
    mov eax, SYS_mincore
    mov rdi, r12
    mov esi, 1
    lea rdx, [resident]
    syscall
    check_eq rax, -ENOMEM

    get_entry 0, other_cache
    check_eq rax, 0
    mov rax, [entry + KvEntry.key]
    check_eq dword [rax], 0x04030201
    check_eq byte [rax + 4], 5
    mov rax, [entry + KvEntry.value]
    check_eq dword [rax], 0x51473d33
    check_eq byte [rax + 4], 91
    lea rdi, [other_cache]
    call kv_cache_destroy
    check_eq rax, 0
    lea rdi, [other_cache]
    call kv_cache_destroy
    check_eq rax, 0

    init_cache 5, 3, 1
    check_eq rax, 0
    get_entry 0
    check_eq rax, -ENOENT
    append keys, values, 5
    check_eq rax, 0
    lea rdi, [cache]
    call kv_cache_destroy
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

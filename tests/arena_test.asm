bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern arena_init, arena_destroy, arena_alloc
extern arena_checkpoint, arena_commit, arena_commit_prefix, arena_rollback
global _start

%macro set_case 1
    section .rodata
    %%message: db "Falha na arena em ", %1, 10
    %%length equ $ - %%message
    section .text
    lea rbx, [%%message]
    mov ebp, %%length
%endmacro

%macro check_eq 2
    cmp %1, %2
    jne fail
%endmacro

%macro call_for 1-2 first_arena
    lea rdi, [%2]
    call %1
%endmacro

%macro init_arena 1-2 first_arena
    mov rsi, %1
    call_for arena_init, %2
    check_eq rax, 0
%endmacro

%macro alloc_bytes 2-3 first_arena
    mov rsi, %1
    mov rdx, %2
    call_for arena_alloc, %3
%endmacro

section .rodata
passed: db "RAMVEX: testes da arena passaram", 10
passed_len equ $ - passed

section .bss
alignb 8
first_arena: resb Arena_size
second_arena: resb Arena_size
resident_page: resb 1

section .text
_start:
    set_case "argumentos e descritor inativo"
    xor edi, edi
    mov esi, 1
    call arena_init
    check_eq rax, -EINVAL
    xor edi, edi
    call arena_destroy
    check_eq rax, -EINVAL
    xor edi, edi
    mov esi, 1
    mov edx, 1
    call arena_alloc
    check_eq rax, -EINVAL
    xor esi, esi
    call_for arena_init
    check_eq rax, -EINVAL
    alloc_bytes 1, 1
    check_eq rax, -EINVAL
    call_for arena_checkpoint
    check_eq rax, -EINVAL
    call_for arena_commit
    check_eq rax, -EINVAL
    call_for arena_rollback
    check_eq rax, -EINVAL
    call_for arena_destroy
    check_eq rax, 0

    set_case "mapeamento, falha do kernel e liberação"
    ; Este comprimento excede o espaço de endereços do Linux x86-64.
    mov rsi, 1 << 62
    call_for arena_init
    check_eq rax, -ENOMEM
    check_eq qword [first_arena + Arena.base], 0
    check_eq qword [first_arena + Arena.capacity], 0
    check_eq qword [first_arena + Arena.cursor], 0
    check_eq qword [first_arena + Arena.checkpoint], 0

    init_arena 17
    mov r12, [first_arena + Arena.base]
    mov esi, 1
    call_for arena_init
    check_eq rax, -EBUSY
    check_eq qword [first_arena + Arena.base], r12
    check_eq qword [first_arena + Arena.capacity], 17
    alloc_bytes 17, 1
    check_eq rax, r12
    check_eq byte [rax + 16], 0
    mov byte [rax + 16], 0x5a
    call_for arena_destroy
    check_eq rax, 0
    check_eq qword [first_arena + Arena.base], 0
    check_eq qword [first_arena + Arena.capacity], 0
    check_eq qword [first_arena + Arena.cursor], 0
    check_eq qword [first_arena + Arena.checkpoint], 0

    mov eax, SYS_mincore
    mov rdi, r12
    mov esi, 1
    lea rdx, [resident_page]
    syscall
    check_eq rax, -ENOMEM
    call_for arena_destroy
    check_eq rax, 0

    set_case "reabertura e limite lógico"
    init_arena 65
    mov r12, [first_arena + Arena.base]
    alloc_bytes 1, 1
    check_eq rax, r12
    mov byte [r12], 0xb7
    alloc_bytes 0, 1
    check_eq rax, -EINVAL
    alloc_bytes 1, 0
    check_eq rax, -EINVAL
    alloc_bytes 1, 3
    check_eq rax, -EINVAL
    alloc_bytes -1, 1
    check_eq rax, -EOVERFLOW
    alloc_bytes 1, 64 * 1024
    check_eq rax, -ENOSPC
    alloc_bytes 65, 1
    check_eq rax, -ENOSPC
    check_eq qword [first_arena + Arena.cursor], 1
    alloc_bytes 64, 1
    lea r13, [r12 + 1]
    check_eq rax, r13
    mov byte [rax + 63], 0xda
    alloc_bytes 1, 1
    check_eq rax, -ENOSPC
    check_eq qword [first_arena + Arena.cursor], 65
    check_eq byte [r12], 0xb7
    check_eq byte [r12 + 64], 0xda
    call_for arena_destroy
    check_eq rax, 0

    set_case "alinhamento absoluto e preenchimento"
    init_arena 64 * 1024 + 1
    mov r12, [first_arena + Arena.base]
    alloc_bytes 1, 1
    check_eq rax, r12
    alloc_bytes 16, 64
    lea r13, [r12 + 64]
    check_eq rax, r13
    check_eq qword [first_arena + Arena.cursor], 80

    ; Verifica que é o menor endereço alinhado a partir do cursor atual.
    lea r13, [r12 + 80]
    alloc_bytes 1, 64 * 1024
    test rax, 64 * 1024 - 1
    jnz fail
    cmp rax, r13
    jb fail
    mov rdx, rax
    sub rdx, r13
    cmp rdx, 64 * 1024
    jae fail
    mov byte [rax], 0x38
    sub rax, r12
    inc rax
    check_eq qword [first_arena + Arena.cursor], rax
    call_for arena_destroy
    check_eq rax, 0

    set_case "checkpoint, rollback, commit e isolamento"
    init_arena 32
    init_arena 32, second_arena
    mov r12, [first_arena + Arena.base]
    mov r13, [second_arena + Arena.base]
    cmp r12, r13
    je fail

    alloc_bytes 1, 1
    check_eq rax, r12
    mov byte [rax], 0x44
    call_for arena_checkpoint
    check_eq rax, 0
    alloc_bytes 8, 8
    lea r14, [r12 + 8]
    check_eq rax, r14
    mov qword [rax], 0x12345678
    call_for arena_checkpoint
    check_eq rax, -EBUSY
    alloc_bytes 32, 1
    check_eq rax, -ENOSPC
    check_eq qword [first_arena + Arena.cursor], 16
    call_for arena_rollback, second_arena
    check_eq rax, -EINVAL
    call_for arena_checkpoint, second_arena
    check_eq rax, 0
    alloc_bytes 1, 1, second_arena
    check_eq rax, r13
    mov byte [rax], 0x68

    call_for arena_rollback
    check_eq rax, 0
    check_eq qword [first_arena + Arena.cursor], 1
    check_eq byte [r12], 0x44
    check_eq byte [r13], 0x68
    call_for arena_rollback
    check_eq rax, -EINVAL
    call_for arena_commit, second_arena
    check_eq rax, 0
    check_eq qword [second_arena + Arena.cursor], 1

    call_for arena_checkpoint
    check_eq rax, 0
    alloc_bytes 8, 8
    check_eq rax, r14
    mov qword [rax], 0x23456789
    call_for arena_commit
    check_eq rax, 0
    call_for arena_rollback
    check_eq rax, -EINVAL
    call_for arena_commit
    check_eq rax, -EINVAL
    alloc_bytes 16, 1
    lea r15, [r12 + 16]
    check_eq rax, r15
    check_eq qword [r14], 0x23456789
    check_eq byte [r12], 0x44
    call_for arena_destroy
    check_eq rax, 0
    check_eq byte [r13], 0x68
    call_for arena_destroy, second_arena
    check_eq rax, 0

    set_case "commit com sufixo descartado"
    init_arena 32
    alloc_bytes 4, 1
    mov r12, [first_arena + Arena.base]
    check_eq rax, r12
    mov byte [rax], 0x69
    call_for arena_checkpoint
    check_eq rax, 0
    alloc_bytes 4, 1
    lea r13, [r12 + 4]
    check_eq rax, r13
    mov byte [rax], 0x73
    alloc_bytes 4, 1
    lea r14, [r12 + 8]
    check_eq rax, r14
    mov esi, 3
    call_for arena_commit_prefix
    check_eq rax, -EINVAL
    mov esi, 13
    call_for arena_commit_prefix
    check_eq rax, -EINVAL
    check_eq qword [first_arena + Arena.cursor], 12
    check_eq qword [first_arena + Arena.checkpoint], 4
    mov esi, 8
    call_for arena_commit_prefix
    check_eq rax, 0
    check_eq qword [first_arena + Arena.cursor], 8
    check_eq qword [first_arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    check_eq byte [r12], 0x69
    check_eq byte [r13], 0x73
    mov esi, 8
    call_for arena_commit_prefix
    check_eq rax, -EINVAL
    alloc_bytes 4, 1
    check_eq rax, r14
    call_for arena_destroy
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

bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern arena_init, arena_destroy, matvec_f32_scalar
extern kv_cache_init, kv_cache_append, kv_cache_get, kv_cache_get_draft, kv_cache_destroy
extern kv_cache_checkpoint, kv_cache_commit, kv_cache_rollback
global _start

VECTOR_BYTES equ 8
EOS_ID equ 2

%macro set_case 1
    section .rodata
    %%message: db "Falha no KV especulativo em ", %1, 10
    %%length equ $ - %%message
    section .text
    lea rbx, [%%message]
    mov ebp, %%length
%endmacro

%macro check_eq 2
    cmp %1, %2
    jne fail
%endmacro

%macro init_cache 3
    lea rdi, [%1]
    mov esi, VECTOR_BYTES
    mov edx, %2
    mov ecx, %3
    call kv_cache_init
    check_eq rax, 0
%endmacro

%macro call_for 1-2 speculative
    lea rdi, [%2]
    call %1
%endmacro

%macro append_pair 1-2 speculative
    lea rsi, [%1]
    lea rdx, [%1 + VECTOR_BYTES]
    mov ecx, VECTOR_BYTES
    call_for kv_cache_append, %2
    check_eq rax, 0
%endmacro

%macro read_pair 1-3 speculative, entry
    mov rsi, %1
    lea rdx, [%3]
    call_for kv_cache_get, %2
%endmacro

%macro read_draft 1
    mov rsi, %1
    lea rdx, [entry]
    call_for kv_cache_get_draft
%endmacro

%macro predict_after 1-2 speculative
    mov rsi, %1
    call_for greedy_after, %2
%endmacro

section .rodata
align 4
; K armazena o ID do fixture e um valor distinto. V alimenta a projeção.
prefix_a: dd 0.0, 10.0, 2.0, 1.0
prefix_b: dd 1.0, 20.0, 4.0, 1.0
accepted_a: dd 0.0, 30.0, 1.0, 5.0
accepted_b: dd 1.0, 40.0, 2.0, 6.0
rejected: dd 0.0, 50.0, 9.0, 0.0
correction: dd 1.0, 60.0, -4.0, -2.0
terminal: dd 2.0, 70.0, 1.0, 1.0
projection: dd 1.0, 0.0, 0.0, 1.0, -1.0, -1.0
passed: db "RAMVEX: cache e próximo token equivalentes após a especulação (EOS 2)", 10
passed_len equ $ - passed

section .bss
alignb 8
speculative: resb KvCache_size
conventional: resb KvCache_size
scratch: resb Arena_size
entry: resb KvEntry_size
reference_entry: resb KvEntry_size
scores: resd 3

section .text
_start:
    set_case "abertura e armazenamento provisório"
    call_for kv_cache_checkpoint
    check_eq rax, -EINVAL
    init_cache speculative, 3, 8
    init_cache conventional, 3, 8
    lea rdi, [scratch]
    mov esi, 12
    call arena_init
    check_eq rax, 0

    append_pair prefix_a
    append_pair prefix_b
    read_pair 0
    check_eq rax, 0
    mov r12, [entry + KvEntry.key]
    call_for kv_cache_rollback
    check_eq rax, -EINVAL
    call_for kv_cache_checkpoint
    check_eq rax, 0
    call_for kv_cache_checkpoint
    check_eq rax, -EBUSY
    check_eq qword [speculative + KvCache.arena + Arena.checkpoint], 96

    append_pair accepted_a
    append_pair accepted_b
    mov r15d, 4
.fill_tail:
    append_pair rejected
    dec r15d
    jnz .fill_tail
    check_eq qword [speculative + KvCache.token_count], 2
    check_eq qword [speculative + KvCache.pending_count], 6
    check_eq qword [speculative + KvCache.arena + Arena.cursor], 256
    lea rsi, [rejected]
    lea rdx, [rejected + VECTOR_BYTES]
    mov ecx, VECTOR_BYTES
    call_for kv_cache_append
    check_eq rax, -ENOSPC
    read_pair 2
    check_eq rax, -ENOENT
    check_eq qword [entry + KvEntry.key], r12
    read_draft 7
    check_eq rax, 0
    read_draft 8
    check_eq rax, -ENOENT
    mov esi, 7
    call_for kv_cache_commit
    check_eq rax, -EINVAL
    check_eq qword [speculative + KvCache.pending_count], 6
    check_eq qword [speculative + KvCache.arena + Arena.cursor], 256

    set_case "verificação greedy e commit parcial"
    mov r14d, 2
    xor r15d, r15d
.verify:
    lea rsi, [r14 - 1]
    call_for greedy_after
    mov r13d, eax
    read_draft r14
    check_eq rax, 0
    mov rax, [entry + KvEntry.key]
    cvttss2si eax, [rax]
    cmp eax, r13d
    jne .rejection
    inc r15d
    inc r14d
    cmp r14d, 8
    jb .verify
    jmp fail
.rejection:
    check_eq r13d, 1
    check_eq r15d, 2
    mov esi, r15d
    call_for kv_cache_commit
    check_eq rax, 0
    check_eq qword [speculative + KvCache.token_count], 4
    check_eq qword [speculative + KvCache.pending_count], 0
    check_eq qword [speculative + KvCache.arena + Arena.cursor], 192
    check_eq qword [speculative + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    read_draft 4
    check_eq rax, -ENOENT
    read_pair 0
    check_eq rax, 0
    check_eq qword [entry + KvEntry.key], r12

    set_case "prefixo e próxima previsão da execução convencional"
    append_pair correction
    append_pair prefix_a, conventional
    append_pair prefix_b, conventional
    predict_after 1, conventional
    check_eq eax, 0
    append_pair accepted_a, conventional
    predict_after 2, conventional
    check_eq eax, 1
    append_pair accepted_b, conventional
    predict_after 3, conventional
    check_eq eax, r13d
    append_pair correction, conventional
    call compare_prefixes
    predict_after 4, speculative
    check_eq eax, EOS_ID
    predict_after 4, conventional
    check_eq eax, EOS_ID

    set_case "rollback abre espaço para a próxima alocação"
    call_for kv_cache_checkpoint
    check_eq rax, 0
    append_pair rejected
    append_pair rejected
    check_eq qword [speculative + KvCache.arena + Arena.cursor], 256
    call_for kv_cache_rollback
    check_eq rax, 0
    check_eq qword [speculative + KvCache.arena + Arena.cursor], 192
    check_eq qword [speculative + KvCache.pending_count], 0
    read_draft 5
    check_eq rax, -ENOENT
    call compare_prefixes
    call_for kv_cache_destroy
    check_eq rax, 0
    call_for kv_cache_destroy, conventional
    check_eq rax, 0

    set_case "aceitação total e rejeição total a partir do cache vazio"
    init_cache speculative, 8, 2
    call_for kv_cache_checkpoint
    check_eq rax, 0
    append_pair rejected
    xor esi, esi
    call_for kv_cache_commit
    check_eq rax, 0
    check_eq qword [speculative + KvCache.token_count], 0
    check_eq qword [speculative + KvCache.pending_count], 0
    check_eq qword [speculative + KvCache.arena + Arena.cursor], 0
    call_for kv_cache_checkpoint
    check_eq rax, 0
    append_pair terminal
    mov esi, 1
    call_for kv_cache_commit
    check_eq rax, 0
    check_eq qword [speculative + KvCache.token_count], 1
    check_eq qword [speculative + KvCache.pending_count], 0
    check_eq qword [speculative + KvCache.arena + Arena.cursor], 64
    read_pair 0
    check_eq rax, 0
    mov rax, [entry + KvEntry.key]
    cvttss2si eax, [rax]
    check_eq eax, EOS_ID
    call_for kv_cache_destroy
    check_eq rax, 0
    lea rdi, [scratch]
    call arena_destroy
    check_eq rax, 0

    mov eax, SYS_write
    mov edi, 1
    lea rsi, [passed]
    mov edx, passed_len
    syscall
    xor edi, edi
    jmp exit

; rdi = cache, rsi = índice anterior. Projeta V e devolve o argmax em eax.
; Em empate o menor índice vence. Esta projeção é apenas o fixture do teste.
greedy_after:
    sub rsp, 8
    lea rdx, [entry]
    call kv_cache_get_draft
    check_eq rax, 0
    lea rdi, [scratch]
    lea rsi, [scores]
    lea rdx, [projection]
    mov rcx, [entry + KvEntry.value]
    mov r8d, 3
    mov r9d, 2
    call matvec_f32_scalar
    check_eq rax, 0
    xor eax, eax
    movss xmm0, [scores]
    movss xmm1, [scores + 4]
    ucomiss xmm1, xmm0
    jbe .last
    mov eax, 1
    movaps xmm0, xmm1
.last:
    movss xmm1, [scores + 8]
    ucomiss xmm1, xmm0
    jbe .done
    mov eax, EOS_ID
.done:
    add rsp, 8
    ret

compare_prefixes:
    push r14
    check_eq qword [speculative + KvCache.token_count], 5
    check_eq qword [conventional + KvCache.token_count], 5
    xor r14d, r14d
.pair:
    read_pair r14
    check_eq rax, 0
    read_pair r14, conventional, reference_entry
    check_eq rax, 0
    check_eq qword [entry + KvEntry.length], VECTOR_BYTES
    check_eq qword [reference_entry + KvEntry.length], VECTOR_BYTES
    mov rsi, [entry + KvEntry.key]
    mov rdi, [reference_entry + KvEntry.key]
    mov ecx, VECTOR_BYTES
    repe cmpsb
    jne fail
    mov rsi, [entry + KvEntry.value]
    mov rdi, [reference_entry + KvEntry.value]
    mov ecx, VECTOR_BYTES
    repe cmpsb
    jne fail
    inc r14d
    cmp r14d, 5
    jb .pair
    pop r14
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

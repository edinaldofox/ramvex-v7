bits 64
default rel

%include "linux.inc"
%include "structures.inc"
%include "transformer.inc"

extern arena_init, arena_alloc, arena_destroy
extern kv_cache_init, kv_cache_append, kv_cache_get, kv_cache_destroy
extern kv_cache_checkpoint, kv_cache_rollback
extern transformer_block_f32_scalar
global _start

WIDTH equ 3
HIDDEN_WIDTH equ 4
TOKENS equ 5
VECTOR_BYTES equ WIDTH * 4
SENTINEL equ 0x5a5aa5a5

%macro set_case 1
    section .rodata
    %%message: db "Falha no bloco Transformer em ", %1, 10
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

%macro block_args 3-5 workspace, kernel_scratch
    lea rdi, [%1]
    lea rsi, [cache]
    lea rdx, [%4]
    lea rcx, [%5]
    lea r8, [%2]
    lea r9, [%3]
%endmacro

%macro describe_weights 2
    dq WIDTH, HIDDEN_WIDTH
    dd %1, 0
    dq attention_norm, feed_forward_norm, wq, wk, wv, wo, w1, %2
%endmacro

section .rodata
align 8
weights: describe_weights 0.00001, w2
bad_weights: describe_weights 0.00001, bad_w2
bad_epsilon: describe_weights 0x7fc00001, w2

; Saídas esperadas calculadas por referência escalar com arredondamento FP32
; nas projeções e nos resíduos, partindo dos pesos e vetores sintéticos.
attention_norm:
    dd 0x3f800000, 0x3f000000, 0x3fa00000
feed_forward_norm:
    dd 0x3f400000, 0x3f800000, 0x3f000000
wq:
    dd 0x3f000000, 0x3e800000, 0xbe000000
    dd 0xbe800000, 0x3f400000, 0x3e800000
    dd 0x3ec00000, 0xbe000000, 0x3f000000
wk:
    dd 0x3f400000, 0xbe800000, 0x3e000000
    dd 0x3e800000, 0x3f000000, 0xbec00000
    dd 0x00000000, 0x3e000000, 0x3f000000
wv:
    dd 0x3e800000, 0x3f000000, 0x3e000000
    dd 0xbf400000, 0x3e800000, 0x3f000000
    dd 0x3e000000, 0xbec00000, 0x3f400000
wo:
    dd 0x3f000000, 0xbe800000, 0x3e800000
    dd 0x3e000000, 0x3f200000, 0xbe800000
    dd 0xbf000000, 0x3e800000, 0x3f000000
w1:
    dd 0x3f000000, 0x3e800000, 0xbe000000
    dd 0xbf000000, 0x3e000000, 0x3ec00000
    dd 0x3e800000, 0xbf000000, 0x3f000000
    dd 0xbe000000, 0x3f400000, 0x3e800000
w2:
    dd 0x3f000000, 0x3e000000, 0xbe800000, 0x3ec00000
    dd 0xbe800000, 0x3f400000, 0x3e800000, 0xbe000000
    dd 0x3e000000, 0xbec00000, 0x3f200000, 0x3e800000
inputs:
    dd 0x3f800000, 0xbf000000, 0x3e800000
    dd 0x00000000, 0x00000000, 0x00000000
    dd 0x3f000000, 0x3f800000, 0xbf400000
    dd 0xbe000000, 0x3e800000, 0x3f000000
    dd 0x3fc00000, 0xbf600000, 0xbf000000
expected:
    dd 0x3fb86a25, 0xbf8d4947, 0x3f461583
    dd 0x3d8795e8, 0xbe2b8fd4, 0x3f09d1cc
    dd 0x3f96a456, 0x3ed436c0, 0xbf6ab00f
    dd 0x3ec3029f, 0x3e9f4665, 0x3f1725bf
    dd 0x3fe47c5a, 0xbf8ac6c9, 0xbd9a9f78
expected_keys:
    dd 0x3fa4ca66, 0x3c418400, 0x3e4183fe
    dd 0x00000000, 0x00000000, 0x00000000
    dd 0x3e2ef7a4, 0x3f6f4b26, 0xbf05cc6d
    dd 0xbe1121b8, 0xbf1d39dd, 0x3f7dfb03
    dd 0x3f8dda42, 0x3ebfb152, 0xbeb430ec
expected_values:
    dd 0x3e7dfd3e, 0xbf7dfd3c, 0x3f2f5f9e
    dd 0x00000000, 0x00000000, 0x00000000
    dd 0x3ea9d23c, 0xbf6cb873, 0xbf885f21
    dd 0x3ea95202, 0x3fa95202, 0x3f9d39dd
    dd 0x3d995aa8, 0xbfbdc696, 0xbde60800
bad_w2:
    dd 0x7fc00001
    times WIDTH * HIDDEN_WIDTH - 1 dd 0.0
tolerance: dq 0.000001
one: dq 1.0
caller_mxcsr: dd 0x4000
passed: db "RAMVEX: bloco Transformer e cache KV conferidos (cinco tokens)", 10
passed_len equ $ - passed

section .data
align 4
guard_before: dd SENTINEL
output: times WIDTH dd SENTINEL
guard_after: dd SENTINEL

section .bss
alignb 8
cache: resb KvCache_size
entry: resb KvEntry_size
workspace: resb Arena_size
kernel_scratch: resb Arena_size
short_workspace: resb Arena_size
short_kernel: resb Arena_size
original_mxcsr: resd 1
restored_mxcsr: resd 1
inplace: resd WIDTH + 1

section .text
_start:
    set_case "inicialização e limites de argumentos"
    mov esi, VECTOR_BYTES
    mov edx, 2
    mov ecx, TOKENS
    call_for kv_cache_init, cache
    check_eq rax, 0

    mov esi, 68
    call_for arena_init, workspace
    check_eq rax, 0
    mov esi, 4
    mov edx, 4
    call_for arena_alloc, workspace
    check_eq rax, [workspace + Arena.base]
    mov r13, rax
    mov dword [r13], SENTINEL

    mov esi, 144
    call_for arena_init, kernel_scratch
    check_eq rax, 0
    mov esi, 4
    mov edx, 4
    call_for arena_alloc, kernel_scratch
    check_eq rax, [kernel_scratch + Arena.base]
    mov r14, rax
    mov dword [r14], SENTINEL

    block_args weights, inputs, output, workspace, workspace
    call transformer_block_f32_scalar
    check_eq rax, -EINVAL
    block_args bad_epsilon, inputs, output
    call transformer_block_f32_scalar
    check_eq rax, -EINVAL
    block_args weights, inputs, output
    mov r9, [cache + KvCache.arena + Arena.base]
    call transformer_block_f32_scalar
    check_eq rax, -EINVAL
    block_args weights, inputs, output
    mov r8, -4
    call transformer_block_f32_scalar
    check_eq rax, -EOVERFLOW
    check_eq qword [cache + KvCache.token_count], 0
    call check_arenas

    xor r12d, r12d
.token:
    cmp r12d, 2
    jne .run
    call exercise_failures
.run:
    set_case "saída escalar e confirmação dos tokens"
    lea r15, [r12 + r12 * 2]
    block_args weights, inputs, output
    lea r8, [r8 + r15 * 4]
    cmp r12d, TOKENS - 1
    jne .separate
    mov rsi, r8
    lea rdi, [inplace]
    mov ecx, WIDTH
    rep movsd
    mov dword [rdi], SENTINEL
    block_args weights, inplace, inplace
    call transformer_block_f32_scalar
    check_eq rax, 0
    check_eq dword [inplace + VECTOR_BYTES], SENTINEL
    lea rdi, [inplace]
    jmp .compare
.separate:
    call transformer_block_f32_scalar
    check_eq rax, 0
    lea rdi, [output]
.compare:
    lea rsi, [expected]
    lea rsi, [rsi + r15 * 4]
    call compare_vector
    lea rax, [r12 + 1]
    check_eq qword [cache + KvCache.token_count], rax
    check_eq qword [cache + KvCache.pending_count], 0
    check_eq qword [cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    call compare_cache
    call check_arenas
    inc r12d
    cmp r12d, TOKENS
    jb .token

    set_case "esgotamento da capacidade"
    check_eq qword [cache + KvCache.arena + Arena.cursor], 160
    call fill_output
    block_args weights, inputs, output
    call transformer_block_f32_scalar
    check_eq rax, -ENOSPC
    call check_output_unchanged
    check_eq qword [cache + KvCache.token_count], TOKENS
    call compare_cache
    call check_arenas
    call_for kv_cache_destroy, cache
    check_eq rax, 0
    call_for arena_destroy, workspace
    check_eq rax, 0
    call_for arena_destroy, kernel_scratch
    check_eq rax, 0

    mov eax, SYS_write
    mov edi, 1
    lea rsi, [passed]
    mov edx, passed_len
    syscall
    xor edi, edi
    jmp exit

exercise_failures:
    sub rsp, 8
    set_case "falhas preservam prefixo, saída e arenas"
    check_eq qword [cache + KvCache.arena + Arena.cursor], 64
    call fill_output

    mov esi, 51
    call_for arena_init, short_workspace
    check_eq rax, 0
    block_args weights, inputs + 24, output, short_workspace
    call transformer_block_f32_scalar
    check_eq rax, -ENOSPC
    check_eq qword [short_workspace + Arena.cursor], 0
    check_eq qword [short_workspace + Arena.checkpoint], ARENA_NO_CHECKPOINT
    call_for arena_destroy, short_workspace
    check_eq rax, 0

    ; A terceira posição abre um bloco. O temporário de atenção exige 96 bytes.
    mov esi, 95
    call_for arena_init, short_kernel
    check_eq rax, 0
    block_args weights, inputs + 24, output, workspace, short_kernel
    call transformer_block_f32_scalar
    check_eq rax, -ENOSPC
    check_eq qword [short_kernel + Arena.cursor], 0
    check_eq qword [short_kernel + Arena.checkpoint], ARENA_NO_CHECKPOINT
    check_eq qword [cache + KvCache.arena + Arena.cursor], 64
    check_eq qword [cache + KvCache.token_count], 2
    check_eq qword [cache + KvCache.pending_count], 0
    call_for arena_destroy, short_kernel
    check_eq rax, 0

    ; O NaN em W2 aparece depois da atenção, com o par ainda provisório.
    stmxcsr [original_mxcsr]
    ldmxcsr [caller_mxcsr]
    block_args bad_weights, inputs + 24, output
    call transformer_block_f32_scalar
    check_eq rax, -ERANGE
    stmxcsr [restored_mxcsr]
    check_eq dword [restored_mxcsr], 0x4000
    ldmxcsr [original_mxcsr]
    check_eq qword [cache + KvCache.arena + Arena.cursor], 64
    check_eq qword [cache + KvCache.token_count], 2
    check_eq qword [cache + KvCache.pending_count], 0
    check_eq qword [cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT

    ; O bloco preserva uma transação que já pertence ao chamador.
    call_for kv_cache_checkpoint, cache
    check_eq rax, 0
    lea rsi, [expected_keys + 24]
    lea rdx, [expected_values + 24]
    mov ecx, VECTOR_BYTES
    call_for kv_cache_append, cache
    check_eq rax, 0
    block_args weights, inputs + 24, output
    call transformer_block_f32_scalar
    check_eq rax, -EBUSY
    check_eq qword [cache + KvCache.arena + Arena.checkpoint], 64
    check_eq qword [cache + KvCache.pending_count], 1
    call_for kv_cache_rollback, cache
    check_eq rax, 0
    check_eq qword [cache + KvCache.arena + Arena.cursor], 64
    call check_output_unchanged
    call compare_cache
    call check_arenas
    add rsp, 8
    ret

compare_cache:
    push r15
    xor r15d, r15d
    cmp qword [cache + KvCache.token_count], TOKENS
    ja fail
.next:
    cmp r15, [cache + KvCache.token_count]
    jae .done
    mov rsi, r15
    lea rdx, [entry]
    call_for kv_cache_get, cache
    check_eq rax, 0
    check_eq qword [entry + KvEntry.length], VECTOR_BYTES
    lea rax, [r15 + r15 * 2]
    lea rsi, [expected_keys]
    lea rsi, [rsi + rax * 4]
    mov rdi, [entry + KvEntry.key]
    call compare_vector
    lea rax, [r15 + r15 * 2]
    lea rsi, [expected_values]
    lea rsi, [rsi + rax * 4]
    mov rdi, [entry + KvEntry.value]
    call compare_vector
    inc r15
    jmp .next
.done:
    pop r15
    ret

; rdi = obtido, rsi = referência. Verifica tolerância por componente.
compare_vector:
    xor ecx, ecx
.component:
    cvtss2sd xmm0, [rdi + rcx * 4]
    cvtss2sd xmm1, [rsi + rcx * 4]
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
    cmp ecx, WIDTH
    jb .component
    ret

fill_output:
    lea rdi, [output]
    mov eax, SENTINEL
    mov ecx, WIDTH
    rep stosd
    ret

check_output_unchanged:
    lea rdi, [output]
    mov eax, SENTINEL
    mov ecx, WIDTH
    repe scasd
    jne fail
    ret

check_arenas:
    check_eq qword [workspace + Arena.cursor], 4
    check_eq qword [workspace + Arena.checkpoint], ARENA_NO_CHECKPOINT
    check_eq qword [kernel_scratch + Arena.cursor], 4
    check_eq qword [kernel_scratch + Arena.checkpoint], ARENA_NO_CHECKPOINT
    check_eq dword [r13], SENTINEL
    check_eq dword [r14], SENTINEL
    check_eq dword [guard_before], SENTINEL
    check_eq dword [guard_after], SENTINEL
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

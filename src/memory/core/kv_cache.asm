bits 64
default rel

%include "linux.inc"
%include "structures.inc"

extern arena_init, arena_alloc, arena_destroy
extern arena_checkpoint, arena_commit_prefix, arena_rollback
global kv_cache_init:function, kv_cache_append:function
global kv_cache_get:function, kv_cache_get_draft:function, kv_cache_destroy:function
global kv_cache_checkpoint:function, kv_cache_commit:function, kv_cache_rollback:function

section .text

; ABI SysV AMD64 em todas as funções. Os registradores não voláteis são
; preservados. O descritor fica fora da arena e é de posse do chamador.

; rdi = KvCache zerado, rsi = bytes de cada vetor, rdx = tokens por bloco,
; rcx = capacidade em tokens. rax = 0 ou -errno. Exige posse exclusiva.
; O cache adquire a arena só no sucesso. A reserva é virtual, em bytes.
kv_cache_init:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    test rsi, rsi
    jz .invalid
    test rdx, rdx
    jz .invalid
    test rcx, rcx
    jz .invalid
    cmp qword [rdi + KvCache.token_capacity], 0
    jne .busy

    mov r8, rsi
    mov r9, rdx
    add rsi, KV_VECTOR_ALIGNMENT - 1
    jc .overflow
    and rsi, -KV_VECTOR_ALIGNMENT
    mov rax, rsi
    mul rcx
    test rdx, rdx
    jnz .overflow
    add rax, rax
    jc .overflow

    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, r8
    mov r13, rsi
    mov r14, r9
    mov r15, rcx
    lea rdi, [rbx + KvCache.arena]
    mov rsi, rax
    call arena_init
    test rax, rax
    jnz .return
    mov [rbx + KvCache.vector_bytes], r12
    mov [rbx + KvCache.vector_stride], r13
    mov [rbx + KvCache.block_tokens], r14
    mov [rbx + KvCache.token_capacity], r15
    mov [rbx + KvCache.token_count], rax
    mov [rbx + KvCache.pending_count], rax
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = cache, rsi = K, rdx = V, rcx = bytes de cada vetor.
; rax = 0 ou -errno. As regiões de leitura são válidas até o retorno e
; podem vir de pares anteriores. O chamador mantém posse exclusiva.
; Com checkpoint ativo só a contagem provisória avança. Erros preservam
; o estado e o conteúdo dos pares anteriores.
kv_cache_append:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + KvCache.token_capacity], 0
    je .invalid
    test rsi, rsi
    jz .invalid
    test rdx, rdx
    jz .invalid
    cmp rcx, [rdi + KvCache.vector_bytes]
    jne .invalid
    lea rax, [rsi + rcx]
    cmp rax, rsi
    jb .overflow
    lea rax, [rdx + rcx]
    cmp rax, rdx
    jb .overflow
    mov r8, [rdi + KvCache.token_count]
    add r8, [rdi + KvCache.pending_count]
    cmp r8, [rdi + KvCache.token_capacity]
    jae .full

    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov rax, r8
    xor edx, edx
    div qword [rbx + KvCache.block_tokens]
    test rdx, rdx
    jnz .existing_block

    ; O último bloco pode conter só o restante da capacidade configurada.
    mov rsi, [rbx + KvCache.token_capacity]
    sub rsi, r8
    cmp rsi, [rbx + KvCache.block_tokens]
    cmova rsi, [rbx + KvCache.block_tokens]
    imul rsi, [rbx + KvCache.vector_stride]
    add rsi, rsi
    lea rdi, [rbx + KvCache.arena]
    mov edx, KV_VECTOR_ALIGNMENT
    call arena_alloc
    test rax, rax
    js .return
    jmp .store

.existing_block:
    imul r8, [rbx + KvCache.vector_stride]
    mov rax, [rbx + KvCache.arena + Arena.base]
    lea rax, [rax + r8 * 2]
.store:
    mov rdi, rax
    mov rsi, r12
    mov rcx, [rbx + KvCache.vector_bytes]
    rep movsb
    mov rdi, [rbx + KvCache.vector_stride]
    add rdi, rax
    mov rsi, r13
    mov rcx, [rbx + KvCache.vector_bytes]
    rep movsb
    cmp qword [rbx + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .publish_pending
    inc qword [rbx + KvCache.token_count]
    jmp .done
.publish_pending:
    inc qword [rbx + KvCache.pending_count]
.done:
    xor eax, eax
.return:
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret
.full:
    mov rax, -ENOSPC
    ret

; rdi = cache, rsi = índice iniciado em zero, rdx = KvEntry de saída.
; rax = 0 ou -errno. Expõe apenas pares confirmados, lidos até a destruição.
; A consulta exige sincronização com escritores e com a liberação do mapa.
kv_cache_get:
    xor ecx, ecx
    jmp get_entry

; Mesmos argumentos e retorno. Expõe pares confirmados e provisórios.
; Exige posse exclusiva. Vistas provisórias expiram ao fechar a transação.
kv_cache_get_draft:
    mov ecx, 1
get_entry:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    test rdx, rdx
    jz .invalid
    test dl, 7
    jnz .invalid
    cmp qword [rdi + KvCache.token_capacity], 0
    je .invalid
    mov rax, [rdi + KvCache.token_count]
    test ecx, ecx
    jz .check_index
    add rax, [rdi + KvCache.pending_count]
.check_index:
    cmp rsi, rax
    jae .missing

    mov rcx, [rdi + KvCache.vector_stride]
    imul rsi, rcx
    mov rax, [rdi + KvCache.arena + Arena.base]
    lea rax, [rax + rsi * 2]
    mov [rdx + KvEntry.key], rax
    add rax, rcx
    mov [rdx + KvEntry.value], rax
    mov rcx, [rdi + KvCache.vector_bytes]
    mov [rdx + KvEntry.length], rcx
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
.missing:
    mov rax, -ENOENT
    ret

; rdi = cache. rax = 0 ou -errno. Abre uma única transação de posse exclusiva.
; Preserva o prefixo confirmado e reserva a próxima posição para o rascunho.
kv_cache_checkpoint:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + KvCache.token_capacity], 0
    je .invalid
    lea rdi, [rdi + KvCache.arena]
    jmp arena_checkpoint
.invalid:
    mov rax, -EINVAL
    ret

; rdi = cache, rsi = quantidade de pares provisórios aceitos desde a marca.
; rax = 0 ou -EINVAL. Confirma o prefixo aceito e libera os blocos descartados.
; Exige posse exclusiva e fim de todos os usos de vistas provisórias.
kv_cache_commit:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + KvCache.token_capacity], 0
    je .invalid
    cmp qword [rdi + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    je .invalid
    cmp rsi, [rdi + KvCache.pending_count]
    ja .invalid

    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov r12, [rbx + KvCache.token_count]
    lea rdi, [rbx + KvCache.arena]
    test rsi, rsi
    jz .discard_all

    add r12, rsi
    mov rcx, [rbx + KvCache.block_tokens]
    mov rax, r12
    xor edx, edx
    div rcx
    mov rsi, r12
    test rdx, rdx
    jz .commit_prefix

    ; Mantém o último bloco ocupado, limitado pela capacidade do cache.
    sub rcx, rdx
    mov rax, [rbx + KvCache.token_capacity]
    sub rax, r12
    cmp rcx, rax
    cmova rcx, rax
    add rsi, rcx
.commit_prefix:
    imul rsi, [rbx + KvCache.vector_stride]
    add rsi, rsi
    call arena_commit_prefix
    jmp .publish
.discard_all:
    call arena_rollback
.publish:
    test rax, rax
    jnz .return
    mov [rbx + KvCache.token_count], r12
    mov [rbx + KvCache.pending_count], rax
.return:
    add rsp, 8
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = cache. rax = 0 ou -EINVAL. Descarta todo o rascunho e consome a marca.
; Exige posse exclusiva e fim de todos os usos de vistas provisórias.
kv_cache_rollback:
    xor esi, esi
    jmp kv_cache_commit

; rdi = cache. rax = 0 ou -errno. Exige posse exclusiva e leitores inativos.
; Libera o mapa e invalida as vistas no sucesso. Aceita descritor zerado.
kv_cache_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    mov rbx, rdi
    lea rdi, [rbx + KvCache.arena]
    call arena_destroy
    test rax, rax
    jnz .return
    mov [rbx + KvCache.vector_bytes], rax
    mov [rbx + KvCache.vector_stride], rax
    mov [rbx + KvCache.block_tokens], rax
    mov [rbx + KvCache.token_capacity], rax
    mov [rbx + KvCache.token_count], rax
    mov [rbx + KvCache.pending_count], rax
.return:
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

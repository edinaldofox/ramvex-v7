bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"

extern stories_decode_check_output, stories_decode_draft_batch
extern kv_cache_checkpoint, kv_cache_commit, kv_cache_rollback
global stories_verify_greedy:function

struc VerifyFrame
 .candidates: resq STORIES_CONTEXT
 .predictions: resq STORIES_CONTEXT + 1
 .failure: resq 1
 .pad: resq 1
endstruc

section .text

; rdi = sessão com previsão greedy, rsi = candidatos uint64_t, rdx = contagem,
; rcx = ID EOS, r8 = StoriesVerification de saída. Retorna 0 ou -errno.
; Possui a sessão e o checkpoint durante a rodada. Um erro preserva
; o prefixo, a previsão confirmada e a saída. A correção ou o token extra
; é devolvido sem consumir sua posição.
stories_verify_greedy:
    test rdi, rdi
    jz .invalid
    test r8, r8
    jz .invalid
    mov rax, rdi
    or rax, rsi
    or rax, r8
    test al, 7
    jnz .invalid
    cmp rcx, STORIES_VOCABULARY
    jae .invalid
    cmp rdx, STORIES_CONTEXT
    ja .full
    test rdx, rdx
    jz .session
    test rsi, rsi
    jz .invalid
    lea rax, [rsi + rdx * 8]
    cmp rax, rsi
    jb .overflow
.session:
    cmp qword [rdi + StoriesDecode.model], 0
    je .invalid
    cmp qword [rdi + StoriesDecode.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy
    cmp qword [rdi + StoriesDecode.next_token], STORIES_VOCABULARY
    jae .invalid

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, VerifyFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, r8
    mov r15, rcx
    mov rsi, r8
    mov edx, StoriesVerification_size
    call stories_decode_check_output
    test rax, rax
    jnz .return

    ; Copia o lote antes de abrir a marca. EOS encerra o rascunho avaliável.
    mov rbp, r13
    xor ecx, ecx
.validate:
    cmp rcx, r13
    je .seed
    mov rax, [r12 + rcx * 8]
    cmp rax, STORIES_VOCABULARY
    jae .bad_candidate
    mov [rsp + VerifyFrame.candidates + rcx * 8], rax
    cmp rax, r15
    jne .advance
    cmp rcx, rbp
    cmovb rbp, rcx
.advance:
    inc rcx
    jmp .validate
.seed:
    mov rax, [rbx + StoriesDecode.next_token]
    mov [rsp + VerifyFrame.predictions], rax
    xor r13d, r13d
    cmp rax, r15
    je .publish
    test rbp, rbp
    jz .publish

    mov rdx, [rbx + StoriesDecode.cache + KvCache.token_capacity]
    sub rdx, [rbx + StoriesDecode.cache + KvCache.token_count]
    cmp rbp, rdx
    ja .context_full
    lea rdi, [rbx + StoriesDecode.cache]
    call kv_cache_checkpoint
    test rax, rax
    jnz .return

    xor r15d, r15d
.draft:
    mov rdi, rbx
    lea rsi, [rsp + VerifyFrame.candidates + r15 * 8]
    lea rcx, [rsp + VerifyFrame.predictions + r15 * 8 + 8]
    mov rdx, rbp
    sub rdx, r15
    mov eax, STORIES_BATCH_SIZE
    cmp rdx, rax
    cmova rdx, rax
    add r15, rdx
    call stories_decode_draft_batch
    test rax, rax
    jnz .rollback
    cmp r15, rbp
    jb .draft

.verify:
    cmp r13, rbp
    jae .commit
    mov rax, [rsp + VerifyFrame.candidates + r13 * 8]
    cmp rax, [rsp + VerifyFrame.predictions + r13 * 8]
    jne .commit
    inc r13
    jmp .verify
.commit:
    lea rdi, [rbx + StoriesDecode.cache]
    mov rsi, r13
    call kv_cache_commit
    test rax, rax
    jnz .rollback
.publish:
    mov rax, [rsp + VerifyFrame.predictions + r13 * 8]
    mov [rbx + StoriesDecode.next_token], rax
    mov [r14 + StoriesVerification.accepted], r13
    mov [r14 + StoriesVerification.next_token], rax
    xor eax, eax
    jmp .return
.rollback:
    mov [rsp + VerifyFrame.failure], rax
    lea rdi, [rbx + StoriesDecode.cache]
    call kv_cache_rollback
    test rax, rax
    cmovz rax, [rsp + VerifyFrame.failure]
    jmp .return
.context_full:
    mov rax, -ENOSPC
    jmp .return
.bad_candidate:
    mov rax, -EINVAL
.return:
    add rsp, VerifyFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret
.full:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

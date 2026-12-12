bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"

extern stories_decode_check_output, stories_decode_draft_logits, argmax_f32_finite
extern kv_cache_checkpoint, kv_cache_commit, kv_cache_rollback
extern softmax_weights_f32, categorical_sample_f64, speculative_sample_f64, sampling_uniform
global stories_verify_sample:function

struc SampleRound
 .candidates: resq STORIES_BATCH_SIZE
 .logits: resb STORIES_BATCH_SIZE * STORIES_LOGIT_BYTES
 .target: resq STORIES_VOCABULARY
 .draft: resq STORIES_VOCABULARY
 .seed: resq 1
 .accepted: resq 1
 .token: resq 1
 .decision: resb SampleDecision_size
 .mxcsr: resd 1
 .pad: resd 1
 .align: resq 1
endstruc

section .rodata
mxcsr_default: dd 0x1f80

section .text

; rdi = logits FP32, rsi = semente exclusiva, rdx = temporário de 512 pesos.
; Retorna o ID ou -errno. A semente avança após obter pesos válidos.
draw_logits:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rsi
    mov r12, rdx
    mov esi, STORIES_VOCABULARY
    call softmax_weights_f32
    test rax, rax
    jnz .return
    mov rdi, rbx
    call sampling_uniform
    mov rdi, r12
    mov esi, STORIES_VOCABULARY
    call categorical_sample_f64
.return:
    add rsp, 8
    pop r12
    pop rbx
    ret

; rdi = sessão, rsi = candidatos determinísticos, rdx = contagem de 0 a 8,
; rcx = EOS, r8 = StoriesSampler com logits do prefixo, r9 = resultado.
; Retorna 0 ou -errno. Sessão, sampler e saída têm posse exclusiva.
; Confirma o prefixo aceito, devolve a correção, EOS ou token extra e
; publica a semente e os logits correspondentes ao cache confirmado.
stories_verify_sample:
    test rdi, rdi
    jz .invalid
    test r8, r8
    jz .invalid
    test r9, r9
    jz .invalid
    mov rax, rdi
    or rax, rsi
    or rax, r8
    or rax, r9
    test al, 7
    jnz .invalid
    cmp rcx, STORIES_VOCABULARY
    jae .invalid
    cmp rdx, STORIES_BATCH_SIZE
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
    cmp qword [rdi + StoriesDecode.next_token], STORIES_VOCABULARY
    jae .invalid
    cmp qword [rdi + StoriesDecode.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, SampleRound_size
    mov rbx, rdi
    mov r12, r8
    mov r13, rcx
    mov r14, r9
    mov r15, rdx
    mov rbp, rdx
    lea rdi, [rsp + SampleRound.candidates]
    mov rcx, rdx
    rep movsq

    mov rdi, rbx
    mov rsi, r12
    mov edx, StoriesSampler_size
    call stories_decode_check_output
    test rax, rax
    jnz .return
    mov rdi, rbx
    mov rsi, r14
    mov edx, StoriesVerification_size
    call stories_decode_check_output
    test rax, rax
    jnz .return
    lea rax, [r12 + StoriesSampler_size]
    cmp r14, rax
    jae .ids
    lea rax, [r14 + StoriesVerification_size]
    cmp rax, r12
    ja .bad_argument
.ids:
    xor ecx, ecx
.validate:
    cmp rcx, r15
    jae .checked
    mov rax, [rsp + SampleRound.candidates + rcx * 8]
    cmp rax, STORIES_VOCABULARY
    jae .bad_argument
    cmp rax, r13
    jne .advance
    cmp rcx, rbp
    cmovb rbp, rcx
.advance:
    inc rcx
    jmp .validate
.checked:
    cmp rbp, r15
    je .seed
    lea r15, [rbp + 1]
.seed:
    mov rax, [r12 + StoriesSampler.seed]
    mov [rsp + SampleRound.seed], rax
    mov qword [rsp + SampleRound.accepted], 0
    lea rdi, [rsp + SampleRound.draft]
    mov ecx, STORIES_VOCABULARY
    xor eax, eax
    rep stosq
    test rbp, rbp
    jz .candidate
    mov rdx, [rbx + StoriesDecode.cache + KvCache.token_capacity]
    sub rdx, [rbx + StoriesDecode.cache + KvCache.token_count]
    cmp rbp, rdx
    ja .context_full
    lea rdi, [rbx + StoriesDecode.cache]
    call kv_cache_checkpoint
    test rax, rax
    jnz .return
    mov rdi, rbx
    lea rsi, [rsp + SampleRound.candidates]
    mov rdx, rbp
    lea rcx, [rsp + SampleRound.logits]
    call stories_decode_draft_logits
    test rax, rax
    jnz .rollback

.candidate:
    mov rax, [rsp + SampleRound.accepted]
    lea rdi, [r12 + StoriesSampler.logits]
    imul rdx, rax, STORIES_LOGIT_BYTES
    lea rdx, [rsp + SampleRound.logits + rdx - STORIES_LOGIT_BYTES]
    test rax, rax
    cmovnz rdi, rdx
    cmp rax, r15
    jae .bonus
    mov esi, STORIES_VOCABULARY
    lea rdx, [rsp + SampleRound.target]
    call softmax_weights_f32
    test rax, rax
    jnz .rollback

    lea rdi, [rsp + SampleRound.seed]
    call sampling_uniform
    movapd xmm7, xmm0
    lea rdi, [rsp + SampleRound.seed]
    call sampling_uniform
    movapd xmm1, xmm0
    movapd xmm0, xmm7
    mov rax, [rsp + SampleRound.accepted]
    mov rcx, [rsp + SampleRound.candidates + rax * 8]
    mov rax, __float64__(1.0)
    mov [rsp + SampleRound.draft + rcx * 8], rax
    lea rdi, [rsp + SampleRound.target]
    lea rsi, [rsp + SampleRound.draft]
    mov edx, STORIES_VOCABULARY
    lea r8, [rsp + SampleRound.decision]
    call speculative_sample_f64
    test rax, rax
    jnz .rollback
    mov rax, [rsp + SampleRound.decision + SampleDecision.token]
    cmp qword [rsp + SampleRound.decision + SampleDecision.accepted], 0
    je .chosen
    cmp rax, r13
    je .chosen
    ; O único peso de q volta a zero antes de testar a próxima posição.
    mov qword [rsp + SampleRound.draft + rax * 8], 0
    inc qword [rsp + SampleRound.accepted]
    jmp .candidate
.bonus:
    lea rsi, [rsp + SampleRound.seed]
    lea rdx, [rsp + SampleRound.target]
    call draw_logits
    test rax, rax
    js .rollback
.chosen:
    mov [rsp + SampleRound.token], rax
    test rbp, rbp
    jz .publish
    lea rdi, [rbx + StoriesDecode.cache]
    mov rsi, [rsp + SampleRound.accepted]
    call kv_cache_commit
    test rax, rax
    jnz .rollback
.publish:
    mov rax, [rsp + SampleRound.accepted]
    mov [r14 + StoriesVerification.accepted], rax
    test rax, rax
    jz .result
    imul rax, STORIES_LOGIT_BYTES
    lea rsi, [rsp + SampleRound.logits + rax - STORIES_LOGIT_BYTES]
    lea rdi, [r12 + StoriesSampler.logits]
    mov ecx, STORIES_VOCABULARY
    rep movsd
    stmxcsr [rsp + SampleRound.mxcsr]
    ldmxcsr [mxcsr_default]
    lea rdi, [r12 + StoriesSampler.logits]
    mov esi, STORIES_VOCABULARY
    call argmax_f32_finite
    ldmxcsr [rsp + SampleRound.mxcsr]
    mov [rbx + StoriesDecode.next_token], rax
.result:
    mov rax, [rsp + SampleRound.seed]
    mov [r12 + StoriesSampler.seed], rax
    mov rax, [rsp + SampleRound.token]
    mov [r14 + StoriesVerification.next_token], rax
    xor eax, eax
    jmp .return
.rollback:
    test rbp, rbp
    jz .return
    mov r15, rax
    lea rdi, [rbx + StoriesDecode.cache]
    call kv_cache_rollback
    test rax, rax
    cmovz rax, r15
    jmp .return
.context_full:
    mov rax, -ENOSPC
    jmp .return
.bad_argument:
    mov rax, -EINVAL
.return:
    add rsp, SampleRound_size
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
.full:
    mov rax, -ENOSPC
    ret
.busy:
    mov rax, -EBUSY
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

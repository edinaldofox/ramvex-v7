bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"

extern stories_decode_check_output, stories_decode_step, stories_verify_greedy
extern stories_verify_sample
global stories_prompt_lookup:function, stories_generate_greedy:function, stories_generate_sample:function
global stories_generate_profile:function

STORIES_LOOKUP_ORDER equ 4
STORIES_WINDOW_PAUSE equ 4

struc GenerationFrame
 .draft: resq STORIES_BATCH_SIZE
 .verified: resb StoriesVerification_size
 .logits: resb STORIES_LOGIT_BYTES
 .start: resq 1
 .token: resq 1
 .sampler: resq 1
 .profile: resq 1
 .history_end: resq 1
 .adaptive: resq 1
 .pause: resq 1
 .count: resq 1
 .stats: resb StoriesGenerationStats_size
 .align: resq 1
endstruc

section .text

; rdi = histórico confirmado, rsi = contagem, rdx = saída uint64_t,
; rcx = limite de candidatos. Retorna a contagem ou -errno.
; A saída é separada do histórico. Prioriza o maior sufixo e a ocorrência recente.
stories_prompt_lookup:
    cmp rsi, STORIES_CONTEXT
    ja .full
    cmp rcx, STORIES_BATCH_SIZE
    ja .full
    cmp rsi, 2
    jb .empty
    test rcx, rcx
    jz .empty
    test rdi, rdi
    jz .invalid
    test rdx, rdx
    jz .invalid
    mov rax, rdi
    or rax, rdx
    test al, 7
    jnz .invalid
    lea rax, [rdi + rsi * 8]
    cmp rax, rdi
    jb .overflow
    lea r11, [rdx + rcx * 8]
    cmp r11, rdx
    jb .overflow
    cmp rdx, rax
    jae .ready
    cmp r11, rdi
    ja .invalid

.ready:
    mov r8, rdi
    mov r9, rsi
    mov r10, rcx
    mov r11, rdx
    lea rax, [r9 - 1]
    mov edx, STORIES_LOOKUP_ORDER
    cmp rax, rdx
    cmova rax, rdx
.length:
    mov rdx, r9
    sub rdx, rax
    dec rdx
.candidate:
    mov rsi, r9
    sub rsi, rax
    lea rsi, [r8 + rsi * 8]
    lea rdi, [r8 + rdx * 8]
    mov rcx, rax
    repe cmpsq
    je .found
    dec rdx
    jns .candidate
    dec rax
    jnz .length
.empty:
    xor eax, eax
    ret
.found:
    ; RDI aponta para o primeiro ID após a ocorrência anterior.
    mov rsi, rdi
    mov rdi, r11
    mov rcx, r9
    sub rcx, rdx
    sub rcx, rax
    cmp rcx, r10
    cmova rcx, r10
    mov rax, rcx
    rep movsq
    ret
.invalid:
    mov rax, -EINVAL
    ret
.full:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = sessão com previsão, rsi = histórico gravável, rdx = tamanho do
; prefixo confirmado, rcx = limite de novos IDs, r8 = EOS, r9 = janela
; fixa 0..8 ou STORIES_WINDOW_AUTO.
; Devolve a quantidade de novos IDs ou -errno. O vetor tem espaço para
; o prefixo confirmado seguido de min(limite, posições livres + 1) IDs.
; O último ID devolvido pode ficar sem consumir posição. Exige posse exclusiva.
stories_generate_greedy:
    xor r10d, r10d
    xor r11d, r11d
    jmp generate_impl

; O sétimo argumento aponta para StoriesSampler com os logits do prefixo.
stories_generate_sample:
    mov r10, [rsp + 8]
    test r10, r10
    jz generate_impl.invalid
    xor r11d, r11d
    jmp generate_impl

; O sétimo argumento aponta para o sampler ou zero no modo greedy.
; O oitavo aponta para StoriesGenerationStats, publicado no sucesso.
stories_generate_profile:
    mov r10, [rsp + 8]
    mov r11, [rsp + 16]
    test r11, r11
    jz generate_impl.invalid

generate_impl:
    mov rax, r10
    or rax, r11
    test al, 7
    jnz generate_impl.invalid
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    cmp qword [rdi + StoriesDecode.model], 0
    je .invalid
    cmp qword [rdi + StoriesDecode.next_token], STORIES_VOCABULARY
    jae .invalid
    cmp qword [rdi + StoriesDecode.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy
    cmp rdx, [rdi + StoriesDecode.cache + KvCache.token_count]
    jne .invalid
    test rcx, rcx
    jz .invalid
    cmp r8, STORIES_VOCABULARY
    jae .invalid
    cmp r9, STORIES_WINDOW_AUTO
    je .setup
    cmp r9, STORIES_BATCH_SIZE
    ja .invalid

.setup:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, GenerationFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov [rsp + GenerationFrame.start], rdx
    mov r14, rcx
    mov r15, r8
    mov rbp, r9
    mov [rsp + GenerationFrame.sampler], r10
    mov [rsp + GenerationFrame.profile], r11
    lea rdi, [rsp + GenerationFrame.adaptive]
    mov ecx, (GenerationFrame.align - GenerationFrame.adaptive) / 8
    xor eax, eax
    rep stosq
    cmp rbp, STORIES_WINDOW_AUTO
    jne .capacity
    mov ebp, 1
    mov [rsp + GenerationFrame.adaptive], rbp
.capacity:
    mov rax, [rbx + StoriesDecode.cache + KvCache.token_capacity]
    inc rax
    sub rax, r13
    cmp r14, rax
    cmova r14, rax
    lea rdx, [r13 + r14]
    shl rdx, 3
    lea rax, [r12 + rdx]
    mov [rsp + GenerationFrame.history_end], rax
    mov rdi, rbx
    mov rsi, r12
    call stories_decode_check_output
    test rax, rax
    jnz .return
    mov rsi, [rsp + GenerationFrame.sampler]
    test rsi, rsi
    jz .profile
    mov rdi, rbx
    mov edx, StoriesSampler_size
    call stories_decode_check_output
    test rax, rax
    jnz .return
    mov rsi, [rsp + GenerationFrame.sampler]
    cmp rsi, [rsp + GenerationFrame.history_end]
    jae .profile
    lea rax, [rsi + StoriesSampler_size]
    cmp rax, r12
    ja .overlap
.profile:
    mov rsi, [rsp + GenerationFrame.profile]
    test rsi, rsi
    jz .round
    mov rdi, rbx
    mov edx, StoriesGenerationStats_size
    call stories_decode_check_output
    test rax, rax
    jnz .return
    mov rsi, [rsp + GenerationFrame.profile]
    lea rax, [rsi + StoriesGenerationStats_size]
    cmp rsi, [rsp + GenerationFrame.history_end]
    jae .profile_sampler
    cmp rax, r12
    ja .overlap
.profile_sampler:
    mov rdx, [rsp + GenerationFrame.sampler]
    test rdx, rdx
    jz .round
    cmp rax, rdx
    jbe .round
    lea rdx, [rdx + StoriesSampler_size]
    cmp rsi, rdx
    jb .overlap

.round:
    cmp qword [rsp + GenerationFrame.sampler], 0
    jne .propose
    cmp [rbx + StoriesDecode.next_token], r15
    je .finished
.propose:
    ; Guarda uma posição de saída para a correção ou o token extra.
    lea rcx, [r14 - 1]
    cmp rcx, rbp
    cmova rcx, rbp
    test rcx, rcx
    jz .unassisted
    cmp qword [rsp + GenerationFrame.pause], 0
    je .lookup
    dec qword [rsp + GenerationFrame.pause]
    jmp .skipped
.lookup:
    mov rdi, r12
    mov rsi, r13
    lea rdx, [rsp + GenerationFrame.draft]
    call stories_prompt_lookup
    test rax, rax
    js .return
    jz .unassisted
    cmp qword [rsp + GenerationFrame.adaptive], 0
    je .attempt
    mov rcx, [rsp + GenerationFrame.draft]
    cmp rcx, [rbx + StoriesDecode.next_token]
    jne .pause
.attempt:
    mov [rsp + GenerationFrame.count], rax
    inc qword [rsp + GenerationFrame.stats + StoriesGenerationStats.rounds]
    add [rsp + GenerationFrame.stats + StoriesGenerationStats.proposed], rax
    mov rcx, [rsp + GenerationFrame.stats + StoriesGenerationStats.peak]
    cmp rcx, rax
    cmovb rcx, rax
    mov [rsp + GenerationFrame.stats + StoriesGenerationStats.peak], rcx

    mov rdx, rax
    mov rdi, rbx
    lea rsi, [rsp + GenerationFrame.draft]
    mov rcx, r15
    lea r9, [rsp + GenerationFrame.verified]
    mov r8, [rsp + GenerationFrame.sampler]
    test r8, r8
    jnz .verify_sample
    lea r8, [rsp + GenerationFrame.verified]
    call stories_verify_greedy
    jmp .verified
.verify_sample:
    call stories_verify_sample
.verified:
    test rax, rax
    jnz .fallback
    mov rcx, [rsp + GenerationFrame.verified + StoriesVerification.accepted]
    add [rsp + GenerationFrame.stats + StoriesGenerationStats.accepted], rcx
    cmp qword [rsp + GenerationFrame.adaptive], 0
    je .confirmed
    cmp rcx, [rsp + GenerationFrame.count]
    jb .reduce
    cmp rcx, rbp
    jne .confirmed
    cmp rbp, STORIES_BATCH_SIZE
    je .confirmed
    inc rbp
    jmp .confirmed
.reduce:
    mov ebp, 1
    cmp rcx, rbp
    cmova rbp, rcx
    test rcx, rcx
    jnz .confirmed
    mov qword [rsp + GenerationFrame.pause], STORIES_WINDOW_PAUSE
.confirmed:
    lea rdi, [r12 + r13 * 8]
    lea rsi, [rsp + GenerationFrame.draft]
    add r13, rcx
    sub r14, rcx
    rep movsq
    jmp .selection
.fallback:
    ; Só retoma o caminho convencional se a transação tiver sido encerrada.
    cmp qword [rbx + StoriesDecode.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .return
    inc qword [rsp + GenerationFrame.stats + StoriesGenerationStats.fallbacks]
    cmp qword [rsp + GenerationFrame.adaptive], 0
    je .unassisted
    mov ebp, 1
    mov qword [rsp + GenerationFrame.pause], STORIES_WINDOW_PAUSE
    jmp .unassisted
.pause:
    mov ebp, 1
    mov qword [rsp + GenerationFrame.pause], STORIES_WINDOW_PAUSE
.skipped:
    inc qword [rsp + GenerationFrame.stats + StoriesGenerationStats.skipped]
.unassisted:
    mov r8, [rsp + GenerationFrame.sampler]
    mov rax, [rbx + StoriesDecode.next_token]
    test r8, r8
    jz .emit_token
    mov rdi, rbx
    xor esi, esi
    xor edx, edx
    mov rcx, r15
    lea r9, [rsp + GenerationFrame.verified]
    call stories_verify_sample
    test rax, rax
    jnz .return
.selection:
    mov rax, [rsp + GenerationFrame.verified + StoriesVerification.next_token]
.emit_token:
    cmp rax, r15
    je .finished
    cmp r14, 1
    je .last
    mov [rsp + GenerationFrame.token], rax
    mov rdi, rbx
    mov rsi, rax
    lea rdx, [rsp + GenerationFrame.logits]
    mov rcx, [rsp + GenerationFrame.sampler]
    test rcx, rcx
    lea rcx, [rcx + StoriesSampler.logits]
    cmovnz rdx, rcx
    call stories_decode_step
    test rax, rax
    jnz .return
    mov rax, [rsp + GenerationFrame.token]
    mov [r12 + r13 * 8], rax
    inc r13
    dec r14
    jmp .round
.last:
    mov [r12 + r13 * 8], rax
    inc r13
.finished:
    mov rdi, [rsp + GenerationFrame.profile]
    test rdi, rdi
    jz .generated
    lea rsi, [rsp + GenerationFrame.stats]
    mov ecx, StoriesGenerationStats_size / 8
    rep movsq
.generated:
    mov rax, r13
    sub rax, [rsp + GenerationFrame.start]
    jmp .return
.overlap:
    mov rax, -EINVAL
.return:
    add rsp, GenerationFrame_size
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

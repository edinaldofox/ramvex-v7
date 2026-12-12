bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"

extern arena_init, arena_alloc, arena_destroy
extern kv_cache_init, kv_cache_destroy, kv_cache_checkpoint, kv_cache_append
extern kv_cache_get_draft, kv_cache_commit, kv_cache_rollback
extern attention_f32_scalar_slice_draft, matvec_f32_scalar, argmax_f32_finite
extern matvec_f32_select, matvec_q8_0_scalar, matvec_q8_0_avx2
extern rmsnorm_f32_scalar, add_residual_f32_scalar, swiglu_f32_scalar
global stories_decode_init:function, stories_decode_destroy:function, stories_decode_step:function
global stories_decode_prefill:function
global stories_decode_draft_next:function, stories_decode_draft_batch:function, stories_decode_check_output:function
global stories_decode_draft_logits:function
global stories_decode_enable_avx2:function

STORIES_PAIR_BYTES equ STORIES_LAYERS * STORIES_KV_LAYER_BYTES
; A atenção no contexto máximo requer mais scratch que os 512 logits.
STORIES_KERNEL_BYTES equ 16 * (STORIES_CONTEXT + STORIES_HEAD_WIDTH)

struc StoriesPosition
 .draft: resb KvEntry_size
 .index: resq 1
 .activation: resd STORIES_WIDTH
 .rotation: resq STORIES_HEAD_WIDTH
endstruc

struc StoriesBuffers
 .positions: resb STORIES_BATCH_SIZE * StoriesPosition_size
 .work: resd STORIES_WIDTH
 .query: resd STORIES_WIDTH
 .attended: resd STORIES_WIDTH
 .gate: resd STORIES_HIDDEN
 .up: resd STORIES_HIDDEN
 .logits: resd STORIES_VOCABULARY
endstruc

struc StepFrame
 .token: resq 1
 .prediction: resq 1
 .result: resq 1
 .pad: resq 1
endstruc

struc BatchFrame
 .tokens: resq STORIES_BATCH_SIZE
 .predictions: resq STORIES_BATCH_SIZE
 .end: resq 1
 .layer_offset: resq 1
 .mxcsr: resd 1
 .pad: resd 1
 .raw_logits: resq 1
 .align: resq 1
endstruc

struc LayerFrame
 .slice_offset: resq 1
 .head: resq 1
 .pad: resq 1
endstruc

struc ProjectionBatch
 .normalized: resd STORIES_BATCH_SIZE * STORIES_WIDTH
 .logits: resb STORIES_BATCH_SIZE * STORIES_LOGIT_BYTES
 .raw_logits: resq 1
endstruc

; Os kernels usam o intervalo livre após os buffers persistentes.
%macro project 5-6 [rbx + StoriesDecode.cpu_matvec]
    lea rdi, [rbx + StoriesDecode.workspace]
    %ifidni %1, key
        mov rsi, [r15 + StoriesPosition.draft + KvEntry.key]
        add rsi, rbp
    %elifidni %1, value
        mov rsi, [r15 + StoriesPosition.draft + KvEntry.value]
        add rsi, rbp
    %else
        lea rsi, [r14 + StoriesBuffers.%1]
    %endif
    mov rdx, [%2]
    lea rcx, [r14 + StoriesBuffers.%3]
    mov r8d, %4
    mov r9d, %5
    call %6
    test rax, rax
    jnz .return
%endmacro

%macro norm_activation 1
    lea rdi, [r14 + StoriesBuffers.work]
    lea rsi, [r15 + StoriesPosition.activation]
    mov rdx, [%1]
    mov ecx, STORIES_WIDTH
    mov r8d, [r12 + StoriesModel.epsilon]
    call rmsnorm_f32_scalar
    test rax, rax
    jnz .return
%endmacro

%macro residual 0
    lea rdi, [r15 + StoriesPosition.activation]
    lea rsi, [r14 + StoriesBuffers.work]
    mov edx, STORIES_WIDTH
    call add_residual_f32_scalar
    test rax, rax
    jnz .return
%endmacro

; Confere a interseção da saída com [r10, r11).
%macro require_separate_output 0
    cmp rsi, r11
    jae %%next
    cmp r9, r10
    ja .invalid
%%next:
%endmacro

%macro polynomial_term 2
    mulsd %1, xmm2
    addsd %1, [%2]
%endmacro

section .rodata
align 8
rotation_frequencies: dq 1.0, 0.1, 0.01, 0.001
two_over_pi: dq 0.636619772367581343
half_pi: dq 1.57079632679489662
one: dq 1.0
negative_zero: dq 0x8000000000000000
sin_c3: dq -0.166666666666666667
sin_c5: dq 0.00833333333333333333
sin_c7: dq -0.000198412698412698413
sin_c9: dq 0.00000275573192239858907
sin_c11: dq -0.0000000250521083854417188
sin_c13: dq 0.000000000160590438368216146
cos_c2: dq -0.5
cos_c4: dq 0.0416666666666666667
cos_c6: dq -0.00138888888888888889
cos_c8: dq 0.0000248015873015873016
cos_c10: dq -0.000000275573192239858907
cos_c12: dq 0.0000000020876756987868099
cos_c14: dq -0.000000000011470745597729725
mxcsr_default: dd 0x1f80
zero_pair: times STORIES_PAIR_BYTES db 0

section .text

; rdi = sessão zerada, rsi = modelo aberto, rdx = capacidade em tokens.
; rax = 0 ou -errno. A sessão é exclusiva e o modelo permanece emprestado.
stories_decode_init:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    cmp qword [rsi + StoriesModel.file + GgufFile.length], 0
    je .invalid
    cmp qword [rsi + StoriesModel.output], 0
    je .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, STORIES_CONTEXT
    ja .full
    mov rax, [rdi + StoriesDecode.workspace + Arena.capacity]
    or rax, [rdi + StoriesDecode.cache + KvCache.arena + Arena.capacity]
    or rax, [rdi + StoriesDecode.model]
    jnz .busy

    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    lea rdi, [rbx + StoriesDecode.workspace]
    mov esi, StoriesBuffers_size + STORIES_KERNEL_BYTES
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rbx + StoriesDecode.workspace]
    mov esi, StoriesBuffers_size
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release
    mov [rbx + StoriesDecode.buffers], rax

    lea rdi, [rbx + StoriesDecode.cache]
    mov esi, STORIES_PAIR_BYTES
    mov edx, 16
    mov rcx, r13
    call kv_cache_init
    test rax, rax
    jnz .release
    mov qword [rbx + StoriesDecode.next_token], STORIES_NO_PREDICTION
    mov [rbx + StoriesDecode.model], r12
    mov qword [rbx + StoriesDecode.output_projection], 0
    lea rcx, [matvec_f32_scalar]
    mov [rbx + StoriesDecode.cpu_matvec], rcx
    lea rcx, [matvec_q8_0_scalar]
    mov [rbx + StoriesDecode.cpu_q8_matvec], rcx
    jmp .return
.release:
    mov r12, rax
    mov rdi, rbx
    call stories_decode_destroy
    test rax, rax
    cmovz rax, r12
.return:
    pop r13
    pop r12
    pop rbx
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

; RDI = sessão exclusiva recém-aberta. A escolha vale para a afinidade do
; trabalhador. Retorna -ENOTSUP se a thread precisar da projeção escalar.
stories_decode_enable_avx2:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + StoriesDecode.model], 0
    je .invalid
    cmp qword [rdi + StoriesDecode.cache + KvCache.token_count], 0
    jne .busy
    cmp qword [rdi + StoriesDecode.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy
    push rbx
    mov rbx, rdi
    call matvec_f32_select
    mov [rbx + StoriesDecode.cpu_matvec], rax
    lea rcx, [matvec_f32_scalar]
    cmp rcx, rax
    lea rdx, [matvec_q8_0_scalar]
    lea rcx, [matvec_q8_0_avx2]
    cmovne rdx, rcx
    mov [rbx + StoriesDecode.cpu_q8_matvec], rdx
    mov eax, -ENOTSUP
    mov ecx, 0
    cmovne eax, ecx
    cdqe
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret

; rdi = sessão. Libera as arenas e permite repetir uma liberação com erro.
stories_decode_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rdi
    mov qword [rbx + StoriesDecode.model], 0
    mov qword [rbx + StoriesDecode.buffers], 0
    mov qword [rbx + StoriesDecode.next_token], 0
    mov qword [rbx + StoriesDecode.output_projection], 0
    mov qword [rbx + StoriesDecode.cpu_matvec], 0
    mov qword [rbx + StoriesDecode.cpu_q8_matvec], 0
    lea rdi, [rbx + StoriesDecode.cache]
    call kv_cache_destroy
    mov r12, rax
    lea rdi, [rbx + StoriesDecode.workspace]
    call arena_destroy
    test r12, r12
    cmovnz rax, r12
    add rsp, 8
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = sessão vazia, rsi = IDs uint64_t, rdx = quantidade, rcx = logits.
; Valida os IDs antes do primeiro passo e projeta apenas a última posição.
; Se um cálculo falhar, os passos anteriores permanecem confirmados.
stories_decode_prefill:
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
    cmp qword [rdi + StoriesDecode.cache + KvCache.token_count], 0
    jne .busy
    test rdx, rdx
    jz .invalid
    cmp rdx, [rdi + StoriesDecode.cache + KvCache.token_capacity]
    ja .full
    lea rax, [rsi + rdx * 8]
    cmp rax, rsi
    jb .overflow
    xor eax, eax
.validate:
    cmp qword [rsi + rax * 8], STORIES_VOCABULARY
    jae .invalid
    inc rax
    cmp rax, rdx
    jb .validate

    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    xor r15d, r15d
.step:
    mov rdi, rbx
    mov rsi, [r12 + r15 * 8]
    xor edx, edx
    inc r15
    cmp r15, r13
    cmove rdx, r14
    call stories_decode_step
    test rax, rax
    jnz .return
    cmp r15, r13
    jb .step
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
.full:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = sessão, rsi = ID consumido, rdx = 512 logits FP32 ou zero para omitir.
; rax = 0 ou -errno. Exige posse exclusiva, pesos estáveis e saída gravável.
; Confirma todas as camadas de uma vez. Falhas preservam o prefixo e a saída.
stories_decode_step:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    cmp qword [rdi + StoriesDecode.model], 0
    je .invalid
    cmp rsi, STORIES_VOCABULARY
    jae .invalid
    mov rax, [rdi + StoriesDecode.cache + KvCache.token_count]
    cmp rax, [rdi + StoriesDecode.cache + KvCache.token_capacity]
    jae .full
    test dl, 3
    jnz .invalid

    push rbx
    push r12
    push r13
    sub rsp, StepFrame_size
    mov rbx, rdi
    mov r12, rdx
    mov [rsp + StepFrame.token], rsi
    mov qword [rsp + StepFrame.prediction], STORIES_NO_PREDICTION
    xor r13d, r13d
    test r12, r12
    jz .begin
    mov rsi, r12
    mov edx, STORIES_LOGIT_BYTES
    call stories_decode_check_output
    test rax, rax
    jnz .return
    lea r13, [rsp + StepFrame.prediction]
.begin:
    lea rdi, [rbx + StoriesDecode.cache]
    call kv_cache_checkpoint
    test rax, rax
    jnz .return
    mov rdi, rbx
    lea rsi, [rsp + StepFrame.token]
    mov edx, 1
    mov rcx, r13
    call stories_decode_draft_batch
    test rax, rax
    jnz .rollback

    lea rdi, [rbx + StoriesDecode.cache]
    mov esi, 1
    call kv_cache_commit
    test rax, rax
    jnz .rollback
    mov rcx, [rsp + StepFrame.prediction]
    mov [rbx + StoriesDecode.next_token], rcx
    test r12, r12
    jz .return
    mov rdi, r12
    mov rsi, [rbx + StoriesDecode.buffers]
    add rsi, StoriesBuffers.logits
    mov ecx, STORIES_VOCABULARY
    rep movsd
    jmp .return
.rollback:
    mov [rsp + StepFrame.result], rax
    lea rdi, [rbx + StoriesDecode.cache]
    call kv_cache_rollback
    test rax, rax
    cmovz rax, [rsp + StepFrame.result]
.return:
    add rsp, StepFrame_size
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret
.full:
    mov rax, -ENOSPC
    ret

; rdi = sessão, rsi = candidato. Retorna o próximo ID ou -errno.
; O chamador detém o checkpoint e encerra a transação, inclusive após erro.
stories_decode_draft_next:
    sub rsp, 24
    mov [rsp], rsi
    mov rsi, rsp
    mov edx, 1
    lea rcx, [rsp + 8]
    call stories_decode_draft_batch
    test rax, rax
    cmovz rax, [rsp + 8]
    add rsp, 24
    ret

; rdi = sessão com checkpoint, rsi = IDs uint64_t, rdx = 1 a 8 IDs,
; rcx = previsão uint64_t por posição ou zero para omitir projeções finais.
; rax = 0 ou -errno. O chamador confirma ou descarta os pares provisórios.
; A saída permanece intacta em erro. Exige posse exclusiva do checkpoint.
stories_decode_draft_batch:
    xor r8d, r8d
    jmp draft_batch_impl

; Mesma ABI, com rcx recebendo as linhas FP32 de logits. A saída é
; temporária do chamador, que descarta todas as linhas quando houver erro.
stories_decode_draft_logits:
    test rcx, rcx
    jz draft_batch_impl.invalid
    mov r8d, 1
draft_batch_impl:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    or rax, rcx
    test al, 7
    jnz .invalid
    cmp qword [rdi + StoriesDecode.model], 0
    je .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, STORIES_BATCH_SIZE
    ja .full
    cmp qword [rdi + StoriesDecode.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    je .invalid
    mov rax, [rdi + StoriesDecode.cache + KvCache.token_count]
    add rax, [rdi + StoriesDecode.cache + KvCache.pending_count]
    add rax, rdx
    cmp rax, [rdi + StoriesDecode.cache + KvCache.token_capacity]
    ja .full
    lea rax, [rsi + rdx * 8]
    cmp rax, rsi
    jb .overflow

    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, BatchFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, [rbx + StoriesDecode.buffers]
    add r14, StoriesBuffers.positions
    mov rbp, rcx
    mov [rsp + BatchFrame.raw_logits], r8
    test rbp, rbp
    jz .ids
    mov rsi, rbp
    lea rdx, [r13 * 8]
    cmp qword [rsp + BatchFrame.raw_logits], 0
    je .check_output
    imul rdx, r13, STORIES_LOGIT_BYTES
.check_output:
    call stories_decode_check_output
    test rax, rax
    jnz .return
.ids:
    xor ecx, ecx
.validate:
    mov rax, [r12 + rcx * 8]
    cmp rax, STORIES_VOCABULARY
    jae .bad_id
    mov [rsp + BatchFrame.tokens + rcx * 8], rax
    inc rcx
    cmp rcx, r13
    jb .validate

    stmxcsr [rsp + BatchFrame.mxcsr]
    ldmxcsr [mxcsr_default]
    mov r15, r14
    xor r12d, r12d
.prepare:
    mov rdi, rbx
    mov rsi, [rsp + BatchFrame.tokens + r12 * 8]
    mov rdx, r15
    call prepare_position
    test rax, rax
    jnz .restore
    add r15, StoriesPosition_size
    inc r12
    cmp r12, r13
    jb .prepare
    mov [rsp + BatchFrame.end], r15

    mov r12, [rbx + StoriesDecode.model]
    add r12, StoriesModel.layers
    mov qword [rsp + BatchFrame.layer_offset], 0
.layer:
    ; Cada camada percorre as posições em ordem causal e lê apenas o prefixo.
    mov r15, r14
.position:
    mov rdi, rbx
    mov rsi, r12
    mov rdx, [rsp + BatchFrame.layer_offset]
    mov rcx, r15
    call forward_layer
    test rax, rax
    jnz .restore
    add r15, StoriesPosition_size
    cmp r15, [rsp + BatchFrame.end]
    jb .position
    add r12, StoriesLayer_size
    add qword [rsp + BatchFrame.layer_offset], STORIES_KV_LAYER_BYTES
    cmp qword [rsp + BatchFrame.layer_offset], STORIES_PAIR_BYTES
    jb .layer

    test rbp, rbp
    jz .done
    cmp r13, 1
    je .project_rows
    cmp qword [rbx + StoriesDecode.output_projection], 0
    je .project_rows
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r13
    mov r8, [rsp + BatchFrame.raw_logits]
    lea rcx, [rsp + BatchFrame.predictions]
    test r8, r8
    cmovnz rcx, rbp
    call try_project_batch
    test rax, rax
    js .restore
    jz .publish
.project_rows:
    mov r15, r14
    xor r12d, r12d
.predict:
    mov rdi, rbx
    mov rsi, r15
    call project_position_logits
    test rax, rax
    js .restore
    mov rsi, [rbx + StoriesDecode.buffers]
    add rsi, StoriesBuffers.logits
    cmp qword [rsp + BatchFrame.raw_logits], 0
    jne .copy_row
    mov rdi, rsi
    mov esi, STORIES_VOCABULARY
    call argmax_f32_finite
    mov [rsp + BatchFrame.predictions + r12 * 8], rax
    jmp .next_position
.copy_row:
    imul rdi, r12, STORIES_LOGIT_BYTES
    add rdi, rbp
    mov ecx, STORIES_VOCABULARY
    rep movsd
.next_position:
    add r15, StoriesPosition_size
    inc r12
    cmp r12, r13
    jb .predict
.publish:
    cmp qword [rsp + BatchFrame.raw_logits], 0
    jne .done
    mov rdi, rbp
    lea rsi, [rsp + BatchFrame.predictions]
    mov rcx, r13
    rep movsq
.done:
    xor eax, eax
.restore:
    ldmxcsr [rsp + BatchFrame.mxcsr]
.return:
    add rsp, BatchFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.bad_id:
    mov rax, -EINVAL
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret
.full:
    mov rax, -ENOSPC
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = sessão, rsi = ID, rdx = posição de trabalho. rax = 0 ou -errno.
prepare_position:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rdx
    mov r13, rsi
    mov rax, [rbx + StoriesDecode.cache + KvCache.token_count]
    add rax, [rbx + StoriesDecode.cache + KvCache.pending_count]
    mov [r12 + StoriesPosition.index], rax

    lea rdi, [rbx + StoriesDecode.cache]
    lea rsi, [zero_pair]
    mov rdx, rsi
    mov ecx, STORIES_PAIR_BYTES
    call kv_cache_append
    test rax, rax
    jnz .return
    lea rdi, [rbx + StoriesDecode.cache]
    mov rsi, [r12 + StoriesPosition.index]
    lea rdx, [r12 + StoriesPosition.draft]
    call kv_cache_get_draft
    test rax, rax
    jnz .return

    mov rax, [rbx + StoriesDecode.model]
    mov rsi, [rax + StoriesModel.embedding]
    shl r13, 8
    add rsi, r13
    lea rdi, [r12 + StoriesPosition.activation]
    mov ecx, STORIES_WIDTH
    rep movsd
    lea rdi, [r12 + StoriesPosition.rotation]
    mov rsi, [r12 + StoriesPosition.index]
    call make_rotation
    xor eax, eax
.return:
    pop r13
    pop r12
    pop rbx
    ret

; rdi = sessão, rsi = pesos da camada, rdx = deslocamento dentro de K/V,
; rcx = posição. Atualiza a ativação e o K/V provisório da camada.
forward_layer:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, LayerFrame_size
    mov rbx, rdi
    mov r12, [rbx + StoriesDecode.model]
    mov r13, rsi
    mov r14, [rbx + StoriesDecode.buffers]
    mov r15, rcx
    mov rbp, rdx

    norm_activation r13 + StoriesLayer.attention_norm
    project query, r13 + StoriesLayer.query, work, STORIES_WIDTH, STORIES_WIDTH
    project key, r13 + StoriesLayer.key, work, STORIES_KV_WIDTH, STORIES_WIDTH
    project value, r13 + StoriesLayer.value, work, STORIES_KV_WIDTH, STORIES_WIDTH

    lea rdi, [r14 + StoriesBuffers.query]
    lea rsi, [r15 + StoriesPosition.rotation]
    mov edx, STORIES_WIDTH / 2
    call apply_rotation
    mov rdi, [r15 + StoriesPosition.draft + KvEntry.key]
    add rdi, rbp
    lea rsi, [r15 + StoriesPosition.rotation]
    mov edx, STORIES_KV_WIDTH / 2
    call apply_rotation

    mov qword [rsp + LayerFrame.head], 0
.head:
    mov rax, [rsp + LayerFrame.head]
    ; Duas cabeças Q compartilham uma cabeça K/V no Stories260K.
    mov rcx, rax
    shr rcx, 1
    shl rcx, 5
    add rcx, rbp
    mov [rsp + LayerFrame.slice_offset], rcx
    shl rax, 5
    lea rdi, [rbx + StoriesDecode.cache]
    lea rsi, [rbx + StoriesDecode.workspace]
    lea rdx, [r14 + StoriesBuffers.query]
    add rdx, rax
    lea rcx, [r14 + StoriesBuffers.attended]
    add rcx, rax
    mov r8, [r15 + StoriesPosition.index]
    mov r9d, STORIES_HEAD_WIDTH
    call attention_f32_scalar_slice_draft
    test rax, rax
    jnz .return
    inc qword [rsp + LayerFrame.head]
    cmp qword [rsp + LayerFrame.head], STORIES_HEADS
    jb .head

    project work, r13 + StoriesLayer.attention_output, attended, STORIES_WIDTH, STORIES_WIDTH
    residual
    norm_activation r13 + StoriesLayer.ffn_norm
    project gate, r13 + StoriesLayer.gate, work, STORIES_HIDDEN, STORIES_WIDTH
    project up, r13 + StoriesLayer.up, work, STORIES_HIDDEN, STORIES_WIDTH
    lea rdi, [r14 + StoriesBuffers.gate]
    lea rsi, [r14 + StoriesBuffers.up]
    mov edx, STORIES_HIDDEN
    call swiglu_f32_scalar
    test rax, rax
    jnz .return
    project work, r13 + StoriesLayer.down, gate, STORIES_WIDTH, STORIES_HIDDEN
    residual
.return:
    add rsp, LayerFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; rdi = sessão, rsi = posição. Retorna 0 ou -errno.
; Ao retornar sucesso, mantém os logits no buffer temporário da sessão.
project_position_logits:
    push rbx
    push r12
    push r14
    push r15
    sub rsp, 8
    mov rbx, rdi
    mov r12, [rbx + StoriesDecode.model]
    mov r14, [rbx + StoriesDecode.buffers]
    mov r15, rsi
    norm_activation r12 + StoriesModel.output_norm
    mov rdi, [rbx + StoriesDecode.output_projection]
    test rdi, rdi
    jz .cpu
    lea rsi, [r14 + StoriesBuffers.logits]
    mov rdx, [r12 + StoriesModel.output]
    lea rcx, [r14 + StoriesBuffers.work]
    mov r8d, 1
    call [rdi + StoriesOutputProjection.routine]
    test rax, rax
    jz .return
.cpu:
    cmp dword [r12 + StoriesModel.output_dtype], GGUF_TENSOR_Q8_0
    je .q8
    project logits, r12 + StoriesModel.output, work, STORIES_VOCABULARY, STORIES_WIDTH
    jmp .return
.q8:
    project logits, r12 + StoriesModel.output, work, STORIES_VOCABULARY, STORIES_WIDTH, [rbx + StoriesDecode.cpu_q8_matvec]
.return:
    add rsp, 8
    pop r15
    pop r14
    pop r12
    pop rbx
    ret

; rdi = sessão, rsi = posições, rdx = contagem, rcx = saída temporária.
; r8 indica logits FP32. Sem a indicação, gera previsões uint64_t.
; Retorna 0 no sucesso, 1 para refazer as projeções na CPU ou -errno.
try_project_batch:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, ProjectionBatch_size
    mov rbx, rdi
    mov r12, [rbx + StoriesDecode.model]
    mov r14, rcx
    mov rbp, rdx
    mov r15, rsi
    mov [rsp + ProjectionBatch.raw_logits], r8
    xor r13d, r13d
.normalize:
    imul rdi, r13, STORIES_WIDTH * 4
    lea rdi, [rsp + ProjectionBatch.normalized + rdi]
    lea rsi, [r15 + StoriesPosition.activation]
    mov rdx, [r12 + StoriesModel.output_norm]
    mov ecx, STORIES_WIDTH
    mov r8d, [r12 + StoriesModel.epsilon]
    call rmsnorm_f32_scalar
    test rax, rax
    jnz .return
    add r15, StoriesPosition_size
    inc r13
    cmp r13, rbp
    jb .normalize

    mov rdi, [rbx + StoriesDecode.output_projection]
    lea rsi, [rsp + ProjectionBatch.logits]
    cmp qword [rsp + ProjectionBatch.raw_logits], 0
    cmovne rsi, r14
    mov rdx, [r12 + StoriesModel.output]
    lea rcx, [rsp + ProjectionBatch.normalized]
    mov r8, rbp
    call [rdi + StoriesOutputProjection.routine]
    test rax, rax
    jnz .retry
    cmp qword [rsp + ProjectionBatch.raw_logits], 0
    jne .return
    xor r13d, r13d
.argmax:
    imul rdi, r13, STORIES_LOGIT_BYTES
    lea rdi, [rsp + ProjectionBatch.logits + rdi]
    mov esi, STORIES_VOCABULARY
    call argmax_f32_finite
    mov [r14 + r13 * 8], rax
    inc r13
    cmp r13, rbp
    jb .argmax
    xor eax, eax
    jmp .return
.retry:
    mov eax, 1
.return:
    add rsp, ProjectionBatch_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; rdi = sessão ativa, rsi = saída, rdx = tamanho positivo.
; Verifica overflow e interseção com descritores ou mapas emprestados.
stories_decode_check_output:
    lea r9, [rsi + rdx]
    cmp r9, rsi
    jb .overflow
    mov rax, [rdi + StoriesDecode.model]
    mov r10, [rax + StoriesModel.file + GgufFile.base]
    mov r11, [rax + StoriesModel.file + GgufFile.length]
    add r11, r10
    require_separate_output
    mov r10, rax
    lea r11, [rax + StoriesModel_size]
    require_separate_output
    mov r10, rdi
    lea r11, [rdi + StoriesDecode_size]
    require_separate_output
    mov r10, [rdi + StoriesDecode.cache + KvCache.arena + Arena.base]
    mov r11, [rdi + StoriesDecode.cache + KvCache.arena + Arena.capacity]
    add r11, r10
    require_separate_output
    mov r10, [rdi + StoriesDecode.workspace + Arena.base]
    mov r11, [rdi + StoriesDecode.workspace + Arena.capacity]
    add r11, r10
    require_separate_output
    xor eax, eax
    ret
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

; rdi = quatro pares (cosseno, seno) em FP64, rsi = posição 0..127.
; Reduz o ângulo para [-pi/4, pi/4] e recupera os sinais pelo quadrante.
make_rotation:
    cvtsi2sd xmm6, rsi
    lea r9, [rotation_frequencies]
    movq xmm5, [negative_zero]
    xor ecx, ecx
.angle:
    movapd xmm0, xmm6
    mulsd xmm0, [r9 + rcx * 8]
    movapd xmm1, xmm0
    mulsd xmm1, [two_over_pi]
    cvtsd2si eax, xmm1
    cvtsi2sd xmm1, eax
    mulsd xmm1, [half_pi]
    subsd xmm0, xmm1
    movapd xmm2, xmm0
    mulsd xmm2, xmm0

    movsd xmm3, [sin_c13]
    polynomial_term xmm3, sin_c11
    polynomial_term xmm3, sin_c9
    polynomial_term xmm3, sin_c7
    polynomial_term xmm3, sin_c5
    polynomial_term xmm3, sin_c3
    polynomial_term xmm3, one
    mulsd xmm3, xmm0
    movsd xmm4, [cos_c14]
    polynomial_term xmm4, cos_c12
    polynomial_term xmm4, cos_c10
    polynomial_term xmm4, cos_c8
    polynomial_term xmm4, cos_c6
    polynomial_term xmm4, cos_c4
    polynomial_term xmm4, cos_c2
    polynomial_term xmm4, one

    test al, 1
    jz .sine_sign
    movapd xmm0, xmm3
    movapd xmm3, xmm4
    movapd xmm4, xmm0
.sine_sign:
    test al, 2
    jz .cosine_sign
    xorpd xmm3, xmm5
.cosine_sign:
    inc eax
    test al, 2
    jz .store_rotation
    xorpd xmm4, xmm5
.store_rotation:
    movsd [rdi], xmm4
    movsd [rdi + 8], xmm3
    add rdi, 16
    inc ecx
    cmp ecx, STORIES_HEAD_WIDTH / 2
    jb .angle
    ret

; rdi = vetor FP32, rsi = rotações FP64, edx = quantidade de pares.
; O layout do arquivo publicado usa pares Q/K adjacentes dentro da cabeça.
apply_rotation:
    xor ecx, ecx
.pair:
    mov eax, ecx
    and eax, (STORIES_HEAD_WIDTH / 2) - 1
    shl eax, 4
    movsd xmm2, [rsi + rax]
    movsd xmm3, [rsi + rax + 8]
    cvtss2sd xmm0, [rdi + rcx * 8]
    cvtss2sd xmm1, [rdi + rcx * 8 + 4]
    movapd xmm4, xmm0
    movapd xmm5, xmm1
    mulsd xmm0, xmm2
    mulsd xmm1, xmm3
    subsd xmm0, xmm1
    mulsd xmm4, xmm3
    mulsd xmm5, xmm2
    addsd xmm4, xmm5
    cvtsd2ss xmm0, xmm0
    cvtsd2ss xmm4, xmm4
    movss [rdi + rcx * 8], xmm0
    movss [rdi + rcx * 8 + 4], xmm4
    inc ecx
    cmp ecx, edx
    jb .pair
    ret

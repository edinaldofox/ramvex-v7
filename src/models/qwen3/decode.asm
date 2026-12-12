bits 64
default rel

%include "linux.inc"
%include "qwen3.inc"
%include "cpu_features.inc"

extern arena_init, arena_alloc, arena_destroy
extern kv_cache_init, kv_cache_destroy, kv_cache_checkpoint, kv_cache_append
extern kv_cache_get_draft, kv_cache_commit, kv_cache_rollback
extern gguf_weight_row_f32, gguf_weight_matvec_f32
extern gguf_weight_matvec_f32_avx2, cpu_detect_features
extern gguf_weight_matvec_pair_f32, gguf_weight_matvec_pair_f32_avx2
extern cpu_row_pool_init, cpu_row_pool_project, cpu_row_pool_destroy
extern rmsnorm_f32_scalar, add_residual_f32_scalar, swiglu_f32_scalar
extern attention_f32_scalar_slice_draft, exp_nonpositive, argmax_f32_finite
global qwen3_decode_init:function, qwen3_decode_destroy:function, qwen3_decode_step:function
global qwen3_decode_enable_avx2:function
global qwen3_decode_enable_threads:function
global qwen3_decode_prefill_pair:function

struc StepFrame
 .entries: resb 2 * KvEntry_size
 .ids: resq 2
 .count: resq 1
 .next_id: resq 1
 .mxcsr: resd 1
 .pad: resd 3
endstruc

struc LayerFrame
 .layer_offset: resq 1
 .key: resq 1
 .value: resq 1
 .position: resq 1
 .kv_only: resq 1
 .pad: resq 1
endstruc

struc PairLayerFrame
 .entries: resq 1
 .position: resq 1
 .up: resq 1
 .kv_only: resq 1
 .projections: resq 1
 .pad: resq 1
endstruc

struc FinishLayerFrame
 .rotation: resq 1
 .position: resq 1
 .layer_offset: resq 1
endstruc

section .rodata
mxcsr_default: dd 0x1f80

; Bytes de cada vetor em função da geometria do modelo.
; O campo de origem guarda a quantidade de elementos.
%macro buffer 2-3 4
    dd Qwen3Session.%1, Qwen3Model.%2, %3
%endmacro
buffer_rules:
    buffer zero_kv, kv_bytes, 1
    buffer act, width, 8
    buffer norm, width, 8
    buffer result, width, 8
    buffer query, query_width, 8
    buffer attended, query_width, 8
    buffer key_pair, kv_width, 8
    buffer value_pair, kv_width, 8
    buffer gate, hidden, 16 ; dois gates seguidos de dois ups no prefill
    buffer logits, vocab
    buffer rotation, head_dim, 16
buffer_rules_end:

section .text

; rdi = sessão zerada, rsi = modelo mapeado emprestado, rdx = capacidade.
; A sessão usa as vistas dos pesos até destroy, com posse exclusiva do estado.
qwen3_decode_init:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    cmp qword [rdi + Qwen3Session.model], 0
    jne .busy
    cmp qword [rsi + Qwen3Model.layers], 0
    je .invalid
    test rdx, rdx
    jz .invalid
    cmp rdx, [rsi + Qwen3Model.context]
    ja .invalid
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx

    ; Temporário reaproveitado por projeções e atenção, mais uma linha FP32
    ; para as matrizes convertidas durante o produto.
    mov rax, [r12 + Qwen3Model.width]
    cmp rax, [r12 + Qwen3Model.hidden]
    cmovb rax, [r12 + Qwen3Model.hidden]
    cmp rax, [r12 + Qwen3Model.query_width]
    cmovb rax, [r12 + Qwen3Model.query_width]
    lea r14, [rax * 4]
    mov rax, r13
    add rax, [r12 + Qwen3Model.head_dim]
    shl rax, 4
    mov rdx, [r12 + Qwen3Model.vocab]
    shl rdx, 2
    cmp rdx, r14
    cmovb rdx, r14
    cmp rax, rdx
    cmovb rax, rdx
    lea rsi, [rax + r14 + 32]
    lea r15, [buffer_rules]
    lea r8, [buffer_rules_end]
.size:
    mov eax, [r15 + 4]
    mov rax, [r12 + rax]
    mov edx, [r15 + 8]
    imul rax, rdx
    add rsi, rax
    jc .overflow
    add rsi, 15
    jc .overflow
    add r15, 12
    cmp r15, r8
    jb .size
    lea rdi, [rbx + Qwen3Session.arena]
    call arena_init
    test rax, rax
    jnz .return
    lea rdi, [rbx + Qwen3Session.arena]
    mov rsi, r14
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release
    mov [rbx + Qwen3Session.row], rax
    lea r15, [buffer_rules]
    lea r14, [buffer_rules_end]
.assign:
    mov eax, [r15 + 4]
    mov rsi, [r12 + rax]
    mov eax, [r15 + 8]
    imul rsi, rax
    lea rdi, [rbx + Qwen3Session.arena]
    mov edx, 16
    call arena_alloc
    test rax, rax
    js .release
    mov edx, [r15]
    mov [rbx + rdx], rax
    add r15, 12
    cmp r15, r14
    jb .assign
    mov rax, [r12 + Qwen3Model.hidden]
    lea rax, [rax * 4]
    add rax, [rbx + Qwen3Session.gate]
    mov [rbx + Qwen3Session.up], rax
    lea rdi, [rbx + Qwen3Session.cache]
    mov rsi, [r12 + Qwen3Model.kv_bytes]
    mov edx, 16
    mov rcx, r13
    call kv_cache_init
    test rax, rax
    jnz .release
    mov [rbx + Qwen3Session.model], r12
    lea rdx, [gguf_weight_matvec_f32]
    mov [rbx + Qwen3Session.weight_matvec], rdx
    lea rdx, [gguf_weight_matvec_pair_f32]
    mov [rbx + Qwen3Session.weight_matvec_pair], rdx
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.release:
    mov r12, rax
    mov rdi, rbx
    call qwen3_decode_destroy
    mov rax, r12
    jmp .return
.overflow:
    mov rax, -EOVERFLOW
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret

; Seleciona as projeções Q4_K e Q6_K de uma sessão antes do primeiro passo.
qwen3_decode_enable_avx2:
    push rbx
    mov rbx, rdi
    call configurable_model
    test rax, rax
    js .return
    call cpu_detect_features
    cmp dword [rbx + Qwen3Session.row_pool + CpuRowPool.threads], 0
    je .check_features
    and eax, [rbx + Qwen3Session.row_pool + CpuRowPool.features]
.check_features:
    and eax, CPU_FEATURE_AVX | CPU_FEATURE_AVX2
    cmp eax, CPU_FEATURE_AVX | CPU_FEATURE_AVX2
    jne .unsupported
    lea rax, [gguf_weight_matvec_f32_avx2]
    mov [rbx + Qwen3Session.weight_matvec], rax
    lea rax, [gguf_weight_matvec_pair_f32_avx2]
    mov [rbx + Qwen3Session.weight_matvec_pair], rax
    xor eax, eax
.return:
    pop rbx
    ret
.unsupported:
    mov rax, -ENOTSUP
    jmp .return

; rdi = sessão sem tokens, rsi = quantidade total de threads.
; rax = 0 ou -errno. O chamador mantém posse exclusiva da sessão.
qwen3_decode_enable_threads:
    push rbx
    mov rbx, rdi
    call configurable_model
    test rax, rax
    js .return
    mov rdx, [rax + Qwen3Model.width]
    cmp rdx, [rax + Qwen3Model.hidden]
    cmovb rdx, [rax + Qwen3Model.hidden]
    cmp rdx, [rax + Qwen3Model.query_width]
    cmovb rdx, [rax + Qwen3Model.query_width]
    mov rcx, [rax + Qwen3Model.vocab]
    cmp rcx, rdx
    cmovb rcx, rdx
    lea rdi, [rbx + Qwen3Session.row_pool]
    call cpu_row_pool_init
    test rax, rax
    jnz .return
    cmp dword [rbx + Qwen3Session.row_pool + CpuRowPool.threads], 0
    je .return
    lea rdx, [gguf_weight_matvec_f32_avx2]
    cmp [rbx + Qwen3Session.weight_matvec], rdx
    jne .return
    mov edx, [rbx + Qwen3Session.row_pool + CpuRowPool.features]
    and edx, CPU_FEATURE_AVX | CPU_FEATURE_AVX2
    cmp edx, CPU_FEATURE_AVX | CPU_FEATURE_AVX2
    je .return
    lea rdi, [rbx + Qwen3Session.row_pool]
    call cpu_row_pool_destroy
    test rax, rax
    jnz .return
    mov rax, -ENOTSUP
.return:
    pop rbx
    ret

; rdi = sessão. Devolve o modelo ou -errno antes de trocar o backend.
configurable_model:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    mov rax, [rdi + Qwen3Session.model]
    test rax, rax
    je .invalid
    cmp qword [rdi + Qwen3Session.cache + KvCache.token_count], 0
    jne .busy
    cmp qword [rdi + Qwen3Session.cache + KvCache.arena + Arena.checkpoint], ARENA_NO_CHECKPOINT
    jne .busy
    ret
.invalid:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret

; rdi = sessão. Aceita uma sessão já encerrada.
qwen3_decode_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    mov rbx, rdi
    lea rdi, [rbx + Qwen3Session.row_pool]
    call cpu_row_pool_destroy
    test rax, rax
    jnz .return
    lea rdi, [rbx + Qwen3Session.cache]
    call kv_cache_destroy
    test rax, rax
    jnz .return
    lea rdi, [rbx + Qwen3Session.arena]
    call arena_destroy
    test rax, rax
    jnz .return
    mov rdi, rbx
    mov ecx, Qwen3Session_size / 8
    rep stosq
.return:
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = sessão, rsi = ID de entrada, rdx = destino do próximo ID ou nulo
; para gravar o cache KV sem produzir logits. Confirma o par só no sucesso.
qwen3_decode_step:
    mov rcx, rdx
    xor edx, edx
    mov r8d, 1
    jmp decode_tokens

; rdi = sessão, rsi/rdx = dois IDs consecutivos, rcx = próximo ID ou nulo.
; Reaproveita as projeções na CPU e confirma os dois pares KV após sucesso.
; Com logits, só a segunda posição completa a última camada e pode usar Vulkan.
qwen3_decode_prefill_pair:
    mov r8d, 2
decode_tokens:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    mov rax, [rdi + Qwen3Session.model]
    test rax, rax
    jz .invalid
    cmp rsi, [rax + Qwen3Model.vocab]
    jae .invalid
    cmp rdx, [rax + Qwen3Model.vocab]
    jae .invalid
    mov r9, [rdi + Qwen3Session.cache + KvCache.token_capacity]
    sub r9, [rdi + Qwen3Session.cache + KvCache.token_count]
    cmp r9, r8
    jb .full
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, StepFrame_size
    mov rbx, rdi
    mov r12, rax
    mov r13, rcx
    mov r14, [rbx + Qwen3Session.cache + KvCache.token_count]
    mov [rsp + StepFrame.count], r8
    mov [rsp + StepFrame.ids], rsi
    mov [rsp + StepFrame.ids + 8], rdx
    stmxcsr [rsp + StepFrame.mxcsr]
    ldmxcsr [mxcsr_default]
    lea rdi, [rbx + Qwen3Session.cache]
    call kv_cache_checkpoint
    test rax, rax
    jnz .return
    xor r15d, r15d
.prepare_token:
    lea rdi, [rbx + Qwen3Session.cache]
    mov rsi, [rbx + Qwen3Session.zero_kv]
    mov rdx, rsi
    mov rcx, [r12 + Qwen3Model.kv_bytes]
    call kv_cache_append
    test rax, rax
    jnz .rollback
    lea rdi, [rbx + Qwen3Session.cache]
    lea rsi, [r14 + r15]
    imul rdx, r15, KvEntry_size
    lea rdx, [rsp + StepFrame.entries + rdx]
    call kv_cache_get_draft
    test rax, rax
    jnz .rollback
    mov rdi, [r12 + Qwen3Model.width]
    imul rdi, r15
    shl rdi, 2
    add rdi, [rbx + Qwen3Session.act]
    lea rsi, [r12 + Qwen3Model.embedding]
    mov rdx, [rsp + StepFrame.ids + r15 * 8]
    call gguf_weight_row_f32

    mov rsi, [r12 + Qwen3Model.head_dim]
    mov rdi, rsi
    imul rdi, r15
    shl rdi, 3
    add rdi, [rbx + Qwen3Session.rotation]
    lea rdx, [r14 + r15]
    mov ecx, [r12 + Qwen3Model.theta]
    call build_rotation
    inc r15
    cmp r15, [rsp + StepFrame.count]
    jb .prepare_token
    xor r15d, r15d
.layer:
    mov rdi, rbx
    mov rsi, r15
    lea rdx, [rsp + StepFrame.entries]
    mov rcx, r14
    xor r8d, r8d
    xor r9d, r9d
    lea rax, [r15 + 1]
    cmp rax, [r12 + Qwen3Model.depth]
    jne .evaluate_layer
    test r13, r13
    jz .kv_only
    lea r8, [rbx + Qwen3Session.last_layer]
    jmp .evaluate_layer
.kv_only:
    ; Sem logits, só K e V dessa camada serão usados por posições futuras.
    mov r9d, 1
.evaluate_layer:
    cmp qword [rsp + StepFrame.count], 2
    je .evaluate_pair
    call decode_layer
    jmp .layer_complete
.evaluate_pair:
    call decode_layer_pair
.layer_complete:
    test rax, rax
    jnz .rollback
    inc r15
    cmp r15, [r12 + Qwen3Model.depth]
    jb .layer

    test r13, r13
    jz .commit
    mov rdi, [rbx + Qwen3Session.norm]
    mov rdx, [r12 + Qwen3Model.out_norm]
    mov rcx, [r12 + Qwen3Model.width]
    mov rsi, [rsp + StepFrame.count]
    dec rsi
    imul rsi, rcx
    shl rsi, 2
    add rsi, [rbx + Qwen3Session.act]
    mov r8d, [r12 + Qwen3Model.epsilon]
    call rmsnorm_f32_scalar
    test rax, rax
    jnz .rollback
    mov rdi, [rbx + Qwen3Session.output_projection]
    test rdi, rdi
    jz .project_cpu
    mov rsi, [rbx + Qwen3Session.logits]
    mov rdx, [rbx + Qwen3Session.norm]
    call [rdi]
    test rax, rax
    jz .choose_id
.project_cpu:
    mov rdi, rbx
    mov rsi, [rbx + Qwen3Session.logits]
    lea rdx, [r12 + Qwen3Model.output]
    mov rcx, [rbx + Qwen3Session.norm]
    call project_single
    test rax, rax
    jnz .rollback
.choose_id:
    mov rdi, [rbx + Qwen3Session.logits]
    mov rsi, [r12 + Qwen3Model.vocab]
    call argmax_f32_finite
    mov [rsp + StepFrame.next_id], rax
.commit:
    lea rdi, [rbx + Qwen3Session.cache]
    mov rsi, [rsp + StepFrame.count]
    call kv_cache_commit
    test rax, rax
    jnz .rollback
    test r13, r13
    jz .return
    mov rcx, [rsp + StepFrame.next_id]
    mov [r13], rcx
    jmp .return
.rollback:
    mov r13, rax
    lea rdi, [rbx + Qwen3Session.cache]
    call kv_cache_rollback
    test rax, rax
    cmovz rax, r13
.return:
    ldmxcsr [rsp + StepFrame.mxcsr]
    add rsp, StepFrame_size
    pop r15
    pop r14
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

%macro norm_activation 1
    mov rdi, [rbx + Qwen3Session.norm]
    mov rsi, r14
    mov rdx, [r13 + Qwen3Layer.%1]
    mov rcx, [r12 + Qwen3Model.width]
    mov r8d, [r12 + Qwen3Model.epsilon]
    call rmsnorm_f32_scalar
    test rax, rax
    jnz .return
%endmacro

%macro project 3
    mov rdi, rbx
    mov rsi, [%1]
    lea rdx, [r13 + Qwen3Layer.%2]
    mov rcx, [rbx + Qwen3Session.%3]
    call project_single
    test rax, rax
    jnz .return
%endmacro

; rdi = sessão, rsi = saída, rdx = matriz, rcx = posições de entrada.
project_single:
    mov r8, [rdi + Qwen3Session.weight_matvec]
    mov r9d, 1
    jmp project_cpu

project_pair:
    mov r8, [rdi + Qwen3Session.weight_matvec_pair]
    mov r9d, 2
project_cpu:
    mov r10d, [rdi + Qwen3Session.row_pool + CpuRowPool.threads]
    test r10d, r10d
    jz .serial
    cmp [rdx + GgufWeight.rows], r10
    jb .serial
    mov r10, [rdx + GgufWeight.rows]
    imul r10, [rdx + GgufWeight.cols]
    cmp r10, 32768 ; amortiza a sincronização em matrizes pequenas
    jb .serial
    lea rdi, [rdi + Qwen3Session.row_pool]
    jmp cpu_row_pool_project
.serial:
    mov rax, r8
    mov r8, [rdi + Qwen3Session.row]
    lea rdi, [rdi + Qwen3Session.arena]
    jmp rax

; r15 aponta para as projeções da última camada ou vale zero.
; Uma projeção ausente ou que falha usa o mesmo vetor de entrada na CPU.
%macro project_layer 3
    test r15, r15
    jz %%cpu
    mov rdi, [r15 + Qwen3LayerProjections.%2]
    test rdi, rdi
    jz %%cpu
    mov rsi, [rbx + Qwen3Session.%1]
    mov rdx, [rbx + Qwen3Session.%3]
    call [rdi]
    test rax, rax
    jz %%done
%%cpu:
    project rbx + Qwen3Session.%1, %2, %3
%%done:
%endmacro

%macro residual 0
    mov rdi, r14
    mov rsi, [rbx + Qwen3Session.result]
    mov rdx, [r12 + Qwen3Model.width]
    call add_residual_f32_scalar
    test rax, rax
    jnz .return
%endmacro

%macro norm_rotate_heads 4
    mov rdi, [%1]
    mov rsi, [r13 + Qwen3Layer.%2]
    mov rdx, [r12 + Qwen3Model.%3]
    mov rcx, [r12 + Qwen3Model.head_dim]
    mov r8d, [r12 + Qwen3Model.epsilon]
    mov r9, [%4]
    call apply_qk_norm_rope
    test rax, rax
    jnz .return
%endmacro

; rdi = sessão, rsi = índice, rdx = KvEntry, rcx = posição.
; r8 = projeções emprestadas ou zero, r9 = 1 quando só grava K e V.
decode_layer:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, LayerFrame_size
    mov rbx, rdi
    mov r12, [rbx + Qwen3Session.model]
    mov r14, [rbx + Qwen3Session.act]
    mov r15, r8
    mov [rsp + LayerFrame.kv_only], r9
    imul r13, rsi, Qwen3Layer_size
    add r13, [r12 + Qwen3Model.layers]
    imul rsi, [r12 + Qwen3Model.kv_width]
    shl rsi, 2
    mov [rsp + LayerFrame.layer_offset], rsi
    mov rax, [rdx + KvEntry.key]
    add rax, rsi
    mov [rsp + LayerFrame.key], rax
    add rsi, [rdx + KvEntry.value]
    mov [rsp + LayerFrame.value], rsi
    mov [rsp + LayerFrame.position], rcx

    norm_activation attn_norm
    project rsp + LayerFrame.key, key, norm
    project rsp + LayerFrame.value, value, norm
    norm_rotate_heads rsp + LayerFrame.key, key_norm, kv_heads, rbx + Qwen3Session.rotation
    cmp qword [rsp + LayerFrame.kv_only], 0
    jne .return

    mov rdi, [rbx + Qwen3Session.norm]
    mov rsi, [rbx + Qwen3Session.rotation]
    mov rdx, [rsp + LayerFrame.position]
    mov rcx, [rsp + LayerFrame.layer_offset]
    call finish_layer
.return:
    add rsp, LayerFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; K e V já estão no cache provisório. rdi = ativação normalizada, rsi = RoPE,
; rdx = posição, rcx = deslocamento da camada em K/V. Usa sessão, modelo,
; camada, ativação de destino e projeções em RBX, R12, R13, R14 e R15.
finish_layer:
    sub rsp, FinishLayerFrame_size
    mov [rsp + FinishLayerFrame.rotation], rsi
    mov [rsp + FinishLayerFrame.position], rdx
    mov [rsp + FinishLayerFrame.layer_offset], rcx
    mov rcx, rdi
    mov rdi, rbx
    mov rsi, [rbx + Qwen3Session.query]
    lea rdx, [r13 + Qwen3Layer.query]
    call project_single
    test rax, rax
    jnz .return
    norm_rotate_heads rbx + Qwen3Session.query, query_norm, heads, rsp + FinishLayerFrame.rotation
    mov rdi, rbx
    mov rsi, [rbx + Qwen3Session.query]
    mov rdx, [rbx + Qwen3Session.attended]
    mov rcx, [rsp + FinishLayerFrame.position]
    mov r8, [rsp + FinishLayerFrame.layer_offset]
    call attend_token
    test rax, rax
    jnz .return

    project_layer result, attn_out, attended
    residual
    norm_activation ffn_norm
    test r15, r15
    jz .separate_gate_up
    mov rdi, [r15 + Qwen3LayerProjections.gate_up]
    test rdi, rdi
    jz .separate_gate_up
    mov rsi, [rbx + Qwen3Session.gate]
    mov rdx, [rbx + Qwen3Session.norm]
    call [rdi]
    test rax, rax
    jz .swiglu
.separate_gate_up:
    project_layer gate, gate, norm
    project_layer up, up, norm
.swiglu:
    mov rdi, [rbx + Qwen3Session.gate]
    mov rsi, [rbx + Qwen3Session.up]
    mov rdx, [r12 + Qwen3Model.hidden]
    call swiglu_f32_scalar
    test rax, rax
    jnz .return
    project_layer result, down, gate
    residual
.return:
    add rsp, FinishLayerFrame_size
    ret

; rdi = sessão, rsi = consulta, rdx = saída, rcx = posição, r8 =
; deslocamento da camada dentro de K/V. Cada cabeça lê até essa posição.
attend_token:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 8 ; sétimo argumento de atenção
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r8
    xor ebp, ebp
.head:
    mov r10, [rbx + Qwen3Session.model]
    mov rax, rbp
    xor edx, edx
    div qword [r10 + Qwen3Model.groups]
    mov r9, [r10 + Qwen3Model.head_dim]
    imul rax, r9
    lea rax, [r15 + rax * 4]
    mov [rsp], rax
    mov rax, rbp
    imul rax, r9
    lea rdx, [r12 + rax * 4]
    lea rcx, [r13 + rax * 4]
    lea rdi, [rbx + Qwen3Session.cache]
    lea rsi, [rbx + Qwen3Session.arena]
    mov r8, r14
    call attention_f32_scalar_slice_draft
    test rax, rax
    jnz .return
    inc rbp
    mov r10, [rbx + Qwen3Session.model]
    cmp rbp, [r10 + Qwen3Model.heads]
    jb .head
.return:
    add rsp, 8
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

%macro pair_vector 3
    mov %1, [r12 + Qwen3Model.%3]
    imul %1, r14
    shl %1, 2
    add %1, [%2]
%endmacro

%macro pair_norm 1
    pair_vector rdi, rbx + Qwen3Session.norm, width
    pair_vector rsi, rbx + Qwen3Session.act, width
    mov rdx, [r13 + Qwen3Layer.%1]
    mov rcx, [r12 + Qwen3Model.width]
    mov r8d, [r12 + Qwen3Model.epsilon]
    call rmsnorm_f32_scalar
%endmacro

%macro pair_project 3
    mov rdi, rbx
    mov rsi, [%1]
    lea rdx, [r13 + Qwen3Layer.%2]
    mov rcx, [rbx + Qwen3Session.%3]
    call project_pair
    test rax, rax
    jnz .return
%endmacro

%macro pair_residual 0
    pair_vector rdi, rbx + Qwen3Session.act, width
    pair_vector rsi, rbx + Qwen3Session.result, width
    mov rdx, [r12 + Qwen3Model.width]
    call add_residual_f32_scalar
%endmacro

%macro pair_swiglu 0
    pair_vector rdi, rbx + Qwen3Session.gate, hidden
    pair_vector rsi, rsp + PairLayerFrame.up, hidden
    mov rdx, [r12 + Qwen3Model.hidden]
    call swiglu_f32_scalar
%endmacro

%macro pair_rotate 2
    mov rsi, [r13 + Qwen3Layer.%1]
    mov rdx, [r12 + Qwen3Model.%2]
    mov rcx, [r12 + Qwen3Model.head_dim]
    mov r8d, [r12 + Qwen3Model.epsilon]
    mov r9, rcx
    imul r9, r14
    shl r9, 3
    add r9, [rbx + Qwen3Session.rotation]
    call apply_qk_norm_rope
    test rax, rax
    jnz .return
%endmacro

%macro pair_store_kv 0
    imul r10, r14, KvEntry_size
    add r10, [rsp + PairLayerFrame.entries]
    mov rdi, [r10 + KvEntry.key]
    add rdi, r15
    pair_vector rsi, rbx + Qwen3Session.key_pair, kv_width
    mov rcx, [r12 + Qwen3Model.kv_width]
    rep movsd
    mov rdi, [r10 + KvEntry.value]
    add rdi, r15
    pair_vector rsi, rbx + Qwen3Session.value_pair, kv_width
    mov rcx, [r12 + Qwen3Model.kv_width]
    rep movsd
    mov rdi, [r10 + KvEntry.key]
    add rdi, r15
    pair_rotate key_norm, kv_heads
%endmacro

%macro pair_attention 0
    pair_vector rdi, rbx + Qwen3Session.query, query_width
    pair_rotate query_norm, heads
    mov rdi, rbx
    pair_vector rsi, rbx + Qwen3Session.query, query_width
    pair_vector rdx, rbx + Qwen3Session.attended, query_width
    mov rcx, [rsp + PairLayerFrame.position]
    add rcx, r14
    mov r8, r15
    call attend_token
%endmacro

%macro for_pair 1-2
    xor r14d, r14d
%%position:
    %if %0 = 2
        %1 %2
    %else
        %1
    %endif
    test rax, rax
    jnz .return
    inc r14
    cmp r14, 2
    jb %%position
%endmacro

; Mesmos argumentos de decode_layer, com duas entradas contíguas em rdx.
; r8 só é preenchido na última camada de um par que gera logits.
decode_layer_pair:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, PairLayerFrame_size
    mov rbx, rdi
    mov r12, [rbx + Qwen3Session.model]
    imul r13, rsi, Qwen3Layer_size
    add r13, [r12 + Qwen3Model.layers]
    mov r15, [r12 + Qwen3Model.kv_width]
    imul r15, rsi
    shl r15, 2
    mov [rsp + PairLayerFrame.entries], rdx
    mov [rsp + PairLayerFrame.position], rcx
    mov [rsp + PairLayerFrame.kv_only], r9
    mov [rsp + PairLayerFrame.projections], r8
    mov rax, [r12 + Qwen3Model.hidden]
    shl rax, 3
    add rax, [rbx + Qwen3Session.gate]
    mov [rsp + PairLayerFrame.up], rax

    for_pair pair_norm, attn_norm
    pair_project rbx + Qwen3Session.key_pair, key, norm
    pair_project rbx + Qwen3Session.value_pair, value, norm
    for_pair pair_store_kv
    cmp qword [rsp + PairLayerFrame.kv_only], 0
    jne .return
    cmp qword [rsp + PairLayerFrame.projections], 0
    jne .last_position

    pair_project rbx + Qwen3Session.query, query, norm
    for_pair pair_attention
    pair_project rbx + Qwen3Session.result, attn_out, attended
    for_pair pair_residual
    for_pair pair_norm, ffn_norm
    pair_project rbx + Qwen3Session.gate, gate, norm
    pair_project rsp + PairLayerFrame.up, up, norm
    for_pair pair_swiglu
    pair_project rbx + Qwen3Session.result, down, gate
    for_pair pair_residual
.return:
    add rsp, PairLayerFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

.last_position:
    mov r14d, 1
    pair_vector rdi, rbx + Qwen3Session.norm, width
    mov rsi, [rbx + Qwen3Session.rotation]
    mov rax, [r12 + Qwen3Model.head_dim]
    lea rsi, [rsi + rax * 8]
    mov rdx, [rsp + PairLayerFrame.position]
    inc rdx
    mov rcx, r15
    mov r15, [rsp + PairLayerFrame.projections]
    pair_vector rax, rbx + Qwen3Session.act, width
    mov r14, rax
    call finish_layer
    jmp .return

; rdi = destino de pares (cos,sin) FP64, rsi = head_dim, rdx = posição,
; ecx = theta em FP32. A posição vem de um contexto uint32 do GGUF.
build_rotation:
    sub rsp, 120
    mov [rsp + 108], ecx
    mov r8, rdx
    shr rsi, 1
    fnsave [rsp]
    fldln2
    fld dword [rsp + 108]
    fyl2x
    fchs
    fstp qword [rsp + 112]
    movsd xmm3, [rsp + 112]
    cvtsi2sd xmm4, rsi
    divsd xmm3, xmm4
    cvtsi2sd xmm4, r8
    xor r9d, r9d
.angle:
    cvtsi2sd xmm0, r9
    mulsd xmm0, xmm3
    call exp_nonpositive
    mulsd xmm0, xmm4
    movsd [rsp + 112], xmm0
    fld qword [rsp + 112]
    fsincos
    fstp qword [rdi]
    fstp qword [rdi + 8]
    add rdi, 16
    inc r9
    cmp r9, rsi
    jb .angle
    frstor [rsp]
    add rsp, 120
    ret

; rdi = Q ou K, rsi = escala, rdx = cabeças, rcx = largura, r8d = epsilon,
; r9 = pares FP64. Qwen3 associa uma componente à da outra metade da cabeça.
apply_qk_norm_rope:
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, 16
    mov rbx, rdi
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    mov r15, r9
    mov [rsp], r8d
.head:
    mov rdi, rbx
    mov rsi, rbx
    mov rdx, r12
    mov rcx, r14
    mov r8d, [rsp]
    call rmsnorm_f32_scalar
    test rax, rax
    jnz .return
    xor ecx, ecx
    mov rdx, r14
    shr rdx, 1
    lea rdi, [rbx + rdx * 4]
    mov rsi, r15
.pair:
    movsd xmm2, [rsi]
    movsd xmm3, [rsi + 8]
    cvtss2sd xmm0, [rbx + rcx * 4]
    cvtss2sd xmm1, [rdi + rcx * 4]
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
    movss [rbx + rcx * 4], xmm0
    movss [rdi + rcx * 4], xmm4
    add rsi, 16
    inc rcx
    cmp rcx, rdx
    jb .pair
    lea rbx, [rbx + r14 * 4]
    dec r13
    jnz .head
.return:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits

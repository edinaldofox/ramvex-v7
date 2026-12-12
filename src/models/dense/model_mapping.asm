bits 64
default rel

%include "linux.inc"
%include "dense_model.inc"

extern gguf_map_fd, gguf_unmap, gguf_tensor_at
global dense_model_map_fd:function, dense_model_unmap:function

struc WeightSpec
 .name_offset: resd 1
 .name_length: resd 1
 .pointer_field: resd 1
 .first_dim: resd 1
 .second_dim: resd 1
endstruc

%macro weight_name 2
    %1: db %2
    %1_length equ $ - %1
%endmacro

%macro tensor_spec 4
    dd %1 - weight_specs, %1_length, %2, %3, %4
%endmacro

WIDTH_FIELD equ DenseModelF32.block + TransformerBlockF32.width
HIDDEN_FIELD equ DenseModelF32.block + TransformerBlockF32.hidden_width

section .rodata
weight_name token_name, "token_embd.weight"
weight_name position_name, "position_embd.weight"
weight_name attention_norm_name, "blk.0.attn_norm.weight"
weight_name query_name, "blk.0.attn_q.weight"
weight_name key_name, "blk.0.attn_k.weight"
weight_name value_name, "blk.0.attn_v.weight"
weight_name attention_out_name, "blk.0.attn_output.weight"
weight_name feed_forward_norm_name, "blk.0.ffn_norm.weight"
weight_name up_name, "blk.0.ffn_up.weight"
weight_name down_name, "blk.0.ffn_down.weight"
weight_name output_name, "output.weight"

align 4
weight_specs:
    tensor_spec token_name, DenseModelF32.token_embedding, WIDTH_FIELD, DenseModelF32.vocabulary
    tensor_spec position_name, DenseModelF32.position_embedding, WIDTH_FIELD, DenseModelF32.positions
    tensor_spec attention_norm_name, DenseModelF32.block + TransformerBlockF32.attention_norm, WIDTH_FIELD, 0
    tensor_spec query_name, DenseModelF32.block + TransformerBlockF32.wq, WIDTH_FIELD, WIDTH_FIELD
    tensor_spec key_name, DenseModelF32.block + TransformerBlockF32.wk, WIDTH_FIELD, WIDTH_FIELD
    tensor_spec value_name, DenseModelF32.block + TransformerBlockF32.wv, WIDTH_FIELD, WIDTH_FIELD
    tensor_spec attention_out_name, DenseModelF32.block + TransformerBlockF32.wo, WIDTH_FIELD, WIDTH_FIELD
    tensor_spec feed_forward_norm_name, DenseModelF32.block + TransformerBlockF32.feed_forward_norm, WIDTH_FIELD, 0
    tensor_spec up_name, DenseModelF32.block + TransformerBlockF32.w1, WIDTH_FIELD, HIDDEN_FIELD
    tensor_spec down_name, DenseModelF32.block + TransformerBlockF32.w2, HIDDEN_FIELD, WIDTH_FIELD
    tensor_spec output_name, DenseModelF32.output_weight, WIDTH_FIELD, DenseModelF32.vocabulary
weight_specs_end:
WEIGHT_COUNT equ ($ - weight_specs) / WeightSpec_size

section .text

; rdi = DenseModelF32 zerado, esi = fd emprestado. rax = 0 ou -errno.
; Exige posse exclusiva do descritor. Associa apenas tensores já validados.
; O mapa é mantido até dense_model_unmap e o arquivo deve permanecer estável.
dense_model_map_fd:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    push r12
    push r13
    sub rsp, GgufTensor_size + 8
    mov rbx, rdi
    lea rdi, [rbx + DenseModelF32.file]
    call gguf_map_fd
    test rax, rax
    jnz .return

    cmp qword [rbx + DenseModelF32.file + GgufFile.architecture_length], 6
    jne .unsupported
    mov rax, [rbx + DenseModelF32.file + GgufFile.architecture]
    cmp dword [rax], "ramv"
    jne .unsupported
    cmp word [rax + 4], "ex"
    jne .unsupported
    cmp qword [rbx + DenseModelF32.file + GgufFile.tensor_count], WEIGHT_COUNT
    jne .bad_weights

    lea r13, [weight_specs]
.weight:
    lea rax, [weight_specs]
    movsxd rsi, dword [r13 + WeightSpec.name_offset]
    add rsi, rax
    mov edx, [r13 + WeightSpec.name_length]
    mov rcx, rsp
    lea rdi, [rbx + DenseModelF32.file]
    call find_tensor
    test rax, rax
    jnz .release
    cmp dword [rsp + GgufTensor.dtype], GGUF_TENSOR_F32
    jne .unsupported

    mov edx, [r13 + WeightSpec.second_dim]
    xor eax, eax
    test edx, edx
    setnz al
    inc eax
    cmp [rsp + GgufTensor.rank], eax
    jne .bad_weights
    mov ecx, [r13 + WeightSpec.first_dim]
    mov rax, [rsp + GgufTensor.dims]
    cmp qword [rbx + rcx], 0
    je .record_first
    cmp [rbx + rcx], rax
    jne .bad_weights
.record_first:
    mov [rbx + rcx], rax
    test edx, edx
    jz .assign_pointer
    mov rax, [rsp + GgufTensor.dims + 8]
    cmp qword [rbx + rdx], 0
    je .record_second
    cmp [rbx + rdx], rax
    jne .bad_weights
.record_second:
    mov [rbx + rdx], rax
.assign_pointer:
    mov rax, [rbx + DenseModelF32.file + GgufFile.base]
    add rax, [rsp + GgufTensor.file_offset]
    mov ecx, [r13 + WeightSpec.pointer_field]
    mov [rbx + rcx], rax
    add r13, WeightSpec_size
    lea rax, [weight_specs_end]
    cmp r13, rax
    jb .weight
    mov dword [rbx + DenseModelF32.block + TransformerBlockF32.epsilon], __float32__(0.00001)
    xor eax, eax
    jmp .return
.unsupported:
    mov rax, -ENOTSUP
    jmp .release
.bad_weights:
    mov rax, -EINVAL
.release:
    mov r12, rax
    mov rdi, rbx
    call dense_model_unmap
    test rax, rax
    cmovz rax, r12
.return:
    add rsp, GgufTensor_size + 8
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

; rdi = GgufFile, rsi = nome, rdx = bytes do nome, rcx = GgufTensor.
; rax = 0 ou -errno. O diretório é pequeno e a busca usa o nome completo.
find_tensor:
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
.next:
    mov rdi, rbx
    mov rsi, r15
    mov rdx, r14
    call gguf_tensor_at
    test rax, rax
    jnz .return
    inc r15
    cmp r13, [r14 + GgufTensor.name_length]
    jne .next
    mov rsi, [r14 + GgufTensor.name]
    mov rdi, r12
    mov rcx, r13
    repe cmpsb
    jne .next
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

; rdi = DenseModelF32, rax = 0 ou -errno. Libera o mapa e invalida os pesos.
; O chamador encerra os leitores e mantém posse exclusiva do descritor.
dense_model_unmap:
    push rbx
    mov rbx, rdi
    lea rdi, [rdi + DenseModelF32.file]
    call gguf_unmap
    test rax, rax
    jnz .return
    mov rdi, rbx
    mov ecx, DenseModelF32_size / 8
    rep stosq
.return:
    pop rbx
    ret

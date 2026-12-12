bits 64
default rel

%include "linux.inc"
%include "qwen3.inc"

extern gguf_map_fd, gguf_unmap, gguf_metadata_find, gguf_tensor_find
extern arena_init, arena_alloc, arena_destroy
extern gguf_weight_row_supported
global qwen3_model_map_fd:function, qwen3_model_unmap:function

struc MetadataRule
 .field: resd 1
 .length: resd 1
 .type: resd 1
 .fallback: resd 1
 .name: resb 48
endstruc

struc TensorRule
 .field: resd 1
 .cols: resd 1
 .rows: resd 1
 .length: resd 1
 .name: resb 32
endstruc

%macro metadata 3-4 0
    %strcat %%name "qwen3." %1
    %strlen %%length %%name
    dd Qwen3Model.%2, %%length, %3, %4
    db %%name
    times 48 - %%length db 0
%endmacro

; rows = 0 para vetor de norma, -1 para inferir vocabulário.
%macro tensor 3-4 0
    %strlen %%length %1
    dd %2, Qwen3Model.%3, %4, %%length
    db %1
    times 32 - %%length db 0
%endmacro

section .rodata
align 8
metadata_rules:
    metadata "embedding_length", width, GGUF_METADATA_UINT32
    metadata "feed_forward_length", hidden, GGUF_METADATA_UINT32
    metadata "block_count", depth, GGUF_METADATA_UINT32
    metadata "context_length", context, GGUF_METADATA_UINT32
    metadata "attention.head_count", heads, GGUF_METADATA_UINT32
    metadata "attention.head_count_kv", kv_heads, GGUF_METADATA_UINT32, -1
    metadata "rope.dimension_count", head_dim, GGUF_METADATA_UINT32, -1
    metadata "attention.layer_norm_rms_epsilon", epsilon, GGUF_METADATA_FLOAT32
    metadata "rope.freq_base", theta, GGUF_METADATA_FLOAT32, __float32__(10000.0)
metadata_rules_end:
key_length: db "qwen3.attention.key_length"
key_length_len equ $ - key_length
value_length: db "qwen3.attention.value_length"
value_length_len equ $ - value_length
scaling: db "qwen3.rope.scaling.type"
scaling_len equ $ - scaling

model_rules:
    tensor "token_embd.weight", Qwen3Model.embedding, width, -1
    tensor "output_norm.weight", Qwen3Model.out_norm, width
    tensor "output.weight", Qwen3Model.output, width, Qwen3Model.vocab
model_rules_end:
layer_rules:
    tensor ".attn_norm.weight", Qwen3Layer.attn_norm, width
    tensor ".attn_q.weight", Qwen3Layer.query, width, Qwen3Model.query_width
    tensor ".attn_k.weight", Qwen3Layer.key, width, Qwen3Model.kv_width
    tensor ".attn_v.weight", Qwen3Layer.value, width, Qwen3Model.kv_width
    tensor ".attn_q_norm.weight", Qwen3Layer.query_norm, head_dim
    tensor ".attn_k_norm.weight", Qwen3Layer.key_norm, head_dim
    tensor ".attn_output.weight", Qwen3Layer.attn_out, query_width, Qwen3Model.width
    tensor ".ffn_norm.weight", Qwen3Layer.ffn_norm, width
    tensor ".ffn_gate.weight", Qwen3Layer.gate, width, Qwen3Model.hidden
    tensor ".ffn_up.weight", Qwen3Layer.up, width, Qwen3Model.hidden
    tensor ".ffn_down.weight", Qwen3Layer.down, hidden, Qwen3Model.width
layer_rules_end:
layer_tensor_count equ (layer_rules_end - layer_rules) / TensorRule_size

struc MapFrame
 .meta: resb GgufMetadata_size
 .name: resb 64
 .prefix: resq 1
 .index: resq 1
 .padding: resq 1
endstruc

section .text

; rdi = modelo zerado, esi = fd emprestado. rax = 0 ou -errno.
qwen3_model_map_fd:
    test rdi, rdi
    jz .invalid_arg
    test dil, 7
    jnz .invalid_arg
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, MapFrame_size
    mov rbx, rdi
    call gguf_map_fd
    test rax, rax
    jnz .return
    cmp qword [rbx + Qwen3Model.file + GgufFile.architecture_length], 5
    jne .unsupported
    mov rax, [rbx + Qwen3Model.file + GgufFile.architecture]
    cmp dword [rax], "qwen"
    jne .unsupported
    cmp byte [rax + 4], '3'
    jne .unsupported

    lea r12, [metadata_rules]
    lea r13, [metadata_rules_end]
.metadata:
    mov rdi, rbx
    lea rsi, [r12 + MetadataRule.name]
    mov edx, [r12 + MetadataRule.length]
    lea rcx, [rsp + MapFrame.meta]
    call gguf_metadata_find
    mov edx, [r12 + MetadataRule.fallback]
    cmp rax, -ENOENT
    jne .read_metadata
    cmp edx, -1
    je .next_metadata
    test edx, edx
    jnz .store_metadata
    jmp .fail
.read_metadata:
    test rax, rax
    jnz .fail
    mov ecx, [r12 + MetadataRule.type]
    cmp [rsp + MapFrame.meta + GgufMetadata.type], rcx
    jne .invalid
    mov rax, [rsp + MapFrame.meta + GgufMetadata.bytes]
    mov edx, [rax]
    test edx, edx
    jz .invalid
    cmp ecx, GGUF_METADATA_FLOAT32
    jne .store_metadata
    cmp edx, 0x7f800000
    jae .invalid
.store_metadata:
    mov eax, [r12 + MetadataRule.field]
    mov [rbx + rax], edx
.next_metadata:
    add r12, MetadataRule_size
    cmp r12, r13
    jb .metadata

    cmp dword [rbx + Qwen3Model.theta], __float32__(1.0)
    jb .unsupported
    lea rsi, [key_length]
    mov edx, key_length_len
    call check_head_dim
    test rax, rax
    jnz .fail
    cmp qword [rbx + Qwen3Model.head_dim], 0
    jne .check_value_dim
    mov rax, [rbx + Qwen3Model.width]
    xor edx, edx
    div qword [rbx + Qwen3Model.heads]
    test rdx, rdx
    jnz .invalid
    test rax, rax
    jz .invalid
    mov [rbx + Qwen3Model.head_dim], rax
.check_value_dim:
    test byte [rbx + Qwen3Model.head_dim], 1
    jnz .unsupported
    lea rsi, [value_length]
    mov edx, value_length_len
    call check_head_dim
    test rax, rax
    jnz .fail
    mov rdi, rbx
    lea rsi, [scaling]
    mov edx, scaling_len
    lea rcx, [rsp + MapFrame.meta]
    call gguf_metadata_find
    cmp rax, -ENOENT
    je .dimensions
    test rax, rax
    jnz .fail
    cmp qword [rsp + MapFrame.meta + GgufMetadata.type], GGUF_METADATA_STRING
    jne .invalid
    cmp qword [rsp + MapFrame.meta + GgufMetadata.length], 12
    jne .unsupported
    mov rax, [rsp + MapFrame.meta + GgufMetadata.bytes]
    cmp dword [rax + 8], "none"
    jne .unsupported
.dimensions:
    mov rax, [rbx + Qwen3Model.heads]
    cmp qword [rbx + Qwen3Model.kv_heads], 0
    jne .group_size
    mov [rbx + Qwen3Model.kv_heads], rax
.group_size:
    xor edx, edx
    div qword [rbx + Qwen3Model.kv_heads]
    test rdx, rdx
    jnz .invalid
    mov [rbx + Qwen3Model.groups], rax
    mov rax, [rbx + Qwen3Model.heads]
    imul rax, [rbx + Qwen3Model.head_dim]
    mov edx, 0xffffffff
    cmp rax, rdx
    ja .overflow
    mov [rbx + Qwen3Model.query_width], rax
    mov rax, [rbx + Qwen3Model.kv_heads]
    imul rax, [rbx + Qwen3Model.head_dim]
    mov [rbx + Qwen3Model.kv_width], rax
    ; Limita a quantidade de camadas à tabela de tensores já validada.
    mov rax, [rbx + Qwen3Model.depth]
    imul rax, layer_tensor_count
    add rax, 2
    cmp rax, [rbx + Qwen3Model.file + GgufFile.tensor_count]
    ja .invalid
    mov rax, [rbx + Qwen3Model.depth]
    mul qword [rbx + Qwen3Model.kv_width]
    test rdx, rdx
    jnz .overflow
    mov rdx, 0x1fffffffffffffff
    cmp rax, rdx
    ja .overflow
    shl rax, 2
    mov [rbx + Qwen3Model.kv_bytes], rax

    lea r12, [model_rules]
    lea r13, [model_rules_end]
.model_tensor:
    lea rsi, [r12 + TensorRule.name]
    mov edx, [r12 + TensorRule.length]
    mov eax, [r12 + TensorRule.field]
    lea rdi, [rbx + rax]
    call bind_tensor
    test rax, rax
    jz .model_bound
    cmp rax, -ENOENT
    jne .fail
    cmp dword [r12 + TensorRule.field], Qwen3Model.output
    jne .fail
    lea rsi, [rbx + Qwen3Model.embedding]
    lea rdi, [rbx + Qwen3Model.output]
    mov ecx, GgufWeight_size / 8
    rep movsq
.model_bound:
    mov rax, [rbx + Qwen3Model.embedding + GgufWeight.rows]
    mov [rbx + Qwen3Model.vocab], rax
    add r12, TensorRule_size
    cmp r12, r13
    jb .model_tensor

    imul r14, [rbx + Qwen3Model.depth], Qwen3Layer_size
    lea rdi, [rbx + Qwen3Model.arena]
    mov rsi, r14
    call arena_init
    test rax, rax
    jnz .fail
    lea rdi, [rbx + Qwen3Model.arena]
    mov rsi, r14
    mov edx, 8
    call arena_alloc
    test rax, rax
    js .fail
    mov [rbx + Qwen3Model.layers], rax
    mov r14, rax
    mov qword [rsp + MapFrame.index], 0
    lea r13, [layer_rules_end]
.layer:
    mov rax, [rsp + MapFrame.index]
    lea rdi, [rsp + MapFrame.name + 16]
    mov ecx, 10
.digit:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rdi
    mov [rdi], dl
    test rax, rax
    jnz .digit
    sub rdi, 4
    mov dword [rdi], "blk."
    mov [rsp + MapFrame.prefix], rdi
    lea r15, [rsp + MapFrame.name + 16]
    lea r12, [layer_rules]
.layer_tensor:
    mov rdi, r15
    lea rsi, [r12 + TensorRule.name]
    mov ecx, [r12 + TensorRule.length]
    rep movsb
    mov rsi, [rsp + MapFrame.prefix]
    mov rdx, rdi
    sub rdx, rsi
    mov eax, [r12 + TensorRule.field]
    lea rdi, [r14 + rax]
    call bind_tensor
    test rax, rax
    jnz .fail
    add r12, TensorRule_size
    cmp r12, r13
    jb .layer_tensor
    add r14, Qwen3Layer_size
    inc qword [rsp + MapFrame.index]
    mov rax, [rsp + MapFrame.index]
    cmp rax, [rbx + Qwen3Model.depth]
    jb .layer
    xor eax, eax
.return:
    add rsp, MapFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    jmp .fail
.overflow:
    mov rax, -EOVERFLOW
    jmp .fail
.unsupported:
    mov rax, -ENOTSUP
.fail:
    mov r12, rax
    mov rdi, rbx
    call qwen3_model_unmap
    mov rax, r12
    jmp .return
.invalid_arg:
    mov rax, -EINVAL
    ret

; O comprimento opcional por cabeça deve corresponder ao RoPE completo.
check_head_dim:
    mov rdi, rbx
    lea rcx, [rsp + MapFrame.meta + 8]
    sub rsp, 8
    call gguf_metadata_find
    add rsp, 8
    cmp rax, -ENOENT
    je .done
    test rax, rax
    jnz .return
    cmp qword [rsp + MapFrame.meta + 8 + GgufMetadata.type], GGUF_METADATA_UINT32
    jne .invalid
    mov rax, [rsp + MapFrame.meta + 8 + GgufMetadata.bytes]
    mov eax, [rax]
    test eax, eax
    jz .invalid
    cmp qword [rbx + Qwen3Model.head_dim], 0
    jne .check_match
    mov [rbx + Qwen3Model.head_dim], rax
.check_match:
    cmp rax, [rbx + Qwen3Model.head_dim]
    jne .unsupported
.done:
    xor eax, eax
.return:
    ret
.invalid:
    mov rax, -EINVAL
    ret
.unsupported:
    mov rax, -ENOTSUP
    ret

; rbx = modelo, r12 = regra, rdi = campo de destino, rsi/rdx = nome.
bind_tensor:
    push rdi
    sub rsp, GgufTensor_size + 8
    lea rcx, [rsp]
    mov rdi, rbx
    call gguf_tensor_find
    test rax, rax
    jnz .return
    mov edi, [rsp + GgufTensor.dtype]
    call gguf_weight_row_supported
    test eax, eax
    jz .unsupported
    mov eax, [r12 + TensorRule.cols]
    mov rax, [rbx + rax]
    cmp rax, [rsp + GgufTensor.dims]
    jne .invalid
    mov r8, [rbx + Qwen3Model.file + GgufFile.base]
    add r8, [rsp + GgufTensor.file_offset]
    mov rdi, [rsp + GgufTensor_size + 8]
    mov ecx, [r12 + TensorRule.rows]
    test ecx, ecx
    jz .norm
    cmp dword [rsp + GgufTensor.rank], 2
    jne .invalid
    mov r9, [rsp + GgufTensor.dims + 8]
    cmp ecx, -1
    je .matrix
    cmp r9, [rbx + rcx]
    jne .invalid
.matrix:
    mov edx, 0xffffffff
    cmp r9, rdx
    ja .invalid
    mov [rdi + GgufWeight.cols], rax
    mov [rdi + GgufWeight.rows], r9
    mov [rdi + GgufWeight.data], r8
    mov eax, [rsp + GgufTensor.dtype]
    mov [rdi + GgufWeight.dtype], rax
    mov rax, [rsp + GgufTensor.length]
    xor edx, edx
    div r9
    mov [rdi + GgufWeight.pitch], rax
    jmp .done
.norm:
    cmp dword [rsp + GgufTensor.rank], 1
    jne .invalid
    cmp dword [rsp + GgufTensor.dtype], GGUF_TENSOR_F32
    jne .unsupported
    mov [rdi], r8
.done:
    xor eax, eax
.return:
    add rsp, GgufTensor_size + 16
    ret
.invalid:
    mov rax, -EINVAL
    jmp .return
.unsupported:
    mov rax, -ENOTSUP
    jmp .return

; Encerra as vistas e aceita descritor já fechado.
qwen3_model_unmap:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    push rbx
    mov rbx, rdi
    lea rdi, [rbx + Qwen3Model.arena]
    call arena_destroy
    test rax, rax
    jnz .return
    mov rdi, rbx
    call gguf_unmap
    test rax, rax
    jnz .return
    lea rdi, [rbx + Qwen3Model.layers]
    mov ecx, (Qwen3Model_size - Qwen3Model.layers) / 8
    rep stosq
.return:
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    ret

section .note.GNU-stack noalloc noexec nowrite progbits

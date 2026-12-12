bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"

extern gguf_map_fd, gguf_unmap, gguf_metadata_find, gguf_tensor_find
global stories_model_map_fd:function, stories_model_unmap:function

struc UIntRule
 .value: resd 1
 .length: resd 1
 .name: resb 40
endstruc

struc TensorRule
 .field: resd 1
 .first: resd 1
 .second: resd 1
 .length: resd 1
 .name: resb 32
endstruc

%macro uint_rule 2
    %strlen %%length %1
    dd %2, %%length
    db %1
    times 40 - %%length db 0
%endmacro

%macro tensor_rule 4
    %strlen %%length %1
    dd %2, %3, %4, %%length
    db %1
    times 32 - %%length db 0
%endmacro

%macro layer_rule 5
    %defstr %%index %1
    %strcat %%name "blk." %%index %2
    tensor_rule %%name, StoriesModel.layers + %1 * StoriesLayer_size + %3, %4, %5
%endmacro

%macro metadata_find 1
    lea rdi, [rbx + StoriesModel.file]
    lea rsi, [%1]
    mov edx, %1_len
    mov rcx, rsp
    call gguf_metadata_find
%endmacro

section .rodata
align 4
integer_rules:
    uint_rule "llama.context_length", STORIES_CONTEXT
    uint_rule "llama.embedding_length", STORIES_WIDTH
    uint_rule "llama.feed_forward_length", STORIES_HIDDEN
    uint_rule "llama.attention.head_count", STORIES_HEADS
    uint_rule "llama.attention.head_count_kv", STORIES_KV_HEADS
    uint_rule "llama.block_count", STORIES_LAYERS
    uint_rule "llama.rope.dimension_count", STORIES_HEAD_WIDTH
integer_rules_end:

epsilon_key: db "llama.attention.layer_norm_rms_epsilon"
epsilon_key_len equ $ - epsilon_key
rope_base_key: db "llama.rope.freq_base"
rope_base_key_len equ $ - rope_base_key
rope_scaling_key: db "llama.rope.scaling.type"
rope_scaling_key_len equ $ - rope_scaling_key

align 4
tensor_rules:
    tensor_rule "token_embd.weight", StoriesModel.embedding, STORIES_WIDTH, STORIES_VOCABULARY
    tensor_rule "output_norm.weight", StoriesModel.output_norm, STORIES_WIDTH, 0
    tensor_rule "output.weight", StoriesModel.output, STORIES_WIDTH, STORIES_VOCABULARY
%assign layer 0
%rep STORIES_LAYERS
    layer_rule layer, ".attn_norm.weight", StoriesLayer.attention_norm, STORIES_WIDTH, 0
    layer_rule layer, ".attn_q.weight", StoriesLayer.query, STORIES_WIDTH, STORIES_WIDTH
    layer_rule layer, ".attn_k.weight", StoriesLayer.key, STORIES_WIDTH, STORIES_KV_WIDTH
    layer_rule layer, ".attn_v.weight", StoriesLayer.value, STORIES_WIDTH, STORIES_KV_WIDTH
    layer_rule layer, ".attn_output.weight", StoriesLayer.attention_output, STORIES_WIDTH, STORIES_WIDTH
    layer_rule layer, ".ffn_norm.weight", StoriesLayer.ffn_norm, STORIES_WIDTH, 0
    layer_rule layer, ".ffn_gate.weight", StoriesLayer.gate, STORIES_WIDTH, STORIES_HIDDEN
    layer_rule layer, ".ffn_down.weight", StoriesLayer.down, STORIES_HIDDEN, STORIES_WIDTH
    layer_rule layer, ".ffn_up.weight", StoriesLayer.up, STORIES_WIDTH, STORIES_HIDDEN
    %assign layer layer + 1
%endrep
tensor_rules_end:
STORIES_TENSORS equ (tensor_rules_end - tensor_rules) / TensorRule_size

section .text

; rdi = StoriesModel zerado, esi = fd emprestado. rax = 0 ou -errno.
; Valida a geometria do perfil legado e associa os pesos sem copiá-los.
; A abertura exige posse exclusiva e o arquivo fica estável até unmap.
stories_model_map_fd:
    test rdi, rdi
    jz .invalid_argument
    test dil, 7
    jnz .invalid_argument
    push rbx
    push r12
    push r13
    sub rsp, GgufTensor_size + 8
    mov rbx, rdi
    lea rdi, [rbx + StoriesModel.file]
    call gguf_map_fd
    test rax, rax
    jnz .return

    cmp qword [rbx + StoriesModel.file + GgufFile.architecture_length], 5
    jne .unsupported
    mov rax, [rbx + StoriesModel.file + GgufFile.architecture]
    cmp dword [rax], "llam"
    jne .unsupported
    cmp byte [rax + 4], 'a'
    jne .unsupported
    cmp qword [rbx + StoriesModel.file + GgufFile.tensor_count], STORIES_TENSORS
    jne .bad_format

    lea r12, [integer_rules]
    lea r13, [integer_rules_end]
.metadata:
    lea rdi, [rbx + StoriesModel.file]
    lea rsi, [r12 + UIntRule.name]
    mov edx, [r12 + UIntRule.length]
    mov rcx, rsp
    call gguf_metadata_find
    test rax, rax
    jnz .release
    cmp qword [rsp + GgufMetadata.type], GGUF_METADATA_UINT32
    jne .bad_format
    mov rax, [rsp + GgufMetadata.bytes]
    mov edx, [r12 + UIntRule.value]
    cmp [rax], edx
    jne .unsupported
    add r12, UIntRule_size
    cmp r12, r13
    jb .metadata

    metadata_find epsilon_key
    test rax, rax
    jnz .release
    cmp qword [rsp + GgufMetadata.type], GGUF_METADATA_FLOAT32
    jne .bad_format
    mov rax, [rsp + GgufMetadata.bytes]
    mov eax, [rax]
    test eax, eax
    jle .bad_format
    cmp eax, 0x7f800000
    jae .bad_format
    mov [rbx + StoriesModel.epsilon], eax

    metadata_find rope_base_key
    cmp rax, -ENOENT
    je .check_scaling
    test rax, rax
    jnz .release
    cmp qword [rsp + GgufMetadata.type], GGUF_METADATA_FLOAT32
    jne .bad_format
    mov rax, [rsp + GgufMetadata.bytes]
    cmp dword [rax], __float32__(10000.0)
    jne .unsupported
.check_scaling:
    metadata_find rope_scaling_key
    cmp rax, -ENOENT
    je .tensors
    test rax, rax
    jnz .release
    cmp qword [rsp + GgufMetadata.type], GGUF_METADATA_STRING
    jne .bad_format
    cmp qword [rsp + GgufMetadata.length], 12
    jne .unsupported
    mov rax, [rsp + GgufMetadata.bytes]
    cmp dword [rax + 8], "none"
    jne .unsupported

.tensors:
    lea r12, [tensor_rules]
    lea r13, [tensor_rules_end]
.tensor:
    lea rdi, [rbx + StoriesModel.file]
    lea rsi, [r12 + TensorRule.name]
    mov edx, [r12 + TensorRule.length]
    mov rcx, rsp
    call gguf_tensor_find
    test rax, rax
    jnz .release
    mov eax, [rsp + GgufTensor.dtype]
    cmp eax, GGUF_TENSOR_F32
    je .shape
    cmp dword [r12 + TensorRule.field], StoriesModel.output
    jne .unsupported
    cmp eax, GGUF_TENSOR_Q8_0
    jne .unsupported
.shape:
    mov edx, [r12 + TensorRule.first]
    cmp [rsp + GgufTensor.dims], rdx
    jne .bad_format

    mov edx, [r12 + TensorRule.second]
    test edx, edx
    jz .vector
    cmp dword [rsp + GgufTensor.rank], 2
    jne .bad_format
    cmp [rsp + GgufTensor.dims + 8], rdx
    jne .bad_format
    jmp .store
.vector:
    cmp dword [rsp + GgufTensor.rank], 1
    jne .bad_format
.store:
    mov rax, [rbx + StoriesModel.file + GgufFile.base]
    add rax, [rsp + GgufTensor.file_offset]
    mov edx, [r12 + TensorRule.field]
    mov [rbx + rdx], rax
    cmp edx, StoriesModel.output
    jne .next
    mov ecx, [rsp + GgufTensor.dtype]
    mov [rbx + StoriesModel.output_dtype], ecx
.next:
    add r12, TensorRule_size
    cmp r12, r13
    jb .tensor

    xor eax, eax
    jmp .return
.unsupported:
    mov rax, -ENOTSUP
    jmp .release
.bad_format:
    mov rax, -EINVAL
.release:
    mov r12, rax
    mov qword [rbx + StoriesModel.output], 0
    mov rdi, rbx
    call stories_model_unmap
    test rax, rax
    cmovz rax, r12
.return:
    add rsp, GgufTensor_size + 8
    pop r13
    pop r12
    pop rbx
    ret
.invalid_argument:
    mov rax, -EINVAL
    ret

; rdi = StoriesModel. rax = 0 ou -errno. Encerre os leitores antes de liberar.
stories_model_unmap:
    push rbx
    mov rbx, rdi
    lea rdi, [rdi + StoriesModel.file]
    call gguf_unmap
    test rax, rax
    jnz .return
    mov rdi, rbx
    mov ecx, StoriesModel_size / 8
    rep stosq
.return:
    pop rbx
    ret

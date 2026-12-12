bits 64
default rel

%include "linux.inc"
%include "gguf.inc"
%include "spm_vocab.inc"

extern gguf_metadata_find, arena_init, arena_alloc, arena_destroy
global spm_vocab_init:function, spm_vocab_destroy:function, spm_detokenize:function
global spm_vocab_special_tokens:function, spm_detokenize_continuation:function

struc SpmInitFrame
 .metadata: resb GgufMetadata_size
 .tokens: resq 1
 .types: resq 1
 .count: resq 1
 .file: resq 1
 .pad: resq 1
endstruc

%macro get_metadata 1
    mov rdi, r12
    lea rsi, [%1]
    mov edx, %1_len
    lea rcx, [rsp + SpmInitFrame.metadata]
    call gguf_metadata_find
    test rax, rax
    jnz .return
    mov rax, [rsp + SpmInitFrame.metadata + GgufMetadata.bytes]
%endmacro

section .rodata
model_key: db "tokenizer.ggml.model"
model_key_len equ $ - model_key
tokens_key: db "tokenizer.ggml.tokens"
tokens_key_len equ $ - tokens_key
types_key: db "tokenizer.ggml.token_type"
types_key_len equ $ - types_key
bos_key: db "tokenizer.ggml.bos_token_id"
bos_key_len equ $ - bos_key
eos_key: db "tokenizer.ggml.eos_token_id"
eos_key_len equ $ - eos_key
unknown_surface: db 0x20, 0xe2, 0x81, 0x87, 0x20
unknown_surface_len equ $ - unknown_surface

section .text

; rdi = SpmVocab zerado, rsi = GgufFile mapeado. rax = 0 ou -errno.
; Exige posse exclusiva do índice durante a inicialização. O GGUF fica
; emprestado até spm_vocab_destroy. A consulta usa o índice em somente leitura.
spm_vocab_init:
    test rdi, rdi
    jz .invalid_argument
    test dil, 7
    jnz .invalid_argument
    cmp qword [rdi + SpmVocab.arena + Arena.capacity], 0
    jne .busy

    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, SpmInitFrame_size
    mov rbx, rdi
    mov r12, rsi
    mov [rsp + SpmInitFrame.file], rsi

    get_metadata model_key
    cmp qword [rsp + SpmInitFrame.metadata + GgufMetadata.type], GGUF_METADATA_STRING
    jne .invalid
    cmp qword [rsp + SpmInitFrame.metadata + GgufMetadata.length], 13
    jne .unsupported
    cmp dword [rax + 8], "llam"
    jne .unsupported
    cmp byte [rax + 12], 'a'
    jne .unsupported

    get_metadata tokens_key
    cmp qword [rsp + SpmInitFrame.metadata + GgufMetadata.type], GGUF_METADATA_ARRAY
    jne .invalid
    cmp dword [rax], GGUF_METADATA_STRING
    jne .invalid
    mov rcx, [rax + 4]
    test rcx, rcx
    jz .invalid
    mov [rsp + SpmInitFrame.count], rcx
    add rax, 12
    mov [rsp + SpmInitFrame.tokens], rax

    get_metadata types_key
    cmp qword [rsp + SpmInitFrame.metadata + GgufMetadata.type], GGUF_METADATA_ARRAY
    jne .invalid
    cmp dword [rax], GGUF_METADATA_INT32
    jne .invalid
    mov r15, [rsp + SpmInitFrame.count]
    cmp [rax + 4], r15
    jne .invalid
    add rax, 12
    mov [rsp + SpmInitFrame.types], rax

    mov rax, r15
    mov ecx, SpmPiece_size
    mul rcx
    test rdx, rdx
    jnz .overflow
    mov r14, rax
    lea rdi, [rbx + SpmVocab.arena]
    mov rsi, r14
    call arena_init
    test rax, rax
    jnz .return
    lea rdi, [rbx + SpmVocab.arena]
    mov rsi, r14
    mov edx, 8
    call arena_alloc
    test rax, rax
    js .release
    mov r14, rax

    mov r12, [rsp + SpmInitFrame.tokens]
    mov r13, [rsp + SpmInitFrame.types]
.index:
    mov edx, [r13]
    cmp edx, SPM_TOKEN_NORMAL
    jb .broken_piece
    cmp edx, SPM_TOKEN_BYTE
    ja .broken_piece
    mov rcx, [r12]
    add r12, 8
    mov [r14 + SpmPiece.bytes], r12
    mov [r14 + SpmPiece.length], rcx
    mov [r14 + SpmPiece.kind], edx
    cmp edx, SPM_TOKEN_BYTE
    jne .advance

    cmp rcx, 6
    jne .broken_piece
    cmp word [r12], "<0"
    jne .broken_piece
    cmp byte [r12 + 2], 'x'
    jne .broken_piece
    cmp byte [r12 + 5], '>'
    jne .broken_piece
    movzx edi, byte [r12 + 3]
    call hex_digit
    test eax, eax
    js .broken_piece
    shl eax, 4
    mov edx, eax
    movzx edi, byte [r12 + 4]
    call hex_digit
    test eax, eax
    js .broken_piece
    or eax, edx
    mov [r14 + SpmPiece.byte_value], eax
.advance:
    add r12, rcx
    add r13, 4
    add r14, SpmPiece_size
    dec r15
    jnz .index

    mov rax, [rsp + SpmInitFrame.count]
    mov [rbx + SpmVocab.count], rax
    mov rax, [rsp + SpmInitFrame.file]
    mov [rbx + SpmVocab.file], rax
    xor eax, eax
    jmp .return
.broken_piece:
    mov rax, -EINVAL
.release:
    mov r12, rax
    mov rdi, rbx
    call spm_vocab_destroy
    test rax, rax
    cmovz rax, r12
    jmp .return
.invalid:
    mov rax, -EINVAL
    jmp .return
.unsupported:
    mov rax, -ENOTSUP
    jmp .return
.overflow:
    mov rax, -EOVERFLOW
.return:
    add rsp, SpmInitFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.invalid_argument:
    mov rax, -EINVAL
    ret
.busy:
    mov rax, -EBUSY
    ret

; edi = caractere de um byte em hexadecimal. Preserva rcx e rdx.
hex_digit:
    lea eax, [rdi - '0']
    cmp eax, 9
    jbe .done
    lea eax, [rdi - 'A']
    cmp eax, 5
    ja .invalid
    add eax, 10
.done:
    ret
.invalid:
    mov eax, -1
    ret

; rdi = SpmVocab. rax = 0 ou -errno. Encerre os leitores antes de liberar.
; Pode fechar um índice zerado ou repetir a liberação após uma falha.
spm_vocab_destroy:
    test rdi, rdi
    jz .invalid
    test dil, 7
    jnz .invalid
    mov qword [rdi + SpmVocab.count], 0
    mov qword [rdi + SpmVocab.file], 0
    add rdi, SpmVocab.arena
    jmp arena_destroy
.invalid:
    mov rax, -EINVAL
    ret

; rdi = vocabulário ativo, rsi = saída SpmSpecialTokens separada.
; Confere dois IDs distintos de controle. Só publica a saída no sucesso.
spm_vocab_special_tokens:
    test rdi, rdi
    jz .invalid
    test rsi, rsi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    cmp qword [rdi + SpmVocab.count], 0
    je .invalid

    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rsi
    lea rsi, [bos_key]
    mov edx, bos_key_len
    call find_control
    test rax, rax
    js .return
    mov r13, rax
    mov rdi, rbx
    lea rsi, [eos_key]
    mov edx, eos_key_len
    call find_control
    test rax, rax
    js .return
    cmp rax, r13
    je .same
    mov [r12 + SpmSpecialTokens.bos], r13
    mov [r12 + SpmSpecialTokens.eos], rax
    xor eax, eax
.return:
    pop r13
    pop r12
    pop rbx
    ret
.same:
    mov rax, -EINVAL
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret

; rdi = vocabulário, rsi = chave, rdx = tamanho. Retorna o ID ou -errno.
find_control:
    push rbx
    sub rsp, GgufMetadata_size + 8
    mov rbx, rdi
    mov rdi, [rbx + SpmVocab.file]
    mov rcx, rsp
    call gguf_metadata_find
    test rax, rax
    jnz .return
    cmp qword [rsp + GgufMetadata.type], GGUF_METADATA_UINT32
    jne .invalid
    mov rax, [rsp + GgufMetadata.bytes]
    mov eax, [rax]
    cmp rax, [rbx + SpmVocab.count]
    jae .invalid
    mov rdx, [rbx + SpmVocab.arena + Arena.base]
    imul rcx, rax, SpmPiece_size
    cmp dword [rdx + rcx + SpmPiece.kind], SPM_TOKEN_CONTROL
    jne .invalid
.return:
    add rsp, GgufMetadata_size + 8
    pop rbx
    ret
.invalid:
    mov rax, -EINVAL
    jmp .return

; rdi = SpmVocab, rsi = IDs uint64_t, rdx = quantidade, rcx = saída,
; r8 = capacidade. rcx e r8 zerados fazem apenas a medição.
; rax = bytes ou -errno. Exige regiões estáveis, saída separada e válida.
; O índice pode ser compartilhado. Erros preservam todos os bytes de saída.
spm_detokenize:
    mov r9d, 1
    jmp spm_detokenize_impl

; Mesma ABI. Conserva o primeiro marcador de espaço após texto anterior.
spm_detokenize_continuation:
    xor r9d, r9d
spm_detokenize_impl:
    test rdi, rdi
    jz .invalid
    mov rax, rdi
    or rax, rsi
    test al, 7
    jnz .invalid
    cmp qword [rdi + SpmVocab.count], 0
    je .invalid
    test rdx, rdx
    jz .check_output
    test rsi, rsi
    jz .invalid
    mov rax, rdx
    shr rax, 61
    jnz .overflow
    lea rax, [rsi + rdx * 8]
    cmp rax, rsi
    jb .overflow
.check_output:
    test rcx, rcx
    jnz .end_output
    test r8, r8
    jnz .invalid
.end_output:
    lea rax, [rcx + r8]
    cmp rax, rcx
    jb .overflow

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
    mov r15, r8
    mov [rsp], r9d
    xor ecx, ecx
    call render
    test rax, rax
    js .return
    test r14, r14
    jz .return
    cmp rax, r15
    ja .full
    mov rdi, rbx
    mov rsi, r12
    mov rdx, r13
    mov rcx, r14
    mov r9d, [rsp]
    call render
.return:
    add rsp, 16
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.full:
    mov rax, -ENOSPC
    jmp .return
.invalid:
    mov rax, -EINVAL
    ret
.overflow:
    mov rax, -EOVERFLOW
    ret

%macro emit_byte 0
    xor ebp, ebp
    inc r15
    js .overflow
    test r14, r14
    jz %%measured
    mov [r14 + r15 - 1], cl
%%measured:
%endmacro

; Percorre os IDs uma vez. A primeira passagem mede e valida todos os IDs.
; A segunda escreve a mesma sequência usando as regiões estáveis do chamador.
render:
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbx, [rdi + SpmVocab.arena + Arena.base]
    mov r8, [rdi + SpmVocab.count]
    mov r12, rsi
    mov r13, rdx
    mov r14, rcx
    xor r15d, r15d
    mov ebp, r9d
.id:
    test r13, r13
    jz .done
    mov rax, [r12]
    cmp rax, r8
    jae .invalid
    add r12, 8
    dec r13
    imul rax, SpmPiece_size
    lea rdi, [rbx + rax]
    mov eax, [rdi + SpmPiece.kind]
    cmp eax, SPM_TOKEN_CONTROL
    je .id
    cmp eax, SPM_TOKEN_BYTE
    je .byte
    cmp eax, SPM_TOKEN_UNKNOWN
    je .unknown
    mov rsi, [rdi + SpmPiece.bytes]
    mov rdx, [rdi + SpmPiece.length]
    jmp .character
.unknown:
    lea rsi, [unknown_surface]
    mov edx, unknown_surface_len
.character:
    test rdx, rdx
    jz .id
    mov cl, [rsi]
    cmp cl, 0xe2
    jne .literal
    cmp rdx, 3
    jb .literal
    cmp word [rsi + 1], 0x8196
    jne .literal
    add rsi, 3
    sub rdx, 3
    test ebp, ebp
    jz .space
    xor ebp, ebp
    jmp .character
.space:
    mov cl, ' '
    emit_byte
    jmp .character
.literal:
    inc rsi
    dec rdx
    emit_byte
    jmp .character
.byte:
    mov ecx, [rdi + SpmPiece.byte_value]
    emit_byte
    jmp .id
.done:
    mov rax, r15
.return:
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret
.invalid:
    mov rax, -EINVAL
    jmp .return
.overflow:
    mov rax, -EOVERFLOW
    jmp .return

bits 64
default rel

%include "linux.inc"
%include "gguf.inc"
%include "spm_vocab.inc"

extern gguf_map_fd, gguf_unmap, arena_init, arena_alloc, arena_destroy
extern spm_vocab_init, spm_vocab_destroy, spm_detokenize
extern spm_tokenize, spm_tokenize_workspace_size, cli_parse_id, cli_write_id
extern cli_map_path, cli_write_stdout
global tokenizer_cli:function

struc TokenizerFrame
 .file: resb GgufFile_size
 .vocab: resb SpmVocab_size
 .output: resb Arena_size
 .encode: resq 1
 .decimal: resb 32
 .pad: resq 1
endstruc

section .rodata
usage: db "ramvex detokenize <modelo.gguf> <id> [<id> ...]", 10
    db 'ramvex tokenize <modelo.gguf> "texto"', 10
usage_len equ $ - usage
error_msg: db "Falha na conversão com o vocabulário SentencePiece do GGUF.", 10
error_len equ $ - error_msg
newline: db 10

section .text

; rdi = argumentos graváveis, rsi = quantidade, edx = 1 para codificar texto.
; Retorna o status da CLI. A saída de detokenize contém somente os bytes.
tokenizer_cli:
    cmp rsi, 2
    jb .show_usage
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, TokenizerFrame_size
    mov [rsp + TokenizerFrame.encode], rdx
    lea rbx, [rsi - 1]
    mov r12, [rdi]
    lea r13, [rdi + 8]
    test edx, edx
    jz .parse_ids
    cmp rbx, 1
    jne .bad_arguments
    jmp .open
.parse_ids:
    xor r14d, r14d
.id:
    mov rdi, [r13 + r14 * 8]
    call cli_parse_id
    jc .bad_arguments
    mov [r13 + r14 * 8], rax
    inc r14
    cmp r14, rbx
    jb .id

.open:
    mov rdi, rsp
    mov ecx, TokenizerFrame.encode / 8
    xor eax, eax
    rep stosq
    lea rdi, [rsp + TokenizerFrame.file]
    mov rsi, r12
    lea rdx, [gguf_map_fd]
    call cli_map_path
    test rax, rax
    jnz .release

    lea rdi, [rsp + TokenizerFrame.vocab]
    lea rsi, [rsp + TokenizerFrame.file]
    call spm_vocab_init
    test rax, rax
    jnz .release
    cmp qword [rsp + TokenizerFrame.encode], 0
    jne .encode

    lea rdi, [rsp + TokenizerFrame.vocab]
    mov rsi, r13
    mov rdx, rbx
    xor ecx, ecx
    xor r8d, r8d
    call spm_detokenize
    test rax, rax
    jle .release
    mov r15, rax
    lea rdi, [rsp + TokenizerFrame.output]
    mov rsi, rax
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + TokenizerFrame.output]
    mov rsi, r15
    mov edx, 1
    call arena_alloc
    test rax, rax
    js .release
    mov r14, rax
    lea rdi, [rsp + TokenizerFrame.vocab]
    mov rsi, r13
    mov rdx, rbx
    mov rcx, r14
    mov r8, r15
    call spm_detokenize
    test rax, rax
    jle .release
    mov r15, rax

.write:
    mov rsi, r14
    mov rdx, r15
    call cli_write_stdout
    jmp .release
.write_error:
    mov eax, 1
    jmp .release

.encode:
    mov r13, [r13]
    xor ebx, ebx
.measure_text:
    cmp byte [r13 + rbx], 0
    je .reserve
    inc rbx
    jmp .measure_text
.reserve:
    mov rdi, rbx
    call spm_tokenize_workspace_size
    test rax, rax
    js .release
    lea r12, [rbx + 1]
    lea rsi, [rax + r12 * 8]
    cmp rsi, rax
    jb .write_error
    lea rdi, [rsp + TokenizerFrame.output]
    call arena_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + TokenizerFrame.output]
    lea rsi, [r12 * 8]
    mov edx, 8
    call arena_alloc
    test rax, rax
    js .release
    mov r14, rax
    lea rdi, [rsp + TokenizerFrame.vocab]
    mov rsi, r13
    mov rdx, rbx
    mov rcx, r14
    mov r8, r12
    lea r9, [rsp + TokenizerFrame.output]
    call spm_tokenize
    test rax, rax
    js .release
    mov r15, rax
    jz .empty_ids
.print_id:
    lea rdi, [rsp + TokenizerFrame.decimal]
    mov rsi, [r14]
    mov edx, ' '
    mov eax, 10
    dec r15
    cmovz edx, eax
    call cli_write_id
    test eax, eax
    jnz .release
    add r14, 8
    test r15, r15
    jnz .print_id
    jmp .release
.empty_ids:
    lea r14, [newline]
    mov r15d, 1
    jmp .write
.release:
    mov rbx, rax
    lea rdi, [rsp + TokenizerFrame.output]
    call arena_destroy
    or rbx, rax
    lea rdi, [rsp + TokenizerFrame.vocab]
    call spm_vocab_destroy
    or rbx, rax
    lea rdi, [rsp + TokenizerFrame.file]
    call gguf_unmap
    or rax, rbx
    jz .return
    lea rsi, [error_msg]
    mov edx, error_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov eax, 1
    jmp .return
.bad_arguments:
    call .show_usage
.return:
    add rsp, TokenizerFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.show_usage:
    lea rsi, [usage]
    mov edx, usage_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov eax, 2
    ret

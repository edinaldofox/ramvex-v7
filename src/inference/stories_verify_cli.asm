bits 64
default rel

%include "linux.inc"
%include "stories260k.inc"
%include "spm_vocab.inc"

extern cli_parse_id, cli_map_path, cli_write_id, cli_unsupported_gguf
extern stories_model_map_fd, stories_model_unmap
extern stories_decode_init, stories_decode_prefill, stories_decode_destroy
extern spm_vocab_init, spm_vocab_special_tokens, spm_vocab_destroy
extern stories_verify_greedy
global stories_verify_cli:function

struc VerifyCliFrame
 .model: resb StoriesModel_size
 .session: resb StoriesDecode_size
 .vocab: resb SpmVocab_size
 .special: resb SpmSpecialTokens_size
 .reply: resb StoriesVerification_size
 .logits: resb STORIES_LOGIT_BYTES
 .decimal: resb 32
 .pad: resq 1
endstruc

section .rodata
usage: db "ramvex stories-verify <modelo.gguf> <id-prefixo> [...] -- [id-candidato ...]", 10
usage_len equ $ - usage
bad_batch: db "Falha ao verificar o rascunho com Stories260K. Confira o GGUF, os IDs e o contexto.", 10
bad_batch_len equ $ - bad_batch

section .text

; rdi = argumentos graváveis após stories-verify, rsi = quantidade.
; Converte os IDs em argv. Publica o prefixo aceito e o próximo ID.
stories_verify_cli:
    cmp rsi, 3
    jb .show_usage
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, VerifyCliFrame_size
    mov r12, [rdi]
    lea r13, [rdi + 8]
    lea rbx, [rsi - 1]
    xor r14d, r14d
    mov r15, -1
.parse:
    mov rdi, [r13 + r14 * 8]
    cmp byte [rdi], '-'
    jne .number
    cmp byte [rdi + 1], '-'
    jne .bad_arguments
    cmp byte [rdi + 2], 0
    jne .bad_arguments
    test r15, r15
    jns .bad_arguments
    test r14, r14
    jz .bad_arguments
    mov r15, r14
    jmp .advance
.number:
    call cli_parse_id
    jc .bad_arguments
    mov [r13 + r14 * 8], rax
.advance:
    inc r14
    cmp r14, rbx
    jb .parse
    test r15, r15
    js .bad_arguments

    mov rdi, rsp
    mov ecx, VerifyCliFrame_size / 8
    xor eax, eax
    rep stosq
    lea rdi, [rsp + VerifyCliFrame.model]
    mov rsi, r12
    lea rdx, [stories_model_map_fd]
    call cli_map_path
    test rax, rax
    jnz .release
    lea rdi, [rsp + VerifyCliFrame.vocab]
    lea rsi, [rsp + VerifyCliFrame.model + StoriesModel.file]
    call spm_vocab_init
    test rax, rax
    jnz .release
    cmp qword [rsp + VerifyCliFrame.vocab + SpmVocab.count], STORIES_VOCABULARY
    jne .bad_vocab
    lea rdi, [rsp + VerifyCliFrame.vocab]
    lea rsi, [rsp + VerifyCliFrame.special]
    call spm_vocab_special_tokens
    test rax, rax
    jnz .release

    lea rdi, [rsp + VerifyCliFrame.session]
    lea rsi, [rsp + VerifyCliFrame.model]
    mov edx, STORIES_CONTEXT
    call stories_decode_init
    test rax, rax
    jnz .release
    lea rdi, [rsp + VerifyCliFrame.session]
    mov rsi, r13
    mov rdx, r15
    lea rcx, [rsp + VerifyCliFrame.logits]
    call stories_decode_prefill
    test rax, rax
    jnz .release
    lea r13, [r13 + r15 * 8 + 8]
    sub rbx, r15
    dec rbx
    lea rdi, [rsp + VerifyCliFrame.session]
    mov rsi, r13
    mov rdx, rbx
    mov rcx, [rsp + VerifyCliFrame.special + SpmSpecialTokens.eos]
    lea r8, [rsp + VerifyCliFrame.reply]
    call stories_verify_greedy
    jmp .release
.bad_vocab:
    mov rax, -EINVAL
.release:
    mov rbx, rax
    lea rdi, [rsp + VerifyCliFrame.session]
    call stories_decode_destroy
    test rbx, rbx
    cmovz rbx, rax
    lea rdi, [rsp + VerifyCliFrame.vocab]
    call spm_vocab_destroy
    test rbx, rbx
    cmovz rbx, rax
    lea rdi, [rsp + VerifyCliFrame.model]
    call stories_model_unmap
    test rbx, rbx
    cmovnz rax, rbx
    test rax, rax
    jnz .report_error

    mov r14, [rsp + VerifyCliFrame.reply + StoriesVerification.accepted]
.emit:
    test r14, r14
    jz .next
    lea rdi, [rsp + VerifyCliFrame.decimal]
    mov rsi, [r13]
    mov edx, 10
    call cli_write_id
    test rax, rax
    jnz .return
    add r13, 8
    dec r14
    jmp .emit
.next:
    lea rdi, [rsp + VerifyCliFrame.decimal]
    mov rsi, [rsp + VerifyCliFrame.reply + StoriesVerification.next_token]
    mov edx, 10
    call cli_write_id
    jmp .return
.report_error:
    cmp rax, -ENOTSUP
    je .unsupported
    lea rsi, [bad_batch]
    mov edx, bad_batch_len
    mov edi, 2
    mov eax, SYS_write
    syscall
    mov eax, 1
    jmp .return
.unsupported:
    call cli_unsupported_gguf
    jmp .return
.bad_arguments:
    call .show_usage
.return:
    add rsp, VerifyCliFrame_size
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

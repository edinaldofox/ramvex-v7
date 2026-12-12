bits 64
default rel

%include "linux.inc"
%include "dense_model.inc"
%include "dense_decode.inc"
%include "stories260k.inc"

extern dense_model_map_fd, dense_model_unmap, dense_model_next_token
extern dense_decode_init, dense_decode_prefill, dense_decode_push, dense_decode_destroy
extern stories_model_map_fd, stories_model_unmap
extern stories_decode_init, stories_decode_prefill, stories_decode_step, stories_decode_destroy
global inference_cli:function, cli_parse_id:function, cli_write_id:function
global cli_format_id:function
global cli_map_path:function, cli_write_stdout:function, cli_unsupported_gguf:function

struc CliFrame
 .model: resb StoriesModel_size
 .session: resb DenseDecodeF32_size
 .next_token: resq 1
 .decimal: resb 32
 .mode: resq 1
 .logits: resb STORIES_LOGIT_BYTES
endstruc

section .rodata
usage: db "ramvex next-token <modelo.gguf> <id> [<id> ...]", 10
    db "ramvex generate <modelo.gguf> <quantidade> <id> [<id> ...]", 10
    db "ramvex stories-generate <modelo.gguf> <quantidade> <id> [<id> ...]", 10
usage_len equ $ - usage
bad_model: db "Falha ao abrir o GGUF do perfil indicado pelo comando.", 10
bad_model_len equ $ - bad_model
unsupported_gguf: db "GGUF incompatível com este comando. Consulte os metadados com ramvex gguf-info <modelo.gguf>.", 10
unsupported_gguf_len equ $ - unsupported_gguf
bad_prefix: db "Falha ao gerar os tokens para o prefixo e a quantidade informados.", 10
bad_prefix_len equ $ - bad_prefix

section .text

; rdi = argumentos graváveis após o comando, rsi = quantidade de argumentos,
; edx = 0 para next-token, 1 para generate, 2 para stories-generate.
inference_cli:
    cmp rsi, 2
    jb .show_usage
    push rbx
    push r12
    push r13
    push r14
    push r15
    sub rsp, CliFrame_size
    mov [rsp + CliFrame.mode], rdx
    lea rbx, [rsi - 1]
    mov r12, [rdi]
    lea r13, [rdi + 8]
    mov r15d, 1
    test edx, edx
    jz .parse_ids
    cmp rbx, 2
    jb .bad_arguments
    mov rdi, [r13]
    call cli_parse_id
    jc .bad_arguments
    test rax, rax
    jz .bad_arguments
    mov r15, rax
    add r13, 8
    dec rbx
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

    lea rdi, [rsp + CliFrame.model]
    mov ecx, StoriesModel_size / 8
    xor eax, eax
    rep stosq
    lea rdi, [rsp + CliFrame.model]
    mov rsi, r12
    lea rdx, [dense_model_map_fd]
    lea rax, [stories_model_map_fd]
    cmp qword [rsp + CliFrame.mode], 2
    cmove rdx, rax
    call cli_map_path
    test rax, rax
    jnz .release_model_error

    cmp qword [rsp + CliFrame.mode], 2
    je .generate
    cmp r15, 1
    jne .generate
    lea rdi, [rsp + CliFrame.model]
    mov rsi, r13
    mov rdx, rbx
    lea rcx, [rsp + CliFrame.next_token]
    call dense_model_next_token
    jmp .evaluation_done

.generate:
    lea rdi, [rsp + CliFrame.session]
    mov ecx, DenseDecodeF32_size / 8
    xor eax, eax
    rep stosq
    ; O último ID previsto é emitido sem ocupar outra posição do cache.
    mov rdx, r15
    dec rdx
    add rdx, rbx
    jc .capacity_overflow
    lea rdi, [rsp + CliFrame.session]
    lea rsi, [rsp + CliFrame.model]
    cmp qword [rsp + CliFrame.mode], 2
    je .init_stories
    call dense_decode_init
    test rax, rax
    jnz .release_session
    lea rdi, [rsp + CliFrame.session]
    mov rsi, r13
    mov rdx, rbx
    lea rcx, [rsp + CliFrame.next_token]
    call dense_decode_prefill
    test rax, rax
    jnz .release_session
    jmp .emit

.init_stories:
    call stories_decode_init
    test rax, rax
    jnz .release_session
    lea rdi, [rsp + CliFrame.session]
    mov rsi, r13
    mov rdx, rbx
    lea rcx, [rsp + CliFrame.logits]
    call stories_decode_prefill
    test rax, rax
    jnz .release_session
.stories_prediction:
    mov rax, [rsp + CliFrame.session + StoriesDecode.next_token]
    mov [rsp + CliFrame.next_token], rax
.emit:
    lea rdi, [rsp + CliFrame.decimal]
    mov rsi, [rsp + CliFrame.next_token]
    mov edx, 10
    call cli_write_id
    test rax, rax
    jnz .release_session
    dec r15
    jz .release_session
    lea rdi, [rsp + CliFrame.session]
    mov rsi, [rsp + CliFrame.next_token]
    cmp qword [rsp + CliFrame.mode], 2
    je .stories_step
    lea rdx, [rsp + CliFrame.next_token]
    call dense_decode_push
    test rax, rax
    jz .emit
    jmp .release_session
.stories_step:
    lea rdx, [rsp + CliFrame.logits]
    call stories_decode_step
    test rax, rax
    jz .stories_prediction
    jmp .release_session
.capacity_overflow:
    mov rax, -EOVERFLOW
.release_session:
    mov r14, rax
    lea rdi, [rsp + CliFrame.session]
    cmp qword [rsp + CliFrame.mode], 2
    je .destroy_stories
    call dense_decode_destroy
    jmp .session_closed
.destroy_stories:
    call stories_decode_destroy
.session_closed:
    test rax, rax
    cmovz rax, r14
.evaluation_done:
    mov r14, rax
    lea rdi, [rsp + CliFrame.model]
    mov esi, [rsp + CliFrame.mode]
    call unmap_model
    test r14, r14
    jnz .evaluation_error
    test rax, rax
    jnz .model_error

    test r15, r15
    jz .return
    lea rdi, [rsp + CliFrame.decimal]
    mov rsi, [rsp + CliFrame.next_token]
    mov edx, 10
    call cli_write_id
    jmp .return

.bad_arguments:
    call .show_usage
    jmp .return
.release_model_error:
    mov r14, rax
    lea rdi, [rsp + CliFrame.model]
    mov esi, [rsp + CliFrame.mode]
    call unmap_model
    cmp r14, -ENOTSUP
    jne .model_error
    call cli_unsupported_gguf
    jmp .return
.model_error:
    lea rsi, [bad_model]
    mov edx, bad_model_len
    jmp .report_error
.evaluation_error:
    lea rsi, [bad_prefix]
    mov edx, bad_prefix_len
.report_error:
    mov eax, SYS_write
    mov edi, 2
    syscall
    mov eax, 1
.return:
    add rsp, CliFrame_size
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.show_usage:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [usage]
    mov edx, usage_len
    syscall
    mov eax, 2
    ret

unmap_model:
    cmp esi, 2
    je stories_model_unmap
    jmp dense_model_unmap

; rdi = buffer de 32 bytes, rsi = ID, dl = separador. Retorna 0 ou 1.
cli_write_id:
    sub rsp, 8
    call cli_format_id
    call cli_write_stdout
    add rsp, 8
    test rax, rax
    setne al
    movzx eax, al
    ret

; Mesma entrada de cli_write_id. Devolve o texto em rsi e o tamanho em edx.
cli_format_id:
    mov rax, rsi
    lea rsi, [rdi + 31]
    mov [rsi], dl
    mov r8d, 1
    mov ecx, 10
.digit:
    xor edx, edx
    div rcx
    add dl, '0'
    dec rsi
    mov [rsi], dl
    inc r8d
    test rax, rax
    jnz .digit
    mov edx, r8d
    ret

; rdi = string decimal não vazia. rax = uint64_t. Carry indica erro.
cli_parse_id:
    xor eax, eax
    mov ecx, 10
    cmp byte [rdi], 0
    je .invalid
.digit:
    movzx r8d, byte [rdi]
    test r8d, r8d
    jz .done
    sub r8d, '0'
    cmp r8d, 9
    ja .invalid
    mul rcx
    test rdx, rdx
    jnz .invalid
    add rax, r8
    jc .invalid
    inc rdi
    jmp .digit
.done:
    clc
    ret
.invalid:
    stc
    ret

; rdi = descritor, rsi = caminho, rdx = função de mapeamento com fd emprestado.
; rax = 0 ou -errno. A CLI mantém a posse do descritor e fecha o fd.
cli_map_path:
    push rbx
    push r12
    push r13
    mov rbx, rdi
    mov r12, rdx
    mov eax, SYS_openat
    mov edi, AT_FDCWD
    mov edx, O_CLOEXEC | O_NONBLOCK
    xor r10d, r10d
    syscall
    test rax, rax
    js .return
    mov r13d, eax
    mov rdi, rbx
    mov esi, eax
    call r12
    mov rbx, rax
    mov eax, SYS_close
    mov edi, r13d
    syscall
    test rbx, rbx
    cmovnz rax, rbx
.return:
    pop r13
    pop r12
    pop rbx
    ret

; Relata incompatibilidade de GGUF em stderr. Retorna status de processo 1.
cli_unsupported_gguf:
    mov eax, SYS_write
    mov edi, 2
    lea rsi, [unsupported_gguf]
    mov edx, unsupported_gguf_len
    syscall
    mov eax, 1
    ret

; rsi = bytes, rdx = tamanho. Retorna 0 ou -errno.
cli_write_stdout:
    test rdx, rdx
    jz .done
.write:
    mov eax, SYS_write
    mov edi, 1
    syscall
    cmp rax, -EINTR
    je .write
    test rax, rax
    js .return
    jz .short
    add rsi, rax
    sub rdx, rax
    jnz .write
.done:
    xor eax, eax
.return:
    ret
.short:
    mov rax, -EIO
    ret
